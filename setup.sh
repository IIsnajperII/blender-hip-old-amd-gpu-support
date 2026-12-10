#!/bin/bash
# blender-hip-old-amd-gpu-support: Cycles GPU (HIP) rendering on AMD GPUs that official
# Blender 4.3+ no longer supports (Vega, and experimentally Polaris), on Linux.
# See SUPPORTED_GPUS.md for the list of cards.
#
# Fully automatic:
#   1. Detects your AMD GPU(s) from the kernel driver
#   2. Downloads + verifies official Blender (or reuses a tarball in ~/Downloads)
#   3. Works out what each GPU needs: nothing (officially supported), a kernel,
#      and/or the compute-capability wrapper
#   4. Installs only the ROCm packages needed (runtime, plus compiler if building)
#   5. Adds you to the render/video groups (GPU compute access)
#   6. Downloads the matching Blender source and applies the fixes in patches/
#   7. Builds the wrapper library (pre-RDNA GPUs only)
#   8. Compiles a Cycles kernel for each GPU Blender doesn't ship one for
#   9. Saves the configuration and adds a "Blender (AMD GPU)" app menu entry
#
# Usage:  ./setup.sh                              # Blender 5.3.1, GPUs auto-detected
#         BLENDER_VERSION=5.3.1 ./setup.sh        # pick a Blender version
#         ARCH="gfx906 gfx900" ./setup.sh         # override detection
# Safe to re-run (e.g. after changing GPU or Blender version).
set -euo pipefail

BLENDER_VERSION=${BLENDER_VERSION:-5.3.1}
ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
APPS_DIR=${APPS_DIR:-$HOME/apps}
SRC_ROOT=${SRC_ROOT:-$HOME/build}
BLENDER_DIR=$APPS_DIR/blender-$BLENDER_VERSION-linux-x64
SRC_DIR=$SRC_ROOT/blender-$BLENDER_VERSION
SERIES=${BLENDER_VERSION%.*}               # 5.3.1 -> 5.3
TARBALL_NAME=blender-$BLENDER_VERSION-linux-x64.tar.xz
RELEASE_URL=https://download.blender.org/release/Blender$SERIES
HIPCC=/opt/rocm/bin/hipcc
MARKER_EXT=blender-hip-old-amd             # marks kernels this script built
LEGACY_MARKER_EXT=vega-cycles-hip          # marker used by older versions of this script

# shellcheck source=common.sh
. "$ROOT_DIR/common.sh"

step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mWARNING: %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "Run as your normal user, not root (sudo is used where needed)."
command -v apt-get >/dev/null || die "Only Debian/Ubuntu (apt) is supported by this script."

step "1/9 Detecting AMD GPUs"
if [ -n "${ARCH:-}" ]; then
  read -r -a ARCHS <<< "$ARCH"
  echo "using ARCH override: ${ARCHS[*]}"
else
  [ -d /sys/class/kfd/kfd/topology/nodes ] || die "No AMD compute device found (amdgpu KFD not loaded).
Is the GPU using the amdgpu driver? Older cards may need amdgpu.si_support/cik_support."
  mapfile -t ARCHS < <(detect_gpu_archs)
  [ ${#ARCHS[@]} -gt 0 ] || die "No AMD GPU found. Set ARCH=gfxNNN to override."
fi
for a in "${ARCHS[@]}"; do
  echo "found $a ($(arch_family "$a"))"
done

step "2/9 Getting Blender $BLENDER_VERSION"
if [ -x "$BLENDER_DIR/blender" ]; then
  echo "already at $BLENDER_DIR"
else
  command -v curl >/dev/null || { sudo apt-get update && sudo apt-get install -y curl; }
  mkdir -p "$APPS_DIR"
  TARBALL=$HOME/Downloads/$TARBALL_NAME
  if [ ! -f "$TARBALL" ]; then
    TARBALL=$APPS_DIR/$TARBALL_NAME
    echo "downloading $RELEASE_URL/$TARBALL_NAME"
    curl -fL --progress-bar -o "$TARBALL" "$RELEASE_URL/$TARBALL_NAME"
  fi
  echo "verifying checksum"
  EXPECTED=$(curl -fsSL "$RELEASE_URL/blender-$BLENDER_VERSION.sha256" | grep "$TARBALL_NAME" | cut -d' ' -f1)
  [ -n "$EXPECTED" ] || die "Could not fetch checksum for $TARBALL_NAME."
  echo "$EXPECTED  $TARBALL" | sha256sum -c --quiet || die "Checksum mismatch for $TARBALL."
  tar -xf "$TARBALL" -C "$APPS_DIR"
  [ "$TARBALL" = "$APPS_DIR/$TARBALL_NAME" ] && rm -f "$TARBALL"
fi
KERNEL_LIB=$BLENDER_DIR/$SERIES/scripts/addons_core/cycles/lib
[ -d "$KERNEL_LIB" ] || die "Unexpected Blender layout: $KERNEL_LIB not found."

step "3/9 Working out what each GPU needs"
BUILD_ARCHS=()
USE_SHIM=0
USABLE=0
for a in "${ARCHS[@]}"; do
  major=$(arch_major "$a")
  kernel=$KERNEL_LIB/kernel_$a.fatbin.zst
  reason=$(arch_unsupported_reason "$a")
  if [ -n "$reason" ]; then
    warn "$a ($(arch_family "$a")) is not supported: $reason. Skipping it."
    continue
  fi
  if [ "$major" -ge 10 ] && [ -f "$kernel" ] && [ ! -f "$kernel.$MARKER_EXT" ] \
     && [ ! -f "$kernel.$LEGACY_MARKER_EXT" ]; then
    echo "$a: officially supported by Blender $BLENDER_VERSION - nothing to build"
    USABLE=$((USABLE + 1))
    continue
  fi
  BUILD_ARCHS+=("$a")
  USABLE=$((USABLE + 1))
  if [ "$major" -lt 10 ]; then
    USE_SHIM=1
    echo "$a: needs a kernel and the compute-capability wrapper"
  else
    echo "$a: needs a kernel (Blender doesn't ship one for this chip)"
  fi
  [ "$major" -ge 9 ] || warn "$a is experimental and untested. Polaris/GCN3 also needs PCIe atomics
(CPU and motherboard support) for ROCm to work."
done

[ "$USABLE" -gt 0 ] || die "None of your GPUs can be supported. See SUPPORTED_GPUS.md."

step "4/9 Installing ROCm packages"
PKGS=(hip-runtime-amd)
[ ${#BUILD_ARCHS[@]} -eq 0 ] || PKGS+=(hipcc hip-dev rocm-llvm rocm-device-libs git gcc zstd xz-utils)
MISSING=()
for p in "${PKGS[@]}"; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed' || MISSING+=("$p")
done
if [ ${#MISSING[@]} -eq 0 ]; then
  echo "already installed"
else
  if ! apt-cache policy hip-runtime-amd 2>/dev/null | grep -qE 'Candidate: [0-9]'; then
    die "AMD's ROCm apt repository is not configured. Add it first (tested with ROCm 6.4):
  https://rocm.docs.amd.com/projects/install-on-linux/en/latest/install/install-methods/package-manager-index.html
Only the repository is needed: this script installs just the packages it uses."
  fi
  echo "installing (needs sudo): ${MISSING[*]}"
  sudo apt-get update
  sudo apt-get install -y "${MISSING[@]}"
fi

step "5/9 Adding $USER to render and video groups"
NEED_RELOGIN=0
for g in render video; do
  if ! id -nG "$USER" | tr ' ' '\n' | grep -qx "$g"; then
    sudo usermod -aG "$g" "$USER"
    NEED_RELOGIN=1
  fi
done
echo "ok"

if [ ${#BUILD_ARCHS[@]} -gt 0 ]; then
  [ -x "$HIPCC" ] || die "hipcc not found at $HIPCC after install."

  step "6/9 Getting Blender $BLENDER_VERSION source"
  if [ -f "$SRC_DIR/intern/cycles/kernel/device/hip/kernel.cpp" ]; then
    echo "already at $SRC_DIR"
  else
    rm -rf "$SRC_DIR"
    mkdir -p "$SRC_ROOT"
    git clone --depth 1 --branch "v$BLENDER_VERSION" \
        https://projects.blender.org/blender/blender.git "$SRC_DIR"
  fi
  CYCLES_SRC=$SRC_DIR/intern/cycles

  for p in "$ROOT_DIR"/patches/*.patch; do
    [ -f "$p" ] || continue
    if git -C "$SRC_DIR" apply --reverse --check "$p" 2>/dev/null; then
      echo "patch already applied: $(basename "$p")"
    elif git -C "$SRC_DIR" apply --check "$p" 2>/dev/null; then
      git -C "$SRC_DIR" apply "$p"
      echo "applied patch: $(basename "$p")"
    else
      warn "$(basename "$p") does not apply to $BLENDER_VERSION (code changed?) - skipping"
    fi
  done
else
  step "6/9 Blender source: not needed"
fi

if [ "$USE_SHIM" -eq 1 ]; then
  step "7/9 Building HIP wrapper library"
  # Enum value of hipDeviceAttributeComputeCapabilityMajor, read from this Blender's hipew.h
  PROBE_DIR=$(mktemp -d)
  printf '#include <stdio.h>\n#include "hipew.h"\nint main(){printf("%%d",(int)hipDeviceAttributeComputeCapabilityMajor);}\n' \
      > "$PROBE_DIR/probe.c"
  gcc -I "$SRC_DIR/extern/hipew/include" "$PROBE_DIR/probe.c" -o "$PROBE_DIR/probe"
  ATTR=$("$PROBE_DIR/probe")
  rm -rf "$PROBE_DIR"
  echo "compute-capability attribute id: $ATTR"

  HIP_SO=$(ls /opt/rocm/lib/libamdhip64.so.[0-9]* 2>/dev/null | grep -E '\.so\.[0-9]+$' | head -1)
  [ -n "$HIP_SO" ] || die "libamdhip64 runtime not found in /opt/rocm/lib."
  mkdir -p "$ROOT_DIR/lib"
  gcc -O2 -shared -fPIC -DHIP_ATTR_COMPUTE_CAPABILITY_MAJOR="$ATTR" \
      "$ROOT_DIR/hip_shim.c" -o "$ROOT_DIR/lib/libamdhip64.so" \
      -Wl,--no-as-needed -L/opt/rocm/lib -l:"$(basename "$HIP_SO")" \
      -Wl,-rpath,/opt/rocm/lib -ldl
  echo "built $ROOT_DIR/lib/libamdhip64.so -> $(basename "$HIP_SO")"
else
  step "7/9 HIP wrapper: not needed"
  rm -rf "$ROOT_DIR/lib"
fi

if [ ${#BUILD_ARCHS[@]} -gt 0 ]; then
  step "8/9 Compiling Cycles kernels: ${BUILD_ARCHS[*]} (a few minutes each, in parallel)"
  BUILD_TMP=$(mktemp -d)
  trap 'rm -rf "$BUILD_TMP"' EXIT
  pids=()
  for a in "${BUILD_ARCHS[@]}"; do
    # Pre-RDNA: -O1, Blender's own workaround for Vega rendering artifacts.
    opt=()
    [ "$(arch_major "$a")" -ge 10 ] || opt=(-O1)
    "$HIPCC" --offload-arch="$a" --genco "$CYCLES_SRC/kernel/device/hip/kernel.cpp" \
        -D CCL_NAMESPACE_BEGIN= -D CCL_NAMESPACE_END= -D HIPCC -D WITH_NANOVDB \
        -I "$CYCLES_SRC" -Wno-parentheses-equality -Wno-unused-value -ffast-math -std=c++17 \
        "${opt[@]}" -o "$BUILD_TMP/kernel_$a.fatbin" > "$BUILD_TMP/$a.log" 2>&1 &
    pids+=($!)
  done
  for i in "${!BUILD_ARCHS[@]}"; do
    a=${BUILD_ARCHS[$i]}
    if wait "${pids[$i]}"; then
      zstd -q -f -19 "$BUILD_TMP/kernel_$a.fatbin" -o "$KERNEL_LIB/kernel_$a.fatbin.zst"
      : > "$KERNEL_LIB/kernel_$a.fatbin.zst.$MARKER_EXT"
      rm -f "$KERNEL_LIB/kernel_$a.fatbin.zst.$LEGACY_MARKER_EXT"
      echo "installed kernel_$a.fatbin.zst"
    else
      cat "$BUILD_TMP/$a.log" >&2
      die "Kernel build failed for $a."
    fi
  done
else
  step "8/9 Kernels: none needed"
fi

step "9/9 Saving configuration and adding app menu entry"
{
  printf 'BLENDER_VERSION=%s\n' "$BLENDER_VERSION"
  printf 'BLENDER_DIR=%s\n' "$BLENDER_DIR"
  printf 'ARCHS="%s"\n' "${ARCHS[*]}"
  printf 'BUILT_ARCHS="%s"\n' "${BUILD_ARCHS[*]}"
  printf 'USE_SHIM=%s\n' "$USE_SHIM"
} > "$ROOT_DIR/installed.conf"

mkdir -p "$HOME/.local/share/applications"
rm -f "$HOME/.local/share/applications/blender-amd.desktop"    # old name
cat > "$HOME/.local/share/applications/blender-amd-gpu.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Blender $BLENDER_VERSION (AMD GPU)
Comment=Blender with Cycles HIP rendering on your AMD GPU
Exec=$ROOT_DIR/blender-amd %f
Icon=$BLENDER_DIR/blender.svg
Terminal=false
Categories=Graphics;3DGraphics;
MimeType=application/x-blender;
StartupWMClass=Blender
EOF
echo "ok"

step "Setup complete"
if [ "$NEED_RELOGIN" -eq 1 ]; then
  echo "You were added to the render/video groups: LOG OUT AND BACK IN (or reboot) first."
fi
echo "Test it:         $ROOT_DIR/test.sh"
echo "Start Blender:   $ROOT_DIR/blender-amd   (or 'Blender (AMD GPU)' in the app menu)"
echo "Then: Preferences > System > Cycles Render Devices > HIP > tick the GPU,"
echo "      and set Render Properties > Device to GPU Compute."

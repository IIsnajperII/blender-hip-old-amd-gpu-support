#!/bin/bash
# vega-cycles-hip: Cycles GPU (HIP) rendering on AMD Vega GPUs with official Blender 4.3+.
#
#   1. Installs AMD's HIP compiler + runtime (ROCm) via apt
#   2. Adds you to the render/video groups (GPU compute access)
#   3. Downloads + verifies official Blender (or reuses a tarball in ~/Downloads)
#   4. Downloads the matching Blender source and applies the fixes in patches/
#   5. Builds the HIP wrapper library that lets Blender accept the Vega GPU
#   6. Compiles the Cycles kernel for your GPU and adds it to Blender
#   7. Adds a "Blender (Vega GPU)" entry to your app menu
#
# Usage:  ./setup.sh                          # Blender 5.3.1, gfx900 (Vega 56/64)
#         BLENDER_VERSION=5.3.1 ./setup.sh    # pick a Blender version
#         ARCH=gfx906 ./setup.sh              # Radeon VII / Instinct MI50 (untested)
# Safe to re-run.
set -euo pipefail

BLENDER_VERSION=${BLENDER_VERSION:-5.3.1}
ARCH=${ARCH:-gfx900}
VEGA_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
APPS_DIR=${APPS_DIR:-$HOME/apps}
SRC_ROOT=${SRC_ROOT:-$HOME/build}
BLENDER_DIR=$APPS_DIR/blender-$BLENDER_VERSION-linux-x64
SRC_DIR=$SRC_ROOT/blender-$BLENDER_VERSION
SERIES=${BLENDER_VERSION%.*}               # 5.3.1 -> 5.3
TARBALL_NAME=blender-$BLENDER_VERSION-linux-x64.tar.xz
RELEASE_URL=https://download.blender.org/release/Blender$SERIES
HIPCC=/opt/rocm/bin/hipcc

step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "Run as your normal user, not root (sudo is used where needed)."
command -v apt-get >/dev/null || die "Only Debian/Ubuntu (apt) is supported by this script."
lspci -nn 2>/dev/null | grep -qiE 'vga.*\[1002:' || echo "WARNING: no AMD GPU found by lspci." >&2

step "1/7 Installing ROCm HIP compiler and runtime"
PKGS=(hipcc hip-dev hip-runtime-amd rocm-llvm rocm-device-libs git gcc zstd xz-utils curl)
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
[ -x "$HIPCC" ] || die "hipcc not found at $HIPCC after install."

step "2/7 Adding $USER to render and video groups"
NEED_RELOGIN=0
for g in render video; do
  if ! id -nG "$USER" | tr ' ' '\n' | grep -qx "$g"; then
    sudo usermod -aG "$g" "$USER"
    NEED_RELOGIN=1
  fi
done
echo "ok"

step "3/7 Getting Blender $BLENDER_VERSION"
if [ -x "$BLENDER_DIR/blender" ]; then
  echo "already at $BLENDER_DIR"
else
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

step "4/7 Getting Blender $BLENDER_VERSION source"
if [ -f "$SRC_DIR/intern/cycles/kernel/device/hip/kernel.cpp" ]; then
  echo "already at $SRC_DIR"
else
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_ROOT"
  git clone --depth 1 --branch "v$BLENDER_VERSION" \
      https://projects.blender.org/blender/blender.git "$SRC_DIR"
fi
CYCLES_SRC=$SRC_DIR/intern/cycles

for p in "$VEGA_DIR"/patches/*.patch; do
  [ -f "$p" ] || continue
  if git -C "$SRC_DIR" apply --reverse --check "$p" 2>/dev/null; then
    echo "patch already applied: $(basename "$p")"
  elif git -C "$SRC_DIR" apply --check "$p" 2>/dev/null; then
    git -C "$SRC_DIR" apply "$p"
    echo "applied patch: $(basename "$p")"
  else
    echo "WARNING: $(basename "$p") does not apply to $BLENDER_VERSION (code changed?) - skipping" >&2
  fi
done

step "5/7 Building HIP wrapper library"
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
mkdir -p "$VEGA_DIR/lib"
gcc -O2 -shared -fPIC -DHIP_ATTR_COMPUTE_CAPABILITY_MAJOR="$ATTR" \
    "$VEGA_DIR/vega_shim.c" -o "$VEGA_DIR/lib/libamdhip64.so" \
    -Wl,--no-as-needed -L/opt/rocm/lib -l:"$(basename "$HIP_SO")" \
    -Wl,-rpath,/opt/rocm/lib -ldl
echo "built $VEGA_DIR/lib/libamdhip64.so -> $(basename "$HIP_SO")"

step "6/7 Compiling Cycles kernel for $ARCH (a few minutes, one CPU core)"
BUILD_TMP=$(mktemp -d)
trap 'rm -rf "$BUILD_TMP"' EXIT
time "$HIPCC" --offload-arch="$ARCH" --genco "$CYCLES_SRC/kernel/device/hip/kernel.cpp" \
    -D CCL_NAMESPACE_BEGIN= -D CCL_NAMESPACE_END= -D HIPCC -D WITH_NANOVDB \
    -I "$CYCLES_SRC" -Wno-parentheses-equality -Wno-unused-value -ffast-math -std=c++17 \
    -O1 -o "$BUILD_TMP/kernel_$ARCH.fatbin"
zstd -q -f -19 "$BUILD_TMP/kernel_$ARCH.fatbin" -o "$KERNEL_LIB/kernel_$ARCH.fatbin.zst"
echo "installed $KERNEL_LIB/kernel_$ARCH.fatbin.zst"

# Remember what was installed, for blender-vega and test.sh
printf 'BLENDER_VERSION=%s\nARCH=%s\nBLENDER_DIR=%s\n' "$BLENDER_VERSION" "$ARCH" "$BLENDER_DIR" \
    > "$VEGA_DIR/installed.conf"

step "7/7 Adding app menu entry"
mkdir -p "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/blender-vega.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Blender $BLENDER_VERSION (Vega GPU)
Comment=Blender with Cycles HIP rendering on AMD Vega
Exec=$VEGA_DIR/blender-vega %f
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
echo "Test it:         $VEGA_DIR/test.sh"
echo "Start Blender:   $VEGA_DIR/blender-vega   (or 'Blender (Vega GPU)' in the app menu)"
echo "Then: Preferences > System > Cycles Render Devices > HIP > tick the GPU,"
echo "      and set Render Properties > Device to GPU Compute."

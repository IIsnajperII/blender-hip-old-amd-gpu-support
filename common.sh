# Shared helpers for setup.sh and blender-amd (sourced, not run).

# Print the architecture (e.g. gfx900, gfx1030) of every AMD GPU, one per line.
# Read from the amdgpu kernel driver, so it works before ROCm is installed.
detect_gpu_archs() {
  local f v
  for f in /sys/class/kfd/kfd/topology/nodes/*/properties; do
    [ -r "$f" ] || continue
    v=$(awk '$1 == "gfx_target_version" {print $2}' "$f")
    [ -n "$v" ] && [ "$v" != 0 ] || continue          # 0 = CPU node
    # major*10000 + minor*100 + stepping; stepping is written in hex (gfx90c = 9,0,12)
    printf 'gfx%d%d%x\n' $((v / 10000)) $((v / 100 % 100)) $((v % 100))
  done | sort -u
}

# Major GFX version of an arch name: gfx803 -> 8, gfx90a -> 9, gfx1033 -> 10.
arch_major() {
  local n=${1#gfx}
  if [ ${#n} -le 3 ]; then echo "${n:0:1}"; else echo "${n:0:2}"; fi
}

# Why an arch can't be supported (empty output = no known blocker).
arch_unsupported_reason() {
  case "$1" in
    gfx6*|gfx7*)       echo "GCN 1/2 GPUs are not supported by ROCm" ;;
    gfx802|gfx805)     echo "the Cycles kernel exceeds this chip's register limit (fails to compile)" ;;
    gfx1037)           echo "not a target known to the ROCm compiler" ;;
  esac
}

# Human-readable family for messages.
arch_family() {
  case "$1" in
    gfx6*|gfx7*)       echo "GCN 1/2 (HD 7000, R7/R9 200/300)" ;;
    gfx801)            echo "Carrizo APU - experimental" ;;
    gfx802|gfx805)     echo "Tonga / Iceland" ;;
    gfx803)            echo "Polaris / Fiji - experimental" ;;
    gfx900|gfx901)     echo "Vega 56/64" ;;
    gfx902|gfx903|gfx909|gfx90c) echo "Vega APU" ;;
    gfx904|gfx905)     echo "Vega 12/20" ;;
    gfx906|gfx907)     echo "Radeon VII / Instinct MI50/60" ;;
    gfx908|gfx90a|gfx94*|gfx95*) echo "Instinct (CDNA)" ;;
    gfx10*)            echo "RDNA 1/2" ;;
    gfx11*)            echo "RDNA 3" ;;
    gfx12*)            echo "RDNA 4" ;;
    *)                 echo "unknown" ;;
  esac
}

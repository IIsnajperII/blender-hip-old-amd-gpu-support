#!/bin/bash
# Self-test: renders a solid cube and a volume cube on the GPU, and the volume on the CPU,
# then checks the GPU and CPU volume images match.
set -u
VEGA_DIR=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
OUT=$(mktemp -d)
fail=0

run() {  # name device material
  local log=$OUT/$1.log
  printf '%-14s' "$1"
  if timeout 600 "$VEGA_DIR/blender-vega" -b --factory-startup \
       -P "$VEGA_DIR/tests/render_test.py" -- "$2" "$3" "$OUT/$1.png" >"$log" 2>&1 \
     && grep -q RENDER_OK "$log"; then
    echo "ok"
  else
    echo "FAILED"
    grep -E 'HIP_DEVICES|Memory access fault|rror' "$log" | head -5 | sed 's/^/    /'
    fail=1
  fi
}

run gpu_solid  GPU solid
run gpu_volume GPU volume
run cpu_volume CPU volume

if [ $fail -eq 0 ]; then
  printf '%-14s' "gpu_vs_cpu"
  # Mean absolute difference of the two volume renders (0-255 scale), using Blender's Python.
  DIFF=$("$VEGA_DIR/blender-vega" -b --factory-startup --python-expr "
import bpy
a = bpy.data.images.load('$OUT/gpu_volume.png').pixels[:]
b = bpy.data.images.load('$OUT/cpu_volume.png').pixels[:]
print('DIFF=%.3f' % (255 * sum(abs(x - y) for x, y in zip(a, b)) / len(a)))
" 2>/dev/null | sed -n 's/^DIFF=//p')
  if [ -n "$DIFF" ] && awk "BEGIN{exit !($DIFF < 2.0)}"; then
    echo "ok (mean difference $DIFF / 255)"
  else
    echo "FAILED (mean difference ${DIFF:-?} / 255)"
    fail=1
  fi
fi

if [ $fail -eq 0 ]; then
  echo "All tests passed."
  rm -rf "$OUT"
else
  echo "Some tests failed. Logs kept in $OUT"
fi
exit $fail

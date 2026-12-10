/* Vega shim for Blender Cycles HIP.
 * Blender 4.3+ rejects GPUs whose compute capability major < 10 (Vega = 9.0).
 * This library is loaded by Blender in place of libamdhip64.so. It reports
 * compute major 10 for Vega, and every other HIP call falls through to the
 * real ROCm runtime (linked as a dependency). The real arch name (gfx900)
 * is untouched, so Blender loads kernel_gfx900.fatbin.zst. */
#define _GNU_SOURCE
#include <dlfcn.h>

#ifndef HIP_ATTR_COMPUTE_CAPABILITY_MAJOR
#  define HIP_ATTR_COMPUTE_CAPABILITY_MAJOR 23 /* from Blender's hipew.h (setup.sh passes it) */
#endif

typedef int (*get_attr_fn)(int *, int, int);

int hipDeviceGetAttribute(int *pi, int attrib, int dev)
{
  static get_attr_fn real = 0;
  if (!real) {
    real = (get_attr_fn)dlsym(RTLD_NEXT, "hipDeviceGetAttribute");
    if (!real) return 1; /* hipErrorInvalidValue */
  }
  int err = real(pi, attrib, dev);
  if (err == 0 && attrib == HIP_ATTR_COMPUTE_CAPABILITY_MAJOR && *pi == 9) {
    *pi = 10;
  }
  return err;
}

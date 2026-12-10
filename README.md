# vega-cycles-hip

GPU rendering in **Cycles** with current official Blender releases on Linux for **AMD cards Blender no longer supports**: Vega (RX Vega 56/64, Radeon VII, Vega APUs) and, experimentally, Polaris (RX 470–590). It also covers newer chips Blender doesn't ship a kernel for (e.g. Steam Deck `gfx1033`).

Blender dropped pre-RDNA GPUs from Cycles HIP rendering in 4.3 ([announcement](https://devtalk.blender.org/t/cycles-remove-support-of-amd-vega-gpus-for-4-3-and-onwards/37336)). These scripts bring them back for your own install **without recompiling or patching Blender itself**: you keep the official binary from blender.org and add a GPU kernel built for your card. Everything is detected automatically.

> **Unofficial.** Not affiliated with or supported by the Blender Foundation or AMD. Blender removed these GPUs because of compiler bugs; some scenes may still crash or render incorrectly. Check important renders against CPU. Don't report bugs found with this setup to Blender.

## GPU support

`setup.sh` reads each GPU's architecture from the kernel driver and does only what that GPU needs:

| GPUs | Arch | What setup does | Status |
|---|---|---|---|
| RX Vega 56 / 64 | `gfx900` | kernel + wrapper | **Tested** (RX Vega 56) |
| Radeon VII, Instinct MI50/60 | `gfx906` | kernel + wrapper | Kernel compiles, untested on hardware |
| Vega APUs (Ryzen 2000–5000G/U) | `gfx902`, `gfx90c` | kernel + wrapper | Kernel compiles, untested on hardware |
| Instinct MI100 / MI200 | `gfx908`, `gfx90a` | kernel + wrapper | Untested |
| RX 470–590, Fury, 380 (Polaris/GCN3) | `gfx80x` | kernel + wrapper | **Experimental**: kernel compiles; needs PCIe atomics, ROCm support is unofficial |
| RDNA chips without an official kernel (e.g. Steam Deck) | e.g. `gfx1033` | kernel only | Kernel compiles, untested on hardware |
| RX 5000 and newer with official support | `gfx1010`+ | nothing to build (installs HIP runtime) | Works with official Blender |

Tested setup: RX Vega 56, Blender 5.3.1, ROCm 6.4.4, Ubuntu 24.04. Surfaces, volumes and denoising (OIDN on CPU) work. Reports for other cards are very welcome: please include `./test.sh` output.

## Requirements

- Debian/Ubuntu (the script uses `apt`), amdgpu kernel driver
- AMD's ROCm apt repository configured. Only the repository is needed: the script installs just the packages it uses (`hip-runtime-amd`, plus `hipcc`, `hip-dev`, `rocm-llvm`, `rocm-device-libs` if it has to build kernels). See [AMD's install guide](https://rocm.docs.amd.com/projects/install-on-linux/en/latest/install/install-methods/package-manager-index.html).
- About 3 GB of disk space for ROCm, plus about 1.5 GB for Blender and its source

## Install

```bash
git clone https://github.com/IIsnajperII/vega-cycles-hip.git
cd vega-cycles-hip
./setup.sh
```

If setup added you to the `render` group, **log out and back in** (or reboot). Then:

```bash
./test.sh                       # renders on GPU and CPU and compares them
./blender-vega                  # start Blender (also "Blender (AMD GPU)" in your app menu)
```

In Blender: **Preferences → System → Cycles Render Devices → HIP**, tick your GPU, then set **Render Properties → Device → GPU Compute**.

Always start Blender through `blender-vega` or the menu entry. It checks the setup is complete, warns if your GPU has changed since setup, and loads the wrapper when needed.

### Options

| Variable | Default | Meaning |
|---|---|---|
| `BLENDER_VERSION` | `5.3.1` | Blender release to set up |
| `ARCH` | auto-detected | Override GPU detection, e.g. `ARCH="gfx906"` or `ARCH="gfx900 gfx906"` |
| `APPS_DIR` | `~/apps` | Where Blender is unpacked |
| `SRC_ROOT` | `~/build` | Where the Blender source is cloned |

Re-run `./setup.sh` after changing GPUs. To update Blender: `BLENDER_VERSION=5.4.0 ./setup.sh`. Patches that no longer apply are skipped with a warning.

## How it works

1. **Detection.** Each GPU's `gfx_target_version` is read from `/sys/class/kfd`, so no ROCm is needed to identify the card. A GPU is left alone if Blender already ships a kernel for it.

2. **GPU kernel.** Official Blender ships one precompiled Cycles kernel per supported AMD architecture (`5.x/scripts/addons_core/cycles/lib/kernel_gfx*.fatbin.zst`). For each detected GPU without one, `setup.sh` compiles `kernel_<arch>.fatbin.zst` from the matching Blender source with the same `hipcc` command Blender's build uses, and drops it into that folder. Pre-RDNA chips are built at `-O1`, Blender's own recommended setting for Vega. Kernels built by this script are marked with a `.vega-cycles-hip` file beside them.

3. **Device check.** Blender only accepts GPUs reporting compute capability 10 or higher; Vega reports 9.x and Polaris 8.x. [`vega_shim.c`](vega_shim.c) is a ~20-line library named `libamdhip64.so` that `blender-vega` puts first on `LD_LIBRARY_PATH`. It reports major version 10 for those GPUs and forwards every other call to AMD's real HIP runtime. The real architecture name is unchanged, so Blender loads the right kernel. It is only built and used if a pre-RDNA GPU is present.

4. **Kernel bug fixes** ([`patches/`](patches)). [`0001-volume-denoise-null-read.patch`](patches/0001-volume-denoise-null-read.patch): when a ray hits a volume object's surface, `film_write_denoising_features_surface_volume` reads `denoising_feature_throughput` even when denoising features are off and that buffer was never allocated. The official kernels happen to optimize the read away; in these builds it is a null-pointer read, and any scene with a volume crashes the GPU (`Memory access fault by GPU`). The patch adds the same `PATH_RAY_DENOISING_FEATURES` check the regular surface path already has.

## Troubleshooting

- **HIP doesn't appear in Preferences:** run `./blender-vega --debug-cycles` from a terminal and look for HIP lines. Check `ls -l /dev/kfd` and `groups` (you need `render`).
- **Blender closes during a render:** look for `Memory access fault by GPU` in the terminal and run `journalctl -k --since "-5 min" | grep amdgpu`. Please open an issue with the output, your GPU and a description of the scene.
- **Wrong-looking renders:** compare with a CPU render of the same scene and open an issue with both images.
- **Polaris:** ROCm needs PCIe atomics. If `rocminfo` doesn't list the GPU, this won't work on that system.

## Uninstall

```bash
cd ~/apps/blender-*/*/scripts/addons_core/cycles/lib
for m in *.vega-cycles-hip; do rm -f "$m" "${m%.vega-cycles-hip}"; done
rm ~/.local/share/applications/blender-amd-gpu.desktop
rm -rf ~/build/blender-<version>       # Blender source
```
Then delete this folder. Remove the ROCm packages with `apt` if nothing else uses them.

## License

Scripts and `vega_shim.c`: MIT, see [LICENSE](LICENSE). The files in `patches/` modify Cycles, which is licensed under Apache-2.0. Blender is a trademark of the Blender Foundation.

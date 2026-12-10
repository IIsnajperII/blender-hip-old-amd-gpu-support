# Blender HIP support for old AMD GPUs

**Cycles GPU rendering for AMD cards that Blender dropped**: RX Vega 56 / 64, Radeon VII, Ryzen Vega APUs and, experimentally, Polaris (RX 470 / 480 / 570 / 580 / 590), with current official Blender releases on Linux.

If Blender 4.3 or newer shows **no HIP device** for your AMD card, or says *"HIP backend requires AMD RDNA graphics card or up"*, this is for you. Blender removed pre-RDNA GPUs from Cycles in 4.3 ([announcement](https://devtalk.blender.org/t/cycles-remove-support-of-amd-vega-gpus-for-4-3-and-onwards/37336)). This project brings them back for your own install **without recompiling or patching Blender**: you keep the official binary from blender.org and add a GPU kernel built for your card. Your GPU is detected automatically.

> **Unofficial.** Not affiliated with or supported by the Blender Foundation or AMD. Blender removed these GPUs because of compiler bugs; some scenes may still crash or render incorrectly. Check important renders against CPU. Don't report bugs found with this setup to Blender.

## Supported cards

**➡ Full list: [SUPPORTED_GPUS.md](SUPPORTED_GPUS.md)**

| Family | Examples | Status |
|---|---|---|
| Vega | RX Vega 56 |  Tested |
| Vega | RX Vega 64, Vega FE, Radeon VII, Ryzen 2000G–5000G APUs, Instinct MI25/50/60/100/200 |  Should work (kernel builds, untested) |
| Polaris / Fiji | RX 460–590, R9 Fury / Nano |  Experimental |
| RDNA without an official kernel | Steam Deck, BC-250 |  Should work |
| RDNA, officially supported | RX 5000 / 6000 / 7000 / 9000 |  Works with official Blender already |
| GCN 1/2, Tonga | HD 7000, R9 200/300 series, R9 380 |  Not supported |

Tested a card? Please [open a GPU report](../../issues/new?template=gpu-report.yml) with your `./test.sh` output.

## Requirements

- Linux with `apt` (Ubuntu, Debian, Mint, Pop!_OS ...) and the amdgpu kernel driver
- AMD's ROCm apt repository configured. Only the repository is needed: the script installs just the packages it uses (`hip-runtime-amd`, plus `hipcc`, `hip-dev`, `rocm-llvm`, `rocm-device-libs` if it has to build kernels). See [AMD's install guide](https://rocm.docs.amd.com/projects/install-on-linux/en/latest/install/install-methods/package-manager-index.html).
- About 3 GB of disk space for ROCm, plus about 1.5 GB for Blender and its source

## Install

```bash
git clone https://github.com/IIsnajperII/blender-hip-old-amd-gpu-support.git
cd blender-hip-old-amd-gpu-support
./setup.sh
```

If setup added you to the `render` group, **log out and back in** (or reboot). Then:

```bash
./test.sh                       # renders on GPU and CPU and compares them
./blender-amd                   # start Blender (also "Blender (AMD GPU)" in your app menu)
```

In Blender: **Preferences → System → Cycles Render Devices → HIP**, tick your GPU, then set **Render Properties → Device → GPU Compute**.

Always start Blender through `blender-amd` or the menu entry. It checks the setup is complete, warns if your GPU has changed since setup, and loads the wrapper when needed.

### Options

| Variable | Default | Meaning |
|---|---|---|
| `BLENDER_VERSION` | `5.3.1` | Blender release to set up |
| `ARCH` | auto-detected | Override GPU detection, e.g. `ARCH="gfx906"` or `ARCH="gfx900 gfx906"` |
| `APPS_DIR` | `~/apps` | Where Blender is unpacked |
| `SRC_ROOT` | `~/build` | Where the Blender source is cloned |

Re-run `./setup.sh` after changing GPUs. To update Blender: `BLENDER_VERSION=5.4.0 ./setup.sh`. Patches that no longer apply are skipped with a warning.

## How it works

1. **Detection.** Each GPU's `gfx_target_version` is read from `/sys/class/kfd`, so no ROCm is needed to identify the card. GPUs Blender already ships a kernel for are left alone. GPUs with a known blocker are skipped with the reason.

2. **GPU kernel.** Official Blender ships one precompiled Cycles kernel per supported AMD architecture (`5.x/scripts/addons_core/cycles/lib/kernel_gfx*.fatbin.zst`). For each detected GPU without one, `setup.sh` compiles `kernel_<arch>.fatbin.zst` from the matching Blender source with the same `hipcc` command Blender's build uses, and drops it into that folder. Pre-RDNA chips are built at `-O1`, Blender's own recommended setting for Vega. Kernels built by this script are marked with a `.blender-hip-old-amd` file beside them.

3. **Device check.** Blender only accepts GPUs reporting compute capability 10 or higher; Vega reports 9.x and Polaris 8.x. [`hip_shim.c`](hip_shim.c) is a ~20-line library named `libamdhip64.so` that `blender-amd` puts first on `LD_LIBRARY_PATH`. It reports major version 10 for those GPUs and forwards every other call to AMD's real HIP runtime. The real architecture name is unchanged, so Blender loads the right kernel. It is only built and used if a pre-RDNA GPU is present.

4. **Kernel bug fixes** ([`patches/`](patches)). [`0001-volume-denoise-null-read.patch`](patches/0001-volume-denoise-null-read.patch): when a ray hits a volume object's surface, `film_write_denoising_features_surface_volume` reads `denoising_feature_throughput` even when denoising features are off and that buffer was never allocated. The official kernels happen to optimize the read away; in these builds it is a null-pointer read, and any scene with a volume crashes the GPU (`Memory access fault by GPU`). The patch adds the same `PATH_RAY_DENOISING_FEATURES` check the regular surface path already has.

## Troubleshooting

- **HIP doesn't appear in Preferences:** run `./blender-amd --debug-cycles` from a terminal and look for HIP lines. Check `ls -l /dev/kfd` and `groups` (you need `render`).
- **Blender closes during a render:** look for `Memory access fault by GPU` in the terminal and run `journalctl -k --since "-5 min" | grep amdgpu`. Please open an issue with the output, your GPU and a description of the scene.
- **Wrong-looking renders:** compare with a CPU render of the same scene and open an issue with both images.
- **Polaris:** ROCm needs PCIe atomics. If `rocminfo` doesn't list the GPU, this won't work on that system.

## Uninstall

```bash
cd ~/apps/blender-*/*/scripts/addons_core/cycles/lib
for m in *.blender-hip-old-amd *.vega-cycles-hip; do [ -e "$m" ] && rm -f "$m" "${m%.*}"; done
rm ~/.local/share/applications/blender-amd-gpu.desktop
rm -rf ~/build/blender-<version>       # Blender source
```
Then delete this folder. Remove the ROCm packages with `apt` if nothing else uses them.

## License

Scripts and `hip_shim.c`: MIT, see [LICENSE](LICENSE). The files in `patches/` modify Cycles, which is licensed under Apache-2.0. Blender is a trademark of the Blender Foundation.

## Note

Tested to run cycles to run on my old Vega 56 machine, Can't grantee it will work on any other AMD GPU but if something doesn't work let me know and I will try to update the repo to fix it.

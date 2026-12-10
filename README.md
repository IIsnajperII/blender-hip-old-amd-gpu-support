# vega-cycles-hip

GPU rendering in **Cycles** on **AMD Vega** cards (RX Vega 56 / 64) with current official Blender releases on Linux.

Blender dropped Vega from Cycles HIP rendering in 4.3 ([announcement](https://devtalk.blender.org/t/cycles-remove-support-of-amd-vega-gpus-for-4-3-and-onwards/37336)). These scripts bring it back for your own install **without recompiling or patching Blender itself**: you keep the official binary from blender.org and add a GPU kernel built for your card.

> **Unofficial.** Not affiliated with or supported by the Blender Foundation or AMD. Blender removed Vega support because of compiler bugs; some scenes may still crash or render incorrectly. Check important renders against CPU. Don't report bugs found with this setup to Blender.

## Tested

| GPU | Arch | Blender | ROCm | OS |
|---|---|---|---|---|
| RX Vega 56 | gfx900 | 5.3.1 | 6.4.4 | Ubuntu 24.04 |

Working: surfaces, volumes (absorption, scatter, Principled Volume), denoising (OIDN runs on CPU). Not tested yet: HIP-RT, motion blur, hair, subsurface-heavy scenes, viewport rendering on many setups. Reports for other cards and versions are welcome.

Other Vega-family chips (Radeon VII `gfx906`, Vega APUs `gfx90c`) may work with `ARCH=...` but are untested.

## Requirements

- Debian/Ubuntu (the script uses `apt`)
- AMD's ROCm apt repository configured. Only the repository is needed: the script installs just the packages it uses (`hipcc`, `hip-dev`, `hip-runtime-amd`, `rocm-llvm`, `rocm-device-libs`). See [AMD's install guide](https://rocm.docs.amd.com/projects/install-on-linux/en/latest/install/install-methods/package-manager-index.html).
- About 3 GB of disk space for ROCm, plus about 1.5 GB for Blender and its source

## Install

```bash
git clone https://github.com/IIsnajperII/vega-cycles-hip.git
cd vega-cycles-hip
./setup.sh                      # default: Blender 5.3.1, gfx900
```

If setup added you to the `render` group, **log out and back in** (or reboot). Then:

```bash
./test.sh                       # renders on GPU and CPU and compares them
./blender-vega                  # start Blender (also in your app menu)
```

In Blender: **Preferences → System → Cycles Render Devices → HIP**, tick your GPU, then set **Render Properties → Device → GPU Compute**.

Always start Blender through `blender-vega` (or the "Blender (Vega GPU)" menu entry). Launched directly, Blender will not see the GPU.

### Options

| Variable | Default | Meaning |
|---|---|---|
| `BLENDER_VERSION` | `5.3.1` | Blender release to set up |
| `ARCH` | `gfx900` | GPU architecture (`rocminfo \| grep gfx`) |
| `APPS_DIR` | `~/apps` | Where Blender is unpacked |
| `SRC_ROOT` | `~/build` | Where the Blender source is cloned |

To update Blender, re-run with the new version: `BLENDER_VERSION=5.4.0 ./setup.sh`. Patches that no longer apply are skipped with a warning.

## How it works

1. **GPU kernel.** Official Blender ships one precompiled Cycles kernel per AMD architecture (`5.x/scripts/addons_core/cycles/lib/kernel_gfx*.fatbin.zst`), but none for Vega. `setup.sh` compiles `kernel_gfx900.fatbin.zst` from the matching Blender source with the same `hipcc` command Blender's build uses, at `-O1` (Blender's own recommended setting for Vega), and drops it into that folder.

2. **Device check.** Blender only accepts GPUs reporting compute capability 10 or higher; Vega reports 9.0. [`vega_shim.c`](vega_shim.c) is a ~20-line library named `libamdhip64.so` that `blender-vega` puts first on `LD_LIBRARY_PATH`. It reports major version 10 instead of 9 and forwards every other call to AMD's real HIP runtime. The real architecture name (`gfx900`) is unchanged, so Blender loads the right kernel.

3. **Kernel bug fixes** ([`patches/`](patches)). [`0001-volume-denoise-null-read.patch`](patches/0001-volume-denoise-null-read.patch): when a ray hits a volume object's surface, `film_write_denoising_features_surface_volume` reads `denoising_feature_throughput` even when denoising features are off and that buffer was never allocated. The official kernels for other GPUs happen to optimize the read away; on Vega it is a null-pointer read, and any scene with a volume crashes the GPU (`Memory access fault by GPU`). The patch adds the same `PATH_RAY_DENOISING_FEATURES` check the regular surface path already has.

## Troubleshooting

- **HIP doesn't appear in Preferences:** run `./blender-vega --debug-cycles` from a terminal and look for HIP lines. Check `ls -l /dev/kfd` and `groups` (you need `render`).
- **Blender closes during a render:** look for `Memory access fault by GPU` in the terminal and run `journalctl -k --since "-5 min" | grep amdgpu`. Please open an issue with the output and a description of the scene.
- **Wrong-looking renders:** compare with a CPU render of the same scene and open an issue with both images.

## Uninstall

```bash
rm ~/apps/blender-*/*/scripts/addons_core/cycles/lib/kernel_gfx900.fatbin.zst
rm ~/.local/share/applications/blender-vega.desktop
rm -rf ~/build/blender-<version>       # Blender source
```
Then delete this folder. Remove the ROCm packages with `apt` if nothing else uses them.

## License

Scripts and `vega_shim.c`: MIT, see [LICENSE](LICENSE). The files in `patches/` modify Cycles, which is licensed under Apache-2.0. Blender is a trademark of the Blender Foundation.

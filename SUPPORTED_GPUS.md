# Supported AMD GPUs

Status of AMD GPUs with Cycles HIP rendering in **official Blender 5.3** on Linux using this project.

Find your GPU's architecture with:
```bash
cat /sys/class/kfd/kfd/topology/nodes/*/properties | grep gfx_target_version
# 90000 = gfx900, 90012 = gfx90c, 80003 = gfx803, 100300 = gfx1030 ...
```
`./setup.sh` does this automatically.

| Status | Meaning |
|---|---|
| ✅ **Tested** | Confirmed working on real hardware with `./test.sh` |
| 🔧 **Should work** | The Cycles kernel compiles for this chip, but nobody has tested it on hardware yet |
| 🧪 **Experimental** | The kernel compiles, but ROCm support for the chip is unofficial or limited |
| 🟦 **Official** | Supported by official Blender; setup only installs the HIP runtime |
| ❌ **Not supported** | Known blocker, see notes |

## Tested cards

| Card | Arch | Blender | ROCm | OS | Result |
|---|---|---|---|---|---|
| Radeon RX Vega 56 | gfx900 | 5.3.1 | 6.4.4 | Ubuntu 24.04 | ✅ Surfaces, volumes, denoising (OIDN on CPU) |

Tested another card? Please [open a GPU report](../../issues/new?template=gpu-report.yml) with your `./test.sh` output, and it will be added here.

## All cards

### Vega (GCN 5): kernel + wrapper

| Cards | Arch | Status |
|---|---|---|
| RX Vega 56 | gfx900 | ✅ Tested |
| RX Vega 64, Vega 64 Liquid, Vega Frontier Edition, Radeon Pro WX 8200 / WX 9100, Instinct MI25 | gfx900 | 🔧 Same chip as the tested Vega 56 |
| Radeon VII, Radeon Pro VII, Instinct MI50 / MI60 | gfx906 | 🔧 Should work |
| Ryzen APUs with Vega graphics, Raven Ridge / Picasso: Ryzen 2200G, 2400G, 3200G, 3400G, Athlon 200GE / 3000G, Ryzen 2000U / 3000U | gfx902 | 🔧 Should work |
| Ryzen APUs with Vega graphics, Renoir / Lucienne / Cezanne / Barcelo: Ryzen 4000G/U/H, 5600G, 5700G, 5000U/H, 7030U series | gfx90c | 🔧 Should work |
| Instinct MI100 | gfx908 | 🔧 Should work |
| Instinct MI210 / MI250 / MI250X | gfx90a | 🔧 Should work |

APUs share system RAM with the CPU, so expect modest speedups and keep scenes small.

### Polaris / Fiji / Carrizo (GCN 3/4): kernel + wrapper, experimental

| Cards | Arch | Status |
|---|---|---|
| RX 460, 470, 480, 540, 550, 560, 570, 580, 590; Radeon Pro WX 4100 / 5100 / 7100; R9 Fury, Fury X, Nano | gfx803 | 🧪 Experimental |
| Carrizo APUs (AMD A-series 8000 mobile) | gfx801 | 🧪 Experimental |

ROCm dropped official support for these chips, and they need **PCIe atomics** (Ryzen, or Intel Haswell and newer, with the GPU in a CPU-connected slot). If `rocminfo` doesn't list your GPU, they won't work on that system.

### RDNA without an official Blender kernel: kernel only

| Cards | Arch | Status |
|---|---|---|
| Steam Deck (Van Gogh APU) | gfx1033 | 🔧 Should work |
| AMD BC-250 (Cyan Skillfish) | gfx1013 | 🔧 Should work, if ROCm runs on your board |

### Officially supported by Blender

| Cards | Arch | Status |
|---|---|---|
| RX 5500 / 5600 / 5700 series | gfx1010–gfx1012 | 🟦 Official |
| RX 6000 series, Ryzen 6000/7000 APUs (RDNA 2) | gfx1030–gfx1036 | 🟦 Official |
| RX 7000 series, Ryzen 7040/8000 APUs (RDNA 3) | gfx1100–gfx1103 | 🟦 Official |
| Ryzen AI 300 series APUs (RDNA 3.5) | gfx1150–gfx1153 | 🟦 Official |
| RX 9000 series (RDNA 4) | gfx1200–gfx1201 | 🟦 Official |

You don't need this project for these cards. Official Blender only needs the HIP runtime (`hip-runtime-amd`), and `setup.sh` installs just that if you run it.

### Not supported

| Cards | Arch | Reason |
|---|---|---|
| R9 285, R9 380 / 380X, FirePro W7100 (Tonga), Iceland | gfx802, gfx805 | The Cycles kernel needs more scalar registers than these chips allow (compile error) |
| HD 7000, R7 / R9 200 / 300 series except Tonga and Fiji (GCN 1/2) | gfx6xx, gfx7xx | Not supported by ROCm |
| Ryzen 7020 series APUs (Mendocino, Radeon 610M) | gfx1037 | Not a target in the ROCm compiler |
| Pre-GCN (HD 6000 and older) | – | No compute support |

Kernel compile results are for Blender 5.3.1 with ROCm 6.4.4. Other versions may differ.

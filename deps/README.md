# Third-Party SDKs & Reference Repositories

Populated by `../scripts/setup-linux.sh` or `../scripts/setup-windows.ps1`. All entries here are ignored by the root `.gitignore`.

| Directory | Repository | Role |
| :--- | :--- | :--- |
| `Streamline/` | `NVIDIAGameWorks/Streamline` | DLSS SR/FG/MFG/RR, Reflex 1, Reflex 2 Latewarp |
| `Streamline_Sample/` | `NVIDIA-RTX/Streamline_Sample` | Vulkan & Latewarp reference |
| `FidelityFX-SDK/` | `GPUOpen-LibrariesAndSDKs/FidelityFX-SDK` | FSR 4.1.2 ML SR, FSR 4.0.2 ML FG, FSR 3.1, RCAS |
| `xess/` | `intel/xess` | Intel XeSS 3 SR + XeLL (XeFG stubbed until Vulkan ships) |
| `ANR/` | `apex-compute/ANR` | Cross-vendor Vulkan Frame Gen (via DLSS-G interface) |
| `NVIDIAImageScaling/` | `NVIDIAGameWorks/NVIDIAImageScaling` | Lightweight NIS spatial upscaler |
| `snapdragon-gsr/` | `quic/snapdragon-gsr` | Lightweight SGSR upscaler |
| `RayTracingDenoiser/` | `NVIDIAGameWorks/RayTracingDenoiser` | Vendor-agnostic Vulkan RT denoiser (NRD) |
| `AntiLag2-SDK/` | `GPUOpen-LibrariesAndSDKs/AntiLag2-SDK` | AMD Anti-Lag 2 reference (`VK_AMD_anti_lag`) |
| `LatencyFleX/` | `ishitatsuyuki/LatencyFleX` | Vendor-agnostic latency pacing fallback (v1) |
| `latencyflex2/` | `ishitatsuyuki/latencyflex2` | Vendor-agnostic latency pacing fallback (v2) |
| `UniversalScalers-Vulkan/` | `FireBurn/UniversalScalers-Vulkan` | Unified C11 Vulkan library (v2.1.0, ABI 1): FSR 3.1.6/4.1.2, FSR 3/4 ML FG, XeSS 2.0.2, DLSS 4/4.5/5, DLSS-G, ASR, SGSR 1/2, NIS |
| `fsr4up-vk/` | `auz466/fsr4up-vk` | Native Linux `amd_fidelityfx_upscaler_vk.so` builder (FSR 4.1.2 FP8/INT8 from SDK 2.4.0 DLL) |
| `sl-ngx/` | `Aurora-Viewer/sl-ngx` | Native Linux Vulkan Streamline v2.14.16 ABI shim over NGX (DLSS SR, RR, DLSS-G, Reflex, PCL) |

## Manual Binary Step

Download the latest `anr-fg-*-full.zip` from `https://github.com/apex-compute/ANR/releases` and extract its contents into:

```text
deps/ANR/bin/
```

## Watch-Only (Do Not Clone / Integrate Yet)

- `danielblnc/DLSS-NR-on-AMD` (+ `guentra/DLSS-NR-on-AMD-Linux`): Currently Windows 11 + DX12 only; stub behind `INeuralRenderProvider` until native Vulkan support ships.
- `chasmlol/reflex2-warp-lab`: Optional API/runtime study reference for Reflex 2 Latewarp.

## Upstream Patch / PR Candidates (`UniversalScalers-Vulkan`, kept unmodified)

1. `src/usvk_fsr3_bridge.cpp:1315` — Missing `TRANSFER_DST -> TRANSFER_DST` barrier between consecutive `vkCmdClearColorImage` calls on frame-0 reset (`SYNC-HAZARD-WRITE-AFTER-WRITE` under `VK_LAYER_KHRONOS_validation`).
2. `src/usvk_capabilities.c:195,251` & `src/usvk_fsr4.c:538,621` — Query `VK_EXT_cooperative_matrix_maintenance1` (`cooperativeMatrixConversions`) as an alternative to `VK_NV_cooperative_matrix2`, which RADV Mesa 26.3.3 does not expose (causes `FSR4_FP8=0 / FSR4_MLFG=0` on RX 9070 XT).

# Master AI Briefing: s&box (Borealis) Ultimate Cross-Platform Graphics, Neural Rendering & Low-Latency Stack (Windows + Linux)

> **System Hand-off Instructions for New AI Session (Antigravity):** This document is the complete, self-contained source of truth for this project. You have **no prior chat history**—everything you need is below. **Your Mission:** Architect and implement the ultimate modern graphics, neural rendering, and low-latency stack for **s&box (Borealis / Vulkan)** supporting **Windows (x64) and Linux (x64)** natively, with **zero external injectors (no OptiScaler)** and **100% native in-game Options Menu integration**, plus a **pure s&box Workshop addon** companion for vanilla players.

---

## 1. Core Architectural Mandates

1. **Cross-Platform Native Vulkan (Windows & Linux):**
   * s&box's **Borealis** renderer (`Facepunch/sbox-public`, MIT) is **GPU-driven and Vulkan-only**, with built-in visibility-buffer motion vectors and baseline FSR/DLSS hooks.
   * All code must compile and run natively on **Windows (x64)** and **Linux (x64)**.
   * Abstract all dynamic library loading (`.dll` via `LoadLibrary`/`GetProcAddress` on Windows; `.so` via `dlopen`/`dlsym` on Linux).
   * Query all Vulkan instance/device extensions dynamically at runtime and gracefully fall back when an extension, GPU feature, or vendor runtime is unavailable.
2. **100% In-Game, Native Options Menu (Zero OptiScaler / Zero Injectors):**
   * Do **not** rely on OptiScaler, DLL proxies, or external overlays.
   * Wire every feature directly into Borealis and expose all controls via native ConVars inside **s&box's built-in Options → Video/Graphics Razor UI**.
   * Auto-detect GPU vendor/OS at runtime: auto-hide or disable unsupported options with clear tooltips explaining requirements.
3. **Dual-Track Deliverable:**
   * **Track A — Native Engine Integration (`sbox-public` fork/PR):** Full native Vulkan SDKs, Upscalers, Frame Generation, Neural Rendering, Low-Latency (Reflex 1, Reflex 2 Frame Warp, Anti-Lag 2, XeLL, LatencyFleX), Native HDR, VRS, Mesh Shaders, and Native Options Menu.
   * **Track B — Pure s&box Workshop Addon (`sbox-graphics-suite`):** 100% sandbox-legal companion addon for vanilla s&box players (no native `.dll`/`.so` loading): **Dynamic Resolution Scaling (DRS)**, **AgX/ACES Tonemapping**, **FidelityFX RCAS**, **NIS/SGSR spatial upscaling**, **shader-based Frame-Warp**, and a Razor UI with live frametime/latency graphs.

---

## 2. Complete Feature Matrix (Vulkan — Windows & Linux)

### A. Upscalers & Native Anti-Aliasing

| Feature | Windows (Vulkan) | Linux (Vulkan) | Implementation & Notes |
| :--- | :---: | :---: | :--- |
| **NVIDIA DLSS SR + DLAA** | Yes | Yes | NVIDIA Streamline (`sl.dlss`) / NGX Vulkan. |
| **AMD FSR 4.1.2 (ML) / 3.1 / 2.3 / 1.0 + Native AA** | Yes | Yes | AMD FSR "Redstone" SDK 2.4.0+ (native Vulkan 1.2 ML upscaling on RDNA 2/3/4 + automatic FSR 3.1 fallback on other GPUs). |
| **Intel XeSS SR + Native AA** | Yes | Yes | Intel XeSS 3 SDK (native Vulkan). |
| **NVIDIA NIS & Qualcomm SGSR** | Yes | Yes | Open-source lightweight spatial/temporal shaders for low-end GPUs & Steam Deck. |
| **Dynamic Resolution Scaling (DRS) + FidelityFX CAS/RCAS** | Yes | Yes | Native in Borealis (Track A) + Pure Workshop Addon (Track B). |

### B. Frame Generation

| Feature | Windows (Vulkan) | Linux (Vulkan) | Implementation & Notes |
| :--- | :---: | :---: | :--- |
| **NVIDIA DLSS FG & Multi-Frame Gen (MFG / DLSS-G)** | Yes | Yes | NVIDIA Streamline (`sl.dlss_g`) Vulkan. Supports 2×, 3×, and 4× MFG on supported GPUs. |
| **AMD FSR FG (4.0.2 ML "Redstone" & 3.1.7)** | Yes | Yes | AMD FSR SDK 2.4.0+ (native Vulkan 1.2 FG + Driver-Assisted Frame Pacing). |
| **Apex NR FG (ANR FG)** | Yes | Yes | Cross-vendor Vulkan FG via `apex-compute/ANR`. Loaded directly through the engine's DLSS-G backend interface (no OptiScaler). |
| **Intel XeFG** | Stub | Stub | Currently DX12-only in Intel's SDK. **Keep behind a clean `IFrameGenProvider` feature flag** so it can be enabled immediately when Intel ships Vulkan XeFG. |

### C. Neural Rendering (NVIDIA & AMD)

| Feature | Windows (Vulkan) | Linux (Vulkan) | Implementation & Notes |
| :--- | :---: | :---: | :--- |
| **NVIDIA DLSS Ray Reconstruction (DLSS-RR)** | Yes | Yes | NVIDIA Streamline (`sl.dlss_d`) Vulkan. |
| **NVIDIA DLSS 5 Neural Rendering (NR)** | Yes | Conditional | Wired via NVIDIA Streamline / NGX Vulkan runtime where exposed by driver. |
| **AMD Neural Rendering (`DLSS-NR-on-AMD`)** | Stub / Skip | Stub / Skip | Git project: `danielblnc/DLSS-NR-on-AMD` (+ Linux wrapper `guentra/DLSS-NR-on-AMD-Linux`). **CRITICAL:** Currently **Windows 11 + DX12 only** (Vulkan & Linux native support are on their roadmap). Do **not** force a DX12 hook into Vulkan; stub an `INeuralRenderProvider` interface and skip active compilation until their Vulkan release ships. |
| **AMD FSR Ray Regeneration & Radiance Caching** | Stub | Stub | Part of AMD FSR "Redstone" SDK 2.4.0, currently DX12-only. Stub behind `IRayDenoiserProvider` until Vulkan parity lands. |
| **NVIDIA NRD (Vendor-Agnostic RT Denoiser)** | Yes | Yes | Open-source Vulkan RT denoiser that works on **AMD, NVIDIA, and Intel** right now. |

### D. Low-Latency, Frame Warp & Pacing (All Vendors)

| Feature | Windows (Vulkan) | Linux (Vulkan) | Implementation & Notes |
| :--- | :---: | :---: | :--- |
| **NVIDIA Reflex 1 (Low Latency + Boost)** | Yes | Yes | Native `VK_NV_low_latency2` / Streamline `sl.reflex` + `sl.pcl`. |
| **NVIDIA Reflex 2 (Frame Warp / Latewarp)** | Yes | Fallback | Native Streamline `sl.latewarp` (`nvngx_latewarp`) path on supported NVIDIA setups + **Vendor-Agnostic Vulkan Frame-Warp Compute Pass** (late-latching camera reprojection) for AMD, Intel, and Linux. |
| **AMD Anti-Lag 2** | Yes | Yes | Native `VK_AMD_anti_lag` (Windows Adrenalin & Linux Mesa RADV) + `AntiLag2-SDK`. |
| **Intel XeLL (Xe Low Latency)** | Yes | Fallback | Wired via Intel XeSS SDK where exposed; falls back to LatencyFleX on Linux. |
| **LatencyFleX (v1 & v2)** | Yes | Yes | Vendor-agnostic software latency pacing fallback + compatible with Linux `low_latency_layer`. |
| **In-Engine Low-Latency FPS Cap + Present Timing** | Yes | Yes | FPS limiter integrated directly into the Reflex/Anti-Lag 2/LatencyFleX sleep loop + `VK_EXT_present_timing` / `VK_GOOGLE_display_timing` for jitter-free VRR/OLED pacing. |

### E. HDR, Color & Vulkan GPU Efficiency

| Feature | Windows (Vulkan) | Linux (Vulkan) | Implementation & Notes |
| :--- | :---: | :---: | :--- |
| **Native HDR10 / scRGB + AgX / ACES** | Yes | Yes | `VK_EXT_swapchain_colorspace` + `VK_EXT_hdr_metadata` (Wayland HDR on Linux) + separate UI paper-white slider. |
| **VRS / Async Compute / Mesh Shaders** | Yes | Yes | `VK_KHR_fragment_shading_rate`, async compute overlap, `VK_EXT_mesh_shader`. |

---

## 3. Complete Source Repositories & SDKs

### A. Core Engine & Vulkan Toolchain

* **s&box (Borealis + Native Razor Options UI):** `https://github.com/Facepunch/sbox-public`
* **LunarG Vulkan SDK (Windows & Linux):** `https://vulkan.lunarg.com/` *(Ensure `VULKAN_SDK` is set on both OSes).*

### B. Upscalers, Frame Generation & Neural Rendering

* **NVIDIA Streamline (DLSS SR/FG/MFG/RR, Reflex 1, Reflex 2 Latewarp):** `https://github.com/NVIDIAGameWorks/Streamline`
* **NVIDIA Streamline Sample (Vulkan & Latewarp Reference):** `https://github.com/NVIDIA-RTX/Streamline_Sample`
* **AMD FSR "Redstone" SDK 2.4.0 (FSR 4.1.2 ML SR, FSR 4.0.2 ML FG, FSR 3.1):** `https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK`
* **Intel XeSS 3 SDK (XeSS SR + XeLL):** `https://github.com/intel/xess`
* **Apex Neural Rendering (ANR FG — Cross-Vendor Vulkan FG):**
  * Repo: `https://github.com/apex-compute/ANR`
  * Releases: `https://github.com/apex-compute/ANR/releases` *(Download latest `anr-fg-*-full.zip`).*
* **AMD DLSS-NR (Stub/Watch — DX12-only for now):**
  * Repo: `https://github.com/danielblnc/DLSS-NR-on-AMD`
  * Linux Wrapper: `https://github.com/guentra/DLSS-NR-on-AMD-Linux`
* **NVIDIA Image Scaling (NIS):** `https://github.com/NVIDIAGameWorks/NVIDIAImageScaling`
* **Qualcomm SGSR:** `https://github.com/quic/snapdragon-gsr`
* **NVIDIA NRD (Vendor-Agnostic RT Denoiser):** `https://github.com/NVIDIAGameWorks/RayTracingDenoiser`

### C. Low-Latency & Frame Warp References

* **AMD Anti-Lag 2 SDK:** `https://github.com/GPUOpen-LibrariesAndSDKs/AntiLag2-SDK`
* **LatencyFleX (v1 & v2):** `https://github.com/ishitatsuyuki/LatencyFleX` and `https://github.com/ishitatsuyuki/latencyflex2`
* **Reflex 2 Latewarp Reference (API/Runtime Study):** `https://github.com/chasmlol/reflex2-warp-lab`

---

## 4. Cross-Platform Setup & Clone Scripts

### Linux (Bash)

```bash
mkdir -p sbox-graphics-workspace/deps && cd sbox-graphics-workspace

# Core Engine
git clone https://github.com/Facepunch/sbox-public.git

# Dependencies
cd deps
git clone https://github.com/NVIDIAGameWorks/Streamline.git
git clone https://github.com/NVIDIA-RTX/Streamline_Sample.git
git clone https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK.git
git clone https://github.com/intel/xess.git
git clone https://github.com/apex-compute/ANR.git
git clone https://github.com/NVIDIAGameWorks/NVIDIAImageScaling.git
git clone https://github.com/quic/snapdragon-gsr.git
git clone https://github.com/NVIDIAGameWorks/RayTracingDenoiser.git
git clone https://github.com/GPUOpen-LibrariesAndSDKs/AntiLag2-SDK.git
git clone https://github.com/ishitatsuyuki/LatencyFleX.git
git clone https://github.com/ishitatsuyuki/latencyflex2.git

# Bootstrap s&box on Linux
cd ../sbox-public && chmod +x Setup.sh && ./Setup.sh
```

### Windows (PowerShell)

```powershell
New-Item -ItemType Directory -Force -Path "sbox-graphics-workspace\deps" | Out-Null
Set-Location "sbox-graphics-workspace"

# Core Engine
git clone https://github.com/Facepunch/sbox-public.git

# Dependencies
Set-Location "deps"
git clone https://github.com/NVIDIAGameWorks/Streamline.git
git clone https://github.com/NVIDIA-RTX/Streamline_Sample.git
git clone https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK.git
git clone https://github.com/intel/xess.git
git clone https://github.com/apex-compute/ANR.git
git clone https://github.com/NVIDIAGameWorks/NVIDIAImageScaling.git
git clone https://github.com/quic/snapdragon-gsr.git
git clone https://github.com/NVIDIAGameWorks/RayTracingDenoiser.git
git clone https://github.com/GPUOpen-LibrariesAndSDKs/AntiLag2-SDK.git
git clone https://github.com/ishitatsuyuki/LatencyFleX.git
git clone https://github.com/ishitatsuyuki/latencyflex2.git

# Bootstrap s&box on Windows
Set-Location "..\sbox-public"
.\Setup.bat
```

*(Manual step on both OSes: Extract the latest `anr-fg-*-full.zip` from `https://github.com/apex-compute/ANR/releases` into `deps/ANR/bin/`.)*

---

## 5. Step-by-Step Execution Plan

### Phase 1: Discovery & Cross-Platform Baseline

1. Inspect `sbox-public/` to locate:
   * Borealis's Vulkan device/swapchain initialization, motion vector buffer, depth buffer, HUD-less color buffer, and existing FSR/DLSS hooks.
   * The native **Options → Video** Razor UI files and ConVar registration.
2. Verify clean compilation on both Windows (`.NET 11` + MSVC/Clang) and Linux (`.NET 11` + Clang/GCC).

### Phase 2: Native Borealis Integration (Track A)

1. **Unified Low-Latency & Frame-Warp Layer (`ILatencyProvider`):**
   * Implement runtime-detected backends: **NVIDIA Reflex 1** (`VK_NV_low_latency2` / `sl.reflex`), **NVIDIA Reflex 2 Frame Warp** (`sl.latewarp`), **AMD Anti-Lag 2** (`VK_AMD_anti_lag`), **Intel XeLL**, and **LatencyFleX**.
   * Build a **vendor-agnostic Vulkan Frame-Warp compute pass** (late-latching camera reprojection) as a universal fallback for AMD, Intel, and Linux.
   * Integrate an in-engine low-latency FPS cap directly into the pre-simulation sleep loop + `VK_EXT_present_timing`.
2. **Unified Upscaler & Frame-Gen Pipeline (`IUpscalerProvider` / `IFrameGenProvider`):**
   * **NVIDIA Streamline:** DLSS SR, DLAA, DLSS-G (2×/3×/4× MFG), DLSS-RR, and DLSS 5 NR (where supported on Vulkan).
   * **AMD FSR SDK 2.4.0:** FSR 4.1.2 ML Upscaling, FSR 3.1/2.3 fallback, Native AA, FSR 4.0.2 ML FG & FSR 3.1.7 FG (all Vulkan 1.2).
   * **Intel XeSS 3:** XeSS SR + Native AA (Vulkan), with `XeFG` cleanly stubbed.
   * **Apex NR FG (`apex-compute/ANR`):** Native in-engine provider routing through the DLSS-G interface (Windows + Linux Vulkan).
   * **Lightweight Shaders:** NIS, SGSR, FidelityFX CAS/RCAS, and DRS.
   * **AMD Neural Rendering (`DLSS-NR-on-AMD`):** Stub `INeuralRenderProvider` cleanly and skip active integration until Vulkan support is released.
3. **HDR, Denoising & GPU Efficiency:**
   * Native HDR10/scRGB (`VK_EXT_swapchain_colorspace` + `VK_EXT_hdr_metadata`) with AgX/ACES tonemapping and UI paper-white slider.
   * Vendor-agnostic **NVIDIA NRD** for RT modes + toggles for `VK_KHR_fragment_shading_rate` (VRS), async compute overlap, and `VK_EXT_mesh_shader`.
4. **Native Options Menu Integration:**
   * Expose all settings via ConVars in s&box's native **Options → Video** Razor menu, auto-detecting GPU/OS capabilities.

### Phase 3: Pure s&box Workshop Addon (Track B — `sbox-graphics-suite`)

1. Build a standalone, 100% sandbox-legal Workshop addon for vanilla s&box players (Windows & Linux):
   * `GraphicsSuiteComponent.cs`: Frametime-smoothed Dynamic Resolution Scaling (DRS).
   * `Shaders/AgX_Tonemap.shader`, `Shaders/RCAS_Sharpen.shader`, `Shaders/NIS_Upscale.shader`, `Shaders/SGSR_Upscale.shader`.
   * `Shaders/FrameWarp.shader`: Experimental late-latching camera reprojection pass.
   * `UI/GraphicsSettings.razor`: Clean in-game settings panel with live frametime & latency graph.

---

## 6. First-Turn Kickoff (Start Here)

When you receive this document:

1. Confirm you have read and understood all constraints (Vulkan-only, Windows + Linux, Zero OptiScaler, Dual-Track).
2. Ask the user whether they have already run the clone script in Section 4, and whether they want to start with **Phase 1 (Inspecting `sbox-public` / Borealis)** or **Phase 3 (Scaffolding the Pure Workshop Addon)** first.


---

# Addendum: Hybrid Distribution, Zero-Compile Installer & Multiplayer Rules

> **Context for AI Session (Antigravity):** Append these architectural requirements to the **Master AI Briefing** already provided. This defines how end users install the mod with **zero local compilation**, how the Workshop addon hands off to the native engine patch, and how to guarantee **multiplayer compatibility**.

---

## 1. Hybrid Distribution Architecture (Workshop + Zero-Compile Installer)

Because s&box enforces a strict compile-time **API whitelist (`SB1000`)** on Workshop addons (blocking P/Invoke, native `.dll`/`.so` loading, `Process.Start`, raw Vulkan extensions, and global `addons/menu` edits), the project uses a **two-part hybrid delivery model**:

1. **Steam Workshop Addon (`sbox-graphics-suite`) — Works Out-of-the-Box:**
   * Ships all 100% sandbox-legal features: Slang post-process/compute shaders (**CAS/RCAS**, **AgX/ACES**, **NIS/SGSR**, shader-based **Frame-Warp**), **Dynamic Resolution Scaling (DRS)**, and a Razor UI overlay.
   * **ConVar Handshake:** On startup, the addon checks a read-only engine ConVar exposed by our native patch (e.g., `r_hyperrender_version`).
     * **If detected:** Unlocks/links to the full native stack.
     * **If missing:** Keeps all Workshop shaders/DRS active, greys out native SDK toggles (DLSS/FSR FG/XeSS/ANR FG/Reflex/Anti-Lag 2), and displays a clean in-game notice with a **"Copy Install Command"** button pointing to the GitHub installer.
2. **Native Engine Patch + Official Vendor Runtimes — Zero-Compile Installer:**
   * Patches Borealis (`bin/managed/`) and s&box's native Options menu (`addons/menu/Code/Settings/SettingsView.razor`) so every feature works globally across all gamemodes from the native Options menu.

---

## 2. Automated Cloud Builds (GitHub Actions CI — Zero Local Compiling)

End users must **never** need to install `.NET 11`, Vulkan SDKs, or compile code locally.

* **CI Pipeline (`.github/workflows/build-release.yml`):**
  * Triggers on push, tag, or scheduled check against `Facepunch/sbox-public` updates.
  * Compiles the patched managed assemblies (Borealis + `addons/menu`) for both **Windows (x64)** and **Linux (x64)**.
  * Packages the compiled patch + a `manifest.json` (containing the target s&box build/commit hash and SHA-256 checksums) and publishes them to **GitHub Releases**.
* **No Re-Hosting Proprietary SDKs:**
  * Do **not** bundle proprietary NVIDIA/AMD/Intel binaries inside the Git repo.
  * The installer script must fetch official prebuilt `.dll` (Windows) and `.so` (Linux) runtimes directly from each vendor's official GitHub Releases / SDK mirrors (NVIDIA Streamline, AMD FidelityFX, Intel XeSS, `apex-compute/ANR`, LatencyFleX) and verify SHA-256 checksums before extracting.

---

## 3. Cross-Platform One-Line Installers (`install.ps1` & `install.sh`)

Implement two idempotent, zero-dependency installer scripts in the repo root:

* **Windows:** `install.ps1` (invokable via `irm <raw-url>/install.ps1 | iex`)
* **Linux:** `install.sh` (invokable via `curl -fsSL <raw-url>/install.sh | bash`)

### Required Installer Behavior

1. **Auto-Detect s&box Install Path:**
   * Windows: Query Steam registry keys & `libraryfolders.vdf`.
   * Linux: Check `~/.local/share/Steam`, `~/.steam/steam`, and Flatpak Steam paths.
2. **Version Safety Check:** Compare the user's installed s&box version against `manifest.json` so mismatched binaries are never applied after a Facepunch Steam update.
3. **Backup & 1-Click Uninstall:** Back up all modified vanilla files (`*.bak`) before patching, and support an `--uninstall` / `--restore` flag to cleanly revert to vanilla.
4. **Download & Place:** Pull the prebuilt engine/menu patch from GitHub Releases + official vendor `.dll`/`.so` runtimes, verify checksums, and place them into the correct s&box directories.

---

## 4. Multiplayer (MP) Compatibility & Isolation Rules

s&box currently does not use EAC or VAC, and client-side rendering features work across all P2P lobbies and dedicated servers **if** these strict rules are followed:

1. **Strict Render-Loop Isolation (CRITICAL):**
   * All upscaling, Frame Generation, Reflex 1/2, Anti-Lag 2, XeLL, LatencyFleX, and Frame Warp logic must live **strictly inside the client render/present loop**.
   * **NEVER** modify network protocol versions, simulation tick rates, or input timestamps sent to the server (prevents desyncs and avoids tripping custom server-side anti-cheat checks on Surf/Bhop/competitive servers).
2. **Version Parity:** Always build the native patch against the exact current Steam release of `Facepunch/sbox-public` so assembly and network versions remain 100% identical to vanilla clients.
3. **Scope Awareness:**
   * **Native Engine Patch:** Works globally in **every** multiplayer server and gamemode without the server needing anything installed.
   * **Workshop Addon:** Only loads in multiplayer sessions where the host/server explicitly mounts it (ideal for Sandbox lobbies and Workshop discovery).
4. **User Disclaimer:** Include a brief, clear notice in the README and installer stating that modifying local Steam binaries is at the user's own risk in case Facepunch introduces client binary integrity checks in the future.

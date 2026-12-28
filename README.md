# s&box (Borealis) Graphics, Neural Rendering & Low-Latency Workspace

Cross-platform (Windows x64 + Linux x64), native Vulkan graphics stack for **s&box (Borealis)** with **zero external injectors (no OptiScaler)** and full native **Options → Video** integration, plus a pure sandbox-legal Workshop companion addon.

> Source of truth: [docs/MASTER_BRIEFING.md](docs/MASTER_BRIEFING.md)

## Workspace Layout

```text
Work/
├── README.md                  # This overview
├── .gitignore                 # Ignores cloned engine/SDK trees and build outputs
├── docs/
│   └── MASTER_BRIEFING.md     # Current self-contained project specification
├── scripts/
│   ├── setup-linux.sh         # Idempotent clone + optional bootstrap (Linux)
│   └── setup-windows.ps1      # Idempotent clone + optional bootstrap (Windows)
├── deps/                      # External Vulkan SDKs & reference repos
│   └── README.md              # Repository inventory & manual ANR FG binary note
├── sbox-graphics-suite/       # Track B: Pure s&box Workshop addon (sandbox-legal)
│   └── README.md
└── sbox-public/               # Track A: Created when setup script clones s&box
```

## Dual-Track Deliverables

- **Track A — Native Engine Integration (`sbox-public` / Borealis):**
  DLSS SR/DLAA/FG/MFG/RR (+ conditional DLSS 5 NR), AMD FSR 4.1.2 ML / 3.1 / FG, Intel XeSS 3 SR (XeFG stubbed), Apex NR FG (`ANR`), NIS, SGSR, FidelityFX CAS/RCAS, DRS, NVIDIA NRD, Reflex 1/2 (+ vendor-agnostic Frame-Warp fallback), Anti-Lag 2, XeLL, LatencyFleX, native HDR10/scRGB + AgX/ACES, VRS, async compute, and mesh shaders—all exposed via native ConVars in **Options → Video**.
- **Track B — Pure Workshop Addon (`sbox-graphics-suite`):**
  100% sandbox-legal (`SB1000`-compliant) C# + Slang + Razor addon for vanilla s&box players: DRS, AgX/ACES tonemapping, RCAS, NIS/SGSR, shader-based Frame-Warp, live frametime/latency graphs, and a `r_hyperrender_version` ConVar handshake that unlocks/links to the native patch when installed.

## Distribution, CI & Multiplayer Rules (Planned)

- **Zero-Compile End-User Install:** Automated GitHub Actions workflow (`.github/workflows/build-release.yml`) builds patched Borealis + `addons/menu` assemblies for Windows (x64) and Linux (x64) with a SHA-256 `manifest.json`.
- **No Re-Hosted Vendor SDKs:** Root installers (`install.ps1` / `install.sh`) fetch official vendor `.dll`/`.so` runtimes directly from upstream releases, verify SHA-256 checksums, check s&box version parity, create `*.bak` backups, and support `--uninstall` / `--restore`.
- **Multiplayer Safety:** All rendering/latency logic stays strictly inside the client render/present loop (no network protocol, tick rate, or input timestamp changes).

> **Disclaimer:** Modifying local Steam binaries with the native patch is at the user's own risk in case Facepunch introduces client binary integrity checks in the future.

## Quick Start

### Linux
```bash
./scripts/setup-linux.sh            # Clone sbox-public and deps/
./scripts/setup-linux.sh --bootstrap # Also run sbox-public/Setup.sh
```

### Windows (PowerShell)
```powershell
.\scripts\setup-windows.ps1            # Clone sbox-public and deps\
.\scripts\setup-windows.ps1 -Bootstrap # Also run sbox-public\Setup.bat
```

Manual step on both OSes: extract the latest `anr-fg-*-full.zip` from
`https://github.com/apex-compute/ANR/releases` into `deps/ANR/bin/`.

## Current Environment Notes (Linux)

- Free disk space: ~657 GB available.
- Found: `git`, `clang`, `gcc`, `g++`, `cmake`, `ninja`, `python3`, `vulkaninfo`, `vkcube`, `glslangValidator`, `glslc`, `spirv-val`, and `/usr/include/vulkan/` headers.
- Missing / unset: `dotnet` (s&box requires `.NET 11 SDK` to compile) and `VULKAN_SDK` env var (unset; LunarG SDK recommended if targeting the latest extension headers).

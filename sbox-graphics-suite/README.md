# sbox-graphics-suite (Track B — Pure Workshop Addon)

100% sandbox-legal (`SB1000`-compliant) s&box Workshop companion addon for vanilla players on Windows and Linux (no native `.dll`/`.so` loading, no P/Invoke, no `Process.Start`, no injectors).

Planned deliverables (see [../docs/MASTER_BRIEFING.md](../docs/MASTER_BRIEFING.md)):

- `GraphicsSuiteComponent.cs` — Frametime-smoothed Dynamic Resolution Scaling (DRS)
- `Shaders/AgX_Tonemap.shader` — AgX / ACES tonemapping
- `Shaders/RCAS_Sharpen.shader` — FidelityFX RCAS sharpening
- `Shaders/NIS_Upscale.shader` — NVIDIA Image Scaling spatial upscaler
- `Shaders/SGSR_Upscale.shader` — Qualcomm SGSR spatial upscaler
- `Shaders/FrameWarp.shader` — Experimental late-latching camera reprojection pass
- `UI/GraphicsSettings.razor` — In-game settings panel with live frametime & latency graphs + `r_hyperrender_version` ConVar handshake (unlocks native stack if detected; otherwise greys out native toggles with a **Copy Install Command** button)

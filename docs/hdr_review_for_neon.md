# Priority #2 HDR Changes Review (Post-`10:46:02` `hr_hdr_probe`)

This document summarizes every change made after the `10:46:02` `hr_hdr_probe` baseline on `flatgrass` so **Neon** can audit the math, pipeline assumptions, and open edge cases before we commit & push Priority #2.

- **Hardware / Env:** AMD Radeon RX 9070 XT (RADV GFX1201), Mesa 26.3.3-arch3.1, KDE Plasma 6 Wayland (`SDL_VIDEODRIVER=wayland`)
- **Repos (both uncommitted locally):**
  - `sbox-public` (`hyperrender`, base commit `676adfc6a`)
  - `sbox-hyperrender` (`main`, base commit `e23c7bb`)
- **Upstream `deps/UniversalScalers-Vulkan`:** strictly unmodified (`git status --short` empty).

---

## 1. Starting Point: `10:46:02` `hr_hdr_probe` (`flatgrass` dark brick corner)

```text
[HR_HDR_PROBE] 2259x1271 RGBA16161616F cs=Hdr10 tm=Default debug=0 encode=False uberEffects=0x300 exposure=3.000 paperWhite=203 peak=1000 n=16407 bad=0 neg=0 <=0.01=3.2% >1.0=5.1%
  R: min=0.0015 p5=0.0096 med=0.0445 p95=1.1523 max=8.6172
  G: min=0.0016 p5=0.0123 med=0.0584 p95=0.9980 max=8.2891
  B: min=0.0019 p5=0.0146 med=0.0729 p95=0.8369 max=8.8594
  L: min=0.0016 p5=0.0121 med=0.0567 p95=1.0058 max=8.3453
```

**Conclusion from `hr_hdr_probe` + `hr_hdr_debug 1/2`:**
- Zero remaining linear → sRGB double-gamma in `BorealisVulkanWindow.target` (`encode=False`, `uberEffects=0x300`, `bad=0`, `neg=0`, `5.1% > 1.0`).
- Deepest brick crevice was already pure black (`<= 0.01`) in `hr_hdr_debug 2`; shadowed wall was blue (`0.01–0.05`); sunlit floor was green (`1.0–4.0`); specular metal on physgun was red (`> 4.0`).

---

## 2. Changes Made Since `10:46:02`

### A. Replaced flat linear `Default` HDR tonemapper with Peak-Aware `tonemapHableHdr`
- **File:** `native/hyperrender_native/shaders/hdr_encode.comp` (recompiled to `hdr_encode_spv.h`, `4019` words, `glslc --target-env=vulkan1.3 -O` + `spirv-val` clean; ABI currently `5u`).
- **Why:** Our previous `Default` (`tonemapMode == 3u`) used `hdrSoftRolloff`, which is linear `1:1` below `1.0`. Under `exposure=3.000`, it output `2.6×–17×` brighter shadows/midtones than stock s&box SDR `HableFilmic` (`pp_uber.shader`), making dark brick shadows look lit grey.
- **GLSL implementation (`tonemapMode == 3u`):**
  ```glsl
  vec3 uncharted2Partial(vec3 x) {
      const float A = 0.15, B = 0.50, C = 0.10, D = 0.20, E = 0.02, F = 0.30;
      return ((x * (A * x + C * B) + D * E) / (x * (A * x + B) + D * F)) - E / F;
  }

  vec3 tonemapHableHdr(vec3 color, float maxRatio) {
      vec3 c = max(color, vec3(0.0));
      float wSdr = uncharted2Partial(vec3(11.2)).x;
      vec3 ySdr = clamp(uncharted2Partial(c) / wSdr, vec3(0.0), vec3(1.0));
      float s = max(maxRatio, 1.0);
      vec3 yHigh = clamp(uncharted2Partial(c / s) / wSdr, vec3(0.0), vec3(1.0)) * s;
      vec3 w = clamp((c - vec3(0.5)) / 1.5, vec3(0.0), vec3(1.0));
      return clamp(mix(ySdr, yHigh, w), vec3(0.0), vec3(s));
  }
  ```
- **Result (`paperWhite=203`, `peak=1000`, GPU readback, HDR10 PQ ↔ scRGB parity):**
  - `in=0.02`: `1.55 nits` PQ | `1.55 nits` scRGB (was `4.06 nits` linear)
  - `in=0.18`: `13.60 nits` PQ | `13.61 nits` scRGB (was `36.52 nits` linear; SDR 2.2 ≈ `13.06`)
  - `in=1.00`: `66.20 nits` PQ | `66.25 nits` scRGB (was `202.97 nits` linear; SDR 2.2 ≈ `63.03`)
  - `in=10.00`: `496.29 nits` PQ | `497.19 nits` scRGB (monotonically expands to `~977 nits` at `in=50.0`)
- **Decision locked by user:** Keep pure linear HDR (no artificial `pow(x, 2.2)` black-crush toggle).
- **Test update:** `engine/Tests/Borealis.Vulkan.Test/HyperRenderExtensionTests.cs` (`HyperRenderHdrMathAndPipelineValidationTest` section 7) updated to assert `~1.56 nits` (`±0.25`) for `tm=3u, x=0.02`.

---

### B. Prevented HDR Double-Tonemapping on Clamped / Already-Tonemapped Maps
- **Trigger (`10:54:28` probe on a downloaded savanna map):**
  ```text
  [HR_HDR_PROBE] 2259x1271 RGBA16161616F cs=Hdr10 tm=Default debug=0 encode=False uberEffects=0x0 exposure=1.000 paperWhite=300 peak=1000 n=16407 bad=0 neg=0 <=0.01=0.0% >1.0=0.0%
    R: min=0.0074 p5=0.0428 med=0.7065 p95=1.0000 max=1.0000
    G: min=0.0082 p5=0.0386 med=0.6689 p95=1.0000 max=1.0000
    B: min=0.0055 p5=0.0275 med=0.5713 p95=0.9707 max=1.0000
    L: min=0.0080 p5=0.0395 med=0.6753 p95=0.9978 max=0.9985
  ```
  - Because `uberEffects=0x0` and `max=1.0000` (`>1.0=0.0%`), `tonemapHableHdr` was **double-tonemapping** `[0, 1]` and crushing the `1.0` sky down to `0.326` (`98 nits` out of `300 nits` paper-white — dull `#9d9b9d` grey).
- **Files edited:**
  - `engine/Sandbox.Engine/Systems/Render/Gpu/HyperRender.cs`: added `internal static bool LastFrameHdrBypassActive { get; set; }`.
  - `engine/Sandbox.Rendering/Bridge/SceneBridge.Gpu.cs` (`CopyFrame`):
    ```csharp
    const UberPostEffect clampingEffects = UberPostEffect.Sharpen | UberPostEffect.FilmGrain | UberPostEffect.ChromaticAberration | UberPostEffect.ColorAdjustments | UberPostEffect.ColorGrading;
    HyperRender.LastOutputUberEffects = (int)(effects != UberPostEffect.None ? (effects | UberPostEffect.Output | (encode ? UberPostEffect.Encode : UberPostEffect.None)) : UberPostEffect.None);
    HyperRender.LastFrameHdrBypassActive = HyperRender.IsHdrOutputActive
        && plan?.OutputTonemap is not null
        && uberAttributes.GetInt( "UberTonemap", 0 ) == 0
        && (effects & clampingEffects) == 0;
    ```
  - `engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanWindow.cs` (`HdrTonemapMode`): returns `0u` (`hdrSoftRolloff` passthrough) whenever `!HyperRender.LastFrameHdrBypassActive`.
  - `engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanRenderBackend.Upscale.cs`: added `hdrBypass=` and exact `tm=` name (`HableHDR`, `AgX`, `ACES`, `Passthrough(0)`) to `[HR_HDR_PROBE]`.
- **Verified live:**
  - Savanna map (`10:59:08`): `tm=Passthrough(0) hdrBypass=False uberEffects=0x0` → sky restored from dull `98 nits` grey to bright `300 nits` white.
  - Neon vaporwave map (`11:03:47`):
    ```text
    [HR_HDR_PROBE] 2259x1271 RGBA16161616F cs=Hdr10 tm=HableHDR hdrBypass=True debug=1 encode=False uberEffects=0x300 exposure=3.000 paperWhite=203 peak=1000 n=16407 bad=0 neg=0 <=0.01=0.2% >1.0=11.8%
      R: min=0.0006 p5=0.0259 med=0.2239 p95=1.7773 max=34.5312
      G: min=0.0024 p5=0.0148 med=0.1405 p95=1.3174 max=27.9531
      B: min=0.0139 p5=0.0418 med=0.5190 p95=4.1719 max=30.5312
      L: min=0.0057 p5=0.0211 med=0.1964 p95=1.7330 max=28.2223
    ```
    True HDR10 (`11.8% > 1.0`, `max L = 28.22`, neon strips/signs yellow/orange `203–700+ nits`, specular hotspot red `~800+ nits`, zero magenta clipping/NaN).

---

### C. Translucent HUD Box Fix (Perceptual sRGB/Gamma Alpha Compositing — Verified Live)
- **Root cause found in screenshot crop (`/tmp/fps_crop.png`):**
  - `DebugOverlay.ShowFps` uses `Background = new(0.05f, 0.05f, 0.05f, 0.8f)`.
  - Over a `300`-nit sky (`1.0`), **linear** alpha blend in `hdr_encode.comp` gave `300 * 0.2 + 1.2 * 0.8 = 61 nits` (`#7a7a7a` pale grey!) instead of browser/SDR s&box's gamma blend (`mix(1.0, 0.05, 0.8) = 0.24` sRGB → **`14 nits` dark charcoal**).
- **Fix in `native/hyperrender_native/shaders/hdr_encode.comp` (Step 2):**
  ```glsl
  vec3 sceneRatio = max(compositedNits / paperWhite, vec3(0.0));
  vec3 sdrBg = clamp(sceneRatio, vec3(0.0), vec3(1.0));
  vec3 hdrExcess = max(sceneRatio - vec3(1.0), vec3(0.0));
  vec3 blendedSrgb = mix(linearToSrgb(sdrBg), uiSrgb, a);
  compositedNits = (srgbToLinear(blendedSrgb) + hdrExcess * (1.0 - a)) * paperWhite;
  ```
  - `a == 0.0`: exact no-op.
  - `a == 1.0`: exact `srgbToLinear(uiSrgb) * paperWhite`.
  - `0 < a < 1`: matches SDR/browser dark charcoal boxes over `[0, paperWhite]`, scales `> paperWhite` HDR excess smoothly by `(1 - a)`.
- **Live confirmation (`11:11:42` screenshot):** `fps 240` top-left box is now crisp dark charcoal **`[27, 30, 35]`**.

---

### D. Menu Flickering Fixes (3 Bugs Fixed — Main Menu Flicker Confirmed Gone Live)
1. **Descriptor ring overwrite (`native/hyperrender_native/hyperrender_native.c:656`, `BorealisVulkanWindow.cs:756,782`):**
   - Bumped `HR_HDR_SETS` from **`8u` → `32u`** (and `% 8UL` → `% 32UL`). With `4x` FG, one frame runs 5 HDR encodes (`1×` backdrop + `3×` generated + `1×` real); with 3 frames in flight, `15 > 8` was overwriting live GPU descriptor sets every frame.
2. **Backdrop encoding mismatch (`native/hyperrender_native/shaders/hdr_encode.comp`):**
   - Changed `encodeMode == 0u` (`sceneBackdropTarget`) from linear `compositedNits / paperWhite` to **`linearToSrgb(clamp(compositedNits / paperWhite, 0.0, 1.0))`**, matching `UIFrameGrabEncoded = true` in `PainterBatcher.Backdrops.cs:54`.
3. **Sub-rect backdrop stretch (`engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanRenderBackend.cs:3498`):**
   - In `ResolveColor` when `BackdropSourceOverride` is active, changed the blit source rect from `(0, 0, src.Width, src.Height)` to the clamped `viewport` rect `(sx, sy, sw, sh) -> (dx, dy, dw, dh)`.
- **Live confirmation:** Main game menu flickering is **gone**.

---

### E. Solid `[135, 135, 135]` `600×220` Box Around `HEALTH 90` (`hud_composite.shader`)
- **Root cause (`11:11:42` screenshot looking up at HDR blue sky):**
  - Pixel measurement of the solid flat `[135, 135, 135]` bottom-left rectangle matched **`VitalsSection.VitalsRegion`** (`598.6 × 215.8 px` ≈ `600 × 220 px`).
  - `game/addons/sandbox/Assets/shaders/hud_composite.shader:52` called `saturate(Frame.SampleLevel(...).rgb)` over the `RGBA16F` HDR sky (`R/G/B > 1.0`), flattening every pixel in the `600×220` rect to uniform `(1.0, 1.0, 1.0)` — which `tonemapHableHdr` then darkened to exact uniform `[135, 135, 135]` grey (`66.2 nits`), while the unclipped sky right next to it stayed bright HDR blue.
- **Fix (`game/addons/sandbox/Assets/shaders/hud_composite.shader:50-78`):**
  ```hlsl
  float3 vBackdrop = max( Frame.SampleLevel( g_sTrilinearClamp, vFrameUv, 0 ).rgb, 0.0 );
  if ( g_bUIFrameGrabEncoded && !g_bUIInPanelLayer )
      vBackdrop = SrgbGammaToLinear( vBackdrop );

  float3 vSdr = saturate( vBackdrop );
  float3 vExcess = max( vBackdrop - 1.0, 0.0 );
  ...
  return UIEncodeOutput( float4( vLinear + vExcess * ( 1.0 - vHud.a ), 1.0 ) );
  ```
  - SDR frames (`vBackdrop <= 1.0`): `vExcess = 0` (bit-for-bit identical to stock s&box).
  - HDR frames where `vHud.a == 0`: `vSdr + (vBackdrop - 1.0) == vBackdrop` (100% invisible over any sky, sun, or neon).
  - Recompiled `hud_composite.shader_c` via `ShaderCompiler -slang -assets addons/sandbox/Assets -only hud_composite -rebuild` (`.shader_c` stays gitignored).

---

### F. Map / Server Loading Screen Flicker (`PresentAgain` Raw Linear HDR Flash)
- **Root cause:**
  - During any map/server load stall `> 100 ms`, Borealis's background `PresentAgain` thread wakes every `33 ms` to repeat the last frame.
  - `engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanRenderBackend.KeepPresenting.cs:31` captured **`window.Target`** (the **raw, un-tonemapped, un-PQ-encoded, overlay-less linear `RGBA16F` scene**) instead of **`hdrEncodedTarget`**.
  - That flashed raw un-encoded frames with no loading screen straight into the HDR10 PQ / scRGB swapchain every `33 ms`.
- **Fix:**
  - `engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanWindow.cs:33-38`: added `internal Texture PresentOutputTarget => swapChain is { IsHdr: true } && hdrEncodedTarget is not null ? hdrEncodedTarget : target;`.
  - `engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanRenderBackend.KeepPresenting.cs:28-35`: switched `ArmKeepPresenting` to `window.PresentOutputTarget` and gated off `KeepPresenting` when `window.FrameGenActive || HyperRender.IsFrameGenRequested`.
- **Layout safety check:** `Graphics.Scope.CreateOn(backend)` runs `FinishReadable()`, leaving `hdrEncodedTarget` in `ImageLayout.ShaderRead` between blocks — matching `PresentAgain`'s `OldLayout = ImageLayout.ShaderRead`.

---

## 3. Earlier Priority #2 Fixes Still in Same Uncommitted Working Tree (for completeness)
- `engine/Sandbox.Rendering/Bridge/SceneBridge.Gpu.cs:167`: `encode: !HyperRender.IsHdrOutputActive` (stops `pp_uber`/`copytexture` from applying `SrgbLinearToGamma` into `RGBA16161616F`).
- `engine/Sandbox.Engine/Scene/Components/PostProcessing/Effects/Tonemapping.cs:74`: keeps `AddUberEffect(UberPostEffect.Tonemap)` with `UberTonemap = 0` so `g_flToneMapScalarLinear` auto-exposure stays active without SDR curving.
- `engine/Borealis.Vulkan/SwapChain.cs:565`: `SetHdrMetadata` uses Rec.709 primaries for `scRGB` and BT.2020 primaries for `HDR10`.
- `native/hyperrender_native/shaders/hdr_encode.comp`: fixed transposed GLSL `mat3`s (`m1`, `m2`, `mAgx`, `mAgxInv`) to column-major matching `pp_uber.shader`'s HLSL `mul(v, m)`. (`rec709ToRec2020` was already column-major.)
- `engine/Borealis.Shaders/ShaderVariant.cs:988`: Porter-Duff `SrcOver` override only for legacy default (`!hasExplicitAlpha && Enable && Source==4 && Destination==5 && SourceAlpha==4 && DestinationAlpha==1 && Op==0 && OpAlpha==0`).
- `engine/Sandbox.UI/Controls/SliderControl.cs` + `game/addons/menu/Code/Settings/SettingsCatalog.cs`: bare numeric HDR sliders (`400–4000`, `80–400`), widened entry `50px -> 64px`, `onsubmit`/`onblur` commit for unbound sliders.
- `engine/Sandbox.Engine/Systems/Render/Gpu/HyperRender.cs` + `BorealisVulkanWindow.cs`: Lilium-style `r_hdr_debug` / `hr_hdr_debug 0..3`, one-shot `hr_hdr_probe`, FG auto-suspend on menu/loading/unfocused (without destroying USVK FG context, `reset=true` on resume).
- `engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanWindow.cs:1025`: `if ( frameGenActive ) EnsureFrameGenTargets();` after `SyncFrameGenState()` (fixed `NO_FG_DISPATCH` after SDR→HDR rebuild).

---

## 4. Verification Status
- **`SboxBuild -- build --config Developer`:** PASS (`0` warnings, `0` errors).
- **Layer 1 (`run_hyperrender_matrix.sh` → `logs/hyperrender_matrix_20261229_111754.log`):** **10/10 PASS** (`2.03 s`, `VUID Errors: 0`, `Texture.Create Errors: 0`, `SYNC-HAZARD (ours): 0`, `Exceptions/Asserts: 0`).
- **Shader cook (`ShaderCompiler`):** `shaders/hud_composite.shader: Compiled` (`.shader_c` gitignored).
- **Live `hr_fulltest` (`sbox-public/game/logs/hr_fulltest_20261229_110043.log`, run *prior* to sections C–F):** **584/584** completed in `27.7 s`, `0` errors, `0` VUIDs, `0` exceptions, `0` `NO_UP_DISPATCH`, `0` `NO_FG_DISPATCH` (5 recap items were all expected one-shot Advisor warnings). All HDR+FG rows (`hdr=1,2 × Fsr3x2/Fsr4Mlx2 × tm=0/1/2`) hit `fg=4` dispatches (`Fsr4Mlx2` `5.00–6.15 ms`, `Fsr3x2` `6.22–7.44 ms`).
- **Already confirmed live:** `fps 240` dark charcoal `[27, 30, 35]`; main game menu flicker gone; savanna `Passthrough(0)` sky restored; neon map true HDR10 (`11.8% > 1.0`, `max L = 28.22`).
- **Pending live test after `11:17:56` build:** `600×220` `HEALTH 90` sky box gone + map/server load flicker gone.

---

## 5. Git Diff Summary
```text
sbox-public (18 files):
  engine/Borealis.Backend/Upscalers/HyperRenderCapabilityAdvisor.cs
  engine/Borealis.Backend/Upscalers/HyperRenderNative.cs
  engine/Borealis.Shaders/ShaderVariant.cs
  engine/Borealis.Vulkan/SwapChain.cs
  engine/Sandbox.Engine/Scene/Components/PostProcessing/Effects/Tonemapping.cs
  engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanRenderBackend.KeepPresenting.cs
  engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanRenderBackend.Upscale.cs
  engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanRenderBackend.cs
  engine/Sandbox.Engine/Systems/Render/Gpu/BorealisVulkanWindow.cs
  engine/Sandbox.Engine/Systems/Render/Gpu/HyperRender.cs
  engine/Sandbox.Engine/Systems/Render/Gpu/HyperRenderAutoTest.cs
  engine/Sandbox.Engine/Systems/Render/Gpu/HyperRenderFullTest.cs
  engine/Sandbox.Engine/Systems/Render/Settings/RenderSettings.HyperRender.cs
  engine/Sandbox.Rendering/Bridge/SceneBridge.Gpu.cs
  engine/Sandbox.UI/Controls/SliderControl.cs
  engine/Tests/Borealis.Vulkan.Test/HyperRenderExtensionTests.cs
  game/addons/menu/Code/Settings/SettingsCatalog.cs
  game/addons/sandbox/Assets/shaders/hud_composite.shader

sbox-hyperrender:
  M native/hyperrender_native/hyperrender_native.c
  M native/hyperrender_native/hyperrender_native.h
  ?? native/hyperrender_native/hdr_encode_spv.h
  ?? native/hyperrender_native/shaders/hdr_encode.comp
```

---

## 6. Specific Things for Neon to Double-Check / Correct
1. **`LastFrameHdrBypassActive` edge case:** Currently checks `plan?.OutputTonemap is not null && uberAttributes.GetInt("UberTonemap", 0) == 0 && (effects & clampingEffects) == 0`. What if a map has `Tonemapping` deferred to `OutputCopy` **AND** a separate `Stage.AfterPostProcess` run (not folded into `OutputRun`, e.g., due to `EarlyUI` or a custom `CommandList`) that contains `ColorAdjustments`/`ColorGrading`/`FilmGrain` and calls `saturate(color)`? Should we also inspect `Stage.AfterPostProcess` layers or track `clamped` per frame?
2. **`Stage.UI` in HDR (`HEALTH 100`, `Press ESC` toast):** Because `encode: false` sets `StagePlan`'s `ui = StageColour.Linear`, `Stage.UI` draws straight into `target` *before* `hdr_encode.comp` (so it gets tonemapped by `HableHDR`/`AgX`/`ACES`, and shows up in `hr_hdr_debug 1/2`). Is that acceptable, or should `Stage.UI` be routed into `hdrOverlayTarget` / kept separate from scene tonemapping?
3. **Perceptual UI blend over HDR (`hdr_encode.comp` Step 2):** Sanity-check `mix(linearToSrgb(sdrBg), uiSrgb, a)` + `hdrExcess * (1.0 - a)` vs pure linear premultiplied compositing — note `HyperRenderHdrMath.CompositeOverlayLinearNits` in C# is still linear (unit test only).
4. **Menu / Loading `PrepareSceneBackdropForOverlay` & `PresentAgain`:** Confirm `encodeMode == 0` emitting `linearToSrgb` gives accurate blurred menu contrast, `HR_HDR_SETS = 32u` prevents descriptor overwrites, and `PresentOutputTarget` (`hdrEncodedTarget`) in `ArmKeepPresenting` has no layout/race hazard (check `FinishReadable()` always leaves `hdrEncodedTarget` in `ShaderRead`, and whether `hud_composite.shader`'s `vExcess * (1 - vHud.a)` handles `vGlow` / `ScanlineMask` properly over HDR skies).
5. **Other `Stage.UI` / custom shaders that `saturate(Frame)`:** Check if any other addon shaders besides `hud_composite.shader` call `saturate(Frame.Sample(...))` and could stamp flat grey boxes over HDR skies.
6. **`tonemapHableHdr` blend window `(c - 0.5) / 1.5`:** Confirm whether transitioning `ySdr -> yHigh` over `c in [0.5, 2.0]` has ideal highlight punch vs pushing the knee slightly lower/higher on bright outdoor HDR maps.
7. **Pre-existing locale note:** `SliderControlTests.RangedPropertyBinding` passes under `LC_ALL=C` (1/1) but fails under `es-ES` because `"0.72".ToFloat(Value)` uses current culture decimal separator (pre-existing upstream behavior).

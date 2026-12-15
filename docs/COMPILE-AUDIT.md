# Compile audit — v1.0.1, pass 8

**The app compiles, the maths tests pass, the real kernels run in CI and the
picture check passes its guards, with zero Swift compiler warnings.** The
measured code run **49488174750** (commit `127b565`, `macos-26`, Xcode 26.6)
completed `success`: it compiled `Luma/Engine/Shaders.metal` at run time, passed
**104 test cases** (83 maths tests, 21 picture tests: 3 CPU, 2 pure alignment,
1 CoreImage warp, 1 ImageIO save and 14 Metal), built the unsigned iOS app,
packed the IPA artifact and published the picture report as annotations
(11 notices, 28,190 chars). Version is 1.0.1. No tag and no release were
created. Complete Swift concurrency checking on the app target is deferred with
its reason stated below.

## What each pass proved, by run id

| Pass | Run | Commit | What the run proved |
| --- | --- | --- | --- |
| 2 | 49439147868 | 02aa01e | First real compile of the app target; 42 tests. |
| 3 | 49442421524 | 20dbdd6 | 55 tests; `GeometryMath` added to the app. |
| 4 | 49445219725 | 98f3d97 | 61 tests; straighten path wired; `CameraController` `@MainActor` at the root; zero Swift warnings. |
| 4 | 49446422854 | ca7900b | Docs closing commit of pass 4. |
| 5 | 49451141335 | 8ec944c | Picture report published as a readable annotation; 75 tests; zero warnings. |
| 5 | 49452057779 | a361877 | Closing run of pass 5: 67 + 3 + 5 tests, Release build, metallib, IPA, report artifact and annotation; flat grey 0.5190 with 0.0000% cast, merge sigma within 1% of sigma/sqrt(N), detail kept 99.6%. |
| 6 | 49463107205 | (pass 6 bench) | 80 tests (68 maths + 12 picture), zero Swift warnings. (The pass 6 roadmap text said 71 + 12 = 83; at commit 7580cda the suite has 68 maths test functions and 12 picture test functions.) Proved: black foot keeps pure black at 0.0000 on every preset (was 0.0250 / 0.1086 / 0.0950); halo guard with 2% slack keeps edge gain 0.87–0.97% (strict guard gave 0.00%); `sigmaRange` 0.04384 chosen (78.26% noise drop, 99.64% hard-step detail, 95.77% low-contrast detail); tuning moved to `PhotoTuning`; flat field 0.14% spread; skin hue within 0.06°; horizon residual tilt 0.02°. |
| 6 | 49464449689 | (pass 6 closing) | Docs closing commit of pass 6. |
| 7 | 49470838779 | 21acb1f | Baseline of the new bench, 8 report notices, 20,483 chars: measured the hole. Demosaic chart ΔE mean 9.66 / max 27.86 (yellow), RGB error mean 13.84% / max 39.72% (green), edge zipper 2.757% and colour fringing 35.437% of the step, line-pair false colour RMS 16.49% / max 24.97% of the amplitude. Fusion: highlight 1.000 (+0.00 stop), dark patch +96%, dark ramp within 25% 5/12, gradient error mean 2.23 levels, frame seam −16.28 levels. Lighten: neutral grey +300.12%, dark patch +291%, dark ramp within 25% 0/12, gradient error mean 52.59 levels, frame seam +2.16 levels. WB through CoreImage: channel spread 158.194 / 66.165 / 5.039 (1/255 levels) at 3000 / 4500 / 6500 K. Look through CoreImage: standard max out 1.0406 (3 channels above 1.0), vivid 1.1488 (5 above 1.0, 1 flat at 1.0), warm turned neutral 0.18 blue (0.1733, 0.1804, 0.1934) and white 1.0746. |
| 7 | 49472756811 | d293db9 | Rewritten bench ran: engine maths step `success` with every new guarded assertion passing, report complete (9 notices, 23,202 chars). App build **failed** on `Luma/Engine/LumaEngine.swift:539`: `frameGains` was a `let` passed as `inout`; the same run reported an unused `srgb_encode` warning. Fixed in `cad2c5a` and `9d23696`. |
| 7 | 49473707062 | 9d23696 | First green code run of pass 7 (engine, kernels and bench). All steps `success`: engine maths (71 + 17 = 88 tests, 0 failures), runtime shader compile, Release build for generic iOS device, unsigned IPA, report artifact. Zero Swift compiler warnings; zero Luma warnings. |
| 7 | 49474910472 | 5b84daa | Pass 7 docs commit (`COMPILE-AUDIT.md`, `ROADMAP.md`): `success`. |
| 7 | 49476726046 | fca0926 | **Final green code run of pass 7, after the audit fixes.** All steps `success`, 88 tests, 0 failures, zero Swift compiler warnings. Adds: the app's Bright Night ladder is a real −2/0/+2 EV shutter bracket (was an unused bias ladder, gains all 1); demosaic ramp bounds are asserted; fusion/lighten ceiling 4.000 linear (+2.00 stops); seven-frame equal-gain lighten keeps the per-channel maximum (worst error 0.0002). Report 9 notices, 24,027 chars. |
| 8 | 49484132688 | (pre-fix) | Appeared green but the test process crashed (index out of range); the workflow masked it with `|| true`. CI fixed in `331dd30`, test fixed in `56fcea3`/`e7febcb`/`127b565`. Not counted as a pass. |
| 8 | 49488174750 | 127b565 | **Final green code run of pass 8.** All steps `success`; 104 tests, 0 failures; zero Luma compiler warnings. Proved: synthetic frame alignment (7 cases, residual shift ≤ 0.048 px at 12 MP and 0.047 px at 48 MP, rotation ≤ 0.0007°, aligned sharpness 99.8–100% of perfect in every case); gyro picker drops the 13.5 deg/s frame, keeps the 14.0 deg/s reference and aligner recovers all kept frames; ImageIO HEIF round-trip keeps dimensions, Display P3, orientation 1 and 6, ISO, exposure, focal length, lens, date, ASCII note and software name; DNG is not writable by ImageIO. |

## Numbers measured on run 49476726046

All numbers below come from the annotations of run 49476726046 on commit
`fca0926` (the same code that built the app). The earlier green run
49473707062 gave the same demosaic, fusion, lighten and CoreImage numbers; the
ceiling and equal-gain checks were added after the audit. Each section ends
with its `verdict: pass` guards, enforced with `XCTAssert`.

### 1. Demosaic (`luma_demosaic`, synthetic RGGB, 16-bit raw, identity WB and matrix)

Method: Hamilton-Adams edge-directed green at red/blue sites with gradient
correction (`greenGradient` 1, `edgeDirected` 1) and the four-neighbour colour
difference for red and blue; tuning lives in `PhotoTuning.demosaic()`.
Clamping the green to its four raw neighbours (`clampGreen`) stays on.

| metric | before (49470838779) | after (49476726046) |
| --- | --- | --- |
| chart ΔE mean / max (24 patches, CIE76) | 9.66 / 27.86 (yellow) | **0.01 / 0.05** (yellow green) |
| RGB error mean / max | 13.84% / 39.72% (green) | **0.04% / 0.08%** (green) |
| grey ramp channel spread max | 0.062/255 | **0.000/255** |
| grey ramp luma error max | 0.125/255 | 0.125/255 |
| slanted edge zipper (luma RMS, % of step) | 2.757% | **0.297%** |
| slanted edge colour fringing (max spread, % of step) | 35.437% | **3.107%** |
| line pair false colour RMS / max (% of amplitude) | 16.49% / 24.97% | **0.00% / 0.00%** |
| line pair luma contrast kept | 101.5% | 100.0% |

After ΔE per patch: every patch is between 0.00 and 0.05; neutrals 0.00–0.02;
the worst are yellow green 0.05, light skin 0.03, purplish blue 0.03, green
0.03. The remaining 3.1% colour fringing is on the two pixels straddling a
neutral hard edge (bilinear chroma across the step); luma error there is
0.297% RMS. Guards: ΔE mean ≤ 0.5 and max ≤ 1.0, RGB error mean ≤ 1% and max
≤ 1.5%, ramp spread and luma error ≤ 1/255, zipper ≤ 1%, fringing ≤ 5%,
line-pair false colour max ≤ 1%, contrast ≥ 95%.

### 2. Exposure fusion and lighten (synthetic 3-frame bracket, −2 / 0 / +2 EV, 10-bit)

Method: gains from `PhotoTuning.exposureGain` (shutter and ISO) give 4, 1 and
0.25. Fusion weights come from the **raw** frames (shadow gate
`(luma/0.08)^3`, highlight gate `1 − smoothstep(0.92, 0.995, maxChannel)`) and
blend **gain-normalised** radiance; when every frame is clipped or crushed it
falls back to the highest gain-normalised radiance. Lighten runs in one pass
over up to seven textures; with equal gains it keeps the per-channel maximum,
in a bracket it picks the unclipped frame with the largest raw luma (finest
quantisation), else the highest normalised radiance.

| metric | fuse before | **fuse after** | lighten before | **lighten after** |
| --- | --- | --- | --- | --- |
| highlight 1.6 → linear (stops above base clip) | 1.000 (+0.00) | **1.600 (+0.68)** | 1.000 (+0.00) | **1.600 (+0.68)** |
| ceiling: scene 4.0 all clipped → linear (stops) | not measured before | **4.000 (+2.00)** | not measured before | **4.000 (+2.00)** |
| scene 0.5 → output | 0.500 | 0.500 | 1.000 | **0.500** |
| dark 0.0005 → error vs truth | +96% | **+9%** | +291% | **−2%** |
| dark ramp nonzero (12 steps; base 7/12) | 7/12 | **12/12** | 12/12 | 12/12 |
| dark ramp within 25% (base 5/12) | 5/12 | **11/12** | 0/12 | **11/12** |
| neutral grey 0.18 channel spread / luma error | 0.000 lv / −0.11% | 0.000 lv / −0.11% | 0.000 lv / +300.12% | **0.000 lv / +0.03%** |
| 7-stop gradient display error mean / max | 2.23 / 18.90 lv | **0.05 / 0.22 lv** | 52.59 / 93.96 lv | **0.03 / 0.13 lv** |
| smooth gradient seam (max excess step) | +0.65 lv | **+0.35 lv** | +1.11 lv | **+0.17 lv** |
| frame seam (flat 1.6 next to ±20% texture) | −16.28 lv | **−0.02 lv** | +2.16 lv | **−0.02 lv** |
| equal-gain lighten, 7 frames (pixel-wise max) | not measured before | — | not measured before | **worst error 0.0002** |

Guards: highlight > 1.55 linear at scene 1.6 and ceiling 4.0 ± 0.05 linear at
scene 4.0, 0.5 within 0.01, dark within 30%, dark ramp 12/12 nonzero and
≥ 10/12 within 25%, grey spread < 0.1 level and error < 0.5%, gradient error
mean < 0.5 level, both seams within 1 level, equal-gain lighten worst error
< 0.002.

**Bright Night ladder fix (`b34ef79`).** Before this commit the app's Bright
Night `steps` kept the same shutter and ISO for all three frames and only
filled the unused `bias` field, so `PhotoTuning.exposureGain` would read 1/1/1
for a real photo and fusion would keep the base clip point. The ladder is now a
real shutter bracket (dark, base, bright at ×1/4, ×1, ×4 shutter, equal ISO,
bright capped at 0.2 s), biases −2/0/+2. `BracketTests` pins the 4:1 shutter
ratios and the 4/1/0.25 engine gains, and the bench drives its gains from
`CaptureMode.brightNight.steps`. Limit: capture with the custom exposure and
the EXIF round-trip are still not run on a phone.

### 3. White balance through CoreImage (`PhotoLook.applyWhiteBalance`, `CIColorMatrix`)

Method: gains from `ColorScience.whiteBalanceGains(kelvin:)` — Planck's law
integrated against the CIE 1931 2° observer every 10 nm, XYZ → linear Display
P3, normalised on green relative to the 6500 K blackbody (so 6500 K is exactly
1/1/1). The neutral input card is built from published CIE Planckian xy (not
from `ColorScience`), so the check is not circular.

| temperature | output RGB before (spread 1/255) | **output RGB after** | **spread after** |
| --- | --- | --- | --- |
| 3000 K | 1.2171, 1.0000, 0.5967 (158.194) | **0.9997, 1.0000, 0.9996** | **0.112** |
| 4500 K | 1.0531, 1.0000, 0.7936 (66.165) | **1.0004, 1.0000, 1.0001** | **0.112** |
| 6500 K | 0.9965, 1.0000, 1.0163 (5.039) | **1.0000, 1.0000, 1.0000** | **0.000** |

Guards: spread ≤ 1/255 at every temperature; green within 0.02 of 1.0.
Device clamp tests in `WhiteBalanceTests` keep 9000 K at maxGain 1.5 to
(1.4255, 1.2634, 1.0) — never above the limit, never below 1.

### 4. Look through CoreImage (`PhotoLook.applyLook`, 32-cube `CIColorCube` + `CIVignette`)

Method: the cube applies luma-preserving saturation and blackbody-relative
warmth (Planck gains from 6500 K to 6500 + warmth), then compresses chroma
toward the pixel's luma so every channel stays in [0, 1]; black maps to black.
`CIVignette` (0.22, 1.9) runs only for standard, vivid and warm.

| look | max output before (channels > 1.0 / flat at 1.0) | **max output after (> 1.0 / flat)** | black out | neutral 0.18 before | **neutral 0.18 after** | white out |
| --- | --- | --- | --- | --- | --- | --- |
| standard | 1.0406 (3 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1789, 0.1800 | 1.0000 |
| vivid | 1.1488 (5 / 1) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1799, 0.1799 | 1.0000 |
| natural | 1.0000 (0 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1795, 0.1789, 0.1795 | 1.0000 |
| warm | 1.0955 (2 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1733, 0.1804, 0.1934 (blue cast) | **0.1799, 0.1750, 0.1633 (red > blue)** | 1.0000 |
| mono | 1.0000 (0 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1799, 0.1799 | 1.0000 |

Guards: black output < 1e-4; no channel > 1.0; no channel held flat at 1.0 for
an input below 0.98; white ≥ 0.999; neutral ramp monotonic; non-warm looks keep
neutral 0.18 within 1e-3; warm must have red above blue.


## Numbers measured on run 49488174750 (pass 8)

All numbers below come from the annotations of run 49488174750 on commit
`127b565`. Each guarded check uses `XCTAssert`.

### 1. Frame alignment bench (synthetic frames with known motion)

Three frames per case (a reference and two frames moved by +motion and −motion)
with independent noise (sigma 0.02) and different exposures (1.00, 0.78, 1.22).
The aligner sees the engine's 512-pixel-wide luma plane: 512x384 over a
4032x3024 12 MP frame (7.875 full pixels per plane pixel), or over an 8000x6000
48 MP frame (15.625). Residual is the worst of the two moved frames. Sharpness
is Laplacian variance of the central 464x336 crop; detail is the correlation of
that merged Laplacian with the noise-free scene (ghosting can inflate variance
with false edges but lowers this correlation).

| case | scale (px/plane px) | residual shift (px) | residual rotation (deg) | sharpness aligned | sharpness perfect | sharpness no-align | aligned / perfect | no-align / perfect | detail aligned | detail perfect | detail no-align |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| shift 1 px | 7.875 | 0.048 | 0.0003 | 0.00250 | 0.00251 | 0.00257 | 99.8% | 102.5% | 0.7935 | 0.7927 | 0.7819 |
| shift 4 px | 7.875 | 0.026 | 0.0003 | 0.00217 | 0.00217 | 0.00247 | 100.0% | 113.6% | 0.8501 | 0.8501 | 0.7749 |
| shift 12 px | 7.875 | 0.021 | 0.0007 | 0.00217 | 0.00217 | 0.00186 | 100.0% | 85.8% | 0.8493 | 0.8493 | 0.6824 |
| rotation 0.2 deg | 7.875 | 0.017 | 0.0003 | 0.00216 | 0.00216 | 0.00243 | 100.0% | 112.2% | 0.8495 | 0.8495 | 0.7668 |
| rotation 1 deg | 7.875 | 0.007 | 0.0001 | 0.00221 | 0.00221 | 0.00160 | 100.0% | 72.3% | 0.8408 | 0.8408 | 0.4105 |
| shift 6 px + 0.6 deg | 7.875 | 0.011 | 0.0001 | 0.00221 | 0.00221 | 0.00183 | 100.0% | 82.9% | 0.8413 | 0.8413 | 0.5595 |
| 48 MP: 12 px + 0.8 deg | 15.625 | 0.047 | 0.0004 | 0.00220 | 0.00220 | 0.00170 | 100.0% | 76.9% | 0.8419 | 0.8419 | 0.4752 |

Verdict: pass (residual shift ≤ 0.25 px at 12 MP and ≤ 0.5 px at 48 MP,
residual rotation ≤ 0.02°, aligned sharpness ≥ 98% of perfect, aligned detail
fidelity > no alignment). On the tiny 1–4 px shifts and 0.2° rotation, raw
Laplacian variance of the unaligned merge is slightly above perfect because
ghosting adds false edges; detail fidelity correctly ranks aligned (0.79–0.85)
above no-align (0.77–0.78). On larger motion no-align sharpness collapses to
72–86% of perfect while aligned holds 100%.

What changed in the code: `FrameAligner` now uses a 512-px luma plane rendered
RGBA8 and converted to Rec. 709 luma, a normalised quarter-resolution coarse
translation search, an angle scan over −2°…+2°, and a three-level multi-scale
Gauss-Newton fit of dx, dy and clockwise rotation with Catmull-Rom bicubic
sampling, then returns confidence as final correlation (≥ 0.15 kept).
`FrameAligner.aligned` warps the target back to the reference frame.
`CameraController` uses `MotionPicker`, which drops frames with angular speed
≥ 12 deg/s (finite values) and never drops the reference frame.

### 2. Gyro picker and aligner (invented rotation rates)

Invented rates in deg/s: `[2.0, 14.0, 13.5, 0.5]`, reference index 1 (14.0
deg/s). The picker dropped original index 2 (13.5 deg/s), kept ids `[0, 1, 3]`
and kept the reference frame index 1 even though its rate is above the 12 deg/s
limit.

| kept frame id | rate (deg/s) | true rotation (deg) | aligner rotation (deg) | rotation error (deg) | residual shift (px) |
| --- | --- | --- | --- | --- | --- |
| 0 | 2.0 | 0.2 | 0.200 | 0.0003 | 0.009 |
| 1 | 14.0 | 0.7 | 0.701 | 0.0006 | 0.009 |
| 3 | 0.5 | 1.0 | 1.000 | 0.0005 | 0.008 |

### 3. CoreImage alignment path (software renderer)

A 512x384 synthetic CIImage moved +5 px right, +3 px down and 0.5° clockwise,
rasterised into the fixed reference frame, rendered through `lumaPlane`,
estimated, then warped back with `FrameAligner.aligned` and compared inside a
16 px border: estimated shift (4.996, 3.004) px, rotation 0.500°, correlation
0.9999, RMS difference 1.744/255. This checks the y-flip and rotation sign of
the real CoreImage helper.

### 4. Save round-trip through ImageIO HEIF

`PhotoEncoder.writeHEIF` encoded a 96x64 Display P3 image and a 120x90 image,
then ImageIO decoded them. Everything promised survived in the final run:

- Pixel dimensions 96x64 (props and decoded); ColorModel RGB; ProfileName
  "Display P3"; decoded colour space `kCGColorSpaceDisplayP3` (the constant
  name of Display P3; the earlier failure was a test name comparison, not a
  colour loss).
- Orientation 1 after straightening; orientation 6 for a portrait shot not
  straightened: raw 120x90, EXIF 6, displays 90x120 through ImageIO's
  transformed thumbnail; both keep Display P3 and the note.
- EXIF ISO 800, exposure 1/60 s (0.016667), focal length 6.86 mm, lens model,
  dateTimeOriginal `2026:05:28 20:26:40`, userComment `Luma engine - Photo`;
  TIFF Software `Luma 1.0.1`.

One real loss was found and fixed at the root: the note originally used a
non-ASCII middle dot (`Luma engine · Photo`). ImageIO read it back as
`Luma engine ? Photo`; the writer now uses an ASCII hyphen, and the round-trip
keeps the note exactly. Two limits: ImageIO's writable types do not include
DNG (`com.adobe.raw-image`), so no DNG round-trip was possible or measured;
per-shot `sourceNote` and `mergeNote` are not in HEIF (they live in
`ShotLibrary`'s JSON index). The engine still writes upright pixels with
orientation 1; the orientation-6 tag is supported and tested in
`PhotoEncoder.writeHEIF`, not yet used by the engine for portrait shots.

### 5. Concurrency checking deferred

Complete strict concurrency checking is **not enabled** in this pass; the app
target keeps `SWIFT_STRICT_CONCURRENCY = minimal`. Reason: `LumaMath` compiles
clean under `swift build -Xswiftc -strict-concurrency=complete` (zero
concurrency warnings; only the unhandled-files packaging warning), but the app
target spans AVFoundation capture delegates, CoreMotion, CoreImage/Metal
rendering, `Task.detached` pipelines and SwiftUI across `CameraController`,
`LumaEngine` and `ShotPipeline`. Turning on complete checking there requires
`Sendable`/actor-isolation changes across those boundaries and is too large
and risky for one pass; the app target was not warning-scoped in this pass, so
the next pass must first inventory it. It is the next roadmap item. No CI was
broken. An audit found the alignment-rejection path could save a single
reference frame while the note still claimed a merge when every other frame was
rejected; the engine now excludes frames whose plane cannot be rendered and
rebuilds the single-frame note without a merge claim.

## Warnings, as run 49488174750 reports them

- **Luma compiler warnings: zero.** The annotation set of run 49488174750
  contains no Swift or Metal warning.
- **Not ours (tool notices):** `Node.js 20 is deprecated` for
  `actions/checkout@v4` and `actions/upload-artifact@v4`;
  `appintentsmetadataprocessor: Metadata extraction skipped. No
  AppIntents.framework dependency found.` Luma has no AppIntents.
- The report was published in 11 notices (28,190 chars).

## What remains unmeasured (honest list)

- **On a real iPhone:** camera formats, frame capture, DNG layouts and real
  sensor colour, thermal thresholds, memory pressure, kernel speed on an A
  series GPU, the app's own `makeComputePipelineState` (`LumaEngine.shared`).
- **Demosaic:** synthetic RGGB mosaics with identity white balance and colour
  matrix only. A real DNG's CFA layout, black/white levels, neutral gains,
  colour matrix, dark-bias map and flat-field map are not exercised here, and
  no real phone RAW was demosaiced. Test scenes are flat patches, a grey ramp,
  one slanted neutral edge and 2-px line pairs; real texture and coloured edges
  are not measured. 3.1% colour fringing at a neutral hard step is measured and
  accepted.
- **Fusion and lighten:** three synthetic 10-bit frames at −2 / 0 / +2 EV with
  gains 4 / 1 / 0.25 from synthetic shutter and ISO, no motion between frames,
  no alignment error, no 14-bit linear input, no real bracketed capture and no
  >3-frame fusion (`luma_fuse` takes exactly three exposures). The bracket
  `luma_lighten` path is run on three frames; its equal-gain seven-frame branch
  (Long Exposure) is checked separately on synthetic frames only. Read noise and
  photon noise in shadows are not modelled. The Bright Night ladder and its
  EXIF gains are pinned in maths tests, not captured on a phone here.
- **White balance through CoreImage:** a neutral card computed from published
  Planckian xy, not a grey card photographed under measured light; the camera's
  own sensor colour gains and the `CIColorMatrix` path inside the full engine
  are not tested end to end.
- **Look through CoreImage:** neutral ramps and six flat colour patches through
  the CoreImage software renderer, not a photograph and not the phone GPU; the
  32-cube interpolation between lattice points is not compared with a
  continuous curve; `CIVignette` is only read at the patch centre.
- **Other stages:** real lens calibration files and per-channel colour
  vignettes (`luma_flat_field`), faces and real skin in a photograph
  (`luma_skin`), a real photo for horizon rotation, the engine's
  `CIGaussianBlur` detail layers (the bench uses its own Gaussian with the same
  sigmas).
- **Alignment:** synthetic luma-plane frames with synthetic noise and
  exposure only: no real phone bracket, no rolling shutter, motion blur,
  parallax or lens distortion, no real 48 MP texture (the 48 MP case is the
  same 512x384 plane scaled to 15.625 px/plane px), no translation larger
  than 12 px (0.77 plane px at 48 MP, 1.52 plane px at 12 MP) and no rotation
  larger than 1° (the scan covers ±2°). The gyro picker
  is tested with invented rates and synthetic frames, not live CoreMotion data.
  The CoreImage warp path is checked on a 512x384 software-rendered image, not
  on the phone GPU or a full engine merge.
- **Save path:** `PhotoEncoder.writeHEIF` round-trip is checked with synthetic
  8-bit Display P3 CGImages, not the engine's 10-bit output; DNG cannot be
  written by ImageIO, so no DNG round-trip was measured; `ShotLibrary` JSON and
  Photos-library import are not part of the round-trip; the engine still writes
  orientation 1 only.
- **Swift 6 language mode / complete concurrency:** the project uses Swift 5
  with minimal strict concurrency. `ShotPipeline` (`Task.detached` with a
  non-`Sendable` request and progress closure) is valid there and would need
  `Sendable` work under Swift 6. `LumaMath` was checked clean with
  `-strict-concurrency=complete`; complete checking of the app target is
  deferred with the reason above.

## Tests and checks that ran

- CI run 49488174750 (macOS 26, Apple Paravirtual Metal device): **104 test
  cases** — 83 maths tests (`Tests/LumaMathTests`), 21 picture tests
  (`Tests/LumaPictureTests`: 3 CPU + 2 pure alignment + 1 CoreImage warp +
  1 ImageIO save + 14 Metal), 0 failures, 0 skipped on the runner. Runtime
  Metal shader compile, Release build for a generic iOS device, unsigned IPA,
  picture report artifact and annotations.
- Linux Swift 6.0.3: `swift test` — 88 cases (83 maths + 3 CPU + 2 pure
  alignment), 0 failures. ImageIO, CoreImage and Metal tests do not exist on
  Linux and are listed as not run.
- Earlier in pass 8, run 49484132688 appeared green but the test process
  crashed with an index-out-of-range error; the workflow had `swift test ... ||
  true`. The workflow was fixed (`331dd30`) to fail on a non-zero test exit and
  require `picture-report.md`; the test crash was a size mismatch in the new
  CoreImage test and was fixed (`56fcea3`, `e7febcb`, `127b565`).

## Limits still open (not compile errors)

- Swift 6 mode / complete concurrency checking on the app target (deferred
  above; `LumaMath` is clean, the app target is not yet checked).
- The denoise pass allocates one full-size texture per direction.
- Memory is sampled per stage, not continuously.
- Straightening resamples the merged frame once, so a tilted photo is very
  slightly softer than a level one.
- `luma_fuse` handles exactly three exposures; a longer bracket would need a
  kernel change or a documented frame cap.
- Colour fringing on a neutral hard edge is 3.1% of the step (single-step
  bilinear chroma); a colour-gradient interpolation would reduce it if a real
  photo shows it.
- `HistogramAnalyzer`'s main-thread contract is a comment;
  `CameraController` relies on it with `MainActor.assumeIsolated`.

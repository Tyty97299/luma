# Luma roadmap

Version line: 1.0.x until the owner installs a build. No release is published
tonight. The CI workflow stays in the repo and publishes only on a tag or a
manual run with `publish = true`.

## Done

- [x] Public repo, Xcode project, single app target, iOS 18 deployment target.
- [x] Liquid Glass shell: tokens, glass surfaces, haptics, accessibility labels.
- [x] Permission pattern: ask from a live screen, show the true status, offer
      Open Settings when denied.
- [x] Capture session: lens discovery by field of view, largest still format,
      Bayer DNG where offered, manual ISO/shutter/focus/Kelvin/EV.
- [x] Own engine v1: decode, align, fuse or mean-stack, tone map, denoise,
      detail, look, 10-bit Display P3 HEIF.
- [x] Gallery with EXIF, re-develop from the kept RAW, share, delete.
- [x] Compare screen: split slider and three measurements on equal pixels.
- [x] Honest capability list, read from AVFoundation at runtime.
- [x] CI workflow (GlassData-derived), unsigned IPA, release only on demand.

## In progress

- [x] Pre-capture ring buffer of preview frames.
- [x] Motion sampler: gyro and accelerometer per frame, blur rejection.
- [x] Low-light modes: Night, Night Portrait, Astro, Long Exposure, Bright Night,
      each with its own frame count, exposure ladder and stated duration.
- [x] Own Bayer demosaic (Malvar-He-Cutler) for uncompressed DNG, with the
      system decoder as a stated fallback.
- [x] Dark-frame calibration: per-ISO bias map and read noise.
- [x] Flat-field calibration: per-lens vignetting and colour shading.
- [x] Per-lens tuning table.
- [x] Region tone curves with skin protection.
- [x] Tiled merge with a memory ceiling.
- [x] Thermal and battery aware frame counts.
- [x] Cinema overlays: focus peaking, zebras, false colour.
- [x] Best-shot picker from a short burst.
- [x] Intervalometer and timelapse.
- [x] A/B tuning log in Compare.
- [x] Colour matrix from the DNG on the own demosaic path.
- [x] Ring buffer age at the press, and gyro rejection wired into capture.
- [x] Night Portrait face mask (detection and tone only).
- [x] Stated duration follows the real, thermally reduced frame count.
- [x] Tile peak corrected for the two extra textures of a 6-7 frame mean.
- [x] Compile audit of every `.swift` and `.metal` file, with every finding fixed
      or stated as unverifiable (`docs/COMPILE-AUDIT.md`).
- [x] XCTest maths suite (`Tests/LumaMathTests`): white balance, colour matrix,
      tone curve, noise fit, tile planner, sharpness ranking, exposure ladders.
- [x] On-device measurement harness: per-stage time and memory, thermal state,
      dropped frames and reason; in the photo note, Compare log and
      `metrics-log.json`; one switch, off by default.
- [x] Correctness fixes: memory trim before a stack, flat field before
      orientation, unaligned frames left out, GPU command-buffer errors surfaced,
      bias map at full precision, peaking compares real neighbours.
- [x] CI green: every push to main builds the app and runs the tests; the IPA is
      an artifact only.
- [x] Horizon maths with tests: roll from gravity, the straighten threshold, the
      upright crop and the plan the engine acts on (`GeometryMath`, 19 tests).
- [x] Horizon straightening wired end to end: the roll at the press goes into
      the bundle, the engine rotates once after the merge and crops to the
      upright frame, EXIF stays 1, and the note records the roll and rotation.
      "Straighten automatically" is on by default, 0.2 to 8 degrees.
- [x] Live glass horizon guide: a glass capsule with two tilting bars, a degree
      reading, a "Level" state inside 0.5 degrees, one soft haptic.
- [x] `CameraController` isolated to the main actor at the root: no
      `@unchecked`, no `nonisolated(unsafe)`. The five `self` captures in
      `@Sendable` closures are gone; the session queue closures capture values,
      not the controller. Zero Swift compiler warnings in CI.
- [x] Horizon note from one decision (`GeometryMath.straightenDecision`):
      "already level", "past 8°, left as shot", "not straightened, switch off".
- [x] `LevelIndicator` takes only the angle; one rule (0.5°) decides "Level".
- [x] Picture check in CI (`Tests/LumaPictureTests`): the real Metal kernels on
      synthetic frames, CPU white balance maths, a report file kept as an
      artifact and published as annotations.
- [x] Pass 6: pure black stays black at every preset (black foot in
      `luma_tonemap`); halo guard settled with a 2% overshoot budget in
      `luma_detail`; `sigmaRange` chosen against measured noise; tuning moved
      to `PhotoTuning` in `LumaMath`, called by both the engine and the bench;
      bench widened to flat field, skin and horizon; report published in at most
      six notices.
- [x] Pass 7: the two picture-building kernels now run in CI. `luma_demosaic`
      becomes Hamilton-Adams edge-directed green with colour difference
      (PhotoTuning.demosaic()); `luma_fuse` uses validity weights on raw frames
      and blends gain-normalised radiance with gains from
      PhotoTuning.exposureGain; `luma_lighten` is one pass over seven textures
      that picks the unclipped frame with the finest quantisation; white
      balance gains come from Planck's law and the CIE 1931 2° observer
      (ColorScience.blackbodyP3), with 6500 K exactly neutral; `applyLook` runs
      through a gamut-fitting 32-cube CIColorCube; Bright Night's ladder is a
      real -2/0/+2 EV shutter bracket; all five stages are measured through the
      real kernels and CoreImage and guarded with assertions.

## What the picture check measured in pass 5 (run 49451141335)

Seven real kernels on synthetic frames (`luma_tonemap`, `luma_stack`,
`luma_stack4`, `luma_stack3`, `luma_combine`, `luma_denoise`, `luma_detail`).
Flat grey 0.5190 with 0.0000% cast; merge sigma within 1% of sigma/sqrt(N);
detail kept 99.6%; dark ramp black 0.0250 (Standard), 0.1086 (Natural), 0.0950
(Bright Night); at a hard step the detail stage added 0.00% (clamp bound 0).

## What the picture check measured in pass 6 (run 49463107205, Apple Paravirtual device)

12 picture test cases ran (9 GPU kernel tests, 3 CPU picture tests) plus the
68-test maths suite: 80 tests, 0 failures, zero Swift warnings. All numbers
below come from that run. (Corrected in pass 7: the earlier pass 6 text read
71 + 12 = 83; commit 7580cda has 68 maths and 12 picture test functions.)

### 1. Black lift: before -> after (real `luma_tonemap`, 64-step dark ramp 0.000 to 0.020)

| preset | pure black before | pure black after | levels before -> after | bright end |
| --- | --- | --- | --- | --- |
| shadow lift off | 0.0000 | 0.0000 | 29 -> 29 | 0.1171 |
| Standard (0.25) | 0.0250 (6.4/255) | 0.0000 | 27 -> 27 | 0.1392 |
| Natural (0.60) | 0.1086 (27.7/255) | 0.0000 | 24 -> 24 | 0.2037 |
| Bright Night (0.95) | 0.0950 (24.2/255) | 0.0000 | 26 -> 26 | 0.2010 |

Chosen: a black foot, `smoothstep(0, 0.02, baseLuma)`, in `luma_tonemap`. It
removes the grey pedestal a contrast below 1 adds at black (Natural, contrast
0.9, added 0.05) and starts the shadow lift after black. Every preset reads
0.0000 on pure black, the ramp is monotonic, the largest repeated group is 3-4
steps, no white clipping, and the first ramp step stays pure black (1.6% of
frame pixels).

### 2. Halo guard (`luma_detail`), edge gain% (overshoot % of the step)

| guard | 128x128 and 512x64 | 4032x16 (fine 1.21 / coarse 6.05) |
| --- | --- | --- |
| strict 1.0 | 0.00 (0.00) | 0.00 (0.00) |
| halo 1.6, no slack | 0.00 (0.00) | 0.00 (0.00) |
| slack 1% | 0.44-0.45 (0.44-0.45) | 0.48-0.49 (0.48-0.49) |
| slack 2% (chosen) | 0.87-0.89 (0.87-0.89) | 0.95-0.97 (0.95-0.97) |
| slack 2.5% | 1.10-1.12 (1.10-1.12) | 1.19-1.22 (1.19-1.22) |
| slack 5% | 2.18-2.19 (2.18-2.19) | 2.35-2.38 (2.35-2.38) |
| unguarded 50% | 20.0 (20.0) | 23.3-23.4 (23.3-23.4) |

Nine cases each (three frame sizes times steps 0.05->0.60, 0.10->0.85,
0.02->0.20). Chosen: `haloLimit` 1.6 plus a slack of 2% of the local tonal
range (`PhotoTuning.detail.overshoot = 0.02`, kernel buffer 4): gain 0.87% to
0.97% with overshoot 0.87% to 0.97%, all under the 1% limit. At 2.5% slack the
overshoot crosses 1%. The strict guard (haloLimit 1.0 or 1.6 without slack)
throws away 100% of the detail at a hard step: gain 0.00% in all nine cases,
because the pixel is its own local extreme and the bound is zero. In every cell
gain equals overshoot: what the budget adds at a hard step is a bounded shift
of the edge pixel (about 1% of the step), not texture.

### 3. Denoise sweep (`sigmaRange`, two-pass, sigmaSpace 2.7, radius 2)

Theory for pure noise through this kernel: drop 79.75% (sigma factor 0.2025).
Input noise after tone map: sigma 0.02232.

| sigmaRange | noise drop % | hard-step detail kept % | low-contrast detail kept % |
| --- | --- | --- | --- |
| 0.015 | 58.31 | 99.64 | 98.58 |
| 0.02 | 68.61 | 99.64 | 98.58 |
| 0.03 | 76.13 | 99.64 | 98.58 |
| 0.04384 (chosen) | 78.26 | 99.64 | 95.77 |
| 0.05 | 78.56 | 99.64 | 88.70 |
| 0.06 | 78.82 | 99.64 | 67.06 |
| 0.08 | 79.02 | 99.64 | 29.23 |
| 0.10 | 79.08 | 99.64 | 15.23 |
| 0.12 | 79.11 | 99.64 | 10.07 |
| 0.16 | 79.15 | 98.44 | 6.56 |
| 0.18 | 79.15 | 95.25 | 5.87 |
| 0.20 | 79.15 | 88.89 | 5.37 |
| 0.30 | 79.16 | 36.24 | 4.35 |

Literal brief rule (largest drop with hard-step detail at or above 90%):
sigmaRange 0.18, 79.15% drop, 95.25% hard-step detail, but only 5.87%
low-contrast detail. Chosen: keep `sigmaRange` 0.04384 (ISO 400, strength 0.5),
overriding the literal rule because 0.18 keeps only 5.87% of low-contrast
detail: drop 78.26% against 79.75% theory (1.48 points) and 0.89 points below
the rule's 0.18 frontier (79.15%), with hard-step detail 99.64% and
low-contrast detail 95.77%. No setting reaches the theory ceiling while
keeping low-contrast detail above 90% (0.05 already drops it to 88.70%).

### 4. Shared parameters

`Luma/Engine/PhotoTuning.swift` (in `LumaMath`, pinned by 4 tests in
`PhotoTuningTests`) now owns the tone-map presets and look/mode curves, denoise
(`sigmaRange`, `radius`, `sigmaSpace`), detail (`amount`, `micro`,
`edgeThreshold`, `haloLimit`, `overshoot`, fine/coarse sigmas) and
`skinStrength`. `LumaEngine` and `EnginePictureTests` both call it; the engine
no longer keeps its own copy of any of these numbers.

### 5. Widened bench

- **Flat field** (0.18 grey, vignette 1 - 0.45 r^2; uncorrected 0.0998 to
  0.1800, spread 44.5%): after real `luma_flat_field` with 1/vignette gain,
  0.1798 to 0.1801, spread 0.14%, worst deviation 0.0002 (0.05/255), colour
  cast 0.00000. Constant colour gain (1.05, 1.00, 0.95): centre (0.1890,
  0.1801, 0.1710) against expected (0.1890, 0.1800, 0.1710). Limit: one
  luminance gain per pixel times a constant colour gain; a per-channel colour
  vignette is not corrected.
- **Skin** (`luma_skin` at strength 0.85): hue is held (light -0.06 deg, medium
  +0.04 deg, deep +0.00 deg), saturation falls (0.3500 to 0.2948, 0.4615 to
  0.3934, 0.5000 to 0.4554) and luma is held (within 0.0002). Warm red-leaning
  skin (0.95, 0.60, 0.45): the red clamp r <= luma + 0.20 fires, hue +1.61
  deg, luma 0.6636 to 0.6565. Neutral grey and blue sky are unchanged.
- **Horizon** (240 x 180 tilted edge, engine rotation + crop through a CoreImage
  software renderer): residual tilt 0.02, 0.00, 0.00, 0.01, 0.01 deg for rolls
  3, 4, -4, 5, 8. Crop 225x168 (87.5%), 220x165 (84.0%), 216x162 (81.0%),
  204x153 (72.2%), matching `GeometryMath.uprightCrop`. Pixels outside the scene
  range: 0. Interior pixels with alpha < 250: 0; border pixels: 6, 1, 4, 3, 1
  (minimum alpha 180, 247, 192, 202, 242) from resampling on the outer edge.
  Every corner reads real scene values 0.10 or 0.60, never a wedge.
- **Re-verified unchanged:** flat grey 0.5190 with 0.0000% cast; merge sigma
  0.991 to 1.001 of sigma/sqrt(N); detail kept 99.6% (sharp/soft 331.9x); CPU
  white balance residual cast 0.000000%.

### What is still unmeasured (needs a camera or a real GPU)

- `luma_demosaic`, `luma_fuse`, `luma_lighten`, frame alignment, `applyLook`
  (CoreImage filters), the app's `CIColorMatrix` white balance, HEIF encode and
  EXIF: not run by the bench.
- Real lens calibration files and per-channel colour vignettes for
  `luma_flat_field`; faces in a photograph for `luma_skin`; a real photo for
  horizon rotation; the engine's `CIGaussianBlur` layers (same sigmas, other
  code) and the phone GPU (the bench ran on Apple Paravirtual device).

## What the picture check measured in pass 7 (run 49476726046, Apple Paravirtual device)

88 tests ran (71 maths, 17 picture: 3 CPU, 14 Metal), 0 failures, zero Swift
compiler warnings. All numbers below come from that final run on commit
`fca0926` (the run that built the app and IPA; the first green run 49473707062
on `9d23696` gave the same demosaic, fusion, lighten and CoreImage numbers, and
the docs run 49474910472 was green). The before numbers come from the baseline
run 49470838779 on commit `21acb1f`. Guards are now assertions, so a regression
fails CI.

Audit follow-ups in this pass: the Bright Night ladder is now a real −2/0/+2 EV
shutter bracket (`b34ef79`; before, all three frames had the same exposure and
the engine would read gains 1/1/1); the demosaic grey-ramp bounds are asserted,
not only printed; the bench reports the 4.0 linear ceiling (+2.00 stops) and
checks the seven-frame equal-gain lighten branch used by Long Exposure.

### 1. Demosaic (`luma_demosaic`, synthetic RGGB, 16-bit raw, identity WB/matrix)

Fix: Hamilton-Adams green at red/blue sites (gradient correction + smaller
gradient axis, 5x5), red/blue from the four-neighbour colour difference, green
clamped to its four raw neighbours. Tuning in `PhotoTuning.demosaic()`
(`greenGradient` 1, `edgeDirected` 1, `clampGreen` 1), kernel buffer 6.

| metric | before | after |
| --- | --- | --- |
| chart ΔE mean / max (24 patches) | 9.66 / 27.86 (yellow) | **0.01 / 0.05** (yellow green) |
| RGB error mean / max | 13.84% / 39.72% (green) | **0.04% / 0.08%** (green) |
| grey ramp channel spread max | 0.062/255 | **0.000/255** |
| grey ramp luma error max | 0.125/255 | 0.125/255 |
| slanted-edge zipper (% of step) | 2.757% | **0.297%** |
| slanted-edge colour fringing (% of step) | 35.437% | **3.107%** |
| line-pair false colour RMS / max (% of amplitude) | 16.49% / 24.97% | **0.00% / 0.00%** |
| line-pair luma contrast kept | 101.5% | 100.0% |

Colour chart ΔE 76 after the fix (worst per patch):

| patch | sRGB | ΔE | error |
| --- | --- | --- | --- |
| yellow green | 157,188,64 | 0.05 | 0.07% |
| light skin | 194,150,130 | 0.03 | 0.07% |
| purplish blue | 80,91,166 | 0.03 | 0.06% |
| green | 70,148,73 | 0.03 | 0.08% |
| blue flower | 133,128,177 | 0.02 | 0.04% |
| red | 175,54,60 | 0.02 | 0.05% |
| yellow | 231,199,31 | 0.02 | 0.04% |
| cyan | 8,133,161 | 0.02 | 0.05% |
| neutral 8 | 200,200,200 | 0.02 | 0.07% |
| neutral 6.5 | 160,160,160 | 0.02 | 0.06% |
| the other 14 patches | — | 0.00–0.01 | 0.01–0.05% |

The remaining 3.1% fringing is on the two pixels at a neutral hard edge
(bilinear chroma across the step); luma error there is 0.297% RMS. Limit of
this proof: synthetic RGGB only, identity WB/matrix, flat patches, ramp, one
slanted edge, 2-px line pairs.

### 2. Exposure fusion (`luma_fuse`) and lighten (`luma_lighten`), 3-frame bracket −2/0/+2 EV, 10-bit

Fix: gains 4, 1, 0.25 from `PhotoTuning.exposureGain` (shutter/ISO). Fusion
weights come from the raw frames: `(luma/0.08)^3 * (1 - smoothstep(0.92,
0.995, maxChannel))`; the blend adds gain-normalised radiance; all clipped or
crushed falls back to the highest normalised radiance. Lighten is one pass
over seven textures: equal gains keep per-channel max (plain lighten), a
bracket picks the unclipped frame with the largest raw luma, else the highest
normalised radiance. Tuning in `PhotoTuning.bracket()`.

| metric | fuse before | **fuse after** | lighten before | **lighten after** |
| --- | --- | --- | --- | --- |
| highlight 1.6 → linear (stops above base clip) | 1.000 (+0.00) | **1.600 (+0.68)** | 1.000 (+0.00) | **1.600 (+0.68)** |
| ceiling: scene 4.0 all clipped → linear (stops) | not measured | **4.000 (+2.00)** | not measured | **4.000 (+2.00)** |
| scene 0.5 → output | 0.500 | 0.500 | 1.000 | **0.500** |
| dark 0.0005 error vs truth | +96% | **+9%** | +291% | **−2%** |
| dark ramp nonzero (12 steps, base 7/12) | 7/12 | **12/12** | 12/12 | 12/12 |
| dark ramp within 25% (base 5/12) | 5/12 | **11/12** | 0/12 | **11/12** |
| neutral 0.18 spread / luma error | 0.000 lv / −0.11% | 0.000 lv / −0.11% | 0.000 lv / +300.12% | **0.000 lv / +0.03%** |
| 7-stop gradient display error mean / max | 2.23 / 18.90 lv | **0.05 / 0.22 lv** | 52.59 / 93.96 lv | **0.03 / 0.13 lv** |
| smooth gradient seam (max excess step) | +0.65 lv | **+0.35 lv** | +1.11 lv | **+0.17 lv** |
| frame seam (flat 1.6 next to ±20% texture) | −16.28 lv | **−0.02 lv** | +2.16 lv | **−0.02 lv** |
| equal-gain lighten, 7 frames (pixel-wise max) | not measured | — | not measured | **worst error 0.0002** |

Gains in the bench come from the app's own `CaptureMode.brightNight.steps`
ladder, now a real shutter bracket (dark, base, bright at ×1/4, ×1, ×4 shutter,
equal ISO, bright ≤ 0.2 s) pinned by `BracketTests`. Limit of this proof:
three synthetic frames, no motion, no alignment error, 10-bit quantisation; no
real bracket captured on a phone, no 14-bit linear, no >3-frame fusion. The
equal-gain seven-frame lighten branch is measured on synthetic frames only.

### 3. White balance through CoreImage (`CIColorMatrix`)

Fix: `ColorScience.blackbodyP3(kelvin)` integrates Planck's law against the
CIE 1931 2° observer every 10 nm, converts XYZ to linear Display P3 and
normalises on green relative to the 6500 K blackbody (6500 K = exactly 1/1/1).
Device gains divide by the smallest gain, then clamp to [1, 1.5] or [1, 2].

| temperature | output before (spread 1/255) | output after | spread after |
| --- | --- | --- | --- |
| 3000 K | 1.2171, 1.0000, 0.5967 (158.194) | **0.9997, 1.0000, 0.9996** | **0.112** |
| 4500 K | 1.0531, 1.0000, 0.7936 (66.165) | **1.0004, 1.0000, 1.0001** | **0.112** |
| 6500 K | 0.9965, 1.0000, 1.0163 (5.039) | **1.0000, 1.0000, 1.0000** | **0.000** |

All three temperatures are within 1/255 (spread ≤ 0.112 levels). The bench
builds its neutral card from published CIE Planckian xy, not from
`ColorScience`. Limit: not a real grey card or the camera's own sensor gains.

### 4. Look through CoreImage (`CIColorCube` 32 + `CIVignette`)

Fix: a 32-cube applies luma-preserving saturation and blackbody-relative
warmth (6500 K to 6500 + warmth), then compresses chroma toward the pixel's
luma so every channel stays in [0, 1]; black maps to black; mono = luma.
`CIVignette` (0.22, 1.9) runs only for standard, vivid and warm. Old warmth
had the direction reversed (planckian weights < 1 on red); the new warm look
raises red above blue.

| look | max output before (>1.0 / flat at 1.0) | max output after (>1.0 / flat) | black out | neutral 0.18 before | neutral 0.18 after | white out |
| --- | --- | --- | --- | --- | --- | --- |
| standard | 1.0406 (3 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1789, 0.1800 | 1.0000 |
| vivid | 1.1488 (5 / 1) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1799, 0.1799 | 1.0000 |
| natural | 1.0000 (0 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1795, 0.1789, 0.1795 | 1.0000 |
| warm | 1.0955 (2 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1733, 0.1804, 0.1934 | **0.1799, 0.1750, 0.1633** | 1.0000 |
| mono | 1.0000 (0 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1799, 0.1799 | 1.0000 |

Limits: neutral ramps plus six flat colour patches through the CoreImage
software renderer, not a photograph and not the phone GPU; cube interpolation
between lattice points is not compared with a continuous curve; the vignette
is read at the patch centre.

### What pass 7 still leaves unmeasured

- Real iPhone: DNG layout, colour matrix, black/white levels, sensor colour
  gains, real RAW demosaic, real bracketed captures with real shutter/ISO and
  14-bit linear frames, 4+ frame fusion, 7-frame lighten with motion, the
  Bright Night ladder's custom exposure and EXIF round-trip on hardware, frame
  alignment and its error (synthetic bench only in pass 8), real lens
  calibration and per-channel colour vignette, faces in a photograph, real
  photo for horizon and look, the app's own `makeComputePipelineState`, real
  HEIF encode of the engine's 10-bit output and EXIF on hardware, kernel speed,
  thermal drift, memory pressure, Swift 6 mode.
- Kernel limits measured and kept: 3.1% colour fringing at a neutral hard
  edge; `luma_fuse` takes exactly three exposures; the look cube is 32^3.

## What the picture check measured in pass 8 (run 49488174750, Apple Paravirtual device)

### 1. Frame alignment bench (synthetic frames with known motion)

Three frames per case (reference plus frames moved by +motion and −motion),
independent noise sigma 0.02, exposures 1.00 / 0.78 / 1.22. Plane 512x384 over
4032x3024 (7.875 px/plane px) or 8000x6000 (15.625 px/plane px); sharpness is
Laplacian variance of the central 464x336 crop; detail is Laplacian correlation
with the noise-free scene.

| case | residual shift (px) | residual rotation (deg) | sharp aligned | sharp perfect | sharp no-align | aligned / perfect | detail aligned | detail no-align |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| shift 1 px | 0.048 | 0.0003 | 0.00250 | 0.00251 | 0.00257 | 99.8% | 0.7935 | 0.7819 |
| shift 4 px | 0.026 | 0.0003 | 0.00217 | 0.00217 | 0.00247 | 100.0% | 0.8501 | 0.7749 |
| shift 12 px | 0.021 | 0.0007 | 0.00217 | 0.00217 | 0.00186 | 100.0% | 0.8493 | 0.6824 |
| rotation 0.2 deg | 0.017 | 0.0003 | 0.00216 | 0.00216 | 0.00243 | 100.0% | 0.8495 | 0.7668 |
| rotation 1 deg | 0.007 | 0.0001 | 0.00221 | 0.00221 | 0.00160 | 100.0% | 0.8408 | 0.4105 |
| shift 6 px + 0.6 deg | 0.011 | 0.0001 | 0.00221 | 0.00221 | 0.00183 | 100.0% | 0.8413 | 0.5595 |
| 48 MP: 12 px + 0.8 deg | 0.047 | 0.0004 | 0.00220 | 0.00220 | 0.00170 | 100.0% | 0.8419 | 0.4752 |

Verdict: pass. Guards: residual shift ≤ 0.25 px (≤ 0.5 px at 48 MP), residual
rotation ≤ 0.02°, aligned sharpness ≥ 98% of perfect, aligned detail fidelity
above no alignment. Raw Laplacian variance can be higher without alignment on
tiny motion because ghosting adds false edges; detail fidelity separates them.
The 48 MP case is measured on the same 512x384 alignment plane, not on a full
48 MP texture.

### 2. Gyro picker and aligner (invented rates)

Rates `[2.0, 14.0, 13.5, 0.5]` deg/s, reference index 1 at 14.0 deg/s: dropped
index 2 only; kept ids `[0, 1, 3]`; reference never dropped. Kept-frame
rotation errors 0.0003 / 0.0006 / 0.0005°, residual shifts 0.009 / 0.009 /
0.008 px. CoreImage alignment path: estimated (4.996, 3.004) px, 0.500°,
interior correlation 0.9999, RMS 1.744/255.

### 3. Save round-trip through ImageIO HEIF

Proved: 96x64 Display P3 HEIF decodes as 96x64, ColorModel RGB, ProfileName
Display P3, colour space `kCGColorSpaceDisplayP3`; orientation 1 after
straightening; orientation 6 portrait (raw 120x90) reads EXIF 6 and displays
90x120; EXIF ISO 800, 1/60 s, 6.86 mm, lens model, dateTimeOriginal and
userComment `Luma engine - Photo`; TIFF Software `Luma 1.0.1` all survive.
Lost and fixed: the original middle dot in `Luma engine · Photo` was read back
as `?`; the writer now uses an ASCII hyphen. DNG: ImageIO writable types omit
`com.adobe.raw-image`, so the workspace cannot write one and no DNG round-trip
was measured. Per-shot `sourceNote`/`mergeNote` live in ShotLibrary JSON, not
HEIF. The engine still writes orientation 1 only.

### What pass 8 leaves unmeasured

- Real phone bracket alignment with rolling shutter, motion blur, parallax and
  lens distortion; a real 48 MP texture; shifts beyond 12 full px; rotations
  above 1° (the scan covers ±2°); live CoreMotion rates; alignment on the phone
  GPU and full engine merge.
- Engine 10-bit HEIF output through PhotoEncoder (round-trip used synthetic
  8-bit CGImages); DNG round-trip (ImageIO has no DNG writer); Photos-library
  import; orientation 6 from the engine itself.
- Complete concurrency checking on the app target (deferred; `LumaMath` builds
  clean under `-strict-concurrency=complete`, but capture/render/SwiftUI
  isolation needs a dedicated pass; the app target has not been warning-scoped
  yet). The alignment-rejection note bug found by the pass 8 audit is fixed in
  the engine (a single-frame fallback no longer claims a merge).

## Next

- [ ] First measured run on the owner's iPhone with the harness on: engine time
      per stage, peak memory, thermal drift, dropped frames, and whether the
      straightened photo is level. Include one Bright Night bracket to confirm
      the ladder's exposures and EXIF gains reach the engine on hardware.
- [ ] Tune the per-lens table from the measured numbers.
- [ ] Decide on dual-camera capture after measuring the thermal cost.
- [ ] Auto keystone from pitch and focal length, after the horizon is seen on a
      real photo.
- [ ] Build and publish 1.0.1 when the owner says so.
- [x] Pass 8 (run 49488174750): alignment bench on synthetic motion (shift
      1/4/12 px, rotation 0.2/1°, combined, 48 MP), rewritten `FrameAligner`
      (512-px luma plane, coarse translation, angle scan, multi-scale
      Gauss-Newton, Catmull-Rom), `MotionPicker` gyro rate test including the
      reference above 12 deg/s, ImageIO HEIF save round-trip with orientation 1
      and 6 and metadata assertions, CI crash masking fixed.
- [ ] **Pass 9: enable complete Swift concurrency checking on the app target
      and fix its warnings at the root.** This was deferred from pass 8 because
      `LumaMath` is clean under `-strict-concurrency=complete` while the app
      target spans AVFoundation callbacks, CoreMotion, CoreImage/Metal,
      `Task.detached` pipelines and SwiftUI; flip `SWIFT_STRICT_CONCURRENCY`
      only when the isolation/Sendable changes are ready.
- [ ] Then the remaining bench gaps only when numbers ask: a real DNG and a
      real bracket through the bench (where the phone or a checked-in fixture
      allows); colour-gradient interpolation for the 3.1% edge fringing if a
      real photo shows it; a >3-frame fuse path only if capture ever produces
      more than three exposures.
- [ ] Note for the next pass: the two remaining CI notices are tooling (Node 20
      deprecation, AppIntents metadata) and not from Luma's code.

## Rules that do not change

- Everything on device. No network, no account, no ads.
- No upscaling, no invented detail, no face changes.
- No claim of a win without a measurement.

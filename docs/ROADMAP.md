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

## What the picture check measured in pass 5 (run 49451141335)

Seven real kernels on synthetic frames (`luma_tonemap`, `luma_stack`,
`luma_stack4`, `luma_stack3`, `luma_combine`, `luma_denoise`, `luma_detail`).
Flat grey 0.5190 with 0.0000% cast; merge sigma within 1% of sigma/sqrt(N);
detail kept 99.6%; dark ramp black 0.0250 (Standard), 0.1086 (Natural), 0.0950
(Bright Night); at a hard step the detail stage added 0.00% (clamp bound 0).

## What the picture check measured in pass 6 (run 49463107205, Apple Paravirtual device)

12 picture test cases ran (9 GPU kernel tests, 3 CPU picture tests) plus the
71-test maths suite: 83 tests, 0 failures, zero Swift warnings. All numbers
below come from that run.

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

## Next

- [ ] First measured run on the owner's iPhone with the harness on: engine time
      per stage, peak memory, thermal drift, dropped frames, and whether the
      straightened photo is level.
- [ ] Tune the per-lens table from the measured numbers.
- [ ] Decide on dual-camera capture after measuring the thermal cost.
- [ ] Auto keystone from pitch and focal length, after the horizon is seen on a
      real photo.
- [ ] Build and publish 1.0.1 when the owner says so.
- [ ] Note for the next pass: the two remaining CI notices are tooling (Node 20
      deprecation, AppIntents metadata) and not from Luma's code.

## Rules that do not change

- Everything on device. No network, no account, no ads.
- No upscaling, no invented detail, no face changes.
- No claim of a win without a measurement.

# Luma measurements — passes 1 to 10

This file restores the measured record that lived in `docs/COMPILE-AUDIT.md`
and `docs/ROADMAP.md` through pass 8, before the pass 9 docs rewrite removed the
tables. Sources: commit `93fe1fe` (the last pre-rewrite docs), plus pass 9 and
pass 10 run annotations. Every number is from a CI run on `macos-26` with synthetic frames
on an Apple Paravirtual Metal device and the CoreImage software renderer, unless
the row says otherwise. No physical iPhone run is in this record.

## Run ledger

| Pass | Run | Commit | Proof |
| --- | --- | --- | --- |
| 2 | 49439147868 | `02aa01e` | First real compile of app target; 42 tests. |
| 3 | 49442421524 | `20dbdd6` | 55 tests; `GeometryMath` added. |
| 4 | 49445219725 | `98f3d97` | 61 tests; straighten wired; `CameraController` `@MainActor` at root; zero warnings. |
| 5 | 49451141335 | `8ec944c` | Picture report as annotation; 75 tests. |
| 5 | 49452057779 | `a361877` | Closing run; flat grey 0.5190, 0.0000% cast; merge sigma within 1% of sigma/sqrt(N); detail kept 99.6%. |
| 6 | 49463107205 | pass 6 bench | 80 tests (68 maths + 12 picture); black foot, halo, denoise, flat field, skin, horizon numbers below. |
| 7 | 49470838779 | `21acb1f` | Baseline: demosaic, fusion, lighten, WB, look "before" numbers. |
| 7 | 49476726046 | `fca0926` | Final green code run; 88 tests; all pass-7 "after" numbers below. |
| 8 | 49488174750 | `127b565` | Final green code run; 104 tests; alignment, gyro, CoreImage warp, HEIF save round-trip. |
| 9 | 49504261250 | `3f2c5a7` | Orientation 16/16; concurrency warnings 42 → 0; 10-bit HEIF. |
| 9 | 49514042095 | `2760546` | Final green code run; orientation, 10-bit and demosaic guards pass. |
| 10 | 49566235991 | `de534f1` | Simulator UI green: 3 tests pass, 14 screenshots (iPhone 17e, iOS 26.5). Build 49566235703 green but 3 Luma warnings. |
| 10 | 49571555527 (build) | `98a6198` | Build green: 0 Luma warnings (1 tooling notice); unsigned IPA. |
| 10 | 49571555486 | `98a6198` | Simulator rerun cancelled while queued (~15 min), no step ran; not a pass and not a test failure. |
| 10 | 49575616682 | `3739272` | Simulator green after docs commit: 3 tests pass, 14 screenshots; build 49575616635 green. |
| 10 | 49580860685 | `52586ea` | Simulator attempts 1 to 3 cancelled while queued (~15 min each), no step ran; not passes and not test failures. |
| 10 | 49580860648 (build) | `52586ea` | Final build green: 0 Luma warnings (1 tooling notice); unsigned IPA. |
| 10 | 49590149019 | `712dc84` | Final simulator green after audit fixes: 3 tests pass, 14 screenshots (main 142.851 s, camera denied 21.514 s, photos denied 55.730 s); all 14 viewed. |

Linux Swift 6.0.3 also ran `swift test`: 88 cases (83 maths + 3 CPU + 2 pure
alignment), 0 failures. ImageIO, CoreImage and Metal tests do not exist there.

## Pass 4–5: first engine picture checks (run 49452057779)

- Flat grey 0.5190, cast 0.0000%.
- Merge noise sigma 0.991–1.001 of sigma/sqrt(N).
- Detail kept 99.6%; sharp/soft 331.9x.
- Dark ramp black before the pass 6 fix: Standard 0.0250, Natural 0.1086,
  Bright Night 0.0950; detail at a hard step 0.00% (clamp bound 0).

## Pass 6: tone map, halo guard and denoise

### 1. Tonemap black lift (real `luma_tonemap`, 64-step dark ramp 0.000–0.020)

| preset | pure black before | pure black after | levels before → after | bright end |
| --- | --- | --- | --- | --- |
| shadow lift off | 0.0000 | 0.0000 | 29 → 29 | 0.1171 |
| Standard (0.25) | 0.0250 (6.4/255) | 0.0000 | 27 → 27 | 0.1392 |
| Natural (0.60) | 0.1086 (27.7/255) | 0.0000 | 24 → 24 | 0.2037 |
| Bright Night (0.95) | 0.0950 (24.2/255) | 0.0000 | 26 → 26 | 0.2010 |

Chosen: black foot `smoothstep(0, 0.02, baseLuma)` in `luma_tonemap`. It
removes the grey pedestal a contrast below 1 adds at black (Natural, contrast
0.9, added 0.05) and starts shadow lift after black. Every preset reads 0.0000
on pure black; ramp is monotonic, largest repeated group 3–4 steps, no white
clipping, first ramp step stays pure black (1.6% of frame pixels).

### 2. Halo guard (`luma_detail`), edge gain% (overshoot % of the step)

| guard | 128x128 and 512x64 | 4032x16 (fine 1.21 / coarse 6.05) |
| --- | --- | --- |
| strict 1.0 | 0.00 (0.00) | 0.00 (0.00) |
| halo 1.6, no slack | 0.00 (0.00) | 0.00 (0.00) |
| slack 1% | 0.44–0.45 (0.44–0.45) | 0.48–0.49 (0.48–0.49) |
| **slack 2% (chosen)** | **0.87–0.89 (0.87–0.89)** | **0.95–0.97 (0.95–0.97)** |
| slack 2.5% | 1.10–1.12 (1.10–1.12) | 1.19–1.22 (1.19–1.22) |
| slack 5% | 2.18–2.19 (2.18–2.19) | 2.35–2.38 (2.35–2.38) |
| unguarded 50% | 20.0 (20.0) | 23.3–23.4 (23.3–23.4) |

Nine cases each (three frame sizes × steps 0.05→0.60, 0.10→0.85,
0.02→0.20). Chosen: `haloLimit` 1.6 plus 2% of local tonal range
(`PhotoTuning.detail.overshoot = 0.02`, kernel buffer 4): gain 0.87%–0.97% and
overshoot 0.87%–0.97%, all under the 1% limit. At 2.5% slack overshoot crosses
1%. The strict guard throws away 100% of detail at a hard step (gain 0.00% in
all nine cases) because the pixel is its own local extreme and the bound is
zero. Gain equals overshoot in every cell: the budget adds a bounded ~1%
edge-pixel shift, not texture.

### 3. Denoise sweep (`sigmaRange`, two-pass, sigmaSpace 2.7, radius 2)

Theory for pure noise through this kernel: drop 79.75% (sigma factor 0.2025).
Input noise after tone map: sigma 0.02232.

| sigmaRange | noise drop % | hard-step detail kept % | low-contrast detail kept % |
| --- | --- | --- | --- |
| 0.015 | 58.31 | 99.64 | 98.58 |
| 0.02 | 68.61 | 99.64 | 98.58 |
| 0.03 | 76.13 | 99.64 | 98.58 |
| **0.04384 (chosen)** | **78.26** | **99.64** | **95.77** |
| 0.05 | 78.56 | 99.64 | 88.70 |
| 0.06 | 78.82 | 99.64 | 67.06 |
| 0.08 | 79.02 | 99.64 | 29.23 |
| 0.10 | 79.08 | 99.64 | 15.23 |
| 0.12 | 79.11 | 99.64 | 10.07 |
| 0.16 | 79.15 | 98.44 | 6.56 |
| 0.18 | 79.15 | 95.25 | 5.87 |
| 0.20 | 79.15 | 88.89 | 5.37 |
| 0.30 | 79.16 | 36.24 | 4.35 |

Literal rule (largest drop with hard-step detail ≥ 90%): `sigmaRange` 0.18,
79.15% drop, 95.25% hard-step detail, but only 5.87% low-contrast detail.
Chosen 0.04384 (ISO 400, strength 0.5), overriding the literal rule: drop 78.26%
against 79.75% theory (1.48 points below theory, 0.89 points below the 0.18
frontier), 99.64% hard-step detail, 95.77% low-contrast detail. No setting
reaches theory while keeping low-contrast detail above 90% (0.05 already drops
it to 88.70%).

### 4. Shared tuning and widened bench

`Luma/Engine/PhotoTuning.swift` (in `LumaMath`, 4 pinned tests) owns tone-map
presets, look/mode curves, denoise (`sigmaRange`, `radius`, `sigmaSpace`),
detail (`amount`, `micro`, `edgeThreshold`, `haloLimit`, `overshoot`,
fine/coarse sigmas) and `skinStrength`; both `LumaEngine` and the bench call it.

- **Flat field** (0.18 grey, vignette `1 - 0.45 r^2`; uncorrected 0.0998–0.1800,
  spread 44.5%): after real `luma_flat_field` with 1/vignette gain, 0.1798–0.1801,
  spread **0.14%**, worst deviation 0.0002 (0.05/255), colour cast 0.00000.
  Constant colour gain (1.05, 1.00, 0.95): centre (0.1890, 10.1801, 0.1710)
  against expected (0.1890, 0.1800, 0.1710). Limit: one luminance gain per pixel
  times a constant colour gain; per-channel colour vignette is not corrected.
- **Skin** (`luma_skin` at 0.85): hue held (light −0.06°, medium +0.04°, deep
  +0.00°), saturation falls (0.3500→0.2948, 0.4615→0.3934, 0.5000→0.4554), luma
  held within 0.0002. Warm red-leaning skin (0.95, 0.60, 0.45): red clamp
  `r <= luma + 0.20` fires, hue +1.61°, luma 0.6636→0.6565. Neutral grey and
  blue sky unchanged.
- **Horizon** (240×180 tilted edge, engine rotation + crop through CoreImage
  software renderer): residual tilt 0.02, 0.00, 0.00, 0.01, 0.01° for rolls 3,
  4, −4, 5, 8. Crop 225×168 (87.5%), 220×165 (84.0%), 216×162 (81.0%), 204×153
  (72.2%), matching `GeometryMath.uprightCrop`. Pixels outside scene range: 0;
  interior alpha < 250: 0; border pixels 6, 1, 4, 3, 1 (minimum alpha 180, 247,
  192, 202, 242) from resampling at the outer edge. Every corner reads real
  scene values 0.10 or 0.60, never a wedge.

## Pass 7: demosaic, fusion, white balance, look

Baseline run 49470838779 (`21acb1f`); final run 49476726046 (`fca0926`);
88 tests (71 maths + 17 picture: 3 CPU, 14 Metal), 0 failures.

### 1. Demosaic delta-E (`luma_demosaic`, synthetic RGGB, 16-bit raw, identity WB/matrix)

Fix: Hamilton-Adams edge-directed green at red/blue sites (gradient correction
+ smaller gradient axis, 5×5), red/blue from four-neighbour colour difference,
green clamped to four raw neighbours. Tuning in `PhotoTuning.demosaic()`
(`greenGradient` 1, `edgeDirected` 1, `clampGreen` 1), kernel buffer 6.

| metric | before | after |
| --- | --- | --- |
| chart ΔE mean / max (24 patches, CIE76) | 9.66 / 27.86 (yellow) | **0.01 / 0.05** (yellow green) |
| RGB error mean / max | 13.84% / 39.72% (green) | **0.04% / 0.08%** (green) |
| grey ramp channel spread max | 0.062/255 | **0.000/255** |
| grey ramp luma error max | 0.125/255 | 0.125/255 |
| slanted-edge zipper (% of step) | 2.757% | **0.297%** |
| slanted-edge colour fringing (% of step) | 35.437% | **3.107%** |
| line-pair false colour RMS / max (% amplitude) | 16.49% / 24.97% | **0.00% / 0.00%** |
| line-pair luma contrast kept | 101.5% | 100.0% |

Worst chart patches after fix (ΔE / error): yellow green 0.05 / 0.07%, light
skin 0.03 / 0.07%, purplish blue 0.03 / 0.06%, green 0.03 / 0.08%, blue flower
0.02 / 0.04%, red 0.02 / 0.05%, yellow 0.02 / 0.04%, cyan 0.02 / 0.05%,
neutral 8 0.02 / 0.07%, neutral 6.5 0.02 / 0.06%; the other 14 patches
0.00–0.01 / 0.01–0.05%. Guards: ΔE mean ≤ 0.5, max ≤ 1.0, RGB mean ≤ 1%, max
≤ 1.5%, ramp spread/luma ≤ 1/255, zipper ≤ 1%, fringing ≤ 5%, line-pair false
colour max ≤ 1%, contrast ≥ 95%. Limit: synthetic RGGB, identity WB/matrix,
flat patches, ramp, one slanted neutral edge, 2-px line pairs.

### 2. Exposure fusion (`luma_fuse`) and lighten (`luma_lighten`), 3-frame bracket −2/0/+2 EV, 10-bit

Gains 4, 1, 0.25 from `PhotoTuning.exposureGain` (shutter/ISO). Fusion weights
from raw frames: `(luma/0.08)^3 * (1 - smoothstep(0.92, 0.995, maxChannel))`;
blend adds gain-normalised radiance; all clipped or crushed falls back to
highest normalised radiance. Lighten is one pass over seven textures: equal
gains keep per-channel max, a bracket picks the unclipped frame with largest raw
luma, else highest normalised radiance. Tuning in `PhotoTuning.bracket()`.

| metric | fuse before | **fuse after** | lighten before | **lighten after** |
| --- | --- | --- | --- | --- |
| highlight 1.6 → linear (stops above base clip) | 1.000 (+0.00) | **1.600 (+0.68)** | 1.000 (+0.00) | **1.600 (+0.68)** |
| ceiling: scene 4.0 all clipped → linear (stops) | not measured | **4.000 (+2.00)** | not measured | **4.000 (+2.00)** |
| scene 0.5 → output | 0.500 | 0.500 | 1.000 | **0.500** |
| dark 0.0005 error vs truth | +96% | **+9%** | +291% | **−2%** |
| dark ramp nonzero (12 steps; base 7/12) | 7/12 | **12/12** | 12/12 | 12/12 |
| dark ramp within 25% (base 5/12) | 5/12 | **11/12** | 0/12 | **11/12** |
| neutral 0.18 spread / luma error | 0.000 lv / −0.11% | 0.000 lv / −0.11% | 0.000 lv / +300.12% | **0.000 lv / +0.03%** |
| 7-stop gradient display error mean / max | 2.23 / 18.90 lv | **0.05 / 0.22 lv** | 52.59 / 93.96 lv | **0.03 / 0.13 lv** |
| smooth gradient seam (max excess step) | +0.65 lv | **+0.35 lv** | +1.11 lv | **+0.17 lv** |
| frame seam (flat 1.6 next to ±20% texture) | −16.28 lv | **−0.02 lv** | +2.16 lv | **−0.02 lv** |
| equal-gain lighten, 7 frames (pixel-wise max) | not measured | — | not measured | **worst error 0.0002** |

Guards: highlight > 1.55 linear at scene 1.6; ceiling 4.0 ± 0.05; 0.5 within
0.01; dark within 30%; dark ramp 12/12 nonzero and ≥ 10/12 within 25%; grey
spread < 0.1 level and error < 0.5%; gradient mean error < 0.5 level; both seams
within 1 level; equal-gain lighten worst error < 0.002.

**Bright Night ladder fix (`b34ef79`).** Before, all three frames kept the same
shutter/ISO and only filled an unused `bias` field, so `exposureGain` read
1/1/1 and fusion kept the base clip. Now a real shutter bracket (dark, base,
bright at ×1/4, ×1, ×4 shutter, equal ISO, bright capped at 0.2 s), biases
−2/0/+2. `BracketTests` pins the 4:1 shutter ratios and 4/1/0.25 gains; bench
drives gains from `CaptureMode.brightNight.steps`.

### 3. White balance through CoreImage (`PhotoLook.applyWhiteBalance`, `CIColorMatrix`)

Method: gains from `ColorScience.whiteBalanceGains(kelvin:)` — Planck's law
integrated against the CIE 1931 2° observer every 10 nm, XYZ → linear Display
P3, normalised on green relative to the 6500 K blackbody (6500 K = exactly
1/1/1). Neutral input card built from published CIE Planckian xy (not from
`ColorScience`), so the check is not circular.

| temperature | RGB before (spread 1/255) | **RGB after** | **spread after** |
| --- | --- | --- | --- |
| 3000 K | 1.2171, 1.0000, 0.5967 (158.194) | **0.9997, 1.0000, 0.9996** | **0.112** |
| 4500 K | 1.0531, 1.0000, 0.7936 (66.165) | **1.0004, 1.0000, 1.0001** | **0.112** |
| 6500 K | 0.9965, 1.0000, 1.0163 (5.039) | **1.0000, 1.0000, 1.0000** | **0.000** |

Guards: spread ≤ 1/255 at every temperature; green within 0.02 of 1.0. Device
clamp tests in `WhiteBalanceTests` keep 9000 K at maxGain 1.5 to (1.4255,
1.2634, 1.0) — never above limit, never below 1.

### 4. Look through CoreImage (`PhotoLook.applyLook`, 32-cube `CIColorCube` + `CIVignette`)

Cube applies luma-preserving saturation and blackbody-relative warmth (Planck
gains 6500 K → 6500 + warmth), then compresses chroma toward pixel luma so every
channel stays in [0, 1]; black maps to black; mono = luma. `CIVignette` (0.22,
1.9) runs only for standard, vivid and warm. Old warmth had direction reversed
(planckian weights < 1 on red); new warm raises red above blue.

| look | max output before (>1.0 / flat at 1.0) | **max output after (>1.0 / flat)** | black out | neutral 0.18 before | **neutral 0.18 after** | white out |
| --- | --- | --- | --- | --- | --- | --- |
| standard | 1.0406 (3 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1789, 0.1800 | 1.0000 |
| vivid | 1.1488 (5 / 1) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1799, 0.1799 | 1.0000 |
| natural | 1.0000 (0 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1795, 0.1789, 0.1795 | 1.0000 |
| warm | 1.0955 (2 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1733, 0.1804, 0.1934 (blue cast) | **0.1799, 0.1750, 0.1633 (red > blue)** | 1.0000 |
| mono | 1.0000 (0 / 0) | **1.0000 (0 / 0)** | 0.0000 | 0.1800, 0.1800, 0.1800 | 0.1799, 0.1799, 0.1799 | 1.0000 |

Guards: black < 1e-4; no channel > 1.0; no channel flat at 1.0 for input below
0.98; white ≥ 0.999; neutral ramp monotonic; non-warm looks keep neutral 0.18
within 1e-3; warm must have red above blue.

## Pass 8: alignment, gyro, HEIF save

Run 49488174750 (`127b565`), 104 tests (83 maths + 21 picture: 3 CPU, 2 pure
alignment, 1 CoreImage warp, 1 ImageIO save, 14 Metal), 0 failures, zero Luma
warnings. Pass 8 was first "green" on run 49484132688 but that run actually
crashed with index-out-of-range and the workflow masked it with `|| true`; the
workflow was fixed (`331dd30`) to fail on non-zero exit and require
`picture-report.md`, and the test size bug fixed (`56fcea3`, `e7febcb`, `127b565`).

### 1. Frame alignment bench (synthetic frames with known motion)

Three frames per case (reference and two frames moved by +motion and −motion),
independent noise (sigma 0.02), exposures 1.00 / 0.78 / 1.22. Aligner sees the
engine's 512-px-wide luma plane: 512×384 over a 4032×3024 12 MP frame (7.875
full px per plane px) or 48 MP (15.625 px/plane px).

| case | full px/plane px | residual shift (px) | residual rotation (deg) | sharpness aligned | sharpness perfect | sharpness no-align | aligned/perfect | no-align/perfect | detail aligned | detail perfect | detail no-align |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| shift 1 px | 7.875 | 0.048 | 0.0003 | 0.00250 | 0.00251 | 0.00257 | 99.8% | 102.5% | 0.7935 | 0.7927 | 0.7819 |
| shift 4 px | 7.875 | 0.026 | 0.0003 | 0.00217 | 0.00217 | 0.00247 | 100.0% | 113.6% | 0.8501 | 0.8501 | 0.7749 |
| shift 12 px | 7.875 | 0.021 | 0.0007 | 0.00217 | 0.00217 | 0.00186 | 100.0% | 85.8% | 0.8493 | 0.8493 | 0.6824 |
| rotation 0.2° | 7.875 | 0.017 | 0.0003 | 0.00216 | 0.00216 | 0.00243 | 100.0% | 112.2% | 0.8495 | 0.8495 | 0.7668 |
| rotation 1° | 7.875 | 0.007 | 0.0001 | 0.00221 | 0.00221 | 0.00160 | 100.0% | 72.3% | 0.8408 | 0.8408 | 0.4105 |
| shift 6 px + 0.6° | 7.875 | 0.011 | 0.0001 | 0.00221 | 0.00221 | 0.00183 | 100.0% | 82.9% | 0.8413 | 0.8413 | 0.5595 |
| 48 MP: 12 px + 0.8° | 15.625 | 0.047 | 0.0004 | 0.00220 | 0.00220 | 0.00170 | 100.0% | 76.9% | 0.8419 | 0.8419 | 0.4752 |

Verdict: pass (residual shift ≤ 0.25 px at 12 MP and ≤ 0.5 px at 48 MP;
rotation ≤ 0.02°; aligned sharpness ≥ 98% of perfect; aligned detail > no
alignment). On tiny 1–4 px shifts and 0.2° rotation raw Laplacian variance of
the unaligned merge is slightly above perfect because ghosting adds false edges;
detail fidelity correctly ranks aligned (0.79–0.85) above no-align (0.77–0.78).
On larger motion no-align sharpness collapses to 72–86% of perfect while
aligned holds 100%.

Code change: `FrameAligner` uses a 512-px luma plane rendered RGBA8 and
converted to Rec. 709 luma, normalised quarter-resolution coarse translation
search, angle scan −2°…+2°, and three-level multi-scale Gauss-Newton fit of dx,
dy, clockwise rotation with Catmull-Rom bicubic sampling; confidence = final
correlation (≥ 0.15 kept). `FrameAligner.aligned` warps target back to the
reference frame. `CameraController` uses `MotionPicker`, which drops frames
with angular speed ≥ 12 deg/s and never drops the reference frame.

### 2. Gyro picker and aligner (invented rates)

Rates in deg/s `[2.0, 14.0, 13.5, 0.5]`, reference index 1 (14.0 deg/s). Picker
dropped original index 2 (13.5 deg/s), kept ids `[0, 1, 3]` and kept reference
frame index 1 even though its rate is above the 12 deg/s limit.

| kept id | rate (deg/s) | true rotation (deg) | aligner rotation (deg) | rotation error (deg) | residual shift (px) |
| --- | --- | --- | --- | --- | --- |
| 0 | 2.0 | 0.2 | 0.200 | 0.0003 | 0.009 |
| 1 | 14.0 | 0.7 | 0.701 | 0.0006 | 0.009 |
| 3 | 0.5 | 1.0 | 1.000 | 0.0005 | 0.008 |

### 3. CoreImage alignment path (software renderer)

512×384 synthetic CIImage moved +5 px right, +3 px down, 0.5° clockwise,
rasterised into fixed reference frame, rendered through `lumaPlane`, estimated,
warped back with `FrameAligner.aligned`, compared inside 16 px border: estimated
shift (4.996, 3.004) px, rotation 0.500°, correlation 0.9999, RMS difference
1.744/255. Checks y-flip and rotation sign of the real CoreImage helper.

### 4. Save round-trip through ImageIO HEIF

`PhotoEncoder.writeHEIF` encoded 96×64 Display P3 and 120×90 images; ImageIO
decoded them. Survived in final run:
- Dimensions 96×64; ColorModel RGB; ProfileName "Display P3"; decoded colour
  space `kCGColorSpaceDisplayP3` (earlier failure was test name comparison, not
  colour loss).
- Orientation 1 after straightening; orientation 6 for portrait not
  straightened: raw 120×90, EXIF 6, displays 90×120 via transformed thumbnail;
  both keep Display P3 and the note.
- EXIF ISO 800, exposure 1/60 s (0.016667), focal length 6.86 mm, lens model,
  dateTimeOriginal `2026:05:28 20:26:40`, userComment `Luma engine - Photo`;
  TIFF Software `Luma 1.0.1`.
- Loss fixed at root: note used non-ASCII middle dot (`Luma engine · Photo`)
  read back as `?`; writer now uses ASCII hyphen and round-trip keeps it exact.
- Limits: ImageIO has no DNG writer (`com.adobe.raw-image`), so no DNG
  round-trip; per-shot `sourceNote` and `mergeNote` live in `ShotLibrary` JSON,
  not HEIF; engine writes orientation 1 only (orientation 6 supported/tested in
  encoder but not used). Pass 8 also fixed alignment-rejection path saving a
  single reference frame while note claimed a merge.

## Pass 9: orientation, concurrency, 10-bit HEIF (run 49514042095)

- **Orientation, end to end:** capture records interface orientation and press
  roll; engine combines device orientation and straightening into one
  `OrientationMath.plan` rotation and writes upright pixels with EXIF 1;
  encoder writes EXIF 1. 16/16 cases pass (portrait/landscapeLeft/
  landscapeRight/portraitUpsideDown × level, +3° straightened, −3°
  straightened, +3° switch off): saved 360×480 portrait or 480×360 landscape,
  straightened crops 337×449 or 449×337, 4/4 visible corners correct, horizon
  tilt 0.0°→0.00° (0.01° for two −3° cases), 3.0°→3.00° when straightening off.
- **Concurrency:** `SWIFT_STRICT_CONCURRENCY = complete` on app and package:
  42 Luma warnings on run 49501472715 (`acfbaa6`) → **0** in run 49504261250
  (`3f2c5a7`); no `@unchecked Sendable`, no `nonisolated(unsafe)`. Processed-HEIC
  fallback passes non-raw frames as `.landscapeRight` base frame with shifted
  roll so only residual straightening applies (compiled; not device-tested).
- **10-bit HEIF:** engine output `CIContext.createCGImage(..., format: .RGB10,
  colorSpace: displayP3)` + `PhotoEncoder.writeHEIF`: 96×64, 10 bits/component,
  32 bits/pixel, Display P3, depth 10, file 2444 bytes; close grey step band 1 −
  band 0 red 59.0/65535 in engine image → 90.0/65535 after decode; value error
  max 78.0/65535, RMSE 42.2/65535. Synthetic image; not a full Metal develop on
  a phone.
- **Demosaic retry rejected:** colour-gradient variant passed guards but edge
  fringing worsened 3.107% → 3.255%; reverted in `ae9aebb`. Shipped numbers stay
  fringe 3.107%, zipper 0.297%, line-pair false colour 0.00%, contrast 100.0%.
- **Gallery detail pan:** drag pans zoomed photo by `80 * (scale - 1)` points,
  reset on double tap/zoom out; compiled, not viewed before pass 10.

## Pass 10: simulator UI proof (runs 49566235991, 49575616682, 49590149019)

Simulator: iPhone 17e, iOS 26.5, arm64, macOS 26, Xcode 26.6. Tests tap by
accessibility identifier or label only; `assertControl` fails if an element is
outside the window frame or not hittable.

| test | what it reaches | run 49566235991 |
| --- | --- | --- |
| `testMainScreens` | permission card, camera chrome, Settings, Calibration, Permissions panel, Compare, Gallery empty | passed 132.470 s |
| `testCameraDenied` | system alert deny, permission card, camera-denied screen | passed 29.059 s |
| `testPhotosDenied` | camera allowed, photos deny, Settings Permissions panel | passed 69.702 s |

Run 49590149019 (commit `712dc84`, with the audit fixes) passed the same three
tests in 142.851 s, 21.514 s and 55.730 s and exported all 14 screenshots.
Earlier, run 49575616682 (docs commit `3739272`) also passed the same three
tests and exported all 14 screenshots. Simulator reruns on `98a6198`
(49571555486) and on `52586ea` (49580860685, attempts 1 to 3) were cancelled
while queued after about 15 minutes each; no step ran, so they neither passed
nor failed a test. The first build attempt on `712dc84` (49590149147 attempt 1)
was also cancelled in the queue.

- **Screenshots:** 14 of 14 exported in runs 49566235991, 49575616682 and
  49590149019: `00-cold-launch`,
  `01-launch`, `02-settings`, `03-settings-calibration`,
  `03b-settings-permissions`, `04-calibration`, `05-calibration-empty`,
  `06-compare`, `07-compare-empty`, `08-gallery-empty`,
  `09-camera-denied-card`, `10-camera-denied-empty`,
  `11-photos-denied-card`, `12-photos-denied-settings`. All 14 were viewed from
  run 49566235991 and viewed again from run 49590149019.
- **Warnings:** pass 10's `CameraPreviewReference.devicePoint` added 3 Luma
  concurrency warnings (build run 49566235703: 4 warning lines including 1
  AppIntents tooling notice). Fixed with `@MainActor` in `98a6198`; builds
  49571555527, 49575616635 and 49580860648 have 0 Luma warning lines (1
  tooling notice). The simulator build log of run 49590149019 has 0 Swift
  warnings (12 AppIcon asset notices because the IPA job draws the icons, and
  2 AppIntents notices).
- **Audit fixes (`c588278`, `52586ea`):** `scenePhase == .active` refreshes true
  permissions and restarts the camera when allowed; permission card is modal
  with a dim hit-blocking scrim; grid overlay gated on camera access; 44-point
  hit areas on mode rail, overlay/timer chips, lens chips, Photo/Pro switch and
  Pro Auto button. Viewed in simulator run 49590149019: the scrim dims the
  chrome in 00, 09 and 11 with no orange bleed; the 01 chrome layout and pill
  sizes are unchanged with 44-point hit areas; camera-denied empty 10 has no
  grid overlay. Returning from Settings and blocked background taps are not
  exercised by the UI tests or on a phone.
- **Contrast:** primary buttons use dark text `#1A0D05` on orange; the selected
  glass segment uses dark text on white; HDR/Night toggles show off when the
  device cannot support them. Judged by eye; no pixel contrast measurement.
- **Empty and permission states:** Gallery empty has one Take a photo button;
  Compare empty names the next step and the test scrolls to the Tuning log;
  Calibration empty explains the capture buttons above; camera-denied screen
  hides the camera chrome and shows one Open Settings button; Settings
  Permissions hides the button when granted and offers Allow or Open Settings.
- **Not measured:** simulator preview is black (no camera frames); no saved
  Luma photo exists, so Gallery grid, ShotDetail, Develop again, Compare with
  two photos and the Gallery pan were not viewed; Intervalometer, Pro controls,
  photo picker and lower Settings panels were not screenshotted; iOS 26.5
  simulator does not exercise the pre-iOS 26 material fallback; no physical
  iPhone run; Swift 6 language mode not attempted.

## Limits still standing

- No physical iPhone run: capture formats, DNG layouts, sensor colour gains,
  real brackets, rolling shutter, motion blur, parallax, lens distortion, real
  48 MP texture, live CoreMotion data, phone GPU speed/thermal/memory, the app's
  own `makeComputePipelineState`, Photos-library save and EXIF on hardware.
- Demosaic proof is synthetic RGGB with identity WB/matrix; remaining 3.1%
  colour fringing at a neutral hard edge (bilinear chroma), luma error 0.297%.
- `luma_fuse` takes exactly three exposures; no 14-bit linear input; equal-gain
  seven-frame lighten branch only synthetic.
- WB/look proofs use synthetic cards/ramps through CoreImage software renderer,
  not real grey card or phone GPU.
- One luminance gain per pixel × constant colour gain in flat field; no
  per-channel colour vignette; synthetic skin/horizon only.
- Alignment motion limited to ≤ 12 px and ≤ 1°; 48 MP case scales the same
  512×384 plane.
- ImageIO cannot write DNG; no DNG round-trip; engine writes orientation 1.
- Swift 6 language mode is not enabled (complete checking is, in Swift 5 mode).
- Denoise allocates one full-size texture per direction; memory sampled per
  stage, not continuously; straightening resamples once; `luma_fuse` fixed at
  3 frames; `HistogramAnalyzer` main-thread contract is a comment.
- Orientation/10-bit benches call `OrientationMath`, kernels and `PhotoEncoder`
  directly, not full `LumaEngine.develop`.
- Before pass 10, no simulator or phone UI run had viewed the app, permission
  flow, Gallery pan or preview. Pass 10 viewed 14 simulator screens (iPhone
  17e, iOS 26.5); the Gallery pan, the material fallback and all live camera
  behaviour still wait for a real photo or a physical iPhone.

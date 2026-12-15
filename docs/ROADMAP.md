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
      artifact and published as an annotation.

## What the picture check measured (run 49451141335, Apple Paravirtual device)

Seven real kernels ran on synthetic frames: `luma_tonemap`, `luma_stack`,
`luma_stack4`, `luma_stack3`, `luma_combine`, `luma_denoise`, `luma_detail`.
All five checks passed. Run 49452057779 gave the same numbers.

- **Flat grey.** Camera-neutral grey at 5200 K (0.1979, 0.1800, 0.1651) through
  the real white balance gains is (0.18000, 0.18000, 0.18000); residual cast
  0.000000%. Through the real tone map (Standard look) it reads 0.5190, the
  value `ColorScience.filmic(0.18)` predicts (0.5190, deviation 0.0000),
  channel spread 0.00000, nothing clipped.
- **Merge noise.** Independent Gaussian noise sigma 0.0200 on a 0.25 frame,
  merged by the engine's own stack path: measured sigma 0.02001 (N=1), 0.01411
  (N=2), 0.01149 (N=3), 0.00887 (N=5), 0.00809 (N=6), 0.00749 (N=7). Theory
  sigma/sqrt(N): 0.02000, 0.01414, 0.01155, 0.00894, 0.00816, 0.00756.
  Measured/theory 0.991 to 1.001. Mean stayed 0.2499 to 0.2500. The 6 and 7
  frame path (stack4 + stack3 + combine) is as exact as the 5-frame kernel.
- **Detail.** Checkerboard (4 px cells) high-frequency energy after tone map
  0.0714; after the real two-pass denoise at ISO 400, strength 0.5: 0.0711,
  99.6% kept. A blurred copy (Gaussian sigma 2) scores 0.0002: the sharp frame
  is 331.9 times above the soft one.
- **Dark ramp** (64 steps, linear 0.000 to 0.020): black end 0.0000 with lift
  off, 0.0250 with the Standard look, 0.1086 with Natural, 0.0950 with Bright
  Night. Bright end of the ramp 0.1171, 0.1392, 0.2037, 0.2010. Monotonic in
  every case; 24 to 29 distinct 8-bit levels over the 64 steps, largest group
  4 steps; no white clipping. No crush, no posterisation.
- **High-contrast edge** (0.05 to 0.60): overshoot 0.00% after tone map,
  0.00% after denoise, 0.00% after detail. Dark 0.2406 and bright 0.8169 at
  all three stages: the halo guard leaves a clean step untouched.

### What those numbers say to change

1. **Shadow lift lifts pure black.** Standard 0.025 (6/255), Natural 0.1086
   (28/255; its contrast 0.9 lifts black to 0.05 before the lift adds 0.059),
   Bright Night 0.095 (24/255). The comment in `luma_tonemap` says "without
   lifting pure black to grey"; the measurement says it does. Change: multiply
   the lift by `smoothstep(0.0, 0.02, luma_of(encoded))` so 0 stays 0, then
   re-run the dark ramp check; the black end should read 0.0000 with the lift on
   and the 24 to 29 distinct levels should not drop.
2. **The detail stage adds nothing at a clean edge.** The same dark and bright
   plateau values (0.2406, 0.8169) before and after `luma_detail` show the halo
   guard clamps the delta to zero next to a step. Halos are 0%, which is good,
   but a real edge gets no detail either. Decide: keep the strict guard, or let
   `haloLimit` 1.6 allow a bounded overshoot (aim for 1% or less) and measure
   it here.
3. **The merge is exact; leave it alone.** Every N, including the two-stage
   6-7 frame path, is within 1% of theory.
4. **Denoise keeps detail on a hard step** (99.6%) with no overshoot; the next
   thing to measure is denoise on noise (the same noisy frames through tone map
   and denoise) to tune `sigmaRange` against a measured noise drop.

### What the picture check cannot say

- Nothing about real captures: `luma_demosaic`, `luma_flat_field`, `luma_fuse`,
  `luma_lighten`, `luma_skin`, alignment, `applyLook`, horizon rotation, HEIF
  encode and EXIF were not run. The report names each of them.
- Nothing about a phone's GPU: the kernels ran on the CI machine's Apple
  Paravirtual device; a phone may differ in the last bits.
- Nothing about picture quality on real scenes: the frames are synthetic.
- White balance is checked as gains maths only; the app applies it with
  `CIColorMatrix`.
- The detail and edge checks build the fine and coarse layers with the bench's
  own Gaussian (sigma 0.8 and 3.0), not CoreImage's `CIGaussianBlur` that the
  engine uses for the detail stage; the sigmas match, the filter is not the
  same code.
- The bench holds copies of the engine's parameters (tone-map presets, denoise
  radius and sigmaSpace, detail amounts). They were checked against
  `LumaEngine.swift` when written, but nothing makes the engine and the bench
  share them yet.

## Next

- [ ] Change `luma_tonemap` shadow lift so pure black stays black (measured
      0.025, 0.1086 and 0.095 today), then re-run the dark ramp check.
- [ ] Decide the halo guard for `luma_detail`: strict zero overshoot at steps
      (and no detail there), or a small bounded overshoot measured in the bench.
- [ ] Extend the picture check: noisy frames through tone map and denoise, so
      `sigmaRange` and the denoise/tone-map order can be chosen by a number.
- [ ] Share the engine parameters with the bench: move the tone-map presets,
      denoise radius/sigmaSpace, detail amounts into `LumaMath`, and derive
      `straightenDecision` from `shouldStraighten`, so one place decides. Mark
      `HistogramAnalyzer`'s callbacks `@MainActor` so the main-thread contract
      the controller relies on is checked by the compiler.
- [ ] First measured run on the owner's iPhone with the harness on: engine time
      per stage, peak memory, thermal drift, dropped frames, and whether the
      straightened photo is level.
- [ ] Tune the per-lens table from the measured numbers.
- [ ] Decide on dual-camera capture after measuring the thermal cost.
- [ ] Auto keystone from pitch and focal length, after the horizon is seen on a
      real photo.
- [ ] Build and publish 1.0.1 when the owner says so.
- [ ] Note for the next pass: the Sendable root fix (main-actor controller) and
      the picture check are done; the two remaining CI notices are tooling
      (Node 20 deprecation, AppIntents metadata) and not from Luma's code.

## Rules that do not change

- Everything on device. No network, no account, no ads.
- No upscaling, no invented detail, no face changes.
- No claim of a win without a measurement.

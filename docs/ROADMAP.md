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
- [x] CI green: the workflow parses, every push to main builds the app and runs
      the maths tests, and the IPA is an artifact only. Run 49439147868 was the
      first real compile; run 49441052154 repeated it with the test guard.
- [x] Horizon maths with tests: roll from gravity, the straighten threshold and
      the upright crop (`GeometryMath`, 13 tests).

## Next

- [ ] Wire horizon straightening into capture and the engine: store the roll per
      shot, rotate and crop, and write the angle into the photo note.
- [ ] Read the CI warning annotations and fix the real ones.
- [ ] First measured run on the owner's iPhone with the harness on: engine time
      per stage, peak memory, thermal drift, dropped frames.
- [ ] Tune the per-lens table from those numbers.
- [ ] Decide on dual-camera capture after measuring the thermal cost.
- [ ] Auto keystone from pitch and focal length, after the horizon is wired.
- [ ] Build and publish 1.0.1 when the owner says so.

## Rules that do not change

- Everything on device. No network, no account, no ads.
- No upscaling, no invented detail, no face changes.
- No claim of a win without a measurement.

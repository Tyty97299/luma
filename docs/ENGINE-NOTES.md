# Engine notes

Every experiment, the measured result, and the verdict. A result is only a
result when it comes from a device. Nothing here is measured on a phone yet, so
each entry says so. The design reasons are still recorded, because they are the
reason the code looks the way it does.

Status words: **kept** (in the build), **rejected** (not in the build),
**unmeasured** (in the build, no device number yet).

## E01 — Own demosaic instead of the system decoder

- Change: read the uncompressed Bayer DNG directly (TIFF IFD, strips or tiles,
  black level, white level, AsShotNeutral, active area) and demosaic with the
  Malvar-He-Cutler 5x5 gradient-corrected filter in Metal.
- Why: the system decoder is a black box. A demosaic we own is the only way to
  say the pipeline is ours, and MHC keeps more edge detail than bilinear.
- Result: **unmeasured**. The path is used only when the DNG is uncompressed
  with one sample per pixel. Otherwise the app falls back to `CIRAWFilter` with
  every Apple adjustment at zero, and the photo's details say which path ran.
- Verdict: kept.

## E02 — Dark-frame calibration

- Change: capture three dark frames at a chosen ISO, average them into a 32x24
  bias map, and store the read noise. Subtract the map before black level.
- Why: fixed pattern noise and bias are the floor under every shadow. Removing
  them before denoise means the denoiser works on scene noise, not sensor
  offset.
- Result: **unmeasured**. The map is built from real frames on the phone; the
  gain is not yet measured.
- Verdict: kept.

## E03 — Flat-field calibration

- Change: capture one flat frame of a white wall per lens, normalise it, store a
  64x48 gain map plus three colour gains, and multiply after demosaic.
- Why: real vignetting and colour shading belong to the actual lens, not to a
  generic profile.
- Result: **unmeasured**.
- Verdict: kept.

## E04 — Per-lens tuning

- Change: a table keyed by the lens unique ID holds denoise scale, detail
  amount, and tone contrast. Defaults come from the sensor's pixel pitch and the
  lens field of view.
- Why: the 0.5x and the 5x are different sensors with different noise.
- Result: **unmeasured**.
- Verdict: kept.

## E05 — Region tone curves with skin protection

- Change: separate lift for sky, foliage and skin, plus a skin mask that limits
  saturation and hue shift in the skin range.
- Why: a global curve turns faces orange when it lifts shadows hard.
- Result: **unmeasured**.
- Verdict: kept.

## E06 — Tiled merge

- Change: fusion and stacking run in tiles of at most 2048x512, with the tile
  plan computed from a byte ceiling.
- Why: a 48 MP stack of 7 frames at 8 bytes per pixel is 2.7 GB if held whole.
- Result: **unmeasured on device**. The planner maths is checked by
  `Tools/tiling_check.py`, which prints the peak bytes for 12 MP and 48 MP.
- Verdict: kept.

## E07 — Pre-capture ring buffer

- Change: keep the last six preview frames in memory with their timestamps and
  motion samples.
- Why: the frame before the press is the moment the user saw.
- Result: **unmeasured**. A preview frame is 1080p, a still is 12 MP, so the
  buffer is used for blur rejection and for the best-shot score, never upscaled
  into a still. That would be fake quality.
- Verdict: kept, with the limit stated in the app.

## E08 — Gyro blur rejection

- Change: sample device motion at 60 Hz, attach the nearest sample to each
  frame, and reject a frame whose angular speed is above the hand-held limit.
- Why: a blurred frame in a stack lowers the whole result.
- Result: **unmeasured**.
- Verdict: kept.

## E09 — Star-preserving denoise

- Change: in Astro mode the denoiser reduces its weight where the centre pixel
  is a local maximum, so point sources survive.
- Why: a normal edge-aware filter treats a star as noise.
- Result: **unmeasured**.
- Verdict: kept.

## E10 — Lighten stack for long exposure

- Change: merge by per-pixel maximum instead of mean.
- Why: light trails and smooth water need the brightest sample, not the average.
- Result: **unmeasured**.
- Verdict: kept.

## E11 — Dual-camera simultaneous capture

- Change: none.
- Why: `AVCaptureMultiCamSession` needs a separate session graph, doubles the
  thermal load, and is not offered on every lens pair. The gain (two focal
  lengths at once) does not beat a better single frame tonight.
- Result: not built.
- Verdict: rejected for 1.0.x. Revisit after the thermal measurement.

## E12 — Auto keystone

- Change: none yet. Horizon from gyro roll is planned; keystone needs pitch,
  focal length and a vanishing-point estimate.
- Why: a wrong keystone is worse than none.
- Result: not built.
- Verdict: deferred.

## E13 — 48 MP

- Change: none. The RAW path is the sensor's Bayer frame, usually 12 MP.
- Why: the 48 MP frame is only on Apple's processed path. Reading it would mean
  using Apple's pipeline, which the brief forbids.
- Result: known limit, stated in the app.
- Verdict: accepted limit.

## E14 — Best-shot picker

- Change: a short burst, each frame scored by Laplacian variance on a 192-pixel
  luminance plane, the sharpest kept.
- Why: the sharpest frame of three usually beats one frame chosen by luck.
- Result: **unmeasured**.
- Verdict: kept, off by default.

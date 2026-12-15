# Decisions

Short records. Each one says what was chosen, what was not, and why.

## D01 — Swift 5 language mode, minimal strict concurrency

The app must compile on the first CI run without a device to test on. Swift 6
mode adds actor-isolation errors that cannot be checked here. The code still
keeps UI work on the main actor and engine work off it.

## D02 — One app target, no App Group, no entitlements

A free Apple ID re-signs the app every 7 days. App Groups and special
entitlements are unreliable there. Luma keeps its files in its own container and
needs nothing extra.

## D03 — Bayer DNG, not ProRAW

ProRAW is Apple's format and is closed to third-party apps. Luma asks
AVFoundation for the Bayer RAW pixel format and develops that itself.

## D04 — The system decoder is a fallback, and the app says so

When the DNG is compressed or tiled in a way the reader does not support, the
app uses `CIRAWFilter` with every Apple adjustment at zero. The photo details
name the path. This is honest and keeps the app working on every iPhone.

## D05 — Brackets lock focus and white balance

A bracket that drifts cannot be merged. Focus, white balance and exposure are
locked for the duration, then restored.

## D06 — Mean stack for Night, fusion for HDR, max for Long Exposure

Night frames share one exposure, so a mean is the honest merge and cuts noise by
sqrt(n). HDR frames differ in exposure, so a weighted fusion keeps highlights
and shadows. Long exposure wants the brightest sample per pixel.

## D07 — Tiles, not one big allocation

A 48 MP stack does not fit in memory. Fusion and stacking run in tiles with a
byte ceiling. The plan is pure arithmetic, so it can be checked without a phone.

## D08 — No upscaling, ever

The preview ring buffer is 1080p. It is used to reject blur and to score a
burst, never as a still. A 1080p frame stretched to 12 MP would be invented
detail.

## D09 — Calibration is opt-in and per device

Dark and flat frames depend on the actual sensor and lens. The app stores them
per lens ID on the phone. Nothing is shipped as a fake profile.

## D10 — Cinema tools are overlays, not filters

Focus peaking, zebras and false colour are drawn over the preview. They never
change the saved photo.

## D11 — Thermal state lowers the work, not the honesty

When the phone is hot or the battery is low, Luma lowers the frame count or the
resolution and says so before the shot. It does not pretend the frame is there.

## D12 — No release tonight

The owner installs tomorrow. CI builds only on a tag or a manual run with
`publish = true`. A push to main publishes nothing.

## D13 — The own demosaic uses the DNG's own colour matrix

Camera native RGB is not Display P3. The reader takes `ColorMatrix1` and the
calibration illuminant, adapts D50 to D65 when needed, and folds in the
XYZ-to-P3 matrix, so the demosaic applies one 3x3 after white balance. If the
file has no usable matrix the app says so in the photo's details instead of
tagging wrong colour as P3.

## D14 — Night Portrait detects faces, it does not change them

The face mask comes from `CIDetector` bounds and only lifts exposure and
protects skin tone inside them. No reshaping, no smoothing, no generated
detail. The brief forbids face changes, and this stays on the right side of it.

## D15 — A blurred frame is dropped, not merged

The gyro sample attached to each frame decides. Above 12 deg/s the frame is
left out of the stack, and the photo note counts what was dropped. The
reference frame is never dropped, so a merge always has a base.

## D16 — The maths lives in a Foundation-only package

White balance, the colour-matrix fold, the tone curve, the noise fit, the tile
planner, the sharpness score and the exposure ladders are in files that import
only Foundation. `Package.swift` builds them as `LumaMath` and the app target
compiles the same files, so `swift test` checks the exact code the app runs.
The alternative, surgery on the Xcode project to add a test target, was more
likely to break the build than to prove it.

## D17 — Measurement is opt-in, and it reports what it read

The harness is one switch, off by default. When it is on, the engine records a
timestamp and the process's resident memory at each stage boundary, the thermal
state at the start and the end, and the frames the capture or the engine left
out. It does not estimate, interpolate or invent a number. The figures are
written to the photo note, to `metrics-log.json` and to the Compare log. Off by
default because the file reads and extra samples cost time on every shot.

## D18 — Trim the stack to the memory ceiling, and say so

A decoded 12 MP frame is a 96 MB RGBA16 texture. Seven of them, plus the merge
output, do not fit on a 4 GB phone. The engine now trims the stack to what the
ceiling holds before it starts, keeps the reference frame, and writes the number
skipped into the photo note and the metrics. A shorter honest stack beats a
jetsam kill in the middle of a shot.

# Compile audit — v1.0.0, pass 9

**The app compiles with zero Swift compiler warnings under complete concurrency
checking, the maths tests pass, the real kernels run in CI, and the picture
check passes its guards.** Pass 9 code run **49504261250** (commit `3f2c5a7`,
macOS 26, Xcode 26.6) completed `success`: all test cases passed, every picture
guard passed, the unsigned iOS app built, the IPA artifact was uploaded, and the
workflow reported **0 Luma compiler warnings** (1 tooling warning line,
AppIntents metadata, not from Luma code). Version is 1.0.0 (`MARKETING_VERSION = 1.0.0`). No tag and
no release were created.

## 1. Orientation, end to end

The capture layer records the interface orientation and the press roll. The
engine combines device orientation and straightening rotation into one
`OrientationMath.plan` and rotates the pixels exactly once, writes upright
pixels with EXIF orientation 1, and the encoder writes EXIF 1. The saved file
dimensions, the four visible corner colours, and the horizon tilt are checked
on synthetic sensor-native pixels through the engine kernels and a real HEIF
write/read. All 16 cases pass (4 orientations x 4 rolls/switch states):

| case | preview angle | pixels rotated clockwise | saved pixels | file read back | visible corners | horizon tilt authored -> after |
| --- | --- | --- | --- | --- | --- | --- |
| portrait level | 90° | 90° | 360 x 480 | 360 x 480, EXIF 1 | 4/4 OK | 0.0° -> 0.00° |
| portrait +3° straightened | 90° | 93° | 337 x 449 | 337 x 449, EXIF 1 | 4/4 OK | 3.0° -> 0.00° |
| portrait -3° straightened | 90° | 87° | 337 x 449 | 337 x 449, EXIF 1 | 4/4 OK | 3.0° -> 0.01° |
| portrait +3° switch off | 90° | 90° | 360 x 480 | 360 x 480, EXIF 1 | 4/4 OK | 3.0° -> 3.00° |
| landscapeLeft level | 180° | 180° | 480 x 360 | 480 x 360, EXIF 1 | 4/4 OK | 0.0° -> 0.00° |
| landscapeLeft +3° straightened | 180° | 183° | 449 x 337 | 449 x 337, EXIF 1 | 4/4 OK | 3.0° -> 0.00° |
| landscapeLeft -3° straightened | 180° | 177° | 449 x 337 | 449 x 337, EXIF 1 | 4/4 OK | 3.0° -> 0.00° |
| landscapeLeft +3° switch off | 180° | 180° | 480 x 360 | 480 x 360, EXIF 1 | 4/4 OK | 3.0° -> 3.00° |
| landscapeRight level | 0° | 0° | 480 x 360 | 480 x 360, EXIF 1 | 4/4 OK | 0.0° -> 0.00° |
| landscapeRight +3° straightened | 0° | 3° | 449 x 337 | 449 x 337, EXIF 1 | 4/4 OK | 3.0° -> 0.00° |
| landscapeRight -3° straightened | 0° | 357° | 449 x 337 | 449 x 337, EXIF 1 | 4/4 OK | 3.0° -> 0.00° |
| landscapeRight +3° switch off | 0° | 0° | 480 x 360 | 480 x 360, EXIF 1 | 4/4 OK | 3.0° -> 3.00° |
| portraitUpsideDown level | 270° | 270° | 360 x 480 | 360 x 480, EXIF 1 | 4/4 OK | 0.0° -> 0.00° |
| portraitUpsideDown +3° straightened | 270° | 273° | 337 x 449 | 337 x 449, EXIF 1 | 4/4 OK | 3.0° -> 0.00° |
| portraitUpsideDown -3° straightened | 270° | 267° | 337 x 449 | 337 x 449, EXIF 1 | 4/4 OK | 3.0° -> 0.01° |
| portraitUpsideDown +3° switch off | 270° | 270° | 360 x 480 | 360 x 480, EXIF 1 | 4/4 OK | 3.0° -> 3.00° |

Cases measured: **16 of 16. Failures: none.** A wrong turn, a double turn or a
flip changes the quadrant colours or the saved dimensions; a forgotten
straightening leaves about 3° of tilt.

## 2. Complete concurrency checking on the app target

`SWIFT_STRICT_CONCURRENCY = complete` is enabled for the app target and
`-strict-concurrency=complete` is set for the Swift package targets.

**Warning count before:** 42 Luma compiler warnings (43 xcodebuild warning
lines including 1 AppIntents tooling warning), measured on run 49501472715
(commit `acfbaa6`).

**Warning count after:** **0 Luma compiler warnings** (1 tooling warning line
in run 49504261250; 1 tooling warning line in run 49514042095; 0 xcodebuild
warning lines in run 49508009845). No `@unchecked Sendable` and no
`nonisolated(unsafe)` are used anywhere. No warning is left undocumented
because none remains.

Root fixes:

- `LumaEngine` is `Sendable` with no actor, colour spaces and context are
  shared across the detached develop task; `DevelopedPhoto` and request types
  are `Sendable`. Unused `kernelReport` and `thumbnail` outputs were removed.
- `ShotPipeline` builds the engine request on the main actor and reports
  progress through a `@MainActor @Sendable` callback.
- `ShotLibrary`, `Haptics` and `DeviceBudget.measure` are `@MainActor`.
  `CompareView` reads the photo-picker label flag before the `PhotosPicker`
  closure.
- `CameraController` guards its timer with an allocated lock and removes it in
  `deinit`; `MotionSampler` and `LevelModel` use allocated locks with
  `Sendable` state; `HistogramAnalyzer` callbacks are `@MainActor @Sendable`
  and do not capture `self`.
- `PhotoLook` look cubes use an allocated lock and no static mutable state.
- Processed-frame fallback: the capture connection already turns processed HEIC
  frames upright. `ShotPipeline.engineBundle(from:)` now passes those frames to
  the engine in the zero-rotation base frame and shifts the recorded roll so
  only the residual straightening remains. Without this, a non-RAW device would
  rotate portrait, landscape-left and upside-down HEIC frames a second time.
  RAW frames stay sensor-native and unchanged.

## 3. Ten-bit HEIF round-trip through the engine output path

The engine now creates its output image with
`CIContext.createCGImage(..., format: .RGB10, colorSpace: displayP3)` and
passes it to `PhotoEncoder.writeHEIF`. The checked 10-bit test builds a
synthetic 96 x 64 Display P3 step chart, runs the exact engine encode call and
the exact `PhotoEncoder.writeHEIF` call, then reads the file back with ImageIO.

| field | engine output / promise | read back from HEIF | survived |
| --- | --- | --- | --- |
| engine image | 96 x 64, 10 bits/component, 32 bits/pixel, kCGColorSpaceDisplayP3 | 96 x 64, 10 bits/component, 32 bits/pixel, kCGColorSpaceDisplayP3 | dims: yes |
| file depth | 10-bit claim (engine CGImage is RGB10) | depth 10, decoded 10 bits/component, 32 bits/pixel | **10-bit kept** |
| colour space | Display P3 | profile Display P3, decoded kCGColorSpaceDisplayP3, model RGB | yes |
| orientation | 1 (upright pixels) | 1 | yes |
| file size | - | 2444 bytes | - |
| close grey step (band 1 - band 0 red) | 59.0/65535 in engine image | 90.0/65535 after decode | kept |
| value error | 0 | max 78.0/65535, RMSE 42.2/65535 | within bound |

Per-band error: band 0 max 32.0/65535, band 1 max 77.0/65535, band 2 max
78.0/65535, band 3 max 59.0/65535, band 4 max 29.0/65535, band 5 max
57.0/65535. ImageIO did **not** drop to 8 bits: it kept a high-bit-depth HEIF
with 10 bits per component and Display P3. This bench uses the engine's exact
encode call with a synthetic Display P3 image; it does not run Metal or a
physical device.

## 4. Next photo item and demosaic attempt

**Shipped photo item: inspect detail in Gallery.** A saved photo can be pinched
or double-tapped to zoom (1x to 6x); while zoomed, drag now pans the photo inside
the card, clamped to `80 * (scale - 1)` points so it cannot be lost, and
zooming back out or double-tapping resets the pan. Before this, zooming only
scaled around the centre and the corners could not be brought into view. This
is a UI change: it compiled with zero warnings, but the pan gesture was not
viewed in a simulator or on a phone in this pass.

**Colour-gradient demosaic: attempted, rejected by the bench, reverted.** Two
variants were tried on the synthetic demosaic bench: (a) trimmed diagonal
colour differences at red/blue sites (dropping the lowest and highest of the
four, keeping the middle pair) and (b) that plus edge-weighted green-site
colour difference. Variant (a) failed the colour-chart and RGB-error guards
(mean delta-E 4.52, max 16.95; RGB error mean 6.18%, max 13.24%). Variant (b)
passed every guard but made the slanted neutral-edge colour fringing worse:
**3.107% -> 3.255%** of the step (zipper 0.297% -> 0.292%). The shader was
reverted to the pass 8 algorithm in commit `ae9aebb`, so the shipped demosaic
numbers stay: colour fringing **3.107%**, zipper **0.297%**, line-pair false
colour **0.00%**, luma contrast **100.0%**, verdict pass. No image-quality claim
is made for the rejected change.

## 5. What pass 9 leaves unmeasured (honest list)

- No run on a physical iPhone: every bench runs on synthetic frames in CI
  (Metal on an Apple Paravirtual device and CoreImage software renderer). Live
  camera capture, preview layer rotation, Photos-library save and the four
  orientations on a real sensor are still unverified on hardware.
- Orientation is proved through synthetic sensor-native pixels and the real
  engine kernels/encoder, not through a real capture session.
- Complete concurrency checking is enabled and warning-clean in Swift 5
  language mode; the project does not switch to Swift 6 language mode.
- 10-bit HEIF is proved through the engine's exact RGB10 encode call and
  `PhotoEncoder.writeHEIF` with a synthetic image, not through a full Metal
  engine develop on a phone.
- The Gallery pan gesture was only compiled, not viewed in a simulator or on a
  phone; the colour-gradient demosaic improvement was rejected by the bench
  and reverted (fringing stays 3.107% on the synthetic edge).
- The processed-HEIC fallback fix is reasoned from the capture connection and
  orientation maths; it was compiled but not run on a non-RAW device. The
  orientation bench exercises `OrientationMath`, the Metal kernels and
  `PhotoEncoder` directly, not a full `LumaEngine.develop` call; a LumaEngine
  wiring regression would rely on the compiler and the capture code, not on
  that bench.
- These pass 9 docs are a concise rewrite; the detailed pass 1-8 tables that
  were in the older `ROADMAP.md` and `COMPILE-AUDIT.md` were removed in this
  pass and are not reproduced here.
- Real bracket alignment with rolling shutter, motion blur, parallax and lens
  distortion; a real 48 MP texture; shifts beyond 12 px and rotations above 1°;
  DNG round-trip (ImageIO has no DNG writer); auto keystone; dual-camera
  capture; and the per-lens table on real measurements remain open.
- The app UI, permission flow and preview were not visually checked in this
  pass.

## 6. Final green run

**Final code run: 49514042095** (commit `2760546`, workflow `success`): all tests passed including the 16-case orientation bench, the 10-bit HEIF round-trip and the demosaic guards; the unsigned iOS app built and the IPA artifact was uploaded. The compiler warning count is **0 Luma warnings**; the only remaining warning line is the AppIntents metadata tooling notice. Earlier pass 9 code run 49511766159 (commit `72b1d6d`) was also green; 49504261250 exposed the full baseline-to-zero concurrency fix.

**Commits in pass 9:** `3f2c5a7` (ShotLibrary/CompareView), `05c43cc` then `2b83ff3` then `433c6dd` (demosaic experiments), `ae9aebb` (revert to original demosaic), `72b1d6d` then `2760546` (Gallery pan
and clamp), `3b3d0e4` (processed-frame orientation fix), plus this docs commit.

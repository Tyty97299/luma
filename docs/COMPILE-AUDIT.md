# Compile audit — v1.0.x, pass 3

**The app compiles and the maths tests pass in CI.** Run 49439147868 (commit
`02aa01e`, `macos-26`, Xcode 26.6, iOS SDK 26.5) built the app for a generic iOS
device, compiled the Metal kernels into `default.metallib`, packed the unsigned
IPA and uploaded it. The same run passed all 42 XCTest cases. Run 49441052154
repeated it on a push to main with the stricter test guard, and run 49442421524
(commit `20dbdd6`) compiled the same tree with `GeometryMath.swift` in the app
target and passed 55 tests. The static audit below is kept because it records
what was checked by reading, and what the compiler later confirmed or
contradicted.

## CI results

| Run | Commit | Event | Result | Notes |
| --- | --- | --- | --- | --- |
| 49439147868 | 02aa01e | dispatch | success | first real compile; 42 tests; IPA artifact |
| 49441052154 | 904781a | push to main | success | tests guarded against zero cases |
| 49442089901 | 9419768 | push to main | cancelled | superseded by the next push (concurrency group) |
| 49442421524 | 20dbdd6 | push to main | success | 55 tests; geometry maths in the app target |

### The one real CI error

- Error: every run before `02aa01e` failed with **zero jobs**. The API said
  `Workflow does not have 'workflow_dispatch' trigger`; the run page showed no
  job at all.
- Cause: `.github/workflows/build-ipa.yml` had
  `run: echo "Dry run: the IPA is an artifact only. ..."`. A plain YAML scalar
  cannot contain `: `, so the file did not parse. `actionlint` reported
  `could not parse as YAML: mapping values are not allowed in this context`.
  GitHub kept the last definition it could parse, which is why pushes to main
  still created empty failed runs.
- Change: the step uses a block scalar (`run: |`). The workflow now also runs
  on pushes to main, publishes only on a `v*` tag or `publish = true`, runs
  `swift test` without `--parallel` so the XCTest count is in the log, fails if
  no test case ran, and writes warnings to the run summary and as annotations.

### What CI proved

- `swiftc` accepts every Swift file in the app target, against the iOS 26.5 SDK
  with an iOS 18 deployment target. No compile error was found on the first
  real run.
- The Metal compiler accepts `Shaders.metal`; `default.metallib` is in the
  bundle (the packaging step tests for it).
- All 42 XCTest cases pass on macOS 26 (arm64), and all 55 pass on Linux with
  Swift 6.0.3.
- `Info.plist` in the built bundle carries the camera and photo library strings.
- The unsigned IPA is produced and larger than 100 kB.

### Compiler warnings (read from the annotations)

These are warnings, not errors. The project is on Swift 5 with minimal strict
concurrency, so they do not fail the build.

- `CameraController.swift` lines 188, 211, 213, 217, 224, 234, 289, 290: capture
  of `self`, `session`, `input`, `photoOutput` and `videoOutput` with non-Sendable
  types in a `@Sendable` closure. The closures are the `sessionQueue.async`
  blocks that configure the session; they run on one serial queue, so the
  capture is safe in practice. The compiler's own suggestion is
  `@preconcurrency import AVFoundation`; that is the next fix, not this pass.
- `actions/checkout@v4` and `actions/upload-artifact@v4` target Node.js 20 and
  are forced onto Node.js 24. A deprecation notice, not a failure.
- `appintentsmetadataprocessor`: no AppIntents dependency. Expected.

## What CI still cannot verify

- Runtime behaviour on a phone: camera formats, DNG layouts, the colour of a
  real iPhone DNG, thermal thresholds, memory pressure, and whether any kernel
  is fast enough.
- Metal pipeline creation at runtime. The shaders compile, but
  `makeComputePipelineState` has never run.
- The visual result of any stage. A build says nothing about the picture.
- Swift 6 language mode. The project uses Swift 5 with minimal strict
  concurrency, so cross-actor captures are warnings, not errors. The warning
  list is surfaced by CI as annotations, not fixed.
- Whether the straightening maths matches the sensor's idea of "level". The
  angle convention is tested; the sign in the image is not yet seen on a photo.

## Method

1. Every `.swift` and `.metal` file was read from top to bottom, in two parallel
   passes (engine files and the rest), looking at imports, symbol names, argument
   labels and types, optionality, `@MainActor`, availability, and whether every
   referenced type and function exists in the repo.
2. Every finding was checked against the file before it was fixed.
3. Metal: the 13 kernel names in `Shaders.metal` were matched against the 13
   `pipeline("…")` calls; texture and buffer indices were matched one by one
   against `setTexture`/`setBytes`; the shared `lumaLinear` sampler exists.
4. A script checks that every pipeline name used in Swift exists as a kernel,
   that braces and brackets balance in every Swift file (comments stripped), and
   that `Tools/tiling_check.py` still proves the tile plan under 512 MB.
5. New maths was duplicated in Python to check that every test's expected value
   matches the formula it is testing (white balance, filmic curve, noise fit,
   tile plan, Laplacian, colour matrices, exposure ladders, horizon crop).

## Files

### Engine

- `Luma/Engine/LumaEngine.swift` — read in full, then largely rewritten. Added
  `Request.measure`, a `MetricsRecorder` stage mark per stage, memory trim before
  the merge (decoded frames + output counted against the ceiling), unaligned
  frames now `continue` instead of being appended, flat field moved into
  `ownDevelop` before orientation, bias map in `rgba32Float`, `dispatch` checks
  `buffer.status`, kernel load reports missing names instead of `try?`, denoise
  uses `NoiseModel`, CPU tone fallback uses `ColorScience.toneCurvePoints`, the
  red clamp uses the post-face luma, and metrics are returned and appended to the
  photo note. Call sites checked against `TilePlanner`, `FrameAligner`,
  `LensTuning`, `CalibrationSnapshot`, `DeviceBudget` and `CaptureMode`.
- `Luma/Engine/DNGReader.swift` — read in full. Colour helpers removed; the
  matrix now comes from `ColorScience.cameraToP3`. TIFF entry types, strip and
  tile reads, crop and black/white handling unchanged.
- `Luma/Engine/Shaders.metal` — read in full. 13 kernels, indices matched to
  every Swift `setTexture`/`setBytes`. Tonemap red clamp now uses the final luma.
  Compiled by CI into `default.metallib`.
- `Luma/Engine/RawDeveloper.swift` — read in full. White balance now delegates to
  `ColorScience`; every Apple adjustment stays at zero.
- `Luma/Engine/FrameAligner.swift` — read in full. 192-pixel plane, normalised
  SAD, `CIFormat.L8` render with a device-gray space. No change.
- `Luma/Engine/CalibrationStore.swift` — read in full. Snapshot copies the dark
  bias, flat gain, colour gain and read noise across the thread boundary. No
  change; `readNoise` is now actually read by the engine.
- `Luma/Engine/TilePlanner.swift` — read in full; `frames + 3` peak. No change.
- `Luma/Engine/LensTuning.swift` — read in full; fields used by the engine exist.
  No change.
- `Luma/Engine/Sharpness.swift` — read in full; the Laplacian loop moved to
  `SharpnessMath`, so the test and the picker use the same function.
- `Luma/Engine/ImageMetrics.swift` — read in full; Compare maths unchanged.
- `Luma/Engine/ColorScience.swift` — new. Pure Foundation: WB gains, D50→D65,
  XYZ→P3 fold, matrix apply, filmic curve, five tone points. Written to compile
  as both an app file and a SwiftPM target.
- `Luma/Engine/NoiseModel.swift` — new. Least-squares fit on log2(ISO), sigma,
  and the sigma range handed to the denoise kernel. Foundation only.
- `Luma/Engine/SharpnessMath.swift` — new. Laplacian variance with guards for
  short or tiny planes.
- `Luma/Engine/GeometryMath.swift` — new. Roll from the gravity vector, the
  straighten threshold, and the largest upright crop for a rotation. Foundation
  only; 13 tests. Not yet wired into capture or the engine.
- `Luma/Engine/EngineMetrics.swift` — new. `StageTiming`, `EngineMetrics`,
  `DeviceProbe` (`mach_task_basic_info`, thermal state), `MetricsLog`
  (`Application Support/Luma/metrics-log.json`, last 50) and `MetricsRecorder`.
  Memory is sampled when each stage closes; the peak is the largest sample.

### Core

- `Luma/Core/ShotPipeline.swift` — rewritten. One request, the same save rules
  for the shutter and the intervalometer, `settings.measureEngine` passed through,
  metrics logged only when the harness is on. `Task.detached` still carries the
  request; under Swift 6 that would need a `Sendable` request.
- `Luma/Core/DeviceBudget.swift` — read in full. `maxPixels` is `Int`; thermal,
  battery and memory rules unchanged.
- `Luma/Core/Permissions.swift` — read in full; AVFoundation/Photos status
  mapping and Open Settings. No change.
- `Luma/Core/Haptics.swift` — read in full; UIKit generators on the main actor.
  No change.

### Camera

- `Luma/Camera/CameraController.swift` — read in full. White balance delegates to
  `ColorScience` (same formula, one implementation); `droppedFrames` is now set
  from the frames the gyro removed. Locked focus/WB and the exposure ladder were
  checked against `CaptureMode`.
- `Luma/Camera/HistogramAnalyzer.swift` — read in full. Focus peaking compared
  `sourceX ± stepX`, which is the sampling stride, not a neighbour. It now
  compares adjacent cells of the 96x72 overlay grid, so the outline is real.
- `Luma/Camera/PhotoCapture.swift` — read in full; delegate callbacks, RAW pixel
  format selection, file writing. No change.
- `Luma/Camera/CameraPreview.swift` — read in full; `AVCaptureVideoPreviewLayer`
  wrapped for SwiftUI. No change.
- `Luma/Camera/MotionSampler.swift` — read in full; CoreMotion at 60 Hz, latest
  sample. No change.
- `Luma/Camera/PreviewRingBuffer.swift` — read in full; six CVPixelBuffers,
  stored byte count. No change.
- `Luma/Camera/LevelModel.swift` — read in full; gravity vector to roll. No change.

### Model

- `Luma/Model/LumaSettings.swift` — read in full. **Hard error fixed:** `Stored`
  and `save()` referenced `mirrorFront`, but the class had no such property. It
  is now declared and read with a default. Added `measureEngine` (off by default)
  and made both new `Stored` fields optional so old JSON still decodes.
- `Luma/Model/Shot.swift` — read in full. `Shot.metrics` and
  `DevelopedPhoto.metrics` added (optional, `EngineMetrics`); `CaptureBundle`
  gained `droppedFrames`. `Shot` stays `Sendable` (metrics is a value type).
- `Luma/Model/CaptureMode.swift` — read in full; frame counts, ladders, merge
  kinds and duration text unchanged.
- `Luma/Model/DeviceCapabilities.swift` — read in full; capability strings and
  RAW/HDR flags. No change.
- `Luma/Model/CinemaOverlay.swift` — read in full; overlay enum and titles.

### Storage

- `Luma/Storage/ShotLibrary.swift` — read in full. `save` takes optional metrics
  (argument order checked against both call sites), stores them on the shot, and
  keeps the existing Photos and RAW-folder behaviour.

### Views

- `Luma/Views/CameraView.swift` — read in full; shutter path, gestures, chrome,
  overlays. No change.
- `Luma/Views/CameraOverlays.swift` — read in full; grid, level, focus ring.
  No change.
- `Luma/Views/ProControlsView.swift` — read in full; ISO/shutter/focus/Kelvin/EV
  bindings against `CameraController`. No change.
- `Luma/Views/GalleryView.swift` — read in full. `import UIKit` (it uses
  `UIImage`); the detail sheet shows the measured run when present.
- `Luma/Views/SettingsView.swift` — read in full. Added the off-by-default
  "Measure every stage" toggle and a last-run row in the capability panel.
- `Luma/Views/CompareView.swift` — read in full. `import UIKit`; the saved log
  record now carries engine time and peak memory and shows them.
- `Luma/Views/CalibrationView.swift` — read in full. `captureDark()` and
  `captureFlat()` are `@MainActor` because they touch `@Published` state.
- `Luma/Views/IntervalometerView.swift` — read in full; uses `ShotPipeline`.
  No change.

### Design and app

- `Luma/Design/Theme.swift` — read in full. `import UIKit` (it reads
  `UIScreen`/`UIDevice` traits).
- `Luma/Design/Components.swift` — read in full; glass panel, segmented control,
  InfoRow. No change.
- `Luma/LumaApp.swift` — read in full; one `@StateObject` graph, settings sheet,
  permission gate. No change.

## Still open (warnings, not fixes)

- `Task.detached` captures `LumaEngine.Request` and returns `DevelopedPhoto`
  with a `CGImage`. Under Swift 6 this is a Sendable error; under the project's
  Swift 5 / minimal setting it is a warning. Fixing it properly needs the engine
  to write to a URL and return plain values, not an image.
- `LumaEngine.shared` is a non-Sendable singleton touched from a detached task.
  Same reason and same status.
- The denoise pass allocates one full-size texture per direction; the tile
  planner only covers the merge. The frame trim keeps the merge input inside the
  ceiling, but a 48 MP denoise still needs two full-size working textures.
- Memory is sampled per stage, not continuously, so a short spike inside a stage
  can be missed. The peak is a real reading, not a guaranteed maximum.

## Checks that ran

- CI run 49439147868: `swift test` (42 cases), `xcodebuild` Release for
  `generic/platform=iOS` with Xcode 26.6 and the iOS 26.5 SDK, `default.metallib`
  in the bundle, IPA packed and uploaded.
- CI run 49441052154: the same, on a push to main, with the zero-test guard.
- CI run 49442421524: the same tree plus `GeometryMath.swift`; 55 tests.
- Linux Swift 6.0.3: `swift test` — 55 cases, 0 failures (42 before the geometry
  tests, 55 after).
- `python3 Tools/tiling_check.py`: 12 MP x 5 = 64.0 MB, 12 MP x 7 = 80.0 MB,
  48 MP x 3 = 48.0 MB, 48 MP x 7 = 80.0 MB, all under 512 MB.
- 13 kernels in `Shaders.metal`, 13 pipeline names in Swift, no missing name.
- Every Swift file has balanced braces, brackets and parentheses after comments
  and strings are stripped.
- Test expectations were recomputed in Python from the same formulas: WB
  6500 K = (0.99651, 1, 1.01627), 3000 K = (0.69490, 1, 1.61212), filmic(0.18)
  = 0.5190, noise fit intercept 0.02 / slope 0.03, tile peaks as above,
  checkerboard 16.0 vs ramp ~0.0, D50 camera neutral maps to (1, 1, 1),
  square at 45 degrees keeps 707 of 1000 pixels.

# Compile audit — v1.0.x, pass 2

This is a static audit. **It does not prove that the app compiles.** No Swift
compiler, Metal compiler, iOS SDK or iPhone was available in the workspace where
this was written, so every "checked" line below means the code was read against
the documented API and against the other files in the repo. It does not mean the
compiler accepted it.

## What could not be verified here

- `swiftc`/`xcodebuild`: no Swift toolchain and no Xcode in the workspace.
- The Metal compiler and pipeline creation: `xcrun metal`, `MTLDevice` and
  `makeComputePipelineState` need the SDK and a GPU. Kernel names, argument
  indices and types were checked by hand against the Swift call sites; the
  shaders were not compiled.
- iOS 18/26 SDK availability, deprecations and the exact `CIRAWFilter` property
  set: read against the public headers, not compiled.
- Actor-isolation and `Sendable` errors under the Swift 6 language mode: the
  project is on Swift 5 with `SWIFT_STRICT_CONCURRENCY = minimal`, so the
  remaining cross-actor captures are warnings, not errors. They were not
  compiled even as warnings.
- Runtime behaviour: camera formats, DNG layouts, thermal thresholds, the actual
  colour of a real iPhone DNG, and whether any kernel is fast enough.
- `swift test`: the package and tests are in the repo and wired into CI, but
  they were never run here (no toolchain). CI runs them on `macos-26`.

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
   tile plan, Laplacian, colour matrices, exposure ladders).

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
  Cannot be compiled here.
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

## Checks that did run here

- `python3 Tools/tiling_check.py`: 12 MP x 5 = 64.0 MB, 12 MP x 7 = 80.0 MB,
  48 MP x 3 = 48.0 MB, 48 MP x 7 = 80.0 MB, all under 512 MB.
- 13 kernels in `Shaders.metal`, 13 pipeline names in Swift, no missing name.
- Every Swift file has balanced braces, brackets and parentheses after comments
  and strings are stripped.
- Test expectations were recomputed in Python from the same formulas: WB
  6500 K = (0.99651, 1, 1.01627), 3000 K = (0.69490, 1, 1.61212), filmic(0.18)
  = 0.5190, noise fit intercept 0.02 / slope 0.03, tile peaks as above,
  checkerboard 16.0 vs ramp ~0.0, D50 camera neutral maps to (1, 1, 1).

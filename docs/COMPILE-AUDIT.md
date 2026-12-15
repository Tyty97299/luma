# Compile audit — v1.0.x, pass 4

**The app compiles and the maths tests pass in CI.** Run 49445219725 (commit
`98f3d97`, `macos-26`, Xcode 26.6, iOS SDK 26.5) built the app with the horizon
straightening, the glass level guide and `@preconcurrency import AVFoundation`
in place, compiled the Metal into `default.metallib`, packed the unsigned IPA,
and passed all 61 XCTest cases. No release or tag was created.

## CI results

| Run | Commit | Event | Result | Notes |
| --- | --- | --- | --- | --- |
| 49439147868 | 02aa01e | dispatch | success | first real compile; 42 tests |
| 49441052154 | 904781a | push to main | success | tests guarded against zero cases |
| 49442089901 | 9419768 | push to main | cancelled | superseded by the next push |
| 49442421524 | 20dbdd6 | push to main | success | 55 tests; GeometryMath in the app |
| 49443928324 | 5926857 | push to main | success | audit docs only |
| 49445219725 | 98f3d97 | push to main | success | 61 tests; straighten path, level guide, preconcurrency |

### The one real CI error

- Error: every run before `02aa01e` failed with **zero jobs**. The API said
  `Workflow does not have 'workflow_dispatch' trigger`; the run page showed no
  job at all.
- Cause: `.github/workflows/build-ipa.yml` had
  `run: echo "Dry run: the IPA is an artifact only. ..."`. A plain YAML scalar
  cannot contain `: `, so the file did not parse. `actionlint` reported
  `could not parse as YAML: mapping values are not allowed in this context`.
- Change: the step uses a block scalar (`run: |`). The workflow runs on pushes
  to main, publishes only on a `v*` tag or `publish = true`, runs `swift test`
  without `--parallel`, fails if no test case ran, and emits warnings as
  annotations.

### What CI proved

- `swiftc` accepts every Swift file in the app target against the iOS 26.5 SDK
  with an iOS 18 deployment target.
- The Metal compiler accepts `Shaders.metal`; `default.metallib` is in the bundle.
- All 61 XCTest cases pass on macOS 26 (arm64) and on Linux Swift 6.0.3.
- `Info.plist` carries the camera and photo library strings; the IPA is built.

### Warnings, as the annotations report them (run 49445219725)

Gone: the six warnings about capturing `session`, `input`, `photoOutput` and
`videoOutput` in `sessionQueue.async` closures. They were AVFoundation types,
which the module does not annotate for Swift concurrency;
`@preconcurrency import AVFoundation` is the compiler's own remedy. The serial
queue still owns every access.

Still there (warnings, not errors, under Swift 5 with minimal concurrency):

- `CameraController.swift` lines 234, 290, 563, 732, 759: capture of `self` with
  non-Sendable type `CameraController` in a `@Sendable` closure. `@preconcurrency`
  cannot fix these: `CameraController` is our own class. The root fix is to make
  it main-actor isolated or give the session its own actor, which changes how
  every `@Published` value is updated from the queues. Next pass.
- `LumaEngine.swift:86`: `no calls to throwing functions occur within 'try'`.
  `makeDefaultLibrary()` does not throw; the `try?` is redundant. One-line fix,
  next pass.
- `actions/checkout@v4` and `actions/upload-artifact@v4` target Node.js 20 and
  are forced onto Node.js 24. A deprecation notice.
- `appintentsmetadataprocessor`: no AppIntents dependency. Expected.

## What CI still cannot verify

- Runtime behaviour on a phone: camera formats, DNG layouts, the colour of a
  real iPhone DNG, thermal thresholds, memory pressure, and kernel speed.
- Metal pipeline creation at runtime. The shaders compile, but
  `makeComputePipelineState` has never run.
- The visual result of any stage, including whether the straightened photo is
  level: the angle convention and the crop are tested, the sign in the image is
  not yet seen on a photo.
- Swift 6 language mode. The project uses Swift 5 with minimal strict
  concurrency.

## Horizon straightening, as built

- Capture records the gravity roll in `CaptureBundle.rollDegrees`, from the same
  `motionSampler.latest()` sample the level uses.
- `GeometryMath.straightenPlan` decides: nil when switched off, level within
  0.2 degrees, or tilted past 8 degrees; otherwise the rotation (`-roll`) and the
  upright crop.
- The engine rotates once, after the merge and before the white balance and tone
  map, then crops. Two deliberate departures from the first sketch, both for
  correctness: the flat field stays in sensor space (its map is sensor-oriented,
  so rotating before it would apply the gain map to the wrong pixels), and the
  rotation runs on the merged frame rather than on every frame (one resample
  instead of five to seven, which is less soft). The frames are already upright,
  so nothing is rotated twice, and `kCGImagePropertyOrientation` stays 1.
- A level frame never enters the branch: its pipeline is byte-for-byte the old
  one.
- The note gets `straightened X.X°` whenever a rotation is applied, and
  `roll X.X°` plus `not straightened` when a straighten was possible or refused
  and measuring is on.
- "Straighten automatically" is on by default (tested range 0.2 to 8 degrees).

## Files changed this pass

- `Luma/Engine/GeometryMath.swift` — added `StraightenPlan` and `straightenPlan`.
- `Luma/Engine/LumaEngine.swift` — `Request.straightenHorizon`; the straighten
  stage after the merge; note text.
- `Luma/Model/Shot.swift` — `CaptureBundle.rollDegrees`.
- `Luma/Camera/CameraController.swift` — roll at the press; `@preconcurrency
  import AVFoundation`.
- `Luma/Model/LumaSettings.swift` — `straightenHorizon`, default true.
- `Luma/Views/SettingsView.swift` — the toggle and its caption.
- `Luma/Core/ShotPipeline.swift` — passes the switch.
- `Luma/Camera/CameraPreview.swift` — the glass `LevelIndicator`.
- `Luma/Core/Haptics.swift` — `level()`.
- `Luma/Camera/LevelModel.swift` — uses `GeometryMath.rollDegrees`.
- `Tests/LumaMathTests/GeometryMathTests.swift` — six plan tests (19 in the file).

## Still open (warnings and limits)

- `Task.detached` captures `LumaEngine.Request` and returns `DevelopedPhoto` with
  a `CGImage`. A Swift 6 error; a warning today.
- `LumaEngine.shared` is a non-Sendable singleton touched from a detached task.
- The denoise pass allocates one full-size texture per direction.
- Memory is sampled per stage, not continuously.
- Straightening resamples the merged frame once (bilinear through CoreImage),
  so a tilted photo is very slightly softer than a level one.

## Checks that ran

- CI run 49445219725: 61 tests, Release build, metallib, IPA.
- Linux Swift 6.0.3: `swift test` — 61 cases, 0 failures.
- `python3 Tools/tiling_check.py`: all peaks under 512 MB.
- 13 kernels, 13 pipeline names, no missing name.

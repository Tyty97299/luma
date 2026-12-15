# Compile audit — v1.0.x, pass 5

**The app compiles, the maths tests pass and the picture check runs in CI with
zero Swift compiler warnings.** Run 49452057779 (commit `a361877`, `macos-26`,
Xcode 26.6, iOS SDK 26.5) built the app with a main-actor `CameraController`,
packed the unsigned IPA, and passed 67 maths tests, 3 CPU picture tests and 5
kernel picture tests on the runner's Apple Paravirtual Metal device. No release
or tag was created. The closing commit of this pass removes one dead test
helper (`PictureReport.begin()`) and corrects this file and the roadmap; it
changes no app code and ran green with the same 75 tests.

## CI results

| Run | Commit | Event | Result | Notes |
| --- | --- | --- | --- | --- |
| 49439147868 | 02aa01e | dispatch | success | first real compile; 42 tests |
| 49441052154 | 904781a | push to main | success | tests guarded against zero cases |
| 49442089901 | 9419768 | push to main | cancelled | superseded by the next push |
| 49442421524 | 20dbdd6 | push to main | success | 55 tests; GeometryMath in the app |
| 49443928324 | 5926857 | push to main | success | audit docs only |
| 49445219725 | 98f3d97 | push to main | success | 61 tests; straighten path, level guide, preconcurrency |
| 49446422854 | ca7900b | push to main | success | docs only; final commit of pass 4 |
| 49450368019 | 06e5349 | push to main | success | 75 tests with the picture target; zero compiler warnings |
| 49451141335 | 8ec944c | push to main | success | picture report published as an annotation |
| 49452057779 | a361877 | push to main | success | dark-ramp reading computed from the run; docs record run 47 |

## Warnings, as run 49452057779 reports them

The xcodebuild log has **no Swift compiler warnings**. Annotations: 4.

- **Gone:** the six AVFoundation capture warnings (pass 4, with
  `@preconcurrency import AVFoundation`), the five `capture of 'self' with
  non-Sendable type 'CameraController'` warnings, and the redundant `try?` on
  `makeDefaultLibrary()` in `LumaEngine.swift`.
- **How the `self` captures were fixed (root, no `@unchecked`, no
  `nonisolated(unsafe)`):** `CameraController` is now `@MainActor`. Its
  published state, poll timer and focus flags are UI state. The session-queue
  closures no longer capture `self`: they receive the session, outputs and
  input they need, and the static helpers they call are `nonisolated`. The
  `DispatchQueue.main.async` and `MainActor.run` hops around `self` are direct
  writes. The capture delegate completion hops with `Task { @MainActor in }` and
  `FramePayload` is Sendable (its unused `metadata` field is gone). The preview
  analyzer holds `MotionSampler` and `PreviewRingBuffer` directly and never
  touches the controller; the histogram and overlay callbacks use
  `MainActor.assumeIsolated`, because `HistogramAnalyzer` documents both on the
  main thread. Polling uses the same call for the same reason.
- **Not ours (tool notices, documented):** `Node.js 20 is deprecated` for
  `actions/checkout@v4` and `actions/upload-artifact@v4`; and
  `appintentsmetadataprocessor: Metadata extraction skipped. No
  AppIntents.framework dependency found.` Luma has no AppIntents.

## The picture check (`Tests/LumaPictureTests`)

- `PictureCpuTests` (3 tests, Foundation only, runs on Linux too): white balance
  gains bring a camera-neutral grey back to neutral at 3200, 5200 and 6500 K
  with 0% residual cast; device clamp never exceeds `maxGain` or drops below 1;
  `ColorScience.filmic` holds five known values; the synthetic-frame tools
  (RNG, blur, statistics) behave.
- `EnginePictureTests` (5 tests, Metal): `Luma/Engine/Shaders.metal` is compiled
  at run time with `makeLibrary(source:)` — no offline Metal toolchain needed —
  and the real kernels run on synthetic RGBA16Float textures: flat grey, merge
  noise for 1/2/3/5/6/7 frames, checkerboard detail through denoise and tone
  map, a 64-step dark ramp at four shadow-lift settings, and a high-contrast
  edge through tone map, denoise and detail. Without a Metal device the tests
  skip cleanly and the report says so.
- The report is written to `picture-report.md` (env `LUMA_PICTURE_REPORT`),
  uploaded as the `picture-report` artifact, printed into the job summary and
  published as one notice annotation, so the numbers are readable from the
  checks API without signing in.
- CI's test guard now accepts skipped cases (`with N tests skipped and 0
  failures`) while still failing a run with zero test cases.
- Stages NOT exercised, named in the report: `luma_demosaic`, `luma_flat_field`,
  `luma_fuse`, `luma_lighten`, `luma_skin`, `applyLook`, horizon rotation,
  alignment, HEIF encode, EXIF.
- Measured numbers and what they ask to change: `docs/ROADMAP.md`, section
  "What the picture check measured".

## What CI still cannot verify

- Runtime behaviour on a phone: camera formats, DNG layouts, the colour of a
  real iPhone DNG, thermal thresholds, memory pressure, kernel speed on an A
  series GPU.
- `makeComputePipelineState` inside the app (`LumaEngine.shared`); the bench
  builds its own pipeline states from the same shader source.
- The visual result of any stage, including whether the straightened photo is
  level: the angle convention and the crop are tested, the sign in the image is
  not yet seen on a photo.
- Swift 6 language mode. The project uses Swift 5 with minimal strict
  concurrency; the main-actor controller is valid in Swift 6 too, but has not
  been compiled in that mode.

## Fixed this pass

- `CameraController`: `@MainActor` isolation at the root (see above).
- `PhotoCaptureDelegate.FramePayload`: `Sendable`, unused `metadata` removed.
- `GeometryMath.straightenDecision`: one decision for the plan and the note;
  the note now reads "already level", "past 8°, left as shot" or "not
  straightened, switch off" instead of a bare "not straightened".
- `LumaEngine.swift:86`: `try?` removed from `makeDefaultLibrary()`.
- `LevelIndicator(angle:)`: the redundant `isLevel` parameter is gone; one rule
  (0.5°) decides "Level". `CameraView` passes only the roll.
- Audit table: run 49446422854 added.

## Files changed this pass

- `Luma/Camera/CameraController.swift`, `Luma/Camera/PhotoCapture.swift`.
- `Luma/Engine/GeometryMath.swift`, `Luma/Engine/LumaEngine.swift`.
- `Luma/Camera/CameraPreview.swift`, `Luma/Views/CameraView.swift`.
- `Tests/LumaMathTests/StraightenDecisionTests.swift`.
- `Tests/LumaPictureTests/PictureReport.swift`, `PictureHelpers.swift`,
  `EnginePictureTests.swift`.
- `Package.swift`, `.github/workflows/build-ipa.yml`.
- `docs/ROADMAP.md`, `docs/COMPILE-AUDIT.md`.

## Still open (limits, not compile errors)

- `ShotPipeline` (itself `@MainActor`) calls `Task.detached` with
  `LumaEngine.Request` — a `CaptureBundle` whose frames carry codec data and a
  non-`@Sendable` `(Double, String) -> Void` progress closure — and that task
  touches the non-Sendable `LumaEngine.shared` singleton. Valid under Swift 5
  minimal checking; Swift 6 language mode would need `Sendable` work there.
- The denoise pass allocates one full-size texture per direction.
- Memory is sampled per stage, not continuously.
- Straightening resamples the merged frame once (CoreImage), so a tilted photo
  is very slightly softer than a level one.
- Shadow lift lifts pure black (measured 0.025 / 0.1086 / 0.095); change queued
  in the roadmap.
- The detail halo guard zeroes the delta at a clean step; decision queued.
- The bench holds copies of the engine's parameters (tone-map presets, denoise
  radius and sigmaSpace, detail amounts) and blurs with its own Gaussian helper
  instead of CoreImage's `CIGaussianBlur`; sharing the parameters is queued.
- `HistogramAnalyzer`'s main-thread contract is a comment; `CameraController`
  relies on it with `MainActor.assumeIsolated`. Marking the callbacks
  `@MainActor` would let the compiler check it.

## Checks that ran

- CI run 49452057779: 67 + 3 + 5 tests, Release build, metallib, IPA, picture
  report artifact and annotation.
- CI run 49451141335: same 75 tests; first run with the picture report
  published as an annotation.
- Linux Swift 6.0.3: `swift test` — 67 maths tests and 3 CPU picture tests, 0
  failures; the Metal tests do not exist on Linux and are listed as not run.
- `python3 Tools/tiling_check.py`: not re-run this pass (no tile change).

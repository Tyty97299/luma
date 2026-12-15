# Luma

An iPhone camera with its own RAW development and its own photo engine, built to
beat the iPhone Camera app on fine detail, high-contrast scenes and control.
Liquid Glass, on device, no network, no account, no ads.

Version line: 1.0.x. No release is published tonight; the owner installs a build
tomorrow. CI publishes only on a tag or a manual run with `publish = true`.

## What it does

- Captures Bayer DNG where the iPhone offers it (asked at runtime with
  `availableRawPhotoPixelFormatTypes`), and a processed frame as the fallback.
- Reads the uncompressed DNG itself (TIFF IFD, strips or tiles, black level,
  white level, AsShotNeutral, active area) and demosaics with the
  Malvar-He-Cutler 5x5 filter in Metal. When the DNG is compressed, the app uses
  the system decoder with every Apple adjustment at zero, and the photo's
  details name the path.
- Subtracts a dark-frame bias map and divides by a flat-field gain map, both shot
  on this phone for this sensor and this lens.
- Shoots its own brackets: 3 to 7 frames, with focus and white balance locked.
- Aligns frames with a normalised-luminance translation search, then merges in
  tiles: mean stack, Mertens-style fusion, lighten stack, or a star stack.
- Denoise is a separable edge-aware filter, tuned by ISO and by lens. Astro mode
  protects local maxima so stars survive.
- Tone mapping is a filmic shoulder with shadow lift, plus separate sky, foliage
  and skin curves and a skin mask that limits saturation and hue shift.
- Detail is multi-scale unsharp masking with an edge mask and a halo guard.
- Output is one HEIF, 16-bit-per-channel source, Display P3, quality 1.0. Never
  re-compressed twice. RAW mode writes the untouched DNG instead.
- Keeps the RAW frames of the last six shots, so a look can be re-applied later.
- Optional measurement harness: per-stage time, sampled resident memory, thermal
  state at the start and the end, and dropped frames with the reason. The figures
  go into the photo note, into the Compare log and into `metrics-log.json`.
  Off by default; one switch in Settings.

## Modes

Each mode states its frame count, shutter and duration before it starts.

| Mode | Frames | Merge | Notes |
| --- | --- | --- | --- |
| Photo | 1 | none | Fastest path |
| Night | 5 | mean | Hand-held, short frames |
| Night Portrait | 5 | mean | Face-aware tone map |
| Astro | 7 | star | Tripod, dark subtraction, star-safe denoise |
| Long Exposure | 7 | lighten | Light trails, smooth water |
| Bright Night | 3 | fuse | Hard shadow lift, sky kept dark |

## Screens

- Viewfinder with floating glass chrome: flash, format, torch, lens rail, cinema
  overlay, timer, live histogram, gallery, mode rail, shutter. Chrome fades after
  five seconds.
- Pro panel: ISO, shutter, focus, white balance in Kelvin, exposure bias.
- Tap to focus (then hold), pinch zoom, grid, level, self-timer.
- Cinema overlays: focus peaking, zebras, false colour. They never change the
  saved photo.
- Gallery with pinch zoom, the file's real EXIF, re-develop, share, delete.
- Settings with the measured capability list, calibration, timelapse, and the
  engine report (demosaic path, thermal state, shutter lag, preview buffer, last
  measured engine run).
- Compare: one Luma photo and one Camera photo, split slider, three measurements
  on equal pixels, and a saved tuning log.

## Build

Requires Xcode 26 and the iOS 26 SDK (Liquid Glass needs it; the deployment
 target is iOS 18).

The icon is drawn, so the repository stays text-only:

```sh
swift test                     # the engine maths, no simulator needed
python3 Tools/make_icon.py
xcodebuild -project Luma.xcodeproj -scheme Luma -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

The app target and the SwiftPM `LumaMath` target compile the same Foundation-only
files, so the tests cannot drift from the app.

## CI

`.github/workflows/build-ipa.yml` is GlassData's workflow, adapted: it runs on
`macos-26`, runs `swift test` on the pure maths, builds unsigned, checks the
camera and photo library strings and the compiled `default.metallib` in the
bundle, packs `Payload/Luma.app` into `Luma-unsigned.ipa`, and uploads it as an
artifact. A release is created only on a tag push or a manual run with
`publish = true`.

## Install

The IPA is unsigned. Install it with Sideloadly or AltStore using a personal
Apple ID, then allow Camera and Photos on first open. A free Apple ID must
re-sign it every 7 days. Luma uses no App Group, so nothing depends on paid
entitlements.

## Layout

```
Luma/            app (SwiftUI)
  Camera/        session, capture, preview, motion, histogram, overlays
  Core/          device budget, shot pipeline
  Engine/        DNG reader, demosaic, aligner, Metal kernels, calibration,
                 lens tuning, tile planner, pipeline, metrics
  Storage/       shot library, photo library save, re-develop sources
  Views/         viewfinder, Pro panel, gallery, settings, compare,
                 calibration, timelapse
  Design/        tokens and glass surfaces
Config/          Info.plist
Tools/           icon drawing, tiling check
docs/            roadmap, engine notes, decisions
.github/         CI
```

## Limits that are real

- ProRAW is Apple's format and is closed to third-party apps. Luma captures
  Bayer DNG at the size the sensor gives (usually 12 MP on a 48 MP iPhone).
- The 48 MP frame is only on Apple's processed path. Luma still develops the RAW
  and states which path the resolution came from, in the app and in the file.
- The own demosaic needs an uncompressed DNG. A compressed DNG falls back to the
  system decoder, and the app says so.
- A preview frame is 1080p. It is used to reject blur and to score a burst, never
  stretched into a still.
- No phone can collect more light than its sensor. Apple's night mode still
  wins in the very darkest scenes.
- App Groups are unreliable on a free Apple ID. Luma keeps everything in its own
  container and needs no group.
- **Build state:** the Swift and Metal in this repository have not been compiled
  by the author. There was no Xcode, no Metal compiler and no phone in the
  workspace. `docs/COMPILE-AUDIT.md` records what was checked by reading and what
  could not be. The first real compile is CI's; the maths tests run there first.
- Nothing in this build has been measured on a phone yet. The numbers the app
  shows come from the device at runtime, and the measurement switch must be on
  for the engine figures; the A/B log is how the engine gets tuned once the owner
  installs it.

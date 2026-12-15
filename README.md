# Luma

An iPhone camera with its own RAW development and its own photo engine, built to
beat the iPhone Camera app on fine detail, high-contrast scenes and control.
Liquid Glass, on device, no network, no account, no ads.

## What it does

- Captures Bayer DNG where the iPhone offers it (asked at runtime with
  `availableRawPhotoPixelFormatTypes`), and a processed frame as the fallback.
- Develops that RAW itself: the system decoder supplies the demosaic and lens
  shading, with every Apple adjustment switched off (no sharpening, no noise
  reduction, no local tone map, no boost, no contrast). Everything after that is
  Luma's: white balance, alignment, merge, tone curve, denoise, detail, look.
- Shoots its own brackets: three frames at different exposure durations for HDR,
  five identical frames for the night stack. Focus and white balance are locked
  for the duration, so the frames register.
- Aligns frames with a normalised-luminance translation search, warps on the
  GPU, then fuses (Mertens-style weights on contrast, saturation and
  well-exposedness) or mean-stacks.
- Denoise is a separable edge-aware filter, tuned by ISO, applied only where the
  edge mask says there is no detail.
- Tone mapping is a filmic shoulder with shadow lift. Detail is multi-scale
  unsharp masking with an edge mask and a halo guard that limits overshoot to the
  local tonal range.
- Output is one HEIF, 16-bit-per-channel source, Display P3, quality 1.0. Never
  re-compressed twice. RAW mode writes the untouched DNG instead.
- Keeps the RAW frames of the last six shots, so a look can be re-applied later.

## Screens

- Viewfinder with floating glass chrome: flash, format, torch, lens rail, timer,
  live histogram, gallery, mode switch, shutter. Chrome fades after five seconds.
- Pro panel: ISO, shutter, focus, white balance in Kelvin, exposure bias.
- Tap to focus (then hold), pinch to zoom, grid, level, self-timer.
- Gallery with pinch zoom, the file's real EXIF, re-develop, share, delete.
- Settings with the measured capability list for this exact iPhone.
- Compare: one Luma photo and one Camera photo, split slider, and three
  measurements taken on equal pixels (sharpness, noise, dynamic range).

## Build

Requires Xcode 26 and the iOS 26 SDK (Liquid Glass needs it; the deployment
target is iOS 18).

The icon is drawn, so the repository stays text-only:

```sh
python3 Tools/make_icon.py
xcodebuild -project Luma.xcodeproj -scheme Luma -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## CI

`.github/workflows/build-ipa.yml` is GlassData's workflow, adapted: it runs on
`macos-26`, builds unsigned, checks the camera and photo library strings and the
compiled `default.metallib` in the bundle, packs `Payload/Luma.app` into
`Luma-unsigned.ipa`, uploads it as an artifact, and attaches it to the release
`v1.0.0`.

## Install

The IPA is unsigned. Install it with Sideloadly or AltStore using a personal
Apple ID, then allow Camera and Photos on first open. A free Apple ID must
re-sign it every 7 days. Luma uses no App Group, so nothing depends on paid
entitlements.

## Layout

```
Luma/            app (SwiftUI)
  Camera/        session, capture, preview, histogram
  Engine/        RAW developer, aligner, Metal kernels, pipeline, metrics
  Storage/       shot library, photo library save, re-develop sources
  Views/         viewfinder, Pro panel, gallery, settings, compare
  Design/        tokens and glass surfaces
Config/          Info.plist
Tools/           icon drawing script
.github/         CI
```

## Limits that are real

- ProRAW is Apple's format and is closed to third-party apps. Luma captures
  Bayer DNG at the size the sensor gives (usually 12 MP on a 48 MP iPhone).
- The 48 MP frame is only on Apple's processed path. Luma still develops the RAW
  and states which path the resolution came from, in the app and in the file.
- No phone can collect more light than its sensor. Apple's night mode still
  wins in the very darkest scenes.
- App Groups are unreliable on a free Apple ID. Luma keeps everything in its own
  container and needs no group.

# Compile audit — v1.0.0, pass 10

**The app compiles with zero Luma compiler warnings under complete concurrency
checking, the maths and picture tests pass, the unsigned IPA builds, and a CI
simulator job boots an iPhone simulator, launches Luma, reaches the screens by
accessibility and saves a screenshot of each one.** Simulator run
**49566235991** (commit `de534f1`) and build run **49571555527** (commit
`98a6198`, macOS 26, Xcode 26.6) completed `success`. The build log has **0 Luma
compiler warnings** (1 AppIntents metadata tooling notice, not from Luma code).
Version is 1.0.0. No tag and no release were created.

## 1. Simulator UI job

`.github/workflows/simulator.yml` boots iPhone 17e (iOS 26.5, arm64), builds the
app and the `LumaUITests` target, installs and launches Luma, checks the cold
launch process, runs three UI tests, exports 14 named screenshots and uploads
them with the test logs. It fails on an app crash, a missing screen, or an
element that is off screen or not hittable (`assertOnScreen`, `assertControl`).

- `testMainScreens` — permission card (if shown), camera chrome, Settings,
  Calibration, the Settings Permissions panel, Compare, Gallery, and the Gallery
  empty action. 132.470 s.
- `testCameraDenied` — system alert denied, permission card, then the
  camera-denied screen with Open Settings. 29.059 s.
- `testPhotosDenied` — camera allowed, photos denied, then Settings Permissions
  panel. 69.702 s.

All taps use accessibility identifiers or labels, never coordinates. System
permission alerts are answered on SpringBoard by button label, and camera and
photos privacy state is reset with `simctl privacy`. Tests scroll with
`reveal` until the target is inside the window frame.

Run **49566235991** passed all three tests and exported all 14 screenshots
(`00-cold-launch`, `01-launch`, `02-settings`, `03-settings-calibration`,
`03b-settings-permissions`, `04-calibration`, `05-calibration-empty`,
`06-compare`, `07-compare-empty`, `08-gallery-empty`, `09-camera-denied-card`,
`10-camera-denied-empty`, `11-photos-denied-card`,
`12-photos-denied-settings`). A follow-up simulator run on `98a6198`
(**49571555486**) ended with conclusion `failure` while its job was still
queued: no step ran (the job shows as cancelled with no steps after about 15
minutes in the queue). It is not counted as a pass or as a test failure.

## 2. What the screenshots show

Screenshots were viewed from run 49566235991 (commit `de534f1`). The only code
change after that commit is `@MainActor` on
`CameraPreviewReference.devicePoint(fromWindowPoint:)` (`98a6198`), with no
visual change. Build run 49571555527 on `98a6198` rebuilt the same code with 0
Luma warnings; the queued simulator rerun on that commit did not start.

- **Permission card:** Camera Allowed (checkmark), Photos Not asked yet with an
  Allow button, and one dark-on-orange Start shooting button.
- **Camera screen:** chrome always visible, top row (Flash, HEIF, Settings),
  overlay and timer chips, mode rail (Photo, Night 5, Portrait 5, Astro 7) with
  a right-edge fade instead of a hard cut, preflight strip, bottom glass bar
  with Gallery thumbnail, shutter and Photo/Pro switch.
- **Settings:** Standard is fully legible (dark text on white pill); HDR
  exposure fusion and Night stack are grey and off with the reason text; Open
  Compare is dark on orange.
- **Settings Permissions panel:** Camera Allowed with no button; Photos Not
  asked yet with Allow; after denial Photos Denied with Open Settings.
- **Calibration:** dark frames is the orange primary button with dark text;
  flat field is a bordered button; the empty state reads "No calibration files
  yet" with a sentence pointing to the capture buttons above.
- **Compare:** the top shows the empty Luma picker sentence; the scrolled state
  shows the Tuning log "No saved results yet. Save a comparison to build a
  record you can tune the engine from." 06 and 07 are now distinct.
- **Gallery empty:** one symbol, "No photos yet", one sentence, and one
  dark-on-orange Take a photo button that returns to the camera.
- **Camera denied card:** Camera Denied + Settings, Photos Not asked yet +
  Allow, primary Not now.
- **Camera denied screen:** only the aperture symbol, "Camera access is off",
  "Allow Camera for Luma in iPhone Settings." and dark-on-orange Open Settings;
  no camera chrome remains.
- **Photos denied card:** Camera Allowed, Photos Denied + Settings, primary
  Start shooting.
- **Photos denied in Settings:** Camera Allowed with no button, Photos Denied
  with Open Settings.

## 3. States without a clear way forward before pass 10

- **Gallery empty** had no action button; it now has one Take a photo button.
- **Compare empty** had no instruction in the Luma picker and the tuning log
  was below the fold; it now has a sentence telling the user to close Compare
  and take a photo, and the test scrolls to show the log.
- **Calibration empty** said only "No calibration files yet"; it now explains
  that dark frames and a flat field above remove bias and vignetting.
- **Camera denied after Not now** still showed the whole camera chrome; it now
  shows one empty state with one button.
- **Settings Permissions** showed Open Settings even for Not asked yet; it now
  shows Allow for Not asked yet and Open Settings only when denied.

## 4. Design and contrast changes in pass 10

- `LumaPrimaryButtonStyle`: dark text `#1A0D05` on orange, 44-point minimum
  height, 22-point radius; used by every primary action (permission card
  dismiss, Settings Open Compare, Calibration dark frames, Gallery empty
  action, Develop again, Intervalometer Start/Stop, camera-denied Open
  Settings).
- Selected glass segment uses dark text on white; "Standard" is no longer
  clipped.
- HDR and Night toggles read through the device capability, so unsupported
  features show off and disabled.
- `WorkspaceGlass` no longer uses `.interactive()`; top-bar glass sits inside
  each button label; the preview view takes no touches; a SwiftUI focus/zoom
  layer sits under the chrome; the bottom bar radius is 32; the mode rail
  fades at the right edge.
- Settings permission rows hide the action when granted and offer Allow or
  Open Settings when not.

## 5. What pass 10 leaves unmeasured (honest list)

- No physical iPhone run: the simulator has no camera frames (preview is
  black), so live capture, focus/zoom mapping, engine develop on device, Photos
  save and the four orientations on a real sensor remain unverified.
- The simulator runs iOS 26.5, so the pre-iOS 26 Liquid Glass material fallback
  was not viewed.
- No Luma photo exists in the simulator library: Gallery with photos,
  ShotDetail, Develop again, Compare with two photos, and the Gallery zoom/pan
  gesture were not viewed.
- Not screenshotted: Intervalometer, Pro controls expanded, the photo picker,
  and the lower Settings panels beyond the Permissions/Compare area.
- Design was judged by eye; no automated pixel contrast measurement, VoiceOver
  run or Dynamic Type size sweep was done.
- Swift 6 language mode was not attempted; complete concurrency checking stays
  on in Swift 5 mode.
- Pass 10 introduced three concurrency warnings in `CameraPreview.swift`
  (build run 49566235703: 4 warning lines including 1 tooling notice); fixed
  with `@MainActor` in `98a6198`, and build run 49571555527 is back to 0 Luma
  warning lines.
- All hardware measurement items in `docs/ROADMAP.md` (first measured iPhone
  run, per-lens tuning, dual-camera, auto keystone) remain open.

## 6. Final green run

**Final green simulator run: 49566235991** (commit `de534f1`, workflow
`success`): all three UI tests passed and exported 14 screenshots.
**Final green build run: 49571555527** (commit `98a6198`, workflow `success`):
maths and picture tests passed, the unsigned iOS app built, the IPA artifact
was uploaded, and the build log has 0 Luma warnings. The simulator rerun
49571555486 on `98a6198` was cancelled in the queue before any step ran;
this docs commit starts a fresh simulator run on the same code. Commits in
pass 10: `56dfa3c` (Components, LumaApp, CalibrationView, IntervalometerView),
`1f66d0a` (SettingsView, GalleryView), `de534f1` (CameraView, LumaUITests),
`98a6198` (CameraPreview main-actor fix), plus this docs commit.

# Compile audit — v1.0.0, pass 10

**The app compiles with zero Luma compiler warnings under complete concurrency
checking, the maths and picture tests pass, the unsigned IPA builds, and a CI
simulator job boots an iPhone simulator, launches Luma, reaches the screens by
accessibility and saves a screenshot of each one.** Final green simulator run
**49590149019** (commit `712dc84`, macOS 26, Xcode 26.6) and final green build
run **49580860648** (commit `52586ea`, same code as `712dc84` except docs)
completed `success`. The build log has **0 Luma compiler warnings** (1
AppIntents tooling notice). The simulator build log has 0 Swift warnings (12
asset-catalog AppIcon notices because the IPA job draws those icons, and 2
AppIntents notices). Version is 1.0.0. No tag and no release were created.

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

Runs **49566235991**, **49575616682** and **49590149019** passed all three
tests and exported all 14 screenshots (`00-cold-launch`, `01-launch`,
`02-settings`, `03-settings-calibration`, `03b-settings-permissions`,
`04-calibration`, `05-calibration-empty`, `06-compare`, `07-compare-empty`,
`08-gallery-empty`, `09-camera-denied-card`, `10-camera-denied-empty`,
`11-photos-denied-card`, `12-photos-denied-settings`). Run 49590149019 times:
main screens 142.851 s, camera denied 21.514 s, photos denied 55.730 s.
Simulator runs on `98a6198` (**49571555486**) and on `52586ea`
(**49580860685**, attempts 1 to 3) were cancelled while queued before any step
ran, as was build run 49590149147 attempt 1; they are not counted as passes or
as test failures.

## 2. What the screenshots show

All 14 screenshots were viewed from run 49566235991 (commit `de534f1`) and
viewed again from run **49590149019** (commit `712dc84`), which includes the
audit fixes from `c588278` and `52586ea`. In the new set the permission card
sits on a dark scrim over dimmed camera chrome (00, 09, 11), with no orange
bleed around the card; the camera chrome in 01 keeps the same layout after the
44-point hit areas, with no clipped or moved pill; the camera-denied empty
screen in 10 shows no grid overlay and no chrome.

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

## 5. Audit follow-up (commit `52586ea`)

- Returning from iPhone Settings now refreshes the true permission status on
  `scenePhase == .active` and starts the camera when access was granted.
  Not tested on a device: the UI test never taps Open Settings and comes back.
- The permission card is modal: a full-screen dim scrim sits behind it and
  blocks touches on the camera chrome. Not asserted by a UI test.
- The grid overlay is gated on `cameraAllowed`, so it does not draw on the
  camera-denied empty screen.
- 44-point hit areas wrap the mode rail chips, cinema overlay and timer chips,
  lens chips, Photo/Pro switch and Pro Auto button; the visible pill sizes stay
  small.
- These audit fixes were viewed in simulator run 49590149019: the scrim dims
  the chrome in 00, 09 and 11, the 44-point hit areas leave the 01 chrome
  layout unchanged, and the grid is absent in 10.
- Still open from the audit: the two permission row views are not merged;
  Compare uses progress spinners rather than skeleton rows; the simulator job
  repeats privacy setup blocks; opening and returning from Settings has no UI
  test; label truncation is not checked automatically.

## 6. What pass 10 leaves unmeasured (honest list)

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
  with `@MainActor` in `98a6198`.
- The return from iPhone Settings (permission refresh and camera restart) and
  blocked background taps are compiled and clean but not exercised by a test or
  on a phone; the UI test never opens Settings and returns.
- All hardware measurement items in `docs/ROADMAP.md` (first measured iPhone
  run, per-lens tuning, dual-camera, auto keystone) remain open.

## 7. Final green run

**Final green simulator run: 49590149019** (commit `712dc84`, workflow
`success`): all three UI tests passed and exported 14 screenshots.
**Final green build run: 49580860648** (commit `52586ea`, workflow `success`):
maths and picture tests passed, the unsigned iOS app built, the IPA artifact
was uploaded, and the build log has 0 Luma warnings. Earlier green runs:
49566235991 and 49575616682 (simulators, `de534f1` and `3739272`), 49571555527
and 49575616635 (builds, `98a6198` and `3739272`). Simulator run 49580860685 on
`52586ea` was cancelled in the queue on all three attempts before any step ran;
the docs-only commit `712dc84` carries the same code and passed. Commits in
pass 10: `56dfa3c`, `1f66d0a`, `de534f1`, `98a6198`, `c588278`, `52586ea`, plus
the docs commits.

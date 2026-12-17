# Compile audit — pass 11

**The app compiles, the maths and picture tests pass, the unsigned IPA builds,
and the CI simulator jobs pass the main-screen, permission and landscape UI
tests.** Final app-code checks on the branch: build **49686845481** (commit
`1e1d5a5`), simulator **49686845365** (commit `1e1d5a5`, three existing tests)
and landscape **49701915355** (commit `77cece8`, final app code with the
lifecycle fixes and preview overlays hidden until the camera runs). Pass 11 is
merged to `main` at commit `1652730`; the merge ran build **49704938890**,
simulator **49704938836** and landscape **49704938872**, all `success`. Pass 11
was published as release v1.0.2 from commit `50c1cd5`; release build run
**49958159292** `success`, IPA asset 1,403,806 bytes, version 1.0.2 build 3.
Pass 10's detailed record is kept at the end of this file for history.

## 1. Pass 11 changes

- **Fewer camera options.** The main mode rail shows four modes: Photo, Night,
  Night Portrait and Long Exposure (`CaptureMode.featured`). Astro and Bright
  Night stay in the engine and tests. The top bar keeps Flash, Torch, Timer,
  Histogram (when enabled) and Settings. Format moved to Settings; the cinema
  overlay moved to the Pro panel.
- **Landscape layout.** `CameraView` checks the window aspect and uses
  `landscapeChrome`: top bar at the top, a horizontal `ProControlsView` below
  it, Gallery bottom-left, Auto/Pro switch and shutter bottom-right, and the
  mode rail, lens rail and preflight strip in the bottom centre. In landscape
  the camera error card is one horizontal dark card in Auto and Pro: centered in
  Auto and shifted down between the Pro panel and the bottom mode rail in Pro.
  It uses a plain dark fill and hairline border rather than Liquid Glass because
  the glass version drew floating artifacts near the panel in simulator
  screenshots.
- **Capture and library fixes.** `CameraController` rejects a session whose
  input cannot be added, rolls back a lens switch that cannot be completed,
  turns the torch off on lens change and backgrounding, keeps torch state
  honest, clears `lastError` on restart, updates both output connections when
  the orientation changes (`updateOrientation()`), and uses one automatic
  balanced frame when a reduced Bright Night budget cannot fit the full ladder.
  `CameraController` also guards `start()` against re-entry, returns a result
  from `selectLens` so `CameraView` shows a toast when a lens cannot be
  selected, and removes losing best-shot capture folders. `LumaApp` stops the
  session in the background and refreshes permissions and orientation when
  active again. `ShotPipeline` deletes temporary capture folders after saving
  or discarding a bundle (also used when an intervalometer task is cancelled
  after capture). `ShotLibrary` stores orientation, roll and mode with kept RAW
  frames, clamps the saved reference index on reload, and decodes thumbnails
  with ImageIO. `MetricsCalculator` reads image data directly and `ImageMetrics`
  is `Sendable`. The unused legacy HDR/Night settings were removed; the engine
  receives `hdrEnabled: true` and `nightEnabled: true` in `ShotPipeline` as it
  did for new installs.
- **Public-facing states.** The permission card scrolls when it does not fit
  (`ViewThatFits`). Settings puts Look, Output (RAW hidden when unsupported),
  Camera screen, Tools and Permissions first; the photo-engine and
  device-limit groups start collapsed. Compare, Gallery, Intervalometer, Pro
  controls and copy were simplified so each state shows one clear action.
- **Tests.** The UI suite checks the four featured modes and adds
  `testLandscapeCamera`: it rotates to landscape, asserts the Auto controls and
  mode chips, opens Pro, asserts the Pro controls and the error-card frame
  separation, exports `13-landscape-camera.png` and `14-landscape-pro.png`,
  switches back to Auto, rotates to the other landscape direction and asserts
  the main controls again, then returns to portrait. `.github/workflows/landscape.yml`
  runs that test on app changes to `main` and by manual start.

## 2. Pass 11 evidence

- **Merge runs on `main` (commit `1652730`):** build **49704938890** `success`
  (build log: 0 Luma compiler warnings, 1 AppIntents tooling notice; IPA
  artifact 1,397,453 bytes); simulator **49704938836** `success`
  (`testMainScreens` 122.361 s, `testCameraDenied` 21.293 s, `testPhotosDenied`
  36.981 s; 14 screenshots exported); landscape **49704938872** `success`
  (`testLandscapeCamera` 92.814 s; both screenshots byte-identical to branch
  run 49701915355).
- **Release v1.0.2 (commit `50c1cd5`):** build run **49958159292** `success`.
  Version 1.0.2, build 3; `swift test` passed 93 tests; unsigned iOS app
  built; IPA attached to release v1.0.2 (1,403,806 bytes, sha256
  `279dee1b12867b8dc3d5c473f9dec6841172369ab6632ccab9c23f2e833d29fb`).
- **Build run 49686845481** (commit `1e1d5a5`): `success`. Engine maths and
  picture tests pass (93 tests); unsigned iOS app builds; IPA artifact
  uploaded; build log has 0 Luma compiler warnings and 1 AppIntents tooling
  notice. Later app-code edits are compiled by the simulator build in the
  landscape runs and by the merge run on `main`.
- **Simulator run 49686845365** (commit `1e1d5a5`): `success`. The three existing
  UI tests pass (main screens, camera denied, photos denied) and export 14
  screenshots (`00-cold-launch` to `12-photos-denied-settings`).
- **Landscape run 49701915355** (commit `77cece8`): `success`.
  `testLandscapeCamera` passes, including both landscape directions, the four
  mode chips, the Pro sliders, and the error-card frame checks; it exports
  `13-landscape-camera.png` and `14-landscape-pro.png`.
- **Sequence of landscape runs:** run 49686891371 on `33aacd0` passed and its
  screenshots exposed the Pro panel overlapping the camera error card. A first
  72-point offset (run 49690780929 on `4c6ca73`) moved the card off the panel
  but into the mode rail. Run 49693000734 on `f802a27` (app code `0848d82`) used
  a compact horizontal card; geometry was clear, but its screenshots showed the
  level indicator and Liquid Glass artifacts behind the card. Run 49695238443 on
  `e36fa83` kept one horizontal card but still showed those artifacts. Run
  49698129268 on `cb087cf` replaced the landscape card glass with a plain dark
  card, which exposed the level indicator behind it. Run 49701915355 on
  `77cece8` hides the grid, level indicator, focus layer and cinema overlay
  until `camera.isRunning`; the level indicator no longer appears behind the
  error card. An earlier dispatch of this fix (49700268619) was cancelled before
  the test step when a newer dispatch replaced it and is not counted.

### Screenshots viewed

- From branch simulator run 49686845365: portrait `01-launch` showed four
  modes, Timer, Settings, Auto/Pro and the camera error card when no camera
  exists; `02-settings` showed the simplified Settings with collapsed advanced
  groups. The same run exported the permission, denied, calibration and gallery
  screenshots (`00` to `12`).
- From branch landscape runs: 49686891371 showed the Auto layout clean and the
  Pro panel overlapping the top of the camera error card; 49690780929 and
  49693000734 showed the error card geometry changes; 49695238443 and
  49698129268 exposed the level indicator and glass artifacts behind the card.
- From final branch landscape run 49701915355: both
  `13-landscape-camera.png` and `14-landscape-pro.png` were viewed. The Auto
  layout is clean. In Pro, the horizontal Pro panel sits at the top, the dark
  error card sits below it with no glass fragments, the Try again button is
  clear of the Auto/Pro switch, and the mode rail sits at the bottom with no
  overlap.
- From merge simulator run 49704938836: `01-launch`, `02-settings`,
  `08-gallery-empty`, `09-camera-denied-card`, `10-camera-denied-empty`,
  `11-photos-denied-card` and `12-photos-denied-settings` were viewed. The
  launch screen shows the four mode chips, the error card and the Auto/Pro
  switch; Settings shows Look, Output, Camera screen and Timer with clear
  values; the permission and denied states each show one clear action. Screens
  `03` to `07` were exported and passed the UI checks but were not viewed again
  from this run.

### Still unverified

- No physical iPhone test: live preview, capture, lens switching, torch, focus
  and zoom, engine develop on real sensor frames, Photos save, and all four
  capture orientations on hardware are not exercised. The simulator has no
  camera, so the camera error card appears in screenshots instead of a preview.
- Gallery with saved photos, photo detail, Develop again, Compare with two
  photos, and Pro controls with a live camera are not viewed in pass 11.
- Landscape screenshots were viewed only in landscape left on the iPhone 17e
  simulator. The UI test also checks the main controls in landscape right, but
  that direction has no saved screenshot. Compact-width iPhones, iPad layouts,
  Dynamic Island safe areas and larger Dynamic Type sizes are not viewed.
- VoiceOver, Dynamic Type size sweep and pixel-level contrast measurement were
  not run.
- Hardware measurement items in `docs/ROADMAP.md` remain open.

---

# Pass 10 record (historical)

The sections below describe pass 10, which produced published release v1.0.1.
They are kept as history and do not describe pass 11.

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
  yet" and a sentence pointing to the capture buttons above.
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

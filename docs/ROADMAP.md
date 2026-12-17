# Luma roadmap

Version line: 1.0.x. The latest published release is v1.0.2 (pass 11, commit
`50c1cd5`). CI stays in the repo and publishes only on a tag or a manual run
with `publish = true`.

## Done

- [x] Public repo, Xcode project, single app target, iOS 18 deployment target.
- [x] Liquid Glass shell: tokens, glass surfaces, haptics, accessibility labels.
- [x] Permission pattern: ask from a live screen, show the true status, offer
      Open Settings when denied.
- [x] Capture session: lens discovery by field of view, largest still format,
      Bayer DNG where offered, manual ISO/shutter/focus/Kelvin/EV.
- [x] Own engine v1: decode, align, fuse or mean-stack, tone map, denoise,
      detail, look, 10-bit Display P3 HEIF.
- [x] Gallery with EXIF, re-develop from kept RAW, share, delete.
- [x] Compare screen: split slider and three measurements on equal pixels.
- [x] Honest capability list, read from AVFoundation at runtime.
- [x] CI workflow, unsigned IPA, release only on demand; zero Luma compiler
      warnings under complete Swift concurrency checking.
- [x] Pre-capture ring buffer, motion sampler with gyro blur rejection, low-light
      modes, own Bayer demosaic with DNG colour matrix, dark and flat-field
      calibration, per-lens tuning table, region tone curves, tiled merge with
      memory ceiling, thermal/battery aware frame counts, cinema overlays,
      best-shot picker, intervalometer and timelapse, A/B tuning log, Night
      Portrait face mask, tile peak for 6-7 frame mean.
- [x] Frame alignment bench and rewritten aligner (shift, rotation, 48 MP),
      gyro reference rule, ImageIO HEIF save round-trip (orientation 1 and 6,
      EXIF ISO, exposure 1/60 s, focal length 6.86 mm, lens model, date,
      userComment `Luma engine - Photo`).
- [x] Pass 6 (code run 49127458089, commit `e9c3750`, 0 Luma warnings): engine
      quality tuning from synthetic charts and real-photo simulation; chart
      checks in the GitHub log. Specular highlights stay neutral instead of
      tinting magenta; Detail default 100 keeps edge detail; low-light shadow
      chroma noise is down from 12.7 to 6.8. No phone used.
      `docs/MEASUREMENTS.md` holds passes 3 to 6 numbers.
- [x] Pass 7 (code run 49132623630, commit `b469804`): night stack exposure
      ladder + bracket + aligned mean; Light Trails 7-frame lighten stack;
      long-exposure preflight posts; thermal-aware ladder trims; HDR disabled
      and labelled why; dark frame bias subtraction; HDR merge path kept and
      disabled in UI. `swift test` ran on the runner, and `docs/MEASUREMENTS.md`
      keeps all results.
- [x] Pass 8 (build run 49206209123, commit `bfb92fe`): README and decisions
      brought in line with the code, BUGS.md fix pass 1, the Settings feature
      switch for the measurement harness (off by default), and the Night stack
      toggle. Engine notes and audit trail kept in docs.
- [x] Pass 9 (code run 49504261250, commit `3f2c5a7`; follow-ups in `3b3d0e4`
      and `2760546`): all four interface
      orientations through capture record -> engine single rotation with
      straightening -> upright RGB10 pixels -> HEIF orientation 1; 16/16
      orientation cases pass. Complete concurrency checking on the whole app
      target: 42 Luma warnings before, 0 after, no `@unchecked` and no
      `nonisolated(unsafe)`. Engine output path is RGB10 Display P3 and its
      10-bit HEIF round-trip keeps 10 bits per component, Display P3, and the
      grey steps and values within bound.
- [x] Next photo item in pass 9: inspect detail in Gallery. Zoomed photos now
      pan by drag inside the card (clamped to `80 * (scale - 1)` points) and reset on
      double tap or zoom out, so corners can be checked at full resolution.
      Compiled clean; still not viewed on a simulator or phone (the simulator
      library has no saved Luma photo).
- [x] Pass 10 (simulator runs 49566235991, 49575616682 and 49590149019; final
      build run 49580860648 on `52586ea` with 0 Luma warnings): CI simulator job
      boots iPhone 17e (iOS 26.5), installs and launches Luma, reaches screens
      by accessibility identifiers and labels, saves 14 screenshots and fails on
      a crash, missing screen, clipped or non-hittable element. Three UI tests
      pass (main screens, camera denied, photos denied) and prove each
      permission, empty and no-calibration state shows a way forward. Pass 10
      fixed contrast (dark text on orange primary buttons, legible selected
      segment), honest disabled HDR/Night toggles, ask-aware permission rows,
      a single-action camera-denied screen, and removed the hard cut at the
      mode rail. Audit fixes in `c588278` and `52586ea`: permissions refresh on
      return from Settings and the camera restarts when allowed; the permission
      card is modal with a dim scrim; the grid overlay is gated on camera
      access; 44-point hit areas wrap the small chrome controls. Simulator run
      49590149019 on `712dc84` passed all three tests and all 14 screenshots
      were viewed again: the scrim, hit-area layout and gated grid look right;
      the return from Settings and blocked background taps still have no test.
      `docs/MEASUREMENTS.md` holds passes 1 to 10.
- [x] Pass 11 (merged to `main` in commit `1652730`; released as v1.0.2 in
      build run 49958159292):
      public-friendly camera and landscape layout. The main rail now
      shows four modes (Photo, Night, Night Portrait, Long Exposure); Astro and
      Bright Night stay in the engine and tests. Format moved to Settings and
      the cinema overlay moved to the Pro panel; the top bar keeps Flash, Torch,
      Timer, Histogram and Settings. Settings puts everyday controls first and
      collapses the photo-engine and device-limit groups. Landscape has its own
      layout: top bar at the top, horizontal Pro panel below it, Gallery
      bottom-left, Auto/Pro switch and shutter bottom-right, and mode rail, lens
      rail and preflight strip in the bottom centre. The landscape camera error
      card is one compact horizontal dark card in Auto and Pro: centered in Auto
      and shifted into the gap between the Pro panel and the mode rail in Pro.
      The grid, level indicator, focus layer and cinema overlay stay hidden until
      the camera is running. Capture fixes include guard checks and rollback when a camera input or
      lens cannot be assigned, a re-entrancy guard on `start()`, a toast when a
      lens cannot be selected, torch state cleanup on lens change and
      backgrounding, orientation updates after rotation and on return from
      Settings, a balanced fallback frame for a reduced Bright Night budget,
      safe reference-index clamping on RAW reload, thumbnail decoding with
      ImageIO, cleanup of temporary capture folders (including losing best-shot
      candidates and cancelled timelapse frames), data-based metric decoding,
      removal of the hidden legacy HDR/Night settings, taller permission card
      fitting and clearer Compare, Gallery, Intervalometer and copy states. The
      landscape UI test covers both landscape directions. CI evidence and the
      screenshot review are recorded in `docs/COMPILE-AUDIT.md`.
- [ ] Colour-gradient demosaic improvement: tried in pass 9, rejected by the
      bench (evaluated variant passed guards but worsened edge fringing
      from 3.107% to 3.255%), reverted in `ae9aebb`. Only retry with a design
      that lowers fringing without losing chart accuracy.

## Next

Pass 11 could not start the first five items without the owner's iPhone or real
photos; they stay open.

- [ ] First measured run on the owner's iPhone with the harness on: engine time
      per stage, peak memory, thermal drift, dropped frames, and whether the
      straightened photo is level. Include one Bright Night bracket to confirm
      the ladder's exposures and EXIF gains reach the engine on hardware, and
      check that preview and saved file agree in all four orientations.
- [ ] Tune the per-lens table from the measured numbers.
- [ ] Decide on dual-camera capture after measuring the thermal cost.
- [ ] Auto keystone from pitch and focal length, after the horizon is seen on a
      real photo.
- [ ] Remaining bench gaps only when real-photo numbers ask: a real DNG and a
      real bracket through the bench; a real 48 MP texture; a >3-frame fuse path
      only if capture ever produces more than three exposures.
- [ ] Swift 6 language mode as a separate pass (complete checking is on, but the
      project still compiles in Swift 5 language mode).
- [x] Publish pass 11 from `main` as release v1.0.2 (build run 49958159292).

## Rules that do not change

- Everything on device. No network, no account, no ads.
- No upscaling, no invented detail, no face changes.
- No claim of a win without a measurement.
- A photo pipeline change keeps the saved file and the preview in agreement.

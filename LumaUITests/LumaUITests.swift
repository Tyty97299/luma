import XCTest

/// Simulator UI proof: launch, reach every screen without a camera, and prove
/// that the permission and empty states each show a way forward.
final class LumaUITests: XCTestCase {
    @MainActor private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Screens reachable with permissions granted

    @MainActor
    func testMainScreens() throws {
        app = XCUIApplication()
        app.launch()

        let settingsButton = app.buttons["Settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 12), "Launch screen did not appear: Settings button missing")
        XCTAssertEqual(app.state, .runningForeground, "App is not in the foreground after launch")

        // Camera is already allowed. Photos may be "Not asked yet" on the simulator;
        // the card still offers Start shooting, so the main screen pass can continue.
        if app.staticTexts["permissions-title"].waitForExistence(timeout: 2) {
            let cameraStatus = app.staticTexts["permission-camera-status"]
            assertOnScreen(cameraStatus, "Card: Camera status")
            XCTAssertEqual(cameraStatus.label, "Allowed", "Camera should be Allowed for the main screen pass")
            assertOnScreen(app.staticTexts["permission-photos-status"], "Card: Photos status")
            let dismiss = app.buttons["permissions-dismiss"]
            assertControl(dismiss, "Card: Start shooting button")
            XCTAssertEqual(dismiss.label, "Start shooting", "Primary button should let a camera-allowed user continue")
            dismiss.tap()
            let gone = NSPredicate(format: "exists == false")
            expectation(for: gone, evaluatedWith: app.staticTexts["permissions-title"])
            waitForExpectations(timeout: 8)
        }

        assertControl(settingsButton, "Launch: Settings button")
        XCTAssertFalse(app.staticTexts["permissions-title"].exists, "Permission card still covers the camera screen")

        // Pro opens the compact manual panel; Auto closes it again.
        let proMode = app.buttons["Pro"]
        assertControl(proMode, "Launch: Pro mode button")
        proMode.tap()
        let resetAll = app.buttons["Reset all controls to auto"]
        assertControl(resetAll, "Camera: Pro reset button")
        let autoMode = app.buttons["Auto"]
        assertControl(autoMode, "Camera: Auto mode button")
        autoMode.tap()
        let proPanelGone = NSPredicate(format: "exists == false")
        expectation(for: proPanelGone, evaluatedWith: resetAll)
        waitForExpectations(timeout: 5)
        takeScreenshot("01-launch")

        let galleryButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gallery,'")).firstMatch
        assertControl(galleryButton, "Launch: Gallery button")
        assertControl(app.buttons["Take photo"], "Launch: Take photo button")

        // Settings
        settingsButton.tap()
        assertOnScreen(app.staticTexts["Look"], "Settings screen")
        let settingsDone = activeDoneButton()
        assertControl(settingsDone, "Settings: Done")
        takeScreenshot("02-settings")

        // Calibration, reached from Settings
        let openCalibration = app.buttons["Open calibration"]
        reveal(openCalibration)
        assertControl(openCalibration, "Settings: Open calibration button")
        takeScreenshot("03-settings-calibration")

        openCalibration.tap()
        assertOnScreen(app.staticTexts["Why this helps"], "Calibration screen")
        let calibrationDone = activeDoneButton()
        assertControl(calibrationDone, "Calibration: Done")
        takeScreenshot("04-calibration")

        let noCalibration = app.staticTexts["calibration-empty-title"]
        reveal(noCalibration)
        assertOnScreen(noCalibration, "Calibration: empty state")
        XCTAssertEqual(noCalibration.label, "No calibration files yet", "Calibration empty title mismatch")
        XCTAssertTrue(app.buttons["Capture dark frames"].exists, "Calibration: no way to capture dark frames")
        XCTAssertTrue(app.buttons["Capture flat field"].exists, "Calibration: no way to capture a flat field")
        takeScreenshot("05-calibration-empty")

        calibrationDone.tap()
        XCTAssertTrue(openCalibration.waitForExistence(timeout: 8), "Did not return to Settings from Calibration")

        // Permissions panel in Settings shows both live statuses
        let permissionNote = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'A denied permission cannot ask again'")).firstMatch
        reveal(permissionNote)
        assertOnScreen(permissionNote, "Settings: Permissions panel")
        takeScreenshot("03b-settings-permissions")

        // Compare empty state
        let openCompare = app.buttons["Open Compare"]
        reveal(openCompare)
        assertControl(openCompare, "Settings: Open Compare button")
        openCompare.tap()
        assertOnScreen(app.staticTexts["How to read this"], "Compare screen")
        let compareDone = activeDoneButton()
        assertControl(compareDone, "Compare: Done")
        assertControl(app.buttons["Choose a photo"], "Compare: Choose a photo")
        takeScreenshot("06-compare")

        let waiting = app.staticTexts["Waiting for two photos"]
        reveal(waiting)
        assertOnScreen(waiting, "Compare: empty state")
        XCTAssertEqual(app.staticTexts["compare-empty-message"].exists, true, "Compare: empty Luma picker message missing")
        let noSaved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'No saved results yet'")).firstMatch
        reveal(noSaved)
        XCTAssertTrue(noSaved.exists, "Compare: tuning log empty message missing")
        takeScreenshot("07-compare-empty")

        compareDone.tap()
        XCTAssertTrue(openCompare.waitForExistence(timeout: 8), "Did not return to Settings from Compare")
        let done = activeDoneButton()
        assertControl(done, "Settings: Done after Compare")
        done.tap()

        // Gallery empty state
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8), "Did not return to camera from Settings")
        let gallery = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gallery,'")).firstMatch
        assertControl(gallery, "Camera: Gallery button")
        gallery.tap()
        let noPhotos = app.staticTexts["No photos yet"]
        assertOnScreen(noPhotos, "Gallery screen")
        let galleryDone = activeDoneButton()
        assertControl(galleryDone, "Gallery: Done")
        assertOnScreen(noPhotos, "Gallery: empty state")
        let takePhoto = app.buttons["gallery-empty-action"]
        assertControl(takePhoto, "Gallery: Take a photo button")
        XCTAssertEqual(takePhoto.label, "Take a photo", "Gallery empty state button label mismatch")
        takeScreenshot("08-gallery-empty")

        takePhoto.tap()
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8), "Gallery empty action did not return to the camera screen")
        XCTAssertEqual(app.state, .runningForeground, "App left the foreground during the main screen pass")
    }

    // MARK: - Permission states

    /// Run with camera reset to "not asked" and photos allowed; the test denies camera.
    @MainActor
    func testCameraDenied() throws {
        app = XCUIApplication()
        app.launch()

        if !app.staticTexts["permissions-title"].waitForExistence(timeout: 2) {
            // RootView is waiting on the system camera prompt: deny it.
            XCTAssertTrue(tapSystemAlertButton(.deny, timeout: 10),
                          "Camera permission alert did not appear, so camera could not be denied")
        }
        let title = app.staticTexts["permissions-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Camera-denied permission card did not appear")
        XCTAssertEqual(app.state, .runningForeground)

        let cameraStatus = app.staticTexts["permission-camera-status"]
        let cameraAction = app.buttons["permission-camera-action"]
        let dismiss = app.buttons["permissions-dismiss"]
        assertOnScreen(cameraStatus, "Card: Camera status")
        XCTAssertEqual(cameraStatus.label, "Denied", "Camera status is not Denied")
        assertControl(cameraAction, "Card: Camera Settings button")
        XCTAssertEqual(cameraAction.label, "Settings", "Camera row does not offer Open Settings")
        assertControl(dismiss, "Card: Not now button")
        XCTAssertEqual(dismiss.label, "Not now", "Dismiss button should be Not now when camera is off")
        takeScreenshot("09-camera-denied-card")

        dismiss.tap()
        let emptyTitle = app.staticTexts["Camera access is off"]
        XCTAssertTrue(emptyTitle.waitForExistence(timeout: 8), "Camera-denied empty state did not appear after Not now")
        assertOnScreen(emptyTitle, "Camera-denied: title")
        let openSettings = app.buttons["Open Settings"]
        assertControl(openSettings, "Camera-denied: Open Settings button")
        let message = app.staticTexts["Allow Camera for Luma in iPhone Settings."]
        assertOnScreen(message, "Camera-denied: way forward text")
        takeScreenshot("10-camera-denied-empty")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Run with camera allowed and photos reset to "not asked"; the test denies photos.
    @MainActor
    func testPhotosDenied() throws {
        app = XCUIApplication()
        app.launch()

        if !app.staticTexts["permissions-title"].waitForExistence(timeout: 3) {
            // If the camera prompt is up, allow it so the card can appear.
            _ = tapSystemAlertButton(.allow, timeout: 6)
        }
        let title = app.staticTexts["permissions-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Photos permission card did not appear on launch")
        XCTAssertEqual(app.state, .runningForeground)

        let cameraStatus = app.staticTexts["permission-camera-status"]
        let photosStatus = app.staticTexts["permission-photos-status"]
        assertOnScreen(photosStatus, "Card: Photos status")
        assertOnScreen(cameraStatus, "Card: Camera status")
        XCTAssertEqual(cameraStatus.label, "Allowed", "Camera status should be Allowed")

        if photosStatus.label == "Not asked yet" {
            let allow = app.buttons["permission-photos-action"]
            assertControl(allow, "Card: Photos Allow button")
            XCTAssertEqual(allow.label, "Allow", "Photos row should offer Allow when not asked")
            allow.tap()
            XCTAssertTrue(tapSystemAlertButton(.deny, timeout: 10),
                          "Photos permission alert did not appear, so photos could not be denied")
            let denied = NSPredicate(format: "label == 'Denied'")
            expectation(for: denied, evaluatedWith: photosStatus)
            waitForExpectations(timeout: 10)
        }
        XCTAssertEqual(photosStatus.label, "Denied", "Photos status is not Denied")

        let photosAction = app.buttons["permission-photos-action"]
        assertControl(photosAction, "Card: Photos Settings button")
        XCTAssertEqual(photosAction.label, "Settings", "Photos row does not offer Open Settings")
        let dismiss = app.buttons["permissions-dismiss"]
        assertControl(dismiss, "Card: Start shooting button")
        XCTAssertEqual(dismiss.label, "Start shooting", "Primary button should let a camera-allowed user continue")
        takeScreenshot("11-photos-denied-card")

        dismiss.tap()
        let settingsButton = app.buttons["Settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8), "Camera screen did not appear after Start shooting")
        settingsButton.tap()
        assertOnScreen(app.staticTexts["Look"], "Settings screen")
        let settingsDone = activeDoneButton()
        assertControl(settingsDone, "Settings: Done")

        let permissionNote = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'A denied permission cannot ask again'")).firstMatch
        reveal(permissionNote)
        assertOnScreen(permissionNote, "Settings: Permissions panel")
        let denied = app.staticTexts["Denied"]
        assertOnScreen(denied, "Settings: Photos denied status")
        let openSettingsButtons = app.buttons.matching(identifier: "Open Settings")
        XCTAssertGreaterThan(openSettingsButtons.count, 0, "Settings: no Open Settings button in Permissions panel")
        takeScreenshot("12-photos-denied-settings")
        settingsDone.tap()
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - Landscape

    /// Rotate to landscape and prove the auto and Pro layouts keep every main
    /// control on screen, hittable and clear of the shutter.
    @MainActor
    func testLandscapeCamera() throws {
        app = XCUIApplication()
        app.launch()

        let settingsButton = app.buttons["Settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 12), "Launch screen did not appear: Settings button missing")
        if app.staticTexts["permissions-title"].waitForExistence(timeout: 2) {
            let dismiss = app.buttons["permissions-dismiss"]
            if dismiss.exists { dismiss.tap() }
            let gone = NSPredicate(format: "exists == false")
            expectation(for: gone, evaluatedWith: app.staticTexts["permissions-title"])
            waitForExpectations(timeout: 8)
        }

        XCUIDevice.shared.orientation = .landscapeLeft
        var rotated = false
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let frame = app.windows.firstMatch.frame
            if frame.width > frame.height {
                rotated = true
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(rotated, "App window did not rotate to landscape")
        Thread.sleep(forTimeInterval: 1.0)

        assertControl(settingsButton, "Landscape: Settings button")
        assertControl(app.buttons["Take photo"], "Landscape: Take photo button")
        let gallery = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gallery,'")).firstMatch
        assertControl(gallery, "Landscape: Gallery button")
        let timer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Timer'")).firstMatch
        assertControl(timer, "Landscape: Timer button")
        for id in ["mode-photo", "mode-night", "mode-nightPortrait", "mode-longExposure"] {
            assertControl(app.buttons[id], "Landscape: \(id) chip")
        }
        takeScreenshot("13-landscape-camera")

        let proMode = app.buttons["Pro"]
        assertControl(proMode, "Landscape: Pro mode button")
        proMode.tap()
        let resetAll = app.buttons["Reset all controls to auto"]
        assertControl(resetAll, "Landscape: Pro reset button")
        let exposureSlider = app.sliders["Exposure"]
        let focusSlider = app.sliders["Focus"]
        assertControl(exposureSlider, "Landscape: Exposure slider")
        assertControl(focusSlider, "Landscape: Focus slider")
        assertControl(app.buttons["Take photo"], "Landscape Pro: Take photo button")
        assertControl(gallery, "Landscape Pro: Gallery button")
        let errorTitle = app.staticTexts["camera-error-title"]
        let retry = app.buttons["camera-retry"]
        if errorTitle.waitForExistence(timeout: 3) {
            assertControl(retry, "Landscape Pro: Try again button")
            let panelBottom = max(exposureSlider.frame.maxY, focusSlider.frame.maxY)
            let railTop = app.buttons["mode-photo"].frame.minY
            XCTAssertGreaterThanOrEqual(errorTitle.frame.minY, panelBottom,
                                        "Landscape Pro: error card touches the Pro panel")
            XCTAssertLessThanOrEqual(retry.frame.maxY, railTop,
                                     "Landscape Pro: Try again button overlaps the mode rail")
        }
        takeScreenshot("14-landscape-pro")

        let autoMode = app.buttons["Auto"]
        assertControl(autoMode, "Landscape: Auto mode button")
        autoMode.tap()
        let proPanelGone = NSPredicate(format: "exists == false")
        expectation(for: proPanelGone, evaluatedWith: resetAll)
        waitForExpectations(timeout: 5)

        XCUIDevice.shared.orientation = .landscapeRight
        let rightDeadline = Date().addingTimeInterval(8)
        var rotatedRight = false
        while Date() < rightDeadline {
            let frame = app.windows.firstMatch.frame
            if frame.width > frame.height {
                rotatedRight = true
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(rotatedRight, "App window did not stay landscape in the other direction")
        Thread.sleep(forTimeInterval: 0.8)
        assertControl(settingsButton, "Landscape right: Settings button")
        assertControl(app.buttons["Take photo"], "Landscape right: Take photo button")
        assertControl(app.buttons["mode-photo"], "Landscape right: photo chip")

        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.6)
    }

    // MARK: - Helpers

    @MainActor
    private func takeScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A sheet shown over another sheet leaves the lower Done button in the
    /// tree. Return the top-most Done button that can receive touches.
    @MainActor
    private func activeDoneButton() -> XCUIElement {
        let buttons = app.buttons.matching(NSPredicate(format: "label == 'Done'"))
        let count = buttons.count
        var fallback: XCUIElement?
        if count > 0 {
            for index in stride(from: count - 1, through: 0, by: -1) {
                let button = buttons.element(boundBy: index)
                if button.exists {
                    if button.isHittable { return button }
                    if fallback == nil { fallback = button }
                }
            }
        }
        return fallback ?? buttons.firstMatch
    }

    @MainActor
    private func windowFrame() -> CGRect {
        return app.windows.firstMatch.frame
    }

    @MainActor
    private func isInsideWindow(_ frame: CGRect) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        return windowFrame().insetBy(dx: -2, dy: -2).contains(frame)
    }

    @MainActor
    private func assertOnScreen(_ element: XCUIElement, _ name: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        if !element.waitForExistence(timeout: 8) {
            print("LumaUITests: \(name) did not appear. App tree:\n\(app.debugDescription)")
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "debug-missing-screen"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("\(name) did not appear", file: file, line: line)
            return
        }
        XCTAssertTrue(isInsideWindow(element.frame),
                      "\(name) is clipped or off screen: frame \(element.frame), window \(windowFrame())",
                      file: file, line: line)
    }

    @MainActor
    private func assertControl(_ element: XCUIElement, _ name: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        assertOnScreen(element, name, file: file, line: line)
        XCTAssertTrue(element.isHittable, "\(name) is not hittable (covered or off screen)", file: file, line: line)
    }

    /// Swipe up inside the active sheet until the element is inside the window.
    @MainActor
    private func reveal(_ element: XCUIElement, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes {
            if element.exists && isInsideWindow(element.frame) { return }
            app.swipeUp()
        }
    }

    private enum SystemAlertChoice {
        case allow
        case deny
    }

    @MainActor
    private func matchesAlertChoice(_ label: String, choice: SystemAlertChoice) -> Bool {
        let lower = label.lowercased()
        switch choice {
        case .allow:
            if lower.contains("don’t") || lower.contains("don't") || lower.contains("not now") { return false }
            return lower.contains("allow") || lower.contains("full access") || lower == "ok"
        case .deny:
            return lower.contains("don't allow") || lower.contains("don’t allow") || lower.contains("not now") || lower == "deny"
        }
    }

    /// Tap Allow or Don't Allow on a system permission alert, waiting for it to appear.
    /// Only SpringBoard buttons and alert/sheet buttons of this app are eligible, so the
    /// permission card behind the alert can never be tapped by mistake.
    @MainActor
    private func tapSystemAlertButton(_ choice: SystemAlertChoice, timeout: TimeInterval) -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let labels = choice == .allow
            ? ["Allow Full Access", "Full Access", "Allow Access to All Photos", "Allow", "OK"]
            : ["Don't Allow", "Don’t Allow", "Not Now", "Deny"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for label in labels {
                let button = springboard.buttons[label]
                if button.exists && button.isHittable {
                    button.tap()
                    return true
                }
            }
            let containers = [springboard.alerts.firstMatch, app.alerts.firstMatch, app.sheets.firstMatch]
            for container in containers where container.exists {
                let buttons = container.buttons
                let count = min(buttons.count, 8)
                for index in 0..<count {
                    let button = buttons.element(boundBy: index)
                    if button.exists && button.isHittable && matchesAlertChoice(button.label, choice: choice) {
                        button.tap()
                        return true
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        print("LumaUITests: no \(choice) system alert button found after \(timeout)s")
        print("LumaUITests app tree:\n\(app.debugDescription)")
        print("LumaUITests springboard tree:\n\(springboard.debugDescription)")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "debug-alert-\(choice == .allow ? "allow" : "deny")"
        attachment.lifetime = .keepAlways
        add(attachment)
        return false
    }
}

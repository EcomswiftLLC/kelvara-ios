import XCTest

/// The scripted tour behind `.github/workflows/walkthrough.yml`: a first launch, the welcome screen, the consent and
/// tracking messages, the sample photos, the editor, the export sheet, every tool, Settings, Report an ad, the licenses
/// and the largest text size. The workflow records the screen while this runs and keeps every screenshot.
///
/// It starts the app the way a reviewer does, with no test flags, so it also works against a Release build. Steps do not
/// stop the tour when a control cannot be found: they write a line to the step log (an attachment) and go on, so one
/// change in a screen never loses the rest of the recording. Only the first launch, the sample import and the editor are
/// required.
class WalkthroughBase: KVUITestCase {
    override class var defaultTestSuite: XCTestSuite {
        if self == WalkthroughBase.self { return XCTestSuite(name: "WalkthroughBase (base)") }
        return super.defaultTestSuite
    }

    private var steps: [String] = []
    private var startedAt = Date()
    private var anything: XCUIElementQuery { app.descendants(matching: .any) }

    // MARK: Step log and soft helpers

    private func log(_ text: String) {
        let seconds = Int(Date().timeIntervalSince(startedAt))
        let line = String(format: "[%02d:%02d] ", seconds / 60, seconds % 60) + text
        steps.append(line)
        print("WALKTHROUGH " + line)
    }

    /// One screenshot, one line in the step log.
    private func walk(_ name: String) {
        shot(name)
        log("screenshot \(name)")
    }

    private func onScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return !frame.isEmpty && app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    /// A control can appear twice in the tree (a toolbar button and its wrapper): take the one that can be tapped.
    private func element(_ id: String) -> XCUIElement {
        let matches = anything.matching(identifier: id)
        let count = matches.count
        if count > 1 {
            for index in 0..<min(count, 6) {
                let match = matches.element(boundBy: index)
                if onScreen(match) && match.isHittable { return match }
            }
        }
        return matches.firstMatch
    }

    /// Scrolls until the element can be tapped, then taps it. Returns false (and logs) instead of failing the test.
    @discardableResult
    private func press(_ find: @autoclosure () -> XCUIElement, _ what: String, timeout: TimeInterval = 30) -> Bool {
        let started = Date()
        var swipes = 0
        var blocked = 0
        while Date().timeIntervalSince(started) < timeout {
            let target = find()
            let window = app.windows.firstMatch.frame
            if onScreen(target) {
                if target.isHittable {
                    if UIDevice.current.userInterfaceIdiom == .phone, target.frame.maxY > window.maxY - 70, swipes < 4 {
                        app.swipeUp(velocity: .slow)
                        swipes += 1
                        pause(0.5)
                        continue
                    }
                    if target.isEnabled {
                        target.tap()
                        pause(0.8)
                        return true
                    }
                } else {
                    blocked += 1
                    if blocked % 4 == 0 {
                        if target.frame.midY > window.midY { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
                    }
                }
            } else if target.exists && !target.frame.isEmpty {
                if swipes < 30 {
                    if target.frame.midY < window.minY { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
                    swipes += 1
                }
            } else if Date().timeIntervalSince(started) > 4 && swipes < 30 {
                app.swipeUp(velocity: .slow)
                swipes += 1
            }
            handleSystemAlerts()
            pause(0.5)
        }
        log("COULD NOT TAP \(what)")
        return false
    }

    @discardableResult
    private func press(id: String, timeout: TimeInterval = 30) -> Bool {
        press(element(id), id, timeout: timeout)
    }

    private func appears(_ target: XCUIElement, _ what: String, timeout: TimeInterval = 30) -> Bool {
        let found = wait(target, timeout)
        if !found { log("DID NOT APPEAR \(what)") }
        return found
    }

    // MARK: Launch

    private func launchApp(extra: [String] = []) {
        app = XCUIApplication()
        // No test flags: the app starts as it does for a person who has just installed it.
        app.launchArguments = extra
        XCUIDevice.shared.orientation = orientation
        app.launch()
        XCUIDevice.shared.orientation = orientation
        waitForOrientation()
    }

    /// Shows Google's consent form (only where the region needs one) and Apple's tracking prompt, as a first-time user
    /// sees them, and answers them so the banner may load. What appeared is written to the step log.
    private func answerConsentAndTracking() {
        var seen: [String] = []
        let deadline = Date().addingTimeInterval(75)
        var quiet = 0
        while Date() < deadline {
            var acted = false
            let alert = springboard.alerts.firstMatch
            if alert.exists {
                seen.append("system prompt: \(alert.label)")
                walk("system-prompt-\(seen.count)")
                for label in ["Allow", "Allow Full Access", "OK", "Ask App Not to Track"] where alert.buttons[label].exists {
                    alert.buttons[label].tap()
                    seen.append("answered: \(label)")
                    acted = true
                    break
                }
                pause(1.5)
            } else {
                for label in ["Continue", "Consent", "Do not consent", "Manage options"] where app.buttons[label].firstMatch.exists {
                    seen.append("button: \(label)")
                    walk("consent-\(label.replacingOccurrences(of: " ", with: "-"))")
                    app.buttons[label].firstMatch.tap()
                    acted = true
                    pause(1.5)
                    break
                }
            }
            let ready = app.buttons["library.samples"].exists && app.buttons["library.samples"].isHittable
                && !springboard.alerts.firstMatch.exists && app.webViews.count == 0
            quiet = (ready && !acted) ? quiet + 1 : 0
            if quiet >= 6 { break }
            pause(0.5)
        }
        if seen.isEmpty {
            log("No Google consent form and no tracking prompt appeared on this simulator.")
        } else {
            log("Consent and tracking messages: \(seen.joined(separator: "; "))")
        }
    }

    // MARK: Navigation

    private func openTools() -> Bool {
        let tab = app.tabBars.buttons["Tools"]
        if tab.exists {
            tab.tap()
        } else {
            let row = app.staticTexts.matching(identifier: "sidebar.tools").firstMatch
            if !row.exists || !row.isHittable {
                for name in ["Show Sidebar", "ToggleSidebar"] where app.buttons[name].exists {
                    app.buttons[name].tap()
                    pause(1)
                    break
                }
            }
            guard appears(row, "the All tools row in the sidebar", timeout: 10) else { return false }
            row.tap()
            if !wait(element("tools.enhance"), 6) { pause(1); row.tap() }
        }
        return appears(element("tools.enhance"), "the Tools screen", timeout: 10)
    }

    /// Back to the Tools screen from a tool. The text and sticker editor (also used by Remove background) has its own
    /// close button and asks before it throws edits away.
    private func closeTool() {
        let close = element("tool.close")
        if close.exists && close.isHittable {
            close.tap()
        } else {
            let designClose = element("design.close")
            if designClose.exists && designClose.isHittable {
                designClose.tap()
            } else {
                press(id: "tool.close", timeout: 10)
            }
        }
        pause(1)
        for label in ["Discard changes", "Close without saving", "Discard"] {
            let confirm = app.buttons[label].firstMatch
            if confirm.exists && confirm.isHittable { confirm.tap(); pause(1); break }
        }
        let row = anything.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.'")).firstMatch
        if !appears(row, "the Tools screen after closing a tool", timeout: 10) {
            // One more try: a sheet may still have been leaving.
            if element("design.close").exists { element("design.close").tap(); pause(1) }
            if app.buttons["Discard changes"].exists { app.buttons["Discard changes"].tap(); pause(1) }
        }
    }

    private func openLibrary() {
        let tab = app.tabBars.buttons["Library"]
        if tab.exists {
            tab.tap()
            pause(1)
        } else {
            if app.buttons["Show Sidebar"].exists && !app.staticTexts["Photos"].exists { app.buttons["Show Sidebar"].tap(); pause(1) }
            let row = app.staticTexts["Photos"].firstMatch
            if row.exists { row.tap(); pause(1) }
        }
    }

    private func openSettings() -> Bool {
        let gear = app.buttons["library.settings"]
        if gear.exists && gear.isHittable {
            gear.tap()
        } else {
            if app.buttons["Show Sidebar"].exists && !app.staticTexts["Settings"].exists { app.buttons["Show Sidebar"].tap(); pause(1) }
            let row = visible(app.buttons, "Settings")
            let label = app.staticTexts["Settings"].firstMatch
            if row.exists && row.isHittable { row.tap() } else if label.exists && label.isHittable { label.tap() }
        }
        guard appears(anything["settings.list"], "Settings", timeout: 15) else { return false }
        pause(1.5)
        return true
    }

    private func backOne() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists { back.tap() }
        pause(0.8)
    }

    // MARK: The tour

    func runTour() throws {
        // Only the walkthrough workflow runs the tour (TEST_RUNNER_KV_WALKTHROUGH=1): it needs a fresh install, which the
        // other UI test runs, that share one simulator, no longer have.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KV_WALKTHROUGH"] == "1", "The tour only runs from the Walkthrough workflow")
        startedAt = Date()
        log("Walkthrough on \(isPad ? "iPad" : "iPhone"), \(orientationName), iOS \(UIDevice.current.systemVersion)")

        // 1. First launch: welcome, then consent and tracking.
        launchApp()
        let start = app.buttons["onboarding.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 60), "The welcome screen has no Start editing button")
        walk("welcome")
        start.tap()
        answerConsentAndTracking()

        // 2. The empty library, then the sample photos.
        let samples = app.buttons["library.samples"]
        XCTAssertTrue(samples.waitForExistence(timeout: 30), "The empty library has no sample button")
        walk("library-empty")
        samples.tap()
        let all = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[78] photos")).firstMatch
        _ = appears(all, "the sample photos in the library", timeout: 120)
        pause(3)
        walk("library-with-samples")

        // The banner sits at the end of the library.
        for _ in 0..<5 { app.swipeUp(velocity: .slow); pause(0.6) }
        pause(10)
        walk("library-end-banner")
        for _ in 0..<5 { app.swipeDown(velocity: .slow); pause(0.4) }

        // 3. A sample photo in the editor, and its tools.
        if openPhoto("Autumn lake") {
            walk("editor-sample-photo")
            for name in ["light", "color", "curves", "masks", "detail", "lens", "crop"] {
                tool(name)
                walk("editor-tool-\(name)")
            }
            // 4. The export sheet.
            app.buttons["editor.export"].tap()
            if appears(app.buttons["export.photos"], "the export sheet", timeout: 15) {
                pause(1)
                walk("export-sheet")
                let scroll = app.scrollViews["export.scroll"]
                if scroll.exists {
                    scroll.swipeUp(velocity: .slow)
                    pause(0.8)
                    walk("export-sheet-options")
                    scroll.swipeDown(velocity: .slow)
                    pause(0.5)
                }
                if app.buttons["export.photos"].isHittable {
                    app.buttons["export.photos"].tap()
                    var shownPhotosPrompt = false
                    pause(1)
                    walk("export-saving")
                    for _ in 0..<12 {
                        if springboard.alerts.firstMatch.exists && !shownPhotosPrompt {
                            shownPhotosPrompt = true
                            walk("system-prompt-photos")
                        }
                        handleSystemAlerts()
                        pause(0.5)
                    }
                    pause(3)
                    walk("export-saved")
                }
            }
            closeExportSheet()
            if app.buttons["editor.back"].exists { app.buttons["editor.back"].tap() }
            _ = appears(app.buttons["library.select"], "the library after the editor", timeout: 20)
            pause(2)
        }

        // 5. The RAW sample.
        if #available(iOS 17.0, *) {
            if openPhoto("RAW sample") {
                let badge = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "RAW, ")).firstMatch
                _ = appears(badge, "the RAW badge", timeout: 20)
                walk("raw-editor")
                tool("color")
                walk("raw-color")
                tool("lens")
                walk("raw-lens")
                if app.buttons["editor.back"].exists { app.buttons["editor.back"].tap() }
                _ = appears(app.buttons["library.select"], "the library after the RAW photo", timeout: 20)
            }
        } else {
            log("RAW sample skipped: this simulator has no RAW decoder")
        }

        // 6. Every tool on the Tools screen.
        tourTools(prefix: "")

        // 7. Settings, Report an ad, credits, licenses.
        openLibrary()
        tourSettings(prefix: "")

        // 8. The largest text size.
        launchApp(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        if appears(cell("Autumn lake"), "the library at the largest text size", timeout: 60) {
            pause(2)
            walk("xxxl-library")
            if openPhoto("Autumn lake") {
                walk("xxxl-editor")
                tool("light")
                walk("xxxl-editor-light")
                app.buttons["editor.export"].tap()
                if appears(app.buttons["export.photos"], "the export sheet at the largest text size", timeout: 15) {
                    pause(1)
                    walk("xxxl-export-sheet")
                }
                closeExportSheet()
                if app.buttons["editor.back"].exists { app.buttons["editor.back"].tap() }
                _ = appears(app.buttons["library.select"], "the library after the editor", timeout: 20)
            }
            if openTools() {
                walk("xxxl-tools")
                if press(id: "tools.compress", timeout: 120) {
                    if press(id: "source.samples", timeout: 120) {
                        _ = appears(element("output.photos"), "the compress result at the largest text size", timeout: 120)
                        walk("xxxl-compress")
                    }
                    closeTool()
                }
            }
            openLibrary()
            tourSettings(prefix: "xxxl-")
        }

        log("Tour finished")
        let attachment = XCTAttachment(string: steps.joined(separator: "\n"))
        attachment.name = "walkthrough-steps"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tourTools(prefix: String) {
        guard openTools() else { return }
        pause(1)
        walk("\(prefix)tools-list")
        for _ in 0..<2 { app.swipeUp(velocity: .slow); pause(0.6) }
        walk("\(prefix)tools-list-end")
        for _ in 0..<4 where !onScreen(element("tools.enhance")) { app.swipeDown(velocity: .fast) }

        // Enhance
        if press(id: "tools.enhance") {
            if press(id: "source.samples"), press(app.buttons["Grainy cat"], "the grainy cat sample") {
                if appears(element("enhance.export"), "the Enhance workspace", timeout: 60) {
                    pause(2)
                    walk("\(prefix)tool-enhance")
                    if press(id: "enhance.tool.upscale", timeout: 15) { pause(1); walk("\(prefix)tool-enhance-upscale") }
                }
            }
            closeTool()
        }
        // Cut out
        if press(id: "tools.cutout") {
            if press(id: "source.samples"), press(app.buttons["Man in a fur coat"], "the museum portrait sample") {
                press(id: "design.removeBackground", timeout: 20)
                let notice = element("design.notice")
                let transparent = app.buttons["Transparent"]
                let deadline = Date().addingTimeInterval(60)
                while Date() < deadline && !(notice.exists || transparent.exists) { pause(1) }
                pause(1)
                walk("\(prefix)tool-cut-out")
            }
            closeTool()
        }
        // Design: text and stickers
        if press(id: "tools.design") {
            if press(id: "source.samples"), press(app.buttons["Kingfisher"], "the kingfisher sample") {
                if appears(element("design.export"), "the design editor", timeout: 30) {
                    walk("\(prefix)tool-design")
                    if press(id: "design.addText", timeout: 15) {
                        _ = appears(element("design.textField"), "the text field", timeout: 10)
                        walk("\(prefix)tool-design-text")
                    }
                    if press(id: "design.tool.stickers", timeout: 15) {
                        press(id: "sticker.arrow", timeout: 15)
                        walk("\(prefix)tool-stickers-marks")
                        if press(app.buttons["Nature"], "the Nature sticker group", timeout: 15) {
                            press(id: "sticker.sun", timeout: 15)
                            walk("\(prefix)tool-stickers-nature")
                        }
                    }
                }
            }
            closeTool()
        }
        // Collage
        if press(id: "tools.collage") {
            if press(id: "source.samples"), press(app.buttons["Create collage"], "Create collage", timeout: 60) {
                _ = appears(element("output.library"), "the collage result", timeout: 60)
                pause(1)
                walk("\(prefix)tool-collage")
            }
            closeTool()
        }
        // ID photo
        if press(id: "tools.idPhoto") {
            if press(id: "source.samples") {
                let make = app.buttons["Make print sheet"]
                let single = app.buttons["Make photo"]
                let problem = app.buttons["Try again"]
                let deadline = Date().addingTimeInterval(60)
                while Date() < deadline && !(make.exists || single.exists || problem.exists) {
                    app.swipeUp(velocity: .slow)
                    pause(1)
                }
                walk("\(prefix)tool-id-photo")
            }
            closeTool()
        }
        // Watermark
        if press(id: "tools.watermark") {
            if press(id: "source.samples") {
                let field = app.textFields["Watermark text"]
                if press(field, "the watermark text field", timeout: 20) {
                    field.typeText("Kelvara\n")
                    walk("\(prefix)tool-watermark")
                    if press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add watermark'")).firstMatch, "Add watermark", timeout: 20) {
                        _ = appears(element("output.library"), "the watermark result", timeout: 90)
                        walk("\(prefix)tool-watermark-result")
                    }
                }
            }
            closeTool()
        }
        // Resize, Compress, Convert
        for name in ["resize", "compress", "convert"] {
            if press(id: "tools.\(name)") {
                if press(id: "source.samples") {
                    if name == "convert" { press(app.buttons["Convert to PDF"].firstMatch, "the PDF choice", timeout: 20) }
                    _ = appears(element("output.photos").exists ? element("output.photos") : element("output.share"), "the \(name) result", timeout: 90)
                    pause(1)
                    walk("\(prefix)tool-\(name)")
                }
                closeTool()
            }
        }
        // Photo details
        if press(id: "tools.details") {
            if press(id: "source.library"), press(app.buttons.matching(identifier: "picker.cell").firstMatch, "a library photo") {
                _ = appears(app.buttons["Make a private copy"], "the Photo details screen", timeout: 30)
                pause(1)
                walk("\(prefix)tool-photo-details")
                if press(app.buttons["Make a private copy"], "Make a private copy", timeout: 30) {
                    _ = appears(element("output.library"), "the Photo details result", timeout: 60)
                    walk("\(prefix)tool-photo-details-result")
                }
            }
            closeTool()
        }
    }

    private func tourSettings(prefix: String) {
        guard openSettings() else { return }
        walk("\(prefix)settings")
        let report = app.buttons["settings.reportAd"]
        for _ in 0..<5 where !report.exists || !report.isHittable { app.swipeUp(velocity: .slow); pause(0.5) }
        walk("\(prefix)settings-lower")
        if report.exists && report.isHittable {
            report.tap()
            let copy = app.alerts.buttons["Copy address"]
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline && !copy.exists && app.state == .runningForeground { pause(0.5) }
            pause(0.5)
            walk("\(prefix)report-an-ad")
            if copy.exists { copy.tap() }
            pause(1)
            // If Mail opened (a device with an account), come back to the app.
            if app.state != .runningForeground { app.activate(); pause(2) }
        } else {
            log("Report an ad row not reachable")
        }
        for name in ["Sample photo credits", "Open-source licenses"] {
            let row = app.buttons[name].firstMatch
            for _ in 0..<5 where !row.exists || !row.isHittable { app.swipeUp(velocity: .slow); pause(0.5) }
            if row.exists && row.isHittable {
                row.tap()
                pause(1.2)
                walk("\(prefix)\(name.lowercased().replacingOccurrences(of: " ", with: "-"))")
                backOne()
            } else {
                log("\(name) row not reachable")
            }
        }
        if app.buttons["Done"].exists { app.buttons["Done"].tap(); pause(1) }
    }
}

/// iPhone: portrait.
final class PortraitWalkthroughTests: WalkthroughBase {
    override var orientation: UIDeviceOrientation { .portrait }
    func testWalkthrough() throws { try runTour() }
}

/// iPad: landscape.
final class LandscapeWalkthroughTests: WalkthroughBase {
    override var orientation: UIDeviceOrientation { .landscapeLeft }
    func testWalkthrough() throws { try runTour() }
}

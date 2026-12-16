import XCTest
import UIKit

/// Opens screens rotated to landscape, saves a screenshot and checks that the key controls are on screen and tappable.
/// Each test fails when the window does not end up wider than tall. Run by the iPhone and iPad landscape CI jobs.
final class LandscapeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    private func uprightScreenshot() -> UIImage {
        let source: UIImage = XCUIScreen.main.screenshot().image
        let sourceFormat = UIGraphicsImageRendererFormat()
        sourceFormat.scale = source.scale
        let image: UIImage = UIGraphicsImageRenderer(size: source.size, format: sourceFormat).image { _ in source.draw(at: .zero) }
        guard image.size.height > image.size.width else { return image }
        let size = CGSize(width: image.size.height, height: image.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.rotate(by: -.pi / 2)
            image.draw(at: .zero)
        }
    }

    @discardableResult
    private func check(_ screen: String, settle: TimeInterval = 8, expect: [String] = [],
                       file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-kvScreen", screen, "-kvNoAds", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 30), "No app window for \(screen)", file: file, line: line)
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline, window.frame.width <= window.frame.height {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(settle))
        for id in expect {
            // A toolbar button can appear twice in the tree (the button and its wrapper): one of them must take a tap.
            let matches = app.descendants(matching: .any).matching(identifier: id)
            XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 10), "\(screen): \(id) missing in landscape", file: file, line: line)
            let all = matches.allElementsBoundByIndex
            XCTAssertTrue(all.contains { !$0.frame.isEmpty && $0.isHittable },
                          "\(screen): \(id) not tappable in landscape: \(all.map { "type \($0.elementType.rawValue) \($0.frame)" })",
                          file: file, line: line)
        }
        let shot = XCTAttachment(image: uprightScreenshot())
        shot.name = "landscape-\(screen)"
        shot.lifetime = .keepAlways
        add(shot)
        let frame = window.frame
        XCTAssertGreaterThan(frame.width, frame.height, "\(screen): window is \(Int(frame.width))x\(Int(frame.height)), not landscape", file: file, line: line)
        XCTAssertTrue(app.state == .runningForeground, "\(screen): app left the foreground", file: file, line: line)
        return app
    }

    func testOnboarding() { check("onboarding", expect: ["onboarding.start"]) }
    /// In landscape the library opens a photo: some visible cell is tappable and the editor appears.
    func testLibrary() {
        let app = check("shot-library", settle: 14)
        let cells = app.buttons.matching(identifier: "library.cell").allElementsBoundByIndex
        XCTAssertFalse(cells.isEmpty, "no library cells in landscape")
        guard let cell = cells.first(where: { $0.exists && $0.isHittable }) else {
            XCTFail("no library cell is tappable in landscape")
            return
        }
        cell.tap()
        XCTAssertTrue(app.buttons["editor.export"].waitForExistence(timeout: 20), "the editor did not open from the library in landscape")
    }
    func testEditorLight() { check("shot-editor-light", settle: 14, expect: ["editor.export", "editor.back", "tool.light"]) }
    func testEditorCurves() { check("shot-editor-curves", settle: 12, expect: ["editor.export", "tool.curves"]) }
    func testEditorMasks() { check("shot-editor-masks", settle: 12, expect: ["editor.export", "tool.masks"]) }
    func testEditorRetouch() { check("shot-editor-retouch", settle: 12, expect: ["editor.export", "tool.retouch"]) }
    func testEditorCrop() { check("shot-editor-crop", settle: 12, expect: ["editor.export", "tool.crop"]) }
    func testCompare() { check("shot-compare", settle: 12, expect: ["editor.compare"]) }
    func testExport() { check("shot-export", settle: 10, expect: ["export.photos"]) }
    func testSettings() { check("settings") }
    func testTools() { check("tools", expect: ["tools.enhance"]) }
    func testToolEnhance() { check("tool-enhance", settle: 14, expect: ["enhance.export", "tool.close"]) }
    func testToolDesign() { check("tool-design", settle: 12, expect: ["design.export", "design.close"]) }
    func testToolCompress() { check("tool-compress", settle: 12, expect: ["tool.close"]) }
    func testToolCollage() { check("tool-collage", settle: 12, expect: ["tool.close"]) }
}

/// The real first-run path in portrait: welcome, samples, editor tools, export sheet, back to the library.
final class FirstRunUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testWelcomeSamplesEditorExport() {
        XCUIDevice.shared.orientation = .portrait
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for label in ["Ask App Not to Track", "Don’t Allow", "Don't Allow", "Not Now", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        let app = XCUIApplication()
        app.launchArguments = ["-kvResetData", "YES", "-kvNoAds", "YES"]
        app.launch()

        let start = app.buttons["onboarding.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "Welcome screen has no Start editing button")
        start.tap()

        let samples = app.buttons["library.samples"]
        XCTAssertTrue(samples.waitForExistence(timeout: 20), "Empty library has no sample button")
        XCTAssertTrue(app.buttons["library.choose"].exists, "Empty library has no Choose photos button")
        samples.tap()

        // The header counts what is in the library. Wait for every sample: the grid moves while photos are still
        // being added, and a tap on a moving cell is dropped. The iOS 16 simulator has no RAW decoder, so the RAW
        // sample is left out there and the library holds seven.
        let all = app.staticTexts["8 photos"]
        if #available(iOS 17.0, *) {
            XCTAssertTrue(all.waitForExistence(timeout: 90), "not all samples were imported")
        } else if !all.waitForExistence(timeout: 90) {
            XCTAssertTrue(app.staticTexts["7 photos"].exists, "not all samples were imported")
        }
        let cell = app.buttons.matching(identifier: "library.cell").firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 60), "samples did not import")
        cell.tap()

        let export = app.buttons["editor.export"]
        XCTAssertTrue(export.waitForExistence(timeout: 30), "the editor has no Export button")
        // The tools visible without scrolling on every iPhone in portrait.
        for tool in ["curves", "masks"] {
            let button = app.buttons["tool.\(tool)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "tool \(tool) missing")
            button.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        }
        export.tap()
        XCTAssertTrue(app.buttons["export.photos"].waitForExistence(timeout: 15), "Export sheet has no Save to Photos")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["editor.back"].waitForExistence(timeout: 10))
        app.buttons["editor.back"].tap()
        XCTAssertTrue(cell.waitForExistence(timeout: 15), "back in the library")
    }

    /// Settings has a Report an ad row (Guideline 2.5.18), and tapping it does something: Mail opens, or the app shows
    /// the support address with a Copy address button (a simulator has no Mail app).
    func testSettingsHasReportAnAdRow() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-kvScreen", "settings", "-kvNoAds", "YES"]
        app.launch()

        let row = app.buttons["settings.reportAd"]
        if !row.waitForExistence(timeout: 30) {
            for _ in 0..<4 where !row.exists { app.swipeUp() }
        }
        XCTAssertTrue(row.exists, "Settings has no Report an ad row")
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "the Report an ad row cannot be tapped")
        XCTAssertTrue(row.label.contains("Report an ad"), "the row reads \(row.label)")

        row.tap()
        let copy = app.alerts.buttons["Copy address"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(10)
        var outcome = false
        while Date() < deadline, !outcome {
            outcome = copy.exists || app.state != .runningForeground || springboard.alerts.firstMatch.exists
            if !outcome { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        }
        XCTAssertTrue(outcome, "tapping Report an ad did nothing")
        if copy.exists {
            XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'support@ecomswiftllc.com'")).firstMatch.exists,
                          "the alert does not give the support address")
            copy.tap()
        }
    }
}

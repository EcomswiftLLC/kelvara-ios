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
            let element = app.descendants(matching: .any)[id]
            XCTAssertTrue(element.waitForExistence(timeout: 10), "\(screen): \(id) missing in landscape", file: file, line: line)
            XCTAssertTrue(element.isHittable, "\(screen): \(id) not tappable in landscape", file: file, line: line)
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
}

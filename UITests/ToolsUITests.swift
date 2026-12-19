import XCTest

/// Every tool outside the photo editor, opened from the Tools screen and taken to a finished file.
final class ToolsUITests: KVUITestCase {
    /// The RAW sample opens as a RAW file, with the controls only RAW files have.
    func testRAWSampleShowsTheRAWControls() throws {
        launch()
        XCTAssertTrue(wait(cell("Autumn lake"), 30), "seeded library is empty")
        // The oldest of the seeded photos, so at the end of a grid that only builds what is near the screen.
        let sample = cell("RAW sample")
        for _ in 0..<12 where !sample.exists { app.swipeUp(velocity: .slow) }
        if #unavailable(iOS 17.0), !sample.exists {
            throw XCTSkip("This iOS 16 simulator has no RAW decoder; check RAW on a real device")
        }
        XCTAssertTrue(openPhoto("RAW sample"))
        let badge = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "RAW, ")).firstMatch
        if #unavailable(iOS 17.0), !badge.waitForExistence(timeout: 10) {
            throw XCTSkip("This iOS 16 simulator has no RAW decoder; check RAW on a real device")
        }
        XCTAssertTrue(wait(badge, 20), "the sample did not open as RAW")
        shot("raw-editor")
        func words(_ start: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
        }
        tool("color")
        reveal(words("RAW white balance is set"))
        shot("raw-color")
        tool("detail")
        reveal(words("RAW files use the RAW decoder"))
        shot("raw-detail")
        tool("lens")
        reveal(words("Camera lens profile"))
        shot("raw-lens")
    }

    private var anything: XCUIElementQuery { app.descendants(matching: .any) }

    /// True when the middle of the element is inside the window. Asking XCTest whether something off screen can be
    /// tapped records a failure of its own, so this is asked first.
    private func onScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return !frame.isEmpty && app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Nothing may be wider than the screen: a row that cannot wrap pushes the whole page off both edges.
    private func expectFitsWidth(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch.frame
        let frame = element(id).frame
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX - 1, "\(id) runs off the left edge", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 1, "\(id) runs off the right edge", file: file, line: line)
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

    /// iPhone has a Tools tab; iPad has an "All tools" row in the sidebar.
    private func openTools() {
        let tab = app.tabBars.buttons["Tools"]
        if tab.exists {
            tab.tap()
        } else {
            // The row's icon carries the same identifier as its title; the title is what a finger hits.
            let row = app.staticTexts.matching(identifier: "sidebar.tools").firstMatch
            if !row.exists || !row.isHittable {
                for name in ["Show Sidebar", "ToggleSidebar"] where app.buttons[name].exists {
                    app.buttons[name].tap()
                    pause(1)
                    break
                }
            }
            XCTAssertTrue(wait(row, 10), "the sidebar has no All tools row")
            row.tap()
            // A tap on the sidebar can be lost while the window is still settling: once more.
            if !wait(element("tools.enhance"), 6) { pause(1); row.tap() }
        }
        XCTAssertTrue(wait(element("tools.enhance"), 10), "the Tools screen did not open")
    }

    /// Scrolls until the element is on screen and can be tapped, then taps it.
    @discardableResult
    private func press(_ find: @autoclosure () -> XCUIElement, _ what: String, timeout: TimeInterval = 30,
                       file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let started = Date()
        var swipes = 0
        var blocked = 0
        while Date().timeIntervalSince(started) < timeout {
            let element = find()
            let window = app.windows.firstMatch.frame
            if onScreen(element) {
                if element.isHittable {
                    // On an iPhone with iOS 16 a tap on the strip above the home indicator goes nowhere: bring the element
                    // up first. (A swipe on an iPad would close the popover the element may sit in.)
                    if UIDevice.current.userInterfaceIdiom == .phone, element.frame.maxY > window.maxY - 70, swipes < 4 {
                        app.swipeUp(velocity: .slow)
                        swipes += 1
                        pause(0.5)
                        continue
                    }
                    if element.isEnabled {
                        element.tap()
                        pause(0.8)
                        return true
                    }
                } else {
                    // Under a bar, perhaps: move it towards the middle.
                    blocked += 1
                    if blocked % 4 == 0 {
                        if element.frame.midY > window.midY { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
                    }
                }
            } else if element.exists && !element.frame.isEmpty {
                // Scroll towards it, whichever way it is.
                if swipes < 30 {
                    if element.frame.midY < window.minY { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
                    swipes += 1
                }
            } else if Date().timeIntervalSince(started) > 4 && swipes < 30 {
                // Lazy lists only build what is near the screen.
                app.swipeUp(velocity: .slow)
                swipes += 1
            }
            handleSystemAlerts()
            pause(0.5)
        }
        XCTFail("\(what) cannot be tapped", file: file, line: line)
        return false
    }

    @discardableResult
    private func press(id: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        press(element(id), id, timeout: timeout, file: file, line: line)
    }

    private func open(_ tool: String) {
        launch()
        XCTAssertTrue(wait(cell("Autumn lake"), 30), "seeded library is empty")
        openTools()
        press(id: "tools.\(tool)")
    }

    private func expectDone(_ prefix: String, timeout: TimeInterval = 60, file: StaticString = #filePath, line: UInt = #line) {
        let done = element("output.done")
        XCTAssertTrue(wait(done, timeout), "nothing confirmed the export", file: file, line: line)
        XCTAssertTrue(done.label.contains(prefix), "the confirmation reads \(done.label)", file: file, line: line)
    }

    private func close() {
        press(id: "tool.close")
        let discard = app.buttons["Close without saving"]
        if discard.exists { discard.tap() }
        // Any row will do: the list is lazy, and it may still be scrolled down to where the tool was.
        let row = anything.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.'")).firstMatch
        XCTAssertTrue(wait(row, 10) && !app.buttons["tool.close"].exists, "did not return to the Tools screen")
    }

    func testToolsScreenListsEveryTool() {
        launch()
        openTools()
        shot("tools")
        for tool in ["enhance", "cutout", "design", "collage", "idPhoto", "watermark", "resize", "compress", "convert", "details"] {
            let row = element("tools.\(tool)")
            for _ in 0..<4 where !row.exists { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(row.exists, "\(tool) is not on the Tools screen")
        }
    }

    func testCompressSavesToPhotos() {
        open("compress")
        press(id: "source.samples")
        press(id: "output.photos", timeout: 60)
        expectDone("Saved")
        shot("compress")
        close()
    }

    func testResizeAddsToTheLibrary() {
        open("resize")
        press(id: "source.samples")
        press(id: "output.library", timeout: 60)
        expectDone("Added")
        shot("resize")
        close()
    }

    func testConvertMakesAPDF() {
        open("convert")
        press(id: "source.samples")
        press(app.buttons["Convert to PDF"].firstMatch, "the PDF choice")
        press(id: "output.share", timeout: 60)
        XCTAssertFalse(element("output.photos").exists, "a PDF cannot be saved to Photos")
        shot("convert-share")
    }

    func testWatermark() {
        open("watermark")
        press(id: "source.samples")
        let field = app.textFields["Watermark text"]
        press(field, "the watermark text field")
        field.typeText("Kelvara\n")
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add watermark'")).firstMatch, "Add watermark")
        press(id: "output.library", timeout: 90)
        expectDone("Added")
        shot("watermark")
        close()
    }

    func testCollage() {
        open("collage")
        press(id: "source.samples")
        press(app.buttons["Create collage"], "Create collage", timeout: 60)
        press(id: "output.library", timeout: 60)
        expectDone("Added")
        shot("collage")
        close()
    }

    /// The simulator cannot always lift a subject, so either the print tools or the explanation must show.
    func testIDPhotoRunsOnTheSample() {
        open("idPhoto")
        press(id: "source.samples")
        let make = app.buttons["Make print sheet"]
        let single = app.buttons["Make photo"]
        let problem = app.buttons["Try again"]
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline && !(make.exists || single.exists || problem.exists) {
            app.swipeUp(velocity: .slow)
            pause(1)
        }
        XCTAssertTrue(make.exists || single.exists || problem.exists, "ID photo showed neither a result nor a reason")
        shot("id-photo")
        close()
    }

    func testPhotoDetailsMakesAPrivateCopyOfALibraryPhoto() {
        open("details")
        press(id: "source.library")
        press(app.buttons.matching(identifier: "picker.cell").firstMatch, "a library photo")
        press(app.buttons["Make a private copy"], "Make a private copy", timeout: 60)
        press(id: "output.library", timeout: 60)
        expectDone("Added")
        shot("details")
        close()
    }

    /// Photo details offers a sample like every other tool: the RAW sample, which carries camera details.
    func testPhotoDetailsOpensTheRAWSample() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("The iOS 16 simulator has no RAW decoder, so the RAW sample is not offered") }
        open("details")
        press(id: "source.samples")
        XCTAssertTrue(wait(app.buttons["Choose a different photo"], 60), "the RAW sample did not open in Photo details")
        shot("details-raw-sample")
        close()
    }

    func testEnhanceRepairsASampleAndExports() {
        open("enhance")
        press(id: "source.samples")
        press(app.buttons["Grainy cat"], "the grainy cat sample")
        XCTAssertTrue(wait(element("enhance.export"), 30), "the workspace did not open")
        // Restore is the last tool: in the iPhone's strip it starts off screen.
        let restore = app.buttons["enhance.tool.restore"]
        XCTAssertTrue(wait(restore, 10), "no Restore tool")
        let window = app.windows.firstMatch.frame
        for _ in 0..<4 where restore.frame.maxX > window.maxX {
            let y = restore.frame.midY
            dragScreen(from: CGPoint(x: window.width * 0.85, y: y), to: CGPoint(x: window.width * 0.15, y: y))
        }
        press(restore, "the Restore tool")
        // A SwiftUI Toggle is a switch holding the knob; the knob is what a finger hits.
        let row = app.switches.matching(identifier: "enhance.on").firstMatch
        let knob = row.switches.firstMatch
        press(knob.exists ? knob : row, "the Restore switch")
        pause(2)
        shot("enhance-restore")
        press(id: "enhance.export", timeout: 90)
        press(id: "output.library", timeout: 90)
        expectDone("Added")
        shot("enhance-export")
    }

    /// The bundled upscaling model runs in the app.
    func testEnhanceUpscaleUsesTheModel() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("The models need iOS 17") }
        open("enhance")
        press(id: "source.samples")
        press(app.buttons["Small portrait"], "the small portrait sample")
        press(id: "enhance.tool.upscale")
        press(app.buttons["Upscale 2 times"], "2×")
        pause(2)
        let export = element("enhance.export")
        let deadline = Date().addingTimeInterval(240)
        while Date() < deadline && !(export.exists && export.isEnabled) { pause(2) }
        XCTAssertTrue(export.isEnabled, "upscaling did not finish")
        shot("enhance-upscale")
    }

    func testEnhanceSeveralLibraryPhotos() {
        open("enhance")
        press(id: "source.library")
        let cells = app.buttons.matching(identifier: "picker.cell")
        press(cells.element(boundBy: 0), "the first library photo")
        press(cells.element(boundBy: 1), "the second library photo")
        press(app.buttons["Use 2"], "Use 2")
        XCTAssertTrue(wait(app.staticTexts["Preview of the first photo. Every photo in the batch gets the same enhancements."], 120)
                      || wait(app.buttons["Continue to export"], 30), "the batch screen did not open")
        shot("enhance-batch")
    }

    /// The app's own sticker drawings, placed on a photo and saved.
    func testStickersGoOnAPhoto() {
        open("design")
        press(id: "source.samples")
        press(app.buttons["Kingfisher"], "the kingfisher sample")
        XCTAssertTrue(wait(element("design.export"), 30), "the design editor did not open")
        press(id: "design.tool.stickers")
        press(id: "sticker.arrow")
        shot("stickers-marks")
        press(app.buttons["Nature"], "the Nature group")
        press(id: "sticker.sun")
        shot("stickers-nature")
        press(id: "design.export")
        press(id: "output.library", timeout: 90)
        expectDone("Added")
    }

    func testAddTextToAPhoto() {
        open("design")
        press(id: "source.samples")
        press(app.buttons["Kingfisher"], "the kingfisher sample")
        XCTAssertTrue(wait(element("design.export"), 30), "the design editor did not open")
        press(id: "design.addText")
        XCTAssertTrue(wait(element("design.textField"), 10), "no text field")
        shot("design-text")
        press(id: "design.export")
        press(id: "output.library", timeout: 90)
        expectDone("Added")
        shot("design-export")
    }

    /// The simulator cannot always lift a subject, so either the background choices or the explanation must show.
    func testRemoveBackgroundRunsOnASample() {
        open("cutout")
        press(id: "source.samples")
        press(app.buttons["Man in a fur coat"], "the man in a fur coat sample")
        press(id: "design.removeBackground")
        let notice = element("design.notice")
        let transparent = app.buttons["Transparent"]
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline && !(notice.exists || transparent.exists) { pause(1) }
        XCTAssertTrue(notice.exists || transparent.exists, "Remove background showed neither a result nor a reason")
        shot("cutout")
    }

    /// The tool screens at the largest text size: the Tools list still scrolls to every tool and a tool still finishes.
    func testLargestTextSizeOnTheToolScreens() {
        launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(wait(cell("Autumn lake"), 30), "seeded library is empty")
        openTools()
        shot("a11y-xxxl-tools")
        // Everything is several times taller at this size, so allow for a lot of scrolling.
        press(id: "tools.compress", timeout: 120)
        shot("a11y-xxxl-compress-start")
        press(id: "source.samples", timeout: 120)
        press(id: "output.library", timeout: 180)
        expectDone("Added")
        shot("a11y-xxxl-compress-done")
        expectFitsWidth("output.photos")
        press(id: "tool.close")
        for tool in ["resize", "convert"] {
            press(id: "tools.\(tool)", timeout: 120)
            press(id: "source.samples", timeout: 120)
            XCTAssertTrue(wait(element("output.photos"), 120), "\(tool) showed no result")
            expectFitsWidth("output.photos")
            shot("a11y-xxxl-\(tool)")
            if tool == "resize" {
                let width = app.textFields.firstMatch
                for _ in 0..<12 where !onScreen(width) { app.swipeUp(velocity: .slow) }
                XCTAssertTrue(onScreen(width), "the width field was not found")
                shot("a11y-xxxl-resize-fields")
            }
            press(id: "tool.close")
        }
        // `press` only scrolls down the page, and Enhance is the first row: go back to the top.
        for _ in 0..<20 where !onScreen(element("tools.enhance")) { app.swipeDown(velocity: .fast) }
        press(id: "tools.enhance", timeout: 120)
        press(id: "source.samples", timeout: 120)
        press(app.buttons["Grainy cat"], "the grainy cat sample", timeout: 120)
        XCTAssertTrue(wait(element("enhance.export"), 60), "the workspace did not open")
        shot("a11y-xxxl-enhance")
        expectFitsWidth("enhance.export")
        press(id: "tool.close")
        press(id: "tools.design", timeout: 120)
        press(id: "source.samples", timeout: 120)
        press(app.buttons["Kingfisher"], "the kingfisher sample", timeout: 120)
        XCTAssertTrue(wait(element("design.export"), 60), "the design editor did not open")
        shot("a11y-xxxl-design")
        press(id: "design.export")
        XCTAssertTrue(wait(element("output.photos"), 120), "the design export showed no result")
        shot("a11y-xxxl-design-export")
    }

    /// Apple's accessibility audit on the new screens. The findings are written to the test log.
    func testToolScreensAccessibilityAudit() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("The accessibility audit needs iOS 17") }
        launch()
        XCTAssertTrue(wait(cell("Autumn lake"), 30), "seeded library is empty")
        openTools()
        var report: [String] = []
        func audit(_ screen: String) {
            do {
                try app.performAccessibilityAudit(for: .all) { issue in
                    let element = issue.element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier) \($0.frame)" } ?? "-"
                    report.append("\(screen): \(issue.compactDescription) | \(element)")
                    return true
                }
            } catch {
                report.append("\(screen): audit error \(error)")
            }
        }
        audit("tools")
        // From the top of the list downwards: on a small iPhone the rows above the screen are out of reach.
        press(id: "tools.enhance")
        press(id: "source.samples")
        press(app.buttons["Grainy cat"], "the grainy cat sample")
        XCTAssertTrue(wait(element("enhance.export"), 30))
        audit("enhance")
        press(id: "tool.close")
        press(id: "tools.compress")
        press(id: "source.samples")
        XCTAssertTrue(wait(element("output.library"), 60))
        audit("compress")
        print("AUDIT-BEGIN\n" + report.joined(separator: "\n") + "\nAUDIT-END")
        let attachment = XCTAttachment(string: report.joined(separator: "\n"))
        attachment.name = "tools-accessibility-audit"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTheEditorMenuSendsThePhotoToATool() {
        launch()
        guard openPhoto("Kingfisher") else { return }
        press(id: "editor.more")
        press(app.buttons["Text, stickers and blur"], "Text, stickers and blur in the editor menu")
        XCTAssertTrue(wait(element("design.export"), 60), "the photo did not reach the design editor")
        shot("editor-to-design")
        press(id: "design.close")
        XCTAssertTrue(wait(app.buttons["editor.export"], 10), "did not return to the editor")
    }
}

import XCTest

/// The visible "..." and delete menus. Each one is opened by tapping its button (no touch and hold, no swipe),
/// photographed while open, and then used.
final class MenuUITests: KVUITestCase {
    func testThumbnailMenuDuplicatesAndDeletes() {
        launch()
        let original = libraryCell("Tabby cat")
        XCTAssertTrue(wait(original, 30), "seeded library is empty")
        revealLibraryCell(original)
        openMenu(app.buttons["Actions for Tabby cat"], expecting: "Duplicate")
        for item in ["Edit", "Export", "Copy edits", "Paste edits", "Delete"] {
            XCTAssertTrue(app.buttons[item].exists, "\(item) is missing from the thumbnail menu")
        }
        shot("menu-thumbnail")
        app.buttons["Duplicate"].tap()
        let copy = libraryCell("Tabby cat copy")
        XCTAssertTrue(wait(copy, 20), "Duplicate did not add a copy")
        pause(2)
        shot("menu-thumbnail-duplicated")

        revealLibraryCell(copy)
        openMenu(app.buttons["Actions for Tabby cat copy"], expecting: "Delete")
        shot("menu-thumbnail-copy")
        app.buttons["Delete"].tap()
        let alert = app.alerts["Delete this photo?"]
        XCTAssertTrue(wait(alert, 10), "no delete confirmation")
        shot("menu-thumbnail-delete-confirm")
        alert.buttons["Delete photo"].tap()
        assertGone(copy, "the copy is still in the library")
        XCTAssertTrue(original.exists, "deleting the copy removed the original")
    }

    func testHistoryVersionMenuDeletesThatVersionOnly() {
        launch()
        guard openPhoto("Tabby cat") else { return }
        app.buttons["editor.history"].tap()
        XCTAssertTrue(wait(app.navigationBars["History"], 10), "history sheet did not open")
        for name in ["Draft one", "Draft two"] {
            app.buttons["Save current edits as a version"].tap()
            enter(name, in: "Version name")
            XCTAssertTrue(wait(app.staticTexts[name], 10), "version \(name) not listed")
        }
        pause(1)
        openMenu(app.buttons["Actions for Draft one"], expecting: "Delete version")
        XCTAssertTrue(app.navigationBars["History"].exists, "opening the menu closed the sheet")
        shot("menu-history-version")
        app.buttons["Delete version"].tap()
        assertGone(app.staticTexts["Draft one"], "the version was not deleted")
        XCTAssertTrue(app.staticTexts["Draft two"].exists, "the other version was deleted too")
        shot("menu-history-after-delete")
        app.buttons["Done"].tap()
    }

    func testDeleteAPresetMenu() {
        launch()
        guard openPhoto("Tabby cat") else { return }
        // For comparison in the log: a menu in the same panel that this change did not touch.
        tool("curves")
        let shapes = app.buttons["Shapes"]
        if wait(shapes, 5), reveal(shapes) { print("HITTABLE control Shapes = \(shapes.isHittable)") }
        tool("looks")
        pause(3)
        XCTAssertFalse(app.buttons["Delete a preset"].exists, "delete menu shown with no saved preset")
        for name in ["Draft one", "Draft two"] {
            let save = app.buttons["Save current edits as a preset"]
            guard reveal(save) else { return }
            save.tap()
            enter(name, in: "Preset name")
            XCTAssertTrue(wait(app.buttons["Look \(name)"], 10), "preset \(name) not listed")
            pause(2)
        }
        let menu = app.buttons["Delete a preset"]
        guard wait(menu, 10), reveal(menu) else {
            XCTFail("no Delete a preset menu after saving presets")
            return
        }
        openMenu(menu, expecting: "Delete Draft one")
        XCTAssertTrue(app.buttons["Delete Draft two"].exists, "second preset missing from the menu")
        shot("menu-delete-preset")
        app.buttons["Delete Draft one"].tap()
        assertGone(app.buttons["Look Draft one"], "the preset was not deleted")
        XCTAssertTrue(app.buttons["Look Draft two"].exists, "the other preset was deleted too")
        shot("menu-delete-preset-after")
    }

    /// The two LUTs are made by the app's own LUT writer at launch (Debug builds only). The Files picker that people
    /// import with is not driven here.
    func testDeleteALUTMenu() {
        launch(extra: ["-kvSeedLUTs", "YES"])
        guard openPhoto("Tabby cat") else { return }
        tool("looks")
        pause(3)
        let menu = app.buttons["Delete a LUT"]
        guard wait(menu, 10), reveal(menu) else {
            XCTFail("no Delete a LUT menu with two LUTs imported")
            return
        }
        openMenu(menu, expecting: "Delete Test LUT one")
        XCTAssertTrue(app.buttons["Delete Test LUT two"].exists, "second LUT missing from the menu")
        shot("menu-delete-lut")
        app.buttons["Delete Test LUT one"].tap()
        assertGone(app.buttons["Test LUT one"], "the LUT was not deleted")
        XCTAssertTrue(app.buttons["Test LUT two"].exists, "the other LUT was deleted too")
        shot("menu-delete-lut-after")
    }

    // MARK: Helpers

    /// The library cell with exactly this name (a plain prefix match would also find "… copy").
    private func libraryCell(_ name: String) -> XCUIElement {
        app.buttons.matching(identifier: "library.cell").matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    }

    /// Opens a menu with a real touch in the middle of its button, which opens nothing if something covers it.
    /// `isHittable` is only printed: on the iOS 16 simulator XCUITest computes no hit point for some SwiftUI menus
    /// that a touch opens normally.
    private func openMenu(_ button: XCUIElement, expecting item: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(wait(button, 10), "menu button missing", file: file, line: line)
        XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, "menu button is under 44 pt tall", file: file, line: line)
        let middle = CGPoint(x: button.frame.midX, y: button.frame.midY)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(middle), "menu button is off screen", file: file, line: line)
        print("HITTABLE \(button.label) = \(button.isHittable)")
        XCTAssertFalse(app.buttons[item].exists, "\(item) was on screen before the menu opened", file: file, line: line)
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(wait(app.buttons[item], 10), "the menu did not open with \(item)", file: file, line: line)
        pause(1)
    }

    private func enter(_ text: String, in field: String) {
        let box = app.textFields[field]
        XCTAssertTrue(wait(box, 10), "no \(field) field")
        pause(0.8)
        box.typeText(text)
        app.alerts.buttons["Save"].tap()
        pause(1)
    }

    private func assertGone(_ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while element.exists && Date() < deadline { pause(0.3) }
        XCTAssertFalse(element.exists, message, file: file, line: line)
    }
}

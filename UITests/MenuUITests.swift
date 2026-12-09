import XCTest
import UIKit

/// The visible "..." and delete menus. Each one is opened by tapping its button (no touch and hold, no swipe),
/// photographed while open, and then used.
final class MenuUITests: KVUITestCase {
    func testThumbnailMenuDuplicatesAndDeletes() {
        launch()
        let original = libraryCell("Tabby cat")
        XCTAssertTrue(wait(original, 30), "seeded library is empty")
        revealLibraryCell(original)
        openMenu("Actions for Tabby cat", expecting: "Duplicate")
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
        openMenu("Actions for Tabby cat copy", expecting: "Delete")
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
        let control = olderMenuIsHittable()
        app.buttons["editor.history"].tap()
        XCTAssertTrue(wait(app.navigationBars["History"], 10), "history sheet did not open")
        for name in ["Draft one", "Draft two"] {
            app.buttons["Save current edits as a version"].tap()
            enter(name, in: "Version name")
            XCTAssertTrue(wait(app.staticTexts[name], 10), "version \(name) not listed")
        }
        pause(1)
        openMenu("Actions for Draft one", expecting: "Delete version", olderMenuHittable: control)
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
        let control = olderMenuIsHittable()
        tool("looks")
        pause(3)
        XCTAssertFalse(app.buttons["Delete a preset"].exists, "delete menu shown with no saved preset")
        for name in ["Draft one", "Draft two"] {
            let save = app.buttons["Save current edits as a preset"]
            guard reveal(save) else { return }
            save.tap()
            enter(name, in: "Preset name")
            XCTAssertTrue(wait(app.buttons["Look \(name)"], 10), "preset \(name) not listed")
            assertHasPreview(app.buttons["Look \(name)"])
        }
        let menu = app.buttons["Delete a preset"]
        guard wait(menu, 10), reveal(menu) else {
            XCTFail("no Delete a preset menu after saving presets")
            return
        }
        openMenu("Delete a preset", expecting: "Delete Draft one", olderMenuHittable: control)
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
        let control = olderMenuIsHittable()
        tool("looks")
        pause(3)
        let menu = app.buttons["Delete a LUT"]
        guard wait(menu, 10), reveal(menu) else {
            XCTFail("no Delete a LUT menu with two LUTs imported")
            return
        }
        openMenu("Delete a LUT", expecting: "Delete Test LUT one", olderMenuHittable: control)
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

    /// An older menu in the editor panel that the visible delete controls did not touch ("Shapes" under Curves),
    /// measured in the same run: its `isHittable`, and the hit point XCUITest logs when it taps it. Picks "Linear",
    /// which a new photo already has.
    private func olderMenuIsHittable(file: StaticString = #filePath, line: UInt = #line) -> Bool {
        tool("curves")
        let shapes = app.buttons["Shapes"]
        guard wait(shapes, 5), reveal(shapes) else {
            XCTFail("curves Shapes menu missing", file: file, line: line)
            return true
        }
        let hittable = shapes.isHittable
        print("HITTABLE control Shapes = \(hittable) frame \(shapes.frame)")
        shapes.tap()
        let linear = app.buttons["Linear"]
        XCTAssertTrue(wait(linear, 10), "the Shapes menu did not open", file: file, line: line)
        linear.tap()
        pause(1)
        return hittable
    }

    /// Checks what the accessibility tree says about the menu button (a button, with this label, 44 pt tall), then
    /// opens it. `isHittable` is required unless `olderMenuHittable` is false: on the iOS 16 simulator XCUITest
    /// computes the hit point {-1, -1} for the untouched "Shapes" menu as well, although tapping it opens it.
    private func openMenu(_ label: String, expecting item: String, olderMenuHittable: Bool = true,
                          file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[label]
        XCTAssertTrue(wait(button, 10), "menu button missing", file: file, line: line)
        XCTAssertEqual(button.elementType, .button, "\(label) is not exposed as a button", file: file, line: line)
        XCTAssertEqual(button.label, label, "the menu button has another label", file: file, line: line)
        XCTAssertTrue(button.isEnabled, "\(label) is disabled", file: file, line: line)
        XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, "menu button is under 44 pt tall", file: file, line: line)
        let hittable = button.isHittable
        print("ACCESSIBILITY \(label): button = \(button.elementType == .button), label = '\(button.label)', "
              + "hittable = \(hittable), frame \(button.frame)")
        if olderMenuHittable {
            XCTAssertTrue(hittable, "menu button cannot be tapped", file: file, line: line)
        }
        XCTAssertFalse(app.buttons[item].exists, "\(item) was on screen before the menu opened", file: file, line: line)
        button.tap()
        XCTAssertTrue(wait(app.buttons[item], 10), "the menu did not open with \(item)", file: file, line: line)
        pause(1)
    }

    /// A preset saved while the panel is open shows its picture, not an empty square: the middle of the tile must
    /// not be one flat tone.
    private func assertHasPreview(_ tile: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard reveal(tile, file: file, line: line) else { return }
        let deadline = Date().addingTimeInterval(30)
        var spread = 0
        repeat {
            pause(1)
            spread = toneSpread(tile.screenshot().image)
        } while spread < 24 && Date() < deadline
        XCTAssertGreaterThanOrEqual(spread, 24, "\(tile.label) has no preview picture", file: file, line: line)
    }

    /// Lightest minus darkest grey (0-255) in the middle of the square picture at the top of a look tile.
    private func toneSpread(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 0 }
        let side = CGFloat(cg.width)
        let middle = CGRect(x: side * 0.2, y: side * 0.2, width: side * 0.6, height: side * 0.6).integral
        guard let crop = cg.cropping(to: middle) else { return 0 }
        var pixels = [UInt8](repeating: 0, count: 256)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(crop, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        return Int(pixels.max() ?? 0) - Int(pixels.min() ?? 0)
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

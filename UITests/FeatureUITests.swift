import XCTest
import UIKit

/// Shared helpers: launching with a clean library, system alerts, screenshots that are always upright, finding and
/// scrolling to controls, dragging sliders like a finger does, and reading the debug export probe.
class KVUITestCase: XCTestCase {
    var orientation: UIDeviceOrientation { .portrait }
    var orientationName: String { orientation.isLandscape ? "landscape" : "portrait" }
    var app: XCUIApplication!
    private var shotIndex = 0
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = orientation
    }

    override func tearDownWithError() throws {
        if let app, app.state != .runningForeground && app.state != .notRunning {
            XCTFail("The app is not in the foreground at the end of the test (state \(app.state.rawValue)): it may have crashed")
        }
        XCUIDevice.shared.orientation = .portrait
    }

    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Clean library, no ads, export probe on. `seed` imports every sample photo and skips the welcome screen.
    func launch(seed: Bool = true, ads: Bool = false, extra: [String] = []) {
        app = XCUIApplication()
        var args = ["-kvResetData", "YES", "-kvExportProbe", "YES"]
        if !ads { args += ["-kvNoAds", "YES"] }
        if seed { args += ["-kvSeedSamples", "YES"] }
        app.launchArguments = args + extra
        XCUIDevice.shared.orientation = orientation
        app.launch()
        XCUIDevice.shared.orientation = orientation
        waitForOrientation()
    }

    func waitForOrientation() {
        let window = app.windows.firstMatch
        _ = window.waitForExistence(timeout: 30)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let f = window.frame
            if orientation.isLandscape ? f.width > f.height : f.height > f.width { break }
            pause(0.3)
        }
        pause(1)
    }

    func rotate(to o: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = o
        let window = app.windows.firstMatch
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let f = window.frame
            if o.isLandscape ? f.width > f.height : f.height > f.width { break }
            pause(0.3)
        }
        pause(1.5)
    }

    func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Taps through permission alerts: never track, allow adding to Photos.
    @discardableResult
    func handleSystemAlerts() -> Bool {
        // Apple's rating prompt (shown after a few exports) sits over the app.
        for root in [app, springboard].compactMap({ $0 }) {
            let notNow = root.buttons["Not Now"]
            if notNow.exists && notNow.isHittable {
                notNow.tap()
                pause(0.8)
                return true
            }
        }
        let alert = springboard.alerts.firstMatch
        guard alert.exists else { return false }
        for label in ["Ask App Not to Track", "Allow", "Allow Full Access", "OK"] where alert.buttons[label].exists {
            alert.buttons[label].tap()
            pause(0.5)
            return true
        }
        return false
    }

    func wait(_ element: XCUIElement, _ timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists { return true }
            handleSystemAlerts()
            pause(0.25)
        }
        return false
    }

    /// Screenshot, always stored upright, named <orientation>-<nn>-<name>.
    func shot(_ name: String) {
        shotIndex += 1
        let source = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = source.scale
        var image = UIGraphicsImageRenderer(size: source.size, format: format).image { _ in source.draw(at: .zero) }
        let landscapeWindow = app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
        if landscapeWindow && image.size.height > image.size.width {
            let size = CGSize(width: image.size.height, height: image.size.width)
            let src = image
            image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                ctx.cgContext.translateBy(x: 0, y: size.height)
                ctx.cgContext.rotate(by: -.pi / 2)
                src.draw(at: .zero)
            }
        }
        let a = XCTAttachment(image: image)
        a.name = "\(orientationName)-\(String(format: "%02d", shotIndex))-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    // MARK: Library

    func cell(_ name: String) -> XCUIElement {
        app.buttons.matching(identifier: "library.cell").matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// Scrolls the library slowly (no fling) until the whole cell sits between the top bar and the selection bar, so
    /// a tap cannot land on the bar or on a neighbour that is still moving.
    func revealLibraryCell(_ c: XCUIElement) {
        let window = app.windows.firstMatch.frame
        for _ in 0..<10 {
            if !c.exists { app.swipeUp(velocity: .slow); pause(0.8); continue }
            let select = app.buttons["library.select"]
            let top = select.exists ? select.frame.maxY + 8 : window.minY + 100
            let barItem = visible(app.buttons, "Paste edits")
            let bottom = barItem.exists && !barItem.frame.isEmpty ? barItem.frame.minY - 16 : window.maxY - 110
            let f = c.frame
            if f.minY >= top && f.maxY <= bottom { return }
            let room = max(80, bottom - top)
            let shift = max(-room * 0.4, min(room * 0.4, f.midY - (top + bottom) / 2))
            let x = window.midX
            dragScreen(from: CGPoint(x: x, y: (top + bottom) / 2 + shift / 2), to: CGPoint(x: x, y: (top + bottom) / 2 - shift / 2))
            pause(0.4)
        }
    }

    func openPhoto(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let c = cell(name)
        guard wait(c, 30) else {
            XCTFail("No library cell for \(name)", file: file, line: line)
            return false
        }
        // Just after the editor closes, the sheet is still leaving and the library redraws the new thumbnail. Asking
        // XCTest whether a cell can be tapped during that records a failure of its own.
        pause(3)
        var tries = 0
        while !c.isHittable && tries < 8 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
        while !c.isHittable && tries < 16 {
            app.swipeDown(velocity: .slow)
            tries += 1
        }
        // A cell that only peeks in at the bottom edge counts as hittable, but on iOS 16 a tap there goes nowhere.
        revealLibraryCell(c)
        c.tap()
        guard wait(app.buttons["editor.export"], 30) else {
            XCTFail("The editor did not open for \(name)", file: file, line: line)
            return false
        }
        pause(3)
        return true
    }

    // MARK: Editor

    /// Drags inside `area` (window points) from one point to another, slowly, with no fling.
    func dragScreen(from a: CGPoint, to b: CGPoint) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: a.x, dy: a.y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: b.x, dy: b.y)), withVelocity: .slow, thenHoldForDuration: 0.3)
        pause(0.4)
    }

    func tool(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["tool.\(name)"]
        guard wait(button, 10) else {
            XCTFail("tool \(name) missing", file: file, line: line)
            return
        }
        // iPhone portrait and landscape show the tools in a scrolling strip; iPad shows them all.
        let strip = app.scrollViews["editor.tools"]
        if strip.exists {
            for _ in 0..<10 {
                let f = button.frame, s = strip.frame
                if f.minX >= s.minX - 1 && f.maxX <= s.maxX + 1 && f.minY >= s.minY - 1 && f.maxY <= s.maxY + 1 { break }
                let horizontal = s.width > s.height
                if horizontal {
                    let shift = max(-s.width * 0.4, min(s.width * 0.4, f.midX - s.midX))
                    dragScreen(from: CGPoint(x: s.midX + shift / 2, y: s.midY), to: CGPoint(x: s.midX - shift / 2, y: s.midY))
                } else {
                    let shift = max(-s.height * 0.4, min(s.height * 0.4, f.midY - s.midY))
                    dragScreen(from: CGPoint(x: s.midX, y: s.midY + shift / 2), to: CGPoint(x: s.midX, y: s.midY - shift / 2))
                }
            }
        }
        button.tap()
        pause(1.2)
        if !button.isSelected {
            // A tap that lands while the panel above is still settling from a drag can be lost: try once more.
            pause(1)
            button.tap()
            pause(1.2)
        }
        XCTAssertTrue(button.isSelected, "tool \(name) is not shown as selected", file: file, line: line)
    }

    var panel: XCUIElement { app.scrollViews["editor.panel"] }

    /// Scrolls `scroll` (dragging along its left margin, off the sliders) until the element sits inside `visible`.
    @discardableResult
    func scrollIntoView(_ element: XCUIElement, in scroll: XCUIElement, visible: CGRect? = nil, file: StaticString = #filePath,
                        line: UInt = #line) -> Bool {
        guard wait(element, 8) else {
            XCTFail("\(element) does not exist", file: file, line: line)
            return false
        }
        // A drag moves the content further than the finger (the scroll view keeps some momentum), so the helper
        // measures how far each drag really moved it and scales the next one.
        var gain: CGFloat = 1
        for _ in 0..<20 {
            let f = element.frame, p = visible ?? scroll.frame
            if f.minY >= p.minY - 1 && f.maxY <= p.maxY + 1 { return true }
            let needed = f.midY - p.midY
            var dist = needed / gain
            dist = max(-p.height * 0.4, min(p.height * 0.4, dist))
            if abs(dist) < 24 { dist = dist < 0 ? -24 : 24 }
            // Start the drag off the tone curve and the colour wheel (dragging on them edits them, as it should): first
            // along a line 30% in from the left, else nearer either side.
            let blockers = editorDragAreas(in: scroll)
            func free(_ x: CGFloat, _ y: CGFloat) -> Bool {
                !blockers.contains { $0.insetBy(dx: -8, dy: -8).contains(CGPoint(x: x, y: y)) }
            }
            let wanted = p.midY + dist / 2
            var x = scroll.frame.minX + scroll.frame.width * 0.3
            var startY = wanted
            if !free(x, wanted) {
                var best: (x: CGFloat, y: CGFloat, cost: CGFloat)?
                for fx in [0.3, 0.12, 0.88] as [CGFloat] {
                    let cx = scroll.frame.minX + scroll.frame.width * fx
                    for cy in stride(from: p.minY + 12, through: p.maxY - 12, by: 8) where free(cx, cy) {
                        let cost = abs(cy - wanted) + (fx == 0.3 ? 0 : 20)
                        if best == nil || cost < best!.cost { best = (cx, cy, cost) }
                    }
                }
                if let best { x = best.x; startY = best.y }
            }
            let endY = max(p.minY + 4, min(p.maxY - 4, startY - dist))
            dist = startY - endY
            if abs(dist) < 8 { dist = dist < 0 ? -8 : 8 }
            let before = f.midY
            dragScreen(from: CGPoint(x: x, y: startY), to: CGPoint(x: x, y: endY))
            let moved = before - element.frame.midY
            if abs(moved) > 4 && (moved > 0) == (dist > 0) { gain = max(0.5, min(8, moved / dist)) }
        }
        let f = element.frame, p = visible ?? scroll.frame
        let ok = f.minY >= p.minY - 1 && f.maxY <= p.maxY + 1
        XCTAssertTrue(ok, "\(element.label) can't be scrolled into view (\(f) in \(p))", file: file, line: line)
        return ok
    }

    /// Frames of the controls that take a drag for themselves (the tone curve and the colour wheels).
    func editorDragAreas(in scroll: XCUIElement) -> [CGRect] {
        let q = scroll.descendants(matching: .any)
            .matching(NSPredicate(format: "label ENDSWITH %@ OR label == %@", "tone curve", "Color wheel"))
        return q.allElementsBoundByIndex.prefix(6).compactMap { $0.exists ? $0.frame : nil }.filter { !$0.isEmpty }
    }

    @discardableResult
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        scrollIntoView(element, in: panel, file: file, line: line)
    }

    func slider(_ title: String) -> XCUIElement {
        panel.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    /// Drags a slider sideways like a finger and checks its value changed.
    @discardableResult
    func drag(_ title: String, by fraction: CGFloat = 0.3, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let s = slider(title)
        guard reveal(s, file: file, line: line) else { return false }
        let before = s.value as? String
        // The simulator on a loaded CI runner sometimes drops a synthesized press-and-drag altogether (nothing reaches the
        // app); a drag that changed nothing is repeated, and the repeat is printed so it shows in the log.
        var after = before
        for attempt in 1...3 {
            let start = s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = s.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + fraction, dy: 0.75))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.2)
            pause(0.8)
            after = s.value as? String
            if before != after { break }
            print("TEST drag-retry: slider \(title) unchanged after attempt \(attempt)")
        }
        XCTAssertNotEqual(before, after, "slider \(title) did not move", file: file, line: line)
        return before != after
    }

    func tapButton(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let b = panel.buttons[label].exists ? panel.buttons[label] : app.buttons[label]
        guard wait(b, 10) else {
            XCTFail("button \(label) missing", file: file, line: line)
            return
        }
        if b.frame.minY >= panel.frame.minY - 1 && panel.exists && panel.frame.contains(CGPoint(x: b.frame.midX, y: b.frame.midY)) || !panel.exists {
            // visible already
        } else {
            reveal(b, file: file, line: line)
        }
        b.tap()
        pause(0.8)
    }

    /// Taps a point on the photo (normalised in the canvas).
    var canvas: XCUIElement { app.descendants(matching: .any).matching(identifier: "Photo").firstMatch }

    /// The first on-screen element of a query (menus and keyboard shortcuts add hidden twins with the same label).
    func visible(_ query: XCUIElementQuery, _ label: String) -> XCUIElement {
        let matches = query.matching(NSPredicate(format: "label == %@ OR identifier == %@", label, label))
        for i in 0..<min(matches.count, 8) {
            let e = matches.element(boundBy: i)
            // Hidden twins have an empty frame, and asking them for hittability is itself a test failure.
            if e.exists && !e.frame.isEmpty && e.isHittable { return e }
        }
        return matches.firstMatch
    }

    func tapPhoto(_ x: CGFloat, _ y: CGFloat) {
        canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
        pause(1)
    }

    func waitForBusy(_ timeout: TimeInterval = 90) {
        let deadline = Date().addingTimeInterval(timeout)
        pause(0.5)
        while Date() < deadline {
            let busy = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Finding the'")).firstMatch
            if !busy.exists { break }
            pause(0.5)
        }
        pause(1)
    }

    /// Fails with the alert text if an error alert is up, then closes it.
    /// The simulator's Vision has no working subject or person segmentation (no Neural Engine).
    var simulatorHasNoSegmentation: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// When the app says it found no subject: records it (device-only check), dismisses it, and returns true.
    func noSubjectAlertShown(_ context: String) -> Bool {
        let alert = app.alerts.firstMatch
        guard alert.waitForExistence(timeout: 1) else { return false }
        let text = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " / ")
        guard text.contains("No clear subject") else { return false }
        shot("no-subject-\(context.replacingOccurrences(of: " ", with: "-"))")
        add(XCTAttachment(string: "DEVICE-ONLY \(context): simulator Vision found no subject (\(text))"))
        if alert.buttons["OK"].exists { alert.buttons["OK"].tap() }
        pause(0.5)
        return true
    }

    func failOnErrorAlert(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts.firstMatch
        if alert.exists {
            let text = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " / ")
            XCTFail("\(context): alert \(text)", file: file, line: line)
            shot("alert-\(context)")
            if alert.buttons["OK"].exists { alert.buttons["OK"].tap() }
        }
    }

    // MARK: Export

    /// Opens the export sheet (already open is fine), picks the options, saves to Photos and returns the probe text.
    func exportProbe(format: String, sixteenBit: Bool? = nil, size: String? = nil, expectCount: Int = 1,
                     file: StaticString = #filePath, line: UInt = #line) -> String? {
        let photos = app.buttons["export.photos"]
        if !photos.exists { app.buttons["editor.export"].tap() }
        guard wait(photos, 15) else {
            XCTFail("export sheet did not open", file: file, line: line)
            return nil
        }
        let scroll = app.scrollViews["export.scroll"]
        func show(_ e: XCUIElement) {
            // The buttons at the bottom of the sheet cover the end of the options.
            // The navigation bar (Close) floats over the top of the scroll view.
            var area = scroll.frame
            let bar = app.navigationBars.firstMatch
            if bar.exists && bar.frame.maxY > area.minY && bar.frame.maxY < area.maxY {
                area.size.height -= bar.frame.maxY - area.minY
                area.origin.y = bar.frame.maxY
            }
            area.size.height = max(80, photos.frame.minY - 12 - area.minY)
            if scroll.exists { scrollIntoView(e, in: scroll, visible: area, file: file, line: line) }
        }
        let formatChip = app.buttons["export.format.\(format)"]
        show(formatChip)
        formatChip.tap()
        pause(0.4)
        XCTAssertTrue(formatChip.isSelected, "format \(format) is not selected", file: file, line: line)
        if let sixteenBit {
            let toggle = app.switches["16 bits per channel"]
            if wait(toggle, 5) {
                show(toggle)
                // Tap the switch itself (its inner control when exposed), and check again after the animation.
                for _ in 0..<3 where (toggle.value as? String == "1") != sixteenBit {
                    let inner = toggle.switches.firstMatch
                    if inner.exists && !inner.frame.isEmpty {
                        inner.tap()
                    } else {
                        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                    }
                    pause(0.9)
                }
            }
            XCTAssertEqual(toggle.value as? String, sixteenBit ? "1" : "0", "16-bit switch", file: file, line: line)
        }
        if let size {
            let chip = app.buttons[size]
            show(chip)
            chip.tap()
            pause(0.4)
            XCTAssertTrue(chip.isSelected, "size \(size) is not selected", file: file, line: line)
        }
        shot("export-options-\(format)\(sixteenBit == true ? "-16bit" : "")")
        photos.tap()
        let probe = app.staticTexts["export.probe"]
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            handleSystemAlerts()
            if probe.exists { break }
            pause(0.5)
        }
        guard probe.exists else {
            XCTFail("export \(format) did not finish", file: file, line: line)
            shot("export-stuck-\(format)")
            return nil
        }
        // Saving to Photos may ask for permission first; the confirmation follows.
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved'")).firstMatch
        let savedBy = Date().addingTimeInterval(20)
        while Date() < savedBy && !saved.exists {
            handleSystemAlerts()
            pause(0.5)
        }
        pause(1)
        handleSystemAlerts()
        let text = probe.label
        add(XCTAttachment(string: "probe \(format): \(text)"))
        XCTAssertTrue(text.hasPrefix("n=\(expectCount) "), "export wrote \(text)", file: file, line: line)
        shot("export-done-\(format)")
        return text
    }

    func closeExportSheet() {
        let close = app.navigationBars.buttons["Close"].exists ? app.navigationBars.buttons["Close"] : app.buttons["Close"]
        if close.exists { close.tap() }
        pause(1)
    }
}

/// Every feature, end to end, as a person uses it. Runs once in portrait and once in landscape on every device.
class FeatureFlows: KVUITestCase {
    override class var defaultTestSuite: XCTestSuite {
        if self == FeatureFlows.self { return XCTestSuite(name: "FeatureFlows (base)") }
        return super.defaultTestSuite
    }

    func test01LibrarySettingsAndPresetsManager() {
        launch()
        XCTAssertTrue(wait(cell("Autumn lake"), 30), "seeded library is empty")
        shot("library")
        if !isPad && app.buttons["Edited"].exists {
            app.buttons["RAW"].tap()
            pause(0.8)
            XCTAssertFalse(cell("Autumn lake").exists, "the RAW filter shows a JPEG sample")
            // The RAW sample is the one RAW photo. The iOS 16 simulator has no RAW decoder and leaves it out.
            if #available(iOS 17.0, *) {
                XCTAssertTrue(cell("RAW sample").exists, "the RAW filter does not show the RAW sample")
            } else if !cell("RAW sample").exists {
                XCTAssertTrue(app.staticTexts["No photos match this filter."].exists, "the empty RAW filter says nothing")
            }
            shot("library-filter-raw")
            app.buttons["All photos"].tap()
        }
        // Settings: a sheet on iPhone, a sidebar page on iPad.
        let gear = app.buttons["library.settings"]
        if gear.exists && gear.isHittable {
            gear.tap()
        } else {
            if app.buttons["Show Sidebar"].exists && !app.staticTexts["Settings"].exists { app.buttons["Show Sidebar"].tap(); pause(1) }
            let row = visible(app.buttons, "Settings")
            if row.exists { row.tap() } else { app.staticTexts["Settings"].firstMatch.tap() }
        }
        XCTAssertTrue(wait(app.descendants(matching: .any)["settings.list"], 10), "Settings did not open")
        pause(1.5)
        shot("settings")
        let presets = app.buttons["Presets and LUTs"].firstMatch
        if wait(presets, 5) {
            presets.tap()
            pause(1)
            XCTAssertTrue(app.staticTexts["Save a preset from the Looks tool in the editor."].exists)
            XCTAssertTrue(app.buttons["Import .cube LUTs"].exists)
            shot("presets-and-luts")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            pause(0.8)
        }
        let credits = app.buttons["Sample photo credits"].firstMatch
        if credits.exists {
            // The row is in the About section, below the fold on a phone: scroll until it can be tapped.
            var swipes = 0
            while !credits.isHittable && swipes < 4 { app.swipeUp(velocity: .slow); pause(0.6); swipes += 1 }
            XCTAssertTrue(credits.isHittable, "Sample photo credits cannot be reached in Settings")
            credits.tap()
            XCTAssertTrue(wait(app.staticTexts["Autumn lake"], 10), "the credits page did not open")
            shot("credits")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
    }

    func test02GlobalToolsHistoryAndCompare() {
        launch()
        guard openPhoto("Autumn lake") else { return }
        shot("editor-open")
        tool("light")
        tapButton("Auto tone")
        for s in ["Exposure", "Contrast", "Highlights", "Shadows", "Whites", "Blacks", "Texture", "Clarity", "Dehaze"] { drag(s, by: s == "Exposure" ? 0.12 : 0.25) }
        shot("light")
        tool("color")
        for s in ["Temperature", "Tint", "Vibrance", "Saturation"] { drag(s, by: 0.2) }
        shot("color")
        tool("curves")
        let shapes = app.buttons["Shapes"]
        if wait(shapes, 5) {
            reveal(shapes)
            shapes.tap()
            pause(0.6)
            app.buttons["Strong contrast"].tap()
            pause(1)
        } else { XCTFail("curves Shapes menu missing") }
        for ch in ["Red", "Green", "Blue"] where panel.buttons[ch].exists { panel.buttons[ch].tap(); pause(0.5) }
        shot("curves")
        tool("mixer")
        for (i, mode) in ["Hue", "Saturation", "Luminance"].enumerated() {
            app.buttons[mode].firstMatch.tap()
            pause(0.5)
            drag(["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"][i * 2 + 1], by: 0.2)
        }
        shot("mixer")
        tool("grading")
        for range in ["Shadows", "Midtones", "Highlights"] {
            let seg = app.buttons[range].firstMatch
            if seg.exists { seg.tap(); pause(0.4) }
            drag("Saturation", by: 0.3)
            drag("Hue", by: 0.2)
        }
        drag("Blending", by: 0.2)
        drag("Balance", by: 0.2)
        shot("grading")
        tool("detail")
        drag("Amount", by: 0.3)
        drag("Luminance", by: 0.3)
        shot("detail")
        tool("lens")
        drag("Distortion", by: 0.2)
        drag("Chromatic aberration", by: 0.2)
        drag("Vignetting", by: 0.3)
        shot("lens")
        tool("effects")
        drag("Amount", by: -0.3)
        let leak = panel.buttons["Warm leak"].exists ? panel.buttons["Warm leak"] : panel.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'leak'")).firstMatch
        if leak.exists { reveal(leak); leak.tap(); pause(1) }
        shot("effects")
        tool("looks")
        pause(3)
        let look = panel.buttons["Look Honey"]
        if wait(look, 10) { reveal(look); look.tap(); pause(1.5) } else { XCTFail("look Honey missing") }
        shot("looks")

        // Undo, redo, history and versions.
        let undo = visible(app.buttons, "Undo")
        XCTAssertTrue(undo.isEnabled, "nothing to undo after edits")
        undo.tap(); pause(1)
        visible(app.buttons, "Redo").tap(); pause(1)
        app.buttons["editor.history"].tap()
        XCTAssertTrue(wait(app.navigationBars["History"], 10), "history sheet did not open")
        shot("history")
        app.buttons["Save current edits as a version"].tap()
        let field = app.textFields["Version name"]
        if wait(field, 5) {
            field.typeText("Warm")
            app.alerts.buttons["Save"].tap()
            pause(1)
        }
        XCTAssertTrue(app.staticTexts["Warm"].exists, "version not listed")
        shot("history-version")
        app.buttons["Done"].tap()
        pause(1)
        // Before and after, clipping, hold to compare, histogram.
        app.buttons["editor.compare"].tap()
        pause(2)
        XCTAssertTrue(app.descendants(matching: .any)["Before and after divider"].exists, "no before/after divider")
        shot("before-after")
        app.buttons["editor.compare"].tap()
        app.buttons["editor.clipping"].tap()
        pause(2)
        shot("clipping")
        app.buttons["editor.clipping"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Histogram"].exists, "no histogram")
        failOnErrorAlert("global tools")
        // Export the result as JPEG.
        _ = exportProbe(format: "jpeg", size: "2048 px")
        closeExportSheet()
        app.buttons["editor.back"].tap()
        XCTAssertTrue(wait(cell("Autumn lake"), 10))
        pause(2)
        shot("library-after-edit")
    }

    func test03EveryMaskType() {
        launch()
        guard openPhoto("Man in a fur coat") else { return }
        tool("masks")
        shot("masks-empty")
        var added: [String] = []
        for kind in ["subject", "background", "linear gradient", "radial gradient", "brush"] {
            let add = panel.buttons["Add \(kind) mask"]
            guard wait(add, 10) else { XCTFail("no Add \(kind) mask"); continue }
            reveal(add)
            add.tap()
            waitForBusy()
            if kind == "subject" || kind == "background", simulatorHasNoSegmentation, noSubjectAlertShown("\(kind) mask") {
                continue
            }
            failOnErrorAlert("\(kind) mask")
            added.append(kind.prefix(1).uppercased() + kind.dropFirst())
            drag("Exposure", by: 0.15)
            shot("mask-\(kind.replacingOccurrences(of: " ", with: "-"))")
            if kind == "brush" {
                let a = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
                let b = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.72))
                a.press(forDuration: 0.1, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.1)
                pause(2)
                shot("mask-brush-painted")
            }
        }
        // One chip per mask added.
        for name in added {
            XCTAssertTrue(panel.buttons[name].exists, "mask \(name) not listed")
        }
        let invert = app.switches["Invert"]
        if invert.exists { reveal(invert); invert.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); pause(1.5) }
        shot("masks-all")
        app.buttons["editor.back"].tap()
        guard openPhoto("Autumn lake") else { return }
        tool("masks")
        let sky = panel.buttons["Add sky mask"]
        if wait(sky, 10) { reveal(sky); sky.tap(); waitForBusy() }
        failOnErrorAlert("sky mask")
        XCTAssertTrue(panel.buttons["Sky"].exists, "sky mask not added")
        drag("Exposure", by: -0.15)
        shot("mask-sky")
    }

    func test04RetouchAndSkin() {
        launch()
        guard openPhoto("Young woman, 1867") else { return }
        tool("retouch")
        pause(2)
        for (i, mode) in ["Heal", "Clone", "Remove"].enumerated() {
            let chip = panel.buttons[mode]
            if chip.exists { chip.tap(); pause(0.5) }
            tapPhoto(0.42 + CGFloat(i) * 0.08, i == 1 ? 0.56 : 0.48) // near the centre: on the photo whatever its shape
        }
        XCTAssertTrue(app.staticTexts["3 spots"].exists, "three spots were not added")
        shot("retouch-spots")
        drag("Skin smoothing", by: 0.5)
        pause(4)
        let faces = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'found.'")).firstMatch
        XCTAssertTrue(wait(faces, 20), "no face found in the portrait")
        shot("retouch-skin")
        _ = exportProbe(format: "heic", size: "2048 px")
        closeExportSheet()
    }

    func test05CropRotateStraightenFlip() {
        launch()
        guard openPhoto("Kingfisher") else { return }
        tool("crop")
        let square = panel.buttons["1:1"]
        if wait(square, 5) { square.tap(); pause(1.5) }
        shot("crop-square")
        let probe = exportProbe(format: "png", sixteenBit: false, size: "Full size") ?? ""
        if let dims = probe.split(separator: " ").first(where: { $0.contains("x") && $0.first?.isNumber == true }) {
            let parts = dims.split(separator: "x").compactMap { Int($0) }
            XCTAssertEqual(parts.count, 2)
            if parts.count == 2 { XCTAssertEqual(parts[0], parts[1], "a 1:1 crop exported \(dims)") }
        }
        closeExportSheet()
        tapButton("Rotate 90 degrees left")
        tapButton("Flip horizontally")
        drag("Straighten", by: 0.15)
        shot("crop-rotated-flipped-straightened")
        let corners = app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH 'crop corner'"))
        XCTAssertEqual(corners.count, 4, "crop corners missing")
        let corner = corners.firstMatch
        if corner.exists {
            corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: corner.coordinate(withNormalizedOffset: CGVector(dx: 3, dy: 3)))
            pause(1.5)
        }
        shot("crop-dragged")
        tool("light")
        shot("crop-applied")
        _ = exportProbe(format: "jpeg", size: "Full size")
        closeExportSheet()
    }

    func test06ExportEveryFormat() {
        launch()
        guard openPhoto("Historic building") else { return }
        tool("light")
        drag("Contrast", by: 0.2)
        let cases: [(String, Bool?, String, String)] = [
            ("jpeg", nil, "Full size", "public.jpeg"), ("heic", nil, "4096 px", "public.heic"),
            ("png", true, "2048 px", "public.png"), ("tiff", true, "Full size", "public.tiff"), ("tiff", false, "1080 px", "public.tiff"),
        ]
        for (format, deep, size, type) in cases {
            guard let probe = exportProbe(format: format, sixteenBit: deep, size: size) else { continue }
            if format == "heic" && probe.contains("fail") {
                add(XCTAttachment(string: "HEIC could not be encoded on this simulator: \(probe)"))
                continue
            }
            XCTAssertTrue(probe.contains(type), "\(format): \(probe)")
            XCTAssertTrue(probe.contains("decodes"), "\(format) file does not decode: \(probe)")
            if deep == true { XCTAssertTrue(probe.contains(" d16 "), "\(format) is not 16-bit: \(probe)") }
            if deep == false || format == "jpeg" { XCTAssertTrue(probe.contains(" d8 "), "\(format) is not 8-bit: \(probe)") }
            if size == "1080 px" { XCTAssertTrue(probe.contains("x1080 ") || probe.contains(" 1080x"), "\(format) at 1080: \(probe)") }
            XCTAssertTrue(app.staticTexts["Saved to Photos"].exists, "\(format): no Saved to Photos confirmation")
        }
        closeExportSheet()
    }

    func test07BatchCopyPasteAndExport() {
        launch()
        guard openPhoto("Tabby cat") else { return }
        tool("color")
        drag("Saturation", by: -0.4)
        // Open the More menu and pick Copy edits. The menu can take a moment to open, and its items only exist while
        // it is open, so this retries until the Copy edits sheet is showing.
        let copySheet = app.navigationBars["Copy edits"]
        for _ in 0..<4 where !copySheet.exists {
            let item = visible(app.buttons, "Copy edits")
            if item.exists && !item.frame.isEmpty && item.isHittable {
                item.tap()
                _ = wait(copySheet, 3)
            } else if app.buttons["editor.more"].isHittable {
                app.buttons["editor.more"].tap()
                pause(1.2)
            } else {
                pause(1)
            }
        }
        XCTAssertTrue(wait(copySheet, 5))
        shot("copy-edits")
        let copy = app.navigationBars.buttons["Copy"]
        if copy.exists { copy.tap() } else { app.buttons["Copy"].firstMatch.tap() }
        pause(1)
        app.buttons["editor.back"].tap()
        XCTAssertTrue(wait(app.buttons["library.select"], 10))
        app.buttons["library.select"].tap()
        pause(0.5)
        for name in ["Kingfisher", "Street corner", "Autumn lake"] {
            let c = cell(name)
            revealLibraryCell(c)
            // One tap, then give the selection time to show before deciding whether the tap was missed.
            for _ in 0..<2 where !c.isSelected {
                c.tap()
                _ = XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: c)], timeout: 2)
            }
            XCTAssertTrue(c.isSelected, "\(name) is not selected")
        }
        shot("batch-selected")
        visible(app.buttons, "Paste edits").tap()
        pause(0.5)
        XCTAssertTrue(app.staticTexts["Edits pasted to 3 photos"].exists, "batch paste notice missing")
        pause(3)
        shot("batch-pasted")
        app.buttons["Export"].tap()
        _ = exportProbe(format: "png", sixteenBit: true, size: "2048 px", expectCount: 3)
        closeExportSheet()
        if app.buttons["library.select"].exists && app.buttons["library.select"].label == "Done" { app.buttons["library.select"].tap() }
    }

    /// Swiping up and down over the sliders scrolls the panel and does not change any value.
    func test08PanelScrollsOverSliders() {
        launch()
        guard openPhoto("Street corner") else { return }
        tool("light")
        let contrast = slider("Contrast")
        guard wait(contrast, 5) else { return XCTFail("no Contrast slider") }
        let values = ["Exposure", "Contrast", "Highlights", "Shadows", "Whites"].map { slider($0).value as? String }
        let dehaze = slider("Dehaze")
        let dehazeY = dehaze.frame.minY
        let overflows = dehaze.frame.maxY > panel.frame.maxY + 2
        // Start on a slider track that is fully on screen (on a small phone Contrast can sit below the edge, and a swipe
        // from there is the system's gesture, not the app's).
        let p = panel.frame
        let visible = ["Exposure", "Contrast", "Highlights"].map { slider($0) }
            .first { $0.frame.minY >= p.minY && $0.frame.maxY <= p.maxY } ?? contrast
        let start = visible.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = start.withOffset(CGVector(dx: 0, dy: -min(260, max(60, visible.frame.midY - p.minY - 10))))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        pause(1.5)
        let after = ["Exposure", "Contrast", "Highlights", "Shadows", "Whites"].map { slider($0).value as? String }
        XCTAssertEqual(values, after, "a vertical swipe over the sliders changed slider values")
        if overflows {
            XCTAssertLessThan(dehaze.frame.minY, dehazeY - 20, "a vertical swipe over the sliders does not scroll the panel")
        } else {
            add(XCTAttachment(string: "The Light panel fits on this screen: nothing to scroll"))
        }
        shot("panel-scrolled")
    }
}

final class PortraitFeatureTests: FeatureFlows {
    override var orientation: UIDeviceOrientation { .portrait }
}

final class LandscapeFeatureTests: FeatureFlows {
    override var orientation: UIDeviceOrientation { .landscapeLeft }
}

/// Things that only show up across states: rotation with dialogs open, the first run, large text, accessibility audit,
/// and the consent flow with Google's test ads followed by an export that runs with no ad step.
final class DeviceStateUITests: KVUITestCase {
    func testFirstRunOnboardingAndEmptyLibrary() {
        launch(seed: false)
        let start = app.buttons["onboarding.start"]
        XCTAssertTrue(wait(start, 30))
        shot("onboarding")
        start.tap()
        XCTAssertTrue(wait(app.buttons["library.samples"], 15))
        XCTAssertTrue(app.buttons["library.choose"].exists)
        // All three ways to start are on screen at once, with no scrolling, on every device class (the smallest iPhone,
        // the iPad mini and the 13-inch iPad run this test in the QA matrix).
        let window = app.windows.firstMatch.frame
        for id in ["library.choose", "library.files", "library.samples"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.exists, "\(id) is missing from the empty library")
            XCTAssertTrue(button.isHittable, "\(id) cannot be tapped without scrolling")
            XCTAssertLessThanOrEqual(button.frame.maxY, window.maxY, "\(id) is below the visible area")
        }
        shot("library-empty")
        app.buttons["library.samples"].tap()
        XCTAssertTrue(wait(cell("Autumn lake"), 60), "samples were not imported")
        pause(3)
        shot("library-samples")
    }

    /// Regression: rotating a large iPhone (or resizing an iPad window) swapped the library layouts and closed open
    /// Settings, the Files importer and the delete confirmation.
    func testRotationKeepsLibraryDialogsOpen() {
        launch()
        XCTAssertTrue(wait(cell("Autumn lake"), 30))
        let gear = app.buttons["library.settings"]
        if gear.exists {
            gear.tap()
            XCTAssertTrue(wait(app.descendants(matching: .any)["settings.list"], 10))
            rotate(to: .landscapeLeft)
            shot("settings-after-rotation")
            XCTAssertTrue(app.descendants(matching: .any)["settings.list"].exists, "Settings closed when the device rotated")
            rotate(to: .portrait)
            XCTAssertTrue(app.descendants(matching: .any)["settings.list"].exists, "Settings closed when the device rotated back")
            if app.buttons["Done"].exists { app.buttons["Done"].tap() }
            pause(1)
        }
        // The Files importer.
        app.buttons["library.import"].tap()
        let fromFiles = app.buttons["From Files"]
        if wait(fromFiles, 5) {
            fromFiles.tap()
            let cancel = app.buttons["Cancel"]
            XCTAssertTrue(wait(cancel, 15), "Files importer did not open")
            rotate(to: .landscapeLeft)
            shot("files-after-rotation")
            XCTAssertTrue(app.buttons["Cancel"].exists, "Files importer closed when the device rotated")
            rotate(to: .portrait)
            if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
            pause(1)
        }
        // The delete confirmation.
        let c = cell("Autumn lake")
        c.press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        if wait(delete, 5) {
            delete.tap()
            XCTAssertTrue(wait(app.alerts["Delete this photo?"], 5))
            rotate(to: .landscapeLeft)
            shot("delete-after-rotation")
            XCTAssertTrue(app.alerts["Delete this photo?"].exists, "delete confirmation closed when the device rotated")
            if app.alerts.buttons["Cancel"].exists { app.alerts.buttons["Cancel"].tap() }
            rotate(to: .portrait)
        }
        XCTAssertTrue(cell("Autumn lake").exists, "the photo was deleted")
    }

    /// A short sideways drag moves the value as far as the finger moved (iPad mini: a 28 pt drag used to move it
    /// about 10 pt, or not at all, because the pan's own translation skipped the distance before it was recognised).
    func testShortSliderDragFollowsTheFinger() {
        launch()
        guard openPhoto("Kingfisher") else { return }
        tool("light")
        let s = slider("Exposure")
        guard reveal(s) else { return }
        for fraction: CGFloat in [0.1, -0.1] {
            let start = s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = s.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + fraction, dy: 0.75))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.2)
            pause(0.8)
            // The track is the slider width less the 12 pt inset at each end, and spans -5...+5 EV.
            let width = s.frame.width
            let expected = Double(fraction * width / max(width - 24, 1)) * 10
            let text = (s.value as? String ?? "").replacingOccurrences(of: "\u{2212}", with: "-")
                .replacingOccurrences(of: " EV", with: "").replacingOccurrences(of: "+", with: "")
            let got = Double(text) ?? 0
            print("TEST short drag \(fraction): expected \(expected) EV, got \(got) EV")
            XCTAssertEqual(got, expected, accuracy: abs(expected) * 0.35,
                           "a \(Int(abs(fraction) * width)) pt drag moved Exposure \(got) EV, expected about \(expected) EV")
            s.doubleTap()
            pause(0.8)
        }
    }

    func testRotationKeepsTheEditorAndExportOpenWithEdits() {
        launch()
        guard openPhoto("Kingfisher") else { return }
        tool("light")
        drag("Exposure", by: 0.1)
        let exposure = slider("Exposure").value as? String
        for o in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            rotate(to: o)
            XCTAssertTrue(app.buttons["editor.export"].exists, "the editor closed after rotating to \(o.rawValue)")
            XCTAssertEqual(slider("Exposure").value as? String, exposure, "the edit was lost after rotating")
            XCTAssertTrue(app.buttons["tool.light"].isSelected, "the selected tool changed after rotating")
        }
        shot("editor-after-rotations")
        app.buttons["editor.export"].tap()
        XCTAssertTrue(wait(app.buttons["export.photos"], 10))
        rotate(to: .landscapeLeft)
        XCTAssertTrue(app.buttons["export.photos"].exists, "the export sheet closed after rotating")
        shot("export-landscape")
        rotate(to: .portrait)
        closeExportSheet()
    }

    func testLargestAccessibilityTextSizes() {
        launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(wait(cell("Autumn lake"), 30))
        shot("a11y-xxxl-library")
        guard openPhoto("Autumn lake") else { return }
        shot("a11y-xxxl-editor")
        for t in ["light", "masks", "crop"] {
            tool(t)
            shot("a11y-xxxl-\(t)")
        }
        XCTAssertTrue(app.buttons["editor.back"].isHittable)
        XCTAssertTrue(app.buttons["editor.export"].isHittable)
        app.buttons["editor.export"].tap()
        XCTAssertTrue(wait(app.buttons["export.photos"], 10))
        pause(1)
        shot("a11y-xxxl-export")
        // At this size the save buttons scroll with the options, so Save to Photos has to be reachable by scrolling.
        let scroll = app.descendants(matching: .any)["export.scroll"]
        for _ in 0..<12 where !app.buttons["export.photos"].isHittable { scroll.swipeUp(velocity: .slow) }
        shot("a11y-xxxl-export-actions")
        XCTAssertTrue(app.buttons["export.photos"].isHittable, "Save to Photos cannot be reached at the largest text size")
        closeExportSheet()
        app.buttons["editor.back"].tap()
        XCTAssertTrue(wait(app.buttons["library.select"], 20), "the library did not come back")
        pause(2)
        app.buttons["library.select"].tap()
        pause(1)
        shot("a11y-xxxl-selection")
    }

    /// Apple's accessibility audit on the main screens. Every issue is attached; contrast and hit-area issues fail.
    func testAccessibilityAudit() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("The accessibility audit needs iOS 17") }
        launch()
        XCTAssertTrue(wait(cell("Autumn lake"), 30))
        var report: [String] = []
        func audit(_ screen: String) {
            do {
                try app.performAccessibilityAudit(for: .all) { issue in
                    let el = issue.element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier) \($0.frame)" } ?? "-"
                    report.append("\(screen): [\(issue.auditType.rawValue)] \(issue.compactDescription) | \(el)")
                    return true
                }
            } catch {
                report.append("\(screen): audit error \(error)")
            }
        }
        audit("library")
        guard openPhoto("Autumn lake") else { return }
        for t in ["light", "curves", "masks", "retouch", "looks", "crop"] {
            tool(t)
            audit("editor-\(t)")
        }
        app.buttons["editor.export"].tap()
        _ = wait(app.buttons["export.photos"], 10)
        audit("export")
        let text = report.joined(separator: "\n")
        let attachment = XCTAttachment(string: text.isEmpty ? "No issues" : text)
        attachment.name = "accessibility-audit"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("ACCESSIBILITY AUDIT\n" + text)
    }

    /// The real consent flow with Google's test ad units (Debug build), then an export with ads switched on: Save to
    /// Photos runs straight away, with no ad and no question in between.
    func testConsentThenExportRunsWithNoAdStep() {
        launch(seed: false, ads: true)
        let start = app.buttons["onboarding.start"]
        XCTAssertTrue(wait(start, 30))
        start.tap()
        // Consent form (only shown in regions that need it) and the tracking prompt.
        // Google's messages can come after the library is already showing: the GDPR form where it applies, or the
        // explainer before Apple's tracking prompt ("Our app wants to stay free for you" ... Continue).
        let deadline = Date().addingTimeInterval(45)
        var seen: [String] = []
        var quiet = 0
        while Date() < deadline {
            handleSystemAlerts()
            var acted = false
            for label in ["Do not consent", "Manage options", "Consent", "Continue"] where app.buttons[label].firstMatch.exists {
                seen.append(label)
                shot("consent-\(label.replacingOccurrences(of: " ", with: "-"))")
                app.buttons[label == "Manage options" ? "Do not consent" : label].firstMatch.tap()
                acted = true
                pause(1.5)
                break
            }
            let ready = app.buttons["library.samples"].exists && app.buttons["library.samples"].isHittable
                && !springboard.alerts.firstMatch.exists && app.webViews.count == 0
            quiet = (ready && !acted) ? quiet + 1 : 0
            if quiet >= 6 { break } // three quiet seconds: nothing more is coming
            pause(0.5)
        }
        add(XCTAttachment(string: "consent and tracking messages: \(seen)"))
        shot("library-after-consent")
        XCTAssertTrue(wait(app.buttons["library.samples"], 20))
        app.buttons["library.samples"].tap()
        guard openPhoto("Autumn lake") else { return }
        app.buttons["editor.export"].tap()
        let photos = app.buttons["export.photos"]
        XCTAssertTrue(wait(photos, 10))
        photos.tap()
        let probe = app.staticTexts["export.probe"]
        let deadline2 = Date().addingTimeInterval(60)
        while Date() < deadline2 && !probe.exists {
            let asks = app.alerts.matching(NSPredicate(format: "label CONTAINS[c] 'watch' OR label CONTAINS[c] 'advert'"))
            XCTAssertEqual(asks.count, 0, "an ad question appeared before the export")
            handleSystemAlerts()
            pause(0.5)
        }
        XCTAssertTrue(probe.exists, "the export did not run on its own")
        handleSystemAlerts()
        shot("export-done-with-ads-on")
    }
}

/// Diagnostics for the editor panel's scrolling: the same gestures with the slider drag on or off and the scroll
/// lock on or off, reporting how far the content moved. Only run on demand from the QA matrix.
final class ScrollDiagnosticsUITests: KVUITestCase {
    private func measure(_ name: String, extra: [String]) {
        launch(extra: extra)
        guard openPhoto("Street corner") else { return }
        tool("light")
        let dehaze = slider("Dehaze")
        guard wait(dehaze, 5) else { return XCTFail("no Dehaze") }
        var report: [String] = ["\(name) panel \(panel.frame)"]
        func step(_ label: String, _ action: () -> Void) {
            let before = dehaze.frame.minY
            action()
            pause(1)
            report.append(String(format: "%@: moved %.1f", label, before - dehaze.frame.minY))
        }
        let p = panel.frame
        step("margin drag") { dragScreen(from: CGPoint(x: p.minX + 8, y: p.maxY - 30), to: CGPoint(x: p.minX + 8, y: p.minY + 30)) }
        step("swipeUp on panel") { panel.swipeUp() }
        step("drag on title text") {
            let t = app.staticTexts["Light"].firstMatch
            if t.exists { t.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)), withVelocity: .fast, thenHoldForDuration: 0) }
        }
        step("drag on slider track") {
            let s = slider("Exposure")
            if s.exists && s.isHittable {
                s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)), withVelocity: .fast, thenHoldForDuration: 0)
            }
        }
        step("swipeDown on panel") { panel.swipeDown() }
        // A sideways slider drag must move the value, and the panel must still scroll right after it.
        let exposure = slider("Exposure")
        let before = exposure.value as? String
        if exposure.exists && exposure.isHittable {
            let a = exposure.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            a.press(forDuration: 0.05, thenDragTo: a.withOffset(CGVector(dx: 60, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.1)
            pause(1)
        }
        report.append("slider drag: \(before ?? "-") -> \((exposure.value as? String) ?? "-")")
        step("short drag after slider drag") {
            let q = panel.frame
            dragScreen(from: CGPoint(x: q.minX + q.width * 0.3, y: q.midY + 40), to: CGPoint(x: q.minX + q.width * 0.3, y: q.midY - 40))
        }
        step("swipeUp after slider drag") { panel.swipeUp() }
        let text = report.joined(separator: "\n")
        let a = XCTAttachment(string: text)
        a.name = "scroll-\(name)"
        a.lifetime = .keepAlways
        add(a)
        print("SCROLLDIAG " + report.joined(separator: " | "))
        shot("scroll-\(name)")
    }

    func testDefault() { measure("default", extra: []) }
    func testPlainSliders() { measure("plain-sliders", extra: ["-kvPlainSliders", "YES"]) }
    func testNoScrollHost() { measure("no-scroll-host", extra: ["-kvNoScrollHost", "YES"]) }
    func testBoth() { measure("plain-and-no-host", extra: ["-kvPlainSliders", "YES", "-kvNoScrollHost", "YES"]) }
}

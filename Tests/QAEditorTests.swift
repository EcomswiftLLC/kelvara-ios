import XCTest
import CoreImage
import ImageIO
@testable import Kelvara

/// The editor model and the library model end to end: rendering, history and versions, copy/paste and batch paste,
/// masks and retouch through the editor, crop and geometry, saving, thumbnails and leaks. Regression tests for the bugs
/// fixed in the 2026-11-30 QA pass are marked "Regression".
@MainActor
final class QAEditorTests: XCTestCase {
    var root: URL!
    var store: ProjectStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("KelvaraEditorQA-\(UUID().uuidString)")
        store = ProjectStore(root: root)
        AppActivity.set(background: false)
    }

    override func tearDown() async throws {
        AppActivity.set(background: false)
        try? FileManager.default.removeItem(at: root)
    }

    private func sample(_ name: String) throws -> Project {
        try store.importFile(at: QAFixtures.sampleURL(name), displayName: name)
    }

    private func openEditor(_ p: Project) async throws -> EditorModel {
        let model = try EditorModel(project: p, store: store)
        model.start()
        try await waitOnMain(60, "first preview") { model.preview != nil && model.original != nil && !model.isRendering }
        return model
    }

    private func settle(_ model: EditorModel) async throws {
        try await waitOnMain(60, "render to finish") { !model.isRendering }
    }

    private func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    // MARK: Rendering, histogram, before and after

    func testPreviewHistogramAndBeforeAfter() async throws {
        let model = try await openEditor(try sample("lake-autumn"))
        let preview = try XCTUnwrap(model.preview)
        XCTAssertEqual(max(preview.size.width, preview.size.height), model.previewLongSide, accuracy: 2)
        XCTAssertGreaterThan(model.histogram.total, 0)
        model.apply("Mono") { $0.color.saturation = -100 }
        try await settle(model)
        let edited = try XCTUnwrap(model.preview?.cgImage.flatMap { RGBAPixels($0, maxSide: 200) })
        let before = try XCTUnwrap(model.original?.cgImage.flatMap { RGBAPixels($0, maxSide: 200) })
        var chroma = 0.0, beforeChroma = 0.0
        for y in stride(from: 0, to: edited.height, by: 5) {
            for x in stride(from: 0, to: edited.width, by: 5) {
                let p = edited.rgb(x, y), q = before.rgb(x, y)
                chroma += abs(p.0 - p.2); beforeChroma += abs(q.0 - q.2)
            }
        }
        XCTAssertLessThan(chroma, beforeChroma * 0.1, "edited preview is not black and white")
        XCTAssertGreaterThan(beforeChroma, 1, "the before picture (original) lost its colour")
        // The original follows the crop, so before and after line up.
        model.rotateLeft()
        try await waitOnMain(30, "rotated original") {
            guard let o = model.original else { return false }
            return o.size.height > o.size.width
        }
    }

    /// Regression: the histogram froze, or stayed empty, while a mask overlay was showing, which is on by default.
    func testHistogramFollowsMaskEditsWithTheOverlayOn() async throws {
        let model = try await openEditor(try sample("lake-autumn"))
        model.tool = .masks
        XCTAssertTrue(model.showMaskOverlay)
        model.addMask(.linear)
        try await settle(model)
        let before = model.histogram
        model.updateMask("Darken") {
            $0.start = NormPoint(0.5, 0.9)
            $0.end = NormPoint(0.5, 1.0)
            $0.adjust.exposure = -3
        }
        try await settle(model)
        XCTAssertNotEqual(model.histogram, before)
    }

    // MARK: History and versions

    func testUndoRedoHistoryLimitAndVersions() async throws {
        let p = try sample("kingfisher")
        let model = try await openEditor(p)
        XCTAssertFalse(model.project.canUndo)
        for i in 1...70 { model.apply("Step \(i)") { $0.light.exposure = Double(i) / 100 } }
        XCTAssertEqual(model.project.history.count, Project.historyLimit, "history keeps the last 60 steps")
        XCTAssertEqual(model.recipe.light.exposure, 0.7, accuracy: 1e-9)
        model.undo()
        XCTAssertEqual(model.recipe.light.exposure, 0.69, accuracy: 1e-9)
        model.redo()
        XCTAssertEqual(model.recipe.light.exposure, 0.7, accuracy: 1e-9)
        model.jump(to: 0)
        XCTAssertFalse(model.project.canUndo)
        model.jump(to: model.project.history.count - 1)
        // A new edit after undo drops the redo branch.
        model.undo()
        model.apply("Branch") { $0.light.contrast = 30 }
        XCTAssertFalse(model.project.canRedo)

        model.saveVersion(named: "  Warm version  ")
        XCTAssertEqual(model.project.versions.first?.name, "Warm version")
        let version = try XCTUnwrap(model.project.versions.first)
        model.apply("Reset") { $0 = EditRecipe() }
        model.restoreVersion(version)
        XCTAssertEqual(model.recipe, version.recipe)
        XCTAssertEqual(model.project.history.last?.label, "Restored Warm version", "restoring is a history step")
        model.saveVersion(named: "")
        XCTAssertEqual(model.project.versions.first?.name, "Version 2")
        model.deleteVersion(version)
        XCTAssertEqual(model.project.versions.map(\.name), ["Version 2"])
        model.flush()
        let saved = try XCTUnwrap(store.load(p.id))
        XCTAssertEqual(saved.recipe, model.recipe)
        XCTAssertEqual(saved.versions.map(\.name), ["Version 2"])
        XCTAssertEqual(saved.history.count, model.project.history.count)
    }

    // MARK: Copy, paste and batch sync

    func testCopyPasteInTheEditorAndBatchPasteInTheLibrary() async throws {
        let a = try sample("lake-autumn")
        let library = LibraryModel(store: store)
        var targets: [Project] = []
        for s in SamplePhotos.all where s.file != "lake-autumn" && s.ext == "jpg" { targets.append(try sample(s.file)) }
        for _ in 0..<5 { targets.append(try store.duplicate(targets[0])) }
        library.reload()
        XCTAssertEqual(library.projects.count, 12)

        let source = try await openEditor(a)
        source.apply("Look") { r in
            r.color.saturation = -60; r.light.contrast = 25
            r.geometry.quarterTurns = 1
            r.masks = [MaskLayer(name: "R", kind: .radial)]
        }
        source.copyEdits(groups: EditGroup.defaultSelection)
        XCTAssertEqual(EditClipboard.shared.recipe?.color.saturation, -60)

        // Paste in another photo's editor: the chosen groups only (no crop, no masks by default).
        let other = try await openEditor(targets[0])
        other.apply("Own exposure") { $0.light.exposure = 0.3 }
        other.pasteEdits()
        XCTAssertEqual(other.recipe.color.saturation, -60)
        XCTAssertEqual(other.recipe.light.contrast, 25)
        XCTAssertEqual(other.recipe.geometry.quarterTurns, 0, "crop is not pasted unless chosen")
        XCTAssertTrue(other.recipe.masks.isEmpty, "masks are not pasted unless chosen")

        // Batch: paste onto 11 photos from the library, then every one is saved and gets a new thumbnail.
        let ids = Set(library.projects.filter { $0.id != a.id }.map(\.id))
        XCTAssertEqual(ids.count, 11)
        let thumbsBefore = Dictionary(uniqueKeysWithValues: ids.map { ($0, modified(store.thumbnailURL($0))) })
        let revision = library.thumbRevision
        library.pasteEdits(to: ids)
        XCTAssertEqual(library.noticeMessage, "Edits pasted to 11 photos")
        for id in ids {
            XCTAssertEqual(store.load(id)?.recipe.color.saturation, -60, "batch paste not saved")
        }
        try await waitOnMain(60, "thumbnails after batch paste") { library.thumbRevision >= revision + 11 }
        for id in ids {
            XCTAssertNotEqual(modified(store.thumbnailURL(id)), thumbsBefore[id] ?? nil, "thumbnail not redrawn after paste")
        }
    }

    // MARK: Masks and retouch through the editor

    func testEveryMaskTypeThroughTheEditor() async throws {
        let portrait = try await openEditor(try sample("portrait-man"))
        portrait.tool = .masks
        for kind in [MaskKind.linear, .radial, .brush] {
            portrait.addMask(kind)
            XCTAssertEqual(portrait.selectedMask?.kind, kind)
            portrait.updateMask("Exposure") { $0.adjust.exposure = 0.8 }
        }
        // Paint with the brush, as the canvas does.
        portrait.beginStroke(at: NormPoint(0.2, 0.8))
        for i in 1...30 { portrait.continueStroke(to: NormPoint(0.2 + Double(i) * 0.01, 0.8)) }
        portrait.endStroke()
        XCTAssertEqual(portrait.selectedMask?.strokes.count, 1)
        XCTAssertGreaterThan(portrait.selectedMask?.strokes.first?.points.count ?? 0, 10)
        var autoKinds: [MaskKind] = []
        for kind in [MaskKind.subject, .background] {
            let before = portrait.recipe.masks.count
            portrait.addMask(kind)
            try await waitOnMain(120, "\(kind) mask") { portrait.busyMessage == nil && (portrait.recipe.masks.count > before || portrait.errorMessage != nil) }
            if let message = portrait.errorMessage, !QAEnvironment.visionSegmentationWorks {
                // The simulator's Vision finds no subject; the editor must then say so and add nothing.
                QAReport.add("DEVICE-ONLY \(kind) mask through the editor (simulator: \(message))")
                XCTAssertTrue(message.contains("subject"), message)
                XCTAssertEqual(portrait.recipe.masks.count, before, "\(kind): a mask was added although no subject was found")
                portrait.errorMessage = nil
                continue
            }
            XCTAssertNil(portrait.errorMessage, "\(kind) mask: \(portrait.errorMessage ?? "")")
            let layer = try XCTUnwrap(portrait.recipe.masks.last)
            XCTAssertEqual(layer.kind, kind)
            let file = try XCTUnwrap(layer.autoMaskFile)
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.maskURL(portrait.project.id, file: file).path))
            autoKinds.append(kind)
        }
        XCTAssertEqual(portrait.recipe.masks.map(\.kind), [.linear, .radial, .brush] + autoKinds)
        let count = portrait.recipe.masks.count
        portrait.duplicateSelectedMask()
        XCTAssertEqual(portrait.recipe.masks.count, count + 1)
        portrait.deleteSelectedMask()
        XCTAssertEqual(portrait.recipe.masks.count, count)
        // Closing keeps every mask file in use.
        portrait.flush()
        for layer in portrait.recipe.masks {
            if let f = layer.autoMaskFile {
                XCTAssertTrue(FileManager.default.fileExists(atPath: store.maskURL(portrait.project.id, file: f).path), "mask file pruned")
            }
        }

        let lake = try await openEditor(try sample("lake-autumn"))
        lake.addMask(.sky)
        try await waitOnMain(60, "sky mask") { lake.busyMessage == nil && (!lake.recipe.masks.isEmpty || lake.errorMessage != nil) }
        XCTAssertNil(lake.errorMessage)
        XCTAssertEqual(lake.recipe.masks.first?.kind, .sky)
    }

    func testRetouchSpotsAndSkinThroughTheEditor() async throws {
        let model = try await openEditor(try sample("portrait-woman"))
        model.tool = .retouch
        try await Task.sleep(nanoseconds: 1_500_000_000) // the Remove tool's search pixels are prepared in the background
        for mode in RetouchMode.allCases {
            model.retouchMode = mode
            model.addSpot(at: NormPoint(0.3, 0.85))
        }
        XCTAssertEqual(model.recipe.retouch.spots.map(\.mode), [.heal, .clone, .remove])
        for spot in model.recipe.retouch.spots {
            let r = spot.radius
            XCTAssertTrue((r...(1 - r)).contains(spot.source.x) || model.project.aspect < 1, "source patch leaves the photo")
            XCTAssertNotEqual(spot.source, spot.center, "\(spot.mode) copies the spot onto itself")
        }
        let clone = model.recipe.retouch.spots[1]
        model.moveSpotSource(clone.id, to: NormPoint(2, -1), live: false)
        let moved = try XCTUnwrap(model.recipe.retouch.spots.first { $0.id == clone.id })
        XCTAssertTrue((0...1).contains(moved.source.x) && (0...1).contains(moved.source.y), "dragging the source off the photo is clamped")
        model.removeLastSpot()
        XCTAssertEqual(model.recipe.retouch.spots.count, 2)
        model.ensureFaces()
        try await waitOnMain(60, "faces") { model.project.faces != nil }
        XCTAssertFalse(model.project.faces?.isEmpty ?? true, "no face found in the portrait")
    }

    // MARK: Crop, rotate, straighten, flip

    func testCropRotateStraightenFlipAndExportSize() async throws {
        let p = try sample("kingfisher")
        let model = try await openEditor(p)
        model.tool = .crop
        model.setAspect(.square)
        var s = ExportSettings()
        s.longEdge = nil
        var out = Exporter.outputSize(for: model.project, settings: s)
        XCTAssertEqual(out.width, out.height, accuracy: 1, "1:1 crop is not square")
        model.setAspect(.sixteenNine)
        out = Exporter.outputSize(for: model.project, settings: s)
        XCTAssertEqual(out.width / out.height, 16.0 / 9.0, accuracy: 0.01)
        model.rotateLeft()
        XCTAssertEqual(model.recipe.geometry.quarterTurns, 3)
        out = Exporter.outputSize(for: model.project, settings: s)
        XCTAssertGreaterThan(out.height, out.width, "a landscape photo turned 90 degrees is portrait")
        model.apply("Straighten") { $0.geometry.straighten = 7.5 }
        model.flipHorizontal()
        let url = try Exporter.export(model.project, settings: s, store: store)
        let size = try XCTUnwrap(QAFixtures.pixelSize(of: url))
        XCTAssertEqual(size, Exporter.outputSize(for: model.project, settings: s))
        model.resetGeometry()
        XCTAssertEqual(model.recipe.geometry, GeometrySettings())
    }

    /// Regression: after a quarter turn, Flip mirrored the photo upside down instead of left to right, kept the
    /// straightening tilt the wrong way and left the crop on the other side.
    func testRegressionFlipMirrorsWhatIsOnScreen() {
        let size = CGSize(width: 4000, height: 3000)
        let points = [NormPoint(0.1, 0.2), NormPoint(0.8, 0.3), NormPoint(0.45, 0.9), NormPoint(0.5, 0.5)]
        for turns in 0..<4 {
            for straighten in [0.0, 6.0, -11.0] {
                var g = GeometrySettings()
                g.quarterTurns = turns
                g.straighten = straighten
                g.crop = NormRect(x: 0.1, y: 0.15, width: 0.6, height: 0.7)
                let before = GeometryMath(sourceSize: size, settings: g)
                let after = GeometryMath(sourceSize: size, settings: g.mirroredHorizontally())
                for p in points {
                    let a = before.forward(p), b = after.forward(p)
                    XCTAssertEqual(b.x, 1 - a.x, accuracy: 1e-6, "turns \(turns), straighten \(straighten): not mirrored left to right")
                    XCTAssertEqual(b.y, a.y, accuracy: 1e-6, "turns \(turns), straighten \(straighten): moved up or down")
                }
                // Flipping twice is no change (crop within floating-point rounding).
                let twice = g.mirroredHorizontally().mirroredHorizontally()
                XCTAssertEqual(twice.crop.x, g.crop.x, accuracy: 1e-9)
                var same = twice
                same.crop.x = g.crop.x
                XCTAssertEqual(same, g)
            }
        }
    }

    // MARK: Saving and thumbnails

    /// Regression: a slider whose drag iOS cancelled (a call, Control Center) never reported its end, and closing the
    /// editor saved the edits without the value on screen.
    func testRegressionFlushSavesTheValueOnScreen() async throws {
        let p = try sample("street-sign")
        let model = try await openEditor(p)
        model.editing(true, label: "Exposure")
        model.setLive { $0.light.exposure = 1.25 }
        // No editing(false): the gesture was cancelled.
        model.flush()
        XCTAssertEqual(model.project.recipe.light.exposure, 1.25)
        XCTAssertEqual(store.load(p.id)?.recipe.light.exposure, 1.25, "the value on screen was not saved")
        XCTAssertTrue(model.project.canUndo, "the change is one undo step")
    }

    /// Regression: closing the editor releases it at once, and the library was then never told about the new thumbnail.
    func testRegressionThumbnailUpdatesWhenTheEditorIsReleasedOnClose() async throws {
        let p = try sample("tabby-cat")
        let library = LibraryModel(store: store)
        var model: EditorModel? = try await openEditor(p)
        model?.onThumbnail = { [weak library] in library?.thumbnailsChanged() }
        let revision = library.thumbRevision
        model?.apply("Mono") { $0.color.saturation = -100 }
        model?.flush()
        model = nil
        try await waitOnMain(30, "thumbnail written after the editor closed") { library.thumbRevision > revision }
    }

    /// Regression: the library's own Copy reused the groups ticked in the editor's last Copy sheet.
    func testLibraryCopyUsesTheDefaultGroups() throws {
        let p = try sample("tabby-cat")
        EditClipboard.shared.groups = [.geometry]
        LibraryModel(store: store).copyEdits(from: p)
        XCTAssertEqual(EditClipboard.shared.groups, EditGroup.defaultSelection)
    }

    /// Regression: the library re-read a photo's thumbnail before the editor had written the new one, so it kept
    /// showing the old picture after editing.
    func testRegressionLibraryShowsTheNewThumbnailAfterEditing() async throws {
        let p = try sample("tabby-cat")
        let library = LibraryModel(store: store)
        let oldThumb = try XCTUnwrap(library.thumbnail(for: p.id))
        let model = try await openEditor(p)
        model.onChange = { [weak library] in library?.updated($0) }
        model.onThumbnail = { [weak library] in library?.thumbnailsChanged() }
        let revision = library.thumbRevision
        model.apply("Mono") { $0.color.saturation = -100 }
        model.flush()
        try await waitOnMain(30, "thumbnail written") { library.thumbRevision > revision }
        let newThumb = try XCTUnwrap(library.thumbnail(for: p.id))
        let a = try XCTUnwrap(oldThumb.cgImage.flatMap { RGBAPixels($0, maxSide: 64) })
        let b = try XCTUnwrap(newThumb.cgImage.flatMap { RGBAPixels($0, maxSide: 64) })
        var chromaOld = 0.0, chromaNew = 0.0
        for y in 0..<b.height { for x in 0..<b.width {
            chromaOld += abs(a.rgb(x, y).0 - a.rgb(x, y).2)
            chromaNew += abs(b.rgb(x, y).0 - b.rgb(x, y).2)
        } }
        XCTAssertLessThan(chromaNew, chromaOld * 0.2, "the library still shows the old thumbnail")
    }

    /// Regression: leaving the app made the editor draw a thumbnail in the background, where iOS refuses GPU work, so
    /// a failed (black) render could replace a good thumbnail. It is now drawn when the app is back.
    func testRegressionNoThumbnailIsDrawnInTheBackground() async throws {
        let p = try sample("historic-building")
        let model = try await openEditor(p)
        var written = 0
        model.onThumbnail = { written += 1 }
        let thumb = store.thumbnailURL(p.id)
        let before = modified(thumb)
        AppActivity.set(background: true)
        XCTAssertFalse(Renderer.shared.writeThumbnail(for: model.project, store: store), "a thumbnail was drawn in the background")
        model.apply("Warm") { $0.color.temperature = 50 }
        model.flush()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(modified(thumb), before, "a thumbnail was written while in the background")
        XCTAssertEqual(written, 0)
        AppActivity.set(background: false)
        model.becameActive()
        try await waitOnMain(30, "thumbnail after returning") { written > 0 }
        XCTAssertNotEqual(modified(thumb), before)
        let files = try FileManager.default.contentsOfDirectory(atPath: store.folder(p.id).path)
        XCTAssertFalse(files.contains { $0.hasSuffix(".tmp") }, "a temporary thumbnail file was left behind")
    }

    /// Regression: deleting a LUT deleted its file, silently removing the look from every other photo that used it.
    func testRegressionDeletingALUTKeepsItForPhotosThatUseIt() throws {
        let luts = LUTLibrary(folder: root.appendingPathComponent("LUTs"))
        luts.isReferenced = { [store] id in store!.anyProjectMentions(id) }
        let cube = root.appendingPathComponent("Teal.cube")
        try ("LUT_3D_SIZE 2\n" + String(repeating: "0.2 0.5 0.5\n", count: 8)).write(to: cube, atomically: true, encoding: .utf8)
        let used = try luts.importLUT(from: cube)
        let unused = try luts.importLUT(from: cube)
        var p = try sample("lake-autumn")
        var r = EditRecipe()
        r.look.lutID = used.id
        p.commit(r, label: "LUT")
        try store.save(p)
        luts.remove(used.id)
        luts.remove(unused.id)
        XCTAssertTrue(luts.entries.isEmpty, "removed LUTs still listed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: luts.fileURL(used.id).path), "a LUT in use lost its file")
        XCTAssertNotNil(luts.lut(id: used.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: luts.fileURL(unused.id).path), "an unused LUT file was kept")
        XCTAssertNil(LUTLibrary(folder: root.appendingPathComponent("LUTs")).entries.first, "the removal was not saved")
    }

    // MARK: Leaks

    func testEditorAndLibraryModelsAreReleased() async throws {
        weak var weakModel: EditorModel?
        weak var weakLibrary: LibraryModel?
        do {
            let library = LibraryModel(store: store)
            let p = try sample("kingfisher")
            let model = try await openEditor(p)
            model.onChange = { [weak library] in library?.updated($0) }
            model.onThumbnail = { [weak library] in library?.thumbnailsChanged() }
            model.tool = .looks
            model.apply("Edit") { $0.light.clarity = 30 }
            model.addMask(.radial)
            model.flush()
            weakModel = model
            weakLibrary = library
        }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertNil(weakModel, "EditorModel leaked")
        XCTAssertNil(weakLibrary, "LibraryModel leaked")
    }
}

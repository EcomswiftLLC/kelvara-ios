import XCTest
import CoreImage
import UIKit
@testable import Kelvara

/// Text, stickers, drawing, blur, cut-out and frame.
final class DesignTests: XCTestCase {
    /// RGBA bytes of an image, row 0 = top row.
    private func rgba(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(
                data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return data
    }

    /// Difference between the brightest and darkest red value in a small window around a point.
    private func windowRange(_ image: CGImage, at point: CGPoint, half: Int = 3) -> Int {
        let w = image.width, h = image.height
        let px = rgba(image)
        var lo = 255, hi = 0
        let cx = Int(point.x.rounded()), cy = Int(point.y.rounded())
        for y in max(0, cy - half)...min(h - 1, cy + half) {
            for x in max(0, cx - half)...min(w - 1, cx + half) {
                let value = Int(px[(y * w + x) * 4])
                lo = min(lo, value)
                hi = max(hi, value)
            }
        }
        return hi - lo
    }

    /// 200 x 100 grey picture with a 40 x 40 checkerboard whose centre is at (60, 40) from the top left.
    private func makeCheckerSource() -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100), format: format).image { ctx in
            UIColor(white: 0.5, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            for row in 0..<10 {
                for col in 0..<10 {
                    ((row + col) % 2 == 0 ? UIColor.black : UIColor.white).setFill()
                    ctx.fill(CGRect(x: 40 + col * 4, y: 20 + row * 4, width: 4, height: 4))
                }
            }
        }.cgImage!
    }

    private func render(_ source: CGImage, _ state: DesignState) throws -> CGImage {
        let ci = DesignPipeline.shared.render(source: CIImage(cgImage: source), mask: nil, state: state)
        return try XCTUnwrap(DesignPipeline.shared.cgImage(ci))
    }

    func testAnUntouchedDesignKeepsTheSize() throws {
        let out = try render(makeCheckerSource(), DesignState())
        XCTAssertEqual(out.width, 200)
        XCTAssertEqual(out.height, 100)
    }

    func testFrameAddsCanvasAndBorder() throws {
        var state = DesignState()
        state.frame.fit = .square
        var out = try render(makeCheckerSource(), state)
        XCTAssertEqual(out.width, out.height)
        state.frame.border = 10
        out = try render(makeCheckerSource(), state)
        XCTAssertEqual(out.width, 240)
    }

    /// A stroke painted on the framed picture lands on the same pixels of the photo.
    func testBlurLandsWhereItWasPaintedWithAFrameAndBorder() throws {
        var state = DesignState()
        state.frame.fit = .portrait45
        state.frame.blurFill = false
        state.frame.fillHex = 0x808080
        state.frame.borderHex = 0x808080
        state.frame.border = 5
        let source = makeCheckerSource()
        let size = CGSize(width: 200, height: 100)
        let before = try render(source, state)
        let layout = StrokeSpace.frameLayout(content: size, frame: state.frame)
        let centre = CGPoint(x: layout.content.minX + 60, y: layout.content.minY + 40)
        let onSource = StrokeSpace.sourcePoint(CGPoint(x: centre.x / layout.canvas.width, y: centre.y / layout.canvas.height),
                                               source: size, frame: state.frame)
        XCTAssertEqual(onSource.x, 0.30, accuracy: 0.01)
        XCTAssertEqual(onSource.y, 0.40, accuracy: 0.01)
        state.blurStrength = 100
        state.blurs = [BlurStroke(points: [onSource], width: 0.25, mode: .blur)]
        let after = try render(source, state)
        XCTAssertGreaterThan(windowRange(before, at: centre), 120, "sharp before")
        XCTAssertLessThan(windowRange(after, at: centre), 60, "blurred after")
        let corner = CGPoint(x: 6, y: 6)
        XCTAssertEqual(windowRange(before, at: corner), windowRange(after, at: corner))
    }

    func testStrokeSpaceMapsFramedPointsBackToThePhoto() {
        let source = CGSize(width: 200, height: 100)
        let identity = StrokeSpace.sourcePoint(CGPoint(x: 0.25, y: 0.75), source: source, frame: FrameState())
        XCTAssertEqual(identity.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(identity.y, 0.75, accuracy: 0.001)
        var frame = FrameState()
        frame.fit = .square
        XCTAssertEqual(StrokeSpace.sourcePoint(CGPoint(x: 0.5, y: 0.25), source: source, frame: frame).y, 0, accuracy: 0.001)
        XCTAssertEqual(StrokeSpace.sourcePoint(CGPoint(x: 0.5, y: 0.75), source: source, frame: frame).y, 1, accuracy: 0.001)
        XCTAssertEqual(StrokeSpace.sourceWidth(0.1, source: source, frame: frame), 0.2, accuracy: 0.001)
    }

    func testBlurStrengthNeverFallsBelowTheFloor() throws {
        let source = makeCheckerSource()
        var zero = DesignState()
        zero.blurStrength = 0
        zero.blurs = [BlurStroke(points: [CGPoint(x: 0.30, y: 0.40)], width: 0.25, mode: .blur)]
        var floor = zero
        floor.blurStrength = DesignPipeline.minBlurStrength
        let centre = CGPoint(x: 60, y: 40)
        let atZero = windowRange(try render(source, zero), at: centre)
        XCTAssertEqual(atZero, windowRange(try render(source, floor), at: centre))
        XCTAssertLessThan(atZero, windowRange(try render(source, DesignState()), at: centre))
    }

    @MainActor
    func testUndoRedoAndOverlays() throws {
        let data = try XCTUnwrap(ImageCodec.encode(makeCheckerSource(), format: .jpeg))
        let model = DesignModel(photo: try XCTUnwrap(PhotoLoader.load(data: data)))
        XCTAssertFalse(model.hasEdits)
        model.addText()
        XCTAssertEqual(model.selectedTextStyle?.text, "Your text")
        model.duplicateSelected()
        XCTAssertEqual(model.state.overlays.count, 2)
        model.deleteSelected()
        model.undo()
        XCTAssertEqual(model.state.overlays.count, 2)
        model.redo()
        XCTAssertEqual(model.state.overlays.count, 1)
    }

    /// The exported file carries the frame and the overlays, and never the photo's location.
    @MainActor
    func testExportIncludesTheDesign() async throws {
        let gps: [String: Any] = [kCGImagePropertyGPSDictionary as String: [
            kCGImagePropertyGPSLatitude as String: 48.85, kCGImagePropertyGPSLatitudeRef as String: "N",
        ] as [String: Any]]
        let data = try XCTUnwrap(ImageCodec.encode(makeCheckerSource(), format: .jpeg, quality: 0.9, properties: gps))
        let model = DesignModel(photo: try XCTUnwrap(PhotoLoader.load(data: data)))
        model.commit { $0.frame.fit = .square }
        model.addSticker(.star, colorHex: 0xE9B872)
        let item = try await model.renderExport(options: DesignExportOptions()).get()
        let decoded = try XCTUnwrap(PhotoLoader.decode(item.data, maxPixel: 1000))
        XCTAssertEqual(decoded.width, 200)
        XCTAssertEqual(decoded.height, 200)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(item.data as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        XCTAssertNil(properties?[kCGImagePropertyGPSDictionary as String])
    }

    /// Every sticker is our own drawing: it has a name, stays on its board and belongs to one group.
    func testStickerDrawings() {
        XCTAssertEqual(Set(StickerShape.allCases.map(\.title)).count, StickerShape.allCases.count)
        for shape in StickerShape.allCases {
            let box = shape.drawing.boundingRect
            XCTAssertFalse(box.isEmpty && !shape.isLine, "\(shape) draws nothing")
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 100, height: 100).contains(box), "\(shape) leaves the board: \(box)")
            XCTAssertGreaterThan(max(box.width, box.height), 40, "\(shape) is too small")
        }
        for group in StickerShape.Category.allCases {
            XCTAssertGreaterThanOrEqual(StickerShape.allCases.filter { $0.category == group }.count, 7, group.rawValue)
        }
    }

    /// A sticker reaches the exported picture in its own color.
    @MainActor
    func testStickerIsDrawnIntoTheExport() async throws {
        let data = try XCTUnwrap(ImageCodec.encode(makeCheckerSource(), format: .png, quality: 1, properties: [:]))
        let model = DesignModel(photo: try XCTUnwrap(PhotoLoader.load(data: data)))
        let plain = try await model.renderExport(options: DesignExportOptions()).get()
        model.addSticker(.block, colorHex: 0xE9B872)
        let stickered = try await model.renderExport(options: DesignExportOptions()).get()
        XCTAssertNotEqual(plain.data, stickered.data)
    }

    func testEverySwatchHasASpokenName() {
        let names = Swatches.colors.map { Swatches.name(for: $0) }
        XCTAssertFalse(names.contains("Custom color"))
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(Swatches.name(for: 0x123456), "Custom color")
    }

    func testToolsAndErrorsHaveWords() {
        for tool in DesignTool.allCases {
            XCTAssertNotNil(UIImage(systemName: tool.symbol), "Missing SF Symbol \(tool.symbol)")
        }
        for error in [DesignExportError.cutoutFailed, .renderFailed, .overlaysFailed, .encodeFailed] {
            XCTAssertFalse(error.message.isEmpty)
        }
    }
}

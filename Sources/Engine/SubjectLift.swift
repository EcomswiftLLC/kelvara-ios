import CoreImage

/// The editor's subject finder, in the shapes the text editor and the ID photo tool need.
extension AutoMasks {
    private static let liftContext = CIContext(options: [.cacheIntermediates: false])

    /// The subject mask (white is the subject) at the size of `image`, ready for Core Image. Nil if nothing was found.
    static func subjectImage(for image: CGImage) async -> CIImage? {
        await Task.detached(priority: .userInitiated) { () -> CIImage? in
            guard let mask = try? subjectMask(for: image) else { return nil }
            // No color matching: the grey values are the mask.
            let ci = CIImage(cgImage: mask, options: [.colorSpace: NSNull()])
            return ci.transformed(by: CGAffineTransform(scaleX: CGFloat(image.width) / ci.extent.width,
                                                        y: CGFloat(image.height) / ci.extent.height))
        }.value
    }

    /// The subject on a transparent background, at the size of `image`. Nil if nothing was found.
    static func cutout(_ image: CGImage) async -> CGImage? {
        guard let mask = await subjectImage(for: image) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let source = CIImage(cgImage: image)
            let clear = CIImage(color: .clear).cropped(to: source.extent)
            let out = source.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask,
            ])
            return liftContext.createCGImage(out, from: source.extent)
        }.value
    }
}

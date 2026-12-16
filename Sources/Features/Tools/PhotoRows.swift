import SwiftUI
import UIKit

// Shared pieces for the batch tools (Compress, Resize, Convert): small thumbnails, a list row and size wording.

/// Small thumbnails for photo lists, made once in the background so a list of large photos stays light in memory.
@MainActor
final class PhotoListThumbnails: ObservableObject {
    @Published private(set) var images: [UUID: UIImage] = [:]

    func prepare(_ photos: [LoadedPhoto], maxPixel: Int = 168) async {
        let keep: Set<UUID> = Set(photos.map { $0.id })
        images = images.filter { keep.contains($0.key) }
        let missing: [LoadedPhoto] = photos.filter { images[$0.id] == nil }
        for photo in missing {
            let limit: Int = maxPixel
            // The small copy is decoded straight from the file data in the background, never as a full-size bitmap on the main thread.
            let small: CGImage? = await Task.detached(priority: .utility) { () -> CGImage? in
                photo.thumbnail(maxPixel: limit)
            }.value
            if Task.isCancelled { return }
            if let small {
                images[photo.id] = UIImage(cgImage: small)
            }
        }
    }
}

/// One line under a tool's photo list when some photos are bigger than the tools work on. Shows nothing otherwise.
struct PhotoCapNote: View {
    let photos: [LoadedPhoto]

    var body: some View {
        if photos.contains(where: { $0.isDownscaled }) {
            Text("Photos larger than \(PhotoLoader.batchMaxPixel) px on the long side are scaled down to \(PhotoLoader.batchMaxPixel) px before they are processed.")
                .font(KV.Font.caption)
                .foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One photo in a tool's list: thumbnail, name, a detail line and an optional result line.
struct PhotoListRow: View {
    enum Tone { case neutral, good, warning }

    let thumbnail: UIImage?
    let title: String
    let detail: String
    var result: String? = nil
    var tone: Tone = .neutral
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: KV.Space.m) {
            thumbnailView
            textBlock
            Spacer(minLength: 0)
            removeButton
        }
        .padding(.vertical, KV.Space.s + 2)
    }

    private var thumbnailView: some View {
        ZStack {
            Rectangle().fill(KV.Palette.raised)
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView().tint(KV.Palette.ash)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: KV.Radius.chip, style: .continuous))
        .accessibilityHidden(true)
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(KV.Font.body)
                .foregroundStyle(KV.Palette.paper)
                .lineLimit(1)
            Text(detail)
                .font(KV.Font.caption)
                .foregroundStyle(KV.Palette.ash)
                .fixedSize(horizontal: false, vertical: true)
            if let result {
                Text(result)
                    .font(KV.Font.label)
                    .foregroundStyle(resultColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var removeButton: some View {
        if let onRemove {
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(KV.Font.label)
                    .foregroundStyle(KV.Palette.ash)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove \(title)"))
        }
    }

    private var resultColor: Color {
        switch tone {
        case .neutral: return KV.Palette.paper
        case .good: return KV.Palette.tungsten
        case .warning: return KV.Palette.danger
        }
    }
}

/// Plain wording for file size changes, shared by the batch tools.
enum PhotoListText {
    /// "4.2 MB to 780 KB, 81% smaller"
    static func sizeChange(from before: Int, to after: Int) -> String {
        let base = "\(ByteText.string(before)) to \(ByteText.string(after))"
        guard before > 0 else { return base }
        let change: Int = Int(((1 - Double(after) / Double(before)) * 100).rounded())
        if change > 0 { return base + ", \(change)% smaller" }
        if change < 0 { return base + ", \(-change)% larger" }
        return base + ", about the same size"
    }

    /// "4032 × 3024"
    static func pixels(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }

    static func photoCount(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count) photos"
    }
}

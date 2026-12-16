import SwiftUI
import PhotosUI

/// Enhance: choose one photo for the workspace, or several to run the same enhancement on all of them.
struct EnhanceHome: View {
    var initial: [ToolPhoto] = []
    var onClose: () -> Void

    /// Largest number of photos in one run.
    static let maxBatch = 30

    @State private var assets: [PhotoAsset] = []
    @State private var items: [PhotosPickerItem] = []
    @State private var opening = false
    @State private var failed = 0

    var body: some View {
        Group {
            if assets.count == 1 {
                EnhanceView(asset: assets[0], onClose: onClose)
            } else if assets.count > 1 {
                BatchView(assets: assets, onClose: onClose)
            } else {
                chooser
            }
        }
        .task {
            if assets.isEmpty && !initial.isEmpty { open(initial) }
        }
        .onChangeCompat(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            items = []
            opening = true
            Task {
                var photos: [ToolPhoto] = []
                for (index, item) in picked.enumerated() {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        photos.append(ToolPhoto(data: data, name: index == 0 ? "Photo" : "Photo \(index + 1)"))
                    }
                }
                open(photos, unread: picked.count - photos.count)
            }
        }
    }

    private var chooser: some View {
        NavigationStack {
            ToolScreen(
                title: "Enhance",
                subtitle: ModelKind.supportedBySystem
                    ? "Upscale, unblur, remove noise, sharpen faces, colorize and repair old photos. It all runs on your device."
                    : "Unblur, sharpen faces and repair old photos. It all runs on your device."
            ) {
                if opening {
                    HStack(spacing: KV.Space.s) {
                        ProgressView().tint(KV.Palette.tungsten)
                        Text("Opening your photos").font(KV.Font.callout).foregroundStyle(KV.Palette.ash)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    VStack(spacing: KV.Space.m) {
                        PhotosPicker(selection: $items, maxSelectionCount: Self.maxBatch, matching: .images) {
                            PickPhotosPrompt(title: "Choose photos",
                                             detail: "One photo to compare before and after, or up to \(Self.maxBatch) with the same enhancement.",
                                             systemImage: "wand.and.stars")
                        }
                        .buttonStyle(.plain)
                        MoreSources(limit: Self.maxBatch, samples: ToolSample.repairs, oneSample: true) { open($0) }
                        if failed > 0 {
                            Text(failed == 1 ? "1 file could not be opened as a photo." : "\(failed) files could not be opened as photos.")
                                .font(KV.Font.callout).foregroundStyle(KV.Palette.danger)
                        }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: onClose).accessibilityIdentifier("tool.close")
                }
            }
        }
    }

    private func open(_ photos: [ToolPhoto], unread: Int = 0) {
        opening = true
        let list = Array(photos.prefix(Self.maxBatch))
        Task {
            let made = await Task.detached(priority: .userInitiated) {
                list.compactMap { PhotoAsset.from(data: $0.data, title: $0.name) }
            }.value
            opening = false
            failed = unread + list.count - made.count
            assets = made
        }
    }
}

import SwiftUI
import StoreKit
import UIKit

/// Export for one photo or a batch. One rewarded ad (if one is ready) covers the whole export; with no ad the export
/// simply goes ahead. Editing never needs an ad.
struct ExportSheet: View {
    let projects: [Project]
    @State private var settings = ExportSettings.load()
    @State private var working = false
    @State private var progress: Double = 0
    @State private var errorText: String?
    @State private var doneText: String?
    @State private var shareItems: ShareBatch?
    @State private var filesItems: ShareBatch?
    @State private var cancelled = false
    #if DEBUG
    /// UI tests read what was written (`-kvExportProbe YES`): format, pixel size, bit depth and whether it decodes.
    @State private var probe = ""
    #endif
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview

    private enum Destination { case photos, share, files }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KV.Space.l) {
                    KVHeader(title: projects.count == 1 ? "Export photo" : "Export \(projects.count) photos",
                             subtitle: sizeLine, size: 28)
                    group("Format") {
                        FlowLayout(spacing: KV.Space.s) {
                            ForEach(ExportFormat.allCases) { f in
                                KVChip(title: f.title, selected: settings.format == f) { settings.format = f }
                                    .accessibilityIdentifier("export.format.\(f.rawValue)")
                            }
                        }
                        if settings.format.isLossy {
                            KVSlider(title: "Quality", value: $settings.quality, range: 0.5...1, neutral: 0.92, step: 0.01, format: Formats.percent)
                        }
                        if settings.format.supportsSixteenBit {
                            Toggle("16 bits per channel", isOn: $settings.sixteenBit)
                                .tint(KV.Palette.tungsten).frame(minHeight: 44)
                            if settings.sixteenBit {
                                Text("Photos larger than 50 MP are saved with 8 bits per channel to stay within the device's memory.")
                                    .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    group("Size") {
                        FlowLayout(spacing: KV.Space.s) {
                            ForEach(ExportSettings.sizeOptions, id: \.self) { edge in
                                KVChip(title: ExportSettings.sizeTitle(edge), selected: settings.longEdge == edge) { settings.longEdge = edge }
                            }
                        }
                    }
                    group("Color space") {
                        FlowLayout(spacing: KV.Space.s) {
                            ForEach(ExportColorSpace.allCases) { c in
                                KVChip(title: c.title, selected: settings.colorSpace == c) { settings.colorSpace = c }
                            }
                        }
                        Text("Display P3 keeps the wider colors of iPhone and iPad screens. sRGB is safest for the web.")
                            .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    group("Metadata") {
                        Toggle("Keep camera data (EXIF)", isOn: $settings.keepMetadata)
                            .tint(KV.Palette.tungsten).frame(minHeight: 44)
                        Toggle("Remove location", isOn: $settings.removeLocation)
                            .tint(KV.Palette.tungsten).frame(minHeight: 44)
                            .disabled(!settings.keepMetadata)
                    }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .font(KV.Font.callout).foregroundStyle(KV.Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let doneText {
                        Label(doneText, systemImage: "checkmark.circle")
                            .font(KV.Font.callout).foregroundStyle(KV.Palette.success)
                    }
                    #if DEBUG
                    if !probe.isEmpty {
                        Text(probe).font(.system(size: 10, design: .monospaced)).foregroundStyle(KV.Palette.ash)
                            .accessibilityIdentifier("export.probe")
                    }
                    #endif
                }
                .padding(KV.Space.l)
                .readableWidth(640)
            }
            .accessibilityIdentifier("export.scroll")
            .safeAreaInset(edge: .bottom) { actions }
            .background(KV.Palette.slate.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(working ? "Stop" : "Close") {
                        if working { cancelled = true } else { dismiss() }
                    }
                }
            }
            .sheet(item: $shareItems, onDismiss: finishedSharing) { batch in
                ActivityView(items: batch.urls) { completed in
                    if completed { doneText = projects.count == 1 ? "Shared" : "Shared \(batch.urls.count) photos" }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $filesItems, onDismiss: finishedSharing) { batch in
                FilesExporter(urls: batch.urls) { saved in
                    if saved { doneText = "Saved to Files" }
                }
                .ignoresSafeArea()
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(working)
        .onChangeCompat(of: settings) { _, s in s.save() }
    }

    private var sizeLine: String {
        if projects.count == 1, let p = projects.first {
            let s = Exporter.outputSize(for: p, settings: settings)
            return "\(Int(s.width)) × \(Int(s.height)) px"
        }
        return "Every photo is exported with its own edits."
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: KV.Space.s) {
            KVSectionTitle(text: title)
            content()
        }
    }

    private var actions: some View {
        VStack(spacing: KV.Space.s) {
            if working {
                ProgressView(value: progress)
                    .tint(KV.Palette.tungsten)
                    .accessibilityLabel(Text("Export progress"))
                    .accessibilityValue(Text("\(Int(progress * 100)) percent"))
            }
            Button { start(.photos) } label: { Label("Save to Photos", systemImage: "photo.on.rectangle") }
                .buttonStyle(.kvPrimaryWide)
                .accessibilityIdentifier("export.photos")
            HStack(spacing: KV.Space.s) {
                Button { start(.share) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.kvSecondaryWide)
                Button { start(.files) } label: { Label("Save to Files", systemImage: "folder") }
                    .buttonStyle(.kvSecondaryWide)
            }
            Text(projects.count == 1 ? AdDisclosure.export : AdDisclosure.export + " One ad covers the whole batch.")
                .font(KV.Font.caption).foregroundStyle(KV.Palette.ash)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("export.adNote")
        }
        .disabled(working)
        .padding(.horizontal, KV.Space.l)
        .padding(.vertical, KV.Space.m)
        .readableWidth(640)
        .background(KV.Palette.slate)
    }

    private func start(_ destination: Destination) {
        errorText = nil
        doneText = nil
        #if DEBUG
        probe = ""
        #endif
        RewardedGate.shared.requestExport {
            run(destination)
        }
    }

    private func run(_ destination: Destination) {
        working = true
        cancelled = false
        progress = 0
        let list = projects
        let s = settings
        Task {
            var urls: [URL] = []
            var failure: String?
            for (i, project) in list.enumerated() {
                if cancelled { break }
                // iOS doesn't let background apps use the GPU: an export waits while Kelvara is in the background.
                await AppActivity.waitUntilForeground()
                let entries = AppActivity.backgroundEntries
                var result = await Self.exportOne(project, settings: s)
                if case .failure = result, AppActivity.backgroundEntries != entries || AppActivity.isInBackground {
                    // The app left the screen while this photo was rendering: render it again once it is back.
                    await AppActivity.waitUntilForeground()
                    result = await Self.exportOne(project, settings: s)
                }
                switch result {
                case .success(let url): urls.append(url)
                case .failure(let error): failure = "\(project.displayName): \(error.localizedDescription)"
                }
                if list.count > 2 { Renderer.shared.dropCaches() }
                progress = Double(i + 1) / Double(list.count)
            }
            working = false
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "kvExportProbe") { probe = ExportProbe.describe(urls, failure: failure) }
            #endif
            if cancelled && urls.isEmpty {
                RewardedGate.shared.exportEnded()
                errorText = Exporter.ExportError.cancelled.localizedDescription
                return
            }
            if let failure { errorText = failure }
            guard !urls.isEmpty else {
                RewardedGate.shared.exportEnded()
                return
            }
            switch destination {
            case .photos:
                do {
                    try await Exporter.saveToPhotos(urls)
                    doneText = urls.count == 1 ? "Saved to Photos" : "Saved \(urls.count) photos to Photos"
                    KVHaptics.success()
                    RewardedGate.shared.exportEnded()
                    askForReviewIfDue(.saved)
                } catch {
                    errorText = error.localizedDescription
                    RewardedGate.shared.exportEnded()
                }
            case .share:
                shareItems = ShareBatch(urls: urls)
            case .files:
                filesItems = ShareBatch(urls: urls)
            }
        }
    }

    private static func exportOne(_ project: Project, settings: ExportSettings) async -> Result<URL, Error> {
        await Task.detached(priority: .userInitiated) {
            Result { try autoreleasepool { try Exporter.export(project, settings: settings) } }
        }.value
    }

    private func finishedSharing() {
        RewardedGate.shared.exportEnded()
        if doneText != nil { askForReviewIfDue(.shared) }
    }

    private func askForReviewIfDue(_ outcome: ReviewPromptPolicy.Outcome) {
        let due = ReviewPromptTracker.shared.recordExport(outcome, adOrShareSheetOnScreen: RewardedGate.shared.isPresentingAd)
        guard due else { return }
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            ReviewPromptTracker.shared.recordPromptShown()
            requestReview()
        }
    }
}

struct ShareBatch: Identifiable {
    let id = UUID()
    let urls: [URL]
}

/// Files' "Save to" picker for exported files (copies them).
struct FilesExporter: UIViewControllerRepresentable {
    let urls: [URL]
    var completion: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (Bool) -> Void
        init(completion: @escaping (Bool) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion(true) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(false) }
    }
}

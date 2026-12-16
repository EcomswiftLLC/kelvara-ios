import SwiftUI
import StoreKit
import UIKit

/// The rating question, asked through Apple's `requestReview` only, after a successful save or share.
enum ReviewAsk {
    @MainActor
    static func afterExport(_ outcome: ReviewPromptPolicy.Outcome, coveredBySheet: Bool, ask: RequestReviewAction) {
        guard ReviewPromptTracker.shared.recordExport(outcome, shareSheetOnScreen: coveredBySheet) else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            ReviewPromptTracker.shared.recordPromptShown()
            ask()
        }
    }
}

/// How every tool finishes: save to Photos, share, save to Files, or keep the result in the Kelvara library.
struct OutputBar: View {
    var items: [ExportItem] = []
    /// For results that are expensive to make (the AI tools): the buttons work at once and the files are made on the
    /// first tap. Nil means the attempt failed or was stopped, and the maker has already said why.
    var make: (() async -> [ExportItem]?)? = nil
    /// For `make`: a number that changes with the options, so an earlier "Saved" line goes away.
    var resetKey = 0
    /// A PDF can be shared or put in Files, but Photos and the library take pictures only.
    var picturesOnly: Bool = true
    /// Called once a file has actually been saved, shared or added to the library.
    var onFinished: () -> Void = {}

    @EnvironmentObject private var library: LibraryModel
    @Environment(\.requestReview) private var requestReview
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var status: Status = .idle
    @State private var share: ShareBatch?
    @State private var files: ShareBatch?
    @State private var finished = false

    private enum Status: Equatable {
        case idle, working
        case done(String)
        case failed(String)
    }

    var body: some View {
        VStack(spacing: KV.Space.s) {
            if picturesOnly {
                Button { Task { await save() } } label: {
                    Label("Save to Photos", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.kvPrimaryWide)
                .accessibilityIdentifier("output.photos")
            }
            // One above the other at the largest text sizes, where side by side would break the words.
            let pair = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: KV.Space.s))
                : AnyLayout(HStackLayout(spacing: KV.Space.s))
            pair {
                Button { prepare { share = $0 } } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.kvSecondaryWide)
                    .accessibilityIdentifier("output.share")
                Button { prepare { files = $0 } } label: { Label("Save to Files", systemImage: "folder") }
                    .buttonStyle(.kvSecondaryWide)
                    .accessibilityIdentifier("output.files")
            }
            if picturesOnly {
                Button { addToLibrary() } label: { Text("Add to your Kelvara library") }
                    .buttonStyle(.kvQuiet)
                    .accessibilityIdentifier("output.library")
            }
            statusLine
        }
        .disabled((items.isEmpty && make == nil) || status == .working)
        .sheet(item: $share, onDismiss: afterSheet) { batch in
            ActivityView(items: batch.urls) { completed in
                if completed { status = .done("Shared"); finished = true; onFinished() }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $files, onDismiss: afterSheet) { batch in
            FilesExporter(urls: batch.urls) { saved in
                if saved { status = .done("Saved to Files"); finished = true; onFinished() }
            }
            .ignoresSafeArea()
        }
        // A new result replaces the old one, so an earlier "Saved" line must not stay on screen.
        .onChangeCompat(of: items.map(\.id)) { _, _ in
            if status != .working { status = .idle }
        }
        .onChangeCompat(of: resetKey) { _, _ in
            if status != .working { status = .idle }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch status {
        case .idle: EmptyView()
        case .working: ProgressView().tint(KV.Palette.tungsten)
        case .done(let text):
            Label(text, systemImage: "checkmark.circle")
                .font(KV.Font.callout).foregroundStyle(KV.Palette.success)
                .accessibilityIdentifier("output.done")
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle")
                .font(KV.Font.callout).foregroundStyle(KV.Palette.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Makes the files if needed and writes them to the share folder (off the main thread: large photos take a
    /// moment). Nil when there is nothing to hand on; the status then already says what happened.
    private func write() async -> [URL]? {
        var list = items
        if let make {
            guard let made = await make(), !made.isEmpty else {
                status = .idle
                return nil
            }
            list = made
        }
        let urls = await Task.detached(priority: .userInitiated) { () -> [URL] in
            ExportItem.clearShareFolder()
            return list.compactMap { $0.temporaryURL() }
        }.value
        guard urls.count == list.count, !urls.isEmpty else {
            status = .failed("The file could not be written. Free some space and try again.")
            return nil
        }
        return urls
    }

    private func prepare(_ present: @escaping (ShareBatch) -> Void) {
        status = .working
        Task {
            guard let urls = await write() else { return }
            status = .idle
            present(ShareBatch(urls: urls))
        }
    }

    private func afterSheet() {
        guard finished else { return }
        finished = false
        ReviewAsk.afterExport(.shared, coveredBySheet: false, ask: requestReview)
    }

    private func save() async {
        status = .working
        guard let urls = await write() else { return }
        do {
            try await Exporter.saveToPhotos(urls)
            KVHaptics.success()
            onFinished()
            status = .done(urls.count == 1 ? "Saved to Photos" : "Saved \(urls.count) photos to Photos")
            ReviewAsk.afterExport(.saved, coveredBySheet: false, ask: requestReview)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func addToLibrary() {
        status = .working
        Task {
            guard let urls = await write() else { return }
            let added = await library.add(urls)
            if added > 0 { onFinished() }
            status = added == urls.count
                ? .done(added == 1 ? "Added to your library" : "Added \(added) photos to your library")
                : .failed("The photo could not be added to your library. Free some space and try again.")
        }
    }
}

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Common frame for the tool screens: scrolling content on the app background under a headline.
struct ToolScreen<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KV.Space.l) {
                KVHeader(title: title, subtitle: subtitle)
                content()
            }
            .padding(.horizontal, KV.Space.m)
            .padding(.top, KV.Space.s)
            .padding(.bottom, KV.Space.xxl)
            .readableWidth(680)
        }
        .scrollDismissesKeyboard(.interactively)
        .kvScreen()
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Dashed area that invites the person to pick from Photos. Wrap it in a `PhotosPicker`.
struct PickPhotosPrompt: View {
    let title: String
    let detail: String
    var systemImage: String = "photo.on.rectangle.angled"

    var body: some View {
        VStack(spacing: KV.Space.s) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(KV.Palette.tungsten)
                .accessibilityHidden(true)
            Text(title).font(KV.Font.headline).foregroundStyle(KV.Palette.paper)
            Text(detail).font(KV.Font.callout).foregroundStyle(KV.Palette.ash).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, KV.Space.xl)
        .padding(.horizontal, KV.Space.m)
        .overlay(
            RoundedRectangle(cornerRadius: KV.Radius.panel, style: .continuous)
                .strokeBorder(KV.Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
        )
        .contentShape(Rectangle())
    }
}

/// A bundled photo a tool can be tried with.
struct ToolSample: Identifiable {
    let file: String
    let title: String
    var ext = "jpg"
    var id: String { file }

    /// The RAW sample, which carries camera details for Photo details to show. Left out where the library leaves it out.
    static var rawSample: [ToolSample] {
        SamplePhotos.all.contains { $0.ext == "dng" } ? [ToolSample(file: "lake-autumn-raw", title: "RAW sample (DNG)", ext: "dng")] : []
    }

    static let scenes = [
        ToolSample(file: "lake-autumn", title: "Autumn lake"),
        ToolSample(file: "kingfisher", title: "Kingfisher"),
        ToolSample(file: "historic-building", title: "Historic building"),
        ToolSample(file: "street-sign", title: "Street corner"),
    ]
    /// Samples for background removal. Before iOS 17 only people can be lifted from a photo, so both are people there.
    static var subjects: [ToolSample] {
        let man = ToolSample(file: "portrait-man", title: "Man in a fur coat")
        if #available(iOS 17.0, *) {
            return [man, ToolSample(file: "kingfisher", title: "Kingfisher"), ToolSample(file: "tabby-cat", title: "Tabby cat")]
        }
        return [man, ToolSample(file: "portrait-woman", title: "Young woman, 1867")]
    }
    static let portraits = [ToolSample(file: "portrait-man", title: "Man in a fur coat")]
    static let repairs = [
        ToolSample(file: "old-portrait-1859", title: "Portrait, about 1859"),
        ToolSample(file: "tabby-cat-noisy", title: "Grainy cat"),
        ToolSample(file: "portrait-woman-lowres", title: "Small portrait"),
    ]

    var photo: ToolPhoto? {
        let url = Bundle.main.url(forResource: file, withExtension: ext)
            ?? Bundle.main.url(forResource: file, withExtension: ext, subdirectory: "Samples")
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return ToolPhoto(data: data, name: title)
    }
}

/// The other places a tool can take photos from, under its Photos picker: the Kelvara library, Files, and the samples.
struct MoreSources: View {
    /// How many photos the tool takes.
    var limit: Int = 1
    var samples: [ToolSample] = ToolSample.scenes
    /// Offer the samples one at a time even though the tool takes several (each one shows something different).
    var oneSample = false
    let onPick: ([ToolPhoto]) -> Void

    @EnvironmentObject private var library: LibraryModel
    @State private var showLibrary = false
    @State private var showFiles = false
    @State private var showSamples = false
    @State private var note: String?

    var body: some View {
        VStack(spacing: KV.Space.s) {
            if !library.projects.isEmpty {
                Button { showLibrary = true } label: { Label("From your Kelvara library", systemImage: "square.grid.2x2") }
                    .buttonStyle(.kvSecondaryWide)
                    .accessibilityIdentifier("source.library")
            }
            Button { showFiles = true } label: { Label("From Files", systemImage: "folder") }
                .buttonStyle(.kvSecondaryWide)
                .accessibilityIdentifier("source.files")
            if !samples.isEmpty { sampleControl }
            if let note {
                Text(note).font(KV.Font.caption).foregroundStyle(KV.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        #if DEBUG
        .task { if DebugScreens.autoSample { onPick(debugPhotos) } }
        #endif
        .sheet(isPresented: $showLibrary) {
            LibraryPickerSheet(limit: limit, onPick: onPick).environmentObject(library)
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image], allowsMultipleSelection: limit > 1) { result in
            if case .success(let urls) = result { readFiles(urls) }
        }
    }

    /// One sample button for tools that take several photos; a choice where each sample shows something different.
    @ViewBuilder
    private var sampleControl: some View {
        if (limit == 1 || oneSample) && samples.count > 1 {
            // A dialog rather than a menu: on iOS 16 a menu with a custom label is not reliably hittable.
            Button("Try a sample photo") { showSamples = true }
                .buttonStyle(.kvQuiet)
                .accessibilityIdentifier("source.samples")
                .confirmationDialog("Sample photos", isPresented: $showSamples, titleVisibility: .visible) {
                    ForEach(samples) { sample in
                        Button(sample.title) { if let photo = sample.photo { onPick([photo]) } }
                    }
                }
        } else {
            Button(sampleCount == 1 ? "Try a sample photo" : "Try sample photos") {
                onPick(samples.prefix(sampleCount).compactMap(\.photo))
            }
            .buttonStyle(.kvQuiet)
            .accessibilityIdentifier("source.samples")
        }
    }

    #if DEBUG
    /// Captures open a tool with the samples already in it. Photo details has no samples of its own, so it gets one
    /// with made-up camera and location tags.
    private var debugPhotos: [ToolPhoto] {
        samples.isEmpty ? DebugScreens.taggedSample : samples.prefix(sampleCount).compactMap(\.photo)
    }
    #endif

    private var sampleCount: Int { oneSample ? 1 : min(limit, samples.count) }

    private func readFiles(_ urls: [URL]) {
        note = nil
        var photos: [ToolPhoto] = []
        for url in urls.prefix(limit) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                photos.append(ToolPhoto(data: data, name: url.deletingPathExtension().lastPathComponent))
            }
        }
        if urls.count > limit { note = "This tool takes up to \(limit) at a time, so the rest were left out." }
        else if photos.count < urls.count { note = "Some files could not be read." }
        if !photos.isEmpty { onPick(photos) }
    }
}

/// Picks photos out of the Kelvara library. Each one is handed over developed, with its edits.
struct LibraryPickerSheet: View {
    let limit: Int
    let onPick: ([ToolPhoto]) -> Void

    @EnvironmentObject private var library: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [UUID] = []
    @State private var working = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: KV.Space.m) {
                    if let errorText {
                        Text(errorText).font(KV.Font.callout).foregroundStyle(KV.Palette.danger)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: KV.Space.s)], spacing: KV.Space.s) {
                        ForEach(library.projects) { cell($0) }
                    }
                }
                .padding(KV.Space.m)
            }
            .background(KV.Palette.slate.ignoresSafeArea())
            .navigationTitle(limit == 1 ? "Choose a photo" : "Choose up to \(limit)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else if limit > 1 {
                        Button("Use \(chosen.count)") { use(chosen) }.disabled(chosen.isEmpty)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(working)
    }

    private func cell(_ project: Project) -> some View {
        let selected = chosen.contains(project.id)
        return Button {
            if limit == 1 {
                use([project.id])
            } else if selected {
                chosen.removeAll { $0 == project.id }
            } else if chosen.count < limit {
                chosen.append(project.id)
            }
        } label: {
            Rectangle().fill(KV.Palette.raised)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = library.thumbnail(for: project.id) {
                        Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: KV.Radius.chip))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 22))
                            .foregroundStyle(KV.Palette.tungsten).padding(6)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: KV.Radius.chip))
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityLabel(Text(project.displayName))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("picker.cell")
    }

    private func use(_ ids: [UUID]) {
        working = true
        errorText = nil
        let projects = ids.compactMap { id in library.projects.first { $0.id == id } }
        Task {
            var photos: [ToolPhoto] = []
            for project in projects {
                if let photo = await LibraryModel.developed(project) { photos.append(photo) }
            }
            working = false
            guard photos.count == projects.count else {
                errorText = "A photo could not be prepared. Its original file may be damaged."
                return
            }
            dismiss()
            onPick(photos)
        }
    }
}

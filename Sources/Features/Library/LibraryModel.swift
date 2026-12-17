import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// A photo handed over by the Photos picker, kept in its original format (RAW and ProRAW stay RAW).
struct PickedPhoto: Transferable {
    let url: URL
    /// The file name Photos handed over (for example IMG_1234), used as the photo's name.
    var name: String = "Photo"

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .rawImage) { received in try copy(received.file) }
        FileRepresentation(importedContentType: .image) { received in try copy(received.file) }
    }

    static func copy(_ file: URL) throws -> PickedPhoto {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Picked", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(UUID().uuidString + "." + (file.pathExtension.isEmpty ? "jpg" : file.pathExtension))
        try FileManager.default.copyItem(at: file, to: dest)
        let base = file.deletingPathExtension().lastPathComponent
        return PickedPhoto(url: dest, name: base.isEmpty ? "Photo" : base)
    }
}

/// Bundled sample photos (Pexels License, or public domain from The Metropolitan Museum of Art Open Access; credits in Settings).
enum SamplePhotos {
    struct Sample {
        let file: String
        let title: String
        let credit: String
        var ext = "jpg"
    }

    /// The samples this system can open. The one place without a RAW decoder is the iOS 16 simulator (devices have
    /// it), so only there is the RAW sample left out. The decoder is not asked: its first use can take a minute.
    static let all: [Sample] = listed.filter { $0.ext != "dng" || decoderReadsDNG }

    private static var decoderReadsDNG: Bool {
        #if targetEnvironment(simulator)
        if #unavailable(iOS 17.0) { return false }
        #endif
        return true
    }

    private static let listed: [Sample] = [
        Sample(file: "lake-autumn", title: "Autumn lake", credit: "Gio Spigo, Pexels"),
        Sample(file: "kingfisher", title: "Kingfisher", credit: "Siegfried Poepperl, Pexels"),
        Sample(file: "historic-building", title: "Historic building", credit: "Dmitry Alexandrovich, Pexels"),
        Sample(file: "portrait-woman", title: "Young woman, 1867",
               credit: "Julia Margaret Cameron, Julia Jackson, 1867. The Metropolitan Museum of Art Open Access (public domain, CC0)"),
        Sample(file: "street-sign", title: "Street corner", credit: "Diogo Miranda, Pexels"),
        Sample(file: "tabby-cat", title: "Tabby cat", credit: "Samuel Sweet, Pexels"),
        Sample(file: "portrait-man", title: "Man in a fur coat",
               credit: "Nadar, Théophile Gautier, about 1856. The Metropolitan Museum of Art Open Access (public domain, CC0)"),
        // Last in the list, so "Try with sample photos" puts it at the top of the library.
        Sample(file: "lake-autumn-raw", title: "RAW sample (DNG)",
               credit: "A DNG made by Ecom Swift LLC from Gio Spigo's Pexels photo Autumn lake", ext: "dng"),
    ]

    static func url(_ sample: Sample) -> URL? {
        Bundle.main.url(forResource: sample.file, withExtension: sample.ext)
            ?? Bundle.main.url(forResource: sample.file, withExtension: sample.ext, subdirectory: "Samples")
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, edited, unedited, raw
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All photos"
        case .edited: return "Edited"
        case .unedited: return "Not edited"
        case .raw: return "RAW"
        }
    }
    var symbol: String {
        switch self {
        case .all: return "photo.on.rectangle"
        case .edited: return "slider.horizontal.below.rectangle"
        case .unedited: return "photo"
        case .raw: return "camera.aperture"
        }
    }
    func includes(_ p: Project) -> Bool {
        switch self {
        case .all: return true
        case .edited: return !p.recipe.isUnedited
        case .unedited: return p.recipe.isUnedited
        case .raw: return p.isRAW
        }
    }
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var projects: [Project] = []
    @Published var filter: LibraryFilter = .all
    @Published var selecting = false
    @Published var selection: Set<UUID> = []
    @Published var importProgress: (done: Int, total: Int)?
    @Published var errorMessage: String?
    @Published var noticeMessage: String?
    @Published private(set) var thumbRevision = 0
    @Published var editor: EditorModel?
    @Published var exportBatch: ExportBatch?
    // Pickers, dialogs and sheets live here, above the iPhone and iPad layouts, so rotating a large iPhone or resizing an
    // iPad window (which swaps the layouts) never closes them.
    @Published var showPicker = false
    @Published var showFiles = false
    @Published var showSettings = false
    @Published var confirmDelete: Set<UUID>?
    /// The tool on screen (from the Tools list, a photo's menu or the sidebar).
    @Published var tool: ToolRequest?
    /// A photo is being developed before a tool opens with it.
    @Published var preparingTool = false
    private let thumbCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 200
        return c
    }()

    let store: ProjectStore

    init(store: ProjectStore = .shared) {
        self.store = store
        reload()
    }

    var visible: [Project] { projects.filter { filter.includes($0) } }

    func reload() {
        projects = store.loadAll()
    }

    func updated(_ project: Project) {
        if let i = projects.firstIndex(where: { $0.id == project.id }) {
            projects[i] = project
        } else {
            projects.insert(project, at: 0)
        }
        projects.sort { $0.modified > $1.modified }
    }

    /// A thumbnail file changed on disk: read thumbnails again.
    func thumbnailsChanged() {
        thumbRevision += 1
    }

    /// Thumbnails are read once per revision and kept in memory.
    func thumbnail(for id: UUID) -> UIImage? {
        let key = "\(id.uuidString)-\(thumbRevision)" as NSString
        if let cached = thumbCache.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: store.thumbnailURL(id).path) else { return nil }
        thumbCache.setObject(image, forKey: key)
        return image
    }

    // MARK: Import

    func importPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        importProgress = (0, items.count)
        Task {
            var failures = 0
            for (i, item) in items.enumerated() {
                do {
                    if let picked = try await item.loadTransferable(type: PickedPhoto.self) {
                        let url = picked.url, name = picked.name
                        defer { try? FileManager.default.removeItem(at: url) }
                        let store = self.store
                        let project = try await Task.detached { try store.importFile(at: url, displayName: name) }.value
                        projects.insert(project, at: 0)
                    } else {
                        failures += 1
                    }
                } catch {
                    failures += 1
                }
                importProgress = (i + 1, items.count)
            }
            importProgress = nil
            if failures > 0 {
                errorMessage = failures == 1 ? "1 photo couldn't be imported. It may still be downloading from iCloud; try again in a moment."
                    : "\(failures) photos couldn't be imported. They may still be downloading from iCloud; try again in a moment."
            }
        }
    }

    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        importProgress = (0, urls.count)
        Task {
            var lastError: String?
            for (i, url) in urls.enumerated() {
                let scoped = url.startAccessingSecurityScopedResource()
                do {
                    let store = self.store
                    let project = try await Task.detached { try store.importFile(at: url) }.value
                    projects.insert(project, at: 0)
                } catch {
                    lastError = "\(url.lastPathComponent): \(error.localizedDescription)"
                }
                if scoped { url.stopAccessingSecurityScopedResource() }
                importProgress = (i + 1, urls.count)
            }
            importProgress = nil
            if let lastError { errorMessage = lastError }
        }
    }

    func addSamples() {
        let samples = SamplePhotos.all
        importProgress = (0, samples.count)
        Task {
            for (i, sample) in samples.enumerated() {
                guard let url = SamplePhotos.url(sample) else { continue }
                let store = self.store
                if let project = try? await Task.detached(operation: { try store.importFile(at: url, displayName: sample.title) }).value {
                    projects.insert(project, at: 0)
                }
                importProgress = (i + 1, samples.count)
            }
            importProgress = nil
        }
    }

    // MARK: Tools

    /// The photo with its edits applied, at full size, ready for a tool.
    static func developed(_ project: Project, store: ProjectStore = .shared) async -> ToolPhoto? {
        await AppActivity.waitUntilForeground()
        return await Task.detached(priority: .userInitiated) { () -> ToolPhoto? in
            var settings = ExportSettings()
            settings.quality = 0.95
            settings.removePrivate = false
            guard let url = try? autoreleasepool(invoking: { try Exporter.export(project, settings: settings, store: store) }),
                  let data = try? Data(contentsOf: url) else { return nil }
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            return ToolPhoto(data: data, name: project.displayName)
        }.value
    }

    /// Opens a tool with a library photo already in it.
    func open(_ kind: AppTool, with project: Project) {
        guard !preparingTool else { return }
        preparingTool = true
        Task {
            let photo = await Self.developed(project, store: store)
            preparingTool = false
            if let photo {
                tool = ToolRequest(tool: kind, photos: [photo])
            } else {
                errorMessage = "This photo can't be opened. Its original file may be damaged."
            }
        }
    }

    /// Keeps finished tool results in the library. Returns how many were added.
    func add(_ urls: [URL]) async -> Int {
        var count = 0
        for url in urls {
            let store = self.store
            if let project = try? await Task.detached(operation: { try store.importFile(at: url) }).value {
                projects.insert(project, at: 0)
                count += 1
            }
        }
        return count
    }

    // MARK: Actions

    func delete(_ ids: Set<UUID>) {
        for id in ids { store.delete(id) }
        projects.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }

    func duplicate(_ project: Project) {
        do {
            let copy = try store.duplicate(project)
            projects.insert(copy, at: 0)
        } catch {
            errorMessage = "The photo couldn't be duplicated. Check that the device has free space."
        }
    }

    func copyEdits(from project: Project) {
        EditClipboard.shared.recipe = project.recipe
        // The library offers no choice of groups, so it must not reuse what was ticked in the editor's last Copy sheet.
        EditClipboard.shared.groups = EditGroup.defaultSelection
        noticeMessage = "Edits copied"
    }

    /// Pastes the copied edits onto every selected photo (sync). Subject, Sky and Background masks are made from one
    /// photo, so they are not pasted from the library; open a photo and paste there to have them made again for it.
    func pasteEdits(to ids: Set<UUID>) {
        guard var copied = EditClipboard.shared.recipe else { return }
        var groups = EditClipboard.shared.groups
        copied.masks.removeAll { $0.kind.isAutomatic }
        if copied.masks.isEmpty { groups.remove(.masks) }
        var count = 0
        for id in ids {
            guard var p = projects.first(where: { $0.id == id }) else { continue }
            var r = p.recipe
            r.paste(copied, groups: groups)
            if groups.contains(.masks) { r.masks += p.recipe.masks.filter { $0.kind.isAutomatic } }
            p.commit(r, label: "Pasted edits")
            do {
                try store.save(p)
                updated(p)
                count += 1
                let snapshot = p, store = self.store
                Task.detached(priority: .utility) {
                    Renderer.shared.writeThumbnail(for: snapshot, store: store)
                    await MainActor.run { self.thumbRevision += 1 }
                }
            } catch {
                errorMessage = "Edits couldn't be saved to \(p.displayName)."
            }
        }
        noticeMessage = count == 1 ? "Edits pasted to 1 photo" : "Edits pasted to \(count) photos"
    }
}

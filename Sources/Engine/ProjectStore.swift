import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Projects on disk: Application Support/Kelvara/Projects/<id>/ holds the untouched original, `project.json`
/// (recipe, history, versions), `thumb.jpg` and computed masks. Every save writes a new file atomically and keeps the
/// previous one as `project.bak.json`, so a crash during a save can never lose the edits.
final class ProjectStore {
    static let shared = ProjectStore()

    let root: URL
    private let fm = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
    private let lock = NSLock()
    /// Newest `modified` date written per project, so a slower, older save can never overwrite a newer one.
    private var lastSaved: [UUID: Date] = [:]

    init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
                ?? FileManager.default.temporaryDirectory
            self.root = base.appendingPathComponent("Kelvara/Projects", isDirectory: true)
        }
        try? fm.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func originalURL(_ p: Project) -> URL { folder(p.id).appendingPathComponent(p.originalFileName) }
    func thumbnailURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("thumb.jpg") }
    func masksFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("masks", isDirectory: true) }
    func maskURL(_ id: UUID, file: String) -> URL { masksFolder(id).appendingPathComponent(file) }
    private func jsonURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("project.json") }
    private func backupURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("project.bak.json") }

    // MARK: Load

    func loadAll() -> [Project] {
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir -> Project? in
            guard let id = UUID(uuidString: dir.lastPathComponent) else { return nil }
            return load(id)
        }
        .sorted { $0.modified > $1.modified }
    }

    func load(_ id: UUID) -> Project? {
        for url in [jsonURL(id), backupURL(id)] {
            if let data = try? Data(contentsOf: url), var p = try? decoder.decode(Project.self, from: data) {
                guard fm.fileExists(atPath: originalURL(p).path) else { return nil }
                p.repair()
                return p
            }
        }
        return nil
    }

    // MARK: Save

    func save(_ project: Project) throws {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastSaved[project.id], project.modified < last { return }
        let data = try encoder.encode(project)
        let url = jsonURL(project.id)
        try fm.createDirectory(at: folder(project.id), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            let bak = backupURL(project.id)
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        try data.write(to: url, options: [.atomic])
        lastSaved[project.id] = project.modified
    }

    // MARK: Import

    enum ImportError: LocalizedError {
        case notAPhoto
        case tooLarge
        var errorDescription: String? {
            switch self {
            case .notAPhoto: return "This file isn't a photo Kelvara can open. Try a JPEG, HEIC, PNG, TIFF, DNG or camera RAW file."
            case .tooLarge: return "This photo is larger than 200 megapixels, which is more than Kelvara can edit on this device."
            }
        }
    }

    /// Copies a photo file into a new project. The original is never changed afterwards.
    func importFile(at url: URL, displayName: String? = nil) throws -> Project {
        let id = UUID()
        let dir = folder(id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased()
        let name = "original." + ext
        let dest = dir.appendingPathComponent(name)
        do {
            try fm.copyItem(at: url, to: dest)
            let source = try PhotoSource(url: dest)
            guard source.megapixels <= 200 else { throw ImportError.tooLarge }
            var project = Project(
                originalFileName: name,
                displayName: displayName ?? url.deletingPathExtension().lastPathComponent,
                pixelWidth: Int(source.size.width), pixelHeight: Int(source.size.height),
                isRAW: source.isRAW, cameraSummary: source.cameraSummary)
            project.id = id
            try save(project)
            // A file that can't be drawn can't be edited either: refuse it now instead of showing a blank photo.
            // (In the background iOS allows no GPU work; the thumbnail is then drawn later.)
            if !Renderer.shared.writeThumbnail(for: project, source: source, store: self) && !AppActivity.isInBackground {
                throw ImportError.notAPhoto
            }
            return project
        } catch let error as ImportError {
            try? fm.removeItem(at: dir)
            throw error
        } catch {
            try? fm.removeItem(at: dir)
            throw ImportError.notAPhoto
        }
    }

    func importData(_ data: Data, fileExtension: String, displayName: String) throws -> Project {
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + fileExtension)
        try data.write(to: tmp)
        defer { try? fm.removeItem(at: tmp) }
        return try importFile(at: tmp, displayName: displayName)
    }

    // MARK: Manage

    func delete(_ id: UUID) {
        try? fm.removeItem(at: folder(id))
    }

    /// A copy with the same original and the current edits (history starts fresh).
    func duplicate(_ project: Project) throws -> Project {
        var copy = project
        copy.id = UUID()
        copy.created = Date()
        copy.modified = Date()
        copy.displayName = project.displayName + " copy"
        copy.history = [HistoryEntry(label: "Original", recipe: EditRecipe())]
        copy.historyIndex = 0
        copy.commit(project.recipe, label: "Copied edits")
        try fm.createDirectory(at: folder(copy.id), withIntermediateDirectories: true)
        try fm.copyItem(at: originalURL(project), to: originalURL(copy))
        if fm.fileExists(atPath: masksFolder(project.id).path) {
            try? fm.copyItem(at: masksFolder(project.id), to: masksFolder(copy.id))
        }
        try save(copy)
        if fm.fileExists(atPath: thumbnailURL(project.id).path) {
            try? fm.copyItem(at: thumbnailURL(project.id), to: thumbnailURL(copy.id))
        }
        return copy
    }

    /// True when any project file (its edits, history or versions) contains this text, for example a LUT id.
    func anyProjectMentions(_ text: String) -> Bool {
        let needle = Data(text.utf8)
        guard !needle.isEmpty else { return false }
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs {
            for name in ["project.json", "project.bak.json"] {
                if let data = try? Data(contentsOf: dir.appendingPathComponent(name), options: .mappedIfSafe),
                   data.range(of: needle) != nil {
                    return true
                }
            }
        }
        return false
    }

    /// Bytes used by all projects (Settings shows it).
    func totalSize() -> Int64 {
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    // MARK: Masks

    func saveMask(_ image: CGImage, project id: UUID) throws -> String {
        try fm.createDirectory(at: masksFolder(id), withIntermediateDirectories: true)
        let file = UUID().uuidString + ".png"
        try AutoMasks.writePNG(image, to: maskURL(id, file: file))
        return file
    }

    /// Removes mask files no longer used by the recipe, its history or its versions.
    func pruneMasks(_ project: Project) {
        var used = Set(project.recipe.masks.compactMap(\.autoMaskFile))
        for h in project.history { used.formUnion(h.recipe.masks.compactMap(\.autoMaskFile)) }
        for v in project.versions { used.formUnion(v.recipe.masks.compactMap(\.autoMaskFile)) }
        let files = (try? fm.contentsOfDirectory(atPath: masksFolder(project.id).path)) ?? []
        for f in files where !used.contains(f) {
            try? fm.removeItem(at: maskURL(project.id, file: f))
        }
    }
}

/// The shared Core Image context and the common render calls.
final class Renderer {
    static let shared = Renderer()

    let context: CIContext
    private let lock = NSLock()
    private var maskImages: [String: CGImage] = [:]

    init() {
        context = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false,
            .name: "Kelvara",
        ])
    }

    func resources(for project: Project, store: ProjectStore = .shared) -> RenderResources {
        var r = RenderResources()
        r.lut = { LUTLibrary.shared.lut(id: $0) }
        let pid = project.id
        r.autoMask = { [weak self] file in self?.mask(project: pid, file: file, store: store) }
        r.faces = project.faces ?? []
        return r
    }

    func mask(project: UUID, file: String, store: ProjectStore) -> CGImage? {
        let key = project.uuidString + file
        lock.lock()
        if let m = maskImages[key] {
            lock.unlock()
            return m
        }
        lock.unlock()
        guard let image = AutoMasks.readImage(at: store.maskURL(project, file: file)) else { return nil }
        lock.lock()
        if maskImages.count > 24 { maskImages.removeAll() }
        maskImages[key] = image
        lock.unlock()
        return image
    }

    func dropCaches() {
        lock.lock()
        maskImages.removeAll()
        lock.unlock()
        context.clearCaches()
    }

    /// Renders the edited photo with its long side at most `maxLongSide`.
    func render(project: Project, source: PhotoSource, recipe: EditRecipe, maxLongSide: CGFloat,
                options: RenderOptions = RenderOptions(), draft: Bool = false,
                colorSpace: CGColorSpace? = CGColorSpace(name: CGColorSpace.displayP3), store: ProjectStore = .shared) -> CGImage? {
        guard let input = source.image(maxLongSide: maxLongSide, recipe: recipe, draft: draft) else { return nil }
        let out = RenderPipeline.shared.render(source: input, recipe: recipe, isRAW: source.isRAW,
                                               resources: resources(for: project, store: store), options: options)
        let ext = out.extent.integral
        guard ext.width >= 1, ext.height >= 1, ext.width < 20_000, ext.height < 20_000 else { return nil }
        return context.createCGImage(out, from: ext, format: .RGBA8, colorSpace: colorSpace ?? CGColorSpaceCreateDeviceRGB())
    }

    /// Draws the library thumbnail. Returns false when nothing was written: the app is in the background (iOS does not
    /// allow GPU work there, and a failed render must not replace a good thumbnail) or the photo can't be read.
    /// The file is replaced atomically, so the library never reads a half-written thumbnail.
    @discardableResult
    func writeThumbnail(for project: Project, source: PhotoSource? = nil, store: ProjectStore = .shared) -> Bool {
        guard !AppActivity.isInBackground else { return false }
        guard let src = source ?? (try? PhotoSource(url: store.originalURL(project))),
              let cg = render(project: project, source: src, recipe: project.recipe, maxLongSide: 640, draft: true,
                              colorSpace: CGColorSpace(name: CGColorSpace.sRGB), store: store) else { return false }
        guard !AppActivity.isInBackground else { return false }
        let url = store.thumbnailURL(project.id)
        let tmp = url.deletingLastPathComponent().appendingPathComponent("thumb-\(UUID().uuidString).tmp")
        guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: url)
            }
            return true
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
    }
}

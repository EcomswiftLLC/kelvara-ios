import Foundation

struct LUTEntry: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var dimension: Int
    var added = Date()
}

/// Imported `.cube` LUTs, stored in Application Support/Kelvara/LUTs. Parsed LUTs are cached in memory.
final class LUTLibrary: ObservableObject {
    static let shared = LUTLibrary()

    @Published private(set) var entries: [LUTEntry] = []
    let folder: URL
    private let lock = NSLock()
    private var cache: [String: CubeLUT] = [:]

    init(folder: URL? = nil) {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        self.folder = folder ?? base.appendingPathComponent("Kelvara/LUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([LUTEntry].self, from: data) {
            entries = list.filter { FileManager.default.fileExists(atPath: fileURL($0.id).path) }
        }
    }

    private var indexURL: URL { folder.appendingPathComponent("index.json") }
    func fileURL(_ id: String) -> URL { folder.appendingPathComponent(id + ".cube") }

    /// Validates and copies a .cube file. Throws a readable error for anything that isn't a usable 3D LUT.
    @discardableResult
    func importLUT(from url: URL) throws -> LUTEntry {
        let data = try Data(contentsOf: url)
        guard data.count < 40_000_000 else { throw CubeLUT.ParseError.unsupportedSize(0) }
        let name = url.deletingPathExtension().lastPathComponent
        let lut = try CubeLUT.parse(data, fallbackTitle: name)
        let id = UUID().uuidString
        try data.write(to: fileURL(id), options: .atomic)
        let entry = LUTEntry(id: id, name: lut.title.isEmpty ? name : lut.title, dimension: lut.dimension)
        lock.lock()
        cache[id] = lut
        lock.unlock()
        var list = entries
        list.insert(entry, at: 0)
        try persist(list)
        publish(list)
        return entry
    }

    /// True when a photo's edits, history or versions, or a saved preset, still use a LUT.
    var isReferenced: (String) -> Bool = { id in
        ProjectStore.shared.anyProjectMentions(id) || UserPresets.shared.presets.contains { $0.recipe.look.lutID == id }
    }

    /// Removes a LUT from the list. Its file is kept while any photo or preset still uses it, so deleting a LUT never
    /// silently changes another photo (or that photo's history and export).
    func remove(_ id: String) {
        if !isReferenced(id) {
            try? FileManager.default.removeItem(at: fileURL(id))
            lock.lock()
            cache[id] = nil
            lock.unlock()
        }
        let list = entries.filter { $0.id != id }
        try? persist(list)
        publish(list)
    }

    func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let list = entries.map { e -> LUTEntry in
            var e = e
            if e.id == id { e.name = String(trimmed.prefix(60)) }
            return e
        }
        try? persist(list)
        publish(list)
    }

    func lut(id: String) -> CubeLUT? {
        lock.lock()
        if let l = cache[id] {
            lock.unlock()
            return l
        }
        lock.unlock()
        guard let data = try? Data(contentsOf: fileURL(id)), let l = try? CubeLUT.parse(data, fallbackTitle: id) else { return nil }
        lock.lock()
        if cache.count > 12 { cache.removeAll() }
        cache[id] = l
        lock.unlock()
        return l
    }

    func name(for id: String) -> String? { entries.first { $0.id == id }?.name }

    private func persist(_ list: [LUTEntry]) throws {
        try JSONEncoder().encode(list).write(to: indexURL, options: .atomic)
    }

    private func publish(_ list: [LUTEntry]) {
        if Thread.isMainThread {
            entries = list
        } else {
            DispatchQueue.main.async { self.entries = list }
        }
    }
}

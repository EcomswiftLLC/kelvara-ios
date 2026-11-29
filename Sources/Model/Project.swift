import Foundation

struct HistoryEntry: Codable, Equatable {
    var label: String
    var recipe: EditRecipe
    var date = Date()
}

/// A named snapshot of a recipe ("Warm version", "Black and white").
struct EditVersion: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var date = Date()
    var recipe: EditRecipe
}

/// One photo in the library: the untouched original plus everything done to it.
struct Project: Codable, Equatable, Identifiable {
    var id = UUID()
    var created = Date()
    var modified = Date()
    /// File name of the original inside the project folder.
    var originalFileName: String
    var displayName: String
    var pixelWidth: Int
    var pixelHeight: Int
    var isRAW: Bool
    var cameraSummary: String?
    var recipe = EditRecipe()
    /// Undo history, oldest first. `historyIndex` points at the entry matching `recipe`.
    var history: [HistoryEntry] = []
    var historyIndex: Int = 0
    var versions: [EditVersion] = []
    /// Detected faces (normalised), computed once on first use of skin smoothing.
    var faces: [NormRect]?

    static let historyLimit = 80

    var aspect: Double { pixelHeight > 0 ? Double(pixelWidth) / Double(pixelHeight) : 1 }
    var megapixels: Double { Double(pixelWidth * pixelHeight) / 1_000_000 }

    init(originalFileName: String, displayName: String, pixelWidth: Int, pixelHeight: Int, isRAW: Bool, cameraSummary: String?) {
        self.originalFileName = originalFileName
        self.displayName = displayName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isRAW = isRAW
        self.cameraSummary = cameraSummary
        history = [HistoryEntry(label: "Original", recipe: EditRecipe())]
        historyIndex = 0
    }

    var canUndo: Bool { historyIndex > 0 }
    var canRedo: Bool { historyIndex < history.count - 1 }

    /// Records a finished change. Anything that was undone and not redone is dropped, like every editor.
    mutating func commit(_ recipe: EditRecipe, label: String) {
        guard recipe != history[safe: historyIndex]?.recipe else {
            self.recipe = recipe
            return
        }
        if historyIndex < history.count - 1 { history.removeSubrange((historyIndex + 1)...) }
        history.append(HistoryEntry(label: label, recipe: recipe))
        if history.count > Self.historyLimit {
            // Keep the original as the first entry so "Original" is always reachable.
            history.remove(at: 1)
        }
        historyIndex = history.count - 1
        self.recipe = recipe
        modified = Date()
    }

    mutating func undo() {
        guard canUndo else { return }
        historyIndex -= 1
        recipe = history[historyIndex].recipe
        modified = Date()
    }

    mutating func redo() {
        guard canRedo else { return }
        historyIndex += 1
        recipe = history[historyIndex].recipe
        modified = Date()
    }

    mutating func jump(to index: Int) {
        guard history.indices.contains(index) else { return }
        historyIndex = index
        recipe = history[index].recipe
        modified = Date()
    }

    /// Makes the history consistent after decoding a file that may have been cut short by an old bug or a crash.
    mutating func repair() {
        if history.isEmpty { history = [HistoryEntry(label: "Original", recipe: EditRecipe())] }
        historyIndex = min(max(historyIndex, 0), history.count - 1)
        if history[historyIndex].recipe != recipe {
            history.append(HistoryEntry(label: "Restored", recipe: recipe))
            historyIndex = history.count - 1
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

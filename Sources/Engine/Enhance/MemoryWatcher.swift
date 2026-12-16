import UIKit

/// Cancels running model work when iOS warns about memory, so the app explains instead of being closed.
final class MemoryWatcher {
    static let shared = MemoryWatcher()
    private var observer: NSObjectProtocol?
    private let lock = NSLock()
    private var tokens: [UUID: CancelToken] = [:]

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.handleWarning()
        }
    }

    /// Registers running work; returns an id for `unregister`.
    func register(_ token: CancelToken) -> UUID {
        let id = UUID()
        lock.lock(); tokens[id] = token; lock.unlock()
        return id
    }

    func unregister(_ id: UUID) {
        lock.lock(); tokens[id] = nil; lock.unlock()
    }

    func handleWarning() {
        lock.lock()
        let running = Array(tokens.values)
        lock.unlock()
        running.forEach { $0.cancelForMemory() }
        if !running.isEmpty { BundleModelProvider.shared.unloadAll() }
    }
}

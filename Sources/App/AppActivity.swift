import UIKit

/// Whether the app is in the background, readable from any thread. iOS does not let background apps submit GPU work,
/// so renders (thumbnails, exports) check this and wait for the app to come back instead of writing a failed result.
enum AppActivity {
    private static let lock = NSLock()
    private static var background = false
    private static var entries = 0
    private static var observers: [NSObjectProtocol] = []

    static var isInBackground: Bool {
        lock.lock()
        defer { lock.unlock() }
        return background
    }

    /// How many times the app has entered the background since launch.
    static var backgroundEntries: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    /// Starts following the app's state. Called once at launch.
    static func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            set(background: true)
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            set(background: false)
        })
    }

    static func set(background value: Bool) {
        lock.lock()
        if value && !background { entries += 1 }
        background = value
        lock.unlock()
    }

    /// Returns once the app is in the foreground.
    static func waitUntilForeground() async {
        while isInBackground {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }
}

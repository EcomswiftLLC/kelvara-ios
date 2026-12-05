import SwiftUI
import UIKit

@main
struct KelvaraApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var ads = AdsManager.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        KVAppearance.configure()
        AppActivity.start()
        #if DEBUG
        DebugScreens.resetIfRequested()
        #endif
        // Exports from an earlier session are no longer being shared.
        Exporter.clearExports()
        ReviewPromptTracker.shared.recordSession()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(ads)
                .preferredColorScheme(.dark)
                .tint(KV.Palette.tungsten)
        }
        .onChange(of: scenePhase) { [old = scenePhase] new in
            if old == .background && new != .background { appState.returnedFromBackground() }
            if new == .background { appState.wentToBackground() }
        }
    }
}

final class AppState: ObservableObject {
    @Published var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: "kv.hasOnboarded") }
    }
    private var backgroundedAt: Date?

    init() {
        hasOnboarded = UserDefaults.standard.bool(forKey: "kv.hasOnboarded")
    }

    func wentToBackground() { backgroundedAt = Date() }

    func returnedFromBackground() {
        if let at = backgroundedAt, Date().timeIntervalSince(at) > 30 * 60 {
            ReviewPromptTracker.shared.recordSession()
        }
        backgroundedAt = nil
    }
}

/// Welcome screen first, then the library. Ads start only after the first frame and after the welcome screen.
struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var ads: AdsManager
    @State private var adsStarted = false

    var body: some View {
        ZStack {
            #if DEBUG
            if let screen = DebugScreens.requested {
                DebugScreens.view(for: screen)
            } else {
                content
            }
            #else
            content
            #endif
        }
        .kvScreen()
        .task(id: appState.hasOnboarded) { await startAdsWhenReady() }
        .onChangeCompat(of: ads.adsReady) { _, ready in
            if ready { RewardedGate.shared.preloadIfPossible() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if appState.hasOnboarded {
            LibraryView().transition(.opacity)
        } else {
            OnboardingView().transition(.opacity)
        }
    }

    private func startAdsWhenReady() async {
        if AppFlags.noAds { return }
        #if DEBUG
        if DebugScreens.requested != nil { return }
        #endif
        guard appState.hasOnboarded, !adsStarted else { return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled, !adsStarted else { return }
        adsStarted = true
        await ads.start()
    }
}

enum AppFlags {
    /// Debug builds only: `-kvNoAds YES` (UI tests and store captures) keeps the consent form and ads away.
    static var noAds: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "kvNoAds")
        #else
        return false
        #endif
    }
}

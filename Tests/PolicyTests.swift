import XCTest
@testable import Kelvara

final class ReviewPromptPolicyTests: XCTestCase {
    private let install = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    /// A state that passes every rule, to be broken one rule at a time.
    private func eligible() -> ReviewPromptPolicy.State {
        ReviewPromptPolicy.State(successfulExports: 3, sessions: 1, installDate: install, lastPromptDate: nil, lastPromptVersion: nil)
    }

    private var now: Date { install.addingTimeInterval(3 * day) }

    private func ask(_ state: ReviewPromptPolicy.State, _ outcome: ReviewPromptPolicy.Outcome = .saved, at time: Date? = nil,
                     version: String = "1.0.0", onScreen: Bool = false) -> Bool {
        ReviewPromptPolicy.shouldPrompt(state: state, outcome: outcome, now: time ?? now, currentVersion: version, shareSheetOnScreen: onScreen)
    }

    func testEligibleAfterTheThirdExport() {
        XCTAssertTrue(ask(eligible()))
        XCTAssertTrue(ask(eligible(), .shared))
        var two = eligible()
        two.successfulExports = 2
        XCTAssertFalse(ask(two), "not before the 3rd export")
    }

    /// (a) only after a real save or share, (e) never after an error or a cancel.
    func testRuleAAndENeedASuccess() {
        XCTAssertFalse(ask(eligible(), .failed))
        XCTAssertFalse(ask(eligible(), .cancelled))
    }

    /// (b) 2 days or 3 sessions since install, boundaries included.
    func testRuleBDaysOrSessions() {
        var state = eligible()
        state.sessions = 2
        XCTAssertFalse(ask(state, at: install.addingTimeInterval(2 * day - 1)))
        XCTAssertTrue(ask(state, at: install.addingTimeInterval(2 * day)))
        state.sessions = 3
        XCTAssertTrue(ask(state, at: install.addingTimeInterval(60)), "3 sessions are enough on day one")
    }

    /// (c) never while a share sheet or the Files picker is on screen.
    func testRuleCNotOverAShareSheet() {
        XCTAssertFalse(ask(eligible(), onScreen: true))
        XCTAssertTrue(ask(eligible(), onScreen: false))
    }

    /// (d) once per version and at most every 120 days.
    func testRuleDOncePerVersionAnd120Days() {
        var state = eligible()
        state.lastPromptVersion = "1.0.0"
        state.lastPromptDate = now.addingTimeInterval(-200 * day)
        XCTAssertFalse(ask(state, version: "1.0.0"), "same version")
        XCTAssertTrue(ask(state, version: "1.1.0"))
        state.lastPromptDate = now.addingTimeInterval(-119 * day)
        XCTAssertFalse(ask(state, version: "1.1.0"), "119 days is too soon")
        state.lastPromptDate = now.addingTimeInterval(-120 * day)
        XCTAssertTrue(ask(state, version: "1.1.0"))
    }

    func testTrackerCountsAndRecords() {
        let suite = "ReviewTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var clock = install
        let tracker = ReviewPromptTracker(defaults: defaults, clock: { clock })
        tracker.recordSession()
        XCTAssertFalse(tracker.recordExport(.saved, shareSheetOnScreen: false, version: "1.0.0"))
        XCTAssertFalse(tracker.recordExport(.failed, shareSheetOnScreen: false, version: "1.0.0"))
        XCTAssertFalse(tracker.recordExport(.shared, shareSheetOnScreen: false, version: "1.0.0"))
        XCTAssertEqual(tracker.state.successfulExports, 2, "failures are not counted")
        clock = install.addingTimeInterval(3 * day)
        XCTAssertFalse(tracker.recordExport(.cancelled, shareSheetOnScreen: false, version: "1.0.0"))
        XCTAssertTrue(tracker.recordExport(.saved, shareSheetOnScreen: false, version: "1.0.0"))
        tracker.recordPromptShown(version: "1.0.0")
        XCTAssertFalse(tracker.recordExport(.saved, shareSheetOnScreen: false, version: "1.0.0"))
        XCTAssertEqual(tracker.state.lastPromptVersion, "1.0.0")
        defaults.removePersistentDomain(forName: suite)
    }

    func testWriteReviewURL() {
        XCTAssertNil(AppInfo.writeReviewURL(appStoreID: ""))
        XCTAssertNil(AppInfo.writeReviewURL(appStoreID: "abc"))
        XCTAssertEqual(AppInfo.writeReviewURL(appStoreID: "6836546948")?.absoluteString, "https://apps.apple.com/app/id6836546948?action=write-review")
        XCTAssertEqual(AppInfo.writeReviewURL()?.absoluteString, "https://apps.apple.com/app/id6840665113?action=write-review")
        XCTAssertEqual(AppInfo.privacyURL.absoluteString, "https://ecomswiftllc.github.io/kelvara/privacy/")
    }
}

final class AdsPolicyTests: XCTestCase {
    /// The only ad is the banner: no full-screen ad type and no second ad unit may come back into the app.
    func testOnlyTheBannerAdIsBuilt() throws {
        let folder = Repo.root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        var swiftCount = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            swiftCount += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            for banned in ["RewardedAd", "InterstitialAd", "AppOpenAd", "FullScreenContentDelegate"] {
                XCTAssertFalse(text.contains(banned), "\(url.lastPathComponent) uses \(banned)")
            }
        }
        XCTAssertGreaterThan(swiftCount, 10, "Sources not readable from \(Repo.root.path)")
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let adKeys = info.keys.filter { $0.hasSuffix("AdUnitID") }
        XCTAssertEqual(adKeys, ["KVBannerAdUnitID"])
    }

    func testUnitIDNormalisation() {
        XCTAssertNil(AdsConfiguration.normalizedUnitID(nil))
        XCTAssertNil(AdsConfiguration.normalizedUnitID(""))
        XCTAssertNil(AdsConfiguration.normalizedUnitID("  "))
        XCTAssertNil(AdsConfiguration.normalizedUnitID("$(ADMOB_BANNER_UNIT_ID)"))
        XCTAssertNil(AdsConfiguration.normalizedUnitID(42))
        XCTAssertEqual(AdsConfiguration.normalizedUnitID(" ca-app-pub-1/2 "), "ca-app-pub-1/2")
    }

    func testDebugBuildUsesGoogleTestIDs() {
        XCTAssertEqual(AdsConfiguration.bannerKey, "KVBannerAdUnitID")
        XCTAssertEqual(AdsConfiguration.bannerUnitID, "ca-app-pub-3940256099942544/2435281174")
        XCTAssertTrue(AdsConfiguration.testDeviceIdentifiers.isEmpty, "never commit a test device id")
        XCTAssertEqual(AdsRequestPolicy.maxContentRating, .general)
    }

    /// Release must carry real ids, never Google's test publisher (release.yml also refuses them).
    func testReleaseConfigHasRealAdMobIDs() throws {
        let text = try XCTUnwrap(Repo.text("Config/Release.xcconfig"), "Config/Release.xcconfig not readable from \(Repo.root.path)")
        func value(_ key: String) -> String? {
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, parts[0] == key { return parts[1] }
            }
            return nil
        }
        let app = try XCTUnwrap(value("ADMOB_APP_ID"))
        let banner = try XCTUnwrap(value("ADMOB_BANNER_UNIT_ID"))
        for id in [app, banner] {
            XCTAssertFalse(id.contains("3940256099942544"), "Google test id in Release: \(id)")
        }
        XCTAssertNotNil(app.range(of: #"^ca-app-pub-\d{16}~\d{10}$"#, options: .regularExpression), app)
        XCTAssertNotNil(banner.range(of: #"^ca-app-pub-\d{16}/\d{10}$"#, options: .regularExpression), banner)
        XCTAssertNil(value("ADMOB_REWARDED_UNIT_ID"), "the banner is the only ad unit")
        // Not the app id of another app in the account.
        XCTAssertFalse(app.contains("9170509399"), "Release has another app's AdMob app id")
    }

    func testDebugConfigKeepsTestIDs() throws {
        let text = try XCTUnwrap(Repo.text("Config/Debug.xcconfig"))
        XCTAssertTrue(text.contains("ca-app-pub-3940256099942544~1458002511"))
    }

    func testInfoPlistAndPrivacyManifest() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertNotNil(info["NSPhotoLibraryAddUsageDescription"])
        XCTAssertNotNil(info["NSUserTrackingUsageDescription"])
        XCTAssertNil(info["NSCameraUsageDescription"])
        XCTAssertNil(info["NSPhotoLibraryUsageDescription"], "the picker needs no read permission")
        XCTAssertNil(info["NSLocationWhenInUseUsageDescription"])
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Kelvara")
        XCTAssertGreaterThan((info["SKAdNetworkItems"] as? [Any])?.count ?? 0, 10)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertTrue((manifest["NSPrivacyTrackingDomains"] as? [Any] ?? []).isEmpty)
        // The app's own code collects nothing (the ad SDKs declare theirs in their own manifests), so nothing here may
        // be marked as used for tracking while NSPrivacyTracking is false.
        XCTAssertEqual((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
    }
}


enum Repo {
    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    static func text(_ relative: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }
}

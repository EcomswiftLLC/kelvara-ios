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

    func testLegalLinks() {
        XCTAssertEqual(AppInfo.termsURL.absoluteString, "https://ecomswiftllc.github.io/kelvara/terms/")
        XCTAssertEqual(AppInfo.supportURL.absoluteString, "https://ecomswiftllc.github.io/kelvara/support/")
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

    /// We cannot prove that no ad ever loads after "Ask App Not to Track" (Google may use other domains), so no text of
    /// ours, in the app or on the website, may promise it. The precise wording is: ads are limited and a banner may
    /// not be shown.
    func testNoTextPromisesNoBannerAfterDecliningTracking() throws {
        var texts: [(String, String)] = []
        let folder = Repo.root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            texts.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
        }
        if let policy = Repo.text("website/legal/privacy-policy.md") { texts.append(("privacy-policy.md", policy)) }
        XCTAssertGreaterThan(texts.count, 10)
        for (name, text) in texts {
            for banned in ["no banner appears", "no banner is shown", "no banner will", "no ad will be shown", "no ads will be shown"] {
                XCTAssertFalse(text.lowercased().contains(banned), "\(name) promises \"\(banned)\"")
            }
        }
        if let policy = Repo.text("website/legal/privacy-policy.md") {
            XCTAssertTrue(policy.contains("a banner may not be shown"), "the privacy policy has the precise wording")
        }
    }

    /// Nothing but the banner (and the one Settings row Google requires where consent can be changed) may know about
    /// consent, tracking or whether ads may be requested: the app is the same in the US and the EEA, with or without
    /// an ad. Every file that mentions them is listed here; a new file that does fails this test and has to be looked at.
    func testOnlyTheBannerAndOneSettingsRowReadConsent() throws {
        let folder = Repo.root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        let tokens = ["canRequestAds", "ConsentInformation", "ATTrackingManager", "adsReady", "privacyOptionsRequired",
                      "AdsManager", "UserMessagingPlatform", "consentRevision"]
        var mentioning: Set<String> = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if tokens.contains(where: { text.contains($0) }) {
                mentioning.insert(url.path.replacingOccurrences(of: folder.path + "/", with: ""))
            }
        }
        XCTAssertEqual(mentioning, ["Ads/AdsManager.swift", "Ads/BannerAdView.swift", "Ads/AdsSupport.swift",
                                    "App/KelvaraApp.swift", "Features/Settings/SettingsView.swift"],
                       "files that know about consent: \(mentioning.sorted())")
        // The Settings row is the only thing in the screens that depends on it.
        let settings = try XCTUnwrap(Repo.text("Sources/Features/Settings/SettingsView.swift"))
        XCTAssertEqual(settings.components(separatedBy: "ads.").count - 1, 2, "Settings uses the ads object in more than the privacy row")
        XCTAssertTrue(settings.contains("ads.privacyOptions"))
        // The row is on screen in every region, so the screen is the same everywhere: one button (choices required) and
        // two plain lines (not required, not available), one per state Google can report.
        XCTAssertEqual(settings.components(separatedBy: "\"Ad privacy choices\"").count - 1, 3)
        for line in ["case .required:", "case .notRequired:", "case .unknown:", "Not required in your region", "Not loaded yet", "Opens Google's ad privacy choices"] {
            XCTAssertTrue(settings.contains(line), "the Settings row has no \(line)")
        }
    }

    /// The two Google SDKs are pinned to the versions the privacy answers were checked against, so a new release cannot
    /// change what the app collects without this test and docs/store/app-privacy.md being looked at.
    func testGoogleSDKsArePinnedToTheCheckedVersions() throws {
        let project = try XCTUnwrap(Repo.text("project.yml"))
        XCTAssertTrue(project.contains("exactVersion: 12.14.0"), "Google Mobile Ads is not pinned to 12.14.0")
        XCTAssertTrue(project.contains("exactVersion: 3.1.0"), "User Messaging Platform is not pinned to 3.1.0")
        XCTAssertFalse(project.contains("from: "), "an SDK is allowed to move to a newer version")
    }

    /// The start order is always consent, tracking prompt, SDK. The tracking prompt waits for the app to be active
    /// instead of being skipped, so the SDK never starts ahead of it.
    func testTrackingPromptWaitsForTheAppInsteadOfBeingSkipped() throws {
        let manager = try XCTUnwrap(Repo.text("Sources/Ads/AdsManager.swift"))
        let tracking = try XCTUnwrap(manager.range(of: "guard await requestTrackingIfNeeded()"))
        let start = try XCTUnwrap(manager.range(of: "        startSDKIfNeeded()\n    }"))
        XCTAssertLessThan(tracking.lowerBound, start.lowerBound, "the SDK starts before the tracking prompt")
        XCTAssertFalse(manager.contains("applicationState == .active else { return }"), "the tracking prompt is skipped when the app is not active")
        for branch in ["Locale", "regionCode", "targetEnvironment"] {
            XCTAssertFalse(manager.contains(branch), "the start sequence looks at \(branch)")
        }
    }

    @MainActor
    func testWaitUntilWaitsForTheConditionThenReturns() async {
        var polls = 0
        let done = await AdsRequestPolicy.waitUntil({ polls += 1; return polls > 3 }, pollNanoseconds: 1_000_000, maxPolls: nil)
        XCTAssertTrue(done)
        XCTAssertEqual(polls, 4)
        let limited = await AdsRequestPolicy.waitUntil({ false }, pollNanoseconds: 1_000_000, maxPolls: 2)
        XCTAssertFalse(limited)
    }

    @MainActor
    func testWaitUntilStopsWhenTheTaskIsCancelled() async {
        let task = Task { @MainActor in
            await AdsRequestPolicy.waitUntil({ false }, pollNanoseconds: 5_000_000, maxPolls: nil)
        }
        try? await Task.sleep(nanoseconds: 30_000_000)
        task.cancel()
        let result = await task.value
        XCTAssertFalse(result)
    }

    /// The app has no network code of its own (photos never leave the device, the samples are in the app), so an empty
    /// library with no connection still offers the samples. The only traffic is the ad SDK's.
    func testTheAppItselfNeverUsesTheNetwork() throws {
        let folder = Repo.root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for api in ["URLSession", "URLRequest", "NWConnection", "NWPathMonitor", "CFNetwork", "WKWebView", "SFSafariViewController"] {
                XCTAssertFalse(text.contains(api), "\(url.lastPathComponent) uses \(api)")
            }
        }
        for sample in SamplePhotos.all {
            XCTAssertNotNil(SamplePhotos.url(sample), "sample \(sample.file) is not in the app")
        }
        // Only the iOS 16 simulator has no RAW decoder, so there alone the RAW sample is left out.
        if #available(iOS 17.0, *) {
            XCTAssertTrue(SamplePhotos.all.contains { $0.ext == "dng" }, "the RAW sample is not offered")
        }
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
        // The app shows the tracking prompt for Google's ads, so the manifest declares tracking, and a manifest that
        // declares tracking must name its tracking domains (an empty list makes App Store Connect refuse the upload).
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, true)
        let domains = manifest["NSPrivacyTrackingDomains"] as? [String] ?? []
        XCTAssertFalse(domains.isEmpty)
        XCTAssertEqual(Set(domains), ["doubleclick.net", "googlesyndication.com", "googleadservices.com"])
        // Only data types with a device identifier may be marked as used for tracking.
        let collected = manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]] ?? []
        let tracked = collected.filter { $0["NSPrivacyCollectedDataTypeTracking"] as? Bool == true }
            .compactMap { $0["NSPrivacyCollectedDataType"] as? String }
        // Google Mobile Ads 12.14.0 flags only the device identifier as used for tracking; the app declares the same.
        XCTAssertEqual(Set(tracked), ["NSPrivacyCollectedDataTypeDeviceID"])
        XCTAssertFalse(collected.contains { ($0["NSPrivacyCollectedDataType"] as? String)?.contains("Photo") == true })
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

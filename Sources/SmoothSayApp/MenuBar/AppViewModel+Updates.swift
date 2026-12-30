import AppKit
import Foundation
import os
import SmoothSayCore

struct VersionLaunchContext {
    let currentShortVersion: String
    let previousShortVersion: String?
    let didUpdateVersion: Bool
    let bundleInstallState: AppBundleInstallState
}

extension AppViewModel {
    static func resolveVersionLaunchContext(
        userDefaults: UserDefaults,
        bundle: Bundle = .main
    ) -> VersionLaunchContext {
        let resolvedShortVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0-dev"
        let previousVersion = AppSettingsStore.loadLastLaunchedShortVersion(from: userDefaults)
        let versionChanged = ChangelogParser.didVersionChange(
            previous: previousVersion,
            current: resolvedShortVersion
        )
        if resolvedShortVersion.caseInsensitiveCompare("0.0.0-dev") != .orderedSame {
            AppSettingsStore.saveLastLaunchedShortVersion(resolvedShortVersion, to: userDefaults)
        }
        return VersionLaunchContext(
            currentShortVersion: resolvedShortVersion,
            previousShortVersion: previousVersion,
            didUpdateVersion: versionChanged,
            bundleInstallState: AppBundleLocationInspector.inspect(bundleURL: bundle.bundleURL)
        )
    }

    static func makeInitialChangelogSnapshot() -> ChangelogSnapshot {
        ChangelogSnapshot(
            releases: ChangelogParser.parseMarkdown(ChangelogStore.defaultBundledChangelog() ?? ""),
            source: .bundledFallback,
            lastUpdated: nil
        )
    }

    static func makeInitialEnglishChangelogSnapshot() -> ChangelogSnapshot {
        ChangelogSnapshot(
            releases: ChangelogParser.parseMarkdown(ChangelogStore.defaultEnglishBundledChangelog() ?? ""),
            source: .bundledFallback,
            lastUpdated: nil
        )
    }

    static func makeEnglishChangelogStore() -> ChangelogStore {
        ChangelogStore(
            feedURL: ChangelogStore.defaultEnglishFeedURL,
            cacheDirectory: ChangelogStore.defaultEnglishCacheDirectory(),
            bundledChangelogProvider: ChangelogStore.defaultEnglishBundledChangelog
        )
    }

    /// Returns the active changelog snapshot matching `uiLanguage`.
    var activeChangelogSnapshot: ChangelogSnapshot {
        uiLanguage == .english ? englishChangelogSnapshot : changelogSnapshot
    }

    /// Returns release notes localized to the currently selected `uiLanguage` (`Russian` or `English`),
    /// using the dedicated remote `releases.en.json` feed for English with bundled fallback.
    var localizedChangelogReleases: [ReleaseNote] {
        guard uiLanguage == .english else {
            return changelogSnapshot.releases
        }
        let englishReleases = englishChangelogSnapshot.releases
        guard !englishReleases.isEmpty else {
            return changelogSnapshot.releases
        }
        let englishByVersion = Dictionary(
            englishReleases.map { ($0.version.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let russianReleases = changelogSnapshot.releases
        guard !russianReleases.isEmpty else {
            return englishReleases
        }
        // Prefer English entries for all known versions; keep any English-only latest versions at the top.
        let russianSet = Set(russianReleases.map { $0.version.lowercased() })
        let englishOnlyLeading = englishReleases.filter { !russianSet.contains($0.version.lowercased()) }
        return englishOnlyLeading + russianReleases.map { release in
            englishByVersion[release.version.lowercased()] ?? release
        }
    }

    /// Loads cached `releases.json` / `releases.en.json` or falls back to the bundled changelogs.
    func loadCachedChangelog() async {
        async let ruSnapshot = changelogStore.loadCachedOrBundled()
        async let enSnapshot = englishChangelogStore.loadCachedOrBundled()
        changelogSnapshot = await ruSnapshot
        englishChangelogSnapshot = await enSnapshot
    }

    /// Refreshes release notes from both `releases.json` and `releases.en.json` using `ETag` caching.
    func refreshChangelog() async {
        guard !isRefreshingChangelog else { return }
        isRefreshingChangelog = true
        defer { isRefreshingChangelog = false }
        async let ruSnapshot = changelogStore.refresh()
        async let enSnapshot = englishChangelogStore.refresh()
        changelogSnapshot = await ruSnapshot
        englishChangelogSnapshot = await enSnapshot
        hasRefreshedChangelogOnce = true
    }

    /// Fetches remote release notes once per app session when the user opens Updates & Changelog.
    func refreshChangelogIfNeeded() async {
        guard !hasRefreshedChangelogOnce else { return }
        await refreshChangelog()
    }

    /// Whether the running app bundle is a published beta prerelease (e.g. `1.3.0-beta.1`).
    var isRunningBetaBuild: Bool {
        ChangelogParser.isBetaRelease(currentShortVersion)
    }

    /// Switches update channel back to Stable and opens the latest stable GitHub Release for manual downgrade.
    func rollbackToLatestStable() {
        sparkleUpdater.channel = .stable
        if let url = URL(string: "https://github.com/r1soX/SmoothSay/releases/latest") {
            NSWorkspace.shared.open(url)
        }
    }
}

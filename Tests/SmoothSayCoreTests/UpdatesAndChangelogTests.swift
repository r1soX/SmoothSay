import Foundation
import os
import Testing
import SmoothSayCore

private final class MockChangelogHTTPTransport: HTTPTransport, @unchecked Sendable {
    private struct State {
        var responses: [Result<HTTPResponse, any Error>] = []
        var capturedRequests: [URLRequest] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func enqueue(_ result: Result<HTTPResponse, any Error>) {
        state.withLock { state in
            state.responses.append(result)
        }
    }

    func capturedRequests() -> [URLRequest] {
        state.withLock { $0.capturedRequests }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let next = state.withLock { state -> Result<HTTPResponse, any Error>? in
            state.capturedRequests.append(request)
            guard !state.responses.isEmpty else {
                return nil
            }
            return state.responses.removeFirst()
        }

        guard let next else {
            throw URLError(.badServerResponse)
        }
        return try next.get()
    }
}

private func makeChangelogTestDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("smoothsay-updates-tests-\(UUID().uuidString)", isDirectory: true)
}

private let sampleKeepAChangelogMarkdown = """
# Changelog

All notable changes to SmoothSay will be documented in this file.

## [Unreleased]

### Added

### Fixed

## [0.2.0-beta.1] - 2026-12-29

### Added
- Sparkle 2 beta channel updates
- Guided TCC Recovery Banner after updates

### Changed
- Improved ETag caching for offline changelog viewing

### Fixed
- Fixed focus preservation on Electron apps

### Security
- Added EdDSA signature verification

### Breaking
- Requires macOS 14.0 or newer

## [0.1.0] - 2026-12-20

### Added
- Initial Apple Silicon local dictation release

[Unreleased]: https://github.com/r1soX/SmoothSay/compare/v0.2.0-beta.1...HEAD
[0.2.0-beta.1]: https://github.com/r1soX/SmoothSay/releases/tag/v0.2.0-beta.1
[0.1.0]: https://github.com/r1soX/SmoothSay/releases/tag/v0.1.0
"""

@Suite("ChangelogParser, ChangelogStore, Version & Location Helpers")
struct UpdatesAndChangelogTests {
    @Test("Identifies real beta prerelease builds while excluding stable and local dev placeholders")
    func testIsBetaRelease() {
        #expect(ChangelogParser.isBetaRelease("1.3.0-beta.1"))
        #expect(ChangelogParser.isBetaRelease("v1.3.0-beta.2"))
        #expect(!ChangelogParser.isBetaRelease("1.2.0"))
        #expect(!ChangelogParser.isBetaRelease("0.0.0-dev"))
        #expect(!ChangelogParser.isBetaRelease(""))
    }

    @Test("Parses Keep a Changelog stable and beta entries while skipping empty Unreleased")
    func testParseKeepAChangelogMarkdown() {
        let releases = ChangelogParser.parseMarkdown(sampleKeepAChangelogMarkdown)

        #expect(releases.count == 2)

        let beta = releases[0]
        #expect(beta.version == "0.2.0-beta.1")
        #expect(beta.date == "2026-12-29")
        #expect(beta.channel == .beta)
        #expect(beta.sections.map(\.title) == ["Added", "Changed", "Fixed", "Security", "Breaking"])
        #expect(beta.sections[0].items == [
            "Sparkle 2 beta channel updates",
            "Guided TCC Recovery Banner after updates"
        ])
        #expect(beta.sections[1].items == ["Improved ETag caching for offline changelog viewing"])
        #expect(beta.sections[2].items == ["Fixed focus preservation on Electron apps"])
        #expect(beta.sections[3].items == ["Added EdDSA signature verification"])
        #expect(beta.sections[4].items == ["Requires macOS 14.0 or newer"])

        let stable = releases[1]
        #expect(stable.version == "0.1.0")
        #expect(stable.date == "2026-12-20")
        #expect(stable.channel == .stable)
        #expect(stable.sections == [
            ChangelogSection(title: "Added", items: ["Initial Apple Silicon local dictation release"])
        ])
    }

    @Test("Decodes valid releases.json payloads and rejects invalid JSON")
    func testParseReleasesJSON() throws {
        let betaDownloadURL =
            "https://github.com/r1soX/SmoothSay/releases/download/"
            + "v0.2.0-beta.1/SmoothSay-0.2.0-beta.1-arm64.zip"
        let json = """
        {
          "releases": [
            {
              "version": "0.2.0-beta.1",
              "date": "2026-12-29",
              "channel": "beta",
              "sections": [
                { "title": "Added", "items": ["Beta auto-update channel"] }
              ],
              "downloadURL": "\(betaDownloadURL)"
            },
            {
              "version": "0.1.0",
              "date": "2026-12-20",
              "channel": "stable",
              "sections": [
                { "title": "Added", "items": ["Initial release"] }
              ]
            }
          ]
        }
        """
        let releases = try ChangelogParser.parseReleasesJSON(Data(json.utf8))
        #expect(releases.count == 2)
        #expect(releases[0].version == "0.2.0-beta.1")
        #expect(releases[0].channel == .beta)
        #expect(releases[0].downloadURL?.absoluteString == betaDownloadURL)
        #expect(releases[1].version == "0.1.0")
        #expect(releases[1].channel == .stable)
        #expect(releases[1].downloadURL == nil)

        #expect(throws: (any Error).self) {
            _ = try ChangelogParser.parseReleasesJSON(Data("{ invalid json".utf8))
        }
    }

    @Test("ChangelogStore handles 200 ETag, 304 Not Modified, and offline cache")
    func testChangelogStoreETagAndOfflineCache() async {
        let cacheDir = makeChangelogTestDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let remoteJSON = """
        {
          "releases": [
            {
              "version": "0.3.0",
              "date": "2026-12-30",
              "channel": "stable",
              "sections": [
                { "title": "Added", "items": ["Remote release note"] }
              ]
            }
          ]
        }
        """

        let transport = MockChangelogHTTPTransport()
        transport.enqueue(.success(HTTPResponse(
            statusCode: 200,
            data: Data(remoteJSON.utf8),
            headers: ["ETag": "\"etag-v0.3.0\""]
        )))
        transport.enqueue(.success(HTTPResponse(
            statusCode: 304,
            data: Data(),
            headers: ["ETag": "\"etag-v0.3.0\""]
        )))
        transport.enqueue(.failure(URLError(.notConnectedToInternet)))

        let store = ChangelogStore(
            cacheDirectory: cacheDir,
            bundledChangelogProvider: { sampleKeepAChangelogMarkdown },
            transport: transport
        )

        let freshSnapshot = await store.refresh()
        #expect(freshSnapshot.source == .remoteFresh)
        #expect(freshSnapshot.releases.map(\.version) == ["0.3.0"])
        #expect(freshSnapshot.lastUpdated != nil)

        let notModifiedSnapshot = await store.refresh()
        #expect(notModifiedSnapshot.source == .remoteNotModifiedCache)
        #expect(notModifiedSnapshot.releases.map(\.version) == ["0.3.0"])

        let requests = transport.capturedRequests()
        #expect(requests.count == 2)
        #expect(requests[0].value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"etag-v0.3.0\"")

        let offlineCachedSnapshot = await store.refresh()
        #expect(offlineCachedSnapshot.source == .localCacheOffline)
        #expect(offlineCachedSnapshot.releases.map(\.version) == ["0.3.0"])
        #expect(await store.loadCachedOrBundled().source == .localCacheOffline)
    }

    @Test("ChangelogStore reloads cached releases from disk across fresh instances")
    func testChangelogStoreDiskPersistenceAcrossInstances() async {
        let cacheDir = makeChangelogTestDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let remoteJSON = """
        {
          "releases": [
            { "version": "0.3.0", "date": "2026-12-30", "channel": "stable", "sections": [] }
          ]
        }
        """

        let transport = MockChangelogHTTPTransport()
        transport.enqueue(.success(HTTPResponse(
            statusCode: 200,
            data: Data(remoteJSON.utf8),
            headers: ["ETag": "\"etag-v0.3.0\""]
        )))
        transport.enqueue(.success(HTTPResponse(statusCode: 304, data: Data())))

        let writerStore = ChangelogStore(
            cacheDirectory: cacheDir,
            bundledChangelogProvider: { sampleKeepAChangelogMarkdown },
            transport: transport
        )
        _ = await writerStore.refresh()

        let readerStore = ChangelogStore(
            cacheDirectory: cacheDir,
            bundledChangelogProvider: { sampleKeepAChangelogMarkdown },
            transport: transport
        )
        let cachedSnapshot = await readerStore.loadCachedOrBundled()
        #expect(cachedSnapshot.source == .localCacheOffline)
        #expect(cachedSnapshot.releases.map(\.version) == ["0.3.0"])

        let notModified = await readerStore.refresh()
        #expect(notModified.source == .remoteNotModifiedCache)
        #expect(transport.capturedRequests().last?.value(forHTTPHeaderField: "If-None-Match") == "\"etag-v0.3.0\"")
    }

    @Test("ChangelogStore falls back to bundled CHANGELOG.md when offline without cache")
    func testChangelogStoreBundledFallbackWithoutCache() async {
        let emptyCacheDir = makeChangelogTestDirectory()
        defer { try? FileManager.default.removeItem(at: emptyCacheDir) }

        let offlineTransport = MockChangelogHTTPTransport()
        offlineTransport.enqueue(.failure(URLError(.notConnectedToInternet)))
        offlineTransport.enqueue(.success(HTTPResponse(statusCode: 500, data: Data())))

        let fallbackStore = ChangelogStore(
            cacheDirectory: emptyCacheDir,
            bundledChangelogProvider: { sampleKeepAChangelogMarkdown },
            transport: offlineTransport
        )

        let coldSnapshot = await fallbackStore.loadCachedOrBundled()
        #expect(coldSnapshot.source == .bundledFallback)
        #expect(coldSnapshot.releases.map(\.version) == ["0.2.0-beta.1", "0.1.0"])

        let networkErrorSnapshot = await fallbackStore.refresh()
        #expect(networkErrorSnapshot.source == .bundledFallback)
        #expect(networkErrorSnapshot.releases.map(\.version) == ["0.2.0-beta.1", "0.1.0"])
        #expect(networkErrorSnapshot.lastUpdated == nil)

        let serverErrorSnapshot = await fallbackStore.refresh()
        #expect(serverErrorSnapshot.source == .bundledFallback)
        #expect(serverErrorSnapshot.releases.map(\.version) == ["0.2.0-beta.1", "0.1.0"])
    }

    @Test("AppBundleLocationInspector classifies Applications, Volumes/AppTranslocation, and DerivedData")
    func testAppBundleLocationInspector() {
        let applicationsURL = URL(fileURLWithPath: "/Applications/SmoothSay.app")
        #expect(
            AppBundleLocationInspector.inspect(bundleURL: applicationsURL, isWritable: true)
                == .installedInApplications
        )
        let userApplicationsURL = URL(fileURLWithPath: "/Users/vladislav/Applications/SmoothSay.app")
        #expect(
            AppBundleLocationInspector.inspect(bundleURL: userApplicationsURL, isWritable: true)
                == .installedInApplications
        )
        #expect(
            AppBundleLocationInspector.inspect(bundleURL: applicationsURL, isWritable: false)
                == .translocatedOrReadOnly(path: "/Applications/SmoothSay.app")
        )

        let dmgURL = URL(fileURLWithPath: "/Volumes/SmoothSay/SmoothSay.app")
        #expect(
            AppBundleLocationInspector.inspect(bundleURL: dmgURL, isWritable: false)
                == .translocatedOrReadOnly(path: "/Volumes/SmoothSay/SmoothSay.app")
        )

        let translocatedPath = "/private/var/folders/xx/yy/T/AppTranslocation/1234-ABCD/d/SmoothSay.app"
        let translocatedURL = URL(fileURLWithPath: translocatedPath)
        #expect(
            AppBundleLocationInspector.inspect(bundleURL: translocatedURL, isWritable: false)
                == .translocatedOrReadOnly(path: translocatedPath)
        )

        let derivedDataPath =
            "/Users/dev/Library/Developer/Xcode/DerivedData/SmoothSay-abc/Build/Products/Debug/SmoothSay.app"
        let derivedDataURL = URL(fileURLWithPath: derivedDataPath)
        #expect(
            AppBundleLocationInspector.inspect(bundleURL: derivedDataURL, isWritable: true)
                == .developmentBuild(path: derivedDataPath)
        )
    }

    @Test("ChangelogParser.didVersionChange ignores 0.0.0-dev and nil first launch, detects real upgrades")
    func testDidVersionChangeAndChannelDetection() {
        #expect(ChangelogParser.channel(forVersion: "0.1.0") == .stable)
        #expect(ChangelogParser.channel(forVersion: "0.2.0-beta.1") == .beta)

        #expect(ChangelogParser.didVersionChange(previous: nil, current: "0.1.0") == false)
        #expect(ChangelogParser.didVersionChange(previous: "0.0.0-dev", current: "0.1.0") == false)
        #expect(ChangelogParser.didVersionChange(previous: "0.1.0", current: "0.0.0-dev") == false)
        #expect(ChangelogParser.didVersionChange(previous: "0.0.0-dev", current: "0.0.0-dev") == false)
        #expect(ChangelogParser.didVersionChange(previous: "0.1.0", current: "0.1.0") == false)
        #expect(ChangelogParser.didVersionChange(previous: "0.1.0", current: "0.2.0") == true)
        #expect(ChangelogParser.didVersionChange(previous: "0.2.0-beta.1", current: "0.2.0") == true)
    }
}

import XCTest
import SwiftUI
import UIKit
@testable import SayoSign

@MainActor
final class UpdateVersionTests: XCTestCase {
    func testUpdateChecksBypassCachesAndRecoverAfterOfflineLaunch() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var requests: [URLRequest] = []
        var offline = false
        let fetch: (URLRequest) async throws -> (Data, URLResponse) = { request in
            requests.append(request)
            if offline { throw URLError(.notConnectedToInternet) }
            let data = Data(#"[{"tag_name":"v999.0","draft":false,"prerelease":false,"html_url":"https://example.org","assets":[]}]"#.utf8)
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let store = UpdateStore(defaults: defaults, fetch: fetch)
        await store.checkIfNeeded()
        await store.checkIfNeeded()
        XCTAssertEqual(requests.count, 1)
        await store.check(force: true)
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(Set(requests.compactMap(\.url)).count, 2)
        XCTAssertTrue(requests.allSatisfy { $0.cachePolicy == .reloadIgnoringLocalCacheData })
        XCTAssertEqual(store.phase, .available)

        let relaunched = UpdateStore(defaults: defaults, fetch: fetch)
        XCTAssertNil(relaunched.release)
        offline = true
        await relaunched.checkIfNeeded()
        XCTAssertEqual(requests.count, 3)
        XCTAssertTrue(relaunched.usingCache)
        XCTAssertEqual(relaunched.latestVersion, "999.0")
        guard case .failed = relaunched.phase else { return XCTFail("Offline result must be marked stale") }
        offline = false
        await relaunched.checkIfNeeded()
        XCTAssertEqual(requests.count, 4)
        XCTAssertFalse(relaunched.usingCache)
        XCTAssertEqual(relaunched.phase, .available)
    }

    func testOlderReleaseIsNotShownAfterUpgradeWhenOffline() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = UpdateStore(defaults: defaults) { request in
            let data = Data(#"[{"tag_name":"v1.4.3","draft":false,"prerelease":false,"html_url":"https://example.org","assets":[]}]"#.utf8)
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        await old.check()
        XCTAssertEqual(old.latestVersion, "1.4.3")
        let upgraded = UpdateStore(defaults: defaults) { _ in throw URLError(.notConnectedToInternet) }
        await upgraded.checkIfNeeded()
        XCTAssertNil(upgraded.latestVersion)
        XCTAssertFalse(upgraded.usingCache)
    }

    func testLatestSourceBypassesStaleRedirectsWithoutChangingSubscription() throws {
        let link = "https://github.com/DeraDream/SayoSign/releases/latest/download/source.json"
        for suffix in ["", "?t=144&key=a%2Bb%26c#section"] {
            let url = try XCTUnwrap(URL(string: link + suffix))
            let request = RepoParser.sourceRequest(url)
            let first = try XCTUnwrap(request.url)
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertNotEqual(first, RepoParser.sourceRequest(url).url)
            XCTAssertEqual(first.fragment, url.fragment)
            let query = try XCTUnwrap(URLComponents(url: first, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
            XCTAssertTrue(query.hasPrefix(suffix.isEmpty ? "_sayo_refresh=" : "t=144&key=a%2Bb%26c&_sayo_refresh="))
            XCTAssertEqual(RepoParser.parse(["apps": []], url: url, id: UUID()).url, link + suffix)
        }
        for link in ["https://github.com/owner/repo/releases/download/v1/source.json",
                     "https://github.com.example.org/owner/repo/releases/latest/download/source.json",
                     "https://example.org/source.json?signature=a%2Bb"] {
            let url = try XCTUnwrap(URL(string: link))
            XCTAssertEqual(RepoParser.sourceRequest(url).url, url)
        }
    }

    func testSourceActions() {
        XCTAssertEqual(SourceAction.resolve(local: nil, remote: "1.0"), .get)
        XCTAssertEqual(SourceAction.resolve(local: "1.9", remote: "1.10"), .update)
        XCTAssertEqual(SourceAction.resolve(local: "1.4.2", remote: "v1.4.2"), .redownload)
        XCTAssertEqual(SourceAction.resolve(local: "1.4.2", remote: "1.4.1"), .downgrade)
        XCTAssertTrue(SourceAction.resolve(local: "2", remote: "1").requiresConfirmation)
        XCTAssertTrue(SourceAction.resolve(local: "1", remote: "").requiresConfirmation)
        XCTAssertTrue(SourceAction.resolve(local: "1", remote: "1-beta").requiresConfirmation)
        XCTAssertFalse(SourceAction.resolve(local: "2.0", remote: "2").requiresConfirmation)
    }

    func testReleaseHistoryAndPictures() throws {
        let base = URL(string: "https://example.org/feed.json")!
        let versions = [
            ["version": "2.10.1", "downloadURL": "current.ipa", "buildVersion": "7"],
            ["version": "2.9", "downloadURL": "previous.ipa",
             "localizedDescription": "Changes\n![s](screen.png)\n<img src=\"https://example.org/demo.png\">"],
            ["version": "2.8", "downloadURL": "javascript:invalid"]
        ]
        let source = RepoParser.parse(["apps": [["name": "Demo", "bundleID": "demo", "versions": versions,
                                                  "screenshots": ["iphone": [["imageURL": "first.png"]]]]]], url: base, id: UUID())
        let app = try XCTUnwrap(source.apps.first)
        XCTAssertEqual(app.screenshots, ["https://example.org/first.png"])
        XCTAssertEqual(app.releases?.count, 2)
        let extra = SourceRelease(version: "v2.10.1", date: "", size: 23, downloadURL: "mirror", notes: "Fixed")
        let result = SourceRelease.merged(app, github: [extra])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].notes, "Fixed")
        XCTAssertEqual(result[0].downloadURL, "https://example.org/current.ipa")
        XCTAssertEqual(result[1].notes, "Changes")
        XCTAssertEqual(result[1].pictures, ["https://example.org/screen.png", "https://example.org/demo.png"])
        XCTAssertEqual(app.selecting(result[1]).downloadURL, "https://example.org/previous.ipa")
        XCTAssertEqual(app.selecting(result[1]).sourceID, app.sourceID)
    }

    func testGitHubHistoryFiltersAssets() throws {
        let root = "https://github.com/owner/project/releases/download/v2/"
        let git = try XCTUnwrap(GitHubHistory(root + "Demo.ipa"))
        XCTAssertNil(GitHubHistory("https://github.com.example.org/a/b/releases/download/v2/test.ipa"))
        let assets = ["other.ipa", "Demo.ipa", "Demo.zip"].map {
            GitHubHistory.Release.Asset(name: $0, size: 20, browser_download_url: root + $0)
        }
        func release(_ items: [GitHubHistory.Release.Asset], beta: Bool = false) -> GitHubHistory.Release {
            .init(tag_name: "v2", published_at: nil, body: "Notes", draft: false, prerelease: beta, assets: items)
        }
        XCTAssertEqual(git.convert(release(assets))?.downloadURL, root + "Demo.ipa")
        XCTAssertEqual(git.convert(release(assets))?.version, "2")
        XCTAssertNil(git.convert(release(assets, beta: true)))
        XCTAssertNil(git.convert(release([assets[2]])))
        XCTAssertNil(git.convert(release([assets[0], assets[0]])))
    }

    func testAutomaticAndManualSourceRefresh() async {
        actor Counter {
            var calls: [UUID: Int] = [:]
            func fetch(_ url: URL, _ id: UUID) async throws -> RepoSource {
                calls[id, default: 0] += 1
                try await Task.sleep(nanoseconds: 50_000_000)
                if url.lastPathComponent == "offline" { throw URLError(.notConnectedToInternet) }
                return RepoSource(id: id, url: url.absoluteString, name: "Refreshed", apps: [])
            }
        }
        let counter = Counter()
        let fetch: @Sendable (URL, UUID) async throws -> RepoSource = { try await counter.fetch($0, $1) }
        let state = AppState()
        let original = state.sources
        defer { state.sources = original; state.save() }
        let now = Date()
        let fresh = RepoSource(id: UUID(), url: "https://example.org/new", name: "New", lastRefresh: now, apps: [])
        let stale = RepoSource(id: UUID(), url: "https://example.org/old", name: "Old", lastRefresh: now.addingTimeInterval(-900), apps: [])
        let failed = RepoSource(id: UUID(), url: "https://example.org/offline", name: "Keep", apps: [])
        state.sources = [fresh, stale, failed]
        async let launch: Void = state.refreshSources(now: now, fetch: fetch)
        async let active: Void = state.refreshSources(now: now, fetch: fetch)
        _ = await (launch, active)
        await state.refreshSources(now: now.addingTimeInterval(899), fetch: fetch)
        var calls = await counter.calls
        XCTAssertEqual(calls, [stale.id: 1, failed.id: 1])
        XCTAssertEqual(state.sources.map { $0.name }, ["New", "Refreshed", "Keep"])
        await state.refreshSources(force: true, now: now.addingTimeInterval(899), fetch: fetch)
        calls = await counter.calls
        XCTAssertEqual(calls, [fresh.id: 1, stale.id: 2, failed.id: 2])
        await state.refreshSources(now: now.addingTimeInterval(1799), fetch: fetch)
        calls = await counter.calls
        XCTAssertEqual(calls, [fresh.id: 2, stale.id: 3, failed.id: 3])
    }

    func testEditingSourceValidatesBeforeReplacing() async throws {
        let state = AppState()
        let original = state.sources
        defer { state.sources = original; state.save() }
        let a = RepoSource(id: UUID(), url: "https://example.org/old", name: "Old", lastRefresh: Date(), apps: [])
        let b = RepoSource(id: UUID(), url: "https://example.org/other", name: "Other", apps: [])
        state.sources = [a, b]
        for raw in ["", "file:///tmp/app.json", "  " + b.url] {
            do {
                try await state.saveSource(raw, replacing: a) { _, _ in
                    XCTFail("Invalid or duplicate URL reached the network")
                    return b
                }
                XCTFail("Unexpected save")
            } catch { XCTAssertEqual(state.sources, [a, b]) }
        }
        do {
            try await state.saveSource("example.org/offline", replacing: a) { _, _ in throw URLError(.timedOut) }
            XCTFail("Unexpected save")
        } catch { XCTAssertEqual(state.sources, [a, b]) }
        let new = try await state.saveSource(" example.org/new?channel=beta ", replacing: a) { url, id in
            try RepoParser.validatedSource(["apps": [["name": "New", "downloadURL": "app.ipa"]]], url: url, id: id)
        }
        XCTAssertEqual(new.url, "https://example.org/new?channel=beta")
        XCTAssertEqual(new.id, a.id)
        XCTAssertEqual(new.apps.first?.sourceID, a.id)
        XCTAssertEqual(state.sources, [new, b])
        XCTAssertEqual(AppState().sources, [new, b])
        XCTAssertEqual(state.sourceRefreshes[a.id]?.running, false)
    }

    func testEditingSourceWinsAgainstOldRefresh() async throws {
        let state = AppState()
        let original = state.sources
        defer { state.sources = original; state.save() }
        let old = RepoSource(id: UUID(), url: "https://example.org/old", name: "Old", apps: [])
        state.sources = [old]
        let refresh = Task {
            await state.refreshSources(only: old.id) { _, _ in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                return old
            }
        }
        for _ in 0..<200 {
            if state.sourceRefreshes[old.id]?.running == true { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(state.sourceRefreshes[old.id]?.running, true)
        let new = try await state.saveSource("https://example.org/new", replacing: old) { url, id in
            RepoSource(id: id, url: url.absoluteString, name: "New", apps: [])
        }
        await refresh.value
        XCTAssertEqual(state.sources, [new])
        state.removeSource(new)
        do {
            try await state.saveSource(old.url, replacing: new) { _, _ in old }
            XCTFail("A removed source was restored")
        } catch { XCTAssertTrue(state.sources.isEmpty) }
    }

    func testIndependentSourceRefreshAndRetry() async throws {
        let state = AppState()
        let original = state.sources
        defer { state.sources = original; state.save() }
        let now = Date()
        let a = RepoSource(id: UUID(), url: "https://example.org/a", name: "Cached", lastRefresh: now, apps: [])
        let b = RepoSource(id: UUID(), url: "https://example.org/b", name: "Other", apps: [])
        state.sources = [a, b]
        await state.refreshSources(only: a.id) { _, id in
            XCTAssertEqual(id, a.id)
            throw URLError(.timedOut)
        }
        XCTAssertEqual(state.sources, [a, b])
        XCTAssertNil(state.sourceRefreshes[b.id])
        XCTAssertNotNil(state.sourceRefreshes[a.id]?.error)
        XCTAssertNotNil(state.sourceRefreshes[a.id]?.milliseconds)
        await state.refreshSources(only: a.id) { url, id in
            RepoSource(id: id, url: url.absoluteString, name: "New", lastRefresh: Date(), apps: [])
        }
        XCTAssertEqual(state.sources.map(\.name), ["New", "Other"])
        XCTAssertNil(state.sourceRefreshes[a.id]?.error)
        XCTAssertEqual(state.sourceRefreshes[a.id]?.running, false)
    }

    func testSlowSourceDoesNotDelayOthersOrReturnAfterRemoval() async throws {
        let state = AppState()
        let original = state.sources
        defer { state.sources = original; state.save() }
        let slow = RepoSource(id: UUID(), url: "https://example.org/slow", name: "Slow", apps: [])
        let fast = RepoSource(id: UUID(), url: "https://example.org/fast", name: "Fast", apps: [])
        state.sources = [slow, fast]
        let refresh = Task {
            await state.refreshSources(force: true) { url, id in
                if id == slow.id { try? await Task.sleep(nanoseconds: 5_000_000_000) }
                return RepoSource(id: id, url: url.absoluteString, name: "Done", apps: [])
            }
        }
        for _ in 0..<200 {
            if state.sources.last?.name == "Done" { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(state.sources.map(\.name), ["Slow", "Done"])
        XCTAssertEqual(state.sourceRefreshes[slow.id]?.running, true)
        XCTAssertEqual(state.sourceRefreshes[fast.id]?.running, false)
        let joined = Task {
            await state.refreshSources(only: slow.id) { _, _ in
                XCTFail("Duplicate request")
                return slow
            }
        }
        await Task.yield()
        state.removeSource(slow)
        await refresh.value
        await joined.value
        XCTAssertNil(state.sourceRefreshes[slow.id])
        XCTAssertEqual(state.sources.map(\.id), [fast.id])
    }

    func testInvalidSourceDoesNotLookLikeAnEmptyCatalog() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/source"))
        for json: Any in [["error": "offline"], ["apps": [["name": "Missing URL"]]], ["apps": "invalid"]] as [Any] {
            XCTAssertThrowsError(try RepoParser.validatedSource(json, url: url, id: UUID()))
        }
        XCTAssertTrue(try RepoParser.validatedSource(["apps": []], url: url, id: UUID()).apps.isEmpty)
        XCTAssertTrue(try RepoParser.validatedSource([], url: url, id: UUID()).apps.isEmpty)
    }

    func testUpdatesRespectSourceVersionAndVisibleApps() {
        let state = AppState()
        let id = UUID()
        state.library = [LibraryApp(id: UUID(), name: "Demo", bundleID: "DEMO", version: "2.10.0",
                                    build: "12", minOS: "", size: 1, added: Date(), source: "",
                                    repoID: id, repoVersion: "2.10.1", appFolder: "", hasPlugins: false, encrypted: false)]
        var app = RepoApp(sourceID: id, name: "Demo", bundleID: "demo", developer: "", subtitle: "",
                          description: "", iconURL: "", version: "2.10.1", date: "",
                          downloadURL: "https://example.org/a.ipa", size: 1, screenshots: [])
        var other = app
        other.sourceID = UUID()
        other.version = "3.0"
        state.sources = [RepoSource(id: id, url: "", name: "Preferred", apps: [app]),
                         RepoSource(id: other.sourceID, url: "", name: "Other", apps: [other])]
        XCTAssertTrue(state.availableUpdates(in: [app, other]).isEmpty)
        app.version = "2.10.2"
        state.sources[0].apps = [app, app]
        XCTAssertEqual(state.availableUpdates(in: [other, app, app]), [app])
        XCTAssertTrue(state.availableUpdates(in: [other]).isEmpty)
        XCTAssertEqual(state.localApp("demo")?.version, "2.10.0")
    }

    func testSourceCellHeightStaysConstant() {
        let state = AppState()
        let repo = RepoApp(sourceID: UUID(), name: "Example", bundleID: "dev.test.cell",
                           developer: "Example", subtitle: "", description: "", iconURL: "",
                           version: "1.0", date: "", downloadURL: "https://example.com/test.ipa",
                           size: 1000, screenshots: [])
        state.library = [LibraryApp(id: UUID(), name: repo.name, bundleID: repo.bundleID, version: "0.9",
                                    build: "1", minOS: "", size: 1, added: Date(), source: "",
                                    appFolder: "", hasPlugins: false, encrypted: false)]
        func height(_ task: DownloadTask?, update: Bool = false) -> CGFloat {
            state.downloads = [task].compactMap { $0 }
            let row = UIHostingController(rootView: RepoAppRow(app: repo, updateSource: update ? "Source" : nil).environmentObject(state))
            return row.sizeThatFits(in: CGSize(width: 330, height: 600)).height
        }
        let normal = height(nil)
        XCTAssertGreaterThan(normal, 70)
        XCTAssertEqual(height(nil, update: true), normal)
        var task = DownloadTask(name: repo.name, bundleID: repo.bundleID)
        XCTAssertEqual(height(task), normal)
        task.expected = 1000
        task.received = 460
        task.progress = 0.46
        XCTAssertEqual(height(task), normal)
        XCTAssertEqual(height(task, update: true), normal)
        task.importing = true
        XCTAssertEqual(height(task), normal)
        XCTAssertEqual(height(task, update: true), normal)
        XCTAssertEqual(height(nil), normal)
    }

    func testNormalizesReleaseTags() {
        XCTAssertEqual(UpdateStore.normalizedVersion("V1.2.1"), "1.2.1")
        XCTAssertEqual(UpdateStore.normalizedVersion("v1.3.0"), "1.3.0")
        XCTAssertEqual(UpdateStore.normalizedVersion("  1.3.0\n"), "1.3.0")
    }

    func testComparesNumericVersions() {
        XCTAssertEqual(UpdateStore.compareVersions("1.3.0", "1.2.1"), 1)
        XCTAssertEqual(UpdateStore.compareVersions("V1.2.1", "1.2.1"), 0)
        XCTAssertEqual(UpdateStore.compareVersions("1.2", "1.2.0"), 0)
        XCTAssertEqual(UpdateStore.compareVersions("1.10.0", "1.9.9"), 1)
        XCTAssertEqual(UpdateStore.compareVersions("1.2.1", "1.3.0"), -1)
        XCTAssertEqual(UpdateStore.compareVersions("1.3.0-beta", "1.3.0"), 0)
    }

    func testComparesDifferentComponentCounts() {
        XCTAssertEqual(UpdateStore.compareVersions("2.0", "1.99.99"), 1)
        XCTAssertEqual(UpdateStore.compareVersions("1.0", "1.0.1"), -1)
    }
}

@MainActor
final class GreetingTests: XCTestCase {
    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(hour: Int, minute: Int = 0) throws -> Date {
        try XCTUnwrap(utcCalendar().date(from: DateComponents(year: 2026, month: 11, day: 28,
                                                                hour: hour, minute: minute)))
    }

    func testGreetingFollowsTheLocalHour() throws {
        let calendar = utcCalendar()
        XCTAssertEqual(Greeting.key(for: try date(hour: 5), calendar: calendar), "Good morning")
        XCTAssertEqual(Greeting.key(for: try date(hour: 11, minute: 59), calendar: calendar), "Good morning")
        XCTAssertEqual(Greeting.key(for: try date(hour: 12), calendar: calendar), "Good afternoon")
        XCTAssertEqual(Greeting.key(for: try date(hour: 16, minute: 59), calendar: calendar), "Good afternoon")
        XCTAssertEqual(Greeting.key(for: try date(hour: 17), calendar: calendar), "Good evening")
        XCTAssertEqual(Greeting.key(for: try date(hour: 1), calendar: calendar), "Good evening")
        XCTAssertEqual(Greeting.key(for: try date(hour: 4, minute: 59), calendar: calendar), "Good evening")
    }
}

@MainActor
final class SigningStageTests: XCTestCase {
    func testEngineStagesMapToTheFourRealSteps() {
        XCTAssertEqual(SigningStage(engineStage: "copy"), .preparing)
        XCTAssertEqual(SigningStage(engineStage: "profile"), .preparing)
        XCTAssertEqual(SigningStage(engineStage: "prepare"), .processing)
        XCTAssertEqual(SigningStage(engineStage: "resources"), .processing)
        XCTAssertEqual(SigningStage(engineStage: "inject"), .processing)
        XCTAssertEqual(SigningStage(engineStage: "sign"), .signing)
        XCTAssertEqual(SigningStage(engineStage: "zip"), .completing)
        XCTAssertEqual(SigningStage(engineStage: ""), .preparing)
        XCTAssertEqual(SigningStage(engineStage: "Requesting profile from Apple"), .processing)
    }

    func testHumanStageTextKeepsProcessingWithoutInventingProgress() {
        XCTAssertNil(SigningStage.known("Requesting profile from Apple"))
        XCTAssertEqual(SigningStage(engineStage: "Requesting profile from Apple").rawValue, 1)
        XCTAssertEqual(SigningStage.allCases.compactMap { SigningStage.known($0.titleKey) }.count, 0)
    }
}

@MainActor
final class IPAImportTests: XCTestCase {
    private var fixtures: [URL] = []

    override func tearDown() async throws {
        for url in fixtures {
            try? FileManager.default.removeItem(at: url)
        }
        fixtures = []
        try await super.tearDown()
    }

    func testValidIPABecomesAvailableInLibrary() async throws {
        let state = AppState()
        let bundleID = "com.sayosign.importfixture.\(UUID().uuidString.lowercased())"
        let ipa = try makeIPA(displayName: "Import Fixture", bundleID: bundleID)
        let before = state.library.count

        await state.importIPA(ipa)

        XCTAssertEqual(state.library.count, before + 1, "A valid IPA should be added exactly once")
        let imported = try XCTUnwrap(state.library.first { $0.bundleID == bundleID })
        XCTAssertEqual(imported.name, "Import Fixture")
        XCTAssertEqual(imported.version, "9.9.9")
        XCTAssertEqual(imported.build, "42")
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.library.appendingPathComponent(imported.id.uuidString).path))

        state.deleteLibrary(imported)
    }

    func testSharingImportedAppPreservesWholeTreeAndDoesNotCreateSignedEntry() async throws {
        let state = AppState()
        let bundleID = "dev.sayosign.share." + UUID().uuidString.lowercased()
        await state.importIPA(try makeIPA(displayName: "Share Fixture", bundleID: bundleID))
        let app = try XCTUnwrap(state.localApp(bundleID))
        defer { state.deleteLibrary(app) }
        let source = state.appURL(app)
        let info = source.appendingPathComponent("Info.plist")
        let original = try Data(contentsOf: info)
        let extra = source.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("iTunesArtwork")
        try Data([0, 1, 2]).write(to: extra)
        let signed = state.signed
        var file: PackageExport? = try await state.exportImported(app) { _ in }
        let url = try XCTUnwrap(file?.url)
        XCTAssertEqual(url.lastPathComponent, "Share Fixture_9.9.9.ipa")
        XCTAssertEqual(state.signed, signed)
        XCTAssertFalse(state.processing.contains(app.id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        fixtures.append(root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try SayoCore.unzip(url, to: root)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Payload/Fixture.app/Info.plist")), original)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("iTunesArtwork")), Data([0, 1, 2]))
        XCTAssertEqual(try Data(contentsOf: info), original)
        file = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testExportModifiesOnlyTheOutputCopyAndRendersIconSizes() async throws {
        let state = AppState()
        let bundle = "dev.sayosign.export." + UUID().uuidString.lowercased()
        let ipa = try makeIPA(displayName: "Source", bundleID: bundle)
        await state.importIPA(ipa)
        let app = try XCTUnwrap(state.localApp(bundle))
        defer { state.deleteLibrary(app) }
        let source = state.appURL(app)
        let icon = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { context in
            context.cgContext.setFillColor(UIColor.red.cgColor)
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        try icon.write(to: source.appendingPathComponent("AppIcon.png"))
        var draft = PackageDraft()
        draft.repairIcon = true
        draft.properties["TestFlag"] = .init(kind: .boolean, flag: true)
        let signed = state.signed
        let result = try await state.exportModified(app, draft: draft, metadata: .init(name: "Copy", version: "2.0"),
                                                    icon: nil, configuration: SigningConfiguration()) { _ in }
        XCTAssertEqual(result.url.lastPathComponent, "Copy_2.0.ipa")
        XCTAssertEqual(state.signed, signed)
        XCTAssertFalse(state.processing.contains(app.id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        fixtures.append(root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try SayoCore.unzip(result.url, to: root)
        let copy = root.appendingPathComponent("Payload/Fixture.app")
        let info = try PackageDraft.info(in: copy)
        XCTAssertEqual(info["TestFlag"] as? Bool, true)
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Copy")
        let names = try FileManager.default.contentsOfDirectory(atPath: copy.path).filter { $0.hasPrefix("SayoIcon-") }
        let sizes = names.compactMap { UIImage(contentsOfFile: copy.appendingPathComponent($0).path)?.cgImage?.width }
        XCTAssertEqual(sizes.sorted(), [76, 120, 152, 167, 180])
        let original = try PackageDraft.info(in: source)
        XCTAssertEqual(original["CFBundleDisplayName"] as? String, "Source")
        XCTAssertNil(original["TestFlag"])
        XCTAssertNil(original["CFBundleIcons"])
    }

    func testInvalidFileIsRejectedWithoutAddingARow() async throws {
        let state = AppState()
        let bogus = FileManager.default.temporaryDirectory.appendingPathComponent("bogus-\(UUID().uuidString).ipa")
        try Data("not an ipa".utf8).write(to: bogus)
        fixtures.append(bogus)
        let before = state.library.count

        await state.importIPA(bogus)

        XCTAssertEqual(state.library.count, before, "An invalid archive must not enter the library")
        XCTAssertFalse(state.library.contains { $0.name == bogus.lastPathComponent })
        let prefix = L("Could not import this IPA. %@").components(separatedBy: "%@").first ?? ""
        XCTAssertTrue(state.toast?.hasPrefix(prefix) == true,
                      "The user should see a clear import error in the active language")
    }

    func testReimportingSameBundleReplacesTheExistingCopy() async throws {
        let state = AppState()
        let bundleID = "com.sayosign.duplicate.\(UUID().uuidString.lowercased())"
        let first = try makeIPA(displayName: "Fixture One", bundleID: bundleID)
        let second = try makeIPA(displayName: "Fixture Two", bundleID: bundleID)
        let before = state.library.count

        await state.importIPA(first)
        let original = try XCTUnwrap(state.localApp(bundleID))
        let entry = LibraryEntry.signed(SignedApp(id: UUID(), libraryID: original.id, name: original.name,
                                                bundleID: bundleID, version: original.version, certificateName: "Fixture",
                                                signedAt: Date(), ipaFile: "fixture.ipa", size: 100, tweaks: []))
        XCTAssertEqual(entry.original(in: state.library), original)
        await state.importIPA(second)
        XCTAssertNil(entry.original(in: state.library), "Re-sign must not silently use a different import")

        XCTAssertEqual(state.library.count, before + 1, "The same bundle ID should not create a duplicate row")
        XCTAssertEqual(state.library.filter { $0.bundleID == bundleID }.count, 1)
        XCTAssertEqual(state.library.first { $0.bundleID == bundleID }?.name, "Fixture Two")

        if let imported = state.library.first(where: { $0.bundleID == bundleID }) {
            state.deleteLibrary(imported)
        }
    }

    func testSourceReplacementProtectsOriginal() async throws {
        let state = AppState()
        let bundle = "dev.sayosign.test." + UUID().uuidString.lowercased()
        let first = try makeIPA(displayName: "First", bundleID: bundle)
        let next = try makeIPA(displayName: "Next", bundleID: bundle)
        await state.importIPA(first)
        let old = try XCTUnwrap(state.localApp(bundle))
        defer { if let app = state.localApp(bundle) { state.deleteLibrary(app) } }
        var repo = RepoApp(sourceID: UUID(), name: "Fixture", bundleID: bundle, developer: "",
                           subtitle: "", description: "", iconURL: "", version: "10.0", date: "",
                           downloadURL: "https://example.com/test.ipa", size: 0, screenshots: [])
        let active = DownloadTask(name: repo.name, url: URL(string: repo.downloadURL), bundleID: bundle)
        var other = repo
        other.downloadURL += "?mirror"
        XCTAssertTrue(active.matches(other))
        XCTAssertFalse(active.determinate)
        XCTAssertTrue(DownloadTask(name: "Test", importing: true).determinate)
        state.sources.append(RepoSource(id: repo.sourceID, url: "", name: "Fixture", apps: [repo]))
        XCTAssertEqual(state.libraryUpdates[bundle], repo)
        state.sources.removeLast()
        var invalid = repo
        invalid.bundleID += ".wrong"
        do {
            try await state.unpack(next, source: "test", taskID: UUID(), repo: invalid)
            XCTFail("A different bundle ID must be rejected")
        } catch {
            XCTAssertTrue(state.versionReviews.isEmpty)
        }
        for accept in [false, true] {
            let item = repo
            let task = Task { try await state.unpack(next, source: "test", taskID: UUID(), repo: item) }
            defer { task.cancel() }
            for _ in 0..<200 {
                if !state.versionReviews.isEmpty { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            let review = try XCTUnwrap(state.versionReviews.first)
            XCTAssertEqual(review.localVersion, old.version)
            XCTAssertEqual(review.sourceVersion, "10.0")
            XCTAssertEqual(review.app.version, "9.9.9")
            XCTAssertEqual(state.localApp(bundle)?.id, old.id)
            state.resolveVersionReview(review.id, accept: accept)
            XCTAssertTrue(state.versionReviews.isEmpty)
            do {
                try await task.value
                XCTAssertTrue(accept)
            } catch is CancellationError {
                XCTAssertFalse(accept)
                XCTAssertFalse(FileManager.default.fileExists(atPath: state.appURL(review.app).path))
                XCTAssertEqual(state.localApp(bundle)?.id, old.id)
                XCTAssertTrue(FileManager.default.fileExists(atPath: state.appURL(old).path))
            }
        }
        XCTAssertEqual(state.localApp(bundle)?.version, "9.9.9")
        XCTAssertEqual(state.localApp(bundle)?.name, "Next")
        let imported = try XCTUnwrap(AppState().localApp(bundle))
        XCTAssertEqual(imported.comparisonVersion(for: repo.sourceID), "10.0")
        XCTAssertEqual(imported.comparisonVersion(for: UUID()), "9.9.9")
        state.sources.append(RepoSource(id: repo.sourceID, url: "", name: "Fixture", apps: [repo]))
        XCTAssertNil(state.libraryUpdates[bundle])
        var newer = repo
        newer.version = "10.1"
        state.sources[state.sources.count - 1].apps = [newer]
        XCTAssertEqual(state.libraryUpdates[bundle], newer)
        state.sources.removeLast()
        repo.version = old.version
        try await state.unpack(next, source: "test", taskID: UUID(), repo: repo)
        XCTAssertEqual(state.localApp(bundle)?.name, "Next")
        XCTAssertEqual(state.localApp(bundle)?.repoID, repo.sourceID)
        await state.importIPA(first)
        XCTAssertNil(state.localApp(bundle)?.repoVersion)
        XCTAssertNil(state.localApp(bundle)?.repoID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.appURL(old).path))
        XCTAssertEqual(state.library.filter { $0.bundleID == bundle }.count, 1)
    }

    private func makeIPA(displayName: String, bundleID: String) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("fixture-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("Payload/Fixture.app", isDirectory: true)
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleDisplayName": displayName,
            "CFBundleName": displayName,
            "CFBundleIdentifier": bundleID,
            "CFBundleExecutable": "Fixture",
            "CFBundleShortVersionString": "9.9.9",
            "CFBundleVersion": "42",
            "MinimumOSVersion": "15.0"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Info.plist"))
        try Data("fixture".utf8).write(to: app.appendingPathComponent("Fixture"))
        let out = root.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).ipa")
        try SayoCore.zip(root, to: out, level: 1)
        fixtures.append(out)
        fixtures.append(root)
        return out
    }
}

@MainActor
final class SelfUpdateKeepAliveTests: XCTestCase {
    func testLegacySignedRecordsAndOTABuildNumber() throws {
        let record = SignedApp(id: UUID(), libraryID: nil, name: "Test", bundleID: "example.test", version: "1.2",
                               certificateName: "Test", signedAt: Date(), ipaFile: "Test.ipa", size: 1, tweaks: [])
        let old = try JSONDecoder().decode(SignedApp.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(old.manifestVersion, "1.2")
        XCTAssertNil(old.pendingInstall)
        var updated = old
        updated.build = "42"
        updated.pendingInstall = true
        XCTAssertEqual(updated.manifestVersion, "42")
        XCTAssertEqual(updated.version, "1.2")
        let restored = try JSONDecoder().decode(SignedApp.self, from: JSONEncoder().encode(updated))
        XCTAssertEqual(restored.pendingInstall, true)
    }

    func testSelfUpdateReleasesOnlyItsOwnKeepAliveAndCanRetry() async throws {
        let server = InstallServer()
        try await server.start(port: Int.random(in: 30000...45000), secure: false)
        let client = URLSession(configuration: .ephemeral)
        defer { client.invalidateAndCancel() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let update = Served(ipa: dir.appendingPathComponent("self"), bundleID: own.uppercased(),
                            version: "2", title: "Example", icon: nil, token: UUID().uuidString, trace: InstallTrace())
        let other = Served(ipa: dir.appendingPathComponent("other"), bundleID: own + ".other",
                           version: "2", title: "SayoSign", icon: nil, token: UUID().uuidString, trace: InstallTrace())
        let payload = Data((0..<720_000).map { UInt8($0 % 251) })
        try payload.write(to: update.ipa)
        try payload.write(to: other.ipa)
        server.serve(other)
        server.serve(update)
        defer { server.withdraw(other.token); server.withdraw(update.token) }
        func request(_ session: Served, method: String = "GET") -> URLRequest {
            var req = URLRequest(url: URL(string: server.httpBase + "/app.ipa?t=" + session.token)!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            req.httpMethod = method
            return req
        }
        func waitForRelease(_ token: String) async throws {
            for _ in 0..<100 {
                if !server.holdsKeepAlive(token) { return }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTFail("Keep-alive was not released promptly")
        }
        _ = try await Installer.ping(server.httpBase)
        let (head, response) = try await client.data(for: request(update, method: "HEAD"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(head.isEmpty)
        XCTAssertTrue(server.holdsKeepAlive(update.token))
        XCTAssertTrue(server.holdsKeepAlive(other.token))

        XCTAssertEqual((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Accept-Ranges"), "bytes")
        var partial = request(update)
        partial.setValue("bytes=13-300009", forHTTPHeaderField: "Range")
        let (part, partialResponse) = try await client.data(for: partial)
        XCTAssertEqual((partialResponse as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual((partialResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"), "bytes 13-300009/720000")
        XCTAssertEqual(part, payload.subdata(in: 13..<300010))
        XCTAssertTrue(server.holdsKeepAlive(update.token))
        partial.setValue("bytes=720000-", forHTTPHeaderField: "Range")
        let (empty, invalidResponse) = try await client.data(for: partial)
        XCTAssertEqual((invalidResponse as? HTTPURLResponse)?.statusCode, 416)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(server.holdsKeepAlive(update.token))

        let otherRequest = request(other)
        async let regular = client.data(for: otherRequest)
        let (data, _) = try await client.data(for: request(update))
        XCTAssertEqual(data, payload)
        try await waitForRelease(update.token)
        let (otherData, _) = try await regular
        XCTAssertEqual(otherData, payload)
        XCTAssertTrue(server.holdsKeepAlive(other.token))
        XCTAssertTrue(server.isServing(update.ipa))
        server.withdraw(other.token)
        try await waitForRelease(other.token)

        // A prior range probe has its own incomplete-transfer log entry.
        let previousCount = InstallLog.shared.displayedEntries(session: update.trace.id).filter { $0.line.contains("transfer incomplete") }.count
        // Interrupt a retry before EOF. A partial GET must not count as a completed self-update.
        let file = try FileHandle(forWritingTo: update.ipa)
        try file.truncate(atOffset: 64 * 1024 * 1024)
        try file.close()
        let (stream, _) = try await client.bytes(for: request(update))
        stream.task.cancel()
        for _ in 0..<200 {
            if InstallLog.shared.displayedEntries(session: update.trace.id).filter({ $0.line.contains("transfer incomplete") }).count > previousCount { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertGreaterThan(InstallLog.shared.displayedEntries(session: update.trace.id).filter { $0.line.contains("transfer incomplete") }.count, previousCount)
        XCTAssertTrue(server.holdsKeepAlive(update.token))
        try payload.write(to: update.ipa)
        let (retry, _) = try await client.data(for: request(update))
        XCTAssertEqual(retry, payload)
        try await waitForRelease(update.token)
        XCTAssertTrue(server.isServing(update.ipa))
    }
}

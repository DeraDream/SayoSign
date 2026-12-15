import XCTest
import SwiftUI
@testable import SayoSign

@MainActor
final class UpdateVersionTests: XCTestCase {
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

    func testSourceCellHeightStaysConstant() {
        let state = AppState()
        let repo = RepoApp(sourceID: UUID(), name: "Example", bundleID: "dev.test.cell",
                           developer: "Example", subtitle: "", description: "", iconURL: "",
                           version: "1.0", date: "", downloadURL: "https://example.com/test.ipa",
                           size: 1000, screenshots: [])
        func height(_ task: DownloadTask?) -> CGFloat {
            state.downloads = [task].compactMap { $0 }
            let row = UIHostingController(rootView: RepoAppRow(app: repo).environmentObject(state))
            return row.sizeThatFits(in: CGSize(width: 330, height: 600)).height
        }
        let normal = height(nil)
        XCTAssertGreaterThan(normal, 70)
        var task = DownloadTask(name: repo.name, bundleID: repo.bundleID)
        XCTAssertEqual(height(task), normal)
        task.expected = 1000
        task.received = 460
        task.progress = 0.46
        XCTAssertEqual(height(task), normal)
        task.importing = true
        XCTAssertEqual(height(task), normal)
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
        XCTAssertEqual(SigningStage(engineStage: "prepare"), .processing)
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
        await state.importIPA(second)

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

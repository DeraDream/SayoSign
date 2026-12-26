import XCTest
@testable import SayoSign

@MainActor
final class SigningPresetTests: XCTestCase {
    func testPresetDoesNotCopyApplicationIdentityOrAssets() {
        var source = SigningConfiguration()
        source.name = "Source"; source.bundleID = "example.source"
        source.certificate = UUID(); source.plugins = ["Tweaks/test.dylib"]
        source.entitlements = "private"; source.groups = ["group.private"]
        source.extensionProfiles = ["extension": "private"]
        source.removeWatch = false; source.fileSharing = true; source.compression = 9
        let preset = SigningPreset(name: "Test", configuration: source)
        var target = SigningConfiguration()
        target.name = "Target"; target.bundleID = "example.target"
        let applied = preset.applying(to: target)
        XCTAssertEqual(applied.name, "Target")
        XCTAssertEqual(applied.bundleID, "example.target")
        XCTAssertNil(applied.certificate)
        XCTAssertTrue(applied.plugins.isEmpty)
        XCTAssertNil(applied.entitlements)
        XCTAssertNil(applied.groups)
        XCTAssertNil(applied.extensionProfiles)
        XCTAssertFalse(applied.removeWatch)
        XCTAssertTrue(applied.fileSharing)
        XCTAssertEqual(applied.compression, 9)
    }

    func testPresetPersistenceAndUnreadableFileProtection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("presets.json")
        let store = SigningPresetStore(url: url)
        try store.save(name: " Work ", configuration: SigningConfiguration())
        try store.save(name: "work", configuration: SigningConfiguration())
        XCTAssertEqual(store.presets.count, 1)
        XCTAssertEqual(SigningPresetStore(url: url).presets.count, 1)
        let invalid = Data("invalid".utf8)
        try invalid.write(to: url)
        let broken = SigningPresetStore(url: url)
        XCTAssertThrowsError(try broken.save(name: "New", configuration: SigningConfiguration()))
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }

    func testDownloadRecordRoundTripsAcrossLaunch() throws {
        let id = UUID()
        let record = BackgroundDownload(id: id, name: "Example", url: URL(string: "https://example.org/test.ipa")!,
                                        repo: nil, confirmedID: nil, status: .paused, received: 100, expected: 200)
        let decoded = try JSONDecoder().decode(BackgroundDownload.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.status, .paused)
        XCTAssertEqual(decoded.received, 100)
        XCTAssertEqual(decoded.url, record.url)
    }

    func testTabLayoutMigrationAndValidation() throws {
        var settings = AppSettings()
        XCTAssertEqual(settings.visibleTabs, [0, 1, 2, 4, 3])
        settings.tabOrder = [4, 4, -1, 2]
        XCTAssertEqual(settings.visibleTabs, [4, 2, 3])
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.visibleTabs, [4, 2, 3])
    }

    func testPluginMetadataPersists() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PluginMetadataStore(defaults: defaults)
        store.update("Tweaks/example.dylib", metadata: PluginMetadata(group: "Games", version: "1.2"))
        let loaded = PluginMetadataStore(defaults: defaults).values["Tweaks/example.dylib"]
        XCTAssertEqual(loaded?.group, "Games")
        XCTAssertEqual(loaded?.version, "1.2")
        let old = Data(#"{"group":"Games","version":"1.2"}"#.utf8)
        let migrated = try JSONDecoder().decode(PluginMetadata.self, from: old)
        XCTAssertNil(migrated.package)
        XCTAssertNil(migrated.favorite)
        XCTAssertNil(migrated.lastUsed)
    }

    func testUpdatePreferencesPersistCaseInsensitively() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = UUID()
        let store = SourceUpdatePreferences(defaults: defaults)
        store.set(SourceUpdatePreference(sourceID: source, ignored: true), for: "Example.App")
        let loaded = SourceUpdatePreferences(defaults: defaults).preference(for: "example.app")
        XCTAssertEqual(loaded.sourceID, source)
        XCTAssertTrue(loaded.ignored)
    }
}

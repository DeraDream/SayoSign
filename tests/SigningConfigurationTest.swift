// swiftc app/Sources/SigningConfiguration.swift tests/SigningConfigurationTest.swift -o /tmp/signing-config-test
import Foundation

// Stand-ins for the iOS-only application environment.
func L(_ key: String) -> String { key }
func LF(_ key: String, _ value: String) -> String { String(format: key, value) }
struct SayoError: Error { init(_ message: String) {} }
struct LibraryApp { var name: String; var bundleID: String; var version: String }
enum Paths {
    static let fm = FileManager.default
    static let support = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    static var tweaks: URL { dir("Tweaks") }
    static func dir(_ name: String) -> URL {
        let folder = support.appendingPathComponent(name)
        try! fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

@main
struct SigningConfigurationTest {
    @MainActor static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = Paths.dir("Records")
        defer {
            try? Paths.fm.removeItem(at: Paths.support)
            defaults.removePersistentDomain(forName: suite)
        }
        var c = SigningConfiguration()
        for remove in [true, false] {
            c.removePlugins = remove
            let data = try JSONEncoder().encode(c)
            let legacy = try JSONDecoder().decode(SigningConfiguration.self, from: data)
            precondition(legacy.effectiveExtensionMode == (remove ? .remove : .automatic))
            precondition(legacy.smartCompression == nil)
        }
        var smart = c
        smart.smartCompression = true
        let roundTrip = try JSONDecoder().decode(SigningConfiguration.self, from: JSONEncoder().encode(smart))
        precondition(roundTrip.smartCompression == true && roundTrip.compression == nil)
        c.extensionMode = .preserve
        c.extensionProfiles = ["dev.test.widget": "SigningAssets/widget.mobileprovision"]
        precondition(c.references.contains("SigningAssets/widget.mobileprovision"))
        func output() throws -> String { try c.outputName(app: "A/B", version: "2", id: "dev.test") }
        let initial = try output()
        precondition(initial == "A-B_2.ipa")
        c.naming = .custom
        for bad in ["../bad", "X\\Y", "a:b", ".ipa", ".hidden", String(repeating: "中", count: 81)] {
            c.filename = bad
            precondition((try? output()) == nil)
        }
        c.filename = "  示例.IPA.ipa "
        let file = try output()
        precondition(file == "示例.ipa")
        c.version = "3"; c.build = "4"; c.bundleID = "dev.copy"
        c.compression = 6; c.install = true; c.certificate = UUID()
        let source = Paths.support.appendingPathComponent("test.dylib")
        try Data([1]).write(to: source)
        let first = try SigningAssets.store(source)
        let second = try SigningAssets.store(source)
        precondition(first != second && SigningAssets.files().count == 2)
        c.plugins = [SigningAssets.key(first)]
        let store = SigningStore(root: root, defaults: defaults)
        let app = LibraryApp(name: "A", bundleID: "dev.test", version: "1")
        try store.remember(app, config: c)
        try store.remember(LibraryApp(name: "A", bundleID: app.bundleID, version: "2"), config: c)
        // Non-app-specific records from old versions must not become history or protect unused assets.
        var legacyConfig = SigningConfiguration()
        legacyConfig.plugins = [SigningAssets.key(second)]
        let legacy = SigningRecord(name: "Legacy", config: legacyConfig)
        try JSONEncoder().encode(legacy).write(to: store.file(legacy.id))
        store.historyMode = 1
        let copy = SigningStore(root: root, defaults: defaults)
        precondition(copy.history.count == 1 && copy.history[0].version == "2" && copy.history[0].config == c)
        precondition(copy.historyMode == 1 && !copy.unreadable && copy.references == c.references)
        try copy.remove(copy.history[0].id)
        precondition(copy.history.isEmpty && copy.references.isEmpty)
        precondition(Paths.fm.fileExists(atPath: copy.file(legacy.id).path))
        copy.historyMode = 2
        try copy.remember(app, config: c)
        precondition(copy.history.isEmpty)
        precondition((try? SigningAssets.resolve("Tweaks/..")) == nil)
        try Paths.fm.removeItem(at: first)
        precondition((try? SigningAssets.resolve(c.plugins[0])) == nil)
        try Paths.fm.createSymbolicLink(at: first, withDestinationURL: second)
        precondition((try? SigningAssets.resolve(c.plugins[0])) == nil)
        print("PASS")
    }
}

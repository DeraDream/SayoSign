import Foundation

// swiftc app/Sources/PluginSelection.swift tests/PluginSelectionTest.swift -o plugin-selection-test
func L(_ key: String) -> String { key }
struct SayoError: Error { init(_ message: String) {} }
struct PluginMetadata { var version: String; var package: String? }
enum Paths { static let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true) }
enum SigningAssets {
    static func key(_ file: URL) -> String { "SigningAssets/" + file.deletingLastPathComponent().lastPathComponent + "/" + file.lastPathComponent }
    static func isPlugin(_ file: URL) -> Bool { ["dylib", "deb", "framework"].contains(file.pathExtension.lowercased()) }
    static func resolve(_ key: String) throws -> URL {
        let parts = key.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "SigningAssets", !parts.contains("..") else { throw SayoError("invalid") }
        let url = Paths.support.appendingPathComponent(String(parts[1])).appendingPathComponent(String(parts[2]))
        guard FileManager.default.fileExists(atPath: url.path) else { throw SayoError("missing") }
        return url
    }
}

@main
struct PluginSelectionTest {
    static func main() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: Paths.support) }
        func asset(_ name: String) throws -> URL {
            let folder = Paths.support.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent(name)
            try Data([1]).write(to: file)
            return file
        }
        let a = try asset("a.dylib"), b = try asset("b.dylib"), c = try asset("new.dylib")
        let metadata = [SigningAssets.key(a): PluginMetadata(version: "1", package: "Plugin"),
                        SigningAssets.key(b): PluginMetadata(version: "1", package: "Plugin"),
                        SigningAssets.key(c): PluginMetadata(version: "2", package: "Plugin")]
        let options = PluginSelectionLogic.choices(files: [a, b, c], metadata: metadata)
        guard let v1 = options.first(where: { $0.version == "1" }), let v2 = options.first(where: { $0.version == "2" }) else { fatalError("Missing version") }
        let selected = try PluginSelectionLogic.toggle(v1, current: [], metadata: metadata)
        precondition(Set(selected) == Set([a, b]))
        precondition(PluginSelectionLogic.replacesVersion(v2, current: selected, metadata: metadata))
        let changed = try PluginSelectionLogic.toggle(v2, current: selected, metadata: metadata)
        precondition(changed == [c])
        try fm.removeItem(at: c)
        precondition((try? PluginSelectionLogic.toggle(v2, current: selected, metadata: metadata)) == nil)
        let duplicate = try asset("a.dylib")
        let choice = PluginSelectionLogic.choices(files: [duplicate], metadata: [:])[0]
        precondition((try? PluginSelectionLogic.toggle(choice, current: selected, metadata: metadata)) == nil)
        precondition(Set(selected) == Set([a, b]))
        print("Plugin selection, version replacement, missing files and collision checks PASS")
    }
}

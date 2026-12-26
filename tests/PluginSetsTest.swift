import Foundation

// swiftc app/Sources/PluginSets.swift tests/PluginSetsTest.swift -o plugin-sets-test
func L(_ key: String) -> String { key }
struct SayoError: Error { init(_ message: String) {} }
enum Paths {
    static let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
}
enum SigningAssets {
    static func key(_ file: URL) -> String { "Tweaks/" + file.lastPathComponent }
    static func resolve(_ key: String) throws -> URL {
        let parts = key.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "Tweaks", !parts[1].isEmpty, parts[1] != ".." else { throw SayoError("bad path") }
        let url = Paths.support.appendingPathComponent(String(parts[1]))
        guard FileManager.default.fileExists(atPath: url.path) else { throw SayoError("missing") }
        return url
    }
    static func isPlugin(_ file: URL) -> Bool { ["dylib", "deb", "framework"].contains(file.pathExtension.lowercased()) }
}

@main
struct PluginSetsTest {
    @MainActor static func main() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: Paths.support) }
        let a = Paths.support.appendingPathComponent("one.dylib")
        let b = Paths.support.appendingPathComponent("two.deb")
        try Data([1]).write(to: a); try Data([2]).write(to: b)
        let file = Paths.support.appendingPathComponent("sets.json")
        let store = PluginSetStore(url: file)
        try store.save(name: "Work", files: [a, b])
        let first = store.sets[0]
        precondition(store.references == ["Tweaks/one.dylib", "Tweaks/two.deb"])
        let resolved = try store.resolve(first)
        precondition(resolved == [a, b])
        try store.save(name: "work", files: [b])
        precondition(store.sets.count == 1 && store.sets[0].id == first.id)
        precondition((try? store.resolve(first)) == nil, "stale snapshot must not apply")
        try fm.removeItem(at: b)
        precondition((try? store.resolve(store.sets[0])) == nil, "missing assets must fail atomically")
        let reloaded = PluginSetStore(url: file)
        precondition(reloaded.sets == store.sets)
        let malformed = Data("not JSON".utf8)
        try malformed.write(to: file)
        let damaged = PluginSetStore(url: file)
        precondition(damaged.unreadable)
        precondition((try? damaged.save(name: "New", files: [a])) == nil)
        let preserved = try Data(contentsOf: file)
        precondition(preserved == malformed)
        print("Plugin set persistence, reference protection and stale/missing asset checks PASS")
    }
}

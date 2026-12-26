import Foundation
import Combine

struct PluginSet: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Exact stable asset references, not paths into the app's current sandbox.
    var plugins: [String]
}

@MainActor
final class PluginSetStore: ObservableObject {
    static let shared = PluginSetStore(url: Paths.support.appendingPathComponent("plugin-sets.json"))
    @Published private(set) var sets: [PluginSet] = []
    private(set) var unreadable = false
    private let url: URL
    var references: Set<String> { Set(sets.flatMap(\.plugins)) }

    init(url: URL) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { sets = try JSONDecoder().decode([PluginSet].self, from: Data(contentsOf: url)) }
        catch { unreadable = true }
    }

    func save(name: String, files: [URL]) throws {
        guard !unreadable else { throw SayoError(L("Plugin sets could not be read; the original file was preserved.")) }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !files.isEmpty else { throw SayoError(L("Enter a name and select at least one plugin.")) }
        let keys = files.map(SigningAssets.key)
        guard Set(keys).count == keys.count, Set(files.map { $0.lastPathComponent.lowercased() }).count == files.count else {
            throw SayoError(L("A plugin set cannot contain duplicate files or filenames."))
        }
        for (key, file) in zip(keys, files) {
            guard SigningAssets.isPlugin(file), try SigningAssets.resolve(key).standardizedFileURL == file.standardizedFileURL else {
                throw SayoError(L("Invalid plugin"))
            }
        }
        var next = sets
        let existing = next.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let item = PluginSet(id: existing.map { next[$0].id } ?? UUID(), name: name, plugins: keys)
        if let existing { next[existing] = item } else { next.append(item) }
        try persist(next)
    }

    func resolve(_ set: PluginSet) throws -> [URL] {
        guard sets.contains(where: { $0.id == set.id && $0 == set }) else { throw SayoError(L("Plugin set changed. Select it again.")) }
        let files = try set.plugins.map(SigningAssets.resolve)
        guard !files.isEmpty, files.allSatisfy(SigningAssets.isPlugin),
              Set(files.map { $0.lastPathComponent.lowercased() }).count == files.count else { throw SayoError(L("Invalid plugin set")) }
        return files
    }

    func remove(_ id: UUID) throws {
        guard !unreadable else { throw SayoError(L("Plugin sets could not be read; the original file was preserved.")) }
        try persist(sets.filter { $0.id != id })
    }

    private func persist(_ value: [PluginSet]) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        sets = value
    }
}

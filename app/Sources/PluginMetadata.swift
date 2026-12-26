import Foundation
import Combine

struct PluginMetadata: Codable {
    var group = ""
    var version = ""
    /// Files with the same package and version form a selectable component set.
    /// Optional so metadata written by older releases remains readable.
    var package: String?
    var favorite: Bool?
    var lastUsed: Date?
}

@MainActor
final class PluginMetadataStore: ObservableObject {
    static let shared = PluginMetadataStore()
    @Published private(set) var values: [String: PluginMetadata]
    private let defaults: UserDefaults
    private let key = "plugins.metadata"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: PluginMetadata].self, from: $0) } ?? [:]
    }
    func markUsed(_ files: [URL], at date: Date = Date()) {
        for file in files {
            let key = SigningAssets.key(file)
            var item = values[key] ?? PluginMetadata()
            item.lastUsed = date
            values[key] = item
        }
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: key) }
    }

    func update(_ key: String, metadata: PluginMetadata?) {
        values[key] = metadata
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: self.key) }
    }
}

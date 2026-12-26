import Foundation
import Combine

struct PluginMetadata: Codable {
    var group = ""
    var version = ""
    /// Files with the same package and version form a selectable component set.
    /// Optional so metadata written by older releases remains readable.
    var package: String?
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
    func update(_ key: String, metadata: PluginMetadata?) {
        values[key] = metadata
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: self.key) }
    }
}

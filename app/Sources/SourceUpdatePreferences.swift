import Foundation
import Combine

struct SourceUpdatePreference: Codable {
    var sourceID: UUID?
    var ignored = false
}

@MainActor
final class SourceUpdatePreferences: ObservableObject {
    static let shared = SourceUpdatePreferences()
    @Published private(set) var values: [String: SourceUpdatePreference]
    private let defaults: UserDefaults
    private let key = "source.update.preferences"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: SourceUpdatePreference].self, from: $0) } ?? [:]
    }

    func preference(for bundleID: String) -> SourceUpdatePreference {
        values[bundleID.lowercased()] ?? SourceUpdatePreference()
    }

    func set(_ preference: SourceUpdatePreference, for bundleID: String) {
        guard !bundleID.isEmpty else { return }
        values[bundleID.lowercased()] = preference
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: key) }
    }
}

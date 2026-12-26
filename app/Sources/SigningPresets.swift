import Foundation
import Combine

/// Portable options only: identity, profiles, entitlements and app-specific assets
/// must never be copied to a different application.
struct SigningPreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var removeWatch: Bool
    var removeSchemes: Bool
    var fileSharing: Bool
    var extensionMode: AppExtensionMode
    var compression: Int?
    var smartCompression: Bool?
    var install: Bool

    init(name: String, configuration: SigningConfiguration) {
        self.name = name
        removeWatch = configuration.removeWatch
        removeSchemes = configuration.removeSchemes
        fileSharing = configuration.fileSharing
        extensionMode = configuration.effectiveExtensionMode
        compression = configuration.compression
        smartCompression = configuration.smartCompression
        install = configuration.install
    }

    func applying(to configuration: SigningConfiguration) -> SigningConfiguration {
        var result = configuration
        result.removeWatch = removeWatch
        result.removeSchemes = removeSchemes
        result.fileSharing = fileSharing
        result.extensionMode = extensionMode
        result.removePlugins = extensionMode == .remove
        result.extensionProfiles = nil
        result.compression = compression
        result.smartCompression = smartCompression
        result.install = install
        return result
    }
}

@MainActor
final class SigningPresetStore: ObservableObject {
    static let shared = SigningPresetStore()
    @Published private(set) var presets: [SigningPreset] = []
    private let url: URL
    private(set) var unreadable = false

    init(url: URL = Paths.support.appendingPathComponent("signing-presets.json")) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { presets = try JSONDecoder().decode([SigningPreset].self, from: Data(contentsOf: url)) }
        catch { unreadable = true }
    }

    func save(name: String, configuration: SigningConfiguration) throws {
        guard !unreadable else { throw SayoError(L("Presets could not be read; the original file was preserved.")) }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SayoError(L("Enter a preset name")) }
        var next = presets
        let preset = SigningPreset(name: name, configuration: configuration)
        if let index = next.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            var replacement = preset
            replacement.id = next[index].id
            next[index] = replacement
        } else { next.append(preset) }
        try persist(next)
    }

    func remove(_ id: UUID) throws {
        guard !unreadable else { throw SayoError(L("Presets could not be read; the original file was preserved.")) }
        try persist(presets.filter { $0.id != id })
    }

    private func persist(_ next: [SigningPreset]) throws {
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        presets = next
    }
}

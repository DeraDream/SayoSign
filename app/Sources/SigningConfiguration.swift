import Foundation
import Combine

enum AppExtensionMode: String, Codable {
    case automatic, preserve, remove
}

struct SigningConfiguration: Codable, Equatable {
    var name = "", bundleID = "", version = "", build = "", minIOS = ""
    var keepOwnID = true
    var icon: String?
    var certificate: UUID?
    var plugins: [String] = []
    var entitlements: String?
    // Content snapshot verifies the persistent asset; old records migrate on save.
    var entitlementsContent: Data?
    var profileContent: Data?
    var finalBundleID: String?
    var groups: [String]?
    var removePlugins = false, removeWatch = true, removeSchemes = false
    // Older history records and the global removal preference only supply removePlugins.
    var extensionMode: AppExtensionMode?
    var extensionProfiles: [String: String]? // original Bundle ID -> SigningAssets key
    var effectiveExtensionMode: AppExtensionMode {
        extensionMode ?? (removePlugins ? .remove : .automatic)
    }
    var fileSharing = false, inside = false, install = false
    var compression: Int?
    // With smart compression off, nil compression follows global settings.
    var smartCompression: Bool?
    var filename = ""
    var naming: Naming = .version

    enum Naming: String, Codable, CaseIterable {
        case version = "Name + version", name = "App name", date = "Name + version + date"
        case identifier = "Name + bundle ID", custom = "Custom filename"
    }

    func outputName(app: String, version: String, id: String) throws -> String {
        var stem: String
        switch naming {
        case .name: stem = app
        case .identifier: stem = app + "_" + id
        case .version: stem = app + "_" + version
        case .date:
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd"
            stem = app + "_" + version + "_" + f.string(from: Date())
        case .custom:
            stem = filename.trimmingCharacters(in: .whitespacesAndNewlines)
            if stem.isEmpty { stem = app + "_" + version }
        }
        let invalid = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        if naming != .custom || filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            stem = stem.components(separatedBy: invalid).joined(separator: "-")
        }
        while stem.lowercased().hasSuffix(".ipa") { stem.removeLast(4) }
        stem = stem.trimmingCharacters(in: .whitespaces)
        guard !stem.isEmpty, !stem.hasPrefix("."), stem.utf8.count <= 240,
              stem.rangeOfCharacter(from: invalid) == nil else { throw SayoError(L("Invalid IPA filename")) }
        return stem + ".ipa"
    }

    var references: Set<String> {
        Set(plugins + [icon, entitlements].compactMap { $0 }).union((extensionProfiles ?? [:]).values)
    }
}

/// Prefer preserving the app identity, even when an explicit profile does not
/// match. The signing screen still warns about an incompatible profile.
enum SigningBundlePolicy {
    static func keepOriginal(original: String, pattern: String) -> Bool {
        true
    }
}

struct SigningIdentityRisk: Equatable {
    let bundleID: String
    let applicationID: String
    let authorizedID: String
    var mismatches: Bool {
        guard let dot = applicationID.firstIndex(of: ".") else { return true }
        return String(applicationID[applicationID.index(after: dot)...]) != bundleID
    }
    var message: String {
        "CFBundleIdentifier: \(bundleID)\napplication-identifier: \(applicationID)\n" +
        L("Profile App ID") + ": \(authorizedID)\n\n" +
        L("Compatibility mode may allow side-by-side installation, but installation can fail and Universal Links, push notifications or keychain access may not work.")
    }
}

struct SigningRecord: Codable, Identifiable {
    var id = UUID()
    var name: String
    var originalID: String?
    var version: String?
    var modified = Date()
    var config: SigningConfiguration
}

@MainActor
final class SigningStore: ObservableObject {
    static let shared = SigningStore(root: Paths.dir("SigningConfigs"))
    let root: URL
    @Published private(set) var history: [SigningRecord] = []
    @Published var historyMode: Int { didSet { defaults.set(historyMode, forKey: "sign.history") } }
    private let defaults: UserDefaults
    private(set) var unreadable = false
    var references: Set<String> { Set(history.flatMap { $0.config.references }) }

    init(root: URL, defaults: UserDefaults = .standard) {
        self.root = root
        self.defaults = defaults
        historyMode = defaults.object(forKey: "sign.history") == nil ? 1 : defaults.integer(forKey: "sign.history")
        do {
            for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                where file.pathExtension == "json" {
                do {
                    let record = try JSONDecoder().decode(SigningRecord.self, from: Data(contentsOf: file))
                    guard file.lastPathComponent == record.id.uuidString + ".json" else { unreadable = true; continue }
                    // Older versions also stored non-app-specific records here. Leave them untouched.
                    guard let originalID = record.originalID, !originalID.isEmpty else { continue }
                    history.append(record)
                } catch { unreadable = true }
            }
            history.sort { $0.modified > $1.modified }
        } catch { unreadable = true }
    }

    func file(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".json") }

    func remember(_ app: LibraryApp, config: SigningConfiguration) throws {
        guard historyMode != 2, !app.bundleID.isEmpty else { return }
        let previous = history.first { $0.originalID?.caseInsensitiveCompare(app.bundleID) == .orderedSame }
        var saved = config
        if let key = saved.entitlements {
            let content = try Data(contentsOf: SigningAssets.resolve(key))
            if let expected = saved.entitlementsContent, expected != content {
                throw SayoError(L("Saved entitlements content changed. Import it again before signing."))
            }
            saved.entitlementsContent = content
        }
        let record = SigningRecord(id: previous?.id ?? UUID(), name: app.name, originalID: app.bundleID,
                                   version: app.version, config: saved)
        try JSONEncoder().encode(record).write(to: file(record.id), options: .atomic)
        history.removeAll { $0.id == record.id }
        history.insert(record, at: 0)
    }

    func removeApp(_ originalID: String) throws {
        for record in history.filter({ $0.originalID?.caseInsensitiveCompare(originalID) == .orderedSame }) { try remove(record.id) }
    }

    func remove(_ id: UUID) throws {
        guard history.contains(where: { $0.id == id }) else { return }
        try FileManager.default.removeItem(at: file(id))
        history.removeAll { $0.id == id }
    }
}

// Only relative paths survive a change to the app sandbox after an update.
enum SigningAssets {
    static var root: URL { Paths.dir("SigningAssets") }

    static func key(_ url: URL) -> String {
        if url.deletingLastPathComponent().standardizedFileURL.path == Paths.tweaks.standardizedFileURL.path {
            return "Tweaks/" + url.lastPathComponent
        }
        return "SigningAssets/" + url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
    }

    static func resolve(_ key: String) throws -> URL {
        let parts = key.components(separatedBy: "/")
        guard (parts.count == 2 && parts[0] == "Tweaks") ||
                (parts.count == 3 && parts[0] == "SigningAssets" && UUID(uuidString: parts[1]) != nil),
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            throw SayoError(L("Invalid resource path"))
        }
        var file = Paths.support
        for part in parts {
            file.appendPathComponent(part)
            guard (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else {
                throw SayoError(LF("Missing resource: %@", parts.last ?? ""))
            }
        }
        return file
    }

    static func store(_ source: URL, png: Data? = nil) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try Paths.fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let dest = folder.appendingPathComponent(png == nil ? source.lastPathComponent : "icon.png")
        do {
            if let png { try png.write(to: dest, options: .atomic) }
            else { try Paths.fm.copyItem(at: source, to: dest) }
            return try resolve(key(dest))
        } catch {
            try? Paths.fm.removeItem(at: folder)
            throw error
        }
    }

    static func storeEntitlements(_ data: Data) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try Paths.fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let dest = folder.appendingPathComponent("entitlements.plist")
        do {
            try data.write(to: dest, options: .atomic)
            return try resolve(key(dest))
        } catch {
            try? Paths.fm.removeItem(at: folder)
            throw error
        }
    }

    static func files() -> [URL] {
        func list(_ dir: URL) -> [URL] {
            (try? Paths.fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles))?
                .filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false } ?? []
        }
        return list(Paths.tweaks) + list(root).filter { UUID(uuidString: $0.lastPathComponent) != nil }.flatMap(list)
    }

    static func isPlugin(_ url: URL) -> Bool {
        ["dylib", "deb", "framework"].contains(url.pathExtension.lowercased())
    }
}

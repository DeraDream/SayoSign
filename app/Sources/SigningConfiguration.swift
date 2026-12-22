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
    var groups: [String]?
    var removePlugins = false, removeWatch = true, removeSchemes = false
    // Older presets and the global removal preference only supply removePlugins.
    var extensionMode: AppExtensionMode?
    var extensionProfiles: [String: String]? // original Bundle ID -> SigningAssets key
    var effectiveExtensionMode: AppExtensionMode {
        extensionMode ?? (removePlugins ? .remove : .automatic)
    }
    var fileSharing = false, inside = false, install = false
    var compression: Int?
    // Absent on existing presets: nil compression still means follow global settings.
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

    func builtin(_ id: String) -> Self {
        var c = self
        if id == "fast" { c.smartCompression = nil; c.compression = 0; c.install = true }
        if id == "archive" { c.smartCompression = nil; c.compression = 9; c.naming = .date }
        return c
    }

    mutating func resetBasic() {
        name = ""; bundleID = ""; version = ""; build = ""; minIOS = ""
        keepOwnID = true; icon = nil; filename = ""; naming = .version
    }

    func preset(includeAssets: Bool, includeCertificate: Bool) -> Self {
        var p = self
        p.resetBasic()
        if naming != .custom { p.naming = naming }
        if !includeAssets { p.plugins = []; p.entitlements = nil; p.groups = nil; p.extensionProfiles = nil }
        if !includeCertificate { p.certificate = nil }
        return p
    }

    var references: Set<String> {
        Set(plugins + [icon, entitlements].compactMap { $0 }).union((extensionProfiles ?? [:]).values)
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
    @Published private(set) var records: [SigningRecord] = []
    @Published var defaultID: String { didSet { defaults.set(defaultID, forKey: "sign.default") } }
    @Published var historyMode: Int { didSet { defaults.set(historyMode, forKey: "sign.history") } }
    private let defaults: UserDefaults
    private(set) var unreadable = false
    var presets: [SigningRecord] { records.filter { $0.originalID == nil } }
    var history: [SigningRecord] { records.filter { $0.originalID != nil } }
    var references: Set<String> { Set(records.flatMap { $0.config.references }) }

    init(root: URL, defaults: UserDefaults = .standard) {
        self.root = root
        self.defaults = defaults
        defaultID = defaults.string(forKey: "sign.default") ?? ""
        historyMode = defaults.integer(forKey: "sign.history")
        do {
            for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                where file.pathExtension == "json" {
                do {
                    let record = try JSONDecoder().decode(SigningRecord.self, from: Data(contentsOf: file))
                    guard file.lastPathComponent == record.id.uuidString + ".json" else { unreadable = true; continue }
                    records.append(record)
                } catch { unreadable = true }
            }
            records.sort { $0.modified > $1.modified }
        } catch { unreadable = true }
    }

    func file(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".json") }

    func save(_ item: SigningRecord) throws {
        var record = item
        record.name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if record.originalID == nil {
            guard !record.name.isEmpty, !presets.contains(where: {
                $0.id != record.id && $0.name.localizedCaseInsensitiveCompare(record.name) == .orderedSame
            }) else { throw SayoError(L("Choose a unique preset name")) }
        }
        record.modified = Date()
        try JSONEncoder().encode(record).write(to: file(record.id), options: .atomic)
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
    }

    func remember(_ app: LibraryApp, config: SigningConfiguration) throws {
        guard !app.bundleID.isEmpty else { return }
        let previous = history.first { $0.originalID == app.bundleID && $0.config.bundleID == config.bundleID }
        try save(SigningRecord(id: previous?.id ?? UUID(), name: app.name, originalID: app.bundleID,
                               version: app.version, config: config))
    }

    func remove(_ id: UUID) throws {
        try FileManager.default.removeItem(at: file(id))
        records.removeAll { $0.id == id }
        if defaultID == id.uuidString { defaultID = "" }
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

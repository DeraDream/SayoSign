import Foundation
import SwiftUI

func L(_ key: String) -> String {
    LocalizationManager.shared.string(key)
}

func LF(_ key: String, _ args: CVarArg...) -> String {
    String(format: LocalizationManager.shared.string(key), arguments: args)
}

struct UpdateSigningReview: Codable, Hashable {
    var previousVersion: String
    var historyID: UUID
}

struct LibraryApp: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var bundleID: String
    var version: String
    var build: String
    var minOS: String
    var size: Int64
    var added: Date
    var source: String
    var repoID: UUID? = nil
    var repoVersion: String? = nil
    /// Persisted across relaunch until the updated app has been signed.
    var updateSigningReview: UpdateSigningReview? = nil
    /// An imported update has not yet been signed.
    var updatePendingSigning: Bool? = nil

    func comparisonVersion(for source: UUID) -> String {
        repoID == source ? repoVersion ?? version : version
    }

    var appFolder: String
    var hasPlugins: Bool
    var encrypted: Bool
}

struct SignedApp: Codable, Identifiable, Hashable {
    var id: UUID
    var libraryID: UUID?
    var name: String
    var bundleID: String
    var version: String
    var certificateName: String
    var signedAt: Date
    var ipaFile: String
    var size: Int64
    var tweaks: [String]
    /// Signed with an Apple ID certificate (free profiles need the pairing install path).
    var viaAppleID: Bool? = nil
    /// Prepared to run inside SayoSign (LiveContainer-style), not to be installed.
    var container: Bool? = nil
    // Optional for records created before OTA metadata was recorded.
    var build: String? = nil
    var minimumOS: String? = nil
    var validUntil: Date? = nil
    var requiresPairing: Bool? = nil
    var allowsDirectInstall: Bool? = nil
    /// Cleared after the OTA server has sent the complete IPA.
    var pendingInstall: Bool? = nil

    var manifestVersion: String {
        if let build, !build.isEmpty { return build }
        return version.isEmpty ? "1" : version
    }
}

struct StoredCertificate: Codable, Identifiable, Hashable {
    var id: UUID
    var nickname: String
    var details: CertDetails
    var profile: ProfileDetails
    var p12File: String
    var profileFile: String
    var added: Date
    var ocsp: OCSPStatus
    var ocspChecked: Date?
    var revokedAt: Date?
    var fromAppleID: Bool

    var profileURL: URL { Paths.certificates.appendingPathComponent(id.uuidString).appendingPathComponent(profileFile) }
    var expires: Date { min(details.notAfter, profile.expiration) }
    var daysLeft: Int { max(0, Calendar.current.dateComponents([.day], from: Date(), to: expires).day ?? 0) }
    var isExpired: Bool { expires < Date() }
}

struct RepoSource: Codable, Identifiable, Hashable {
    var id: UUID
    var url: String
    var name: String
    var iconURL: String?
    var lastRefresh: Date?
    var apps: [RepoApp]
}

struct RepoApp: Codable, Identifiable, Hashable {
    var id: String { sourceID.uuidString + "|" + bundleID + "|" + version + "|" + downloadURL }
    var sourceID: UUID
    var name: String
    var bundleID: String
    var developer: String
    var subtitle: String
    var description: String
    var iconURL: String
    var version: String
    var date: String
    var downloadURL: String
    var size: Int64
    var tint: String?
    var screenshots: [String]
    var releases: [SourceRelease]? = nil

    func selecting(_ release: SourceRelease) -> RepoApp {
        var copy = self
        copy.version = release.version
        copy.downloadURL = release.downloadURL
        copy.date = release.date
        copy.size = release.size
        copy.releases = nil
        return copy
    }
}

struct AppSettings: Codable, Equatable {
    var selectedCertificate: UUID?
    var compressionLevel: Int = 1
    var autoRemovePlugins = false
    var removeWatchApps = true
    var deleteAfterInstall = false
    var serverPort: Int = 47616
    var anisetteURL = Anisette.defaultServer
    var bundleSuffix = ""
    var keepAliveAudio = true
    var udid = ""
    var appleIDTeam = ""
    /// 0 = follow the system, 1 = light, 2 = black.
    var appearance = 0
    var accentHex = AccentPalette.defaultHex
    /// Visible root tab IDs, in display order. Settings remains accessible.
    var tabOrder: [Int]?
    var visibleTabs: [Int] {
        let raw = tabOrder ?? [0, 1, 2, 3]
        var seen = Set<Int>()
        var result = raw.filter { (0...3).contains($0) && seen.insert($0).inserted }
        if !seen.contains(3) { result.append(3) }
        return result
    }
    /// Manifest service (a Cloudflare Worker) for installing without the local CA profile.
    /// Empty: use the on-device HTTPS server and its one-time profile.
    var manifestService = AppSettings.defaultManifestService
    /// 0 = automatic (pairing for Apple ID apps when paired), 1 = over the air, 2 = pairing.
    var installMethod = 0
    /// LocalDevVPN's address of this iPhone.
    var tunnelAddress = "10.7.0.1"
    static let defaultManifestService = "https://sayosign.afk9659-0de.workers.dev"

    init() {}

    // Decoding field by field keeps older saved settings (and the whole library) readable
    // when new fields are added, instead of failing and resetting everything.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        selectedCertificate = (try? c.decodeIfPresent(UUID.self, forKey: .selectedCertificate)) ?? nil
        compressionLevel = (try? c.decodeIfPresent(Int.self, forKey: .compressionLevel)) ?? d.compressionLevel
        autoRemovePlugins = (try? c.decodeIfPresent(Bool.self, forKey: .autoRemovePlugins)) ?? d.autoRemovePlugins
        removeWatchApps = (try? c.decodeIfPresent(Bool.self, forKey: .removeWatchApps)) ?? d.removeWatchApps
        deleteAfterInstall = (try? c.decodeIfPresent(Bool.self, forKey: .deleteAfterInstall)) ?? d.deleteAfterInstall
        serverPort = (try? c.decodeIfPresent(Int.self, forKey: .serverPort)) ?? d.serverPort
        anisetteURL = (try? c.decodeIfPresent(String.self, forKey: .anisetteURL)) ?? d.anisetteURL
        bundleSuffix = (try? c.decodeIfPresent(String.self, forKey: .bundleSuffix)) ?? d.bundleSuffix
        keepAliveAudio = (try? c.decodeIfPresent(Bool.self, forKey: .keepAliveAudio)) ?? d.keepAliveAudio
        udid = (try? c.decodeIfPresent(String.self, forKey: .udid)) ?? d.udid
        appleIDTeam = (try? c.decodeIfPresent(String.self, forKey: .appleIDTeam)) ?? d.appleIDTeam
        appearance = (try? c.decodeIfPresent(Int.self, forKey: .appearance)) ?? d.appearance
        tabOrder = try? c.decodeIfPresent([Int].self, forKey: .tabOrder)
        if let hex = try? c.decode(String.self, forKey: .accentHex), let palette = AccentPalette(hex) {
            accentHex = palette.hex
        }
        manifestService = (try? c.decodeIfPresent(String.self, forKey: .manifestService)) ?? d.manifestService
        installMethod = (try? c.decodeIfPresent(Int.self, forKey: .installMethod)) ?? d.installMethod
        tunnelAddress = (try? c.decodeIfPresent(String.self, forKey: .tunnelAddress)) ?? d.tunnelAddress
        // Servers Apple now rejects are switched to a working one.
        if Anisette.rejectedServers.contains(anisetteURL) || anisetteURL.trimmingCharacters(in: .whitespaces).isEmpty {
            anisetteURL = Anisette.defaultServer
        }
    }
}

enum SourceAction: String {
    case get = "Get", update = "Update", redownload = "Download again", downgrade = "Downgrade", unknown = "Replace"
    var requiresConfirmation: Bool { self == .downgrade || self == .unknown }

    @MainActor static func versionKey(_ raw: String) -> String {
        let value = UpdateStore.normalizedVersion(raw)
        let components = value.components(separatedBy: ".")
        guard components.allSatisfy({ Int($0) != nil && $0.allSatisfy(\.isNumber) }) else { return value }
        var parts = components.compactMap(Int.init)
        while parts.count > 1 && parts.last == 0 { parts.removeLast() }
        return parts.map(String.init).joined(separator: ".")
    }

    @MainActor static func resolve(local: String?, remote: String) -> Self {
        guard let local else { return .get }
        let a = versionKey(local)
        let b = versionKey(remote)
        if !a.isEmpty && a == b { return .redownload }
        // Do not silently overwrite a release with an uncomparable version or a prerelease.
        guard [a, b].allSatisfy({ value in
            !value.isEmpty && value.components(separatedBy: ".").allSatisfy { Int($0) != nil && $0.allSatisfy(\.isNumber) }
        }) else { return .unknown }
        switch UpdateStore.compareVersions(b, a) {
        case 1: return .update
        case -1: return .downgrade
        default: return .redownload
        }
    }
}

enum DownloadPresentation {
    static func standalone(_ tasks: [DownloadTask]) -> [DownloadTask] { tasks.filter { $0.backgroundID == nil } }
    static func importTask(for id: UUID, in tasks: [DownloadTask]) -> DownloadTask? { tasks.first { $0.backgroundID == id } }
}

struct DownloadTask: Identifiable, Hashable {
    let id = UUID()
    let name: String
    var url: URL?
    var bundleID = ""
    var importing = false
    var progress: Double = 0
    var received: Int64 = 0
    var expected: Int64 = 0
    /// Links an import to its background download without relying on names or URLs.
    var backgroundID: UUID?

    var status: String { importing ? L("Importing") : L("Downloading") }
    var determinate: Bool { importing || expected > 0 }
    var percentage: String { "\(Int(progress * 100))%" }
    var byteCount: String {
        expected > 0 ? "\(formatSize(received)) / \(formatSize(expected))" : formatSize(received)
    }

    func matches(_ app: RepoApp) -> Bool {
        (!bundleID.isEmpty && bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame)
            || url?.absoluteString == app.downloadURL
    }
}

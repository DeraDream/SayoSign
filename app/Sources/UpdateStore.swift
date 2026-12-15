import Foundation
import SwiftUI

enum SayoProject {
    static let repository = "DeraDream/SayoSign"
    static let github = "https://github.com/" + repository
}

struct ReleaseInfo: Codable, Equatable {
    var version: String
    var tag: String
    var title: String
    var notes: String
    var publishedAt: Date?
    var htmlURL: String
    var downloadURL: String?
}

enum UpdatePhase: Equatable {
    case idle
    case checking
    case upToDate
    case available
    case failed(String)
}

private struct GitHubAsset: Decodable {
    let name: String
    let browserDownloadURL: String?
    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

private struct GitHubRelease: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let publishedAt: Date?
    let htmlURL: String
    let draft: Bool
    let prerelease: Bool
    let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case publishedAt = "published_at"
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }
}

private struct CachedUpdate: Codable {
    let release: ReleaseInfo
    let checkedAt: Date
}

@MainActor
final class UpdateStore: ObservableObject {
    static let shared = UpdateStore()

    @Published private(set) var phase: UpdatePhase = .idle
    @Published private(set) var release: ReleaseInfo?
    @Published private(set) var lastChecked: Date?
    @Published private(set) var usingCache = false
    @Published var errorMessage: String?

    private let cacheKey = "sayosign.updates.cache.v2.\(SayoProject.repository)"
    private let cacheLifetime: TimeInterval = 6 * 60 * 60
    private let endpoint = "https://api.github.com/repos/\(SayoProject.repository)/releases?per_page=30"
    private var requestInFlight = false

    init() {
        loadCache()
        refreshPhaseFromCache()
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    var latestVersion: String? { release?.version }

    var hasUpdate: Bool { phase == .available }

    var isChecking: Bool { phase == .checking }

    var statusText: String {
        switch phase {
        case .idle: return L("Not checked yet")
        case .checking: return L("Checking for updates…")
        case .upToDate: return L("You're up to date")
        case .available: return L("Update available")
        case .failed: return L("Unable to check for updates")
        }
    }

    func checkIfNeeded() async {
        if requestInFlight { return }
        if release != nil, let checked = lastChecked, Date().timeIntervalSince(checked) < cacheLifetime {
            refreshPhaseFromCache()
            return
        }
        await check(force: false)
    }

    func check(force: Bool = true) async {
        guard !requestInFlight else { return }
        if !force, release != nil, let checked = lastChecked,
           Date().timeIntervalSince(checked) < cacheLifetime {
            refreshPhaseFromCache()
            return
        }

        requestInFlight = true
        phase = .checking
        errorMessage = nil
        defer { requestInFlight = false }

        var request = URLRequest(url: URL(string: endpoint)!)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SayoSign/\(currentVersion) (iOS)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw SayoError(LF("GitHub returned HTTP %@", String((response as? HTTPURLResponse)?.statusCode ?? 0)))
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let releases = try decoder.decode([GitHubRelease].self, from: data)
            let candidates = releases.filter { !$0.draft && !$0.prerelease }
                .compactMap { release -> ReleaseInfo? in
                    let normalized = Self.normalizedVersion(release.tagName)
                    guard !normalized.isEmpty else { return nil }
                    let asset = release.assets.first { $0.name.lowercased().hasSuffix(".ipa") }
                    return ReleaseInfo(
                        version: normalized,
                        tag: release.tagName,
                        title: release.name?.isEmpty == false ? release.name! : "V\(normalized)",
                        notes: release.body ?? "",
                        publishedAt: release.publishedAt,
                        htmlURL: release.htmlURL,
                        downloadURL: asset?.browserDownloadURL
                    )
                }
            guard let latest = candidates.max(by: { Self.compareVersions($0.version, $1.version) < 0 }) else {
                throw SayoError(L("No published releases were found"))
            }
            release = latest
            lastChecked = Date()
            usingCache = false
            saveCache(latest, at: lastChecked!)
            phase = Self.compareVersions(latest.version, currentVersion) > 0 ? .available : .upToDate
        } catch {
            if let cached = release {
                usingCache = true
                errorMessage = LX("Could not refresh the update information. Showing the last saved result.",
                                  error.localizedDescription)
                phase = Self.compareVersions(cached.version, currentVersion) > 0 ? .available : .upToDate
            } else {
                phase = .failed(error.localizedDescription)
                errorMessage = error.localizedDescription
            }
        }
    }

    private func refreshPhaseFromCache() {
        guard let release = release else { return }
        phase = Self.compareVersions(release.version, currentVersion) > 0 ? .available : .upToDate
    }

    private func loadCache() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let cached = try? JSONDecoder().decode(CachedUpdate.self, from: data) else { return }
        release = cached.release
        lastChecked = cached.checkedAt
    }

    private func saveCache(_ release: ReleaseInfo, at date: Date) {
        if let data = try? JSONEncoder().encode(CachedUpdate(release: release, checkedAt: date)) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    static func normalizedVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.first == "v" || value.first == "V" { value.removeFirst() }
        return value
    }

    /// Numeric semantic comparison without external dependencies. Non-numeric
    /// suffixes such as "-beta" are ignored for the stable-release check.
    static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let a = numericParts(lhs)
        let b = numericParts(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    private static func numericParts(_ raw: String) -> [Int] {
        let clean = normalizedVersion(raw).split(separator: "-").first.map(String.init) ?? normalizedVersion(raw)
        return clean.split(separator: ".").map { part in
            Int(part.prefix { $0.isNumber }) ?? 0
        }
    }
}

private func LX(_ key: String, _ detail: String) -> String {
    L(key) + " " + detail
}

extension Date {
    var updateDisplayDate: String {
        let formatter = DateFormatter()
        formatter.locale = LocalizationManager.shared.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: self)
    }

    var updateRelative: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = LocalizationManager.shared.locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}

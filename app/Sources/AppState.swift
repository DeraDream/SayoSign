import UserNotifications
import Foundation
import Security
import SwiftUI
import UIKit

enum Paths {
    static let fm = FileManager.default
    static var documents: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var support: URL {
        let u = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SayoSign", isDirectory: true)
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func dir(_ name: String, in base: URL = support) -> URL {
        let u = base.appendingPathComponent(name, isDirectory: true)
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var library: URL { dir("Library") }
    static var certificates: URL { dir("Certificates") }
    static var signed: URL { dir("Signed", in: documents) }
    static var workRoot: URL { dir("Work", in: fm.temporaryDirectory) }
    static let runID = UUID().uuidString
    static var work: URL { dir(runID, in: workRoot) }
    static var tweaks: URL { dir("Tweaks") }
    static var stateFile: URL { support.appendingPathComponent("state.json") }
}

struct PersistedState: Codable {
    var library: [LibraryApp] = []
    var signed: [SignedApp] = []
    var certificates: [StoredCertificate] = []
    var sources: [RepoSource] = []
    var settings = AppSettings()
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var library: [LibraryApp] = []
    @Published var signed: [SignedApp] = []
    @Published var certificates: [StoredCertificate] = []
    @Published var sources: [RepoSource] = [] {
        didSet {
            let apps = sources.flatMap(\.apps)
            sourceApps = Dictionary(grouping: apps.filter { !$0.bundleID.isEmpty }) {
                $0.bundleID.lowercased()
            }
            if !failedDownloads.isEmpty { failedDownloads.formIntersection(apps.map(\.id)) }
        }
    }
    private var sourceApps: [String: [RepoApp]] = [:]
    @Published var settings = AppSettings() { didSet { if settings != oldValue { save() } } }
    @Published var downloads: [DownloadTask] = []
    @Published private(set) var failedDownloads = Set<String>()
    struct VersionReview: Identifiable {
        let id: UUID
        let app: LibraryApp
        let sourceVersion: String
        let localVersion: String?
        fileprivate let decision: CheckedContinuation<Bool, Never>
    }
    @Published private(set) var versionReviews: [VersionReview] = []

    func resolveVersionReview(_ id: UUID, accept: Bool) {
        guard let i = versionReviews.firstIndex(where: { $0.id == id }) else { return }
        versionReviews.remove(at: i).decision.resume(returning: accept)
    }
    @Published var toast: String?
    @Published var busy: String?
    @Published var pendingSign: LibraryApp?
    @Published var tab = 0
    @Published var showCertificates = false

    func openCertificates() {
        tab = 3
        // Allow an active signing cover to finish dismissing before presenting the sheet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showCertificates = true }
    }

    @Published var installing = Set<UUID>()
    private(set) var processing = Set<UUID>()
    private var loading = false

    init() { load() }

    func load() {
        loading = true
        defer { loading = false }
        guard let data = try? Data(contentsOf: Paths.stateFile),
              let s = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        library = s.library.filter { Paths.fm.fileExists(atPath: appURL($0).path) }
        signed = s.signed.filter { Paths.fm.fileExists(atPath: ipaURL($0).path) }
        certificates = s.certificates
        sources = s.sources
        settings = s.settings
    }

    func save() {
        if loading { return }
        try? persist(library)
    }

    private func persist(_ apps: [LibraryApp], updatedSources: [RepoSource]? = nil) throws {
        let s = PersistedState(library: apps, signed: signed, certificates: certificates, sources: updatedSources ?? sources, settings: settings)
        try JSONEncoder().encode(s).write(to: Paths.stateFile, options: .atomic)
    }

    func show(_ message: String) {
        toast = message
        let m = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.toast == m { self?.toast = nil }
        }
    }

    func appURL(_ app: LibraryApp) -> URL {
        Paths.library.appendingPathComponent(app.id.uuidString).appendingPathComponent("Payload").appendingPathComponent(app.appFolder)
    }

    func exportImported(_ app: LibraryApp, progress: @escaping @MainActor (Double) -> Void) async throws -> PackageExport {
        guard library.contains(where: { $0.id == app.id }) else { throw CocoaError(.fileNoSuchFile) }
        guard processing.insert(app.id).inserted else { throw SayoError(L("File is in use")) }
        defer { processing.remove(app.id) }
        return try await PackageExport.repack(root: Paths.library.appendingPathComponent(app.id.uuidString),
                                              name: app.name, version: app.version, level: settings.compressionLevel,
                                              progress: progress)
    }

    /// Puts an imported IPA among the signed apps exactly as it is, so an IPA signed
    /// elsewhere can go through SayoSign's installer without being re-signed.
    func addUnsigned(_ app: LibraryApp) async {
        guard processing.insert(app.id).inserted else { return }
        defer { processing.remove(app.id) }
        let root = Paths.library.appendingPathComponent(app.id.uuidString)
        let appDir = appURL(app)
        let level = Int32(settings.compressionLevel)
        busy = L("Preparing")
        defer { busy = nil }
        do {
            let result: SignedApp = try await Task.detached(priority: .userInitiated) {
                let info = NSDictionary(contentsOf: appDir.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
                let bid = info["CFBundleIdentifier"] as? String ?? app.bundleID
                let ver = info["CFBundleShortVersionString"] as? String ?? app.version
                let name = (info["CFBundleDisplayName"] as? String) ?? app.name
                let safe = name.replacingOccurrences(of: "/", with: "-")
                let fileName = "\(safe)_\(ver)_asis_\(UUID().uuidString.prefix(6)).ipa"
                let out = Paths.signed.appendingPathComponent(fileName)
                try SayoCore.zip(root, to: out, level: level)
                let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.int64Value ?? 0
                return SignedApp(id: UUID(), libraryID: app.id, name: name, bundleID: bid, version: ver,
                                 certificateName: L("Original signature"), signedAt: Date(), ipaFile: fileName, size: size, tweaks: [],
                                 build: info["CFBundleVersion"] as? String ?? app.build, minimumOS: info["MinimumOSVersion"] as? String)
            }.value
            signed.insert(result, at: 0)
            save()
            show(L("Ready to install, see Signed apps"))
        } catch {
            show(error.localizedDescription)
        }
    }

    /// Free Apple ID signatures last 7 days: remind a day before, so the app can be re-signed in time.
    static func remindBeforeExpiry(_ app: SignedApp) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let content = UNMutableNotificationContent()
            content.title = LF("%@ expires tomorrow", app.name)
            content.body = L("Re-sign it in SayoSign with your Apple ID to keep it working.")
            content.sound = .default
            let expiry = app.validUntil ?? app.signedAt.addingTimeInterval(7 * 24 * 3600)
            let fire = expiry.addingTimeInterval(-86400).timeIntervalSinceNow
            guard fire > 60 else { return }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fire, repeats: false)
            center.add(UNNotificationRequest(identifier: "expiry." + app.id.uuidString, content: content, trigger: trigger))
        }
    }

    func ipaURL(_ app: SignedApp) -> URL {
        Paths.signed.appendingPathComponent(app.ipaFile)
    }

    var selectedCertificate: StoredCertificate? {
        if let id = settings.selectedCertificate, let c = certificates.first(where: { $0.id == id }) { return c }
        return certificates.first
    }

    func icon(for app: LibraryApp) -> UIImage? {
        IconCache.shared.icon(appDir: appURL(app), key: app.id.uuidString)
    }

    func importIPA(_ url: URL, source: String = "file") async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let task = DownloadTask(name: url.lastPathComponent, importing: true)
        downloads.append(task)
        defer { downloads.removeAll { $0.id == task.id } }
        do { try await unpack(url, source: source, taskID: task.id) }
        catch { show(LF("Could not import this IPA. %@", error.localizedDescription)) }
    }

    /// Throwing import path for LAN uploads, so the phone and browser only report
    /// success after the library index has actually been committed.
    func importTransferredIPA(_ url: URL, name: String) async throws {
        let task = DownloadTask(name: name, importing: true)
        downloads.append(task)
        defer { downloads.removeAll { $0.id == task.id } }
        try await unpack(url, source: "wireless", taskID: task.id, validateDownload: true)
    }

    func unpack(_ url: URL, source: String, taskID: UUID, repo: RepoApp? = nil,
                        confirmedID: UUID? = nil, validateDownload: Bool = false) async throws {
        let id = UUID()
        let dest = Paths.library.appendingPathComponent(id.uuidString, isDirectory: true)
        do {
            var app: LibraryApp = try await Task.detached(priority: .userInitiated) {
                try SayoCore.unzip(url, to: dest) { f in
                    Task { @MainActor [weak self] in
                        guard let self, let i = self.downloads.firstIndex(where: { $0.id == taskID }) else { return }
                        let value = min(1, max(0, f))
                        if value == 1 || value - self.downloads[i].progress >= 0.01 { self.downloads[i].progress = value }
                    }
                }
                return try AppState.describe(dir: dest, id: id, source: source, validateDownload: repo != nil || validateDownload)
            }.value

            app.repoID = repo?.sourceID
            if let repo, !repo.version.isEmpty { app.repoVersion = repo.version }
            let existing = localApp(app.bundleID)
            if let repo {
                guard repo.bundleID.isEmpty || repo.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame else {
                    throw SayoError(L("The IPA bundle ID does not match the source."))
                }
                if let existing, repo.bundleID.isEmpty,
                   (existing.repoID != repo.sourceID || localApp(for: repo)?.id != existing.id) {
                    throw SayoError(L("Replacement was not confirmed. The original app was kept."))
                }
                let mismatch = (existing != nil && repo.bundleID.isEmpty) || (!repo.version.isEmpty && SourceAction.resolve(local: repo.version, remote: app.version) != .redownload)
                let unexpectedDowngrade = existing.map {
                    confirmedID != $0.id && SourceAction.resolve(local: $0.version, remote: app.version).requiresConfirmation
                } ?? false
                if mismatch || unexpectedDowngrade {
                    let accepted = await withTaskCancellationHandler {
                        await withCheckedContinuation { decision in
                            versionReviews.append(VersionReview(id: id, app: app, sourceVersion: repo.version,
                                                                localVersion: existing?.version, decision: decision))
                        }
                    } onCancel: {
                        Task { @MainActor in self.resolveVersionReview(id, accept: false) }
                    }
                    guard accepted, !Task.isCancelled else { throw CancellationError() }
                    // The library may have changed while the user reviewed the actual IPA.
                    guard localApp(app.bundleID)?.id == existing?.id else {
                        throw SayoError(L("Replacement was not confirmed. The original app was kept."))
                    }
                }
            }
            if let existing, processing.contains(existing.id) { throw SayoError(L("File is in use")) }
            if repo != nil {
                let store = SigningStore.shared
                let record = store.history.first { $0.originalID?.caseInsensitiveCompare(app.bundleID) == .orderedSame }
                app.updateSigningReview = UpdateSigningPolicy.review(existing: existing, replacement: app,
                    repository: true, historyMode: store.historyMode, record: record)
            }

            // Commit the new index before removing the old directory. A failed write leaves the old app intact.
            let next = [app] + library.filter { $0.id != existing?.id }
            try persist(next)
            library = next
            if let existing {
                try? Paths.fm.removeItem(at: Paths.library.appendingPathComponent(existing.id.uuidString))
            }
            show(LF("Imported %@", app.name))
        } catch {
            try? Paths.fm.removeItem(at: dest)
            throw error
        }
    }

    func clearUpdateSigningReview(for app: LibraryApp) throws {
        guard let index = library.firstIndex(where: { $0.id == app.id }), library[index].updateSigningReview != nil else { return }
        var next = library
        next[index].updateSigningReview = nil
        try persist(next)
        library = next
    }

    nonisolated static func describe(dir: URL, id: UUID, source: String, validateDownload: Bool = false) throws -> LibraryApp {
        let fm = FileManager.default
        let payload = dir.appendingPathComponent("Payload")
        guard let appName = (try? fm.contentsOfDirectory(atPath: payload.path))?.first(where: { $0.hasSuffix(".app") }) else {
            throw SayoError(L("This file is not a valid IPA"))
        }
        let appDir = payload.appendingPathComponent(appName)
        let info = NSDictionary(contentsOf: appDir.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
        if validateDownload {
            guard let bundle = info["CFBundleIdentifier"] as? String, !bundle.isEmpty,
                  let version = info["CFBundleShortVersionString"] as? String, !version.isEmpty,
                  let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty,
                  !executable.contains("/"), executable != ".", executable != "..",
                  (try? appDir.appendingPathComponent(executable).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            else { throw SayoError(L("This file is not a valid IPA")) }
        }
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? appName.replacingOccurrences(of: ".app", with: "")
        let size = folderSize(dir)
        let plugins = fm.fileExists(atPath: appDir.appendingPathComponent("PlugIns").path)
        var encrypted = false
        if let exe = info["CFBundleExecutable"] as? String {
            encrypted = isEncrypted(appDir.appendingPathComponent(exe))
        }
        return LibraryApp(id: id, name: name, bundleID: info["CFBundleIdentifier"] as? String ?? "",
                          version: info["CFBundleShortVersionString"] as? String ?? "1.0",
                          build: info["CFBundleVersion"] as? String ?? "",
                          minOS: info["MinimumOSVersion"] as? String ?? "",
                          size: size, added: Date(), source: source, appFolder: appName,
                          hasPlugins: plugins, encrypted: encrypted)
    }

    nonisolated static func isEncrypted(_ exe: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: exe) else { return false }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 65536), head.count > 32 else { return false }
        return head.withUnsafeBytes { raw -> Bool in
            let p = raw.bindMemory(to: UInt8.self)
            func u32(_ o: Int) -> UInt32 {
                guard o + 4 <= p.count else { return 0 }
                return UInt32(p[o]) | UInt32(p[o + 1]) << 8 | UInt32(p[o + 2]) << 16 | UInt32(p[o + 3]) << 24
            }
            func be32(_ o: Int) -> UInt32 {
                guard o + 4 <= p.count else { return 0 }
                return UInt32(p[o]) << 24 | UInt32(p[o + 1]) << 16 | UInt32(p[o + 2]) << 8 | UInt32(p[o + 3])
            }
            var base = 0
            if be32(0) == 0xcafebabe {
                let n = Int(be32(4))
                var off = 0
                for i in 0..<min(n, 8) {
                    let a = 8 + i * 20
                    if be32(a) == 0x0100000c { off = Int(be32(a + 8)) }
                }
                if off == 0 && n > 0 { off = Int(be32(16)) }
                return off == 0 ? false : AppState.encryptedAt(exe, offset: off)
            }
            guard u32(base) == 0xfeedfacf else { return false }
            let ncmds = Int(u32(16))
            base = 32
            for _ in 0..<ncmds {
                let cmd = u32(base), size = Int(u32(base + 4))
                if size <= 0 { break }
                if cmd == 0x2c || cmd == 0x21 { return u32(base + 16) != 0 }
                base += size
            }
            return false
        }
    }

    nonisolated static func encryptedAt(_ exe: URL, offset: Int) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: exe) else { return false }
        defer { try? h.close() }
        try? h.seek(toOffset: UInt64(offset))
        guard let head = try? h.read(upToCount: 65536) else { return false }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? head.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        return isEncrypted(tmp)
    }

    nonisolated static func folderSize(_ url: URL) -> Int64 {
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: []) {
            for case let f as URL in e {
                total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    func protectedIPA(_ app: SignedApp) -> Bool {
        installing.contains(app.id) || InstallServer.shared.isServing(ipaURL(app))
    }

    @discardableResult
    func deleteLibrary(_ app: LibraryApp) -> Bool {
        guard !processing.contains(app.id) else { show(L("File is in use")); return false }
        do { try Paths.fm.removeItem(at: Paths.library.appendingPathComponent(app.id.uuidString)) }
        catch { show(error.localizedDescription); return false }
        library.removeAll { $0.id == app.id }
        save()
        return true
    }

    @discardableResult
    func deleteSigned(_ app: SignedApp) -> Bool {
        guard !protectedIPA(app) else { show(L("File is in use")); return false }
        let file = ipaURL(app)
        guard file.resolvingSymlinksInPath().path.hasPrefix(Paths.signed.resolvingSymlinksInPath().path + "/") else {
            show(L("Invalid resource path")); return false
        }
        do { try Paths.fm.removeItem(at: file) }
        catch { show(error.localizedDescription); return false }
        let parent = file.deletingLastPathComponent()
        if parent.lastPathComponent == app.id.uuidString,
           (try? Paths.fm.contentsOfDirectory(atPath: parent.path).isEmpty) == true {
            try? Paths.fm.removeItem(at: parent)
        }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["expiry." + app.id.uuidString])
        Container.remove(app)
        signed.removeAll { $0.id == app.id }
        save()
        return true
    }

    var libraryUpdates: [String: RepoApp] {
        var updates: [String: RepoApp] = [:]
        for local in library {
            let key = local.bundleID.lowercased()
            let preference = SourceUpdatePreferences.shared.preference(for: key)
            guard !preference.ignored else { continue }
            var candidates = sourceApps[key] ?? []
            // GitHub releases have no declared bundle ID. Only an unambiguous
            // previously imported app from that exact source can be associated.
            if let source = sources.first(where: { $0.id == local.repoID }), source.apps.count == 1,
               let candidate = source.apps.first, candidate.bundleID.isEmpty, localApp(for: candidate)?.id == local.id {
                candidates.append(candidate)
            }
            let matching = candidates.filter { $0.sourceID == local.repoID }
            // A pinned source is strict: never silently switch if it disappears.
            let choices = preference.sourceID.map { id in candidates.filter { $0.sourceID == id } }
                ?? (matching.isEmpty ? candidates : matching)
            updates[key] = choices.filter {
                SourceAction.resolve(local: local.comparisonVersion(for: $0.sourceID), remote: $0.version) == .update
            }.max { UpdateStore.compareVersions($0.version, $1.version) < 0 }
        }
        return updates
    }

    // Keep the library's preferred source and the visible catalog's search order.
    func availableUpdates(in apps: [RepoApp]) -> [RepoApp] {
        var remaining = libraryUpdates
        return apps.filter { app in
            let key = (localApp(for: app)?.bundleID ?? app.bundleID).lowercased()
            guard remaining[key]?.id == app.id else { return false }
            remaining[key] = nil
            return true
        }
    }

    func localApp(for repo: RepoApp) -> LibraryApp? {
        if !repo.bundleID.isEmpty { return localApp(repo.bundleID) }
        guard let source = sources.first(where: { $0.id == repo.sourceID }), source.apps.count == 1,
              let url = URL(string: source.url), GitHubSource(url) != nil else { return nil }
        let matches = library.filter { $0.repoID == repo.sourceID }
        return matches.count == 1 ? matches[0] : nil
    }

    func localApp(_ bundleID: String) -> LibraryApp? {
        guard !bundleID.isEmpty else { return nil }
        return library.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    func download(_ url: URL, name: String, repo: RepoApp? = nil, confirmedID: UUID? = nil) async {
        guard !downloads.contains(where: { $0.url == url }) else { return }
        if let repo {
            guard !downloads.contains(where: { $0.matches(repo) }) else { return }
            if let local = localApp(for: repo),
               SourceAction.resolve(local: local.comparisonVersion(for: repo.sourceID), remote: repo.version).requiresConfirmation,
               confirmedID != local.id { return }
            failedDownloads.remove(repo.id)
        }
        do {
            try BackgroundDownloads.shared.start(url: url, name: name, repo: repo, confirmedID: confirmedID)
        } catch {
            if let repo { failedDownloads.insert(repo.id) }
            show(error.localizedDescription)
        }
    }

    func handleOpen(_ url: URL) {
        if url.scheme == "sayosign" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let q = comps?.queryItems ?? []
            if url.host == "udid", let v = q.first(where: { $0.name == "value" })?.value,
               v.range(of: "^[0-9A-Fa-f-]{20,50}$", options: .regularExpression) != nil {
                settings.udid = v.uppercased()
                NotificationCenter.default.post(name: .sayoUDID, object: settings.udid)
                show(L("UDID detected") + ": " + settings.udid)
            } else if url.host == "anisette", let s = q.first(where: { $0.name == "server" || $0.name == "url" })?.value, !s.isEmpty {
                settings.anisetteURL = s
                tab = 3
                show(L("Anisette server set") + ": " + s)
            } else if url.host == "source", let s = q.first(where: { $0.name == "url" })?.value {
                tab = 2
                Task { await self.addSource(s) }
            } else if url.host == "install", let s = q.first(where: { $0.name == "url" })?.value, let u = URL(string: s) {
                tab = 0
                Task { await self.download(u, name: u.lastPathComponent) }
            }
            return
        }
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "ipa", "tipa":
            tab = 0
            Task { await self.importIPA(url) }
        case "p12", "pfx", "mobileprovision":
            tab = 1
            CertificateImportCoordinator.shared.receive(url)
        case "deb", "dylib":
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                _ = try SigningAssets.store(url)
                show(LF("Saved tweak %@", url.lastPathComponent))
            } catch { show(error.localizedDescription) }
        default:
            show(L("Unsupported file"))
        }
    }

    func addCertificate(p12: Data, profile: Data, password: String, nickname: String, fromAppleID: Bool = false) throws -> StoredCertificate {
        let identity = try SayoCore.importP12(p12, password: password)
        guard let pd = SayoCore.profileDetails(profile) else { throw SayoError(L("Invalid provisioning profile")) }
        let devCerts = SayoCore.profileCertificates(profile)
        if !devCerts.isEmpty && !devCerts.contains(identity.certificate) {
            throw SayoError(L("This profile was not made for this certificate"))
        }
        let id = UUID()
        let dir = Paths.certificates.appendingPathComponent(id.uuidString, isDirectory: true)
        try Paths.fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try p12.write(to: dir.appendingPathComponent("cert.p12"))
        try profile.write(to: dir.appendingPathComponent("profile.mobileprovision"))
        Keychain.set(password, for: "p12." + id.uuidString)
        let cert = StoredCertificate(id: id, nickname: nickname.isEmpty ? identity.details.organization : nickname,
                                     details: identity.details, profile: pd, p12File: "cert.p12",
                                     profileFile: "profile.mobileprovision", added: Date(), ocsp: .unchecked,
                                     ocspChecked: nil, revokedAt: nil, fromAppleID: fromAppleID)
        certificates.append(cert)
        if settings.selectedCertificate == nil { settings.selectedCertificate = id }
        save()
        Task { await self.refreshOCSP(cert) }
        return cert
    }

    func deleteCertificate(_ c: StoredCertificate) {
        try? Paths.fm.removeItem(at: Paths.certificates.appendingPathComponent(c.id.uuidString))
        Keychain.delete("p12." + c.id.uuidString)
        Keychain.delete("appleid.session." + c.id.uuidString)
        Keychain.delete("appleid.password." + c.id.uuidString)
        if c.fromAppleID {
            if Keychain.get("appleid.keytag." + c.id.uuidString) != nil {
                // The Apple ID's shared key stays for the next sign-in (iLoader-style reuse).
                Keychain.delete("appleid.keytag." + c.id.uuidString)
            } else {
                SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: AppleAccount.keyTag(c.id)] as CFDictionary)
            }
        }
        certificates.removeAll { $0.id == c.id }
        if settings.selectedCertificate == c.id { settings.selectedCertificate = certificates.first?.id }
        save()
    }

    /// App Groups for the UI. Newly imported profiles carry them in the saved
    /// ProfileDetails; older certificates are migrated by reading the profile file.
    func authorizedAppGroups(for c: StoredCertificate) -> [String] {
        if c.profile.appGroups != nil { return c.profile.authorizedAppGroups }
        guard !c.fromAppleID, let files = certificateFiles(c),
              let details = SayoCore.profileDetails(files.profile) else { return [] }
        return details.authorizedAppGroups
    }

    func extensionOptions(mode: AppExtensionMode, selected: [String: String], certificate: StoredCertificate?) -> ExtensionSigning {
        guard mode != .remove else { return ExtensionSigning(mode: mode) }
        let profiles = certificates.filter { !$0.fromAppleID && $0.id != certificate?.id }.map(\.profileURL)
        return ExtensionSigning(mode: mode, selected: mode == .preserve ? selected : [:], certificateProfiles: profiles,
                                deviceID: settings.udid.trimmingCharacters(in: .whitespacesAndNewlines),
                                appleID: certificate?.fromAppleID == true, revoked: certificate?.ocsp == .revoked)
    }

    func certificateFiles(_ c: StoredCertificate) -> (p12: Data, profile: Data, password: String)? {
        let dir = Paths.certificates.appendingPathComponent(c.id.uuidString)
        guard let p = try? Data(contentsOf: dir.appendingPathComponent(c.p12File)),
              let m = try? Data(contentsOf: c.profileURL) else { return nil }
        return (p, m, Keychain.get("p12." + c.id.uuidString) ?? "")
    }

    func identity(for c: StoredCertificate) throws -> Identity {
        if c.fromAppleID {
            let dir = Paths.certificates.appendingPathComponent(c.id.uuidString)
            guard let der = try? Data(contentsOf: dir.appendingPathComponent("cert.der")),
                  let key = LocalCA.key(tag: AppleAccount.keyTag(c.id)),
                  let details = SayoCore.certDetails(der) else { throw SayoError(L("Certificate files are missing")) }
            return Identity(key: key, certificate: der, details: details)
        }
        guard let files = certificateFiles(c) else { throw SayoError(L("Certificate files are missing")) }
        return try SayoCore.importP12(files.p12, password: files.password)
    }

    func refreshOCSP(_ c: StoredCertificate) async {
        guard let identity = try? identity(for: c) else { return }
        let (status, when) = await SayoCore.checkOCSP(identity.certificate)
        if let i = certificates.firstIndex(where: { $0.id == c.id }) {
            certificates[i].ocsp = status
            certificates[i].revokedAt = when
            certificates[i].ocspChecked = Date()
            save()
        }
    }

    func refreshAllOCSP() async {
        for c in certificates { await refreshOCSP(c) }
    }

    func addSource(_ raw: String) async {
        busy = L("Loading source")
        defer { busy = nil }
        do {
            let src = try await saveSource(raw)
            show(LF("Added %@", src.name))
        } catch {
            show(error.localizedDescription)
        }
    }

    @discardableResult
    func saveSource(_ raw: String, replacing original: RepoSource? = nil,
                    fetch: @escaping @Sendable (URL, UUID) async throws -> RepoSource = { try await RepoParser.fetch($0, id: $1) }) async throws -> RepoSource {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = URL(string: text.contains("://") ? text : "https://" + text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, !host.isEmpty else {
            throw SayoError(L("Invalid URL"))
        }
        let id = original?.id ?? UUID()
        func checkDuplicate() throws {
            if sources.contains(where: { source in
                guard source.id != id else { return false }
                if source.url == url.absoluteString { return true }
                guard let lhs = GitHubSource(url), let existing = URL(string: source.url), let rhs = GitHubSource(existing) else { return false }
                return lhs.owner.caseInsensitiveCompare(rhs.owner) == .orderedSame && lhs.repository.caseInsensitiveCompare(rhs.repository) == .orderedSame
            }) {
                throw SayoError(L("Source already added"))
            }
        }
        try checkDuplicate()
        let attempted = Date()
        let start = ProcessInfo.processInfo.systemUptime
        let src = try await fetch(url, id)
        try Task.checkCancellation()
        // Another add, edit or removal may have finished while validating the URL.
        try checkDuplicate()
        var next = sources
        if let original {
            guard let index = sources.firstIndex(where: { $0.id == id && $0.url == original.url }) else {
                throw SayoError(L("Source changed or removed"))
            }
            next[index] = src
        } else {
            next.append(src)
        }
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        try persist(library, updatedSources: next)
        sourceRequests.removeValue(forKey: id)?.cancel()
        sources = next
        sourceRefreshes[id] = SourceRefresh(attempted: attempted, milliseconds: elapsed)
        return src
    }

    struct SourceRefresh {
        let attempted: Date
        var milliseconds: Int?
        var error: String?
        var running: Bool { milliseconds == nil }
    }
    @Published private(set) var sourceRefreshes: [UUID: SourceRefresh] = [:]
    private var sourceRequests: [UUID: Task<Void, Never>] = [:]

    func refreshSources(only selectedID: UUID? = nil, force: Bool = false, now: Date = Date(),
                        fetch: @escaping @Sendable (URL, UUID) async throws -> RepoSource = { try await RepoParser.fetch($0, id: $1) }) async {
        var pending: [Task<Void, Never>] = []
        for source in sources where selectedID == nil || source.id == selectedID {
            let id = source.id
            if let task = sourceRequests[id] {
                pending.append(task)
                continue
            }
            if !force, selectedID == nil, let last = sourceRefreshes[id]?.attempted ?? source.lastRefresh,
               (0..<900).contains(now.timeIntervalSince(last)) { continue }

            sourceRefreshes[id] = SourceRefresh(attempted: now)
            let task = Task {
                let start = ProcessInfo.processInfo.systemUptime
                var result = SourceRefresh(attempted: now)
                var updated: RepoSource?
                do {
                    guard let url = URL(string: source.url), url.host != nil,
                          ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                        throw SayoError(L("Invalid URL"))
                    }
                    updated = try await fetch(url, id)
                } catch {
                    result.error = error.localizedDescription
                }
                guard !Task.isCancelled else { return }
                sourceRequests[id] = nil
                guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
                result.milliseconds = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                sourceRefreshes[id] = result
                if let updated {
                    sources[index] = updated
                    save()
                }
            }
            sourceRequests[id] = task
            pending.append(task)
        }
        for task in pending { await task.value }
    }

    func exportModified(_ app: LibraryApp, draft: PackageDraft, metadata: PackageDraft.Metadata,
                        icon: URL?, configuration: SigningConfiguration,
                        progress: @escaping @MainActor (Double) -> Void) async throws -> PackageExport {
        guard processing.insert(app.id).inserted else { throw SayoError(L("File is in use")) }
        defer { processing.remove(app.id) }
        return try await PackageExport.create(source: appURL(app), draft: draft, metadata: metadata,
                                              icon: icon, configuration: configuration,
                                              globalLevel: settings.compressionLevel, progress: progress)
    }

    func performSign(app: LibraryApp, cert c: StoredCertificate, options: SayoCore.SignOptions, tweaks: [URL],
                     configuration: SigningConfiguration = SigningConfiguration(), draft: PackageDraft = PackageDraft(),
                     confirmSigningRisk: (@MainActor (String) async -> Bool)? = nil,
                     onPacking: @escaping @MainActor (Int, PackingAnalysis?) -> Void = { _, _ in },
                     progress: @escaping @MainActor (Double, String) -> Void) async throws -> SignedApp {
        guard processing.insert(app.id).inserted else { throw SayoError(L("File is in use")) }
        defer { processing.remove(app.id) }
        let src = appURL(app)
        let workRoot = Paths.work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let payload = workRoot.appendingPathComponent("Payload", isDirectory: true)
        let appCopy = payload.appendingPathComponent(app.appFolder)
        var opts = options
        let smart = configuration.smartCompression == true
        let level = smart ? 6 : (configuration.compression ?? settings.compressionLevel)
        guard (0...9).contains(level) else { throw SayoError(L("Invalid compression level")) }
        opts.compression = Int32(level)
        let appName = opts.displayName.isEmpty ? app.name : opts.displayName
        let certName = c.nickname
        let viaAppleID = c.fromAppleID
        opts.extensions.appleID = viaAppleID
        let container = options.container
        let libID = app.id
        let installHere = configuration.install && !container
        let device = settings.udid.trimmingCharacters(in: .whitespacesAndNewlines)
        let minimum = opts.minIOS.isEmpty ? app.minOS : opts.minIOS
        guard !app.encrypted else { throw SayoError(L("This IPA is encrypted and will not run. Use a decrypted IPA.")) }
        guard c.ocsp != .revoked else { throw SayoError(L("Certificate revoked")) }
        guard InstallCompatibility.validIdentifier(opts.bundleID.isEmpty ? app.bundleID : opts.bundleID) else {
            throw SayoError(L("Invalid Bundle ID"))
        }
        if installHere && !InstallCompatibility.supports(minimum) { throw SayoError(LF("Requires iOS %@ or later.", minimum)) }
        let ident = try self.identity(for: c)
        guard ident.details.notBefore <= Date(), ident.details.notAfter > Date() else { throw SayoError(L("Invalid certificate")) }
        var profile: Data
        if c.fromAppleID {
            if opts.extensions.mode == .preserve, try !ExtensionSigning.scan(src).isEmpty {
                throw ExtensionSigning.Failure(reason: L(ExtensionSigning.appleIDNotice))
            }
            progress(0.02, "profile")
            let wanted = opts.bundleID.isEmpty ? app.bundleID : opts.bundleID
            let (p, finalID) = try await AppleAccount.profile(for: c, bundleID: wanted, name: appName, anisetteURL: settings.anisetteURL)
            profile = p
            opts.bundleID = finalID
            // A profile without this iPhone installs as "Unable to install, try later".
            let udid = settings.udid.trimmingCharacters(in: .whitespaces).uppercased()
            if let pd = SayoCore.profileDetails(p), !pd.allDevices, !udid.isEmpty,
               !pd.devices.contains(where: { $0.uppercased() == udid }) {
                throw SayoError(LF("Apple's profile does not include the UDID %@. Check the UDID in Certificates → Manage Apple ID account and sign in again with the right one.", udid))
            }
        } else {
            guard let files = certificateFiles(c) else { throw SayoError(L("Certificate files are missing")) }
            profile = files.profile
        }
        guard let verified = ExtensionSigning.Profile(profile) else { throw SayoError(L("Invalid provisioning profile")) }
        let pd = verified.details
        let host = ExtensionSigning.hostID(original: app.bundleID, requested: opts.bundleID, profile: pd)
        guard InstallCompatibility.validIdentifier(host) else { throw SayoError(L("Invalid Bundle ID")) }
        let signingID = pd.isWildcard || viaAppleID ? host : pd.bundleID
        let team = ident.details.team.isEmpty ? pd.teamID : ident.details.team
        if let issue = verified.issue(for: signingID, team: team, certificate: ident.certificate, device: installHere ? device : "") {
            throw SayoError(issue)
        }
        if installHere && !pd.allDevices && pd.devices.isEmpty { throw SayoError(L("This profile does not allow direct installation.")) }
        if installHere && verified.requiresPairing && (settings.installMethod == 1 || (settings.installMethod == 0 && !DeviceLink.isPaired)) {
            throw SayoError(L("This profile requires pairing. Check Installation settings."))
        }
        let validUntil = min(ident.details.notAfter, pd.expiration)
        if installHere, let own = Bundle.main.bundleIdentifier,
           InstallCompatibility.wouldReplaceHost(source: app.bundleID, target: host, installed: own) {
            throw SayoError(LF("This app got SayoSign's own bundle ID (%@), so installing it would replace SayoSign and iOS refuses. Sign SayoSign with another certificate, or use an Apple ID or a wildcard certificate for this app.", own))
        }
        progress(0.04, "copy")
        let finalOpts = opts
        let profileData = profile
        do {
            let result: SignedApp = try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                try fm.createDirectory(at: payload, withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: appCopy)
                var o = finalOpts
                if !draft.isEmpty || o.iconPNG != nil {
                    await progress(0.12, "resources")
                    try draft.prepareCopy(appCopy, icon: o.iconPNG)
                    // The iOS renderer already emitted correctly sized iPhone and iPad icons.
                    o.iconPNG = nil
                }
                var temp: [URL] = []
                // Freeze user assets in the isolated work copy before presenting
                // confirmation. No saved confirmation token is ever reused.
                if let extra = o.entitlements {
                    let content = try Data(contentsOf: extra)
                    if let expected = configuration.entitlementsContent, expected != content {
                        throw SayoError(L("Saved entitlements content changed. Import it again before signing."))
                    }
                    let frozen = workRoot.appendingPathComponent("extra-entitlements.plist")
                    try content.write(to: frozen, options: .atomic)
                    o.entitlements = frozen
                    temp.append(frozen)
                }
                for t in tweaks {
                    if t.pathExtension.lowercased() == "deb" {
                        let d = workRoot.appendingPathComponent("deb-\(UUID().uuidString)")
                        temp.append(d)
                        o.injections += try SayoCore.extractDeb(t, to: d)
                    } else {
                        o.injections.append(t)
                    }
                }
                if !o.injections.isEmpty, let fw = Bundle.main.privateFrameworksURL?.appendingPathComponent("CydiaSubstrate.framework"),
                   fm.fileExists(atPath: fw.path) {
                    o.hookFramework = fw
                }
                if o.container {
                    // LiveContainer-style: the main executable becomes a dylib SayoSign can load.
                    let info = NSDictionary(contentsOf: appCopy.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
                    guard let exe = info["CFBundleExecutable"] as? String,
                          sayo_macho_make_dylib(appCopy.appendingPathComponent(exe).path) == 0 else {
                        throw SayoError.last("Cannot prepare the app to run inside SayoSign")
                    }
                }
                await progress(0.16, "prepare")
                let staged: [ExtensionSigning.Item]
                do {
                    staged = try o.extensions.prepare(app: appCopy, requested: o.bundleID, profile: profileData,
                                                      certificate: ident.certificate)
                } catch { throw ExtensionSigning.Failure(reason: error.localizedDescription) }
                guard let actual = NSDictionary(contentsOf: appCopy.appendingPathComponent("Info.plist"))?["CFBundleIdentifier"] as? String,
                      ExtensionSigning.hostID(original: actual, requested: o.bundleID, profile: pd) == host else {
                    throw SayoError(L("The signing plan changed. Review the Bundle ID and sign again."))
                }
                let signedAppID: String
                if pd.isWildcard {
                    let prefix = pd.appID.split(separator: ".", maxSplits: 1).first.map(String.init) ?? pd.teamID
                    signedAppID = prefix + "." + host
                } else { signedAppID = pd.appID }
                let risk = SigningIdentityRisk(bundleID: host, applicationID: signedAppID, authorizedID: pd.appID)
                let shared = staged.filter(\.sharesHostIdentity)
                if risk.mismatches || !shared.isEmpty {
                    var message = risk.message
                    if !shared.isEmpty {
                        message += "\n\n" + L("Safari extension compatibility: the following extensions use the host's fixed App ID with distinct Bundle IDs. Installation and identity-dependent capabilities are not guaranteed.")
                        for item in shared { message += "\n\(item.finalID) → \(signedAppID)" }
                    }
                    guard let confirm = confirmSigningRisk, await confirm(message) else {
                        throw SayoError(L("Signing cancelled. Identity compatibility requires explicit confirmation."))
                    }
                }
                try SayoCore.signApp(app: appCopy, profile: profileData, identity: ident, options: o,
                                     preparedExtensions: staged, identityRiskConfirmed: risk.mismatches) { f, s in
                    Task { @MainActor in progress(f * 0.92, s) }
                }
                await progress(0.93, "zip")
                let info = NSDictionary(contentsOf: appCopy.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
                guard let finalID = info["CFBundleIdentifier"] as? String, finalID == host,
                      let build = info["CFBundleVersion"] as? String, !build.isEmpty else {
                    throw SayoError(L("This file is not a valid IPA"))
                }
                let finalVersion = info["CFBundleShortVersionString"] as? String ?? build
                let finalName = (info["CFBundleDisplayName"] as? String) ?? appName
                let resultID = UUID()
                let fileName = try configuration.outputName(app: finalName, version: finalVersion, id: finalID)
                let folder = Paths.signed.appendingPathComponent(resultID.uuidString)
                for t in temp { try fm.removeItem(at: t) }
                let analysis = PackingAnalysis.inspect(workRoot)
                let effectiveLevel = smart ? (analysis?.recommendedLevel ?? level) : level
                await onPacking(effectiveLevel, analysis)
                try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                let out = folder.appendingPathComponent(fileName)
                do {
                    try SayoCore.zip(workRoot, to: out, level: Int32(effectiveLevel)) { fraction in
                        Task { @MainActor in progress(0.93 + 0.06 * fraction, "zip") }
                    }
                }
                catch { try? fm.removeItem(at: folder); throw error }
                guard let size = (try? fm.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.int64Value, size > 0 else {
                    try? fm.removeItem(at: folder)
                    throw SayoError(L("Zip failed"))
                }
                try? fm.removeItem(at: workRoot)
                return SignedApp(id: resultID, libraryID: libID, name: finalName, bundleID: finalID, version: finalVersion,
                                 certificateName: certName, signedAt: Date(), ipaFile: resultID.uuidString + "/" + fileName, size: size,
                                 tweaks: tweaks.map { $0.lastPathComponent }, viaAppleID: viaAppleID,
                                 container: container ? true : nil, build: build,
                                 minimumOS: info["MinimumOSVersion"] as? String, validUntil: validUntil,
                                 requiresPairing: verified.requiresPairing, allowsDirectInstall: pd.allDevices || !pd.devices.isEmpty)
            }.value
            signed.insert(result, at: 0)
            save()
            if result.viaAppleID == true { AppState.remindBeforeExpiry(result) }
            return result
        } catch {
            try? FileManager.default.removeItem(at: workRoot)
            throw error
        }
    }

    func scanInbox() async {
        let fm = Paths.fm
        let docs = Paths.documents
        guard let items = try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) else { return }
        var p12: URL?
        var profile: URL?
        for u in items {
            switch u.pathExtension.lowercased() {
            case "ipa", "tipa":
                let moved = Paths.work.appendingPathComponent(UUID().uuidString + "." + u.pathExtension)
                guard (try? fm.moveItem(at: u, to: moved)) != nil else { continue }
                await importIPA(moved, source: "Files")
                try? fm.removeItem(at: moved)
            case "deb", "dylib":
                do {
                    _ = try SigningAssets.store(u)
                    try fm.removeItem(at: u)
                    show(LF("Saved tweak %@", u.lastPathComponent))
                } catch { show(error.localizedDescription) }
            case "p12", "pfx":
                p12 = u
            case "mobileprovision":
                profile = u
            default:
                break
            }
        }
        if p12 != nil || profile != nil {
            let c = CertificateImportCoordinator.shared
            if let p = p12 {
                let dst = Paths.work.appendingPathComponent(p.lastPathComponent)
                try? fm.removeItem(at: dst)
                try? fm.moveItem(at: p, to: dst)
                c.p12 = dst
            }
            if let m = profile {
                let dst = Paths.work.appendingPathComponent(m.lastPathComponent)
                try? fm.removeItem(at: dst)
                try? fm.moveItem(at: m, to: dst)
                c.profile = dst
            }
            tab = 1
            c.presented = true
        }
    }

    func removeSource(_ s: RepoSource) {
        sourceRequests.removeValue(forKey: s.id)?.cancel()
        sourceRefreshes[s.id] = nil
        sources.removeAll { $0.id == s.id }
        save()
    }
}

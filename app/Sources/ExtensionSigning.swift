import Foundation

/// Keep bundle IDs (including the ID written to each CodeDirectory) separate
/// from the application-identifier granted to a signing identity.
struct ExtensionSigning: Equatable {
    var mode: AppExtensionMode = .automatic
    var selected: [String: String] = [:]
    var certificateProfiles: [URL] = []
    var deviceID = ""
    var appleID = false
    var revoked = false

    struct Failure: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    struct Item: Identifiable {
        let url: URL
        let name: String
        let id: String
        let safariWebExtension: Bool
        var finalID: String
        var sharesHostIdentity = false
        var profile: Profile?
        var issue: String?
    }

    struct Profile {
        let data: Data
        let details: ProfileDetails
        let certificates: [Data]
        let requiresPairing: Bool

        init?(_ data: Data) {
            guard let plist = SayoCore.profilePlist(data),
                  let entitlements = plist["Entitlements"] as? [String: Any] else { return nil }
            let details = SayoCore.profileDetails(plist)
            guard !details.teamID.isEmpty, let dot = details.appID.firstIndex(of: "."),
                  dot != details.appID.startIndex, !details.appID[..<dot].contains("*"), !details.bundleID.isEmpty,
                  (entitlements["com.apple.developer.team-identifier"] as? String ?? details.teamID) == details.teamID,
                  entitlements["com.apple.security.application-groups"] == nil || details.appGroups != nil,
                  details.appGroups?.contains("") != true
            else { return nil }
            self.data = data
            self.details = details
            certificates = plist["DeveloperCertificates"] as? [Data] ?? []
            requiresPairing = plist["LocalProvision"] as? Bool == true
        }

        static func read(_ url: URL) -> Profile? {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false,
                  let data = try? Data(contentsOf: url) else { return nil }
            return Profile(data)
        }

        func issue(for id: String, team: String, certificate: Data, device: String) -> String? {
            guard details.teamID == team else { return L("Different signing team") }
            guard certificates.contains(certificate) else { return L("This profile was not made for this certificate") }
            guard details.expiration > Date() else { return L("Expired") }
            guard details.creation <= Date(), !id.isEmpty, !id.contains("*") else { return L("Invalid provisioning profile") }
            let pattern = details.bundleID
            let prefix = String(pattern.dropLast())
            let wildcard = pattern == "*" || (pattern.hasSuffix(".*") && !prefix.contains("*") && id.hasPrefix(prefix))
            guard pattern == id || wildcard else { return LF("This profile only allows %@.", pattern) }
            if !device.isEmpty, !details.allDevices, !details.devices.isEmpty,
               !details.devices.contains(where: { $0.caseInsensitiveCompare(device) == .orderedSame }) {
                return L("Device not included in profile")
            }
            return nil
        }
    }

    /// Mirrors the main ID written by the engine. Explicit identities can
    /// intentionally keep a distinct bundle ID for side-by-side installs.
    static func hostID(original: String, requested: String, profile: ProfileDetails) -> String {
        let pattern = profile.bundleID
        let host = requested.isEmpty ? (profile.isWildcard ? original : pattern) : requested
        if pattern.hasSuffix(".*"), !host.hasPrefix(pattern.dropLast()) { return String(pattern.dropLast()) + host }
        return host
    }

    static func scan(_ app: URL) throws -> [Item] {
        let fm = FileManager.default
        var items: [Item] = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        func visit(_ dir: URL) throws {
            let values = try dir.resourceValues(forKeys: keys)
            guard values.isDirectory == true, values.isSymbolicLink == false else {
                throw SayoError(LF("Invalid extension: %@", dir.lastPathComponent))
            }
            for url in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys)) {
                let values = try url.resourceValues(forKeys: keys)
                if url.pathExtension != "appex" {
                    if values.isDirectory == true, values.isSymbolicLink == false, url.lastPathComponent != "_CodeSignature" {
                        try visit(url)
                    }
                    continue
                }
                let info = url.appendingPathComponent("Info.plist")
                guard values.isDirectory == true, values.isSymbolicLink == false,
                      (try? info.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                      let plist = NSDictionary(contentsOf: info),
                      let id = plist["CFBundleIdentifier"] as? String, !id.isEmpty, !id.contains("*"),
                      !items.contains(where: { $0.id == id }),
                      let exe = plist["CFBundleExecutable"] as? String, !exe.isEmpty, !exe.contains("/"),
                      (try? url.appendingPathComponent(exe).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                else { throw SayoError(LF("Invalid extension: %@", url.lastPathComponent)) }
                let name = plist["CFBundleDisplayName"] as? String ?? plist["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
                let point = (plist["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String
                let safari = point == "com.apple.Safari.web-extension" && dir.path == app.appendingPathComponent("PlugIns").path
                items.append(Item(url: url, name: name, id: id, safariWebExtension: safari, finalID: id))
            }
        }
        for folder in ["PlugIns", "Extensions"] {
            let dir = app.appendingPathComponent(folder)
            if fm.fileExists(atPath: dir.path) { try visit(dir) }
        }
        return items.sorted { $0.id < $1.id }
    }

    /// Used both for the UI preview and again on the work copy immediately
    /// before signing. A user selection is binding, even if stale or invalid.
    func match(_ items: [Item], original: String, requested: String, main: Profile, certificate: Data) throws -> [Item] {
        guard !revoked else { throw SayoError(L("Certificate revoked")) }
        guard let signer = SayoCore.certDetails(certificate), signer.notBefore <= Date(), signer.notAfter > Date()
        else { throw SayoError(L("Invalid certificate")) }
        let host = Self.hostID(original: original, requested: requested, profile: main.details)
        let pattern = main.details.bundleID
        func issue(_ profile: Profile, _ id: String) -> String? {
            profile.issue(for: id, team: main.details.teamID, certificate: certificate, device: deviceID)
        }
        // An imported explicit identity can sign a single embedded Safari web
        // extension with the host's App ID. Keep the two bundle IDs distinct.
        // Never extend this policy to a custom unrelated ID or to Apple ID signing.
        let safariHost = !appleID && !main.details.isWildcard && items.count == 1 && items[0].safariWebExtension
            && (host == original || host == pattern)
        if safariHost, !signer.team.isEmpty, signer.team != main.details.teamID {
            throw SayoError(L("Different signing team"))
        }
        // With no Safari extension, keep the previous Automatic policy when
        // an explicit profile cannot cover the app's full set of extensions.
        // An empty plan leaves removal to the core; Keep must never do this.
        let legacyAutomatic = mode == .automatic && !appleID && !main.details.isWildcard
            && selected.isEmpty && !items.contains(where: { $0.safariWebExtension })
        let signingID = safariHost || legacyAutomatic ? pattern : host
        if let error = issue(main, signingID) { throw SayoError("\(host): \(error)") }
        if legacyAutomatic && host != pattern { return [] }

        let saved = SigningAssets.files().filter {
            $0.pathExtension.lowercased() == "mobileprovision" && SigningAssets.key($0).hasPrefix("SigningAssets/")
        }
        let profiles = (saved + certificateProfiles).compactMap(Profile.read)
            .sorted { $0.details.expiration > $1.details.expiration }
        let matches = items.map { item in
            var result = item
            guard !original.isEmpty, item.id.hasPrefix(original + "."), item.id.count > original.count + 1 else {
                result.issue = LF("Invalid extension: %@", item.id)
                return result
            }
            let id = host + item.id.dropFirst(original.count)
            result.finalID = id
            if let key = selected[item.id] {
                guard let url = try? SigningAssets.resolve(key), let profile = Profile.read(url) else {
                    result.issue = L("Invalid provisioning profile")
                    return result
                }
                result.profile = profile
                if safariHost, profile.data == main.data {
                    result.sharesHostIdentity = true
                } else {
                    result.issue = issue(profile, id)
                }
            } else {
                let embedded = Profile.read(item.url.appendingPathComponent("embedded.mobileprovision"))
                let valid = profiles.filter { issue($0, id) == nil }
                result.profile = valid.first { !$0.details.isWildcard }
                    ?? embedded.flatMap { issue($0, id) == nil ? $0 : nil }
                    ?? valid.first
                    ?? (issue(main, id) == nil ? main : nil)
                if result.profile == nil, safariHost {
                    result.profile = main
                    result.sharesHostIdentity = true
                }
                if result.profile == nil { result.issue = L("No matching profile") }
            }
            return result
        }
        if legacyAutomatic && matches.contains(where: { $0.profile == nil }) { return [] }
        return matches
    }

    static let appleIDNotice = "Keeping extensions requires an imported certificate."

    /// Only called on the isolated signing copy, never the library app.
    func prepare(app: URL, requested: String, profile: Data, certificate: Data) throws -> [Item] {
        guard mode == .preserve || (mode == .automatic && !appleID) else { return [] }
        let items = try Self.scan(app)
        guard !items.isEmpty else { return [] }
        guard !appleID else { throw SayoError(L(Self.appleIDNotice)) }
        guard let original = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist"))?["CFBundleIdentifier"] as? String,
              let main = Profile(profile) else { throw SayoError(L("Invalid provisioning profile")) }
        let matches = try match(items, original: original, requested: requested, main: main, certificate: certificate)
        if let failed = matches.first(where: { $0.issue != nil || $0.profile == nil }) {
            throw SayoError("\(failed.finalID): \(failed.issue ?? L("No matching profile"))")
        }
        for item in matches {
            try item.profile?.data.write(to: item.url.appendingPathComponent("embedded.mobileprovision"), options: .atomic)
        }
        return matches
    }
}

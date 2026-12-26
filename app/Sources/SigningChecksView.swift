import SwiftUI

/// Read-only local checks; no keychain prompt or network request. The signing engine
/// still validates the actual identity, including profiles created on demand.
struct SigningChecksView: View {
    let app: LibraryApp
    let root: URL
    let certificate: StoredCertificate?
    let target: String
    let device: String
    let minimumOS: String
    let options: ExtensionSigning
    let unauthorizedGroups: Bool
    let filename: String?
    let draft: PackageDraft
    let plugins: [URL]
    @Environment(\.dismiss) private var dismiss
    @State private var results: [Check] = []

    private struct Check {
        enum Status { case passed, review, pending }
        let title: String
        let detail: String
        let status: Status
        init(_ title: String, _ detail: String, _ status: Status) {
            self.title = L(title); self.detail = detail; self.status = status
        }
    }

    var body: some View {
        NavigationView {
            List {
                if results.isEmpty { ProgressView() }
                ForEach(results.indices, id: \.self) { index in
                    let check = results[index]
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: check.status == .passed ? "checkmark.circle.fill" : check.status == .review ? "exclamationmark.triangle.fill" : "info.circle")
                            .foregroundColor(check.status == .passed ? Theme.success : check.status == .review ? Theme.warning : Theme.textSecondary)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(check.title).font(SayoType.bodyStrong)
                            Text(check.detail).font(SayoType.caption).foregroundColor(Theme.textSecondary)
                        }
                    }.padding(.vertical, 4)
                }
                Text(L("Local checks only. Revocation status is cached. Installation is not guaranteed."))
                    .font(.caption).foregroundColor(.secondary)
            }
            .navigationTitle(L("Preflight checks")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
            .task {
                let input = Input(app: app, root: root, certificate: certificate, target: target, device: device, minimumOS: minimumOS,
                                  options: options, unauthorizedGroups: unauthorizedGroups, filename: filename, draft: draft, plugins: plugins,
                                  pluginMetadata: PluginMetadataStore.shared.values)
                let checks = await Task.detached(priority: .userInitiated) { input.run() }.value
                if !Task.isCancelled { results = checks }
            }
        }.navigationViewStyle(.stack)
    }

    private struct Input {
        let app: LibraryApp
        let root: URL
        let certificate: StoredCertificate?
        let target: String
        let device: String
        let minimumOS: String
        let options: ExtensionSigning
        let unauthorizedGroups: Bool
        let filename: String?
        let draft: PackageDraft
        let plugins: [URL]
        let pluginMetadata: [String: PluginMetadata]

        func run() -> [Check] {
            var rows = [Check("Filename", filename ?? L("Invalid IPA filename"), filename == nil ? .review : .passed)]
            if !minimumOS.isEmpty {
                rows.append(Check("Minimum iOS", minimumOS, InstallCompatibility.supports(minimumOS) ? .passed : .review))
            }
            if let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
               let free = values.volumeAvailableCapacityForImportantUsage {
                // A copy and an output archive can coexist. APFS cloning and compression may reduce this.
                let estimate = min(Int64.max / 2, max(0, app.size)) * 2
                rows.append(Check("Storage", LF("%@ available · about %@ recommended", formatSize(free), formatSize(estimate)),
                                  free >= estimate ? .passed : .review))
            } else { rows.append(Check("Storage", L("Unknown"), .pending)) }
            do {
                let info = try PackageDraft.info(in: root)
                guard let executable = info["CFBundleExecutable"] as? String, !executable.contains("/") else {
                    throw SayoError(L("This file is not a valid IPA"))
                }
                _ = try PackageDraft.item(executable, in: root)
                for path in draft.resources.keys { _ = try PackageDraft.item(path, in: root) }
                rows.append(Check("App", app.encrypted ? L("Encrypted") : app.name, app.encrypted ? .review : .passed))
            } catch { rows.append(Check("App", error.localizedDescription, .review)) }
            var versions: [String: Set<String>] = [:]
            for plugin in plugins {
                if let item = pluginMetadata[SigningAssets.key(plugin)], let package = item.package, !package.isEmpty {
                    versions[package, default: []].insert(item.version)
                }
            }
            for package in versions.keys.sorted() where (versions[package]?.count ?? 0) > 1 {
                rows.append(Check("Plugin conflict", package + " · " + L("Multiple versions selected"), .review))
            }
            for plugin in plugins {
                let name = plugin.lastPathComponent
                guard FileManager.default.fileExists(atPath: plugin.path) else {
                    rows.append(Check("Plugin", name + " · " + L("Missing resource"), .review))
                    continue
                }
                if plugin.pathExtension.lowercased() == "deb" {
                    do {
                        let info = try DebControlMetadata.read(plugin)
                        let architecture = info.architecture.lowercased()
                        let incompatible = ["amd64", "x86_64", "i386", "armhf"].contains(architecture)
                        var details = name + " · " + info.package + " " + info.version
                        if !info.architecture.isEmpty { details += " · " + info.architecture }
                        if !info.depends.isEmpty { details += "\n" + L("Declared dependencies") + ": " + info.depends }
                        details += "\n" + L("DEB metadata is informational; embedded binaries and runtime dependencies are not verified.")
                        rows.append(Check("Plugin", details, incompatible ? .review : .pending))
                    } catch DebControlMetadata.Failure.unsupported {
                        rows.append(Check("Plugin", name + " · " + L("This DEB control compression is not supported for inspection."), .pending))
                    } catch { rows.append(Check("Plugin", name + " · " + error.localizedDescription, .review)) }
                    continue
                }
                do {
                    let inspection = try PluginInspection.inspect(plugin)
                    let compatible = inspection.architectures.contains("arm64") || inspection.architectures.contains("arm64e")
                    let missing = inspection.dependencies.filter { dependency in
                        guard PluginInspection.dependencyStatus(dependency, library: plugins) == .unresolved else { return false }
                        let leaf = URL(fileURLWithPath: dependency).lastPathComponent
                        guard !leaf.isEmpty, leaf != ".", leaf != ".." else { return true }
                        let frameworks = root.appendingPathComponent("Frameworks", isDirectory: true)
                        let direct = frameworks.appendingPathComponent(leaf)
                        let nested = frameworks.appendingPathComponent(leaf + ".framework").appendingPathComponent(leaf)
                        return !FileManager.default.fileExists(atPath: direct.path) && !FileManager.default.fileExists(atPath: nested.path)
                    }
                    var details = name + " · " + inspection.architectures.joined(separator: ", ") + " · " + LF("%d dependencies to review", inspection.dependencies.count)
                    if !missing.isEmpty { details += "\n" + L("Potentially missing; check app and runtime:") + " " + missing.joined(separator: ", ") }
                    rows.append(Check("Plugin", details, compatible && missing.isEmpty ? .pending : .review))
                } catch { rows.append(Check("Plugin", name + " · " + error.localizedDescription, .review)) }
            }
            rows.append(Check("App Groups", unauthorizedGroups ? L("Remove unauthorized App Groups before signing.") : L("No unauthorized groups selected"),
                              unauthorizedGroups ? .review : .passed))
            guard let c = certificate else {
                rows.append(Check("Certificate", L("Choose a certificate"), .review))
                return rows
            }
            if c.ocsp == .revoked { rows.append(Check("Certificate", L("Revoked"), .review)) }
            else if c.details.notAfter <= Date() || c.details.notBefore > Date() {
                rows.append(Check("Certificate", L("Invalid certificate"), .review))
            } else {
                rows.append(Check("Certificate", c.nickname + " · OCSP: " + (c.ocsp == .good ? "✓" : L("Unknown")),
                                  c.ocsp == .good ? .passed : .pending))
            }
            if c.fromAppleID {
                rows.append(Check("Profile", L("Apple ID profiles are created during signing. App Groups are validated automatically."), .pending))
                rows.append(Check("Bundle ID", target, .pending))
                if options.mode == .preserve && app.hasPlugins { rows.append(Check("App extensions", L(ExtensionSigning.appleIDNotice), .review)) }
                return rows
            }
            guard let profile = ExtensionSigning.Profile.read(c.profileURL) else {
                rows.append(Check("Profile", L("Invalid provisioning profile"), .review))
                return rows
            }
            guard let der = profile.certificates.first(where: { SayoCore.certDetails($0) == c.details }) else {
                rows.append(Check("Profile", L("This profile was not made for this certificate"), .review))
                return rows
            }
            let pattern = profile.details.bundleID
            let host = ExtensionSigning.hostID(original: app.bundleID, requested: target, profile: profile.details)
            let valid = InstallCompatibility.validIdentifier(host)
            let matches = valid && (profile.details.isWildcard || host == pattern)
            let team = c.details.team.isEmpty ? c.profile.teamID : c.details.team
            let issue = profile.issue(for: profile.details.isWildcard ? host : pattern, team: team, certificate: der, device: device)
                ?? (!profile.details.allDevices && profile.details.devices.isEmpty ? L("This profile does not allow direct installation.") : nil)
            rows.append(Check("Profile", issue ?? profile.details.name, issue == nil ? .passed : .review))
            let summary = valid ? (matches ? host : host + " · " + LF("This profile only allows %@.", pattern)) : L("Invalid Bundle ID")
            rows.append(Check("Bundle ID", summary, matches ? .passed : .review))
            do {
                let items = try ExtensionSigning.scan(root)
                if items.isEmpty { rows.append(Check("App extensions", L("None"), .passed)) }
                else if options.mode == .remove { rows.append(Check("App extensions", L("Remove app extensions"), .pending)) }
                else {
                    let plan = try options.match(items, original: app.bundleID, requested: target, main: profile, certificate: der)
                    let issue = plan.compactMap(\.issue).first
                    let summary = plan.isEmpty ? L("Automatic removes extensions with this profile.") : "\(plan.count) / \(items.count)"
                    rows.append(Check("App extensions", issue ?? summary, issue == nil && !plan.isEmpty ? .passed : .review))
                }
            } catch { rows.append(Check("App extensions", error.localizedDescription, .review)) }
            return rows
        }
    }
}

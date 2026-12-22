import SwiftUI
import UniformTypeIdentifiers

struct ExtensionSigningView: View {
    @EnvironmentObject private var state: AppState
    let app: LibraryApp
    let certificate: StoredCertificate?
    let requested: String
    @Binding var mode: AppExtensionMode
    @Binding var selected: [String: String]
    @Binding var notice: String?
    let changed: Bool
    let onReset: () -> Void
    @State private var items: [ExtensionSigning.Item] = []
    @State private var issue: String?

    private struct Preview: Equatable {
        let options: ExtensionSigning
        let certificate: StoredCertificate?
        let requested: String

        func load(app: URL, original: String) -> ([ExtensionSigning.Item], String?) {
            var items: [ExtensionSigning.Item] = []
            do {
                items = try ExtensionSigning.scan(app)
                guard !items.isEmpty, options.mode != .remove else { return (items, nil) }
                guard let certificate else { return (items, L("Choose a certificate")) }
                guard !options.appleID else {
                    return (items, options.mode == .preserve ? L(ExtensionSigning.appleIDNotice) : nil)
                }
                // Preview without unlocking the private key. Signing rechecks the actual DER.
                guard let profile = ExtensionSigning.Profile.read(certificate.profileURL),
                      let der = profile.certificates.first(where: { SayoCore.certDetails($0) == certificate.details })
                else { return (items, L("This profile was not made for this certificate")) }
                let plan = try options.match(items, original: original, requested: requested, main: profile, certificate: der)
                if plan.isEmpty { return (items, L("Automatic removes extensions with this profile.")) }
                return (plan, nil)
            } catch { return (items, error.localizedDescription) }
        }
    }

    var body: some View {
        let options = state.extensionOptions(mode: mode, selected: selected, certificate: certificate)
        let preview = Preview(options: options, certificate: certificate, requested: requested)
        VStack(alignment: .leading, spacing: 10) {
            SigningSectionHeader(section: .extensions, symbol: "puzzlepiece.extension.fill",
                                 accessory: items.isEmpty ? nil : String(items.count), changed: changed, reset: onReset)
            SayoCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L("Handling")).font(SayoType.bodyStrong)
                        Spacer()
                        Picker(L("Handling"), selection: $mode) {
                            Text(L("Automatic")).tag(AppExtensionMode.automatic)
                            Text(L("Keep app extensions")).tag(AppExtensionMode.preserve)
                            Text(L("Remove app extensions")).tag(AppExtensionMode.remove)
                        }
                        .labelsHidden().pickerStyle(.menu)
                    }
                    if let issue {
                        Text(issue).font(SayoType.micro).foregroundColor(Theme.warning)
                    } else if items.contains(where: { $0.sharesHostIdentity }) {
                        Text(L("The Safari extension shares the app’s signing identity and keychain access. iOS may reject installation."))
                            .font(SayoType.micro).foregroundColor(Theme.warning)
                    }
                    ForEach(items) { item in
                        DividerSoft()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(SayoType.bodyStrong)
                            Text(item.finalID).font(SayoType.micro).foregroundColor(Theme.textSecondary)
                            if mode == .preserve && !options.appleID { profileMenu(item) }
                            if mode != .remove, let error = item.issue {
                                Text(error).font(SayoType.micro).foregroundColor(Theme.warning)
                            }
                        }
                    }
                }
            }
        }
        .task(id: preview) {
            let url = state.appURL(app), original = app.bundleID
            let result = await Task.detached(priority: .userInitiated) { preview.load(app: url, original: original) }.value
            guard !Task.isCancelled else { return }
            (items, issue) = result
        }
    }

    private func profileMenu(_ item: ExtensionSigning.Item) -> some View {
        Menu {
            Button(L("Automatic")) { selected[item.id] = nil }
            Button(L("Import from Files")) {
                FilePicker.shared.pick([.mobileprovision, .data]) { urls in
                    guard let url = urls.first else { return }
                    do {
                        guard url.pathExtension.lowercased() == "mobileprovision", ExtensionSigning.Profile.read(url) != nil else {
                            throw SayoError(L("Invalid provisioning profile"))
                        }
                        selected[item.id] = SigningAssets.key(try SigningAssets.store(url))
                    } catch { notice = error.localizedDescription }
                }
            }
        } label: {
            HStack {
                Text(L("Profile"))
                Spacer()
                if let profile = item.profile {
                    if item.issue == nil { Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.success) }
                    Text(profile.details.name).lineLimit(1)
                } else {
                    Text(selected[item.id].map { URL(fileURLWithPath: $0).lastPathComponent } ?? L("Automatic"))
                }
                Image(systemName: "chevron.up.chevron.down")
            }
            .font(SayoType.subheadline)
            .padding(.vertical, 6)
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var updates = UpdateStore.shared
    @State private var urlPrompt = false
    @State private var urlText = ""
    @State private var segment = 0
    @State private var share: ShareItem?
    @State private var setup = false
    @State private var search = ""
    @State private var showUpdates = false
    @State private var installFailure: InstallFailure?

    private func matches(_ name: String, _ id: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search) || id.localizedCaseInsensitiveContains(search)
    }

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        topBar
                        certificateStatus
                        if updates.hasUpdate, let latest = updates.latestVersion {
                            Button { showUpdates = true } label: {
                                Label(LF("Version %@ is available", latest), systemImage: "arrow.down.circle")
                                    .font(SayoType.captionStrong).frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Theme.coral.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                            }
                            .accessibilityIdentifier("library.update")
                        }
                        librarySection
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, 8)
                    .padding(.bottom, 110)
                }
            }
            .navigationBarHidden(true)
            .hideSystemTabBar()
            .sheet(isPresented: $showUpdates) { UpdatesView() }
            .sheet(isPresented: $urlPrompt) {
                DownloadURLSheet(urlText: $urlText) { url in
                    Task { await state.download(url, name: url.lastPathComponent) }
                }.environmentObject(state)
            }
            .sheet(item: $share) { item in ShareSheet(items: [item.url]) }
            .sheet(isPresented: $setup) { InstallSetupView().environmentObject(state) }
            .alert(item: $installFailure) { failure in
                failure.alert { Task { await install(failure.app) } }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var topBar: some View {
        BrandHeader(compact: true, trailing: AnyView(
            Menu {
                Button { beginImport() } label: { Label(L("Import from Files"), systemImage: "folder") }
                Button { urlPrompt = true } label: { Label(L("Download from URL"), systemImage: "link") }
            } label: { AddPageIcon() }
            .accessibilityLabel(L("Add"))
            .accessibilityIdentifier("library.add")
        ))
    }

    private var certificateStatus: some View {
        Button {
            Haptics.selection()
            state.tab = 1
        } label: {
            HStack(spacing: 9) {
                if let cert = state.selectedCertificate {
                    let status = StatusDot(status: cert.ocsp, expired: cert.isExpired)
                    Circle().fill(status.color).frame(width: 8, height: 8)
                    Text(cert.nickname).font(SayoType.bodyStrong).lineLimit(1)
                    Spacer(minLength: 0)
                    if cert.isExpired || cert.ocsp == .revoked {
                        Text(status.text).foregroundColor(Theme.danger)
                    } else {
                        if cert.ocsp == .unknown { Text(status.text).foregroundColor(Theme.warning) }
                        Text(LF("%d days left", cert.daysLeft))
                            .foregroundColor(cert.daysLeft < 14 ? Theme.warning : Theme.textSecondary)
                    }
                } else {
                    Image(systemName: "key.fill").foregroundColor(Theme.coral)
                    Text(L("Add a certificate")).font(SayoType.bodyStrong)
                    Spacer()
                }
                Image(systemName: "chevron.forward").foregroundColor(Theme.textTertiary)
            }
            .font(SayoType.captionStrong).foregroundColor(Theme.textPrimary)
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint(L("Change certificate"))
    }

    private var librarySection: some View {
        let imported = state.library.filter { matches($0.name, $0.bundleID) }
        let signed = state.signed.filter { matches($0.name, $0.bundleID) }
        let available = state.libraryUpdates
        let names = segment == 0 ? imported.map(\.name) : signed.map(\.name)
        let counts = names.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        return VStack(spacing: 12) {
            SayoSegmentedControl(selection: $segment, items: [
                (L("Imported"), imported.count), (L("Signed apps"), signed.count)
            ])
            SearchField(text: $search, placeholder: L("Search apps"))
            ForEach(state.downloads) { DownloadCard(task: $0) }
            if segment == 0 && imported.isEmpty && state.downloads.isEmpty {
                EmptyLibraryView(searching: !search.isEmpty) { beginImport() } secondary: { state.tab = 2 }
            } else if segment == 1 && signed.isEmpty && search.isEmpty {
                EmptySignedView(hasLibrary: !state.library.isEmpty) {
                    if let first = state.library.first { state.pendingSign = first } else { beginImport() }
                }
            } else if names.isEmpty {
                EmptyState(title: L("Nothing found"), subtitle: L("Try another search."), symbol: "magnifyingglass")
            } else {
                LazyVStack(spacing: 0) {
                    if segment == 0 {
                        ForEach(imported) { app in
                            LibraryRow(app: app, update: available[app.bundleID.lowercased()], showID: counts[app.name] != 1)
                                .contextMenu {
                                    Button { state.pendingSign = app } label: { Label(L("Sign"), systemImage: "signature") }
                                    Button { Task { await state.addUnsigned(app) } } label: {
                                        Label(L("Install without re-signing"), systemImage: "arrow.down.app")
                                    }
                                    Button(role: .destructive) { state.deleteLibrary(app) } label: { Label(L("Delete"), systemImage: "trash") }
                                }
                            if app.id != imported.last?.id { DividerSoft().padding(.leading, 72) }
                        }
                    } else {
                        ForEach(signed) { app in
                            signedRow(app, showID: counts[app.name] != 1)
                                .contextMenu {
                                    Button { share = ShareItem(url: state.ipaURL(app)) } label: { Label(L("Share IPA"), systemImage: "square.and.arrow.up") }
                                    Button(role: .destructive) { state.deleteSigned(app) } label: { Label(L("Delete"), systemImage: "trash") }
                                }
                            if app.id != signed.last?.id { DividerSoft().padding(.leading, 72) }
                        }
                    }
                }.background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
        }
    }

    private func signedRow(_ app: SignedApp, showID: Bool) -> some View {
        let source = app.libraryID.flatMap { id in state.library.first { $0.id == id } }
        let busy = state.installing.contains(app.id)
        return HStack(spacing: 8) {
            AppIconView(image: source.flatMap { state.icon(for: $0) }, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary).lineLimit(1)
                if showID { Text(app.bundleID).lineLimit(1).truncationMode(.middle) }
                Text("v\(app.version) · \(formatSize(app.size))").lineLimit(1)
                Text(app.certificateName + " · " + app.signedAt.sayoRelative).lineLimit(1)
                if !app.tweaks.isEmpty { Text(LF("%d tweaks", app.tweaks.count)) }
                if let expiry = app.validUntil ?? (app.viaAppleID == true ? app.signedAt.addingTimeInterval(7 * 86400) : nil) {
                    let days = Calendar.current.dateComponents([.day], from: Date(), to: expiry).day ?? 0
                    if days < 7 || app.viaAppleID == true {
                        Text(expiry <= Date() ? L("Expired") : LF("%d days left", days))
                            .foregroundColor(days <= 2 ? Theme.danger : Theme.textSecondary)
                    }
                }
            }.font(SayoType.micro).foregroundColor(Theme.textSecondary)
            Spacer(minLength: 0)
            Button { share = ShareItem(url: state.ipaURL(app)) } label: {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
            }.accessibilityLabel(L("Share IPA"))
            Button {
                if app.container == true {
                    do {
                        state.show(LF("%@ starts when you open SayoSign again", app.name))
                        try Container.run(app, ipa: state.ipaURL(app))
                    }
                    catch { state.show(error.localizedDescription) }
                } else { Task { await install(app) } }
            } label: {
                if busy { ProgressView() } else { Text(L(app.container == true ? "Run" : "Install")) }
            }.buttonStyle(SmallButtonStyle()).disabled(busy)
        }.padding(.horizontal, 12).padding(.vertical, 10)
    }

    private func install(_ app: SignedApp) async {
        do {
            let installed = try await Installer.install(app, state: state)
            state.show(installed ? LF("%@ is installed", app.name) : L("Confirm the install prompt, keep SayoSign open until the icon finishes"))
            if installed { Haptics.success() }
        } catch is InstallNeedsSetup { setup = true }
        catch { installFailure = InstallFailure(app: app, detail: error.localizedDescription); Haptics.error() }
    }

    private func beginImport() {
        FilePicker.shared.pick([.ipa, .tipa, .zip, .data], multiple: true) { urls in
            Task { for url in urls { await state.importIPA(url) } }
        }
    }
}

private struct LibraryRow: View {
    @EnvironmentObject var state: AppState
    let app: LibraryApp
    let update: RepoApp?
    let showID: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.light()
                state.pendingSign = app
            } label: {
                HStack(spacing: 10) {
                    AppIconView(image: state.icon(for: app), size: 50)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary).lineLimit(1)
                        if showID { Text(app.bundleID).font(SayoType.micro).lineLimit(1).truncationMode(.middle) }
                        Text("v" + app.version + (update.map { " → " + $0.version } ?? "") + " · " + formatSize(app.size))
                            .font(SayoType.caption).lineLimit(1).minimumScaleFactor(0.8)
                        if app.encrypted { Text(L("Encrypted")).font(SayoType.micro).foregroundColor(Theme.danger) }
                    }.foregroundColor(Theme.textSecondary)
                    Spacer(minLength: 0)
                    Text(L("Sign")).font(SayoType.captionStrong).foregroundColor(Theme.coral)
                        .padding(.horizontal, 14).padding(.vertical, 7).background(Theme.coral.opacity(0.1), in: Capsule())
                }.contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("library.row." + app.bundleID)
            if let update, !state.downloads.contains(where: { $0.matches(update) }) {
                SourceDownloadButton(app: update).frame(maxWidth: 82)
            }
        }.padding(.horizontal, 12).padding(.vertical, 10)
    }
}

struct InstallFailure: Identifiable {
    let app: SignedApp
    let detail: String
    var id: UUID { app.id }

    func alert(retry: @escaping () -> Void) -> Alert {
        Alert(title: Text(L("The signed IPA was saved. Installation failed.")), message: Text(detail),
              primaryButton: .default(Text(L("Retry installation")), action: retry), secondaryButton: .cancel(Text(L("Cancel"))))
    }
}

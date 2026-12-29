import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var updates = UpdateStore.shared
    @ObservedObject private var wireless = WirelessTransfer.shared
    @ObservedObject private var updatePreferences = SourceUpdatePreferences.shared
    @ObservedObject private var backgroundDownloads = BackgroundDownloads.shared
    @State private var showWireless = false
    @State private var selectingBatch = false
    @State private var selectedBatch = Set<UUID>()
    @State private var batchApps: [LibraryApp] = []
    @State private var showBatch = false
    @State private var urlPrompt = false
    @State private var urlText = ""
    @State private var segment = 0
    @State private var share: LibraryEntry?
    @State private var details: LibraryEntry?
    @State private var deletion: LibraryEntry?
    @State private var setup = false
    @State private var search = ""
    @State private var showUpdates = false
    @State private var installFailure: InstallFailure?

    private func matches(_ name: String, _ id: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search) || id.localizedCaseInsensitiveContains(search)
    }

    private func downloadMatches(_ record: BackgroundDownload, app: LibraryApp) -> Bool {
        guard record.status != .completed, !app.bundleID.isEmpty,
              let bundleID = record.repo?.bundleID, !bundleID.isEmpty,
              bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame else { return false }
        return state.library.filter { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }.count == 1
    }

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        topBar
                        if wireless.enabled { WirelessTransferBanner { showWireless = true } }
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
                            .alert(item: $deletion) { entry in
                                Alert(title: Text(LF("Delete %@?", entry.name)), message: Text(entry.deletionMessage),
                                      primaryButton: .destructive(Text(L("Delete"))) {
                                          switch entry {
                                          case .imported(let app): state.deleteLibrary(app)
                                          case .signed(let app): state.deleteSigned(app)
                                          }
                                      }, secondaryButton: .cancel(Text(L("Cancel"))))
                            }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, 8)
                    .padding(.bottom, 110)
                }
            }
            .navigationBarHidden(true)
            .hideSystemTabBar()
            .sheet(isPresented: $showUpdates) { UpdatesView() }
            .sheet(isPresented: $showBatch) { BatchSigningView(apps: batchApps).environmentObject(state) }
            .fullScreenCover(isPresented: $showWireless) { WirelessTransferView { showWireless = false } }
            .sheet(isPresented: $urlPrompt) {
                DownloadURLSheet(urlText: $urlText) { url in
                    Task { await state.download(url, name: url.lastPathComponent) }
                }.environmentObject(state)
            }
            .sheet(item: $details) { LibraryDetails(entry: $0) }
            .sheet(item: $share) { entry in
                switch entry {
                case .imported(let app): ImportedAppShare(app: app)
                case .signed(let app): ShareSheet(items: [state.ipaURL(app)])
                }
            }
            .sheet(isPresented: $setup) { InstallSetupView().environmentObject(state) }
            .background {
                Color.clear.alert(item: $installFailure) { failure in
                    failure.alert { Task { await install(failure.app) } }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var topBar: some View {
        BrandHeader(compact: true, trailing: AnyView(
            Menu {
                Button { beginImport() } label: { Label(L("Import from Files"), systemImage: "folder") }
                Button { segment = 0; selectedBatch.removeAll(); selectingBatch = true } label: { Label(L("Batch signing"), systemImage: "checklist") }
                Button { urlPrompt = true } label: { Label(L("Download from URL"), systemImage: "link") }
                Button { showWireless = true } label: { Label(L("Wireless transfer"), systemImage: "wifi") }
                    .accessibilityIdentifier("library.wireless")
            } label: { AddPageIcon() }
            .accessibilityLabel(L("Add"))
            .accessibilityIdentifier("library.add")
        ))
    }

    private var certificateStatus: some View {
        Button {
            Haptics.selection()
            state.openCertificates()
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
            if selectingBatch && segment == 0 {
                HStack {
                    Button(L("Cancel")) { selectingBatch = false; selectedBatch.removeAll() }
                    Spacer()
                    Button(LF("Sign selected (%d)", selectedBatch.count)) {
                        batchApps = state.library.filter { selectedBatch.contains($0.id) }
                        selectingBatch = false; showBatch = true
                    }.disabled(selectedBatch.isEmpty)
                }.padding(12).sayoSurface()
            }
            ForEach(backgroundDownloads.records.filter { record in
                record.status != .completed && !(segment == 0 && imported.contains { downloadMatches(record, app: $0) })
            }) { BackgroundDownloadRow(record: $0) }
            ForEach(DownloadPresentation.standalone(state.downloads)) { DownloadCard(task: $0) }
            if segment == 0 && imported.isEmpty && state.downloads.isEmpty && !backgroundDownloads.records.contains(where: { $0.status != .completed }) {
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
                            if selectingBatch {
                                Button {
                                    if selectedBatch.contains(app.id) { selectedBatch.remove(app.id) } else { selectedBatch.insert(app.id) }
                                } label: {
                                    HStack {
                                        Image(systemName: selectedBatch.contains(app.id) ? "checkmark.circle.fill" : "circle")
                                        Text(app.name); Spacer(); Text(app.version).foregroundColor(.secondary)
                                    }.padding(14).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            } else {
                                appRow(.imported(app), showID: counts[app.name] != 1, update: available[app.bundleID.lowercased()])
                            }
                            ForEach(backgroundDownloads.records.filter { downloadMatches($0, app: app) }) { record in
                                BackgroundDownloadRow(record: record, inline: true)
                                    .padding(.leading, 60)
                            }
                            if app.id != imported.last?.id { DividerSoft().padding(.leading, 72) }
                        }
                    } else {
                        ForEach(signed) { app in
                            appRow(.signed(app), showID: counts[app.name] != 1)
                            if app.id != signed.last?.id { DividerSoft().padding(.leading, 72) }
                        }
                    }
                }.background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
        }
    }

    private func appRow(_ entry: LibraryEntry, showID: Bool, update: RepoApp? = nil) -> some View {
        let source = entry.original(in: state.library)
        return HStack(spacing: 0) {
            Menu {
                Button { details = entry } label: { Label(entry.detailsTitle, systemImage: "info.circle") }
                Button { share = entry } label: { Label(L("Share IPA"), systemImage: "square.and.arrow.up") }
                if !entry.bundleID.isEmpty {
                    Button {
                        UIPasteboard.general.string = entry.bundleID
                        Haptics.success()
                        state.show(L("Bundle ID copied"))
                    } label: { Label(L("Copy Bundle ID"), systemImage: "doc.on.doc") }
                }
                Divider()
                switch entry {
                case .imported(let app):
                    if !app.bundleID.isEmpty {
                        Menu(L("Update preferences")) {
                            let preference = updatePreferences.preference(for: app.bundleID)
                            Button(preference.ignored ? L("Resume update checks") : L("Ignore updates")) {
                                var value = preference; value.ignored.toggle()
                                updatePreferences.set(value, for: app.bundleID)
                            }
                            Button(L("Automatic source")) {
                                var value = preference; value.sourceID = nil
                                updatePreferences.set(value, for: app.bundleID)
                            }
                            ForEach(state.sources.filter { source in source.apps.contains { $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame } }) { source in
                                Button {
                                    var value = preference; value.sourceID = source.id
                                    updatePreferences.set(value, for: app.bundleID)
                                } label: {
                                    if preference.sourceID == source.id { Label(source.name, systemImage: "checkmark") }
                                    else { Text(source.name) }
                                }
                            }
                        }
                    }
                    Button { Task { await state.addUnsigned(app) } } label: {
                        Label(L("Install without re-signing"), systemImage: "arrow.down.app")
                    }
                case .signed:
                    if source != nil {
                        Button {
                            guard let original = entry.original(in: state.library) else {
                                state.show(CocoaError(.fileNoSuchFile).localizedDescription)
                                return
                            }
                            state.pendingSign = original
                        } label: { Label(L("Re-sign from original"), systemImage: "signature") }
                    }
                }
                Button(role: .destructive) { deletion = entry } label: { Label(L("Delete"), systemImage: "trash") }
            } label: {
                LibraryRowLabel(entry: entry, source: source, showID: showID, update: update)
                    .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(entry.rowIdentifier)

            // Keep primary actions outside the menu's hit target.
            switch entry {
            case .imported(let app):
                Button {
                    Haptics.light()
                    state.pendingSign = app
                } label: {
                    Text(L("Sign"))
                        .font(SayoType.captionStrong).foregroundColor(Theme.coral)
                        .padding(.horizontal, 14).padding(.vertical, 7).background(Theme.coral.opacity(0.1), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("library.sign." + app.bundleID)
                if let update, !state.downloads.contains(where: { $0.matches(update) }),
                   !backgroundDownloads.records.contains(where: { downloadMatches($0, app: app) }) {
                    SourceDownloadButton(app: update)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.leading, 4)
                }
            case .signed(let app): installButton(app)
            }
        }.padding(.trailing, 12)
    }

    private func installButton(_ app: SignedApp) -> some View {
        let busy = state.installing.contains(app.id)
        return Button {
            if app.container == true {
                do {
                    state.show(LF("%@ starts when you open SayoSign again", app.name))
                    try Container.run(app, ipa: state.ipaURL(app))
                } catch { state.show(error.localizedDescription) }
            } else { Task { await install(app) } }
        } label: {
            if busy { ProgressView() } else { Text(L(app.container == true ? "Run" : "Install")) }
        }
        .buttonStyle(SmallButtonStyle()).disabled(busy)
        .accessibilityIdentifier("library.install." + app.id.uuidString)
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

private struct LibraryRowLabel: View {
    @EnvironmentObject private var state: AppState
    let entry: LibraryEntry
    let source: LibraryApp?
    let showID: Bool
    let update: RepoApp?

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(image: icon, size: 50)
            content
            Spacer(minLength: 0)
        }
    }

    private var icon: UIImage? {
        guard let source else { return nil }
        return state.icon(for: source)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.name).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
            if showID { Text(entry.bundleID).truncationMode(.middle) }
            metadata
        }
        .font(SayoType.micro).foregroundColor(Theme.textSecondary).lineLimit(1)
    }

    @ViewBuilder private var metadata: some View {
        switch entry {
        case .imported(let app): importedMetadata(app)
        case .signed(let app): signedMetadata(app)
        }
    }

    private func importedMetadata(_ app: LibraryApp) -> some View {
        // Resolve strings outside the ViewBuilder to keep the constraint solver
        // from expanding string overloads, Optional.map and SwiftUI at once.
        let updateText = update.map { " → " + $0.version } ?? ""
        let versionText = "v\(app.version)\(updateText) · \(formatSize(app.size))"
        return VStack(alignment: .leading, spacing: 4) {
            Text(versionText).font(SayoType.caption).minimumScaleFactor(0.8)
            if app.encrypted { Text(L("Encrypted")).foregroundColor(Theme.danger) }
            if app.updateSigningReview != nil { Text(L("Update ready · Review signing settings")).foregroundColor(Theme.coral) }
            else if app.updatePendingSigning == true { Text(L("Update pending signing")).foregroundColor(Theme.coral) }
        }
    }

    private func signedMetadata(_ app: SignedApp) -> some View {
        let versionText = "v\(app.version) · \(formatSize(app.size))"
        let certificateText = app.certificateName + " · " + app.signedAt.sayoRelative
        return VStack(alignment: .leading, spacing: 4) {
            Text(versionText).font(SayoType.caption)
            Text(certificateText)
            if app.pendingInstall == true { Text(L("Pending installation")).foregroundColor(Theme.coral) }
            expiryLabel(app)
        }
    }

    @ViewBuilder private func expiryLabel(_ app: SignedApp) -> some View {
        if let expiry = expirationDate(app) {
            let days = Calendar.current.dateComponents([.day], from: Date(), to: expiry).day ?? 0
            if days < 7 || app.viaAppleID == true {
                Text(expiry <= Date() ? L("Expired") : LF("%d days left", days))
                    .foregroundColor(days <= 2 ? Theme.danger : Theme.textSecondary)
            }
        }
    }

    private func expirationDate(_ app: SignedApp) -> Date? {
        if let expiry = app.validUntil { return expiry }
        guard app.viaAppleID == true else { return nil }
        return app.signedAt.addingTimeInterval(7 * 86400)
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

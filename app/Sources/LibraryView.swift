import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var state: AppState
    @State private var urlPrompt = false
    @State private var urlText = ""
    @State private var segment = 0
    @State private var share: URL?
    @State private var setup = false
    @State private var search = ""
    @State private var showUpdates = false
    @ObservedObject private var updates = UpdateStore.shared

    var filteredLibrary: [LibraryApp] {
        search.isEmpty ? state.library : state.library.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.bundleID.localizedCaseInsensitiveContains(search)
        }
    }

    var filteredSigned: [SignedApp] {
        search.isEmpty ? state.signed : state.signed.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.bundleID.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 18) {
                        topBar
                        certificateHero
                        if updates.hasUpdate, let latest = updates.latestVersion {
                            updateBanner(latest)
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
                }
                .environmentObject(state)
            }
            .sheet(item: Binding(get: { share.map { ShareItem(url: $0) } }, set: { share = $0?.url })) { item in
                ShareSheet(items: [item.url])
            }
            .sheet(isPresented: $setup) {
                InstallSetupView().environmentObject(state)
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Header

    private var topBar: some View {
        BrandHeader(compact: true, trailing: AnyView(
            Menu {
                Button { beginImport() } label: { Label(L("Import from Files"), systemImage: "folder") }
                Button { urlPrompt = true } label: { Label(L("Download from URL"), systemImage: "link") }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(Theme.surface)
                            .overlay(Circle().stroke(Theme.border, lineWidth: 0.7))
                    )
            }
            .accessibilityLabel(L("Add"))
            .accessibilityIdentifier("library.add")
        ))
    }

    // MARK: - Certificate hero

    @ViewBuilder
    private var certificateHero: some View {
        if let c = state.selectedCertificate {
            let team = c.profile.teamName.isEmpty ? c.details.organization : c.profile.teamName
            let showTeam = !team.trimmingCharacters(in: .whitespaces).isEmpty
                && team.caseInsensitiveCompare(c.nickname) != .orderedSame

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Active certificate").uppercased())
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .tracking(1.3)
                            .foregroundColor(.white.opacity(0.58))
                        Text(c.nickname)
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if showTeam {
                            Text(team)
                                .font(SayoType.caption)
                                .foregroundColor(.white.opacity(0.58))
                                .lineLimit(1)
                        }
                        HStack(spacing: 7) {
                            Circle()
                                .fill(statusColor(c))
                                .frame(width: 7, height: 7)
                                .shadow(color: statusColor(c).opacity(0.85), radius: 4)
                            Text(statusText(c))
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .foregroundColor(.white.opacity(0.92))
                            Pill(text: c.profile.isWildcard ? L("Wildcard") : L("Explicit ID"),
                                 color: .white.opacity(0.86))
                                .opacity(0.92)
                        }
                        .padding(.top, 3)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 4) {
                        Button {
                            Haptics.selection()
                            state.tab = 1
                        } label: {
                            Text(L("Change"))
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundColor(.white.opacity(0.92))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.13)))
                                .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Change certificate"))

                        VStack(alignment: .trailing, spacing: 0) {
                            Text("\(c.daysLeft)")
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.white)
                            Text(L("days"))
                                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                .foregroundColor(.white.opacity(0.55))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(LF("%d days left", c.daysLeft))
                    }
                }

                VStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.13))
                            Capsule()
                                .fill(LinearGradient(colors: [Color.white.opacity(0.95), Theme.peach.opacity(0.9)],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(4, geo.size.width * validity(c)))
                        }
                    }
                    .frame(height: 4)

                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(c.ocspChecked == nil ? L("Checking…") : L("Verified with Apple"))
                                .lineLimit(1)
                        }
                        .foregroundColor(.white.opacity(0.52))
                        Spacer(minLength: 8)
                        Text(LF("Expires %@", certificateExpiry(c.expires)))
                            .foregroundColor(.white.opacity(0.62))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(certificateBackground)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .stroke(
                        LinearGradient(colors: [Color.white.opacity(0.26),
                                                Theme.coral.opacity(0.24),
                                                Color.white.opacity(0.05)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.9
                    )
            )
            .shadow(color: Theme.coral.opacity(0.18), radius: 20, y: 12)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .onTapGesture {
                Haptics.light()
                state.tab = 1
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: L("Manage")) { state.tab = 1 }
        } else {
            Button {
                Haptics.light()
                state.tab = 1
            } label: {
                HStack(spacing: 12) {
                    IconBadge(symbol: "key.fill", tint: Theme.coral, size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Add a certificate"))
                            .font(SayoType.bodyStrong)
                            .foregroundColor(Theme.textPrimary)
                        Text(L("Import a .p12 with its profile, or sign in with a free Apple ID."))
                            .font(SayoType.caption)
                            .foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(SayoType.captionStrong)
                        .foregroundColor(Theme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(L("Add certificate"))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .stroke(Theme.coral.opacity(0.16), lineWidth: 0.8)
                    )
                    .shadow(color: Theme.coral.opacity(0.07), radius: 20, y: 10)
            )
        }
    }

    private func updateBanner(_ version: String) -> some View {
        Button {
            Haptics.light()
            showUpdates = true
        } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: "arrow.down.circle.fill", tint: Theme.coral, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Update available"))
                        .font(SayoType.bodyStrong)
                        .foregroundColor(Theme.textPrimary)
                    Text(LF("Version %@ is available", version))
                        .font(SayoType.micro)
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Theme.coral)
                    .flipsForRightToLeftLayoutDirection(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .fill(Theme.coral.opacity(0.09))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .stroke(
                                LinearGradient(colors: [Color.white.opacity(0.22),
                                                        Theme.coral.opacity(0.26),
                                                        Theme.lilac.opacity(0.18)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 0.9
                            )
                    )
                    .shadow(color: Theme.coral.opacity(0.10), radius: 16, y: 7)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library.update")
    }

    // MARK: - Library

    private var librarySection: some View {
        let imported = filteredLibrary
        let signed = filteredSigned
        let updates = state.libraryUpdates
        return VStack(spacing: 12) {
            Text(L("Library"))
                .font(SayoType.display)
                .foregroundColor(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            SayoSegmentedControl(selection: $segment, items: [
                (L("Imported"), imported.count),
                (L("Signed apps"), signed.count)
            ])
            SearchField(text: $search, placeholder: L("Search apps"))

            ForEach(state.downloads) { d in
                DownloadCard(task: d)
            }

            if segment == 0 {
                if imported.isEmpty && state.downloads.isEmpty {
                    EmptyLibraryView(searching: !search.isEmpty) {
                        beginImport()
                    } secondary: {
                        state.tab = 2
                    }
                } else if imported.isEmpty {
                    EmptyState(title: L("Nothing found"), subtitle: L("Try another search."), symbol: "magnifyingglass")
                }
                ForEach(imported) { app in
                    LibraryRow(app: app, update: updates[app.bundleID.lowercased()])
                        .contextMenu {
                            Button { state.pendingSign = app } label: { Label(L("Sign"), systemImage: "signature") }
                            Button { Task { await state.addUnsigned(app) } } label: {
                                Label(L("Install without re-signing"), systemImage: "arrow.down.app")
                            }
                            Button(role: .destructive) { state.deleteLibrary(app) } label: { Label(L("Delete"), systemImage: "trash") }
                        }
                }
            } else {
                if signed.isEmpty {
                    if search.isEmpty {
                        EmptySignedView(hasLibrary: !state.library.isEmpty) {
                            if let first = state.library.first { state.pendingSign = first } else { beginImport() }
                        }
                    } else {
                        EmptyState(title: L("Nothing found"), subtitle: L("Try another search."), symbol: "magnifyingglass")
                    }
                }
                ForEach(signed) { app in
                    SignedRow(app: app, share: $share, setup: $setup)
                        .contextMenu {
                            Button { share = state.ipaURL(app) } label: { Label(L("Share IPA"), systemImage: "square.and.arrow.up") }
                            Button(role: .destructive) { state.deleteSigned(app) } label: { Label(L("Delete"), systemImage: "trash") }
                        }
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Helpers

    /// Uses the same UIDocumentPicker bridge as certificate/tweak import. It copies the
    /// selected file into the app sandbox before calling the existing IPA pipeline, which
    /// fixes the SwiftUI .fileImporter path that could dismiss without delivering a URL.
    private func beginImport() {
        let types: [UTType] = [.ipa, .tipa, .zip, .data]
        FilePicker.shared.pick(types, multiple: true) { urls in
            guard !urls.isEmpty else { return }
            Task {
                for url in urls {
                    await state.importIPA(url)
                }
            }
        }
    }

    private var certificateBackground: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(LinearGradient(colors: [
                        Color(red: 0.21, green: 0.02, blue: 0.15),
                        Color(red: 0.47, green: 0.04, blue: 0.31),
                        Color(red: 0.37, green: 0.05, blue: 0.42)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                RadialGradient(colors: [Theme.coral.opacity(0.32), .clear],
                               center: .topTrailing, startRadius: 4, endRadius: geo.size.height * 1.35)
                Circle()
                    .stroke(Color.white.opacity(0.065), lineWidth: 1)
                    .frame(width: geo.size.height * 1.35)
                    .position(x: geo.size.width - geo.size.height * 0.10,
                              y: geo.size.height * 0.52)
                Circle()
                    .stroke(Color.white.opacity(0.045), lineWidth: 1)
                    .frame(width: geo.size.height * 1.0)
                    .position(x: geo.size.width - geo.size.height * 0.02,
                              y: geo.size.height * 0.52)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: geo.size.height * 0.70, weight: .thin))
                    .foregroundColor(.white.opacity(0.035))
                    .position(x: geo.size.width - geo.size.height * 0.14,
                              y: geo.size.height * 0.55)
                LinearGradient(colors: [Color.white.opacity(0.12), .clear],
                               startPoint: .topLeading, endPoint: .center)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .allowsHitTesting(false)
    }

    func statusColor(_ cert: StoredCertificate) -> Color {
        if cert.isExpired { return Color.white.opacity(0.55) }
        switch cert.ocsp {
        case .good: return Color(red: 0.45, green: 0.91, blue: 0.68)
        case .revoked: return Color(red: 1, green: 0.45, blue: 0.50)
        default: return Color(red: 1, green: 0.78, blue: 0.44)
        }
    }

    func statusText(_ cert: StoredCertificate) -> String {
        if cert.isExpired { return L("Expired") }
        switch cert.ocsp {
        case .good: return L("Signed")
        case .revoked: return L("Revoked")
        case .unknown: return L("Unknown")
        case .unchecked: return L("Checking…")
        }
    }

    func validity(_ cert: StoredCertificate) -> CGFloat {
        let total = cert.expires.timeIntervalSince(cert.details.notBefore)
        guard total > 0 else { return 0 }
        return CGFloat(max(0.02, min(1, cert.expires.timeIntervalSinceNow / total)))
    }

    /// A month-name date in the app's language. Using the system locale made
    /// numeric dates reverse under RTL and produced strings like "112027/08/".
    func certificateExpiry(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = LocalizationManager.shared.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

// MARK: - Supporting views

struct ShareItem: Identifiable {
    var id: String { url.path }
    let url: URL
}

struct StatusDot: View {
    let status: OCSPStatus
    let expired: Bool

    var color: Color {
        if expired { return Theme.textTertiary }
        switch status {
        case .good: return Theme.success
        case .revoked: return Theme.danger
        default: return Theme.warning
        }
    }

    var text: String {
        if expired { return L("Expired") }
        switch status {
        case .good: return L("Signed")
        case .revoked: return L("Revoked")
        case .unknown: return L("Unknown")
        case .unchecked: return L("Checking…")
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.55), radius: 3)
            Text(text)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundColor(color)
        }
        .accessibilityElement(children: .combine)
    }
}

struct LibraryRow: View {
    @EnvironmentObject var state: AppState
    let app: LibraryApp
    let update: RepoApp?

    var body: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.light()
                state.pendingSign = app
            } label: {
                HStack(spacing: 10) {
                    AppIconView(image: state.icon(for: app), size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name)
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)
                        Text(app.bundleID)
                            .font(SayoType.micro)
                            .foregroundColor(Theme.textTertiary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Pill(text: "v" + app.version + (update.map { " → " + $0.version } ?? ""))
                            Pill(text: formatSize(app.size), color: Theme.textSecondary)
                            if app.encrypted { Pill(text: L("Encrypted"), color: Theme.danger) }
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(spacing: 5) {
                        ZStack {
                            Circle().fill(Theme.coral.opacity(0.11)).frame(width: 36, height: 36)
                            Image(systemName: "signature")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Theme.coral)
                        }
                        Text(L("Sign"))
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundColor(Theme.coral)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(Text("\(app.name), \(L("Sign"))"))
            .accessibilityIdentifier("library.row." + app.bundleID)
            if let update, !state.downloads.contains(where: { $0.matches(update) }) {
                SourceDownloadButton(app: update).frame(maxWidth: 82)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(Theme.border, lineWidth: 0.7)
                )
                .shadow(color: Color.black.opacity(0.035), radius: 12, y: 5)
        )
    }
}

struct SignedRow: View {
    @EnvironmentObject var state: AppState
    let app: SignedApp
    @Binding var share: URL?
    @Binding var setup: Bool
    @State private var installing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 13) {
                AppIconView(image: app.libraryID.flatMap { id in state.library.first { $0.id == id } }.flatMap { state.icon(for: $0) }, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name)
                        .font(.system(.headline, design: .rounded).weight(.semibold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(app.certificateName)
                        .font(SayoType.micro)
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Pill(text: "v" + app.version)
                        if !app.tweaks.isEmpty { Pill(text: LF("%d tweaks", app.tweaks.count), color: Theme.lilac) }
                        if app.container == true { Pill(text: L("Inside SayoSign"), color: Theme.mint) }
                        if app.viaAppleID == true { Pill(text: expiryText, color: expiryColor) }
                    }
                }
                Spacer(minLength: 4)
            }

            DividerSoft()

            HStack(spacing: 8) {
                Text(L("Signed"))
                    .font(SayoType.micro)
                    .foregroundColor(Theme.textTertiary)
                Text(app.signedAt.sayoRelative)
                    .font(SayoType.micro)
                    .foregroundColor(Theme.textSecondary)
                Spacer()
                Button { share = state.ipaURL(app) } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.textSecondary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.surfaceInset.opacity(0.8)))
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(L("Share IPA"))

                if app.container == true {
                    Button { runInside() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
                            Text(L("Run"))
                        }
                    }
                    .buttonStyle(SmallButtonStyle())
                } else {
                    Button { Task { await install() } } label: {
                        HStack(spacing: 5) {
                            if installing {
                                ProgressView().tint(.white).scaleEffect(0.65)
                            } else {
                                Image(systemName: "arrow.down.app.fill").font(.system(size: 11, weight: .semibold))
                            }
                            Text(L("Install"))
                        }
                    }
                    .buttonStyle(SmallButtonStyle())
                    .disabled(installing)
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(Theme.border, lineWidth: 0.7)
                )
                .shadow(color: Color.black.opacity(0.035), radius: 12, y: 5)
        )
    }

    var expiryText: String {
        let days = Calendar.current.dateComponents([.day], from: Date(), to: app.signedAt.addingTimeInterval(7 * 24 * 3600)).day ?? 0
        return days <= 0 ? L("Expired") : LF("%d days left", days)
    }

    var expiryColor: Color {
        let days = Calendar.current.dateComponents([.day], from: Date(), to: app.signedAt.addingTimeInterval(7 * 24 * 3600)).day ?? 0
        return days <= 2 ? Theme.danger : (days <= 4 ? Theme.warning : Theme.success)
    }

    func runInside() {
        do {
            state.show(LF("%@ starts when you open SayoSign again", app.name))
            try Container.run(app, ipa: state.ipaURL(app))
        } catch {
            state.show(error.localizedDescription)
        }
    }

    func install() async {
        installing = true
        defer { installing = false }
        do {
            if try await Installer.install(app, state: state) {
                state.show(LF("%@ is installed", app.name))
                Haptics.success()
            } else {
                state.show(L("Confirm the install prompt, keep SayoSign open until the icon finishes"))
            }
        } catch is InstallNeedsSetup {
            setup = true
        } catch {
            state.show(error.localizedDescription)
            Haptics.error()
        }
    }
}

struct DownloadCard: View {
    let task: DownloadTask
    var body: some View {
        HStack(spacing: 12) {
            if task.determinate {
                ProgressRing(progress: task.progress, lineWidth: 3, size: 36)
            } else {
                ProgressView().frame(width: 36, height: 36).tint(Theme.coral)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(task.name)
                    .font(SayoType.bodyStrong)
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(task.status)
                    if !task.importing {
                        Text("·")
                        Text(task.byteCount).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(SayoType.micro)
                .foregroundColor(Theme.textTertiary)
            }
            Spacer()
            if task.determinate {
                Text(task.percentage).monospacedDigit()
                    .font(SayoType.numberSmall)
                    .foregroundColor(Theme.coral)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
        )
    }
}

struct EmptyLibraryView: View {
    let searching: Bool
    let action: () -> Void
    let secondary: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Theme.coral.opacity(0.07)).frame(width: 104, height: 104)
                Circle().stroke(Theme.coral.opacity(0.10), lineWidth: 1).frame(width: 78, height: 78)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Theme.gradient)
            }
            VStack(spacing: 6) {
                Text(searching ? L("Nothing found") : L("No apps yet"))
                    .font(SayoType.title3)
                    .foregroundColor(Theme.textPrimary)
                Text(searching ? L("Try another search.") : L("Start your library with an IPA from Files, a download link, or a repository."))
                    .font(SayoType.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 9) {
                Button(action: action) { Text(L("Import from Files")) }
                    .buttonStyle(SmallButtonStyle())
                Button(action: secondary) { Text(L("Browse sources")) }
                    .buttonStyle(SmallButtonStyle(filled: false))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface.opacity(0.6))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5])).foregroundColor(Theme.border))
        )
    }
}

struct EmptySignedView: View {
    let hasLibrary: Bool
    let action: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Theme.success.opacity(0.08)).frame(width: 104, height: 104)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundColor(Theme.success.opacity(0.8))
            }
            VStack(spacing: 6) {
                Text(L("Nothing signed yet"))
                    .font(SayoType.title3)
                    .foregroundColor(Theme.textPrimary)
                Text(L("Signed apps appear here, ready to install or share."))
                    .font(SayoType.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Button(action: action) {
                Text(hasLibrary ? L("Sign your first app") : L("Import from Files"))
            }
            .buttonStyle(SmallButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface.opacity(0.6))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5])).foregroundColor(Theme.border))
        )
    }
}

struct DownloadURLSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @Binding var urlText: String
    let onDownload: (URL) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        IconBadge(symbol: "link", tint: Theme.lilac, size: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Download from URL"))
                                .font(SayoType.title)
                                .foregroundColor(Theme.textPrimary)
                            Text(L("Paste a direct link to an .ipa file."))
                                .font(SayoType.caption)
                                .foregroundColor(Theme.textSecondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("URL")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .tracking(0.9)
                            .foregroundColor(Theme.textTertiary)
                        TextField("https://…/app.ipa", text: $urlText)
                            .font(SayoType.body)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                            .focused($focused)
                            .padding(13)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                    .fill(Theme.surfaceInset.opacity(0.75))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
                            )
                    }
                    Button {
                        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let u = URL(string: trimmed), u.scheme != nil {
                            Haptics.medium()
                            onDownload(u)
                            urlText = ""
                            dismiss()
                        } else {
                            state.show(L("Invalid URL"))
                            Haptics.error()
                        }
                    } label: {
                        Label(L("Download"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(urlText.trimmingCharacters(in: .whitespaces).isEmpty ? 0.55 : 1)
                    .animation(.easeInOut(duration: 0.2), value: urlText.isEmpty)
                    Spacer()
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
        .navigationViewStyle(.stack)
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct SignView: View {
    @Environment(\.sayoAccent) private var accent
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let app: LibraryApp

    @State private var name = ""
    @State private var bundleID = ""
    @State private var keepOwnID = true
    @State private var version = ""
    @State private var minIOS = ""
    @State private var iconURL: URL?
    @State private var iconImage: UIImage?
    @State private var tweaks: [URL] = []
    @State private var entitlements: URL?
    @State private var appGroups = AppGroupsModel(authorized: [])
    @State private var appGroupsManaged = false
    @State private var newAppGroup = ""
    @State private var appGroupIssue: AppGroupAddIssue?
    @State private var extensionMode = AppExtensionMode.automatic
    @State private var extensionProfiles: [String: String] = [:]
    @State private var removeWatch = true
    @State private var removeSchemes = false
    @State private var fileSharing = false
    @State private var inside = false
    @State private var certID: UUID?
    @State private var progress: Double = 0
    @State private var stage = ""
    @State private var signing = false
    @State private var done: SignedApp?
    @State private var error: String?
    @State private var signingError: String?
    @State private var shareItem: ShareItem?
    @State private var setup = false

    @ObservedObject private var store = SigningStore.shared
    @State private var packing = SigningConfiguration()
    @State private var savedPlugins: [URL] = []
    @State private var pendingConfig: SigningConfiguration?
    @State private var pendingHistory = false
    @State private var initialized = false
    @State private var presets = false
    @State private var installing = false
    @State private var advanced = false
    @State private var reset: String?
    @State private var notice: String?

    enum PickKind: Identifiable {
        case icon, tweak, entitlements
        var id: Int { hashValue }
    }

    var cert: StoredCertificate? {
        if let id = certID { return state.certificates.first { $0.id == id } }
        return state.selectedCertificate
    }

    var explicitBundle: String? {
        guard let c = cert, !c.fromAppleID, !c.profile.isWildcard else { return nil }
        return c.profile.bundleID
    }

    var forcedBundle: String? { keepOwnID ? nil : explicitBundle }

    private var requestedBundle: String {
        let requested = forcedBundle ?? bundleID.trimmingCharacters(in: .whitespaces)
        return requested.isEmpty && keepOwnID && explicitBundle != nil ? app.bundleID : requested
    }

    var stageIndex: Int {
        switch stage {
        case "copy": return 0
        case "prepare": return 1
        case "inject": return 2
        case "sign": return 3
        case "zip": return 4
        default: return 0
        }
    }

    let steps = ["copy", "prepare", "inject", "sign", "zip"]

    private var showSigningExperience: Bool {
        signing || done != nil || signingError != nil
    }

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        topBar
                        appSummary

                        if let s = done {
                            successView(s)
                        } else {
                            certificateSection
                            configurationPanel
                            DisclosureGroup(L("Basic information")) { detailsSection }
                            packagingPanel
                            DisclosureGroup(L("Advanced settings"), isExpanded: $advanced) {
                                VStack(spacing: 16) {
                                    appGroupsSection
                                    tweaksSection
                                    ExtensionSigningView(app: app, certificate: cert, requested: requestedBundle,
                                                         mode: $extensionMode, selected: $extensionProfiles, notice: $notice)
                                    optionsSection
                                }
                            }
                            if signing { progressSection }
                            if let e = error {
                                BannerView(kind: .error, text: e)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, 8)
                    .padding(.bottom, 130)
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: done?.id)

                if showSigningExperience {
                    SigningProgressView(
                        progress: progress,
                        stage: stage,
                        done: done,
                        error: signingError,
                        isContainer: done?.container == true,
                        onRetry: {
                            Haptics.medium()
                            Task { await sign() }
                        },
                        onInstall: {
                            if let signed = done {
                                if signed.container == true {
                                    do { try Container.run(signed, ipa: state.ipaURL(signed)) }
                                    catch { self.error = error.localizedDescription; state.show(error.localizedDescription) }
                                } else {
                                    Task { await install(signed) }
                                }
                            }
                        },
                        onShare: {
                            if let signed = done { shareItem = ShareItem(url: state.ipaURL(signed)) }
                        },
                        onClose: {
                            if !signing { dismiss() }
                        }
                    )
                    .transition(.opacity)
                    .zIndex(30)
                }
            }
            .navigationBarHidden(true)
            .safeAreaInset(edge: .bottom) {
                if !showSigningExperience { bottomBar }
            }
            .sheet(isPresented: $setup) { InstallSetupView().environmentObject(state) }
            .sheet(item: $shareItem) { item in ShareSheet(items: [item.url]) }
            .sheet(isPresented: $presets, onDismiss: {
                if let config = pendingConfig {
                    pendingConfig = nil
                    apply(config, history: pendingHistory)
                }
            }) {
                SigningPresetsView(current: snapshot, defaults: defaults, originalID: app.bundleID) { config, history in
                    pendingHistory = history
                    pendingConfig = config
                    presets = false
                }
            }
            .onAppear { initialize() }
            .alert(L("Signing settings"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button(L("OK")) { notice = nil }
            } message: { Text(notice ?? "") }
            .confirmationDialog(L("Reset this draft only?"), isPresented: Binding(get: { reset != nil }, set: { if !$0 { reset = nil } }), titleVisibility: .visible, presenting: reset) { choice in
                Button(L(choice), role: .destructive) { resetDraft(choice) }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(signing)
    }

    // MARK: - Top

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.light()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.surface).overlay(Circle().stroke(Theme.border, lineWidth: 0.7)))
            }
            .disabled(signing)
            .accessibilityLabel(L("Close"))
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Sign"))
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundColor(Theme.textPrimary)
                Text(signing ? L("Signing…") : (done == nil ? L("Review and sign") : L("Done")))
                    .font(SayoType.micro)
                    .foregroundColor(signing ? Theme.coral : Theme.textTertiary)
            }
            Spacer()
            if signing {
                ProgressRing(progress: progress, lineWidth: 4, size: 38)
            } else {
                Menu {
                    ForEach(["Reset basic information", "Reset selected plugins", "Reset all settings"], id: \.self) { item in
                        Button(L(item)) { reset = item }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.title2) }
            }
        }
    }

    private var appSummary: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 14) {
                Button { pick(.icon) } label: {
                    ZStack(alignment: .bottomTrailing) {
                        AppIconView(image: iconImage ?? state.icon(for: app), size: 68)
                        Image(systemName: "pencil")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(accent.onFill)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(accent.fill))
                            .overlay(Circle().stroke(Theme.surface, lineWidth: 1.6))
                            .offset(x: 4, y: 4)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Change icon"))

                VStack(alignment: .leading, spacing: 4) {
                    Text(name.isEmpty ? app.name : name)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(2)
                    Text(forcedBundle ?? (bundleID.isEmpty ? app.bundleID : bundleID))
                        .font(SayoType.micro)
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Pill(text: "v" + (version.isEmpty ? app.version : version))
                        Pill(text: formatSize(app.size), color: Theme.textSecondary)
                        if app.encrypted { Pill(text: L("Encrypted"), color: Theme.danger) }
                    }
                }
                Spacer(minLength: 0)
            }
            if app.encrypted {
                DividerSoft()
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.danger)
                    Text(L("This IPA is encrypted and will not run. Use a decrypted IPA."))
                        .font(SayoType.caption)
                        .foregroundColor(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
                .shadow(color: Color.black.opacity(0.035), radius: 14, y: 6)
        )
    }

    // MARK: - Certificate

    private var certificateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("Certificate"))
            if state.certificates.isEmpty {
                Button {
                    Haptics.light()
                    dismiss()
                    state.tab = 1
                } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "key.fill", tint: Theme.coral, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Add a certificate first"))
                                .font(SayoType.bodyStrong)
                                .foregroundColor(Theme.textPrimary)
                            Text(L("Import a .p12 or sign in with Apple ID"))
                                .font(SayoType.micro)
                                .foregroundColor(Theme.textTertiary)
                        }
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Theme.coral)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                            .fill(Theme.surface)
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous).stroke(Theme.coral.opacity(0.22), lineWidth: 0.8))
                    )
                }
                .buttonStyle(PressableStyle())
            } else {
                VStack(spacing: 10) {
                    Menu {
                        ForEach(state.certificates) { c in
                            Button {
                                certID = c.id
                                reloadAppGroups()
                                Haptics.selection()
                            } label: {
                                Label(c.nickname, systemImage: c.id == cert?.id ? "checkmark" : "circle")
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Theme.inkGradient)
                                    .frame(width: 42, height: 42)
                                Image(systemName: cert?.fromAppleID == true ? "applelogo" : "seal.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cert?.nickname ?? L("Choose a certificate"))
                                    .font(SayoType.bodyStrong)
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(cert?.profile.teamName ?? "")
                                    .font(SayoType.micro)
                                    .foregroundColor(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if state.certificates.count > 1 {
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(Theme.textTertiary)
                            }
                        }
                        .padding(13)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                                .fill(Theme.surface)
                                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
                        )
                    }
                    .accessibilityLabel(L("Change certificate"))
                    if let c = cert {
                        HStack(spacing: 8) {
                            StatusDot(status: c.ocsp, expired: c.isExpired)
                            Pill(text: LF("%d days left", c.daysLeft), color: c.daysLeft < 14 ? Theme.warning : Theme.success)
                            Spacer()
                            Text(c.profile.isWildcard ? L("Wildcard profile") : c.profile.bundleID)
                                .font(SayoType.micro)
                                .foregroundColor(Theme.textTertiary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 3)
                    }
                }
            }
        }
    }

    // MARK: - App details

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("App"), subtitle: explicitBundle.map { fb in
                keepOwnID
                    ? LF("This profile only allows %@.", fb)
                    : LF("The bundle ID will be replaced with %@.", fb)
                        + (fb.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") == .orderedSame
                           ? "\n\n⚠️ " + L("SayoSign itself has this bundle ID. An app signed with this certificate cannot be installed while SayoSign uses the same ID.")
                           : "")
            })
            VStack(spacing: 0) {
                if explicitBundle != nil {
                    ToggleRow(title: L("Keep the app's own bundle ID"),
                              symbol: "number.square.fill",
                              isOn: $keepOwnID)
                    DividerSoft()
                }
                SayoLabeledField(title: L("Name"), text: $name, placeholder: app.name)
                DividerSoft()
                SayoLabeledField(title: L("Bundle ID"), text: $bundleID, placeholder: forcedBundle ?? app.bundleID, mono: true)
                    .disabled(forcedBundle != nil)
                    .opacity(forcedBundle != nil ? 0.55 : 1)
                DividerSoft()
                SayoLabeledField(title: L("Version"), text: $version, placeholder: app.version)
                DividerSoft()
                SayoLabeledField(title: L("Build number"), text: $packing.build, placeholder: app.build)
                DividerSoft()
                SayoLabeledField(title: L("Minimum iOS"), text: $minIOS, placeholder: app.minOS)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
            )
        }
    }

    // MARK: - App Groups

    private func reloadAppGroups() {
        appGroupIssue = nil
        newAppGroup = ""
        guard let c = cert else {
            appGroups = AppGroupsModel(authorized: [])
            appGroupsManaged = false
            return
        }
        let authorized = state.authorizedAppGroups(for: c)
        appGroups = AppGroupsModel(authorized: authorized)
        // If the profile has groups, the editor explicitly manages the final
        // list even when every detected row is later removed.
        appGroupsManaged = !authorized.isEmpty
    }

    private func addAppGroup() {
        let issue = appGroups.add(newAppGroup)
        if issue != .invalidFormat && issue != .duplicate {
            appGroupsManaged = true
        }
        appGroupIssue = issue
        if issue == nil {
            newAppGroup = ""
            Haptics.success()
        } else {
            newAppGroup = ""
            Haptics.error()
        }
    }

    private var appGroupsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("App Groups"),
                         subtitle: L("Shared containers authorized by the selected provisioning profile."))
            VStack(spacing: 10) {
                if cert == nil {
                    Text(L("Select a certificate to manage App Groups."))
                        .font(SayoType.caption)
                        .foregroundColor(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if cert?.fromAppleID == true {
                    Text(L("Apple ID profiles are created during signing. App Groups are validated automatically."))
                        .font(SayoType.caption)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if appGroups.entries.isEmpty {
                        Text(appGroupsManaged ? L("No App Groups selected.") : L("No App Groups in this profile."))
                            .font(SayoType.caption)
                            .foregroundColor(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(appGroups.entries) { entry in
                                HStack(spacing: 9) {
                                    Button {
                                        Haptics.selection()
                                        appGroups.toggle(entry.identifier)
                                        appGroupIssue = nil
                                    } label: {
                                        HStack(spacing: 9) {
                                            Image(systemName: entry.authorized
                                                  ? (entry.selected ? "checkmark.circle.fill" : "circle")
                                                  : "exclamationmark.triangle.fill")
                                                .font(.system(size: 17, weight: .semibold))
                                                .foregroundColor(entry.authorized
                                                                 ? (entry.selected ? Theme.success : Theme.textTertiary)
                                                                 : Theme.danger)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(entry.identifier)
                                                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                                                    .foregroundColor(Theme.textPrimary)
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.72)
                                                Text(entry.authorized ? L("Authorized by profile") : L("Not authorized"))
                                                    .font(SayoType.micro)
                                                    .foregroundColor(entry.authorized ? Theme.textTertiary : Theme.danger)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!entry.authorized)
                                    .accessibilityIdentifier("sign.appgroups.row.\(entry.identifier)")

                                    Button {
                                        Haptics.light()
                                        appGroups.remove(entry.identifier)
                                        appGroupIssue = nil
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(Theme.textTertiary)
                                            .frame(width: 30, height: 30)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(L("Remove"))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                        .fill(Theme.surfaceInset.opacity(0.72))
                                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                            .stroke(entry.authorized ? Theme.border.opacity(0.7) : Theme.danger.opacity(0.35),
                                                    lineWidth: 0.7))
                                )
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Theme.coral)
                        TextField("group.com.example.shared", text: $newAppGroup)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(Theme.textPrimary)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .submitLabel(.done)
                            .onSubmit { addAppGroup() }
                            .accessibilityIdentifier("sign.appgroups.field")
                        Button { addAppGroup() } label: {
                            Text(L("Add"))
                        }
                        .buttonStyle(SmallButtonStyle(filled: false))
                        .disabled(newAppGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("sign.appgroups.add")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                            .fill(Theme.surfaceFloat)
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                .stroke(Theme.border, lineWidth: 0.7))
                    )

                    if let issue = appGroupIssue {
                        Text(issue.message)
                            .font(SayoType.micro)
                            .foregroundColor(issue == .unauthorized ? Theme.danger : Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if appGroups.hasUnauthorized {
                        Text(L("Remove unauthorized App Groups before signing."))
                            .font(SayoType.micro)
                            .foregroundColor(Theme.danger)
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(Theme.border, lineWidth: 0.7))
            )
        }
    }

    // MARK: - Tweaks

    private var tweaksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("Tweaks"),
                         subtitle: L("Supports .dylib, .deb and .framework. Substrate, ElleKit and libhooker tweaks are wired to SayoHook automatically."))
            VStack(spacing: 0) {
                ForEach(tweaks, id: \.self) { t in
                    HStack(spacing: 11) {
                        IconBadge(symbol: t.pathExtension == "deb" ? "shippingbox.fill" : "puzzlepiece.extension.fill",
                                  tint: Theme.lilac, size: 32)
                        Text(t.lastPathComponent)
                            .font(SayoType.captionStrong)
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            Haptics.light()
                            tweaks.removeAll { $0 == t }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(Theme.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Remove"))
                    }
                    .padding(.vertical, 8)
                    DividerSoft()
                }
                if !savedPlugins.isEmpty {
                    Menu {
                        ForEach(savedPlugins, id: \.self) { u in
                            Button(pluginLabel(u)) { selectPlugin(u) }
                        }
                    } label: {
                        HStack(spacing: 11) {
                            IconBadge(symbol: "tray.full.fill", tint: Theme.coral, size: 32)
                            Text(L("Add saved tweak"))
                                .font(SayoType.bodyStrong)
                                .foregroundColor(Theme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Theme.textTertiary)
                        }
                        .padding(.vertical, 9)
                    }
                    DividerSoft()
                }
                Button { pick(.tweak) } label: {
                    HStack(spacing: 11) {
                        IconBadge(symbol: "plus", tint: Theme.coral, size: 32)
                        Text(L("Add tweak from Files"))
                            .font(SayoType.bodyStrong)
                            .foregroundColor(Theme.textPrimary)
                        Spacer()
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(Theme.coral)
                    }
                    .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
            )
        }
    }

    // MARK: - Options

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("Options"))
            VStack(spacing: 0) {
                ToggleRow(title: L("Remove Apple Watch app"), symbol: "applewatch", isOn: $removeWatch)
                DividerSoft()
                ToggleRow(title: L("Remove URL schemes"), symbol: "link", isOn: $removeSchemes)
                DividerSoft()
                ToggleRow(title: L("Enable file sharing"), symbol: "folder.fill", isOn: $fileSharing)
                DividerSoft()
                ToggleRow(title: L("Run inside SayoSign (experimental)"),
                          subtitle: L("Like LiveContainer: not installed in iOS, no app limit. Use the same certificate SayoSign itself is signed with."),
                          symbol: "play.square.stack.fill",
                          isOn: $inside)
                DividerSoft()
                Button { pick(.entitlements) } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "list.bullet.rectangle.portrait.fill", tint: Theme.gold, size: 32)
                        Text(L("Extra entitlements"))
                            .font(SayoType.bodyStrong)
                            .foregroundColor(Theme.textPrimary)
                        Spacer()
                        Text(entitlements?.lastPathComponent ?? L("None"))
                            .font(SayoType.micro)
                            .foregroundColor(Theme.textTertiary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Theme.textTertiary)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
            )
        }
    }

    // MARK: - Progress

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ProgressRing(progress: progress, lineWidth: 6, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Signing…"))
                        .font(SayoType.title3)
                        .foregroundColor(Theme.textPrimary)
                    Text("\(Int(progress * 100))% · \(stageName(stage))")
                        .font(SayoType.micro)
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer()
            }
            StepRail(steps: steps.map { stageName($0) }, current: stageIndex)
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.coral.opacity(0.22), lineWidth: 0.8))
        )
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: - Success

    @ViewBuilder
    private func successView(_ s: SignedApp) -> some View {
        VStack(spacing: 18) {
            VStack(spacing: 14) {
                SuccessSeal(size: 86)
                VStack(spacing: 4) {
                    Text(L("Signing complete"))
                        .font(SayoType.title)
                        .foregroundColor(Theme.textPrimary)
                    Text(LF("%@ is signed", s.name))
                        .font(SayoType.subheadline)
                        .foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.top, 12)
            .frame(maxWidth: .infinity)

            VStack(spacing: 10) {
                SayoInfoRow(L("Version"), s.version)
                DividerSoft()
                SayoInfoRow(L("Certificate"), s.certificateName)
                DividerSoft()
                SayoInfoRow(L("Size"), formatSize(s.size))
                if !s.tweaks.isEmpty {
                    DividerSoft()
                    SayoInfoRow(L("Tweaks"), s.tweaks.joined(separator: ", "))
                }
                if s.container == true {
                    DividerSoft()
                    SayoInfoRow(L("Inside SayoSign"), L("Yes"))
                }
            }
            .padding(15)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
            )

            if s.container == true {
                Text(L("SayoSign closes; open it again and the app starts inside it. Close that app and open SayoSign again to come back."))
                    .font(SayoType.micro)
                    .foregroundColor(Theme.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 0) {
            DividerSoft()
            Group {
                if let s = done {
                    if s.container == true {
                        Button {
                            Haptics.medium()
                            do {
                                try Container.run(s, ipa: state.ipaURL(s))
                            } catch let caught {
                                self.error = caught.localizedDescription
                                Haptics.error()
                            }
                        } label: {
                            Label(L("Run inside SayoSign"), systemImage: "play.fill")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    } else {
                        Button {
                            Task { await install(s) }
                        } label: {
                            Label(L("Install now"), systemImage: "arrow.down.app.fill")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                } else {
                    Button {
                        Haptics.medium()
                        Task { await sign() }
                    } label: {
                        HStack(spacing: 8) {
                            if signing {
                                ProgressView().tint(.white).scaleEffect(0.8)
                            } else {
                                Image(systemName: "signature")
                            }
                            Text(signing ? L("Signing…") : (packing.install && !inside ? L("Sign and install") : L("Sign")))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(signing || cert == nil || appGroups.hasUnauthorized)
                    .opacity(signing || cert == nil || appGroups.hasUnauthorized ? 0.55 : 1)
                }
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Actions

    func pick(_ kind: PickKind) {
        let types: [UTType]
        switch kind {
        case .icon: types = [.png, .jpeg, .image]
        case .tweak: types = [.deb, .dylib, .folder, .data]
        case .entitlements: types = [.xml, .propertyList, .data]
        }
        FilePicker.shared.pick(types, multiple: kind == .tweak) { urls in
            for u in urls { take(u, kind: kind) }
        }
    }

    func pluginLabel(_ u: URL) -> String {
        let name = u.lastPathComponent
        guard savedPlugins.filter({ $0.lastPathComponent == name }).count > 1 else { return name }
        return name + " · " + u.deletingLastPathComponent().lastPathComponent.prefix(6)
    }

    func savedTweaks() -> [URL] {
        SigningAssets.files().filter(SigningAssets.isPlugin)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func take(_ u: URL, kind: PickKind?) {
        let scoped = u.startAccessingSecurityScopedResource()
        defer { if scoped { u.stopAccessingSecurityScopedResource() } }
        switch kind {
        case .icon:
            if let img = UIImage(contentsOfFile: u.path) ?? (try? Data(contentsOf: u)).flatMap(UIImage.init(data:)) {
                let size = CGSize(width: 180, height: 180)
                let r = UIGraphicsImageRenderer(size: size)
                let out = r.image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
                do {
                    guard let data = out.pngData() else { throw SayoError(L("Invalid icon")) }
                    iconURL = try SigningAssets.store(u, png: data)
                    iconImage = out
                } catch { notice = error.localizedDescription }
            } else { notice = L("Invalid icon") }
        case .tweak:
            do {
                guard SigningAssets.isPlugin(u) else { throw SayoError(L("Unsupported plugin")) }
                selectPlugin(try SigningAssets.store(u))
                savedPlugins = savedTweaks()
            } catch { notice = error.localizedDescription }
        case .entitlements:
            do { entitlements = try SigningAssets.store(u) }
            catch { notice = error.localizedDescription }
        case .none:
            break
        }
    }

    func stageName(_ s: String) -> String {
        switch s {
        case "copy": return L("Preparing")
        case "prepare": return L("Patching Info.plist")
        case "inject": return L("Injecting tweaks")
        case "sign": return L("Signing binaries")
        case "zip": return L("Packing IPA")
        default: return s
        }
    }

    func sign() async {
        guard !signing else { return }
        let config = snapshot
        guard preview != nil else { notice = L("Invalid IPA filename"); return }
        guard let c = cert else { error = L("Choose a certificate"); return }
        guard !appGroups.hasUnauthorized else {
            error = L("Remove unauthorized App Groups before signing.")
            Haptics.error()
            return
        }
        error = nil
        signingError = nil
        done = nil
        signing = true
        progress = 0
        stage = "copy"
        defer { signing = false }
        var opts = SayoCore.SignOptions()
        opts.bundleID = requestedBundle
        opts.displayName = name.trimmingCharacters(in: .whitespaces)
        opts.appGroups = appGroups.requested
        opts.manageAppGroups = appGroupsManaged
        opts.version = packing.build.trimmingCharacters(in: .whitespaces)
        opts.shortVersion = version.trimmingCharacters(in: .whitespaces)
        opts.minIOS = minIOS.trimmingCharacters(in: .whitespaces)
        opts.iconPNG = iconURL
        opts.entitlements = entitlements
        opts.extensions = state.extensionOptions(mode: extensionMode, selected: extensionProfiles, certificate: c)
        opts.removeWatch = removeWatch
        opts.removeURLSchemes = removeSchemes
        opts.fileSharing = fileSharing
        opts.container = inside
        do {
            let result = try await state.performSign(app: app, cert: c, options: opts, tweaks: tweaks, configuration: config) { f, s in
                self.progress = f
                self.stage = s
            }
            progress = 1
            done = result
            state.show(LF("%@ is signed", result.name))
            Haptics.success()
            if store.historyMode != 2 {
                do { try store.remember(app, config: config) }
                catch { state.show(error.localizedDescription) }
            }
            if config.install && !inside { await install(result) }
        } catch let caught {
            if caught is ExtensionSigning.Failure {
                advanced = true
                notice = caught.localizedDescription
            } else {
                signingError = caught.localizedDescription
            }
            Haptics.error()
        }
    }

    func install(_ s: SignedApp) async {
        guard !installing else { return }
        installing = true
        defer { installing = false }
        do {
            try await Installer.install(s, state: state)
            dismiss()
        } catch is InstallNeedsSetup {
            setup = true
        } catch let caught {
            notice = L("The signed IPA was saved. Installation failed.") + "\n" + caught.localizedDescription
            Haptics.error()
        }
    }
}

private extension SignView {
    var snapshot: SigningConfiguration {
        var c = packing
        c.name = name; c.bundleID = bundleID; c.version = version; c.minIOS = minIOS
        c.keepOwnID = keepOwnID; c.icon = iconURL.map(SigningAssets.key)
        c.certificate = cert?.id; c.plugins = tweaks.map(SigningAssets.key)
        c.entitlements = entitlements.map(SigningAssets.key)
        c.groups = appGroupsManaged ? appGroups.requested : nil
        c.extensionMode = extensionMode
        c.extensionProfiles = extensionMode == .preserve && !extensionProfiles.isEmpty ? extensionProfiles : nil
        c.removePlugins = extensionMode == .remove; c.removeWatch = removeWatch
        c.removeSchemes = removeSchemes; c.fileSharing = fileSharing; c.inside = inside
        return c
    }

    var defaults: SigningConfiguration {
        var c = SigningConfiguration()
        c.removePlugins = state.settings.autoRemovePlugins
        c.removeWatch = state.settings.removeWatchApps
        return c
    }

    func initialize() {
        guard !initialized else { return }
        initialized = true
        savedPlugins = savedTweaks()
        apply(defaults, history: true)
        if store.historyMode == 1, let last = history.first { apply(last.config, history: true) }
        else if let record = store.presets.first(where: { $0.id.uuidString == store.defaultID }) {
            apply(record.config, history: false)
        } else if !store.defaultID.isEmpty {
            apply(defaults.builtin(store.defaultID), history: false)
        }
    }

    func selectPlugin(_ url: URL) {
        tweaks.removeAll { $0.lastPathComponent.lowercased() == url.lastPathComponent.lowercased() }
        tweaks.append(url)
    }

    func resetDraft(_ choice: String) {
        if choice == "Reset selected plugins" { tweaks = []; return }
        if choice == "Reset all settings" {
            apply(defaults, history: true)
        } else {
            name = ""; bundleID = ""; version = ""; minIOS = ""; keepOwnID = true
            iconURL = nil; iconImage = nil; packing.resetBasic()
        }
    }

    func apply(_ c: SigningConfiguration, history: Bool) {
        do {
            if let id = c.certificate {
                guard let saved = state.certificates.first(where: { $0.id == id }),
                      !saved.isExpired, saved.ocsp != .revoked else {
                    throw SayoError(L("Saved certificate is missing, expired or revoked. Settings were not applied."))
                }
            }
            let files = try c.plugins.map(SigningAssets.resolve)
            let perms = try c.entitlements.map(SigningAssets.resolve)
            let icon = try c.icon.map(SigningAssets.resolve)
            let image = icon.flatMap { UIImage(contentsOfFile: $0.path) }
            if icon != nil && image == nil { throw SayoError(L("Invalid icon")) }
            if let id = c.certificate { certID = id }
            if history {
                name = c.name; bundleID = c.bundleID; keepOwnID = c.keepOwnID
                version = c.version; minIOS = c.minIOS; packing.build = c.build
                iconURL = icon; iconImage = image; packing.filename = c.filename
            }
            packing.naming = c.naming; packing.compression = c.compression; packing.install = c.install
            extensionMode = c.effectiveExtensionMode; extensionProfiles = c.extensionProfiles ?? [:]
            removeWatch = c.removeWatch
            removeSchemes = c.removeSchemes; fileSharing = c.fileSharing; inside = c.inside
            tweaks = files; entitlements = perms
            reloadAppGroups()
            if let groups = c.groups {
                appGroupsManaged = true
                for g in appGroups.requested where !groups.contains(g) { appGroups.toggle(g) }
                for g in groups where !appGroups.requested.contains(g) { _ = appGroups.add(g) }
                if appGroups.hasUnauthorized {
                    advanced = true
                    notice = L("Remove unauthorized App Groups before signing.")
                }
            }
            error = nil
        } catch { notice = error.localizedDescription }
    }

    var history: [SigningRecord] {
        store.historyMode == 2 ? [] : store.history.filter { $0.originalID == app.bundleID }
    }

    var configurationPanel: some View {
        SettingsPanel(title: L("Signing settings"), symbol: "slider.horizontal.3") {
            SettingsLinkRow(title: L("Signing presets"), subtitle: L("Apply or save the current settings")) { presets = true }
            if let last = history.first {
                DividerSoft()
                SettingsLinkRow(title: L("Restore last successful settings"), subtitle: last.modified.formatted(), symbol: "clock") {
                    apply(last.config, history: true)
                }
            }
        }
    }

    var preview: String? {
        func value(_ input: String, _ fallback: String) -> String {
            let trimmed = input.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? fallback : trimmed
        }
        return try? packing.outputName(app: value(name, app.name), version: value(version, app.version),
                                       id: forcedBundle ?? value(bundleID, app.bundleID))
    }

    var packagingPanel: some View {
        SettingsPanel(title: L("Packaging and installation"), symbol: "shippingbox.fill",
                      footer: L("Higher compression takes longer. Files with the same name are saved separately. Installation still needs system confirmation. Container apps cannot auto-install.")) {
            HStack {
                Text(L("Filename"))
                Spacer()
                Picker(L("Filename"), selection: $packing.naming) {
                    ForEach(SigningConfiguration.Naming.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                }.pickerStyle(.menu)
            }
            if packing.naming == .custom {
                SayoLabeledField(title: L("Custom filename"), text: $packing.filename, placeholder: app.name + "_" + app.version)
            }
            Text(preview ?? L("Invalid IPA filename")).font(.caption).foregroundColor(preview == nil ? .red : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
            DividerSoft()
            HStack {
                Text(L("Compression"))
                Spacer()
                Picker(L("Compression"), selection: $packing.compression) {
                    Text(LF("Global (%d)", state.settings.compressionLevel)).tag(Int?.none)
                    ForEach([0,1,6,9], id: \.self) { level in Text(String(level)).tag(Optional(level)) }
                }.pickerStyle(.menu)
            }
            DividerSoft()
            ToggleRow(title: L("Install after signing"), subtitle: nil, symbol: "arrow.down.app.fill",
                      isOn: Binding(get: { packing.install && !inside }, set: { packing.install = $0 }))
                .disabled(inside)
        }
    }
}

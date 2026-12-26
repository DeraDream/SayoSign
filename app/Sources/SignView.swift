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
    @State private var keepIDExplicit = false
    @State private var restoreFailure: String?
    @State private var permissionWarning: String?
    @State private var riskMessage: String?
    @State private var riskReply: CheckedContinuation<Bool, Never>?
    @State private var version = ""
    @State private var minIOS = ""
    @State private var iconURL: URL?
    @State private var iconImage: UIImage?
    @State private var tweaks: [URL] = []
    @State private var entitlements: URL?
    @State private var entitlementsContent: Data?
    @State private var appGroups = AppGroupsModel(authorized: [])
    @State private var appGroupsManaged = false
    @State private var originalGroups: [String] = []
    @State private var installFailure: InstallFailure?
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
    @State private var report = SigningReport()
    @State private var signing = false
    @State private var done: SignedApp?
    @State private var error: String?
    @State private var signingError: String?
    @State private var shareItem: ShareItem?
    @State private var setup = false

    @ObservedObject private var store = SigningStore.shared
    @ObservedObject private var presetStore = SigningPresetStore.shared
    @ObservedObject private var pluginMetadata = PluginMetadataStore.shared
    @ObservedObject private var pluginSets = PluginSetStore.shared
    @State private var showPluginSetName = false
    @State private var pluginSetName = ""
    @State private var showPresetName = false
    @State private var presetName = ""
    @State private var packing = SigningConfiguration()
    @State private var package = PackageDraft()
    @State private var editor: PackageEditor.Page?
    @State private var checks = false
    @State private var exportOnly = false
    @State private var exporting: UUID?
    @State private var exportFile: PackageExport?
    @State private var savedPlugins: [URL] = []
    @State private var initialized = false
    @State private var installing = false
    @State private var advanced = false
    @State private var reset: SigningSection?
    @State private var notice: String?
    @State private var updateReviewPresented = false
    @State private var updateDecisionRequired = false
    @State private var checksAfterUpdateReview = false
    @State private var returnAfterUpdateReview = false
    @State private var updateWarning: String?

    enum PickKind: Identifiable {
        case icon, tweak, entitlements
        var id: Int { hashValue }
    }

    var cert: StoredCertificate? {
        if let id = certID { return state.certificates.first { $0.id == id } }
        return state.selectedCertificate
    }

    var explicitBundle: String? {
        guard !exportOnly, let c = cert, !c.fromAppleID, !c.profile.isWildcard else { return nil }
        return c.profile.bundleID
    }

    var forcedBundle: String? { keepOwnID ? nil : explicitBundle }

    private var requestedBundle: String {
        let requested = forcedBundle ?? bundleID.trimmingCharacters(in: .whitespaces)
        return requested.isEmpty && keepOwnID && explicitBundle != nil ? app.bundleID : requested
    }

    private var canSign: Bool {
        !signing && !updateDecisionRequired && exporting == nil && preview != nil && restoreFailure == nil && (exportOnly || (cert != nil && !app.encrypted && !appGroups.hasUnauthorized))
    }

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
                        detailsSection
                        packagingPanel
                        advancedPanel
                        if let warning = permissionWarning { BannerView(kind: .warning, text: warning) }
                        if let warning = updateWarning { BannerView(kind: .warning, text: warning) }
                        if let failure = restoreFailure { BannerView(kind: .error, text: failure) }
                        if let e = error { BannerView(kind: .error, text: e) }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                }
                .disabled(exporting != nil)
                .allowsHitTesting(!showSigningExperience)
                .accessibilityHidden(showSigningExperience)

                if showSigningExperience {
                    SigningProgressView(
                        progress: progress,
                        stage: stage,
                        report: report,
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
                            if signingError != nil { signingError = nil }
                            else if !signing { dismiss() }
                        }
                    )
                    .transition(.opacity)
                    .zIndex(30)
                    .alert(item: $installFailure) { failure in
                        failure.alert { Task { await install(failure.app) } }
                    }
                }
            }
            .navigationBarHidden(true)
            .safeAreaInset(edge: .bottom) {
                if !showSigningExperience { bottomBar }
            }
            .sheet(isPresented: $setup) { InstallSetupView().environmentObject(state) }
            .sheet(item: $shareItem) { item in ShareSheet(items: [item.url]) }
            .sheet(item: $exportFile) { item in ShareSheet(items: [item.url]) }
            .sheet(item: $editor) { page in
                PackageEditor(page: page, app: state.appURL(app), draft: $package)
            }
            .sheet(isPresented: $checks) { preflight }
            .sheet(isPresented: $updateReviewPresented, onDismiss: {
                if returnAfterUpdateReview { returnAfterUpdateReview = false; dismiss() }
                else if checksAfterUpdateReview { checksAfterUpdateReview = false; checks = true }
            }) {
                if let review = app.updateSigningReview {
                    UpdateSigningReviewView(app: app, review: review, record: updateRecord,
                        certificate: updateRecord?.config.certificate.flatMap { id in state.certificates.first { $0.id == id } },
                        reuse: {
                            guard let record = updateRecord else { return }
                            let config = UpdateSigningPolicy.configuration(record.config)
                            if let id = config.certificate, let saved = state.certificates.first(where: { $0.id == id }),
                               let expected = config.profileContent, !saved.fromAppleID,
                               (try? Data(contentsOf: saved.profileURL)) != expected {
                                updateWarning = L("The saved profile has changed. Review the signing plan.")
                            }
                            apply(config, restored: true, showNotice: false)
                            updateDecisionRequired = false
                            checksAfterUpdateReview = restoreFailure == nil
                            updateReviewPresented = false
                        },
                        fresh: {
                            updateDecisionRequired = false
                            checksAfterUpdateReview = true
                            updateReviewPresented = false
                        },
                        cancel: {
                            returnAfterUpdateReview = true
                            updateReviewPresented = false
                        })
                }
            }
            .sheet(isPresented: $showPluginSetName) {
                NavigationView {
                    Form {
                        TextField(L("Plugin set name"), text: $pluginSetName)
                        Text(L("A set stores exact plugin files. Applying it replaces the current plugin selection."))
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .navigationTitle(L("Save plugin set"))
                    .navigationBarItems(leading: Button(L("Cancel")) { showPluginSetName = false }, trailing: Button(L("Save")) {
                        do { try pluginSets.save(name: pluginSetName, files: tweaks); showPluginSetName = false }
                        catch { notice = error.localizedDescription; showPluginSetName = false }
                    })
                }.navigationViewStyle(.stack)
            }
            .sheet(isPresented: $showPresetName) {
                NavigationView {
                    Form {
                        TextField(L("Preset name"), text: $presetName)
                        Text(L("Presets contain general options only, not certificates, app identity, plugins or permissions."))
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .navigationTitle(L("Save signing preset"))
                    .navigationBarItems(leading: Button(L("Cancel")) { showPresetName = false }, trailing: Button(L("Save")) {
                        do {
                            try presetStore.save(name: presetName, configuration: snapshot)
                            showPresetName = false
                        } catch { notice = error.localizedDescription; showPresetName = false }
                    })
                }.navigationViewStyle(.stack)
            }
            .onAppear { initialize() }
            .onChange(of: cert?.profile.appID) { _ in updateDefaultBundleChoice() }
            .onDisappear { answerRisk(false) }
            .alert(L("Confirm signing identity risk"), isPresented: Binding(get: { riskMessage != nil }, set: { _ in })) {
                Button(L("Cancel"), role: .cancel) { answerRisk(false) }
                Button(L("Sign with compatibility mode"), role: .destructive) { answerRisk(true) }
            } message: { Text(riskMessage ?? "") }
            .alert(L("Signing settings"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button(L("OK")) { notice = nil }
            } message: { Text(notice ?? "") }
            .confirmationDialog(L("Reset this draft only?"), isPresented: Binding(get: { reset != nil }, set: { if !$0 { reset = nil } }), titleVisibility: .visible, presenting: reset) { choice in
                Button(choice == .all ? L(choice.rawValue) : L("Reset") + ": " + L(choice.rawValue), role: .destructive) {
                    resetDraft(choice)
                }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(signing || exporting != nil)
    }

    private var preflight: some View {
        SigningChecksView(app: app, root: state.appURL(app), certificate: cert,
                          target: requestedBundle.isEmpty ? app.bundleID : requestedBundle,
                          device: state.settings.udid.trimmingCharacters(in: .whitespacesAndNewlines),
                          minimumOS: effectiveMinimum,
                          options: state.extensionOptions(mode: extensionMode, selected: extensionProfiles, certificate: cert),
                          unauthorizedGroups: appGroups.hasUnauthorized, filename: preview, draft: package, plugins: tweaks)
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
            Spacer()
            Text(L(exportOnly ? "Export IPA" : "Sign")).font(SayoType.title3).accessibilityAddTraits(.isHeader)
            Spacer()
            if signing {
                ProgressRing(progress: progress, lineWidth: 4, size: 38)
            } else {
                Menu {
                    historyMenu
                    presetMenu
                    if basicChanged || packagingChanged || advancedCount > 0 || cert?.id != state.selectedCertificate?.id {
                        Button(L("Reset all settings"), role: .destructive) { reset = .all }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44) }
            }
        }
    }

    private var appSummary: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 14) {
                Button { pick(.icon) } label: {
                    ZStack(alignment: .bottomTrailing) {
                        AppIconView(image: iconImage ?? state.icon(for: app), size: 52)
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
                    TextField("", text: $name, prompt: Text(app.name).foregroundColor(Theme.textPrimary))
                        .font(SayoType.title3).disableAutocorrection(true)
                        .accessibilityLabel(L("Name")).accessibilityIdentifier("sign.name")
                    Text(formatSize(app.size)).font(SayoType.caption).foregroundColor(Theme.textSecondary)
                }
                if basicChanged { SigningResetButton(section: .basic) { reset = .basic } }
                else { Image(systemName: "pencil").foregroundColor(Theme.textTertiary).accessibilityHidden(true) }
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
        .padding(.vertical, 12)
    }

    // MARK: - Certificate

    private var certificateSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.certificates.isEmpty {
                Button {
                    Haptics.light()
                    dismiss()
                    state.openCertificates()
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
                    .padding(.vertical, 10)
                }
                .buttonStyle(PressableStyle())
            } else {
                VStack(spacing: 10) {
                    Menu {
                        ForEach(state.certificates) { c in
                            Button {
                                certID = c.id
                                updateDefaultBundleChoice()
                                reloadAppGroups()
                                Haptics.selection()
                            } label: {
                                Label(c.nickname, systemImage: c.id == cert?.id ? "checkmark" : "circle")
                            }
                        }
                    } label: {
                        SettingsValueRow(title: L("Certificate"), value: cert?.nickname ?? L("Choose a certificate"),
                                         symbol: cert?.fromAppleID == true ? "applelogo" : "seal.fill",
                                         tint: certificateTint)
                    }
                    .accessibilityLabel(L("Change certificate"))
                    .accessibilityValue(cert?.nickname ?? "")
                    if let c = cert { certificateWarnings(c) }
                }
            }
        }
    }

    private var certificateTint: Color {
        guard let c = cert else { return Theme.textSecondary }
        if c.ocsp == .revoked || c.details.notAfter <= Date() || (!c.fromAppleID && c.isExpired) { return Theme.danger }
        return c.ocsp == .good ? Theme.success : Theme.warning
    }

    @ViewBuilder
    private func certificateWarnings(_ c: StoredCertificate) -> some View {
        if c.ocsp == .revoked {
            BannerView(kind: .error, text: L("Certificate revoked"))
        }
        if c.details.notAfter < Date() || (!c.fromAppleID && c.profile.expiration < Date()) {
            BannerView(kind: .error, text: L("The certificate or provisioning profile has expired."))
        }
        if !c.fromAppleID, !c.profile.allDevices, !c.profile.devices.isEmpty {
            let device = state.settings.udid.trimmingCharacters(in: .whitespacesAndNewlines)
            if !device.isEmpty && !c.profile.devices.contains(where: { $0.caseInsensitiveCompare(device) == .orderedSame }) {
                BannerView(kind: .error, text: L("Device not included in profile"))
            }
        }
        if !c.fromAppleID, !c.profile.allDevices, c.profile.devices.isEmpty {
            BannerView(kind: .warning, text: L("This profile does not allow direct installation."))
        }
        if packing.install && !inside && !InstallCompatibility.supports(effectiveMinimum) {
            BannerView(kind: .error, text: LF("Requires iOS %@ or later.", effectiveMinimum))
        }
        if appGroups.hasUnauthorized && !advanced {
            BannerView(kind: .error, text: L("Remove unauthorized App Groups before signing."))
        }
    }

    // MARK: - App details

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !exportOnly, let c = cert, !c.fromAppleID {
                let final = ExtensionSigning.hostID(original: app.bundleID, requested: requestedBundle, profile: c.profile)
                if final != app.bundleID {
                    BannerView(kind: .warning, text: "\(app.bundleID) → \(final)\n" + L("Changing the Bundle ID can affect updates, existing app data and identity-dependent capabilities."))
                }
            }
            if let fb = explicitBundle, keepOwnID, requestedBundle != fb {
                Button { withAnimation { advanced = true } } label: {
                    Label(LF("This profile only allows %@.", fb) + " · " + L("Advanced settings"), systemImage: "exclamationmark.triangle.fill")
                        .font(SayoType.caption).foregroundColor(Theme.warning).multilineTextAlignment(.leading)
                }
            }
            if !exportOnly, !inside, cert?.fromAppleID == false,
               InstallCompatibility.wouldReplaceHost(source: app.bundleID, target: requestedBundle) {
                BannerView(kind: .error, text: L("SayoSign itself has this bundle ID. An app signed with this certificate cannot be installed while SayoSign uses the same ID."))
            }
            VStack(spacing: 0) {
                appSummary
                DividerSoft()
                SayoLabeledField(title: L("Bundle ID"), text: forcedBundle.map { Binding.constant($0) } ?? $bundleID, placeholder: app.bundleID, mono: true)
                    .disabled(forcedBundle != nil)
                    .opacity(forcedBundle != nil ? 0.55 : 1)
                DividerSoft()
                SayoLabeledField(title: L("Version"), text: $version, placeholder: app.version)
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

    private var advancedPanel: some View {
        VStack(spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { advanced.toggle() }
            } label: {
                HStack(spacing: 12) {
                    IconBadge(symbol: "slider.horizontal.3", tint: Theme.coral, size: 32)
                    Text(L("Advanced settings")).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
                    Spacer()
                    if advancedCount > 0 { Text(LF("%d changes", advancedCount)).font(SayoType.captionStrong) }
                    Image(systemName: "chevron.down").rotationEffect(.degrees(advanced ? 180 : 0))
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.surface))
            }
            .accessibilityLabel(L("Advanced settings"))
            .accessibilityValue(advancedCount > 0 ? LF("%d changes", advancedCount) : "")
            if advanced {
                SettingsPanel {
                    if explicitBundle != nil {
                        ToggleRow(title: L("Keep the app's own bundle ID"), symbol: "number.square.fill",
                                  isOn: Binding(get: { keepOwnID }, set: { keepOwnID = $0; keepIDExplicit = true }))
                        DividerSoft()
                    }
                    ToggleRow(title: L("Export without signing"), symbol: "square.and.arrow.up", isOn: $exportOnly)
                        .accessibilityIdentifier("sign.exportOnly")
                }
                packageSection
                if !exportOnly {
                    appGroupsSection
                    tweaksSection
                    ExtensionSigningView(app: app, certificate: cert, requested: requestedBundle,
                                         mode: $extensionMode, selected: $extensionProfiles, notice: $notice,
                                         changed: extensionsChanged) { reset = .extensions }
                }
                optionsSection
            }
        }
    }

    private var packageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SigningSectionHeader(section: .package, symbol: "shippingbox.fill", changed: !package.isEmpty) { reset = .package }
            SayoCard(padding: 14) {
                VStack(spacing: 0) {
                    SettingsLinkRow(title: "Info.plist", symbol: "list.bullet.rectangle", value: String(package.properties.count),
                                    accessibilityID: "sign.plist") { editor = .info }
                    DividerSoft()
                    SettingsLinkRow(title: L("App resources"), symbol: "folder.fill", value: String(package.resources.count),
                                    accessibilityID: "sign.resources") { editor = .resources }
                    DividerSoft()
                    SigningHelpToggle(title: L("Repair blank icon"), symbol: "app.badge",
                                      help: L("Rebuilds iPhone and iPad icons from the selected image or an existing PNG. If none is available, choose an image on the app card."),
                                      isOn: $package.repairIcon)
                }
            }
            Text(L("Package edits apply to this draft only and are not saved in signing history."))
                .font(SayoType.micro).foregroundColor(Theme.textSecondary)
        }
    }

    // MARK: - App Groups

    private func reloadAppGroups() {
        appGroupIssue = nil
        newAppGroup = ""
        originalGroups = []
        guard let c = cert else {
            appGroups = AppGroupsModel(authorized: [])
            appGroupsManaged = false
            return
        }
        let authorized = state.authorizedAppGroups(for: c)
        appGroups = AppGroupsModel(authorized: authorized)
        originalGroups = appGroups.requested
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
            SigningSectionHeader(section: .groups, symbol: "person.2.fill", changed: groupsChanged) { reset = .groups }
            Text(L("Shared containers authorized by the selected provisioning profile."))
                .font(SayoType.caption).foregroundColor(Theme.textSecondary)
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
            SigningSectionHeader(section: .plugins, symbol: "puzzlepiece.fill", accessory: String(tweaks.count), changed: !tweaks.isEmpty) { reset = .plugins }
            Text(L("Supports .dylib, .deb and .framework. Substrate, ElleKit and libhooker tweaks are wired to SayoHook automatically."))
                .font(SayoType.caption).foregroundColor(Theme.textSecondary)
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
                        let packages = Array(Set(savedPlugins.compactMap { pluginMetadata.values[SigningAssets.key($0)]?.package })).sorted()
                        ForEach(packages, id: \.self) { package in
                            Menu(package) {
                                let versions = Array(Set(savedPlugins.compactMap { file -> String? in
                                    guard let item = pluginMetadata.values[SigningAssets.key(file)], item.package == package else { return nil }
                                    return item.version
                                })).sorted()
                                ForEach(versions, id: \.self) { version in
                                    Button(version.isEmpty ? L("Unspecified version") : version) {
                                        selectPluginVersion(package: package, version: version)
                                    }
                                }
                            }
                        }
                        ForEach(savedPlugins.filter { pluginMetadata.values[SigningAssets.key($0)]?.package == nil }, id: \.self) { u in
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
                Menu {
                    Button(L("Save selected plugins as a set")) { pluginSetName = ""; showPluginSetName = true }
                        .disabled(tweaks.isEmpty)
                    if pluginSets.unreadable { Text(L("Plugin sets could not be read; the original file was preserved.")) }
                    ForEach(pluginSets.sets) { set in
                        Menu(set.name) {
                            Button(L("Apply")) {
                                do { tweaks = try pluginSets.resolve(set) }
                                catch { notice = error.localizedDescription }
                            }
                            Button(L("Delete"), role: .destructive) {
                                do { try pluginSets.remove(set.id) }
                                catch { notice = error.localizedDescription }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 11) {
                        IconBadge(symbol: "square.stack.3d.up.fill", tint: Theme.mint, size: 32)
                        Text(L("Plugin sets")).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundColor(Theme.textTertiary)
                    }.padding(.vertical, 9)
                }
                DividerSoft()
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
            SigningSectionHeader(section: .options, symbol: "gearshape.fill", changed: optionsCount > 0) { reset = .options }
            VStack(spacing: 0) {
                SayoLabeledField(title: L("Build number"), text: $packing.build, placeholder: app.build)
                DividerSoft()
                SayoLabeledField(title: L("Minimum iOS"), text: $minIOS, placeholder: app.minOS)
                DividerSoft()
                if !exportOnly {
                    SigningHelpToggle(title: L("Remove Apple Watch app"), symbol: "applewatch",
                                      help: L("Removes the companion app from the output. Watch features will not be available."), isOn: $removeWatch)
                    DividerSoft()
                }
                SigningHelpToggle(title: L("Remove URL schemes"), symbol: "link",
                                  help: L("Stops other apps opening this app via custom links. This can break sign-in callbacks."), isOn: $removeSchemes)
                DividerSoft()
                SigningHelpToggle(title: L("Enable file sharing"), symbol: "folder.fill",
                                  help: L("Makes the app’s Documents folder accessible through Files. It may contain private data."), isOn: $fileSharing)
                if !exportOnly { signingOptions }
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

    private var signingOptions: some View {
        VStack(spacing: 0) {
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
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 0) {
            DividerSoft()
            if !exportOnly {
                Button { checks = true } label: {
                    Label(L("Preflight checks"), systemImage: "checklist")
                        .font(SayoType.captionStrong)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("sign.preflight")
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, Theme.Space.screen)
            } else if exporting != nil {
                ProgressView(value: progress).padding(.horizontal, Theme.Space.screen)
            }
            Button {
                Haptics.medium()
                Task {
                    if exportOnly { await exportChanges() }
                    else { await sign() }
                }
            } label: {
                if exportOnly {
                    Label(L(exporting == nil ? "Export IPA" : "Packing IPA"), systemImage: "square.and.arrow.up")
                } else {
                    Label(packing.install && !inside ? L("Sign and install") : L("Sign"), systemImage: "signature")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canSign)
            .opacity(canSign ? 1 : 0.55)
            .padding(.horizontal, Theme.Space.screen)
            .padding(.top, exportOnly ? 10 : 0)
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
            do {
                let data = try Data(contentsOf: u)
                guard (try PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] else {
                    throw SayoError(L("Invalid extra entitlements"))
                }
                let saved = try SigningAssets.store(u)
                entitlements = saved; entitlementsContent = data
            } catch { notice = error.localizedDescription }
        case .none:
            break
        }
    }

    private func exportChanges() async {
        guard exportOnly && canSign else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let session = UUID()
        exporting = session
        progress = 0
        defer { exporting = nil }
        let metadata = PackageDraft.Metadata(name: name, identifier: bundleID, version: version, build: packing.build,
                                             minimumOS: minIOS, fileSharing: fileSharing, removeSchemes: removeSchemes)
        do {
            exportFile = try await state.exportModified(app, draft: package, metadata: metadata,
                                                       icon: iconURL, configuration: packing) { value in
                if self.exporting == session { self.progress = max(value, self.progress) }
            }
            Haptics.success()
        } catch { notice = error.localizedDescription; Haptics.error() }
    }

    func sign() async {
        guard !signing, !updateDecisionRequired, !exportOnly, exporting == nil, restoreFailure == nil else { return }
        let config = snapshot
        guard preview != nil else { notice = L("Invalid IPA filename"); return }
        guard let c = cert else { error = L("Choose a certificate"); return }
        guard !appGroups.hasUnauthorized else {
            error = L("Remove unauthorized App Groups before signing.")
            Haptics.error()
            return
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        error = nil
        signingError = nil
        done = nil
        signing = true
        progress = 0
        stage = ""
        report = SigningReport()
        let session = report.id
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
            let result = try await state.performSign(app: app, cert: c, options: opts, tweaks: tweaks, configuration: config, draft: package,
                                                     confirmSigningRisk: { message in
                await withCheckedContinuation { reply in
                    riskMessage = message
                    riskReply = reply
                }
            }, onPacking: { level, analysis in
                self.report.packing(level: level, analysis: analysis)
            }) { f, s in
                guard self.report.id == session, self.report.elapsed == nil, f >= self.progress else { return }
                self.progress = f
                if self.stage != s {
                    self.report.advance(s)
                    self.stage = s
                }
            }
            report.finish(success: true)
            pluginMetadata.markUsed(tweaks)
            progress = 1
            done = result
            state.show(LF("%@ is signed", result.name))
            Haptics.success()
            var saved = config
            saved.finalBundleID = result.bundleID
            do { try store.remember(app, config: saved) }
            catch { state.show(error.localizedDescription) }
            do { try state.clearUpdateSigningReview(for: app) }
            catch { state.show(error.localizedDescription) }
            if config.install && !inside { await install(result) }
        } catch let caught {
            report.finish(success: false)
            if caught is ExtensionSigning.Failure { advanced = true }
            signingError = caught.localizedDescription
            Haptics.error()
        }
    }

    func install(_ s: SignedApp) async {
        guard !installing else { return }
        installing = true
        defer { installing = false }
        do {
            let installed = try await Installer.install(s, state: state)
            state.show(installed ? LF("%@ is installed", s.name) : L("Confirm the install prompt, keep SayoSign open until the icon finishes"))
            dismiss()
        } catch is InstallNeedsSetup {
            setup = true
        } catch let caught {
            installFailure = InstallFailure(app: s, detail: caught.localizedDescription)
            Haptics.error()
        }
    }
}

private extension SignView {
    var effectiveMinimum: String {
        let value = minIOS.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? app.minOS : value
    }
    var basicChanged: Bool { !name.isEmpty || !bundleID.isEmpty || !version.isEmpty || iconURL != nil }
    var packagingChanged: Bool {
        packing.install || packing.compression != nil || packing.smartCompression == true || packing.naming != .version || !packing.filename.isEmpty
    }
    var groupsChanged: Bool { appGroups.hasUnauthorized || appGroups.requested != originalGroups }
    var extensionsChanged: Bool { extensionMode != defaults.effectiveExtensionMode || !extensionProfiles.isEmpty }
    var optionsCount: Int {
        let common = [!packing.build.isEmpty, !minIOS.isEmpty, removeSchemes, fileSharing]
        let signingOnly = [removeWatch != defaults.removeWatch, inside, entitlements != nil]
        return (exportOnly ? common : common + signingOnly).filter { $0 }.count
    }
    var advancedCount: Int {
        let edits = package.properties.count + package.resources.count + (package.repairIcon ? 1 : 0)
        let modes = [forcedBundle != nil, groupsChanged, extensionsChanged, !tweaks.isEmpty]
        return edits + optionsCount + (exportOnly ? 1 : modes.filter { $0 }.count)
    }

    var snapshot: SigningConfiguration {
        var c = packing
        c.name = name; c.bundleID = bundleID; c.version = version; c.minIOS = minIOS
        c.keepOwnID = keepOwnID; c.icon = iconURL.map(SigningAssets.key)
        c.certificate = cert?.id; c.plugins = tweaks.map(SigningAssets.key)
        c.entitlements = entitlements.map(SigningAssets.key)
        c.entitlementsContent = entitlementsContent
        c.profileContent = cert.flatMap { $0.fromAppleID ? nil : (try? Data(contentsOf: $0.profileURL)) }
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
        apply(defaults, restored: false)
        if app.updateSigningReview != nil {
            updateDecisionRequired = true
            updateReviewPresented = true
        } else if store.historyMode == 1, let last = history.first { apply(last.config) }
        do {
            if try SayoCore.originalEntitlements(app: state.appURL(app)) == nil {
                permissionWarning = L("No original entitlements were found. Provide extra entitlements for capabilities such as Associated Domains; domains will not be guessed.")
            }
        } catch { permissionWarning = error.localizedDescription }
    }

    func selectPluginVersion(package: String, version: String) {
        tweaks.removeAll { pluginMetadata.values[SigningAssets.key($0)]?.package == package }
        for file in savedPlugins {
            guard let item = pluginMetadata.values[SigningAssets.key(file)], item.package == package, item.version == version else { continue }
            selectPlugin(file)
        }
    }

    func selectPlugin(_ url: URL) {
        tweaks.removeAll { $0.lastPathComponent.lowercased() == url.lastPathComponent.lowercased() }
        tweaks.append(url)
    }

    func resetDraft(_ choice: SigningSection) {
        switch choice {
        case .all:
            package = PackageDraft(); exportOnly = false
            certID = nil
            apply(defaults, restored: false)
        case .basic:
            name = ""; bundleID = ""; version = ""
            iconURL = nil; iconImage = nil
        case .package: package = PackageDraft()
        case .packaging:
            packing.naming = .version; packing.filename = ""; packing.install = false
            packing.compression = nil; packing.smartCompression = nil
        case .plugins: tweaks = []
        case .groups: reloadAppGroups()
        case .extensions:
            extensionMode = defaults.effectiveExtensionMode; extensionProfiles = [:]
        case .options:
            packing.build = ""; minIOS = ""; removeWatch = defaults.removeWatch
            removeSchemes = false; fileSharing = false; inside = false; entitlements = nil; entitlementsContent = nil
        }
    }

    func updateDefaultBundleChoice() {
        guard !keepIDExplicit else { return }
        guard let c = cert, !c.fromAppleID else { keepOwnID = true; return }
        keepOwnID = SigningBundlePolicy.keepOriginal(original: app.bundleID, pattern: c.profile.bundleID)
    }

    func answerRisk(_ accepted: Bool) {
        let reply = riskReply
        riskReply = nil; riskMessage = nil
        reply?.resume(returning: accepted)
    }

    func apply(_ c: SigningConfiguration, restored: Bool = true, showNotice: Bool = true) {
        do {
            if let id = c.certificate {
                guard let saved = state.certificates.first(where: { $0.id == id }),
                      !saved.isExpired, saved.ocsp != .revoked else {
                    throw SayoError(L("Saved certificate is missing, expired or revoked. Settings were not applied."))
                }
            }
            let files = try c.plugins.map(SigningAssets.resolve)
            let perms = try c.entitlements.map(SigningAssets.resolve)
            if let url = perms {
                let data = try Data(contentsOf: url)
                if let expected = c.entitlementsContent, expected != data {
                    throw SayoError(L("Saved entitlements content changed. Import it again before signing."))
                }
                guard (try PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] else {
                    throw SayoError(L("Invalid extra entitlements"))
                }
            }
            var profileChanged = false
            if let id = c.certificate, let saved = state.certificates.first(where: { $0.id == id }), !saved.fromAppleID {
                let data = try Data(contentsOf: saved.profileURL)
                profileChanged = c.profileContent.map { $0 != data } ?? false
                guard ExtensionSigning.Profile(data) != nil else { throw SayoError(L("Invalid provisioning profile")) }
            }
            let icon = try c.icon.map(SigningAssets.resolve)
            let image = icon.flatMap { UIImage(contentsOfFile: $0.path) }
            if icon != nil && image == nil { throw SayoError(L("Invalid icon")) }
            if let id = c.certificate { certID = id }
            name = c.name; bundleID = c.bundleID; keepOwnID = c.keepOwnID
            keepIDExplicit = restored
            updateDefaultBundleChoice()
            version = c.version; minIOS = c.minIOS; packing.build = c.build
            iconURL = icon; iconImage = image; packing.filename = c.filename
            packing.naming = c.naming; packing.compression = c.compression; packing.install = c.install
            packing.smartCompression = c.smartCompression
            extensionMode = c.effectiveExtensionMode; extensionProfiles = c.extensionProfiles ?? [:]
            removeWatch = c.removeWatch
            removeSchemes = c.removeSchemes; fileSharing = c.fileSharing; inside = c.inside
            tweaks = files; entitlements = perms
            entitlementsContent = try perms.map { try Data(contentsOf: $0) }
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
            restoreFailure = nil
            error = nil
            if restored && showNotice {
                let final = cert.map { ExtensionSigning.hostID(original: app.bundleID, requested: requestedBundle, profile: $0.profile) } ?? app.bundleID
                var summary = [
                    L("Restored signing settings. All permissions and profile authorizations will be checked again."),
                    "\(app.bundleID) → \(final)",
                    cert?.nickname ?? L("Choose a certificate"),
                    L("Profile") + ": " + (cert?.profile.name ?? L("None")),
                    L("Keep the app's own bundle ID") + ": " + (keepOwnID ? "✓" : "—"),
                    L("Extra entitlements") + ": " + (perms?.lastPathComponent ?? L("None"))
                ]
                if profileChanged { summary.append(L("The saved profile has changed. Review the signing plan.")) }
                notice = summary.joined(separator: "\n")
            }
        } catch {
            restoreFailure = error.localizedDescription
            notice = error.localizedDescription
        }
    }

    var history: [SigningRecord] {
        store.historyMode == 2 ? [] : store.history.filter { $0.originalID?.caseInsensitiveCompare(app.bundleID) == .orderedSame }
    }

    var updateRecord: SigningRecord? {
        guard let review = app.updateSigningReview else { return nil }
        return history.first { $0.id == review.historyID }
    }

    var presetMenu: some View {
        Menu(L("Signing presets")) {
            Button(L("Save current options")) { presetName = ""; showPresetName = true }
            if presetStore.unreadable {
                Text(L("Presets could not be read; the original file was preserved."))
            }
            ForEach(presetStore.presets) { preset in
                Menu(preset.name) {
                    Button(L("Apply")) {
                        let options = preset.applying(to: snapshot)
                        removeWatch = options.removeWatch; removeSchemes = options.removeSchemes
                        fileSharing = options.fileSharing; extensionMode = options.effectiveExtensionMode
                        extensionProfiles = [:]
                        packing.compression = options.compression; packing.smartCompression = options.smartCompression
                        packing.install = options.install
                    }
                    Button(L("Delete"), role: .destructive) {
                        do { try presetStore.remove(preset.id) } catch { notice = error.localizedDescription }
                    }
                }
            }
        }
    }

    var historyMenu: some View {
        Menu(L("Signing history")) {
            Picker(L("Signing history"), selection: $store.historyMode) {
                Text(L("Restore manually")).tag(0)
                Text(L("Restore automatically")).tag(1)
                Text(L("Do not record")).tag(2)
            }
            Button(L("Restore defaults")) { resetDraft(.all) }
            if !history.isEmpty {
                Button(L("Delete this app's signing configuration"), role: .destructive) {
                    do { try store.removeApp(app.bundleID); resetDraft(.all) }
                    catch { notice = error.localizedDescription }
                }
                Divider()
                ForEach(history) { record in
                    Button { apply(record.config) } label: {
                        Text(record.config.finalBundleID ?? (record.config.bundleID.isEmpty ? app.bundleID : record.config.bundleID))
                        Text(record.modified.formatted())
                    }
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
        VStack(spacing: 8) {
            if packagingChanged {
                SigningSectionHeader(section: .packaging, symbol: "shippingbox.fill", changed: true) { reset = .packaging }
            }
            SettingsPanel {
                VStack(alignment: .leading, spacing: 0) {
                    if exportOnly {
                        Text(L("Exports a copy with metadata, icon and resource edits only. It is not re-signed or installed. Changes can invalidate the original signature."))
                            .font(SayoType.caption).foregroundColor(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                    } else {
                        certificateSection
                        DividerSoft()
                        ToggleRow(title: L("Install after signing"), subtitle: inside ? L("Inside SayoSign") : nil,
                                  symbol: "arrow.down.app.fill",
                                  isOn: Binding(get: { packing.install && !inside }, set: { packing.install = $0 }))
                            .disabled(inside)
                    }
                    DividerSoft()
                    SigningCompressionPicker(configuration: $packing, global: state.settings.compressionLevel)
                    DividerSoft()
                    HStack {
                        Text(L("Filename")).font(SayoType.bodyStrong)
                        Spacer()
                        Picker(L("Filename"), selection: $packing.naming) {
                            ForEach(SigningConfiguration.Naming.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                        }.labelsHidden().pickerStyle(.menu)
                    }
                    if packing.naming == .custom {
                        SayoLabeledField(title: L("Custom filename"), text: $packing.filename, placeholder: app.name + "_" + app.version)
                    }
                    Text(preview ?? L("Invalid IPA filename")).font(.caption)
                        .foregroundColor(preview == nil ? Theme.danger : Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                }
            }
        }
    }
}

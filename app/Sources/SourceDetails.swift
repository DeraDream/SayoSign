import SwiftUI

struct SourceInfoSheet: View {
    @EnvironmentObject private var state: AppState
    let id: UUID

    var body: some View {
        ZStack {
            SayoBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SigningSheetHeader(title: L("Source information"))
                    if let source = state.sources.first(where: { $0.id == id }) {
                        let refresh = state.sourceRefreshes[id]
                        let running = refresh?.running == true
                        HStack(spacing: 12) {
                            AppIconView(image: nil, url: source.iconURL, size: 48)
                            Text(source.name).font(SayoType.title3).foregroundColor(Theme.textPrimary)
                            Spacer()
                            Pill(text: String(source.apps.count) + " " + L("Apps"))
                        }
                        SettingsPanel(title: L("Refresh status"), symbol: "arrow.clockwise") {
                            SayoInfoRow(L("Last successful refresh"), source.lastRefresh?.formatted(date: .abbreviated, time: .standard) ?? L("Unknown"))
                            if let refresh {
                                SayoInfoRow(L("Last attempt"), refresh.attempted.formatted(date: .abbreviated, time: .standard))
                                if let ms = refresh.milliseconds {
                                    SayoInfoRow(L("Request duration"), "\(ms) ms", mono: true)
                                }
                                if let error = refresh.error {
                                    BannerView(kind: .warning, text: error)
                                }
                            }
                            SayoInfoRow("URL", source.url)
                            Button { UIPasteboard.general.string = source.url } label: {
                                Label(L("Copy link"), systemImage: "doc.on.doc")
                            }.buttonStyle(SmallButtonStyle())
                        }
                        Button { Task { await state.refreshSources(only: id) } } label: {
                            Text(running ? L("Refreshing…") : L("Refresh this source"))
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(running)
                    }
                }
                .padding(Theme.Space.screen)
            }
        }
    }
}

struct SourceDownloadButton: View {
    @EnvironmentObject private var state: AppState
    let app: RepoApp
    var detail = false
    var history = false
    @State private var confirmation: LibraryApp?

    var body: some View {
        let local = state.localApp(app.bundleID)
        let action = SourceAction.resolve(local: local?.comparisonVersion(for: app.sourceID), remote: app.version)
        let title = L(state.failedDownloads.contains(app.id) ? "Retry" : action.rawValue)
        Group {
            if let task = state.downloads.first(where: { $0.matches(app) && (!history || $0.url?.absoluteString == app.downloadURL) }) {
                if detail {
                    VStack(spacing: 8) {
                        Text(task.status + (task.determinate ? " · " + task.percentage : ""))
                            .font(SayoType.bodyStrong)
                        ProgressView(value: task.determinate ? task.progress : nil)
                            .progressViewStyle(.linear).tint(Theme.coral)
                        if !task.importing { Text(task.byteCount).font(SayoType.caption) }
                    }
                    .monospacedDigit().foregroundColor(Theme.textPrimary)
                } else {
                    VStack(spacing: 3) {
                        if task.determinate {
                            ProgressRing(progress: task.progress, lineWidth: 3, size: 30)
                            Text(task.percentage).font(SayoType.micro).monospacedDigit()
                        } else {
                            ProgressView().tint(Theme.coral)
                        }
                    }
                    .foregroundColor(Theme.coral)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(task.status)
                    .accessibilityValue(task.determinate ? task.percentage : task.byteCount)
                }
            } else {
                Button {
                    Haptics.medium()
                    if action.requiresConfirmation { confirmation = local }
                    else { start() }
                } label: {
                    if detail {
                        Label(title, systemImage: "arrow.down.circle.fill")
                    } else {
                        Text(title).lineLimit(1).minimumScaleFactor(0.52)
                    }
                }
                .buttonStyle(DownloadButtonStyle(detail: detail))
                .disabled(state.downloads.contains { $0.matches(app) })
                .accessibilityIdentifier(history ? "history.action." + app.version : "source.action." + app.bundleID)
            }
        }
        .confirmationDialog(L("Replace the imported IPA?"), isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { old in
            Button(L(action.rawValue), role: .destructive) { start(confirmedID: old.id) }
            Button(L("Cancel"), role: .cancel) {}
        } message: { old in
            Text(old.name + " · " + old.comparisonVersion(for: app.sourceID) + " → " + (app.version.isEmpty ? L("Unknown") : app.version))
        }
    }

    private func start(confirmedID: UUID? = nil) {
        guard let url = URL(string: app.downloadURL), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), url.host != nil else {
            state.show(L("Invalid URL"))
            return
        }
        Task { await state.download(url, name: app.name, repo: app, confirmedID: confirmedID) }
    }
}

private struct DownloadButtonStyle: ButtonStyle {
    let detail: Bool
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if detail { PrimaryButtonStyle(fullWidth: false).makeBody(configuration: configuration) }
        else { SmallButtonStyle().makeBody(configuration: configuration) }
    }
}

struct RepoAppDetail: View {
    @EnvironmentObject var state: AppState
    let app: RepoApp
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            SayoBackground()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    hero
                    metadata
                    if !app.screenshots.isEmpty { screenshots }
                    if !app.description.isEmpty { about }
                    ReleaseHistory(app: app)
                }
                .padding(.horizontal, Theme.Space.screen)
                .padding(.vertical, 16)
                .padding(.bottom, 110)
            }
        }
        .navigationBarHidden(false)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Theme.coral.opacity(0.10))
                    .frame(width: 140, height: 140)
                    .blur(radius: 20)
                AppIconView(image: nil, url: app.iconURL, size: 100)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.5 : 0.16), radius: 20, y: 12)
            }
            VStack(spacing: 4) {
                Text(app.name)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundColor(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                Text(app.developer)
                    .font(SayoType.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            SourceDownloadButton(app: app, detail: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private var metadata: some View {
        HStack(spacing: 0) {
            if !app.version.isEmpty {
                LabeledValue(label: L("Version"), value: app.version)
                DividerSoft().frame(height: 28).padding(.horizontal, 12)
            }
            if app.size > 0 {
                LabeledValue(label: L("Size"), value: formatSize(app.size))
                if !app.bundleID.isEmpty {
                    DividerSoft().frame(height: 28).padding(.horizontal, 12)
                }
            }
            if !app.bundleID.isEmpty {
                LabeledValue(label: L("Bundle ID"), value: app.bundleID)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
        )
    }

    private var screenshots: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: L("Screenshots"))
            ScreenshotStrip(images: app.screenshots, height: 360)
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionLabel(title: L("About this app"))
            Text(app.description)
                .font(SayoType.body)
                .foregroundColor(Theme.textSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
        )
    }
}

struct SourceURLSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    let source: RepoSource?
    @State private var urlText: String
    @State private var errorMessage: String?
    @State private var saving: Task<Void, Never>?
    @FocusState private var focused: Bool

    init(source: RepoSource? = nil) {
        self.source = source
        _urlText = State(initialValue: source?.url ?? "")
    }

    private var disabled: Bool {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        return saving != nil || raw.isEmpty || raw == source?.url
    }

    private func submit() {
        guard !disabled else { return }
        focused = false
        Haptics.medium()
        let raw = urlText
        guard let source else {
            Task { await state.addSource(raw) }
            dismiss()
            return
        }
        errorMessage = nil
        saving = Task {
            defer { saving = nil }
            do {
                try await state.saveSource(raw, replacing: source)
                dismiss()
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 14) {
                            IconBadge(symbol: "globe", tint: Theme.lilac, size: 50)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L(source == nil ? "Add source" : "Edit source URL"))
                                    .font(SayoType.title)
                                    .foregroundColor(Theme.textPrimary)
                                Text(source?.name ?? L("Paste a repository link"))
                                    .lineLimit(1)
                                    .font(SayoType.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            Text("URL")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(0.9)
                                .foregroundColor(Theme.textTertiary)
                            TextField("https://example.com/repo.json", text: $urlText)
                                .font(SayoType.body)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .keyboardType(.URL)
                                .focused($focused)
                                .disabled(saving != nil)
                                .onChange(of: urlText) { _ in errorMessage = nil }
                                .onSubmit(submit)
                                .padding(13)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                        .fill(Theme.surfaceInset.opacity(0.75))
                                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
                                )
                        }
                        Text(L("Works with AltStore, SideStore, Feather and ESign repositories."))
                            .font(SayoType.caption)
                            .foregroundColor(Theme.textTertiary)
                        if let errorMessage {
                            BannerView(kind: .warning, text: errorMessage)
                        }
                        Button(action: submit) {
                            if saving != nil {
                                HStack {
                                    ProgressView().tint(.white)
                                    Text(L("Loading source"))
                                }
                            } else {
                                Label(L(source == nil ? "Add" : "Save"), systemImage: source == nil ? "plus" : "checkmark")
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(disabled)
                        .opacity(disabled && saving == nil ? 0.55 : 1)
                    }
                    .padding(20)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { saving?.cancel(); dismiss() }
                }
            }
            .interactiveDismissDisabled(saving != nil)
            .onDisappear { saving?.cancel() }
            .onAppear { focused = source == nil }
        }
        .navigationViewStyle(.stack)
    }
}

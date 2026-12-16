import SwiftUI

struct SourcesView: View {
    @EnvironmentObject var state: AppState
    @State private var adding = false
    @State private var editing: RepoSource?
    @State private var search = ""
    @State private var filter: UUID?
    @State private var sourceInfo: RepoSource?
    @State private var section = 0

    var allApps: [RepoApp] {
        let apps = state.sources.filter { filter == nil || $0.id == filter }.flatMap { $0.apps }
        if search.isEmpty { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(search)
                || $0.bundleID.localizedCaseInsensitiveContains(search)
                || $0.developer.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground(accent: Theme.lilac)
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 18) {
                        header
                        PageTitle(eyebrow: L("Discover"),
                                  title: L("Sources"),
                                  subtitle: L("Browse repositories and download apps in a tap."))
                            .padding(.top, 2)
                        SearchField(text: $search, placeholder: L("Search apps"))
                        if state.sources.isEmpty {
                            emptySources
                        } else {
                            sourcesStrip
                            appsSection
                        }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, 8)
                    .padding(.bottom, 110)
                }
                .refreshable { await state.refreshSources(force: true) }
            }
            .navigationBarHidden(true)
            .hideSystemTabBar()
            .sheet(item: $sourceInfo) { source in
                SourceInfoSheet(id: source.id)
            }
            .sheet(isPresented: $adding) {
                SourceURLSheet()
            }
            .sheet(item: $editing) { source in
                if #available(iOS 16, *) {
                    SourceURLSheet(source: source).presentationDetents([.medium, .large])
                } else {
                    SourceURLSheet(source: source)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var header: some View {
        BrandHeader(compact: true, trailing: AnyView(
            Button {
                Haptics.light()
                adding = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.surface).overlay(Circle().stroke(Theme.border, lineWidth: 0.7)))
            }
            .accessibilityLabel(L("Add source"))
            .accessibilityIdentifier("sources.add")
        ))
    }

    private var sourcesStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(title: L("Your sources"), accessory: "\(state.sources.count)")
                if #unavailable(iOS 16) {
                    Button { Task { await state.refreshSources(force: true) } } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                    }.accessibilityLabel(L("Refresh"))
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { filter = nil }
                    } label: {
                        allSourcesCard
                    }
                    .buttonStyle(PressableStyle())

                    ForEach(state.sources) { source in
                        Button {
                            Haptics.selection()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                filter = filter == source.id ? nil : source.id
                            }
                        } label: {
                            sourceCard(source)
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu {
                            Button { Task { await state.refreshSources(only: source.id) } } label: {
                                Label(L("Refresh this source"), systemImage: "arrow.clockwise")
                            }
                            .disabled(state.sourceRefreshes[source.id]?.running == true)
                            Button { sourceInfo = source } label: {
                                Label(L("Source information"), systemImage: "info.circle")
                            }
                            Button { editing = source } label: {
                                Label(L("Edit source URL"), systemImage: "pencil")
                            }
                            Button { UIPasteboard.general.string = source.url } label: { Label(L("Copy link"), systemImage: "doc.on.doc") }
                            Button(role: .destructive) {
                                state.removeSource(source)
                                if filter == source.id { filter = nil }
                            } label: { Label(L("Remove"), systemImage: "trash") }
                        }
                    }
                }
                .padding(.horizontal, 1)
            }
        }
    }

    private var allSourcesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(filter == nil ? AnyShapeStyle(Theme.inkGradient) : AnyShapeStyle(Theme.surfaceInset))
                    .frame(width: 38, height: 38)
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(filter == nil ? .white : Theme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(L("All sources"))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                Text("\(state.sources.reduce(0) { $0 + $1.apps.count })")
                    .font(SayoType.micro)
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .frame(width: 118, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .stroke(filter == nil ? Theme.coral.opacity(0.32) : Theme.border, lineWidth: filter == nil ? 1.1 : 0.7)
                )
        )
    }

    private func sourceCard(_ source: RepoSource) -> some View {
        let selected = filter == source.id
        let refresh = state.sourceRefreshes[source.id]
        return VStack(alignment: .leading, spacing: 9) {
            AppIconView(image: nil, url: source.iconURL, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(source.name)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    Text("\(source.apps.count)")
                    Text(L("Apps"))
                    Text("·")
                    if refresh?.running == true {
                        Text(L("Refreshing…"))
                    } else if refresh?.error != nil {
                        Label(L("Refresh failed"), systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(Theme.warning)
                    } else if let date = source.lastRefresh {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            Text(context.date.timeIntervalSince(date) < 60 ? L("Just now") : date.sayoRelative)
                        }
                    } else {
                        Text(L("Unknown"))
                    }
                }
                .font(SayoType.micro)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(Theme.textTertiary)
            }
        }
        .frame(width: 118, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .stroke(selected ? Theme.coral.opacity(0.34) : Theme.border, lineWidth: selected ? 1.1 : 0.7)
                )
        )
    }

    private var appsSection: some View {
        let apps = allApps
        let available = state.availableUpdates(in: apps)
        let visible = section == 0 ? apps : available
        let scoped = state.sources.filter { filter == nil || filter == $0.id }
        let failed = scoped.contains { state.sourceRefreshes[$0.id]?.error != nil }
        let refreshing = scoped.contains { state.sourceRefreshes[$0.id]?.running == true }
        return VStack(spacing: 12) {
            SayoSegmentedControl(selection: $section, items: [
                (L("All apps"), apps.count), (L("Available updates"), available.count)
            ])
            if failed {
                BannerView(kind: .warning, text: L("Some sources failed to refresh. Showing saved results."))
            }
            if visible.isEmpty {
                if section == 1 && search.isEmpty {
                    EmptyState(title: refreshing ? L("Checking for updates…") : L("No updates found"),
                               subtitle: L("Updates are checked for imported apps only."),
                               symbol: "arrow.triangle.2.circlepath")
                } else {
                    EmptyState(title: L("Nothing found"),
                               subtitle: L("Try another search or refresh your sources."),
                               symbol: "magnifyingglass")
                }
            }
            LazyVStack(spacing: 10) {
                ForEach(visible) { app in
                    RepoAppRow(app: app, updateSource: section == 1 ? scoped.first { $0.id == app.sourceID }?.name : nil)
                }
            }
        }
    }

    private var emptySources: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Theme.lilac.opacity(0.08)).frame(width: 108, height: 108)
                Circle().stroke(Theme.lilac.opacity(0.12), lineWidth: 1).frame(width: 82, height: 82)
                Image(systemName: "globe")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(Theme.gradient)
            }
            VStack(spacing: 6) {
                Text(L("No sources"))
                    .font(SayoType.title3)
                    .foregroundColor(Theme.textPrimary)
                Text(L("Add an AltStore, SideStore, Feather or ESign repository URL to browse apps."))
                    .font(SayoType.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { adding = true } label: {
                Label(L("Add source"), systemImage: "plus")
            }
            .buttonStyle(SmallButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface.opacity(0.6))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                        .foregroundColor(Theme.border)
                )
        )
    }
}

private struct SourceInfoSheet: View {
    @EnvironmentObject private var state: AppState
    let id: UUID

    var body: some View {
        ZStack {
            SayoBackground(accent: Theme.lilac)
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

struct RepoAppRow: View {
    @EnvironmentObject var state: AppState
    let app: RepoApp
    var updateSource: String? = nil

    var body: some View {
        let task = state.downloads.first { $0.matches(app) }
        return HStack(spacing: 10) {
            NavigationLink(destination: RepoAppDetail(app: app)) {
                HStack(spacing: 13) {
                    AppIconView(image: nil, url: app.iconURL, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name)
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)
                        Text(task?.status ?? updateSource ?? (app.subtitle.isEmpty ? app.developer : app.subtitle))
                            .font(SayoType.micro)
                            .foregroundColor(Theme.textTertiary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if updateSource != nil, let local = state.localApp(app.bundleID) {
                                Pill(text: local.version + " → " + app.version).minimumScaleFactor(0.7)
                            } else {
                                if !app.version.isEmpty { Pill(text: "v" + app.version) }
                                if app.size > 0 { Pill(text: formatSize(app.size), color: Theme.textSecondary) }
                                if app.version.isEmpty && app.size <= 0 { Pill(text: "0").hidden() }
                            }
                        }
                        .opacity(task?.importing == false ? 0 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .leading) {
                            if let task, !task.importing {
                                Text(task.byteCount).font(SayoType.micro).monospacedDigit()
                                    .foregroundColor(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            SourceDownloadButton(app: app)
                .frame(width: 88, height: 56)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
                .shadow(color: Color.black.opacity(0.03), radius: 12, y: 5)
        )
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
            SayoBackground(accent: Theme.lilac)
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

private struct SourceURLSheet: View {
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
                SayoBackground(accent: Theme.lilac)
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

import SwiftUI

struct SourcesView: View {
    @ObservedObject private var updatePreferences = SourceUpdatePreferences.shared
    @Environment(\.sayoAccent) private var accent
    @EnvironmentObject var state: AppState
    @State private var adding = false
    @State private var editing: RepoSource?
    @State private var search = ""
    @State private var filter: UUID?
    @State private var sourceInfo: RepoSource?
    @State private var section = 0

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        HStack(spacing: 4) {
                            PageTitle(title: L("Sources"))
                            if #unavailable(iOS 16) {
                                Button { Task { await state.refreshSources(force: true) } } label: {
                                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                                }.accessibilityLabel(L("Refresh"))
                            }
                            Button { Haptics.light(); adding = true } label: { AddPageIcon() }
                                .accessibilityLabel(L("Add source")).accessibilityIdentifier("sources.add")
                        }
                        if state.sources.isEmpty {
                            EmptyState(title: L("No sources"), subtitle: L("Add an AltStore, SideStore, Feather or ESign repository URL to browse apps."), symbol: "globe")
                            Button { adding = true } label: { Label(L("Add source"), systemImage: "plus") }
                                .buttonStyle(SmallButtonStyle())
                        } else {
                            SearchField(text: $search, placeholder: L("Search apps"))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    chip(nil)
                                    ForEach(state.sources) { source in
                                        chip(source).contextMenu { actions(source) }
                                    }
                                }
                            }
                            appsSection
                        }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, 8).padding(.bottom, 110)
                }
                .refreshable { await state.refreshSources(force: true) }
            }
            .navigationBarHidden(true)
            .hideSystemTabBar()
            .sheet(item: $sourceInfo) { SourceInfoSheet(id: $0.id) }
            .sheet(isPresented: $adding) {
                if #available(iOS 16, *) { SourceURLSheet().presentationDetents([.medium, .large]) }
                else { SourceURLSheet() }
            }
            .sheet(item: $editing) { source in
                if #available(iOS 16, *) { SourceURLSheet(source: source).presentationDetents([.medium, .large]) }
                else { SourceURLSheet(source: source) }
            }
        }.navigationViewStyle(.stack)
    }

    private func chip(_ source: RepoSource?) -> some View {
        let selected = filter == source?.id
        let refresh = source.flatMap { state.sourceRefreshes[$0.id] }
        return Button {
            Haptics.selection()
            filter = selected ? nil : source?.id
        } label: {
            HStack(spacing: 6) {
                if refresh?.running == true { ProgressView().scaleEffect(0.7) }
                else if refresh?.error != nil { Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel(L("Refresh failed")) }
                Text(source?.name ?? L("All")).font(SayoType.captionStrong).lineLimit(1).frame(maxWidth: 200)
            }
            .foregroundColor(selected ? accent.onFill : Theme.textSecondary)
            .padding(.horizontal, 14).frame(minHeight: 34)
            .background(selected ? accent.fill : Theme.surface, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func actions(_ source: RepoSource) -> some View {
        Button { Task { await state.refreshSources(only: source.id) } } label: {
            Label(L("Refresh this source"), systemImage: "arrow.clockwise")
        }.disabled(state.sourceRefreshes[source.id]?.running == true)
        Button { sourceInfo = source } label: { Label(L("Source information"), systemImage: "info.circle") }
        Button { editing = source } label: { Label(L("Edit source URL"), systemImage: "pencil") }
        Button { UIPasteboard.general.string = source.url } label: { Label(L("Copy link"), systemImage: "doc.on.doc") }
        Button(role: .destructive) {
            state.removeSource(source)
            if filter == source.id { filter = nil }
        } label: { Label(L("Remove"), systemImage: "trash") }
    }

    private var appsSection: some View {
        let scoped = state.sources.filter { filter == nil || filter == $0.id }
        let apps = scoped.flatMap(\.apps).filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.bundleID.localizedCaseInsensitiveContains(search)
                || $0.developer.localizedCaseInsensitiveContains(search)
        }
        let available = state.availableUpdates(in: apps)
        let visible = section == 0 ? apps : available
        let refreshing = scoped.contains { state.sourceRefreshes[$0.id]?.running == true }
        return VStack(spacing: 12) {
            SayoSegmentedControl(selection: $section, items: [
                (L("All apps"), apps.count), (L("Available updates"), available.count)
            ])
            if scoped.contains(where: { state.sourceRefreshes[$0.id]?.error != nil }) {
                BannerView(kind: .warning, text: L("Some sources failed to refresh. Showing saved results."))
            }
            if visible.isEmpty {
                if section == 1 && search.isEmpty {
                    EmptyState(title: refreshing ? L("Checking for updates…") : L("No updates found"),
                               subtitle: L("Updates are checked for imported apps only."), symbol: "arrow.triangle.2.circlepath")
                } else {
                    EmptyState(title: L("Nothing found"), subtitle: L("Try another search or refresh your sources."), symbol: "magnifyingglass")
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { app in
                        RepoAppRow(app: app, updateSource: section == 1 ? scoped.first { $0.id == app.sourceID }?.name : nil)
                        if app.id != visible.last?.id { DividerSoft().padding(.leading, 72) }
                    }
                }.background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
        }
    }
}

private struct RepoAppRow: View {
    @EnvironmentObject var state: AppState
    let app: RepoApp
    let updateSource: String?

    private var metadata: String {
        var values = [String]()
        if updateSource != nil, let local = state.localApp(for: app) { values.append(local.version + " → " + app.version) }
        else if !app.version.isEmpty { values.append("v" + app.version) }
        if app.size > 0 { values.append(formatSize(app.size)) }
        return values.isEmpty ? app.developer : values.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 8) {
            NavigationLink(destination: RepoAppDetail(app: app)) {
                HStack(spacing: 10) {
                    AppIconView(image: nil, url: app.iconURL, size: 50)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
                        if let task = state.downloads.first(where: { $0.matches(app) }) {
                            Text(task.status)
                            if !task.importing { Text(task.byteCount).monospacedDigit() }
                        } else {
                            Text(metadata)
                            if let updateSource { Text(updateSource).font(SayoType.micro) }
                        }
                    }.font(SayoType.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(PressableStyle())
            SourceDownloadButton(app: app).frame(width: 88, height: 50)
        }.padding(.horizontal, 12).padding(.vertical, 10)
    }
}

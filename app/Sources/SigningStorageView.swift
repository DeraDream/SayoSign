import SwiftUI

struct SigningStorageView: View {
    enum Category: String, CaseIterable {
        case library = "Imported apps", signed = "Signed IPA files", history = "Signing history"
        case plugins = "Saved plugins", icons = "Saved icons"
        case permissions = "Entitlement files", cache = "Temporary files", log = "Installation log"

        var badge: (symbol: String, tint: Color) {
            switch self {
            case .library: return ("square.grid.2x2.fill", Theme.lilac)
            case .signed: return ("shippingbox.fill", Theme.coral)
            case .history: return ("clock.fill", Theme.info)
            case .plugins: return ("puzzlepiece.extension.fill", Theme.mint)
            case .icons: return ("photo.fill", Theme.rose)
            case .permissions: return ("lock.shield.fill", Theme.gold)
            case .cache: return ("externaldrive.fill", Theme.info)
            case .log: return ("doc.text.fill", Theme.mint)
            }
        }
    }

    struct Item: Identifiable {
        let category: Category
        let file: URL
        let title: String
        var detail = ""
        var disabled = false
        var size: Int64 = 0
        var id: URL { file }
    }

    @EnvironmentObject private var state: AppState
    @ObservedObject private var store = SigningStore.shared
    @ObservedObject private var pluginSets = PluginSetStore.shared
    @State private var items: [Item] = []
    @State private var selected = Set<URL>()
    @State private var loading = true
    @State private var confirm = false
    @State private var failed = false

    var body: some View {
        ZStack {
            SayoBackground()
            VStack(spacing: 12) {
                HStack {
                    SigningSheetHeader(title: L("Manage storage"))
                    Button(LF("Delete (%d)", selected.count), role: .destructive) { confirm = true }
                        .buttonStyle(SmallButtonStyle(filled: false))
                        .disabled(loading || selected.isEmpty)
                        .opacity(loading || selected.isEmpty ? 0.45 : 1)
                }
                .padding(.horizontal, Theme.Space.screen)
                .padding(.top, 16)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        summary
                        let categories = Category.allCases.filter { category in items.contains { $0.category == category } }
                        if !categories.isEmpty {
                            LazyVStack(spacing: 0) {
                                ForEach(categories, id: \.self) { category in
                                    if category != categories.first { DividerSoft() }
                                    group(category, items.filter { $0.category == category })
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 4)
                            .sayoSurface()
                        }
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.vertical, 8)
                }
            }
            .confirmationDialog(LF("Permanently delete %d items (%@)?", selected.count, total(items.filter { selected.contains($0.id) })),
                                isPresented: $confirm, titleVisibility: .visible) {
                Button(L("Delete"), role: .destructive) { Task { await remove() } }
            }
            .alert(L("Some files could not be deleted or are in use."), isPresented: $failed) { Button(L("OK")) {} }
            .task { await refresh() }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            SayoCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "internaldrive.fill", tint: Theme.lilac, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Managed files")).font(SayoType.caption).foregroundColor(Theme.textSecondary)
                            if loading { ProgressView() }
                            else { Text(total(items)).font(SayoType.title).foregroundColor(Theme.textPrimary) }
                        }
                    }
                    let bytes = items.reduce(Int64(0)) { $0 + $1.size }
                    if bytes > 0 {
                        GeometryReader { proxy in
                            HStack(spacing: 0) {
                                ForEach(Category.allCases, id: \.self) { category in
                                    let size = items.filter { $0.category == category }.reduce(Int64(0)) { $0 + $1.size }
                                    category.badge.tint.frame(width: proxy.size.width * CGFloat(size) / CGFloat(bytes))
                                }
                            }
                        }
                        .frame(height: 8).clipShape(Capsule()).accessibilityHidden(true)
                    }
                    DividerSoft()
                    let cache = items.filter { $0.category == .cache }
                    Button {
                        selected = Set(cache.map(\.id))
                        confirm = true
                    } label: {
                        HStack {
                            Label(L("Clear temporary files"), systemImage: "trash")
                            Spacer()
                            if !cache.isEmpty { Text(total(cache)) }
                        }
                        .font(SayoType.captionStrong)
                        .foregroundColor(cache.isEmpty ? Theme.textTertiary : Theme.coral)
                        .contentShape(Rectangle())
                    }.buttonStyle(PressableStyle()).disabled(loading || cache.isEmpty)
                }
            }
            Text(L("Quick cleanup only removes old work folders. Deleting an app or IPA does not delete history. In-use files and referenced resources are protected. Logs are in memory."))
                .font(SayoType.micro).foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
    }

    private func total(_ rows: [Item]) -> String { formatSize(rows.reduce(Int64(0)) { $0 + $1.size }) }

    private func group(_ category: Category, _ rows: [Item]) -> some View {
        let ids = Set(rows.filter { !$0.disabled }.map(\.id))
        let all = ids.isSubset(of: selected)
        return DisclosureGroup {
            VStack(spacing: 0) {
                Button(L(all ? "Deselect all" : "Select all")) {
                    if all { selected.subtract(ids) } else { selected.formUnion(ids) }
                }
                .font(SayoType.captionStrong).disabled(ids.isEmpty)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.vertical, 8)
                ForEach(rows) { row in
                    DividerSoft()
                    Button {
                        if !selected.insert(row.id).inserted { selected.remove(row.id) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: row.disabled ? "lock.fill" : selected.contains(row.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(selected.contains(row.id) ? Theme.coral : Theme.textTertiary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.title).font(SayoType.body).foregroundColor(Theme.textPrimary)
                                if !row.detail.isEmpty { Text(row.detail).font(SayoType.micro).foregroundColor(Theme.textTertiary) }
                            }
                            Spacer(minLength: 4)
                            Text(formatSize(row.size)).font(SayoType.caption).foregroundColor(Theme.textSecondary)
                        }
                        .padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(PressableStyle()).disabled(row.disabled)
                }
            }
        } label: {
            HStack(spacing: 10) {
                IconBadge(symbol: category.badge.symbol, tint: category.badge.tint, size: 32)
                Text(L(category.rawValue)).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
                Pill(text: String(rows.count), color: category.badge.tint)
                Spacer(minLength: 0)
                Text(total(rows)).font(SayoType.captionStrong).foregroundColor(Theme.textSecondary)
            }.padding(.vertical, 11).contentShape(Rectangle())
        }.tint(Theme.lilac)
    }

    private static func staleFolders() -> [URL] {
        let urls = (try? Paths.fm.contentsOfDirectory(at: Paths.workRoot, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return urls.filter {
            let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return $0.lastPathComponent != Paths.runID && UUID(uuidString: $0.lastPathComponent) != nil &&
                v?.isDirectory == true && v?.isSymbolicLink == false
        }
    }

    @MainActor private func refresh() async {
        loading = true
        selected.removeAll()
        var rows = state.library.map {
            Item(category: .library, file: Paths.library.appendingPathComponent($0.id.uuidString), title: $0.name,
                 detail: $0.bundleID, disabled: state.processing.contains($0.id))
        }
        rows += state.signed.map {
            Item(category: .signed, file: state.ipaURL($0), title: state.ipaURL($0).lastPathComponent,
                 detail: $0.signedAt.formatted(), disabled: state.protectedIPA($0))
        }
        rows += store.history.map {
            Item(category: .history, file: store.file($0.id), title: $0.name,
                 detail: ($0.originalID ?? "") + " " + $0.modified.formatted())
        }
        let refs = store.references.union(pluginSets.references)
        rows += SigningAssets.files().map {
            let used = store.unreadable || pluginSets.unreadable || refs.contains(SigningAssets.key($0)) || !state.processing.isEmpty
            let group: Category = SigningAssets.isPlugin($0) ? .plugins : $0.pathExtension == "png" ? .icons : .permissions
            return Item(category: group, file: $0, title: $0.lastPathComponent,
                        detail: L(used ? "Protected resource" : "Unreferenced resource"), disabled: used)
        }
        rows += Self.staleFolders().map { Item(category: .cache, file: $0, title: $0.lastPathComponent) }
        let log = InstallLog.shared.entries
        if !log.isEmpty {
            rows.append(Item(category: .log, file: URL(string: "memory://install")!, title: LF("%d entries", log.count),
                             size: Int64(log.reduce(0) { $0 + $1.line.utf8.count })))
        }
        items = await Task.detached(priority: .utility) { [rows] in
            rows.map { item in
                var result = item
                if item.file.isFileURL, let v = try? item.file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]) {
                    result.size = v.isDirectory == true ? AppState.folderSize(item.file) : Int64(v.fileSize ?? 0)
                }
                return result
            }
        }.value
        loading = false
    }

    @MainActor private func remove() async {
        loading = true
        var skipped = false
        for item in items where selected.contains(item.id) && !item.disabled {
            do {
                let file = item.file
                switch item.category {
                case .library:
                    guard let app = state.library.first(where: { $0.id.uuidString == file.lastPathComponent }),
                          state.deleteLibrary(app) else { skipped = true; continue }
                case .signed:
                    guard let app = state.signed.first(where: { state.ipaURL($0) == file }),
                          state.deleteSigned(app) else { skipped = true; continue }
                case .history:
                    guard let record = store.history.first(where: { store.file($0.id) == file }) else { continue }
                    try store.remove(record.id)
                case .plugins, .icons, .permissions:
                    let key = SigningAssets.key(file)
                    guard state.processing.isEmpty, !store.unreadable, !pluginSets.unreadable,
                          !store.references.contains(key), !pluginSets.references.contains(key),
                          try SigningAssets.resolve(key).path == file.path else { skipped = true; continue }
                    try Paths.fm.removeItem(at: file)
                    let folder = file.deletingLastPathComponent()
                    if key.hasPrefix("SigningAssets/"), try Paths.fm.contentsOfDirectory(atPath: folder.path).isEmpty {
                        try Paths.fm.removeItem(at: folder)
                    }
                case .cache:
                    guard Self.staleFolders().contains(file) else { skipped = true; continue }
                    try Paths.fm.removeItem(at: file)
                case .log: InstallLog.shared.clear()
                }
            } catch { skipped = true }
        }
        await refresh()
        failed = skipped
    }
}

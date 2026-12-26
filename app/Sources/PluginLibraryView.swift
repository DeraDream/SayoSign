import SwiftUI
import UniformTypeIdentifiers

/// Uses the same persistent assets and path validation as the signing screen.
struct PluginLibraryView: View {
    var isRoot = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var state: AppState
    @ObservedObject private var metadata = PluginMetadataStore.shared
    @ObservedObject private var pluginSets = PluginSetStore.shared
    @State private var plugins: [URL] = []
    @State private var error: String?
    @State private var editing: URL?
    @State private var group = ""
    @State private var version = ""
    @State private var package = ""
    @State private var favorite = false
    @State private var filter = 0
    @State private var deleting: URL?
    @State private var inspection: PluginInspection?
    @State private var inspectionError: String?
    @State private var duplicatesMessage: String?
    @State private var checkingDuplicates = false

    private var visiblePlugins: [URL] {
        let selected = plugins.filter { file in
            let item = metadata.values[SigningAssets.key(file)]
            return filter == 0 || (filter == 1 && item?.favorite == true) || (filter == 2 && item?.lastUsed != nil)
        }
        if filter == 2 {
            return selected.sorted { (metadata.values[SigningAssets.key($0)]?.lastUsed ?? .distantPast) > (metadata.values[SigningAssets.key($1)]?.lastUsed ?? .distantPast) }
        }
        return selected
    }
    private var groups: [String] {
        Array(Set(visiblePlugins.map { metadata.values[SigningAssets.key($0)]?.group ?? "" })).sorted()
    }

    var body: some View {
        NavigationView {
            List {
                Picker(L("Plugin library"), selection: $filter) {
                    Text(L("All")).tag(0); Text(L("Favorites")).tag(1); Text(L("Recent")).tag(2)
                }.pickerStyle(.segmented)
                if plugins.isEmpty {
                    Text(L("No saved plugins. Import a .dylib, .deb or .framework."))
                        .foregroundColor(.secondary)
                }
                if pluginSets.unreadable {
                    Text(L("Plugin sets could not be read; the original file was preserved.")).foregroundColor(.orange)
                } else if !pluginSets.sets.isEmpty {
                    Section(header: Text(L("Plugin sets")), footer: Text(L("Swipe to delete a set. Plugin files are not deleted."))) {
                        ForEach(pluginSets.sets) { set in
                            HStack {
                                Image(systemName: "square.stack.3d.up.fill")
                                Text(set.name)
                                Spacer()
                                Text(LF("%d plugins", set.plugins.count)).foregroundColor(.secondary)
                            }
                        }.onDelete { offsets in
                            let ids = offsets.map { pluginSets.sets[$0].id }
                            for id in ids {
                                do { try pluginSets.remove(id) } catch { self.error = error.localizedDescription; break }
                            }
                        }
                    }
                }
                ForEach(groups, id: \.self) { group in
                    Section(header: Text(group.isEmpty ? L("Uncategorized") : group)) {
                        ForEach(visiblePlugins.filter { (metadata.values[SigningAssets.key($0)]?.group ?? "") == group }, id: \.self) { plugin in
                            Button {
                                let item = metadata.values[SigningAssets.key(plugin)] ?? PluginMetadata()
                                self.group = item.group; version = item.version; package = item.package ?? ""; favorite = item.favorite == true; editing = plugin
                                inspection = nil; inspectionError = nil; duplicatesMessage = nil
                                Task {
                                    do {
                                        let info = try await Task.detached(priority: .utility) { try PluginInspection.inspect(plugin) }.value
                                        if editing == plugin { inspection = info }
                                    } catch { if editing == plugin { inspectionError = error.localizedDescription } }
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "puzzlepiece.extension")
                                    VStack(alignment: .leading) {
                                        Text(plugin.lastPathComponent)
                                        Text(plugin.pathExtension.uppercased() + (metadata.values[SigningAssets.key(plugin)]?.version.isEmpty == false ? " · " + (metadata.values[SigningAssets.key(plugin)]?.version ?? "") : ""))
                                            .font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer(); Image(systemName: "chevron.right").foregroundColor(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(L("Plugin library"))
            .navigationBarItems(leading: Group { if !isRoot { Button(L("Close")) { dismiss() } } }, trailing: Button(L("Import")) { pick() }.accessibilityIdentifier("plugins.import"))
            .onAppear { refresh() }
            .onChange(of: phase) { if $0 == .active { refresh() } }
            .onChange(of: state.tab) { if $0 == 1 { refresh() } }
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                NavigationView {
                    Form {
                        Text(editing?.lastPathComponent ?? "")
                        if let file = editing {
                            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                            if size > 0 { HStack { Text(L("Size")); Spacer(); Text(formatSize(Int64(size))) } }
                            let count = SigningStore.shared.history.filter { $0.config.plugins.contains(SigningAssets.key(file)) }.count
                            HStack { Text(L("Used in signing history")); Spacer(); Text(String(count)) }
                        }
                        Toggle(L("Favorite"), isOn: $favorite)
                        TextField(L("Folder"), text: $group)
                        TextField(L("Plugin package"), text: $package)
                        TextField(L("Version label"), text: $version)
                        Text(L("Files with the same package and version are selected together. Choosing another version replaces the previous version in the signing draft."))
                            .font(.caption).foregroundColor(.secondary)
                        if let inspection {
                            if let deb = inspection.deb {
                                HStack { Text(L("Package")); Spacer(); Text(deb.package) }
                                HStack { Text(L("Version")); Spacer(); Text(deb.version) }
                                if !deb.architecture.isEmpty { HStack { Text(L("Architecture")); Spacer(); Text(deb.architecture) } }
                                if !deb.depends.isEmpty { Text(L("Declared dependencies") + ": " + deb.depends).font(.caption) }
                                Text(L("DEB metadata is informational; embedded binaries and runtime dependencies are not verified."))
                                    .font(.caption).foregroundColor(.secondary)
                            } else {
                                HStack { Text(L("Architectures")); Spacer(); Text(inspection.architectures.joined(separator: ", ")) }
                            }
                            if !inspection.dependencies.isEmpty {
                                Text(L("Dependencies")).font(.headline)
                                ForEach(inspection.dependencies, id: \.self) { dependency in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(dependency).font(.caption).textSelection(.enabled)
                                        Text(PluginInspection.dependencyHint(dependency, library: plugins)).font(.caption2).foregroundColor(.secondary)
                                    }
                                }
                                Text(L("Dependency names are informational; check that required libraries are available."))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        } else if let inspectionError {
                            Text(inspectionError).font(.caption).foregroundColor(.secondary)
                        } else { ProgressView() }
                        Button(L("Find duplicate files")) {
                            guard let file = editing else { return }
                            checkingDuplicates = true
                            let all = plugins
                            Task {
                                do {
                                    let matches = try await Task.detached(priority: .utility) { try PluginDuplicates.matches(file, among: all) }.value
                                    if editing == file { duplicatesMessage = matches.isEmpty ? L("No duplicates found") : matches.map(\.lastPathComponent).joined(separator: "\n") }
                                } catch { if editing == file { duplicatesMessage = error.localizedDescription } }
                                checkingDuplicates = false
                            }
                        }.disabled(checkingDuplicates)
                        if let duplicatesMessage { Text(duplicatesMessage).font(.caption).foregroundColor(.secondary) }
                        Button(L("Delete"), role: .destructive) {
                            let file = editing; editing = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { deleting = file }
                        }
                    }
                    .navigationTitle(L("Plugin details"))
                    .navigationBarItems(leading: Button(L("Cancel")) { editing = nil }, trailing: Button(L("Save")) {
                        if let editing {
                            let name = package.trimmingCharacters(in: .whitespacesAndNewlines)
                            var item = metadata.values[SigningAssets.key(editing)] ?? PluginMetadata()
                            item.group = group.trimmingCharacters(in: .whitespacesAndNewlines)
                            item.version = version.trimmingCharacters(in: .whitespacesAndNewlines)
                            item.package = name.isEmpty ? nil : name
                            item.favorite = favorite
                            metadata.update(SigningAssets.key(editing), metadata: item)
                        }
                        editing = nil
                    })
                }.navigationViewStyle(.stack)
            }
            .confirmationDialog(L("Delete this plugin?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button(L("Delete"), role: .destructive) { if let file = deleting { remove(file) }; deleting = nil }
            }
            .alert(L("Plugin library"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("OK")) { error = nil }
            } message: { Text(error ?? "") }
        }.navigationViewStyle(.stack)
    }

    private func refresh() {
        plugins = SigningAssets.files().filter(SigningAssets.isPlugin)
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func remove(_ file: URL) {
        do {
            let key = SigningAssets.key(file)
            let history = SigningStore.shared
            let sets = PluginSetStore.shared
            guard state.processing.isEmpty, !history.unreadable, !sets.unreadable,
                  !history.references.contains(key), !sets.references.contains(key),
                  try SigningAssets.resolve(key).path == file.path else {
                throw SayoError(L("This plugin is protected by a plugin set, signing history or an active task."))
            }
            try FileManager.default.removeItem(at: file)
            if key.hasPrefix("SigningAssets/") {
                let folder = file.deletingLastPathComponent()
                if (try? FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
            metadata.update(key, metadata: nil)
            refresh()
        } catch { self.error = error.localizedDescription }
    }

    private func pick() {
        FilePicker.shared.pick([.deb, .dylib, .folder, .data], multiple: true) { urls in
            var failures: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    guard SigningAssets.isPlugin(url) else { throw SayoError(L("Unsupported plugin")) }
                    _ = try SigningAssets.store(url)
                } catch { failures.append(url.lastPathComponent + ": " + error.localizedDescription) }
            }
            refresh()
            if !failures.isEmpty { error = failures.joined(separator: "\n") }
        }
    }
}

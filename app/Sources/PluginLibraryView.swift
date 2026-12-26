import SwiftUI
import UniformTypeIdentifiers

/// Uses the same persistent assets and path validation as the signing screen.
struct PluginLibraryView: View {
    var isRoot = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var state: AppState
    @ObservedObject private var metadata = PluginMetadataStore.shared
    @State private var plugins: [URL] = []
    @State private var error: String?
    @State private var editing: URL?
    @State private var group = ""
    @State private var version = ""
    @State private var deleting: URL?

    private var groups: [String] {
        Array(Set(plugins.map { metadata.values[SigningAssets.key($0)]?.group ?? "" })).sorted()
    }

    var body: some View {
        NavigationView {
            List {
                if plugins.isEmpty {
                    Text(L("No saved plugins. Import a .dylib, .deb or .framework."))
                        .foregroundColor(.secondary)
                }
                ForEach(groups, id: \.self) { group in
                    Section(header: Text(group.isEmpty ? L("Uncategorized") : group)) {
                        ForEach(plugins.filter { (metadata.values[SigningAssets.key($0)]?.group ?? "") == group }, id: \.self) { plugin in
                            Button {
                                let item = metadata.values[SigningAssets.key(plugin)] ?? PluginMetadata()
                                self.group = item.group; version = item.version; editing = plugin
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
            .navigationBarItems(leading: Group { if !isRoot { Button(L("Close")) { dismiss() } } }, trailing: Button(L("Import")) { pick() })
            .onAppear { refresh() }
            .onChange(of: phase) { if $0 == .active { refresh() } }
            .onChange(of: state.tab) { if $0 == 1 { refresh() } }
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                NavigationView {
                    Form {
                        Text(editing?.lastPathComponent ?? "")
                        TextField(L("Folder"), text: $group)
                        TextField(L("Version label"), text: $version)
                        Button(L("Delete"), role: .destructive) {
                            let file = editing; editing = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { deleting = file }
                        }
                    }
                    .navigationTitle(L("Plugin details"))
                    .navigationBarItems(leading: Button(L("Cancel")) { editing = nil }, trailing: Button(L("Save")) {
                        if let editing {
                            metadata.update(SigningAssets.key(editing), metadata: PluginMetadata(group: group.trimmingCharacters(in: .whitespacesAndNewlines), version: version.trimmingCharacters(in: .whitespacesAndNewlines)))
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
            guard state.processing.isEmpty, !history.unreadable, !history.references.contains(key),
                  try SigningAssets.resolve(key).path == file.path else {
                throw SayoError(L("This plugin is in use by signing history or an active task."))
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

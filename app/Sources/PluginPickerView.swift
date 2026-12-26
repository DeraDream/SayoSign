import SwiftUI

/// Edits a private draft; closing the sheet never changes the signing screen.
struct PluginPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var metadata = PluginMetadataStore.shared
    @ObservedObject private var sets = PluginSetStore.shared
    let files: [URL]
    let onApply: ([URL]) -> Void
    @State private var selected: [URL]
    @State private var search = ""
    @State private var filter = 0
    @State private var replacement: PluginChoice?
    @State private var preview: PluginSet?
    @State private var error: String?

    init(files: [URL], initial: [URL], onApply: @escaping ([URL]) -> Void) {
        self.files = files
        self.onApply = onApply
        var seen = Set<URL>()
        _selected = State(initialValue: initial.filter { seen.insert($0).inserted })
    }

    private var choices: [PluginChoice] {
        PluginSelectionLogic.choices(files: files, metadata: metadata.values).filter { choice in
            let items = choice.files.compactMap { metadata.values[SigningAssets.key($0)] }
            let matchesFilter = filter == 0 || (filter == 1 && items.contains { $0.favorite == true }) ||
                (filter == 2 && items.contains { $0.lastUsed != nil })
            let matchesSearch = search.isEmpty || choice.title.localizedCaseInsensitiveContains(search) ||
                choice.version.localizedCaseInsensitiveContains(search) || choice.files.contains { $0.lastPathComponent.localizedCaseInsensitiveContains(search) }
            return matchesFilter && matchesSearch
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    TextField(L("Search plugins"), text: $search)
                        .textInputAutocapitalization(.never).disableAutocorrection(true)
                        .accessibilityIdentifier("pluginPicker.search")
                    Picker(L("Plugins"), selection: $filter) {
                        Text(L("All")).tag(0); Text(L("Favorites")).tag(1)
                        Text(L("Recent")).tag(2); Text(L("Plugin sets")).tag(3)
                    }.pickerStyle(.segmented)
                }
                if !selected.isEmpty {
                    Section(header: Text(LF("Selected: %d", selected.count))) {
                        ForEach(selected, id: \.self) { file in
                            HStack {
                                Text(file.lastPathComponent).lineLimit(1)
                                if (try? SigningAssets.resolve(SigningAssets.key(file))) == nil {
                                    Text(L("Missing resource")).font(.caption).foregroundColor(.red)
                                }
                                Spacer()
                                Button { selected.removeAll { $0 == file } } label: {
                                    Image(systemName: "minus.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel(L("Remove") + " " + file.lastPathComponent)
                            }
                        }
                    }
                }
                if filter == 3 {
                    Section(header: Text(L("Plugin sets"))) {
                        if sets.unreadable { Text(L("Plugin sets could not be read; the original file was preserved.")).foregroundColor(.secondary) }
                        let matching = sets.sets.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.plugins.contains { $0.localizedCaseInsensitiveContains(search) } }
                        if matching.isEmpty { Text(L("No plugin sets found")).foregroundColor(.secondary) }
                        ForEach(matching) { set in
                            Button { preview = set } label: {
                                HStack {
                                    Image(systemName: "square.stack.3d.up.fill")
                                    Text(set.name); Spacer()
                                    Text(LF("%d plugins", set.plugins.count)).font(.caption).foregroundColor(.secondary)
                                    Image(systemName: "chevron.right").font(.caption)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    Section(header: Text(L("Available plugins")), footer: Text(L("Selecting a package version selects its components. You can remove individual files above."))) {
                        if choices.isEmpty { Text(L("No plugins found")).foregroundColor(.secondary) }
                        ForEach(choices) { choice in
                            Button { choose(choice) } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: indicator(choice)).foregroundColor(Theme.coral).frame(width: 24, height: 28)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(choice.title).font(SayoType.bodyStrong)
                                        Text(choice.subtitle).font(.caption).foregroundColor(.secondary)
                                        if choice.package != nil {
                                            Text(choice.files.map(\.lastPathComponent).joined(separator: " · "))
                                                .font(.caption2).foregroundColor(.secondary).lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }.frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.title + " " + choice.subtitle)
                            .accessibilityValue(PluginSelectionLogic.isSelected(choice, in: selected) ? L("Selected") : L("Not selected"))
                        }
                    }
                }
            }
            .navigationTitle(L("Select plugins"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(leading: Button(L("Cancel")) { dismiss() }, trailing: Button(L("Done")) { finish() })
            .sheet(item: $preview) { set in
                PluginSetPreviewView(set: set) {
                    selected = try sets.resolve(set)
                }
            }
            .confirmationDialog(L("Replace the selected plugin version?"), isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }), titleVisibility: .visible, presenting: replacement) { choice in
                Button(L("Replace version"), role: .destructive) { apply(choice); replacement = nil }
                Button(L("Cancel"), role: .cancel) { replacement = nil }
            } message: { choice in
                Text(LF("Selecting %@ removes the currently selected versions of this package.", choice.title))
            }
            .alert(L("Plugins"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("OK")) { error = nil }
            } message: { Text(error ?? "") }
        }.navigationViewStyle(.stack)
    }

    private func indicator(_ choice: PluginChoice) -> String {
        if PluginSelectionLogic.isSelected(choice, in: selected) { return "checkmark.circle.fill" }
        return choice.files.contains(where: { selected.contains($0) }) ? "minus.circle.fill" : "circle"
    }

    private func choose(_ choice: PluginChoice) {
        if PluginSelectionLogic.replacesVersion(choice, current: selected, metadata: metadata.values) { replacement = choice }
        else { apply(choice) }
    }

    private func apply(_ choice: PluginChoice) {
        do { selected = try PluginSelectionLogic.toggle(choice, current: selected, metadata: metadata.values) }
        catch { self.error = error.localizedDescription }
    }

    private func finish() {
        do {
            guard Set(selected.map { $0.lastPathComponent.lowercased() }).count == selected.count else {
                throw SayoError(L("Plugins with the same filename cannot be selected together. Remove the conflicting file first."))
            }
            for file in selected {
                guard SigningAssets.isPlugin(file), try SigningAssets.resolve(SigningAssets.key(file)).standardizedFileURL == file.standardizedFileURL else {
                    throw SayoError(L("Invalid plugin"))
                }
            }
            onApply(selected)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct PluginSetPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let set: PluginSet
    let apply: () throws -> Void
    @State private var error: String?

    var body: some View {
        NavigationView {
            List {
                Text(L("Applying this set replaces the current selection."))
                    .font(.caption).foregroundColor(.secondary)
                ForEach(Array(set.plugins.enumerated()), id: \.offset) { _, key in
                    HStack {
                        Text(key.components(separatedBy: "/").last ?? key)
                        Spacer()
                        if (try? SigningAssets.resolve(key)) == nil { Text(L("Missing resource")).foregroundColor(.red).font(.caption) }
                    }
                }
                Button(L("Apply set")) {
                    do { try apply(); dismiss() } catch { self.error = error.localizedDescription }
                }.accessibilityIdentifier("pluginPicker.applySet")
            }
            .navigationTitle(set.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(leading: Button(L("Cancel")) { dismiss() })
            .alert(L("Plugin sets"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("OK")) { error = nil }
            } message: { Text(error ?? "") }
        }.navigationViewStyle(.stack)
    }
}

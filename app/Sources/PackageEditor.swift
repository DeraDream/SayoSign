import SwiftUI
import UniformTypeIdentifiers

struct PackageEditor: View {
    enum Page: String, Identifiable {
        case info = "Info.plist", resources = "App resources"
        var id: String { rawValue }
    }

    let page: Page
    let app: URL
    @Binding var draft: PackageDraft
    @Environment(\.dismiss) private var dismiss
    @State private var info: [String: Any] = [:]
    @State private var folder = ""
    @State private var entries: [Entry] = []
    @State private var loaded = false
    @State private var loadError: String?
    @State private var search = ""
    @State private var problem: String?
    @State private var edit: PropertyEdit?

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let directory: Bool
        let size: Int64
    }

    private struct PropertyEdit: Identifiable {
        let id: String
        let field: PackageDraft.Field
    }

    var body: some View {
        NavigationView {
            List {
                if let loadError { Text(loadError).foregroundColor(Theme.danger) }
                else if !loaded { ProgressView() }
                else if page == .info { properties }
                else { resources }
            }
            .searchable(text: $search)
            .navigationTitle(L(page.rawValue))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if page == .info {
                        Button { edit = PropertyEdit(id: "", field: .init()) } label: { Image(systemName: "plus") }
                            .accessibilityLabel(L("Add")).disabled(!loaded)
                    } else if !folder.isEmpty {
                        Button { open((folder as NSString).deletingLastPathComponent) } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel(L("Parent directory"))
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } }
            }
            .task(id: folder) { await load() }
            .sheet(item: $edit) { item in
                PropertyEditor(original: item.id, field: item.field, info: info, draft: $draft)
            }
            .alert(L(page.rawValue), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(L("OK")) { problem = nil }
            } message: { Text(problem ?? "") }
        }
        .navigationViewStyle(.stack)
    }

    private var properties: some View {
        let keys = Set(info.keys).union(draft.properties.keys).sorted().filter(matches)
        return Section {
            ForEach(keys, id: \.self) { key in
                let changed = draft.properties[key]
                let field = changed ?? info[key].flatMap(PackageDraft.Field.read)
                let editable = PackageDraft.editable(key, in: info)
                HStack {
                    Button {
                        if let field { edit = PropertyEdit(id: key, field: field) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(key).font(.system(.subheadline, design: .monospaced)).foregroundColor(.primary)
                            Text(description(field)).lineLimit(2).font(.caption)
                                .foregroundColor(changed == nil ? .secondary : Theme.coral)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!editable || field?.kind == .removed)
                    if changed != nil {
                        Button { draft.properties[key] = nil } label: { Image(systemName: "arrow.uturn.backward") }
                            .buttonStyle(.borderless).accessibilityLabel(L("Undo"))
                    } else if !editable { Image(systemName: "lock").foregroundColor(.secondary) }
                }
                .swipeActions {
                    if editable && field?.kind != .removed {
                        Button(L("Delete"), role: .destructive) {
                            draft.properties[key] = info[key] == nil ? nil : .init(kind: .removed)
                        }
                    }
                }
            }
        } header: { Text(L("Edit top-level values. Managed keys and collections are read-only.")) }
    }

    private func description(_ field: PackageDraft.Field?) -> String {
        guard let field else { return L("Read-only") }
        switch field.kind {
        case .boolean: return L(field.flag ? "Yes" : "No")
        case .removed: return L("Delete")
        default: return L(field.kind.rawValue) + " · " + field.text
        }
    }

    private var resources: some View {
        Section {
            ForEach(entries.filter { matches($0.name) }) { entry in
                if entry.directory {
                    Button { open(entry.id) } label: {
                        Label(entry.name, systemImage: "folder").foregroundColor(.primary)
                    }
                } else {
                    resourceRow(entry)
                }
            }
        } header: {
            Text("/" + folder).textCase(nil)
        } footer: {
            Text(L("Replace or remove supported resources in the output copy only. Executables, signatures and links cannot be edited."))
        }
    }

    private func resourceRow(_ entry: Entry) -> some View {
        let change = draft.resources[entry.id]
        let editable = PackageDraft.canChange(entry.id, executable: info["CFBundleExecutable"] as? String ?? "")
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name)
                switch change {
                case .replace(let data): Text(L("Replace") + " · " + formatSize(Int64(data.count))).foregroundColor(Theme.coral).font(.caption)
                case .remove: Text(L("Delete")).foregroundColor(Theme.danger).font(.caption)
                case nil: Text(formatSize(entry.size)).foregroundColor(.secondary).font(.caption)
                }
            }
            Spacer()
            if editable {
                Menu {
                    Button(L("Replace")) { replace(entry) }
                    Button(L("Delete"), role: .destructive) { changeResource(entry.id, .remove) }
                    if change != nil { Button(L("Undo")) { changeResource(entry.id, nil) } }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                .accessibilityLabel(entry.name)
            } else { Image(systemName: "lock").foregroundColor(.secondary) }
        }
    }

    private func matches(_ text: String) -> Bool { search.isEmpty || text.localizedCaseInsensitiveContains(search) }
    private func open(_ path: String) { loaded = false; search = ""; folder = path }

    private func load() async {
        do {
            loadError = nil
            let root = app, path = folder, listFiles = page == .resources
            info = try PackageDraft.info(in: root)
            if listFiles {
                let items = try await Task.detached(priority: .userInitiated) { () throws -> [Entry] in
                    let dir = try PackageDraft.item(path, in: root, directory: true)
                    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                    let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys))
                    return urls.compactMap { url -> Entry? in
                        guard let props = try? url.resourceValues(forKeys: keys), props.isSymbolicLink == false,
                              props.isDirectory == true || props.isRegularFile == true else { return nil }
                        let name = url.lastPathComponent
                        return Entry(id: path.isEmpty ? name : path + "/" + name, name: name,
                                     directory: props.isDirectory == true, size: Int64(props.fileSize ?? 0))
                    }.sorted { $0.directory != $1.directory ? $0.directory : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                }.value
                guard !Task.isCancelled else { return }
                entries = items
            }
            loaded = true
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription; entries = []; loaded = false }
        }
    }

    private func changeResource(_ path: String, _ value: PackageDraft.Resource?) {
        do { try draft.change(path, to: value) } catch { problem = error.localizedDescription }
    }

    private func replace(_ entry: Entry) {
        FilePicker.shared.pick([.data]) { urls in
            guard let url = urls.first else { return }
            do {
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                guard try file.seekToEnd() <= UInt64(PackageDraft.maxReplacement) else {
                    throw SayoError(L("Replacement limit: 8 MB per file, 32 MB total."))
                }
                try file.seek(toOffset: 0)
                let data = try file.readToEnd() ?? Data()
                changeResource(entry.id, .replace(data))
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct PropertyEditor: View {
    let original: String
    @State var field: PackageDraft.Field
    let info: [String: Any]
    @Binding var draft: PackageDraft
    @State private var newKey = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                if original.isEmpty { TextField(L("Key"), text: $newKey) } else { Text(original) }
                Picker(L("Type"), selection: $field.kind) {
                    ForEach(PackageDraft.Field.Kind.allCases.filter { $0 != .removed }, id: \.self) { kind in
                        Text(L(kind.rawValue)).tag(kind)
                    }
                }
                if field.kind == .boolean { Toggle(L("Value"), isOn: $field.flag) }
                else { TextField(L("Value"), text: $field.text) }
                if let problem { Text(problem).foregroundColor(Theme.danger) }
            }
            .textInputAutocapitalization(.never).disableAutocorrection(true)
            .navigationTitle("Info.plist").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L("Save")) { save() } }
            }
        }.navigationViewStyle(.stack)
    }

    private func save() {
        let key = original.isEmpty ? newKey : original
        guard PackageDraft.editable(key, in: info) else { problem = L("This key is managed or read-only."); return }
        if original.isEmpty && (info[key] != nil || draft.properties[key] != nil) { problem = L("Key already exists"); return }
        do {
            _ = try field.value()
            draft.properties[key] = info[key].flatMap(PackageDraft.Field.read) == field ? nil : field
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

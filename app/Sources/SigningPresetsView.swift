import SwiftUI

struct SigningPresetsView: View {
    let current: SigningConfiguration
    let defaults: SigningConfiguration
    let originalID: String
    let apply: (SigningConfiguration, Bool) -> Void
    @ObservedObject private var store = SigningStore.shared
    @State private var name = ""
    @State private var assets = false
    @State private var certificate = false
    @State private var renaming: SigningRecord?
    @State private var deleting: SigningRecord?
    @State private var message: String?

    private var draft: SigningConfiguration {
        current.preset(includeAssets: assets, includeCertificate: certificate)
    }

    var body: some View {
        ZStack {
            SayoBackground()
            VStack(spacing: 12) {
                SigningSheetHeader(title: L("Signing presets"))
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.top, 16)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        presetCard
                        editorCard
                        historyCard
                    }
                    .padding(.horizontal, Theme.Space.screen)
                    .padding(.vertical, 8)
                }
            }
            .alert(L("Signing presets"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(L("OK")) {}
            } message: { Text(message ?? "") }
            .confirmationDialog(L("Delete preset?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { item in
                Button(item.name, role: .destructive) {
                    do { try store.remove(item.id); renaming = nil; name = "" }
                    catch { message = error.localizedDescription }
                }
            }
        }
    }

    private var presetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                row(L("Default settings"), "", defaults)
                DividerSoft()
                row(L("Fast install"), "fast", defaults.builtin("fast"))
                DividerSoft()
                row(L("Maximum compression"), "archive", defaults.builtin("archive"))
                ForEach(store.presets) { item in
                    DividerSoft()
                    row(item.name, item.id.uuidString, item.config, item)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 4).sayoSurface()
            Text(L("Tap to apply. Fast install uses level 0 and opens installation. Archive uses level 9 and a dated name. Automatic history takes priority over the default preset."))
                .font(SayoType.micro).foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
    }

    private var editorCard: some View {
        SettingsPanel(title: L(renaming == nil ? "Save current settings" : "Rename"), symbol: "square.and.pencil",
                      footer: L("Presets omit app identity, version, icon and custom filename. Applying a preset replaces plugin and permission settings. Only certificate references are stored.")) {
            SayoTextField(title: L("Preset name"), text: $name).padding(.top, 6)
            if let item = renaming {
                HStack {
                    Button(L("Cancel")) { renaming = nil; name = "" }.buttonStyle(SecondaryButtonStyle())
                    Button(L("Rename")) {
                        var copy = item
                        copy.name = name
                        save(copy)
                    }.buttonStyle(PrimaryButtonStyle())
                }.padding(.vertical, 6)
            } else {
                ToggleRow(title: L("Include certificate reference"), symbol: "checkmark.seal.fill", isOn: $certificate)
                DividerSoft()
                ToggleRow(title: L("Include plugins, groups and entitlements"), symbol: "puzzlepiece.extension.fill", isOn: $assets)
                Button { save(SigningRecord(name: name, config: draft)) } label: {
                    Label(L("Save current settings"), systemImage: "plus.circle.fill")
                }.buttonStyle(PrimaryButtonStyle()).padding(.bottom, 6)
            }
        }
    }

    private var historyCard: some View {
        SettingsPanel(title: L("Signing history"), symbol: "clock.fill",
                      footer: L("Only successful signatures are remembered by original bundle ID. Blank fields follow new versions. Manage saved history in Storage.")) {
            let modes = ["Restore manually", "Restore automatically", "Do not record"]
            Menu {
                ForEach(modes.indices, id: \.self) { index in
                    Button { store.historyMode = index } label: {
                        Label(L(modes[index]), systemImage: store.historyMode == index ? "checkmark" : "")
                    }
                }
            } label: {
                SettingsValueRow(title: L("Signing history"),
                                 value: L(modes[modes.indices.contains(store.historyMode) ? store.historyMode : 0]),
                                 symbol: "clock.arrow.circlepath", tint: Theme.lilac)
            }
            if store.historyMode != 2 {
                ForEach(store.history.filter { $0.originalID == originalID }) { item in
                    DividerSoft()
                    SettingsLinkRow(title: item.config.bundleID.isEmpty ? originalID : item.config.bundleID,
                                    subtitle: (item.version ?? "") + " · " + item.modified.formatted(),
                                    symbol: "doc.text.fill", tint: Theme.mint) { apply(item.config, true) }
                }
            }
        }
    }

    private func row(_ title: String, _ id: String, _ config: SigningConfiguration, _ item: SigningRecord? = nil) -> some View {
        HStack {
            Button { apply(config, false) } label: {
                HStack(spacing: 12) {
                    switch id {
                    case "": IconBadge(symbol: "slider.horizontal.3", tint: Theme.lilac, size: 32)
                    case "fast": IconBadge(symbol: "bolt.fill", tint: Theme.gold, size: 32)
                    case "archive": IconBadge(symbol: "archivebox.fill", tint: Theme.mint, size: 32)
                    default: IconBadge(symbol: "bookmark.fill", tint: Theme.coral, size: 32)
                    }
                    Text(title).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
                    if store.defaultID == id {
                        Image(systemName: "star.fill").font(.caption).foregroundColor(Theme.gold)
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, 10).contentShape(Rectangle())
            }.buttonStyle(PressableStyle())
            Menu {
                Button(L("Set as default")) { store.defaultID = id }
                if let item {
                    Button(L("Rename")) { renaming = item; name = item.name }
                    Button(L("Replace with current settings")) {
                        var copy = item
                        copy.config = draft
                        save(copy)
                    }
                    Button(L("Delete"), role: .destructive) { deleting = item }
                }
                Button(L("Duplicate")) {
                    var n = 2
                    while store.presets.contains(where: { $0.name == "\(title) \(n)" }) { n += 1 }
                    save(SigningRecord(name: "\(title) \(n)", config: config))
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).foregroundColor(Theme.lilac)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(title + " …")
        }
    }

    private func save(_ record: SigningRecord) {
        do { try store.save(record); name = ""; renaming = nil }
        catch { message = error.localizedDescription }
    }
}

import SwiftUI

enum SigningSection: String {
    case basic = "Basic information"
    case packaging = "Packaging and installation"
    case package = "Package edits"
    case groups = "App Groups"
    case plugins = "Tweaks"
    case extensions = "App extensions"
    case options = "Options"
    case all = "Reset all settings"
}

struct SigningSectionHeader: View {
    let section: SigningSection
    var symbol: String? = nil
    var accessory: String? = nil
    let changed: Bool
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            SectionLabel(title: L(section.rawValue), accessory: accessory, symbol: symbol)
            if changed { SigningResetButton(section: section, action: reset) }
        }
    }
}

struct SigningResetButton: View {
    let section: SigningSection
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(L("Reset")).font(SayoType.captionStrong).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(L("Reset") + ": " + L(section.rawValue))
    }
}

struct SigningHelpToggle: View {
    let title: String
    let symbol: String
    let help: String
    @Binding var isOn: Bool
    @State private var explaining = false

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(symbol: symbol, tint: Theme.coral, size: 32)
            Text(title).font(SayoType.bodyStrong).foregroundColor(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Button { explaining = true } label: {
                Image(systemName: "info.circle").frame(width: 32, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel(title + ": " + help)
            .alert(title, isPresented: $explaining) { Button(L("OK")) {} } message: { Text(help) }
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn).labelsHidden().tint(Theme.coral)
        }
        .padding(.vertical, 6)
    }
}

struct SigningCompressionPicker: View {
    @Binding var configuration: SigningConfiguration
    let global: Int
    @State private var explaining = false

    private var smart: Bool { configuration.smartCompression == true }
    private var selection: String {
        if smart { return L("Smart") }
        if let level = configuration.compression { return Self.name(level) }
        return LF("Use default: %@", Self.name(global))
    }

    static func name(_ level: Int) -> String {
        switch level {
        case 0: return L("None (fastest)")
        case 1: return L("Fast")
        case 6: return L("Balanced")
        case 9: return L("Smallest")
        default: return String(level)
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Menu {
                Button {
                    configuration.smartCompression = nil
                    configuration.compression = nil
                } label: {
                    Label(LF("Use default: %@", Self.name(global)),
                          systemImage: !smart && configuration.compression == nil ? "checkmark" : "gearshape")
                }
                Button {
                    configuration.smartCompression = true
                    configuration.compression = nil
                } label: { Label(L("Smart"), systemImage: smart ? "checkmark" : "wand.and.stars") }
                Divider()
                ForEach([0, 1, 6, 9], id: \.self) { level in
                    Button {
                        configuration.smartCompression = nil
                        configuration.compression = level
                    } label: {
                        Label(Self.name(level), systemImage: !smart && configuration.compression == level ? "checkmark" : "archivebox")
                    }
                }
            } label: {
                SettingsValueRow(title: L("Compression"), value: selection, symbol: "archivebox.fill")
            }
            .accessibilityIdentifier("sign.compression")
            if smart {
                Button { explaining = true } label: {
                    Image(systemName: "info.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L("Smart") + " · " + L("Compression"))
            }
        }
        .alert(L("Smart"), isPresented: $explaining) { Button(L("OK")) {} } message: {
            Text(L("Selects a compression level locally based on payload size and compressed media. Falls back to Balanced if analysis fails."))
        }
    }
}

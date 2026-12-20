import SwiftUI

struct AccentSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hex: String
    @State private var preview: AccentPalette
    @State private var confirmDiscard = false
    let initial: String
    let save: (String) -> Void

    init(initial: String, save: @escaping (String) -> Void) {
        self.initial = initial
        self.save = save
        _hex = State(initialValue: initial)
        _preview = State(initialValue: AccentPalette(initial) ?? AccentPalette(AccentPalette.defaultHex)!)
    }

    private var dirty: Bool { AccentPalette(hex)?.hex != initial }

    private func update(_ value: String) {
        hex = value
        if let valid = AccentPalette(value) { preview = valid }
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(L("Color preview"))) {
                    HStack(spacing: 8) {
                        sample(dark: false)
                        sample(dark: true)
                    }
                    .padding(.vertical, 4)
                }
                Section(header: Text(L("Custom color"))) {
                    HStack {
                        Text("HEX").font(.headline)
                        TextField("#2563EB", text: Binding(get: { hex }, set: update))
                            .font(.system(.body, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.characters)
                            .disableAutocorrection(true)
                            .accessibilityLabel(L("HEX color"))
                            .accessibilityIdentifier("accent.hex")
                    }
                    if AccentPalette(hex) == nil {
                        Text(L("Enter six hexadecimal digits (0–9, A–F)."))
                            .font(.footnote).foregroundColor(Theme.danger)
                    }
                    ColorPicker(L("Color picker"), selection: Binding(get: { preview.fill }, set: { color in
                        if let value = AccentPalette.hex(from: color) { update(value) }
                    }), supportsOpacity: false)
                }
                Section(header: Text(L("Preset colors"))) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                        ForEach([AccentPalette.defaultHex, "#7C3AED", "#15803D", "#EA580C", "#D32D7B"], id: \.self) { value in
                            let palette = AccentPalette(value)!
                            Button { update(value) } label: {
                                ZStack {
                                    Circle().fill(palette.fill).frame(width: 32, height: 32)
                                    if AccentPalette(hex)?.hex == value {
                                        Image(systemName: "checkmark").foregroundColor(palette.onFill)
                                    }
                                }.frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(value)
                            .accessibilityAddTraits(AccentPalette(hex)?.hex == value ? .isSelected : [])
                        }
                    }
                    Button(L("Restore default color")) { update(AccentPalette.defaultHex) }
                }
            }
            .navigationTitle(L("Accent color"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { if dirty { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save")) {
                        guard let valid = AccentPalette(hex) else { return }
                        save(valid.hex)
                        dismiss()
                    }
                    .disabled(AccentPalette(hex) == nil)
                    .accessibilityIdentifier("accent.save")
                }
            }
            .confirmationDialog(L("Discard color changes?"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(L("Discard changes"), role: .destructive) { dismiss() }
                Button(L("Keep editing"), role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(dirty)
    }

    private func sample(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(dark ? L("Dark") : L("Light"), systemImage: dark ? "moon.fill" : "sun.max.fill")
                .font(.caption.bold()).foregroundColor(Theme.textPrimary)
            Label(L("Selected"), systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundColor(Color(uiColor: preview.ink(dark: dark)))
            Text(L("Save"))
                .font(.caption.bold()).foregroundColor(preview.onFill)
                .frame(maxWidth: .infinity).padding(.vertical, 5)
                .background(Capsule().fill(preview.fill))
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
        .padding(5).background(RoundedRectangle(cornerRadius: 15).fill(Theme.background))
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

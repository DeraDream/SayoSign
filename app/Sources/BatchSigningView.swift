import SwiftUI

/// Serial signing deliberately goes through the same verification path as SignView.
struct BatchSigningView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var presets = SigningPresetStore.shared
    let apps: [LibraryApp]
    @State private var selectedPreset: UUID?
    @State private var running = false
    @State private var stopRequested = false
    @State private var results: [UUID: String] = [:]
    @State private var current: UUID?
    @State private var progress: Double = 0
    @State private var stage = ""
    @State private var riskMessage: String?
    @State private var riskReply: CheckedContinuation<Bool, Never>?

    var body: some View {
        NavigationView {
            List {
                Section {
                    Text(L("Batch signing uses the selected certificate and general preset options. App-specific settings and plugins are not copied. Signed files are not installed automatically."))
                        .font(.caption).foregroundColor(.secondary)
                    Picker(L("Signing presets"), selection: $selectedPreset) {
                        Text(L("Defaults")).tag(Optional<UUID>.none)
                        ForEach(presets.presets) { preset in Text(preset.name).tag(Optional(preset.id)) }
                    }.disabled(running)
                    Text(state.selectedCertificate?.nickname ?? L("Choose a certificate"))
                }
                Section {
                    ForEach(apps) { app in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(app.name)
                                Spacer()
                                if current == app.id { ProgressView(value: progress).frame(width: 80) }
                            }
                            if let result = results[app.id] {
                                Text(result).font(.caption).foregroundColor(.secondary)
                            } else if current == app.id {
                                Text(L(stage)).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                Section {
                    if running {
                        Button(L("Stop after current app"), role: .destructive) { stopRequested = true }
                            .disabled(stopRequested)
                    } else {
                        Button(results.isEmpty ? L("Sign all") : L("Retry failed and remaining")) { Task { await run() } }
                            .disabled(state.selectedCertificate == nil || apps.isEmpty || apps.allSatisfy { results[$0.id] == "✓" })
                    }
                }
            }
            .navigationTitle(L("Batch signing"))
            .navigationBarItems(leading: Button(L("Close")) { dismiss() }.disabled(running))
            .alert(L("Confirm signing identity risk"), isPresented: Binding(get: { riskMessage != nil }, set: { _ in })) {
                Button(L("Cancel"), role: .cancel) { answer(false) }
                Button(L("Sign with compatibility mode"), role: .destructive) { answer(true) }
            } message: { Text(riskMessage ?? "") }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(running)
        .onDisappear { answer(false) }
    }

    private func answer(_ accepted: Bool) {
        let reply = riskReply
        riskReply = nil; riskMessage = nil
        reply?.resume(returning: accepted)
    }

    private func run() async {
        guard !running, let certificate = state.selectedCertificate else { return }
        running = true; stopRequested = false
        defer { current = nil; running = false }
        var config = SigningConfiguration()
        config.removeWatch = state.settings.removeWatchApps
        config.removePlugins = state.settings.autoRemovePlugins
        if let preset = presets.presets.first(where: { $0.id == selectedPreset }) { config = preset.applying(to: config) }
        // Installation is always an explicit separate operation in a batch.
        config.install = false
        for app in apps where results[app.id] != "✓" {
            if stopRequested { break }
            current = app.id; progress = 0; stage = ""; results[app.id] = nil
            do {
                guard let currentApp = state.library.first(where: { $0.id == app.id }) else { throw SayoError(L("File is in use")) }
                guard currentApp.updateSigningReview == nil else {
                    throw SayoError(L("Review this updated app individually before batch signing."))
                }
                var options = SayoCore.SignOptions()
                options.removeWatch = config.removeWatch
                options.removeURLSchemes = config.removeSchemes
                options.fileSharing = config.fileSharing
                options.extensions = state.extensionOptions(mode: config.effectiveExtensionMode, selected: [:], certificate: certificate)
                _ = try await state.performSign(app: app, cert: certificate, options: options, tweaks: [], configuration: config,
                    confirmSigningRisk: { message in
                        await withCheckedContinuation { reply in riskMessage = message; riskReply = reply }
                    }, progress: { fraction, name in
                        guard current == app.id else { return }
                        progress = max(progress, fraction); stage = name
                    })
                // Do not replace the application's manually saved configuration with batch defaults.
                results[app.id] = "✓"
            } catch {
                results[app.id] = error.localizedDescription
            }
        }
    }
}

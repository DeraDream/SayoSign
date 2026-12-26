import SwiftUI
import UserNotifications
import UIKit

struct DownloadCenterView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var manager = BackgroundDownloads.shared
    @State private var settings = false
    @State private var confirmClear = false

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView {
                    VStack(spacing: 12) {
                        HStack {
                            PageTitle(title: L("Downloads"))
                            Button { settings = true } label: {
                                Image(systemName: "gearshape.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                            }.accessibilityLabel(L("Download settings"))
                                .accessibilityIdentifier("downloads.settings")
                        }
                        if manager.records.isEmpty && state.downloads.isEmpty {
                            EmptyState(title: L("No downloads"), subtitle: L("Downloads will appear here."), symbol: "arrow.down.circle")
                        }
                        group(L("Active and queued"), manager.records.filter { $0.status != .completed && $0.status != .failed })
                        ForEach(DownloadPresentation.standalone(state.downloads)) { DownloadCard(task: $0) }
                        group(L("Failed"), manager.records.filter { $0.status == .failed })
                        group(L("Completed"), manager.records.filter { $0.status == .completed })
                        if manager.records.contains(where: { $0.status == .completed }) {
                            Button(L("Clear completed"), role: .destructive) { confirmClear = true }
                        }
                    }.padding(.horizontal, Theme.Space.screen).padding(.top, 8).padding(.bottom, 100)
                }
            }.navigationBarHidden(true).hideSystemTabBar()
            .sheet(isPresented: $settings) { DownloadSettingsView() }
            .confirmationDialog(L("Clear completed download records?"), isPresented: $confirmClear, titleVisibility: .visible) {
                Button(L("Clear records"), role: .destructive) {
                    for item in manager.records where item.status == .completed { manager.remove(item.id) }
                }
            } message: { Text(L("Imported apps will not be deleted.")) }
        }.navigationViewStyle(.stack)
    }

    @ViewBuilder private func group(_ title: String, _ records: [BackgroundDownload]) -> some View {
        if !records.isEmpty {
            Text(title).font(SayoType.bodyStrong).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(records) { BackgroundDownloadRow(record: $0) }
        }
    }
}

private struct DownloadSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var manager = BackgroundDownloads.shared
    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var error: String?

    var body: some View {
        NavigationView {
            Form {
                Stepper(LF("Maximum concurrent downloads: %d", manager.maxConcurrent), value: $manager.maxConcurrent, in: 1...5)
                Section(header: Text(L("Notifications"))) {
                    HStack { Text(L("Status")); Spacer(); Text(status).foregroundColor(.secondary) }
                    if authorization == .notDetermined {
                        Button(L("Enable download notifications")) {
                            Task {
                                do { try await manager.enableNotifications(); await refresh() }
                                catch { self.error = error.localizedDescription }
                            }
                        }
                    } else if authorization == .denied {
                        Button(L("Open iOS Settings")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }
            }
            .navigationTitle(L("Download settings"))
            .navigationBarItems(trailing: Button(L("Done")) { dismiss() })
            .task { await refresh() }
            .onChange(of: phase) { if $0 == .active { Task { await refresh() } } }
            .alert(L("Downloads"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("OK")) { error = nil }
            } message: { Text(error ?? "") }
        }.navigationViewStyle(.stack)
    }

    private var status: String {
        switch authorization {
        case .authorized: return L("Enabled")
        case .provisional: return L("Quiet notifications")
        case .ephemeral: return L("Temporary authorization")
        case .denied: return L("Disabled in iOS Settings")
        case .notDetermined: return L("Not requested")
        @unknown default: return L("Unknown")
        }
    }
    @MainActor private func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = settings.authorizationStatus
    }
}

struct BackgroundDownloadRow: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var manager = BackgroundDownloads.shared
    let record: BackgroundDownload
    @State private var confirmRemove = false

    private var importTask: DownloadTask? {
        DownloadPresentation.importTask(for: record.id, in: state.downloads)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(record.name).font(SayoType.bodyStrong).lineLimit(1)
                Spacer()
                if manager.isPausing(record.id) {
                    ProgressView().frame(width: 44, height: 44).accessibilityLabel(L("Pausing"))
                } else if record.status == .downloading || record.status == .queued {
                    Button { manager.pause(record.id) } label: { Image(systemName: "pause.circle").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .accessibilityLabel(L("Pause"))
                } else if record.status == .paused || record.status == .failed {
                    Button { manager.resume(record.id) } label: { Image(systemName: "arrow.clockwise.circle").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .accessibilityLabel(L(record.status == .failed ? "Retry" : "Resume"))
                }
                if record.status == .completed {
                    Button(role: .destructive) { manager.remove(record.id) } label: { Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .accessibilityLabel(L("Remove record"))
                } else if record.status != .importing {
                    Button(role: .destructive) { confirmRemove = true } label: { Image(systemName: "xmark.circle").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .disabled(manager.isPausing(record.id))
                        .accessibilityLabel(L("Cancel download"))
                }
            }
            if record.status == .downloading {
                if record.expected > 0 {
                    ProgressView(value: min(1, max(0, Double(record.received) / Double(record.expected))))
                    HStack {
                        Text("\(formatSize(record.received)) / \(formatSize(record.expected))")
                        Spacer()
                        if let speed = manager.speeds[record.id], speed > 0 {
                            Text(formatSize(Int64(speed)) + "/s")
                            let remaining = max(0, Double(record.expected - record.received) / speed)
                            if remaining.isFinite && remaining < 86400 * 365 { Text(LF("%d sec left", Int(remaining))) }
                        }
                    }.font(.caption).foregroundColor(.secondary)
                } else {
                    ProgressView()
                    HStack {
                        Text(formatSize(record.received)); Spacer()
                        if let speed = manager.speeds[record.id], speed > 0 { Text(formatSize(Int64(speed)) + "/s") }
                    }.font(.caption).foregroundColor(.secondary)
                }
            } else if record.status == .importing {
                if let task = importTask {
                    ProgressView(value: min(1, max(0, task.progress)))
                    Text(L("Importing") + " · " + task.percentage).font(.caption).foregroundColor(.secondary)
                } else { Text(L("Importing")).font(.caption).foregroundColor(.secondary) }
            } else if record.status == .queued, let retryAt = record.retryAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(ceil(retryAt.timeIntervalSince(context.date))))
                    HStack {
                        Text(LF("Retry %d of 3", record.retryCount ?? 0) + " · " + LF("%d sec left", seconds))
                        Spacer()
                        Button(L("Retry now")) { manager.retryNow(record.id) }
                    }.font(.caption).foregroundColor(.secondary)
                }
                if let error = record.error { Text(error).font(.caption2).foregroundColor(.secondary).lineLimit(2) }
            } else {
                Text(record.error ?? L(record.status.rawValue.capitalized)).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(12).sayoSurface()
        .confirmationDialog(L("Cancel this download?"), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(L("Cancel download"), role: .destructive) { manager.remove(record.id) }
        } message: { Text(L("The download record and any partial or downloaded file will be removed. Imported apps are not deleted.")) }
    }
}

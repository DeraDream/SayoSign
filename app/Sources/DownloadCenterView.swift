import SwiftUI

struct DownloadCenterView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var manager = BackgroundDownloads.shared
    @State private var notice: String?

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView {
                    VStack(spacing: 12) {
                        PageTitle(title: L("Downloads"))
                        if manager.records.isEmpty && state.downloads.isEmpty {
                            EmptyState(title: L("No downloads"), subtitle: L("Downloads will appear here."), symbol: "arrow.down.circle")
                        }
                        Stepper(LF("Maximum concurrent downloads: %d", manager.maxConcurrent), value: $manager.maxConcurrent, in: 1...5)
                            .padding(14).sayoSurface()
                        Button(L("Enable download notifications")) {
                            Task {
                                do { try await manager.enableNotifications(); notice = L("Check notification permissions in iOS Settings if notifications do not appear.") }
                                catch { notice = error.localizedDescription }
                            }
                        }.buttonStyle(SmallButtonStyle())
                        group(L("Active and queued"), manager.records.filter { $0.status != .completed && $0.status != .failed })
                        ForEach(state.downloads) { DownloadCard(task: $0) }
                        group(L("Failed"), manager.records.filter { $0.status == .failed })
                        group(L("Completed"), manager.records.filter { $0.status == .completed })
                        if manager.records.contains(where: { $0.status == .completed }) {
                            Button(L("Clear completed"), role: .destructive) {
                                for item in manager.records where item.status == .completed { manager.remove(item.id) }
                            }
                        }
                    }.padding(.horizontal, Theme.Space.screen).padding(.top, 8).padding(.bottom, 100)
                }
            }.navigationBarHidden(true).hideSystemTabBar()
            .alert(L("Downloads"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button(L("OK")) { notice = nil }
            } message: { Text(notice ?? "") }
        }.navigationViewStyle(.stack)
    }

    @ViewBuilder private func group(_ title: String, _ records: [BackgroundDownload]) -> some View {
        if !records.isEmpty {
            Text(title).font(SayoType.bodyStrong).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(records) { BackgroundDownloadRow(record: $0) }
        }
    }
}

struct BackgroundDownloadRow: View {
    @ObservedObject private var manager = BackgroundDownloads.shared
    let record: BackgroundDownload

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(record.name).font(SayoType.bodyStrong).lineLimit(1)
                Spacer()
                if record.status == .downloading || record.status == .queued {
                    Button { manager.pause(record.id) } label: { Image(systemName: "pause.circle") }
                        .accessibilityLabel(L("Pause"))
                } else if record.status == .paused || record.status == .failed {
                    Button { manager.resume(record.id) } label: { Image(systemName: "arrow.clockwise.circle") }
                        .accessibilityLabel(L("Resume"))
                }
                if record.status != .importing {
                    Button(role: .destructive) { manager.remove(record.id) } label: { Image(systemName: "xmark.circle") }
                        .accessibilityLabel(L("Cancel"))
                }
            }
            if record.status == .downloading {
                if record.expected > 0 {
                    ProgressView(value: min(1, Double(record.received) / Double(record.expected)))
                    HStack {
                        Text("\(formatSize(record.received)) / \(formatSize(record.expected))")
                        Spacer()
                        if let speed = manager.speeds[record.id], speed > 0 {
                            Text(formatSize(Int64(speed)) + "/s")
                            let remaining = max(0, Double(record.expected - record.received) / speed)
                            if remaining.isFinite && remaining < 86400 * 365 {
                                Text(LF("%d sec left", Int(remaining)))
                            }
                        }
                    }.font(.caption).foregroundColor(.secondary)
                } else {
                    ProgressView()
                    HStack {
                        Text(formatSize(record.received)); Spacer()
                        if let speed = manager.speeds[record.id], speed > 0 { Text(formatSize(Int64(speed)) + "/s") }
                    }.font(.caption).foregroundColor(.secondary)
                }
            } else {
                Text(record.error ?? L(record.status.rawValue.capitalized)).font(.caption).foregroundColor(.secondary)
            }
        }.padding(12).sayoSurface()
    }
}

import SwiftUI

struct BackgroundDownloadRow: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var manager = BackgroundDownloads.shared
    let record: BackgroundDownload
    var inline = false
    @State private var confirmRemove = false

    private var importTask: DownloadTask? {
        DownloadPresentation.importTask(for: record.id, in: state.downloads)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(inline ? L(record.status.rawValue.capitalized) : record.name)
                    .font(inline ? SayoType.captionStrong : SayoType.bodyStrong).lineLimit(1)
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
        .padding(12)
        .background(inline ? Color.clear : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        .confirmationDialog(L("Cancel this download?"), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(L("Cancel download"), role: .destructive) { manager.remove(record.id) }
        } message: { Text(L("The download record and any partial or downloaded file will be removed. Imported apps are not deleted.")) }
    }
}

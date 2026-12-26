import SwiftUI

struct BackgroundDownloadRow: View {
    @ObservedObject private var manager = BackgroundDownloads.shared
    let record: BackgroundDownload

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(record.name).font(SayoType.bodyStrong).lineLimit(1)
                Spacer()
                if record.status == .downloading {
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
                    Text("\(formatSize(record.received)) / \(formatSize(record.expected))").font(.caption).foregroundColor(.secondary)
                } else { ProgressView(); Text(formatSize(record.received)).font(.caption) }
            } else {
                Text(record.error ?? L(record.status.rawValue.capitalized)).font(.caption).foregroundColor(.secondary)
            }
        }.padding(12).sayoSurface()
    }
}

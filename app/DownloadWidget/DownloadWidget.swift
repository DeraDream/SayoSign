import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SayoDownloadWidgetBundle: WidgetBundle {
    var body: some Widget { DownloadWidget() }
}

struct DownloadWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "arrow.down.circle.fill").foregroundColor(.pink)
                    Text(context.attributes.name).font(.headline).lineLimit(1)
                    Spacer()
                    Text(context.state.status).font(.caption)
                }
                if context.state.expected > 0 {
                    ProgressView(value: fraction(context.state))
                    HStack {
                        Text(ByteCountFormatter.string(fromByteCount: context.state.received, countStyle: .file))
                        Spacer()
                        Text("\(Int(fraction(context.state) * 100))%")
                    }.font(.caption2).monospacedDigit()
                }
            }
            .padding(16)
            .activityBackgroundTint(Color.black.opacity(0.82))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "arrow.down.circle.fill").foregroundColor(.pink)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.expected > 0 { Text("\(Int(fraction(context.state) * 100))%") }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.name).lineLimit(1).font(.caption)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading) {
                        Text(context.state.status).font(.caption)
                        if context.state.expected > 0 { ProgressView(value: fraction(context.state)) }
                    }
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle.fill").foregroundColor(.pink)
            } compactTrailing: {
                if context.state.expected > 0 { Text("\(Int(fraction(context.state) * 100))%").font(.caption2.monospacedDigit()) }
                else { Image(systemName: "ellipsis") }
            } minimal: {
                Image(systemName: "arrow.down.circle.fill").foregroundColor(.pink)
            }
        }
    }

    private func fraction(_ state: DownloadActivityAttributes.ContentState) -> Double {
        guard state.expected > 0 else { return 0 }
        return min(1, max(0, Double(state.received) / Double(state.expected)))
    }
}

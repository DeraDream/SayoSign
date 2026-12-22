import SwiftUI

struct SigningLogView: View {
    let report: SigningReport
    let outputSize: Int64?
    let error: String?
    @State private var sharing = false
    @State private var copied = false

    private func line(_ step: SigningReport.Step) -> String {
        let prefix = String(format: "+%.3f s", step.started)
        let duration = step.duration.map { String(format: "  ·  %.3f s", $0) } ?? " …"
        return prefix + "  " + L(step.stage.titleKey) + duration
    }

    private var summary: [String] {
        var lines: [String] = []
        if let level = report.level {
            lines.append(L("Compression") + ": " + SigningCompressionPicker.name(level) + " (\(level))")
        }
        if let analysis = report.analysis {
            lines.append(LF("%d files · %d%% compressed media", analysis.files, Int(analysis.mediaRatio * 100)))
            lines.append(L("Before packing") + ": " + formatSize(analysis.bytes))
        }
        if let outputSize, outputSize > 0 {
            lines.append(L("Output size") + ": " + formatSize(outputSize))
        }
        if let elapsed = report.elapsed {
            lines.append(L("Elapsed") + String(format: ": %.3f s", elapsed))
        }
        if let succeeded = report.succeeded {
            lines.append(L(succeeded ? "Signing complete" : "Signing Failed"))
        }
        return lines
    }

    // The localized error is only shown on-device. Allowlist the exported fields.
    private var export: String { (report.steps.map(line) + summary).joined(separator: "\n") }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(L("Signing log")).font(SayoType.bodyStrong)
                Spacer()
                Button {
                    UIPasteboard.general.string = export
                    copied = true
                    Haptics.success()
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 40, height: 40)
                }
                .accessibilityLabel(L("Copy all"))
                Button { sharing = true } label: {
                    Image(systemName: "square.and.arrow.up").frame(width: 40, height: 40)
                }
                .accessibilityLabel(L("Share log"))
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(report.steps.indices, id: \.self) { index in
                            let step = report.steps[index]
                            let failed = report.succeeded == false && index == report.steps.count - 1
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: failed ? "xmark.circle.fill" : step.duration == nil ? "clock" : "checkmark.circle.fill")
                                    .foregroundColor(failed ? Theme.danger : step.duration == nil ? Theme.lilac : Theme.mint)
                                Text(line(step)).foregroundColor(failed ? Theme.danger : .white)
                            }
                        }
                        Divider().background(.white.opacity(0.25))
                        ForEach(summary, id: \.self) { item in
                            Text(item).foregroundColor(.white.opacity(0.8))
                        }
                        if let error {
                            Text(error).foregroundColor(Theme.danger)
                            if let key = report.failureHintKey {
                                Label(L(key), systemImage: "lightbulb").foregroundColor(Theme.gold)
                            }
                        }
                        Color.clear.frame(height: 1).id("last")
                    }
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear {
                    if error != nil { reader.scrollTo("last", anchor: .bottom) }
                }
                .onChange(of: export) { _ in
                    copied = false
                    reader.scrollTo("last", anchor: .bottom)
                }
            }
            Text(L("Shared logs omit names, identifiers, paths and error details."))
                .font(SayoType.micro).foregroundColor(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(.white)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 22).fill(.black.opacity(0.45)))
        .sheet(isPresented: $sharing) { ShareSheet(items: [export]) }
    }
}

import SwiftUI

struct UpdatesView: View {
    @ObservedObject var store = UpdateStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Button {
                                Haptics.light()
                                dismiss()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(Theme.textPrimary)
                                    .frame(width: 40, height: 40)
                                    .background(Circle().fill(Theme.surface.opacity(0.7))
                                        .overlay(Circle().stroke(Theme.border, lineWidth: 0.7)))
                            }
                            .accessibilityLabel(L("Close"))
                            Spacer()
                            BrandMark(size: 34)
                        }

                        HStack(spacing: 12) {
                            IconBadge(symbol: "arrow.triangle.2.circlepath", tint: Theme.lilac, size: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Updates"))
                                    .font(SayoType.title)
                                    .foregroundColor(Theme.textPrimary)
                                Text(L("Check for the latest SayoSign release."))
                                    .font(SayoType.caption)
                                    .foregroundColor(Theme.textSecondary)
                            }
                            Spacer()
                        }

                        statusCard

                        if let r = store.release {
                            versionCard(r)
                            releaseNotesCard(r)
                        }

                        if let message = store.errorMessage, store.usingCache {
                            BannerView(kind: .warning, text: message)
                        }

                        Button {
                            Task { await store.check(force: true) }
                        } label: {
                            HStack(spacing: 7) {
                                if store.isChecking { ProgressView().tint(.white).scaleEffect(0.8) }
                                Text(store.isChecking ? L("Checking for updates…") : L("Check again"))
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(store.isChecking)
                        .opacity(store.isChecking ? 0.6 : 1)
                    }
                    .padding(20)
                    .padding(.bottom, 30)
                }
            }
            .navigationBarHidden(true)
            .task {
                if store.phase == .idle { await store.check(force: false) }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private var statusCard: some View {
        switch store.phase {
        case .checking:
            HStack(spacing: 12) {
                ProgressView().tint(Theme.coral)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Checking for updates…"))
                        .font(SayoType.bodyStrong)
                        .foregroundColor(Theme.textPrimary)
                    Text(L("Contacting GitHub Releases"))
                        .font(SayoType.micro)
                        .foregroundColor(Theme.textTertiary)
                }
                Spacer()
            }
            .padding(16)
            .background(panel)

        case .available:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    IconBadge(symbol: "sparkles", tint: Theme.coral, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Update available"))
                            .font(SayoType.headline)
                            .foregroundColor(Theme.textPrimary)
                        Text(LF("Version %@ is available", store.release?.version ?? "—"))
                            .font(SayoType.caption)
                            .foregroundColor(Theme.textSecondary)
                    }
                    Spacer()
                }
                VStack(spacing: 8) {
                    Link(destination: URL(string: store.release?.htmlURL ?? SayoProject.github + "/releases")!) {
                        Label(L("Open release page"), systemImage: "arrow.up.right.square")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SmallButtonStyle())
                    if let download = store.release?.downloadURL, let url = URL(string: download) {
                        Link(destination: url) {
                            Label(L("Download IPA"), systemImage: "arrow.down.circle")
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SmallButtonStyle(filled: false))
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(Theme.coral.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .stroke(Theme.coral.opacity(0.2), lineWidth: 0.8))
            )

        case .upToDate:
            HStack(spacing: 12) {
                IconBadge(symbol: "checkmark.seal.fill", tint: Theme.success, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("You're up to date"))
                        .font(SayoType.bodyStrong)
                        .foregroundColor(Theme.textPrimary)
                    Text(LF("SayoSign %@ is the latest version.", store.currentVersion))
                        .font(SayoType.micro)
                        .foregroundColor(Theme.textTertiary)
                }
                Spacer()
            }
            .padding(16)
            .background(panel)

        case let .failed(message):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Theme.warning)
                    Text(L("Unable to check for updates"))
                        .font(SayoType.bodyStrong)
                        .foregroundColor(Theme.textPrimary)
                }
                Text(message)
                    .font(SayoType.caption)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .background(panel)

        case .idle:
            Text(L("Check for the latest version of SayoSign."))
                .font(SayoType.caption)
                .foregroundColor(Theme.textSecondary)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(panel)
        }
    }

    private func versionCard(_ r: ReleaseInfo) -> some View {
        VStack(spacing: 10) {
            SayoInfoRow(L("Installed"), store.currentVersion)
            DividerSoft()
            SayoInfoRow(L("Latest release"), r.version)
            if let date = r.publishedAt {
                DividerSoft()
                SayoInfoRow(L("Published"), date.updateDisplayDate)
            }
            if let checked = store.lastChecked {
                DividerSoft()
                SayoInfoRow(L("Last checked"), checked.updateRelative)
            }
            if store.usingCache {
                DividerSoft()
                SayoInfoRow(L("Source"), L("Cached result"))
            }
        }
        .padding(15)
        .background(panel)
    }

    private func releaseNotesCard(_ r: ReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Release notes"))
                    .font(SayoType.headline)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Text(r.tag)
                    .font(SayoType.micro)
                    .foregroundColor(Theme.textTertiary)
            }
            notesView(r.notes)
                .font(SayoType.caption)
                .foregroundColor(Theme.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panel)
    }

    private func notesView(_ raw: String) -> Text {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Text(L("No release notes."))
            : Self.formattedNotes(raw)
    }

    /// GitHub release bodies use lightweight Markdown. SwiftUI can render inline
    /// emphasis natively; this helper also turns list markers into bullets so the
    /// changelog reads like part of the app instead of a raw API payload.
    private static func formattedNotes(_ raw: String) -> Text {
        var result = AttributedString()
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (index, original) in lines.enumerated() {
            if index > 0 { result += AttributedString("\n") }
            var line = original.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = "• " + String(line.dropFirst(2))
            } else if line.hasPrefix("#") {
                line = String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
            }
            if let parsed = try? AttributedString(
                markdown: line,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                result += parsed
            } else {
                result += AttributedString(line)
            }
        }
        return Text(result)
    }

    private var panel: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .fill(Theme.surface.opacity(0.72))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .stroke(
                        LinearGradient(colors: [Color.white.opacity(0.16), Theme.lilac.opacity(0.12), Color.clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.8
                    )
            )
    }
}

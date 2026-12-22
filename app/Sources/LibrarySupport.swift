import SwiftUI

// MARK: - Supporting views

struct ShareItem: Identifiable {
    var id: String { url.path }
    let url: URL
}

enum LibraryEntry: Identifiable {
    case imported(LibraryApp)
    case signed(SignedApp)

    var id: UUID {
        switch self {
        case .imported(let app): return app.id
        case .signed(let app): return app.id
        }
    }

    var name: String {
        switch self {
        case .imported(let app): return app.name
        case .signed(let app): return app.name
        }
    }

    var bundleID: String {
        switch self {
        case .imported(let app): return app.bundleID
        case .signed(let app): return app.bundleID
        }
    }

    var rowIdentifier: String {
        switch self {
        case .imported: return "library.row." + bundleID
        case .signed: return "library.signed." + id.uuidString
        }
    }

    var detailsTitle: String {
        switch self {
        case .imported: return L("App details")
        case .signed: return L("Signing details")
        }
    }

    var deletionMessage: String {
        switch self {
        case .imported(let app): return L("Imported") + " · v\(app.version) · \(formatSize(app.size))\n" + bundleID
        case .signed(let app):
            let filename = URL(fileURLWithPath: app.ipaFile).lastPathComponent
            return L("Signed apps") + " · v\(app.version) · \(formatSize(app.size))\n" + filename + "\n" + app.certificateName
        }
    }

    func original(in library: [LibraryApp]) -> LibraryApp? {
        switch self {
        case .imported(let app): return app
        case .signed(let app):
            // A later import may have the same Bundle ID but different contents.
            guard let originalID = app.libraryID else { return nil }
            return library.first { $0.id == originalID }
        }
    }
}

struct LibraryDetails: View {
    @EnvironmentObject private var state: AppState
    let entry: LibraryEntry

    var body: some View {
        ZStack {
            SayoBackground()
            VStack(spacing: 16) {
                SigningSheetHeader(title: entry.detailsTitle)
                ScrollView {
                    VStack(spacing: 14) {
                        SayoCard {
                            HStack(spacing: 12) {
                                AppIconView(image: entry.original(in: state.library).flatMap { state.icon(for: $0) }, size: 52)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.name).font(SayoType.headline)
                                    Text(entry.bundleID).font(SayoType.mono).textSelection(.enabled)
                                        .foregroundColor(Theme.textSecondary)
                                }
                            }
                        }
                        SayoCard {
                            VStack(alignment: .leading, spacing: 14) {
                                switch entry {
                                case .imported(let app):
                                    metadata(version: app.version, build: app.build, size: app.size, minimumOS: app.minOS)
                                    SayoInfoRow(L("Imported"), app.added.formatted(date: .abbreviated, time: .shortened))
                                    SayoInfoRow(L("App extensions"), L(app.hasPlugins ? "Yes" : "No"))
                                    if app.encrypted { BannerView(kind: .warning, text: L("Encrypted")) }
                                case .signed(let app):
                                    metadata(version: app.version, build: app.build, size: app.size, minimumOS: app.minimumOS)
                                    SayoInfoRow(L("Certificate"), app.certificateName)
                                    SayoInfoRow(L("Saved"), app.signedAt.formatted(date: .abbreviated, time: .shortened))
                                    if let expiry = app.validUntil {
                                        Text(LF("Expires %@", expiry.formatted(date: .abbreviated, time: .shortened)))
                                            .font(SayoType.captionStrong).foregroundColor(expiry <= Date() ? Theme.danger : Theme.textSecondary)
                                    }
                                    if !app.tweaks.isEmpty {
                                        DividerSoft()
                                        SayoInfoRow(L("Tweaks"), app.tweaks.joined(separator: "\n"))
                                    }
                                }
                            }
                        }
                    }
                }
            }.padding(Theme.Space.screen)
        }
    }

    @ViewBuilder private func metadata(version: String, build: String?, size: Int64, minimumOS: String?) -> some View {
        let suffix = build.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
        SayoInfoRow(L("Version"), version + suffix)
        SayoInfoRow(L("Size"), formatSize(size))
        if let minimumOS, !minimumOS.isEmpty { SayoInfoRow(L("Minimum iOS"), minimumOS) }
        DividerSoft()
    }
}

struct ImportedAppShare: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var file: PackageExport?
    @State private var progress = 0.0
    let app: LibraryApp

    var body: some View {
        if let file {
            ShareSheet(items: [file.url])
        } else {
            VStack(spacing: 20) {
                SigningSheetHeader(title: L("Share IPA"))
                Spacer()
                Text(app.name).font(SayoType.headline)
                ProgressView(value: progress) { Text(L("Preparing")) }
                Spacer()
            }
            .padding(Theme.Space.screen)
            .task {
                do {
                    let archive = try await state.exportImported(app) { progress = $0 }
                    if !Task.isCancelled { file = archive }
                } catch {
                    guard !Task.isCancelled else { return }
                    dismiss()
                    state.show(error.localizedDescription)
                }
            }
        }
    }
}

struct StatusDot: View {
    let status: OCSPStatus
    let expired: Bool

    var color: Color {
        if expired { return Theme.textTertiary }
        switch status {
        case .good: return Theme.success
        case .revoked: return Theme.danger
        default: return Theme.warning
        }
    }

    var text: String {
        if expired { return L("Expired") }
        switch status {
        case .good: return L("Signed")
        case .revoked: return L("Revoked")
        case .unknown: return L("Unknown")
        case .unchecked: return L("Checking…")
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.55), radius: 3)
            Text(text)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundColor(color)
        }
        .accessibilityElement(children: .combine)
    }
}

struct DownloadCard: View {
    let task: DownloadTask
    var body: some View {
        HStack(spacing: 12) {
            if task.determinate {
                ProgressRing(progress: task.progress, lineWidth: 3, size: 36)
            } else {
                ProgressView().frame(width: 36, height: 36).tint(Theme.coral)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(task.name)
                    .font(SayoType.bodyStrong)
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(task.status)
                    if !task.importing {
                        Text("·")
                        Text(task.byteCount).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(SayoType.micro)
                .foregroundColor(Theme.textTertiary)
            }
            Spacer()
            if task.determinate {
                Text(task.percentage).monospacedDigit()
                    .font(SayoType.numberSmall)
                    .foregroundColor(Theme.coral)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
        )
    }
}

struct EmptyLibraryView: View {
    let searching: Bool
    let action: () -> Void
    let secondary: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Theme.coral.opacity(0.07)).frame(width: 104, height: 104)
                Circle().stroke(Theme.coral.opacity(0.10), lineWidth: 1).frame(width: 78, height: 78)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Theme.gradient)
            }
            VStack(spacing: 6) {
                Text(searching ? L("Nothing found") : L("No apps yet"))
                    .font(SayoType.title3)
                    .foregroundColor(Theme.textPrimary)
                Text(searching ? L("Try another search.") : L("Start your library with an IPA from Files, a download link, or a repository."))
                    .font(SayoType.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 9) {
                Button(action: action) { Text(L("Import from Files")) }
                    .buttonStyle(SmallButtonStyle())
                Button(action: secondary) { Text(L("Browse sources")) }
                    .buttonStyle(SmallButtonStyle(filled: false))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface.opacity(0.6))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5])).foregroundColor(Theme.border))
        )
    }
}

struct EmptySignedView: View {
    let hasLibrary: Bool
    let action: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Theme.success.opacity(0.08)).frame(width: 104, height: 104)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundColor(Theme.success.opacity(0.8))
            }
            VStack(spacing: 6) {
                Text(L("Nothing signed yet"))
                    .font(SayoType.title3)
                    .foregroundColor(Theme.textPrimary)
                Text(L("Signed apps appear here, ready to install or share."))
                    .font(SayoType.subheadline)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Button(action: action) {
                Text(hasLibrary ? L("Sign your first app") : L("Import from Files"))
            }
            .buttonStyle(SmallButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.surface.opacity(0.6))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5])).foregroundColor(Theme.border))
        )
    }
}

struct DownloadURLSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @Binding var urlText: String
    let onDownload: (URL) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        IconBadge(symbol: "link", tint: Theme.lilac, size: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Download from URL"))
                                .font(SayoType.title)
                                .foregroundColor(Theme.textPrimary)
                            Text(L("Paste a direct link to an .ipa file."))
                                .font(SayoType.caption)
                                .foregroundColor(Theme.textSecondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("URL")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .tracking(0.9)
                            .foregroundColor(Theme.textTertiary)
                        TextField("https://…/app.ipa", text: $urlText)
                            .font(SayoType.body)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                            .focused($focused)
                            .padding(13)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                    .fill(Theme.surfaceInset.opacity(0.75))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
                            )
                    }
                    Button {
                        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let u = URL(string: trimmed), u.scheme != nil {
                            Haptics.medium()
                            onDownload(u)
                            urlText = ""
                            dismiss()
                        } else {
                            state.show(L("Invalid URL"))
                            Haptics.error()
                        }
                    } label: {
                        Label(L("Download"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(urlText.trimmingCharacters(in: .whitespaces).isEmpty ? 0.55 : 1)
                    .animation(.easeInOut(duration: 0.2), value: urlText.isEmpty)
                    Spacer()
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
        .navigationViewStyle(.stack)
    }
}

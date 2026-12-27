import SwiftUI
import CoreImage.CIFilterBuiltins

struct WirelessTransferView: View {
    let onClose: () -> Void
    @ObservedObject private var transfer = WirelessTransfer.shared
    @State private var confirmingStop = false

    var body: some View {
        NavigationView {
            ZStack {
                SayoBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 12) {
                            Button(action: onClose) {
                                Label(L("Back"), systemImage: "chevron.left")
                                    .font(SayoType.captionStrong).frame(minWidth: 64, minHeight: 44).contentShape(Rectangle())
                            }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("Back"))
                                .accessibilityIdentifier("wireless.close")
                            Text(L("Wireless transfer")).font(.system(.title3, design: .rounded).bold())
                            Spacer()
                        }
                        Text(L("Connect your computer and iPhone to the same Wi-Fi, then open the address in your computer’s browser."))
                            .font(SayoType.body).foregroundColor(Theme.textSecondary)
                        serviceCard
                        if let error = transfer.errorMessage { BannerView(kind: .warning, text: error) }
                        records
                        Text(L("Keep SayoSign in the foreground while transferring. Closing this page does not stop the service."))
                            .font(SayoType.caption).foregroundColor(Theme.textSecondary)
                        Text(L("Uses unencrypted HTTP on your local network. Only share the address and access code with trusted devices."))
                            .font(SayoType.caption).foregroundColor(Theme.textTertiary)
                    }
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
            }
            .navigationBarHidden(true)
            .alert(L("Stop wireless transfer?"), isPresented: $confirmingStop) {
                Button(L("Cancel"), role: .cancel) { }
                Button(L("Stop"), role: .destructive) { transfer.stop() }
            } message: {
                Text(L("Uploads will be interrupted. Files already being imported will finish importing."))
            }
        }
        .navigationViewStyle(.stack)
        .edgeSwipeDismiss(enabled: !confirmingStop, action: onClose)
    }

    private var serviceCard: some View {
        VStack(spacing: 18) {
            Toggle(isOn: Binding(get: { transfer.enabled }, set: { enabled in
                if enabled { transfer.start() }
                else if transfer.busy { confirmingStop = true }
                else { transfer.stop() }
            })) {
                Label(L("Wireless transfer"), systemImage: "wifi")
                    .font(SayoType.bodyStrong)
            }
            .disabled(!transfer.enabled && transfer.busy)
            .accessibilityIdentifier("wireless.toggle")
            HStack(spacing: 8) {
                if transfer.starting { ProgressView() }
                else { Circle().fill(transfer.running ? Theme.success : Theme.textTertiary).frame(width: 7, height: 7) }
                Text(L(transfer.starting ? "Starting…" : transfer.running ? "Ready to receive" : "Off"))
                    .font(SayoType.captionStrong).foregroundColor(Theme.textSecondary)
                Spacer()
            }
            if transfer.running {
                DividerSoft()
                WirelessQRCode(value: transfer.address).equatable()
                Text(transfer.address)
                    .font(.system(.body, design: .monospaced)).foregroundColor(Theme.textPrimary)
                    .multilineTextAlignment(.center).textSelection(.enabled)
                    .accessibilityIdentifier("wireless.address")
                Button {
                    UIPasteboard.general.string = transfer.address
                    Haptics.selection()
                    AppState.shared.show(L("Copied"))
                } label: { Label(L("Copy address"), systemImage: "doc.on.doc") }
                    .buttonStyle(SmallButtonStyle())
                DividerSoft()
                HStack {
                    Text(L("Access code")).font(SayoType.bodyStrong)
                    Spacer()
                    Text(transfer.code)
                        .font(.system(.title2, design: .monospaced).weight(.semibold)).tracking(3)
                        .foregroundColor(Theme.textPrimary)
                        .accessibilityIdentifier("wireless.code")
                }
                Text(L("Enter this code in the browser. A new code is generated each time you start the service."))
                    .font(SayoType.caption).foregroundColor(Theme.textTertiary)
                Text(L("IPA, DEB or DYLIB: up to 4 GB · .framework.zip: up to 512 MiB"))
                    .font(SayoType.captionStrong).foregroundColor(Theme.textSecondary)
                Button(role: .destructive) {
                    if transfer.busy { confirmingStop = true } else { transfer.stop() }
                } label: {
                    Label(L("Stop wireless transfer"), systemImage: "stop.circle")
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundColor(Theme.danger)
                    .accessibilityIdentifier("wireless.stop")
            } else if !transfer.starting {
                Text(L("Turn on wireless transfer to receive IPA or plugin files from your computer."))
                    .font(SayoType.caption).foregroundColor(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Recent transfers")).font(SayoType.title3).foregroundColor(Theme.textPrimary)
            if transfer.records.isEmpty {
                Text(L("Received files will appear here."))
                    .font(SayoType.caption).foregroundColor(Theme.textTertiary)
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(transfer.records) { record in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(record.name, systemImage: "shippingbox")
                                .font(SayoType.bodyStrong).lineLimit(2).foregroundColor(Theme.textPrimary)
                            if record.stage == .uploading {
                                ProgressView(value: Double(record.received), total: Double(max(1, record.total)))
                                Text(formatSize(record.received) + " / " + formatSize(record.total))
                                    .monospacedDigit().foregroundColor(Theme.textSecondary)
                            } else if record.stage == .importing {
                                HStack(spacing: 8) { ProgressView(); Text(L("Importing")) }
                                    .foregroundColor(Theme.textSecondary)
                            } else if record.stage == .imported {
                                Label(L(record.importedDestinationKey), systemImage: "checkmark.circle.fill").foregroundColor(Theme.success)
                            } else {
                                Label(L(record.error ?? "Transfer interrupted."), systemImage: "exclamationmark.triangle")
                                    .foregroundColor(Theme.danger)
                            }
                        }
                        .font(SayoType.caption).frame(maxWidth: .infinity, alignment: .leading).padding(16)
                        if record.id != transfer.records.last?.id { DividerSoft().padding(.horizontal, 16) }
                    }
                }
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
        }
    }
}

private struct WirelessQRCode: View, Equatable {
    let value: String
    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 156, height: 156).padding(12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
            }
        }.accessibilityHidden(true)
    }

    private var image: UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

struct WirelessTransferBanner: View {
    @ObservedObject private var transfer = WirelessTransfer.shared
    let open: () -> Void
    @State private var confirmingStop = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                Label(L("Wireless transfer is on"), systemImage: "wifi")
                    .font(SayoType.captionStrong).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.accessibilityIdentifier("library.wireless.status")
            Button {
                if transfer.busy { confirmingStop = true } else { transfer.stop() }
            } label: {
                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
            }.accessibilityLabel(L("Stop wireless transfer"))
        }
        .foregroundColor(Theme.mint).padding(.leading, 14)
        .background(Theme.mint.opacity(0.1), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
        .alert(L("Stop wireless transfer?"), isPresented: $confirmingStop) {
            Button(L("Cancel"), role: .cancel) { }
            Button(L("Stop"), role: .destructive) { transfer.stop() }
        } message: { Text(L("Uploads will be interrupted. Files already being imported will finish importing.")) }
    }
}

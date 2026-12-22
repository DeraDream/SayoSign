import SwiftUI

/// The four real stages reported by the signing engine. The mapping is kept
/// outside the view so it can be unit-tested without simulating a signature.
enum SigningStage: Int, CaseIterable {
    case preparing
    case processing
    case signing
    case completing

    static func known(_ engineStage: String) -> SigningStage? {
        switch engineStage {
        case "copy", "profile": return .preparing
        case "resources", "prepare", "inject": return .processing
        case "sign": return .signing
        case "zip": return .completing
        default: return nil
        }
    }

    init(engineStage: String) {
        self = Self.known(engineStage) ?? (engineStage.isEmpty ? .preparing : .processing)
    }

    var titleKey: String {
        switch self {
        case .preparing: return "Preparing IPA"
        case .processing: return "Processing Application"
        case .signing: return "Signing"
        case .completing: return "Completing"
        }
    }
}

struct SigningProgressView: View {
    @Environment(\.sayoAccent) private var accent
    let progress: Double
    let stage: String
    let report: SigningReport
    let done: SignedApp?
    let error: String?
    let isContainer: Bool
    let onRetry: () -> Void
    let onInstall: () -> Void
    let onShare: () -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var glow = false
    @State private var showingLog = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if showingLog {
                SigningLogView(report: report, outputSize: done?.size, error: error)
                    .padding(.vertical, 12)
                ProgressView(value: min(1, max(0, progress))).tint(Theme.mint)
            } else {
                GeometryReader { area in
                    ScrollView(showsIndicators: false) {
                        mainCard.frame(minHeight: area.size.height)
                    }
                }
                .padding(.vertical, 10)
            }
            timing
            footer
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The decorative circles have fixed sizes larger than an iPhone.
        // Keeping them in a background prevents them from widening the layout
        // and pushing the success card beyond the screen edges.
        .background(background.ignoresSafeArea())
        .onChange(of: error) { value in
            if value != nil { showingLog = true }
        }
        .onAppear {
            if failure { showingLog = true }
            withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8)) {
                appeared = true
            }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                glow = true
            }
        }
        .statusBarHidden()
        .onChange(of: stage) { value in
            guard reduceMotion == false, done == nil, error == nil, !value.isEmpty else { return }
            Haptics.selection()
        }
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [
                Color(white: 0.07), Color(white: 0.13), Color(white: 0.09)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.06), .clear],
                                     center: .center, startRadius: 4, endRadius: 230))
                .frame(width: 460, height: 460)
                .offset(x: 150, y: -210)
                .scaleEffect(glow ? 1.1 : 0.9)
                .blur(radius: 12)
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.04), .clear],
                                     center: .center, startRadius: 4, endRadius: 250))
                .frame(width: 500, height: 500)
                .offset(x: -160, y: 260)
                .scaleEffect(glow ? 0.95 : 1.08)
                .blur(radius: 18)
            LinearGradient(colors: [.clear, Color.black.opacity(0.35)],
                           startPoint: .center, endPoint: .bottom)
        }
    }

    private var header: some View {
        HStack {
            BrandMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("SayoSign")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundColor(.white)
                Text(L("Secure on-device signing"))
                    .font(SayoType.micro)
                    .foregroundColor(.white.opacity(0.5))
            }
            Spacer()
            if !isSigning {
                Button {
                    Haptics.light()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white.opacity(0.85))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(.ultraThinMaterial))
                        .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.7))
                }
                .accessibilityLabel(L("Close"))
            }
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : -8)
    }

    private var mainCard: some View {
        VStack(spacing: 18) {
            ring
            VStack(spacing: 5) {
                Text(title)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(SayoType.caption)
                    .foregroundColor(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let done {
                VStack(spacing: 6) {
                    Text(done.name + " · v" + done.version).font(SayoType.bodyStrong)
                    if done.size > 0 {
                        Text(L("Output size") + ": " + formatSize(done.size)).font(SayoType.caption)
                        if let input = report.analysis?.bytes, input > done.size {
                            let percent = Double(input - done.size) / Double(input) * 100
                            Text(LF("Saved %@ compared with the unpacked files", formatSize(input - done.size)) + String(format: " · %.1f%%", percent))
                                .font(SayoType.caption).foregroundColor(Theme.mint)
                        }
                    }
                }
                .multilineTextAlignment(.center).foregroundColor(.white)
            } else {
                stageList
            }
            if let error = error {
                Text(error)
                    .font(SayoType.caption)
                    .foregroundColor(Theme.danger)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(Color(white: 0.14).opacity(0.52))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .stroke(
                            LinearGradient(colors: [.white.opacity(0.24), Theme.lilac.opacity(0.18), .white.opacity(0.05)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: Theme.coral.opacity(0.18), radius: 30, y: 18)
        )
        .scaleEffect(appeared ? 1 : 0.96)
        .opacity(appeared ? 1 : 0)
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.08), lineWidth: 11)
            Circle()
                .trim(from: 0, to: success || failure ? 1 : max(0.002, min(1, progress)))
                .stroke(
                    success
                        ? AnyShapeStyle(LinearGradient(colors: [Theme.success, Theme.mint], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : failure
                            ? AnyShapeStyle(Theme.danger)
                            : AnyShapeStyle(Color(uiColor: accent.ink(dark: true))),
                    style: StrokeStyle(lineWidth: 11, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: (success ? Theme.success : failure ? Theme.danger : Theme.coral).opacity(0.45), radius: 10)
                .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85), value: progress)
            Circle()
                .stroke(Theme.lilac.opacity(0.12), lineWidth: 1)
                .padding(18)
                .scaleEffect(glow ? 1.04 : 0.96)
            icon
        }
        .frame(width: 172, height: 172)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var icon: some View {
        if success {
            Image(systemName: "checkmark")
                .font(.system(size: 48, weight: .bold))
                .foregroundColor(Theme.success)
                .transition(.scale.combined(with: .opacity))
        } else if failure {
            Image(systemName: "xmark")
                .font(.system(size: 42, weight: .bold))
                .foregroundColor(Theme.danger)
                .transition(.scale.combined(with: .opacity))
        } else if progress > 0.01 {
            VStack(spacing: 1) {
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                Text(L("Signing"))
                    .font(SayoType.micro)
                    .foregroundColor(.white.opacity(0.5))
            }
        } else {
            VStack(spacing: 10) {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)
                Text(L("Starting…"))
                    .font(SayoType.micro)
                    .foregroundColor(.white.opacity(0.55))
            }
        }
    }

    private var stageList: some View {
        VStack(spacing: 0) {
            ForEach(Array(stageTitles.enumerated()), id: \.offset) { index, title in
                HStack(spacing: 11) {
                    ZStack {
                        Circle()
                            .fill(stageColor(index))
                            .frame(width: 24, height: 24)
                        if index < currentStage || success {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                        } else if index == currentStage {
                            Circle().fill(.white).frame(width: 7, height: 7)
                        }
                    }
                    Text(title)
                        .font(index == currentStage ? .system(.subheadline, design: .rounded).weight(.semibold) : SayoType.subheadline)
                        .foregroundColor(index <= currentStage ? .white.opacity(0.9) : .white.opacity(0.35))
                    Spacer()
                    if index == currentStage && !success && !failure {
                        ProgressView().tint(.white).scaleEffect(0.7)
                    }
                }
                .padding(.vertical, 6)
                if index < stageTitles.count - 1 {
                    Rectangle()
                        .fill(.white.opacity(index < currentStage ? 0.2 : 0.07))
                        .frame(width: 1, height: 12)
                        .padding(.leading, 11.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 7)
    }

    private var timing: some View {
        HStack {
            if let elapsed = report.elapsed {
                Text(L("Elapsed") + String(format: "  %.3f s", elapsed))
            } else {
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    Text(L("Elapsed") + String(format: "  %.1f s", report.duration()))
                }
            }
            Spacer()
            if showingLog { Text("\(Int(progress * 100))%") }
            Button { showingLog.toggle() } label: {
                Label(L(showingLog ? "Signing" : "Signing log"), systemImage: showingLog ? "chart.pie.fill" : "list.bullet.rectangle")
                    .foregroundColor(Theme.mint).frame(minHeight: 40)
            }
            .accessibilityIdentifier("sign.log")
        }
        .font(SayoType.captionStrong).monospacedDigit()
        .foregroundColor(.white.opacity(0.8)).padding(.bottom, 6)
    }

    private var footer: some View {
        Group {
            if success {
                VStack(spacing: 9) {
                    Button {
                        Haptics.medium()
                        onInstall()
                    } label: {
                        Label(isContainer ? L("Run inside SayoSign") : L("Install now"),
                              systemImage: isContainer ? "play.fill" : "arrow.down.app.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    HStack(spacing: 9) {
                        Button {
                            Haptics.light()
                            onShare()
                        } label: {
                            Label(L("Share IPA"), systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(SmallButtonStyle(filled: false))
                        Button {
                            onClose()
                        } label: {
                            Text(L("Done"))
                        }
                        .buttonStyle(SmallButtonStyle(filled: false))
                    }
                }
            } else if failure {
                VStack(spacing: 9) {
                    Button {
                        Haptics.medium()
                        onRetry()
                    } label: {
                        Label(L("Retry"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button {
                        onClose()
                    } label: {
                        Text(L("Close"))
                    }
                    .buttonStyle(SmallButtonStyle(filled: false))
                }
            } else {
                Text(L("Keep SayoSign open while the signing engine works."))
                    .font(SayoType.micro)
                    .foregroundColor(.white.opacity(0.42))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 8)
            }
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 10)
    }

    // MARK: - State mapping

    private var isSigning: Bool { done == nil && error == nil }
    private var success: Bool { done != nil }
    private var failure: Bool { error != nil }

    private var stageTitles: [String] {
        SigningStage.allCases.map { L($0.titleKey) }
    }

    private var currentStage: Int {
        if success { return stageTitles.count }
        if failure { return max(0, rawStageIndex) }
        return rawStageIndex
    }

    private var rawStageIndex: Int {
        // The engine also emits human stage text (for example while requesting
        // a profile); keep those in the processing stage without inventing progress.
        SigningStage(engineStage: stage).rawValue
    }

    private var title: String {
        if success { return L("Signing Completed Successfully") }
        if failure { return L("Signing Failed") }
        if stage == "resources" { return L("Applying package edits") }
        if stage == "profile" { return L("Requesting profile from Apple") }
        if let known = SigningStage.known(stage) { return L(known.titleKey) }
        return stage.isEmpty ? L("Preparing IPA") : stage
    }

    private var subtitle: String {
        if success { return L("The signed IPA is ready.") }
        if failure { return L("The signing engine stopped before completing.") }
        if progress > 0.01 { return L("Progress reported by the signing engine.") }
        return L("The signing engine is starting.")
    }

    private func stageColor(_ index: Int) -> Color {
        if failure && index >= rawStageIndex { return Theme.danger.opacity(index == rawStageIndex ? 1 : 0.25) }
        if success || index < rawStageIndex { return Theme.success }
        if index == rawStageIndex { return Theme.coral }
        return .white.opacity(0.12)
    }
}

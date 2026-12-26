import SwiftUI

/// Floating smoked-glass capsule navigation used by the four existing tabs.
struct FloatingTabBar: View {
    @Binding var selection: Int
    let tabs: [Int]
    @ObservedObject var updates = UpdateStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    private let tabSymbols = ["square.stack.3d.up.fill", "puzzlepiece.extension.fill", "globe", "gearshape.fill", "arrow.down.circle.fill"]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { index in
                tabButton(index)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 7)
        .frame(maxWidth: 560)
        .smokedGlassCapsule(scheme: scheme)
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    @Environment(\.sayoAccent) private var accent

    private func tabButton(_ index: Int) -> some View {
        let selected = selection == index
        return Button {
            guard selection != index else { return }
            Haptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.78)) {
                selection = index
            }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tabSymbols[index])
                        .font(.system(size: 19, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundColor(selected ? Color(uiColor: accent.ink(dark: true)) : .white.opacity(0.70))
                        .shadow(color: selected ? Theme.lilac.opacity(0.9) : .clear, radius: 10)
                        .frame(width: 30, height: 25)
                    if index == 3 && updates.hasUpdate {
                        Circle()
                            .fill(Theme.coral)
                            .frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                            .offset(x: 3, y: -1)
                    }
                }
                Text(tabTitle(index))
                    .font(.system(size: 9.5, weight: selected ? .semibold : .medium, design: .rounded))
                    .foregroundColor(selected ? .white.opacity(0.96) : .white.opacity(0.58))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(colors: [
                                Theme.lilac.opacity(0.28),
                                Theme.coral.opacity(0.18),
                                Color.white.opacity(0.05)
                            ], startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(.white.opacity(0.14), lineWidth: 0.7)
                        )
                        .matchedGeometryEffect(id: "selectedTab", in: namespace)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tabTitle(index))
        .modifier(SelectedTabTrait(selected: selected))
        .accessibilityIdentifier("tab.\(index)")
    }

    private func tabTitle(_ index: Int) -> String {
        switch index {
        case 0: return L("Library")
        case 1: return L("Plugin library")
        case 2: return L("Sources")
        case 4: return L("Downloads")
        default: return L("Settings")
        }
    }
}

private struct SelectedTabTrait: ViewModifier {
    let selected: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if selected {
            content.accessibilityAddTraits(.isSelected)
        } else {
            content
        }
    }
}

extension View {
    /// Smoked Liquid Glass surface for the floating dock. On iOS 26 the system
    /// glass effect provides live refraction; older versions fall back to a
    /// material-free dark capsule so no oversized backdrop leaks behind it.
    @ViewBuilder
    func smokedGlassCapsule(scheme: ColorScheme) -> some View {
        let smoke = Color(white: 0.11)
        let smokeOpacity = scheme == .dark ? 0.62 : 0.72
        let rim = LinearGradient(
            colors: [.white.opacity(0.30), .white.opacity(0.05)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
                .glassEffect(.regular.tint(smoke.opacity(smokeOpacity)), in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).stroke(rim, lineWidth: 0.9).allowsHitTesting(false))
                .shadow(color: Color.black.opacity(0.32), radius: 22, y: 10)
                .shadow(color: Theme.lilac.opacity(0.10), radius: 18, y: 2)
        } else {
            self
                .background(Capsule(style: .continuous).fill(smoke.opacity(scheme == .dark ? 0.88 : 0.92)))
                .overlay(Capsule(style: .continuous).stroke(rim, lineWidth: 0.9).allowsHitTesting(false))
                .shadow(color: Color.black.opacity(0.28), radius: 20, y: 10)
        }
        #else
        self
            .background(Capsule(style: .continuous).fill(smoke.opacity(scheme == .dark ? 0.88 : 0.92)))
            .overlay(Capsule(style: .continuous).stroke(rim, lineWidth: 0.9).allowsHitTesting(false))
            .shadow(color: Color.black.opacity(0.28), radius: 20, y: 10)
        #endif
    }

    /// Hides the native tab bar while retaining TabView's navigation state.
    @ViewBuilder func hideSystemTabBar() -> some View {
        if #available(iOS 16.0, *) {
            self.toolbar(.hidden, for: .tabBar)
        } else {
            self
        }
    }

    /// Reserves the space occupied by the floating capsule so the last row in
    /// every scroll view can still be reached above it.
    func floatingTabBarInset() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: 74)
                .accessibilityHidden(true)
        }
    }
}

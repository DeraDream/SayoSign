import SwiftUI

extension View {
    /// Adds a left-edge swipe without replacing a page's existing gestures.
    func edgeSwipeDismiss(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 20, coordinateSpace: .local)
                .onEnded { value in
                    guard enabled, value.startLocation.x >= 0, value.startLocation.x <= 24,
                          value.translation.width >= 90,
                          value.translation.width > abs(value.translation.height) * 1.5 else { return }
                    action()
                }
        )
    }
}

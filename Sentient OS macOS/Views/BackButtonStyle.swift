// Shared white-pill appearance for Home and Back navigation buttons.
// makeBody keeps the label, hit area, and pressed/disabled feedback consistent.
// Doc: Documentation - Views - Home, Processing & Shared UI.md

import SwiftUI

struct BackButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.black)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(.white, in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.4)
            .modifier(BubbleMotion(pressed: configuration.isPressed))
    }
}

extension EnvironmentValues {
    /// Buttons in the Starchart's header move like the Overseer's bubbles (BubbleMotion), and the
    /// rounded action buttons there become capsules.
    @Entry var bubblyButtons = false
}

/// The Overseer's bubble motion for a button: it swells a touch under the pointer and squashes
/// when pressed, springing back with a small overshoot (the dock nodes' springs). Only where
/// `bubblyButtons` is set; still with Reduce Motion.
struct BubbleMotion: ViewModifier {
    var pressed: Bool
    @State private var hovered = false
    @Environment(\.bubblyButtons) private var bubbly
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.sidekickReduceMotionOverride) private var motionOverride

    func body(content: Content) -> some View {
        let still = !bubbly || !isEnabled || (motionOverride ?? systemReduced)
        content
            .scaleEffect(still ? 1 : pressed ? 0.93 : hovered ? 1.045 : 1)
            .animation(pressed ? .spring(response: 0.18, dampingFraction: 0.8)
                               : .spring(response: 0.38, dampingFraction: 0.58), value: pressed)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)
            .onHover { hovered = $0 }
    }
}

#Preview("Back navigation") {
    HStack(spacing: 16) {
        Button {} label: { Label("Home", systemImage: "arrow.left") }
        Button {} label: { Label("Back", systemImage: "chevron.left") }
        Button {} label: { Label("Back", systemImage: "chevron.left") }
            .disabled(true)
    }
    .buttonStyle(BackButtonStyle())
    .padding(24)
    .background(Color(white: 0.065))
    .preferredColorScheme(.dark)
}

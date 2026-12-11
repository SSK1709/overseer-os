//
//  StarchartBubble.swift
//  Sentient OS macOS
//
//  The Starchart's top-right controls (the volume sliders, Quick Notes, Insights) share one
//  motion, like iOS's: a panel swells out of the button it belongs to, a little past full size and
//  back, coming into focus as it grows (a short blur), and shrinks back into it, quicker, on the
//  way out. The buttons themselves give under the pointer: a slight swell on hover, a squeeze when
//  pressed, both on a spring.
//  Used by NightSkyView (the volume sliders, which cascade one after another), QuickNotesPanel and
//  KnowledgeInsightsPanel.
//

import SwiftUI

extension Animation {
    /// In: a lively spring that overshoots a touch.
    static let bubble = Animation.spring(response: 0.42, dampingFraction: 0.66)
    /// Out: quicker and settled, no bounce.
    static let bubbleOut = Animation.spring(response: 0.28, dampingFraction: 0.92)
}

private struct BubbleEffect: ViewModifier {
    let progress: CGFloat          // 0 = inside its button, 1 = open
    let anchor: UnitPoint
    func body(content: Content) -> some View {
        content
            .scaleEffect(0.5 + 0.5 * progress, anchor: anchor)
            .blur(radius: (1 - progress) * 5)
            .opacity(Double(min(1, progress * 1.8)))
    }
}

extension AnyTransition {
    /// Swells out of `anchor` (the corner its button is on) and shrinks back into it; `delay`
    /// staggers a cascade (the out delay is given separately, so a cascade folds from the far end).
    static func bubble(_ anchor: UnitPoint = .topTrailing, delay: Double = 0, outDelay: Double = 0) -> AnyTransition {
        let effect = AnyTransition.modifier(active: BubbleEffect(progress: 0, anchor: anchor),
                                            identity: BubbleEffect(progress: 1, anchor: anchor))
        return .asymmetric(insertion: effect.animation(.bubble.delay(delay)),
                           removal: effect.animation(.bubbleOut.delay(outDelay)))
    }
}

/// A button that swells a little under the pointer and squeezes when pressed, on a spring.
struct BubbleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BubbleButtonBody(configuration: configuration)
    }

    private struct BubbleButtonBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovered = false
        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.92 : (hovered ? 1.04 : 1))
                .animation(.spring(response: 0.26, dampingFraction: 0.6), value: configuration.isPressed)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

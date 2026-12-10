//
//  OverseerReplyLine.swift
//  Sentient OS macOS
//
//  The Overseer's reply, typed out under the light (OverseerSpeech). It follows the light as the
//  camera moves; when the light is off screen or inside a zoomed-in solar system, it sits just
//  above the chat box instead. Pure SwiftUI with no hit testing: nothing here may take the sky's
//  clicks. Its timeline runs only while there's a line to show.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import SwiftUI

struct OverseerReplyLine: View {
    @ObservedObject var model: NightSkyModel
    var size: CGSize
    @State private var speech = OverseerSpeech.shared

    var body: some View {
        let live = speech.script != nil && !speech.lineHidden
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !live)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            if live, let script = speech.script, speech.showing(at: t) {
                let elapsed = speech.elapsed(at: t)
                let typed = speech.still ? script.text.count : OverseerSpeechTiming.typed(script, at: elapsed)
                let shown = String(script.text.prefix(typed))
                let rest = String(script.text.dropFirst(typed))
                (Text(shown).foregroundStyle(Theme.Ink.statusInk) + Text(rest).foregroundStyle(.clear))
                    .font(.system(size: 15, weight: .regular))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .shadow(color: .black.opacity(0.85), radius: 8)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .frame(maxWidth: 520)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(OverseerSpeechTiming.opacity(script, at: elapsed))
                    .position(anchor())
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(speech.script.map { "The Overseer: " + $0.text } ?? "")
    }

    /// Under the light, or above the box when the light isn't where the eye is.
    private func anchor() -> CGPoint {
        let hole = model.singularity(size: size)
        let below = CGPoint(x: hole.center.x, y: hole.center.y + max(70, hole.radius * 4) + 34)
        let onScreen = model.focusedSystem == nil && hole.center.x > 80 && hole.center.x < size.width - 80
            && below.y > 60 && below.y < size.height - 200
        return onScreen ? below : CGPoint(x: size.width / 2, y: size.height - 230)
    }
}

//
//  OverseerReplyLine.swift
//  Sentient OS macOS
//
//  The Overseer's reply, typed out letter by letter just under the Overseer (OverseerSpeech), in
//  the serif of the notes' headings. It's set into the sky rather than over it: NightSkyView draws
//  it between deep space and the stars, so stars and their names pass in front of it, and it's
//  soft (about 60 % opacity, no hard shadow). It follows the Overseer as the camera moves; when the
//  Overseer is off screen or a solar system is open, it sits just above the chat box instead. Pure
//  SwiftUI with no hit testing: nothing here may take the sky's clicks. Its timeline runs only
//  while there's a line to show.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import SwiftUI

struct OverseerReplyLine: View {
    let model: NightSkyModel
    var size: CGSize
    @State private var speech = OverseerSpeech.shared

    /// How see-through the line is, and the most space it takes.
    static let opacity = 0.6
    static let width: CGFloat = 480, height: CGFloat = 150

    var body: some View {
        let live = speech.script != nil && !speech.lineHidden
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !live)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            if live, let script = speech.script, speech.showing(at: t) {
                let elapsed = speech.elapsed(at: t)
                let typed = speech.still ? script.text.count : OverseerSpeechTiming.typed(script, at: elapsed)
                // Untyped text is drawn clear, so the line's layout never moves while it types.
                (Text(script.text.prefix(typed)).foregroundStyle(.white)
                 + Text(script.text.dropFirst(typed)).foregroundStyle(.clear))
                    .font(.system(size: 17, design: .serif))
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .shadow(color: .black.opacity(0.5), radius: 10)
                    .frame(width: Self.width, height: Self.height, alignment: .top)
                    .opacity(Self.opacity * OverseerSpeechTiming.opacity(script, at: elapsed))
                    .position(anchor())
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(speech.script.map { "The Overseer: " + $0.text } ?? "")
    }

    /// The centre of the line's frame: its top just under the Overseer's glow, or above the box
    /// when the Overseer isn't where the eye is.
    private func anchor() -> CGPoint {
        let hole = model.singularity(size: size)
        let top = hole.center.y + max(24, hole.radius * 0.95) + 6
        let onScreen = model.focusedSystem == nil && hole.center.x > 80 && hole.center.x < size.width - 80
            && top > 40 && top + Self.height < size.height - 110
        let y = onScreen ? top : size.height - 220 - Self.height
        return CGPoint(x: onScreen ? hole.center.x : size.width / 2, y: y + Self.height / 2)
    }
}

//
//  OverseerReplyLine.swift
//  Sentient OS macOS
//
//  The Overseer's reply, typed out letter by letter just under the Overseer (OverseerSpeech), in
//  the serif of the notes' headings. It's set into the sky rather than over it: NightSkyView draws
//  it between deep space and the stars, so stars and their names pass in front of it, and it's
//  soft (88 % opacity, no hard shadow). It types inside an invisible four-line box: once the text
//  reaches the bottom, it slides up a line at a time and the oldest lines fade out behind the box's
//  top edge. It follows the Overseer as the camera moves. Zoomed into a solar system, it moves
//  to the side of the screen the Overseer lies toward from that system (a narrower box, so it
//  stays clear of the planets); with the Overseer off screen otherwise, it sits above the chat box. Pure
//  SwiftUI with no hit testing: nothing here may take the sky's clicks. Its timeline runs only
//  while there's a line to show.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import SwiftUI

struct OverseerReplyLine: View {
    let model: NightSkyModel
    var size: CGSize
    /// The sky can be seen (its window on screen, the Starchart in front): otherwise nothing draws.
    var visible = true
    @State private var speech = OverseerSpeech.shared
    /// The typed text's height, measured; past the box it pushes the text up.
    @State private var contentHeight: CGFloat = 0
    /// The whole reply's height at the box's width, measured before it's typed: past two lines it
    /// sets flush left (a centred paragraph is hard to follow), decided up front so it never jumps.
    @State private var fullHeight: CGFloat = 0
    /// The line that has finished fading (its start time and text), so the timeline stops for good
    /// instead of ticking at 60 fps until the next reply (it ran on after every reply, hidden
    /// window or not: about 13 % CPU doing nothing).
    @State private var finished: String?

    /// How see-through the line is, and its invisible box: four lines of 17 pt serif, about 60
    /// characters a line.
    static let opacity = 0.88
    static let width: CGFloat = 440, height: CGFloat = 100
    static let lineSpacing: CGFloat = 4
    /// Two lines of 17 pt serif with their spacing, and a little over.
    static let twoLines: CGFloat = 52
    /// Beside a solar system: narrower, so it keeps to its side of the screen.
    static let sideWidth: CGFloat = 320
    /// How far the box's top edge fades, as the text slides under it.
    static let fade: CGFloat = 24
    /// The slide up when a new line starts.
    static let slide = Animation.easeOut(duration: 0.22)

    var body: some View {
        let key = speech.script.map { "\(speech.startedAt)|\($0.text)" }
        let live = key != nil && !speech.lineHidden && finished != key
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !live || !visible)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            if live, let script = speech.script, speech.showing(at: t) {
                let elapsed = speech.elapsed(at: t)
                let typed = speech.still ? script.text.count : OverseerSpeechTiming.typed(script, at: elapsed)
                let overflow = max(0, contentHeight - Self.height)
                let width = boxWidth
                let shown = min(contentHeight, Self.height)
                Color.clear
                    .frame(width: width, height: Self.height)
                    .overlay(alignment: .top) {
                        line(script.text, typed: typed, width: width, leading: fullHeight > Self.twoLines,
                             fade: OverseerSpeechTiming.fading(script, at: elapsed)
                                ? { OverseerSpeechTiming.wordOpacity(script, position: $0, at: elapsed) } : nil)
                            .offset(y: -overflow)
                            .animation(speech.still ? nil : Self.slide, value: overflow)
                    }
                    .clipped()
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: overflow > 0 ? Self.fade : 0)
                            Rectangle()
                        }
                        .animation(Self.slide, value: overflow > 0)
                    }
                    // A soft dark glow behind the words, as tall as what's showing, so they read over
                    // the Overseer's flare and the brightest stars. Outside the mask: never clipped.
                    .background {
                        Ellipse()
                            .fill(.black.opacity(0.38))
                            .frame(width: width + 70, height: max(shown, 22) + 44)
                            .blur(radius: 26)
                            .offset(y: (shown - Self.height) / 2)
                    }
                    .opacity(Self.opacity * OverseerSpeechTiming.opacity(script, at: elapsed))
                    .position(anchor())
            } else if live, speech.script != nil, !speech.showing(at: t) {
                // Faded out: stop the timeline (see `finished`).
                Color.clear.onAppear { finished = key }
            }
        }
        .background {
            // The whole reply, never drawn: only measured.
            if let text = speech.script?.text {
                styled(Text(text)).frame(width: boxWidth).fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(speech.script.map { "The Overseer: " + $0.text } ?? "")
        .onChange(of: speech.script?.text) { _, _ in contentHeight = 0 }
    }

    /// The typed letters, plus the rest of the word being typed drawn clear, so a word never jumps
    /// to the next line halfway through. Its height grows a line at a time as it types.
    /// Fading, `fade` gives each word's opacity from its place among the words on view.
    private func line(_ text: String, typed: Int, width: CGFloat, leading: Bool,
                      fade: ((Double) -> Double)? = nil) -> some View {
        let content: Text
        if let fade {
            content = Self.fadingText(text, width: width, fade: fade)
        } else {
            let shown = text.prefix(typed)
            let rest = text.dropFirst(typed).prefix(while: { $0 != " " && $0 != "\n" })
            content = Text(shown).foregroundStyle(.white) + Text(rest).foregroundStyle(.clear)
        }
        return styled(content)
            .multilineTextAlignment(leading ? .leading : .center)
            .shadow(color: .black.opacity(0.5), radius: 10)
            .frame(width: width, alignment: leading ? .leading : .center)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
    }

    /// The whole reply, each word at its own opacity as the line fades, oldest first. Only the
    /// last four lines or so are on view (the rest slid out the top), so the order is spread over
    /// those; neighbouring words at the same opacity are set as one run.
    static func fadingText(_ text: String, width: CGFloat, fade: (Double) -> Double) -> Text {
        let chars = Array(text)
        let onView = Int(width / 8) * 4            // about 55 characters a line at 440 pt, 4 lines
        let from = max(0, chars.count - onView)
        let span = Double(max(1, chars.count - from))
        var out = Text("")
        var run = "", runOpacity = -1.0
        func flush() {
            guard !run.isEmpty else { return }
            out = out + Text(run).foregroundStyle(.white.opacity((runOpacity * 50).rounded() / 50))
            run = ""
        }
        var i = 0
        while i < chars.count {
            var j = i
            while j < chars.count, chars[j] != " ", chars[j] != "\n" { j += 1 }
            while j < chars.count, chars[j] == " " || chars[j] == "\n" { j += 1 }
            let o = (fade(Double(max(0, i - from)) / span) * 50).rounded() / 50
            if o != runOpacity { flush(); runOpacity = o }
            run += String(chars[i..<j])
            i = j
        }
        flush()
        return out
    }

    /// The line's type: the notes' heading serif. The measured copy uses the same, so they agree.
    private func styled(_ text: Text) -> some View {
        text.font(.system(size: 17, design: .serif)).lineSpacing(Self.lineSpacing)
    }

    private var focused: Int? { model.focusedSystem ?? model.shownSystem }
    private var boxWidth: CGFloat { Self.boxWidth(model) }
    private static func boxWidth(_ model: NightSkyModel) -> CGFloat {
        (model.focusedSystem ?? model.shownSystem) != nil ? sideWidth : width
    }

    /// Where the line's box is in the sky (the same space as the sky's own clicks), while a line
    /// shows: a click there opens the conversation (NightSkyView's SkyEventCatcher).
    @MainActor static func frame(model: NightSkyModel, size: CGSize) -> CGRect? {
        let speech = OverseerSpeech.shared
        guard speech.script != nil, !speech.lineHidden,
              speech.showing(at: Date().timeIntervalSinceReferenceDate) else { return nil }
        let w = boxWidth(model), c = anchor(model: model, size: size)
        return CGRect(x: c.x - w / 2, y: c.y - height / 2, width: w, height: height)
    }

    /// The centre of the box. Out in the galaxy: its top just under the Overseer's glow, or above
    /// the chat box when the Overseer is off screen. Zoomed into a system: toward the Overseer,
    /// blended in with the zoom so it glides there.
    private func anchor() -> CGPoint { Self.anchor(model: model, size: size) }

    private static func anchor(model: NightSkyModel, size: CGSize) -> CGPoint {
        let focused = model.focusedSystem ?? model.shownSystem
        let w = Self.boxWidth(model)
        let hole = model.singularity(size: size)
        let top = hole.center.y + max(24, hole.radius * 0.95) + 6
        let onScreen = hole.center.x > 80 && hole.center.x < size.width - 80
            && top > 40 && top + Self.height < size.height - 110
        let galaxy = onScreen ? CGPoint(x: hole.center.x, y: top + Self.height / 2)
            : CGPoint(x: size.width / 2, y: size.height - 220 - Self.height / 2)
        guard let s = focused, let system = model.systemOnScreen(s, size: size) else { return galaxy }
        let side = OverseerReplyPlacement.toward(hole.center, from: system, size: size, box: CGSize(width: w, height: Self.height))
        let b = CGFloat(min(1, max(0, model.systemBlend)))
        return CGPoint(x: galaxy.x + (side.x - galaxy.x) * b, y: galaxy.y + (side.y - galaxy.y) * b)
    }
}

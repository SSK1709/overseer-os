//
//  OverseerSpeech.swift
//  Sentient OS macOS
//
//  The Overseer speaking on the Starchart: when a reply lands, it is typed out letter by letter
//  just under the Overseer (the light at the sky's centre) at a speaking pace, and every word gives
//  the Overseer a flash and a slight swell (NightSkyModel adds `talkLevel` to the heartbeat
//  channel). Seven seconds after the last word, with nothing new, the line fades. The timings are
//  worked out once per reply (`OverseerSpeechTiming`), so a voice can later replace the word onsets
//  with its engine's own word boundaries and the Overseer will follow the voice.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import AppKit
import Observation

/// Pure timing: which words, when each starts, how strongly the light answers it.
nonisolated enum OverseerSpeechTiming {
    /// The most of a reply typed under the Overseer; the rest is in the conversation.
    static let maxChars = 600
    /// How long the line stays after its last word, then how long it takes to fade.
    static let hold: Double = 7, fade: Double = 0.8
    /// A word's pace: a base plus a little per letter, and pauses after punctuation.
    static let baseWord = 0.07, perChar = 0.017
    static let sentencePause = 0.2, clausePause = 0.1, linePause = 0.18

    struct Word: Sendable, Equatable {
        /// Where the word ends in `text` (characters), so the typed prefix is text.prefix(end).
        let end: Int
        let onset: Double
        /// How strongly the Overseer flashes: longer words, stronger flashes (0.35…0.8).
        let weight: Double
    }

    /// When each character of `text` appears: a word's letters (and the space after it) are spread
    /// evenly over the word's own time, so typing goes letter by letter at the word's pace.

    struct Script: Sendable, Equatable {
        let text: String
        let words: [Word]
        /// One onset per character of `text`, rising.
        let letters: [Double]
        /// When the last word has been typed.
        let duration: Double
        var shownFor: Double { duration + hold + fade }
    }

    /// Plain text for the sky: Markdown's marks and emoji dropped, whitespace folded, cut at a word
    /// near `maxChars` with an ellipsis.
    static func plain(_ markdown: String) -> String {
        let attributed = (try? AttributedString(markdown: markdown,
                                                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        var text = withoutEmoji(attributed.map { String($0.characters) } ?? markdown)
        text = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > maxChars else { return text }
        let cut = text.prefix(maxChars)
        let atWord = cut.lastIndex(where: { $0 == " " || $0 == "\n" }).map { cut[..<$0] } ?? cut
        return String(atWord).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    /// Emoji and their joiners, variation selectors and keycaps removed. Text symbols stay
    /// (digits, #, ©, ™, plain arrows).
    static func withoutEmoji(_ s: String) -> String {
        var scalars = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            let p = u.properties
            let emoji = p.isEmojiPresentation || (p.isEmoji && u.value >= 0x2190)
            if emoji || u.value == 0x200D || u.value == 0xFE0F || u.value == 0x20E3 { continue }
            scalars.append(u)
        }
        return String(scalars)
    }

    static func script(_ markdown: String) -> Script {
        let text = plain(markdown)
        var words: [Word] = []
        var t = 0.0
        var index = 0
        var current = ""
        func finish(at end: Int, pauseAfter last: Character?) {
            guard !current.isEmpty else { return }
            let letters = current.filter(\.isLetter).count
            words.append(Word(end: end, onset: t, weight: min(0.8, 0.35 + 0.05 * Double(letters))))
            t += baseWord + perChar * Double(current.count)
            if let last {
                if ".!?…".contains(last) { t += sentencePause }
                else if ",;:—".contains(last) { t += clausePause }
            }
            current = ""
        }
        for ch in text {
            index += 1
            if ch == " " || ch == "\n" {
                finish(at: index - 1, pauseAfter: text.isEmpty ? nil : current.last)
                if ch == "\n" { t += linePause }
            } else {
                current.append(ch)
            }
        }
        finish(at: index, pauseAfter: current.last)
        // Letters: each word's characters (and the gap after it) spread over its time, from its onset.
        var letters: [Double] = []
        letters.reserveCapacity(text.count)
        var start = 0
        for w in words {
            let span = baseWord + perChar * Double(w.end - start)
            let count = max(1, w.end - start)
            // The gap before this word (spaces, new lines) appears with its first letter.
            while letters.count < start { letters.append(w.onset) }
            for i in 0..<count { letters.append(w.onset + span * Double(i) / Double(count)) }
            start = w.end
        }
        while letters.count < text.count { letters.append(letters.last ?? 0) }
        let duration = letters.last.map { $0 + baseWord } ?? 0
        return Script(text: text, words: words, letters: letters, duration: duration)
    }

    /// How many characters are typed `elapsed` seconds in.
    static func typed(_ s: Script, at elapsed: Double) -> Int {
        guard elapsed >= 0 else { return 0 }
        // letters is sorted: binary search for the first onset after `elapsed`.
        var lo = 0, hi = s.letters.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if s.letters[mid] <= elapsed { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The line's opacity: whole while typing and for `hold` after, then fading.
    static func opacity(_ s: Script, at elapsed: Double) -> Double {
        let fadeStart = s.duration + hold
        if elapsed < fadeStart { return 1 }
        return max(0, 1 - (elapsed - fadeStart) / fade)
    }

    /// The Overseer's flash `elapsed` seconds in: a quick rise and a ~0.12 s fall on every word.
    static func talk(_ s: Script, at elapsed: Double) -> Double {
        guard elapsed >= 0, elapsed <= s.duration + 0.6 else { return 0 }
        var level = 0.0
        for w in s.words where w.onset <= elapsed && elapsed - w.onset < 0.6 {
            let x = elapsed - w.onset
            level += w.weight * exp(-x * 9) * (1 - exp(-x * 55)) * 1.2
        }
        return min(1, level)
    }
}

/// What the Overseer is saying now, for the Starchart (the reply line and the Overseer's flashes).
@MainActor @Observable
final class OverseerSpeech {
    static let shared = OverseerSpeech()

    private(set) var script: OverseerSpeechTiming.Script?
    /// When the current line started, on the sky's clock (Date.timeIntervalSinceReferenceDate).
    private(set) var startedAt: TimeInterval = 0
    /// The conversation panel is open, so the line isn't typed over the sky (the Overseer still flashes).
    var lineHidden = false
    /// Reduce Motion: the line appears whole and the Overseer doesn't flash.
    private(set) var still = false
    /// The sky can't show the line yet (it's still arriving): the clock waits, so a line said now
    /// (the greeting, on launch) is typed once it can be seen instead of appearing already typed.
    var held = false {
        didSet {
            guard held != oldValue else { return }
            let now = Date().timeIntervalSinceReferenceDate
            if held { heldAt = now } else { startedAt += now - heldAt }
        }
    }
    private var heldAt: TimeInterval = 0
    /// The line's own time at `t`: frozen while held.
    private func at(_ t: TimeInterval) -> Double { (held ? heldAt : t) - startedAt }

    /// Say a reply: typed under the Overseer from now.
    func say(_ markdown: String, now: Date = Date()) {
        let s = OverseerSpeechTiming.script(markdown)
        guard !s.words.isEmpty else { return }
        still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        script = s
        startedAt = now.timeIntervalSinceReferenceDate
        // Said while held: it starts when the hold lifts.
        if held { heldAt = startedAt }
    }

    /// A new message from the user: the last reply's line goes.
    func clear() { script = nil }

    func elapsed(at t: TimeInterval) -> Double { at(t) }

    /// For NightSkyModel's tick: 0…1, the Overseer's talking flash now.
    func talkLevel(at t: TimeInterval) -> Double {
        guard let script, !still else { return 0 }
        return held ? 0 : OverseerSpeechTiming.talk(script, at: at(t))
    }

    /// Still typing (or just finished): the Overseer's heartbeat rests, so thinking never beats
    /// over speaking. The run often keeps going a few seconds after its reply lands.
    func speaking(at t: TimeInterval) -> Bool {
        guard let script else { return false }
        return at(t) < script.duration + 0.4
    }

    /// Whether the line still has anything to show at `t` (for pausing its timeline).
    func showing(at t: TimeInterval) -> Bool {
        guard let script else { return false }
        return at(t) < script.shownFor
    }
}

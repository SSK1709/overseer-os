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
    /// The most of a reply typed and spoken under the Overseer (a safety cap well past any normal
    /// reply: at 600 a two-paragraph answer stopped partway through).
    static let maxChars = 3000
    /// How long the line stays after its last word, then how long it takes to fade: word by word,
    /// oldest first, each word over `wordFade`, the last starting `fadeSpread` after the first.
    static let hold: Double = 7, wordFade: Double = 0.5, fadeSpread: Double = 1.3
    static let fade: Double = fadeSpread + wordFade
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

    /// The same script, retimed to a voice: each word starts when it's spoken (`onsets`, one per
    /// word; nil where the speech engine gave none, filled in between its neighbours) and its
    /// letters are spread over the time until the next word, so the typing follows the voice.
    ///
    /// `pendingFrom`: a reply spoken sentence by sentence as it's made. Words from this index on
    /// aren't spoken yet, so they wait (typed only once a later retime gives them their times);
    /// the word before them is typed at its own pace, not stretched over the wait.
    static let pending: Double = 1_000_000
    /// The slowest a voiced word is typed: about the pace of unhurried speech.
    static let slowest = 0.1, slowestPerChar = 0.06

    static func voiced(_ s: Script, onsets: [Double?], duration: Double, pendingFrom: Int? = nil) -> Script {
        guard onsets.count == s.words.count, !s.words.isEmpty else { return s }
        if let cut = pendingFrom, cut < onsets.count {
            let head = voiced(Script(text: s.text, words: Array(s.words.prefix(cut)), letters: s.letters, duration: s.duration),
                              onsets: Array(onsets.prefix(cut)), duration: duration)
            guard cut > 0, head.words.count == cut else { return s }
            let typedUpTo = s.words[cut - 1].end
            let words = head.words + s.words[cut...].map { Word(end: $0.end, onset: pending, weight: $0.weight) }
            var letters = Array(head.letters.prefix(typedUpTo))
            if let last = head.words.last {
                // The last spoken word isn't stretched over the wait for the next sentence.
                let begin = s.words.count > 1 && cut > 1 ? s.words[cut - 2].end : 0
                let count = max(1, typedUpTo - begin)
                let span = baseWord + perChar * Double(count)
                for k in begin..<typedUpTo where k < letters.count {
                    letters[k] = last.onset + span * Double(k - begin) / Double(count)
                }
            }
            while letters.count < s.text.count { letters.append(pending) }
            return Script(text: s.text, words: words, letters: letters, duration: pending)
        }
        let known = onsets.enumerated().compactMap { i, t in t.map { (i, max(0, $0)) } }
        guard !known.isEmpty else { return s }
        var times = [Double](repeating: 0, count: onsets.count)
        for i in times.indices {
            if let t = onsets[i] { times[i] = max(0, t); continue }
            let before = known.last { $0.0 < i }, after = known.first { $0.0 > i }
            switch (before, after) {
            case let (b?, a?): times[i] = b.1 + (a.1 - b.1) * Double(i - b.0) / Double(a.0 - b.0)
            case let (b?, nil): times[i] = b.1 + Double(i - b.0) * (baseWord + 0.15)
            case let (nil, a?): times[i] = max(0, a.1 - Double(a.0 - i) * (baseWord + 0.15))
            default: break
            }
        }
        for i in times.indices.dropFirst() { times[i] = max(times[i], times[i - 1]) }   // never backwards
        let end = max(duration, (times.last ?? 0) + baseWord)
        var words: [Word] = []
        var letters: [Double] = []
        letters.reserveCapacity(s.text.count)
        var start = 0
        for (i, w) in s.words.enumerated() {
            words.append(Word(end: w.end, onset: times[i], weight: w.weight))
            let next = i + 1 < times.count ? times[i + 1] : end
            // Typed over most of the word's spoken time (a touch ahead of the next word), but no
            // slower than speech: the gap after a sentence's last word (the pause, the trailing
            // silence at the end of the reply) isn't typed into it. That gap made the last word
            // crawl.
            let count = max(1, w.end - start)
            let span = max(0.04, min((next - times[i]) * 0.85, slowest + slowestPerChar * Double(count)))
            while letters.count < start { letters.append(times[i]) }
            for k in 0..<count { letters.append(times[i] + span * Double(k) / Double(count)) }
            start = w.end
        }
        while letters.count < s.text.count { letters.append(letters.last ?? 0) }
        return Script(text: s.text, words: words, letters: Array(letters.prefix(s.text.count)),
                      duration: max(end, letters.last ?? 0))
    }

    /// The text as it should be said: "3h" → "3 hours", "45 min" → "45 minutes", "&" → "and"
    /// (an engine reads "3h" as "three aitch"). The typed text is unchanged; `map` takes each
    /// UTF-16 offset in the spoken text back to the typed text, so the engine's word markers still
    /// line up with the typed words.
    static func spoken(_ text: String) -> (text: String, map: [Int]) {
        let source = text as NSString
        // Every rule's matches, earliest first; a match overlapping an earlier one is skipped.
        var found: [(range: NSRange, replacement: String)] = []
        for rule in spokenRules {
            for m in rule.regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                found.append((m.range, rule.say(m, source)))
            }
        }
        found.sort { $0.range.location < $1.range.location }
        var out = ""
        var map: [Int] = []
        var cursor = 0
        func keep(upTo end: Int) {
            guard end > cursor else { return }
            out += source.substring(with: NSRange(location: cursor, length: end - cursor))
            map += Array(cursor..<end)
            cursor = end
        }
        for f in found where f.range.location >= cursor {
            keep(upTo: f.range.location)
            out += f.replacement
            map += Array(repeating: f.range.location, count: (f.replacement as NSString).length)
            cursor = f.range.location + f.range.length
        }
        keep(upTo: source.length)
        map.append(source.length)
        return (out, map)
    }

    private struct SpokenRule: @unchecked Sendable {   // immutable after init; NSRegularExpression is thread-safe
        let regex: NSRegularExpression
        let say: @Sendable (NSTextCheckingResult, NSString) -> String
        init(_ pattern: String, _ say: @escaping @Sendable (NSTextCheckingResult, NSString) -> String) {
            regex = try! NSRegularExpression(pattern: pattern)
            self.say = say
        }
        /// A fixed table: group 1 is looked up in `words`.
        init(_ pattern: String, words: [String: String]) {
            self.init(pattern) { m, s in words[s.substring(with: m.range(at: 1))] ?? s.substring(with: m.range) }
        }
    }

    static let months = ["Jan": "January", "Feb": "February", "Mar": "March", "Apr": "April", "Jun": "June",
                         "Jul": "July", "Aug": "August", "Sep": "September", "Sept": "September",
                         "Oct": "October", "Nov": "November", "Dec": "December"]
    static let weekdays = ["Mon": "Monday", "Tue": "Tuesday", "Tues": "Tuesday", "Wed": "Wednesday",
                           "Thu": "Thursday", "Thur": "Thursday", "Thurs": "Thursday", "Fri": "Friday",
                           "Sat": "Saturday", "Sun": "Sunday"]

    /// An engine reads "Dec" as "deck", "3h" as "three aitch", "8 am" as the verb. Months and
    /// weekdays only next to a date or another day ("Sat" and "Mar" are words too).
    private static let spokenRules: [SpokenRule] = {
        let month = "Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept|Sep|Oct|Nov|Dec"
        let day = "Mon|Tues|Tue|Wed|Thurs|Thur|Thu|Fri|Sat|Sun"
        return [
            SpokenRule(#"\b(\d+)\s?(hrs|hr|h|mins|min)\b"#) { m, s in
                let number = s.substring(with: m.range(at: 1))
                let unit = s.substring(with: m.range(at: 2)).hasPrefix("h") ? "hour" : "minute"
                return "\(number) \(unit)\(number == "1" ? "" : "s")"
            },
            SpokenRule(#"\b(\d+)\s?(secs|sec|wks|wk|yrs|yr)\b"#) { m, s in
                let number = s.substring(with: m.range(at: 1))
                let u = s.substring(with: m.range(at: 2))
                let unit = u.hasPrefix("s") ? "second" : u.hasPrefix("w") ? "week" : "year"
                return "\(number) \(unit)\(number == "1" ? "" : "s")"
            },
            SpokenRule(#"&"#) { _, _ in "and" },
            SpokenRule(#"(?<=\d)%"#) { _, _ in " percent" },
            // A month next to a day number: "Dec 17", "Dec. 17", "17 Dec".
            SpokenRule(#"\b(\#(month))\b\.?(?=\s+\d)"#, words: months),
            SpokenRule(#"(?<=\d )(\#(month))\b\.?"#, words: months),
            // A weekday before a date, a month or "the": "Thu Dec 17", "Fri, 18th", "Tue the 22nd";
            // or in a range: "Mon–Fri".
            SpokenRule(#"\b(\#(day))\b\.?(?=,?\s+(?:\d|\#(month)|the\b))"#, words: weekdays),
            SpokenRule(#"\b(\#(day))\b\.?(?=\s*[-–—]\s*(?:\#(day))\b)"#, words: weekdays),
            SpokenRule(#"(?<=[-–—])\s*(\#(day))\b\.?"#) { m, s in
                let raw = s.substring(with: m.range)
                return String(raw.prefix { $0 == " " }) + (weekdays[s.substring(with: m.range(at: 1))] ?? raw)
            },
            // "8 am", "3:30pm", "6 p.m." (letters, so neither the verb nor a sentence's end).
            SpokenRule(#"(?<=\d)\s?([ap])(?:m|\.m\.)(?=[\s,;:.)!?]|$)"#) { m, s in
                s.substring(with: m.range(at: 1)).lowercased() == "a" ? " A M" : " P M"
            },
            SpokenRule(#"\be\.g\.(?=\s|,|$)"#) { _, _ in "for example" },
            SpokenRule(#"\bi\.e\.(?=\s|,|$)"#) { _, _ in "that is" },
            SpokenRule(#"\betc\.(?=\s+[a-z])"#) { _, _ in "et cetera" },
            SpokenRule(#"\betc\b"#) { _, _ in "et cetera" },
            SpokenRule(#"\bvs\b\.?"#) { _, _ in "versus" },
            SpokenRule(#"\bapprox\b\.?"#) { _, _ in "approximately" },
            SpokenRule(#"\bw/(?=\s)"#) { _, _ in "with" },
            SpokenRule(#"\b(Dr|Mr|Mrs|Ms|Prof)\.(?=\s+[A-Z])"#,
                       words: ["Dr": "Doctor", "Mr": "Mister", "Mrs": "Missus", "Ms": "Miz", "Prof": "Professor"]),
            SpokenRule(#"\bNo\.(?=\s*\d)"#) { _, _ in "number" },
        ]
    }()

    /// Word markers from a voice that reports each sentence's word starts (Piper) rather than
    /// positions in the text: the text's words (runs of non-space, UTF-16 locations) are split into
    /// sentences at . ! ? and paired with the voice's sentences. Where a sentence's word counts
    /// differ ("3:30" may be two spoken words), its words take the voice's starts in proportion;
    /// where the sentence counts differ, the whole reply does.

    static func sentenceMarkers(_ text: String, sentences: [[Double]], parts: Bool = false) -> [(location: Int, seconds: Double)] {
        // With `parts` (the Qwen voice), the helper splits the text into parts its own way
        // (voice_mlx.py split_parts) and each part carries one start per word: the words are
        // taken in order, as many for each part as it has starts. Only the parts made so far are
        // known; the words after them wait. Nothing about the split is copied here.
        let ns = text as NSString
        let regex = try! NSRegularExpression(pattern: #"\S+"#)
        if parts {
            let locations = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range.location)
            var out: [(location: Int, seconds: Double)] = []
            var k = 0
            for starts in sentences {
                guard k + starts.count <= locations.count else { break }
                out += zip(locations[k..<(k + starts.count)], starts).map { ($0, $1) }
                k += starts.count
            }
            if k > 0 || sentences.allSatisfy(\.isEmpty) { return out }
        }
        var groups: [[Int]] = [[]]
        var previousEnd = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if parts, ns.substring(with: NSRange(location: previousEnd, length: m.range.location - previousEnd)).contains("\n") {
                groups.append([])
            }
            previousEnd = m.range.location + m.range.length
            let raw = ns.substring(with: m.range)
            let word = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"')]}”’*_"))
            groups[groups.count - 1].append(m.range.location)
            let ends = word.hasSuffix(".") || word.hasSuffix("!") || word.hasSuffix("?")
            if ends { groups.append([]) }
        }
        groups.removeAll { $0.isEmpty }
        let spoken = sentences.filter { !$0.isEmpty }
        func pair(_ locations: [Int], _ starts: [Double]) -> [(location: Int, seconds: Double)] {
            guard !locations.isEmpty, !starts.isEmpty else { return [] }
            return locations.enumerated().map { i, location in
                let k = locations.count == starts.count ? i : min(starts.count - 1, i * starts.count / locations.count)
                return (location, starts[k])
            }
        }
        if groups.count == spoken.count {
            return zip(groups, spoken).flatMap { pair($0, $1) }
        }
        return pair(groups.flatMap { $0 }, spoken.flatMap { $0 })
    }

    /// Each word's start in the audio, from a speech engine's word markers (UTF-16 location in
    /// `s.text`, seconds). Matched by where they sit in the text, not by count: an engine may split
    /// "3:30" into several words or say "…" as nothing. Nil for a word with no marker.
    static func wordOnsets(_ s: Script, markers: [(location: Int, seconds: Double)]) -> [Double?] {
        let chars = Array(s.text)
        var utf16: [Int] = []
        utf16.reserveCapacity(chars.count + 1)
        var offset = 0
        for ch in chars { utf16.append(offset); offset += ch.utf16.count }
        utf16.append(offset)
        var start = 0
        return s.words.map { w in
            var first = start
            while first < w.end && chars[first].isWhitespace { first += 1 }
            start = w.end
            let lo = utf16[min(first, chars.count)], hi = utf16[min(w.end, chars.count)]
            return markers.first { $0.location >= lo && $0.location < max(hi, lo + 1) }?.seconds
        }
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
    /// The whole line (and its glow): whole until its last words start fading, gone with them.
    static func opacity(_ s: Script, at elapsed: Double) -> Double {
        let lastStart = s.duration + hold + fadeSpread
        if elapsed < lastStart { return 1 }
        return max(0, 1 - (elapsed - lastStart) / wordFade)
    }

    /// Whether the words have started fading.
    static func fading(_ s: Script, at elapsed: Double) -> Bool { elapsed > s.duration + hold }

    /// A word's opacity while the line fades: the words fade in reading order, oldest first.
    /// `position` is where the word starts among the words still on view (0 the first, 1 the last;
    /// words already slid out of view count as 0).
    static func wordOpacity(_ s: Script, position: Double, at elapsed: Double) -> Double {
        let start = s.duration + hold + fadeSpread * min(1, max(0, position))
        guard elapsed > start else { return 1 }
        let x = min(1, (elapsed - start) / wordFade)
        return 1 - x * x * (3 - 2 * x)
    }

    /// The Overseer's flash `elapsed` seconds in: a quick rise and a ~0.12 s fall on every word.
    static func talk(_ s: Script, at elapsed: Double) -> Double {
        talk(beats(s), duration: s.duration, at: elapsed)
    }

    /// One flash per syllable: a quick rise and a short fall, so syllables a fifth of a second
    /// apart stay separate flashes.
    static func talk(_ beats: [Beat], duration: Double, at elapsed: Double) -> Double {
        guard elapsed >= 0, elapsed <= duration + 0.5 else { return 0 }
        var level = 0.0
        for b in beats where b.at <= elapsed && elapsed - b.at < 0.45 {
            let x = elapsed - b.at
            level += b.weight * exp(-x * 13) * (1 - exp(-x * 60)) * 1.25
        }
        return min(1, level)
    }

    /// A syllable's flash: when it's said (on the typed line's clock) and how strong.
    struct Beat: Sendable, Equatable {
        let at: Double
        let weight: Double
    }

    /// Every syllable of the line, placed where its letters are typed (the typing follows the
    /// voice, so the flashes do too). A word's first syllable is a little stronger.
    static func beats(_ s: Script) -> [Beat] {
        let chars = Array(s.text)
        var beats: [Beat] = []
        var start = 0
        for w in s.words {
            let end = min(w.end, chars.count)
            while start < end, chars[start] == " " || chars[start] == "\n" { start += 1 }
            guard start < end else { continue }
            let starts = syllableStarts(Array(chars[start..<end]))
            for (k, i) in starts.enumerated() {
                let at = k == 0 ? w.onset : s.letters[min(start + i, s.letters.count - 1)]
                beats.append(Beat(at: max(w.onset, at), weight: k == 0 ? 0.62 : 0.48))
            }
            start = end
        }
        return beats
    }

    /// Where a word's syllables start (offsets into it): one per vowel group, a silent final "e"
    /// (and "-ed" after anything but t or d) left out; one per digit, and per letter in a short
    /// all-caps abbreviation ("CICS" is said letter by letter). Always at least one.
    static func syllableStarts(_ word: [Character]) -> [Int] {
        let letters = word.filter(\.isLetter)
        if (2...5).contains(letters.count), letters.allSatisfy(\.isUppercase),
           word.allSatisfy({ $0.isLetter || $0.isNumber || "-.'’".contains($0) }) {
            return word.indices.filter { word[$0].isLetter || word[$0].isNumber }
        }
        let low = word.map { Character($0.lowercased()) }
        var starts: [Int] = []
        var inVowel = false
        for (i, c) in low.enumerated() {
            if c.isNumber { starts.append(i); inVowel = false; continue }
            guard c.isLetter else { inVowel = false; continue }
            let vowel = "aeiouy".contains(c)
            if vowel && !inVowel { starts.append(i) }
            inVowel = vowel
        }
        // Silent endings: "make", "loved" (but "table", "wanted", "the").
        let tail = low.lastIndex(where: \.isLetter)
        if starts.count > 1, let e = tail, let last = starts.last {
            if last == e, low[e] == "e", e >= 2, !(low[e - 1] == "l" && !"aeiouy".contains(low[e - 2])) {
                starts.removeLast()
            } else if last == e - 1, low[e - 1] == "e", low[e] == "d", e >= 2, !"td".contains(low[e - 2]) {
                starts.removeLast()
            }
        }
        if starts.isEmpty { starts = [word.firstIndex(where: { $0.isLetter || $0.isNumber }) ?? 0] }
        return starts
    }
}

/// What the Overseer is saying now, for the Starchart (the reply line and the Overseer's flashes).
@MainActor @Observable
final class OverseerSpeech {
    static let shared = OverseerSpeech()

    private(set) var script: OverseerSpeechTiming.Script? {
        didSet { beats = script.map(OverseerSpeechTiming.beats) ?? [] }
    }
    /// The script's syllables, worked out once per line (the sky asks for the flash every frame).
    @ObservationIgnored private var beats: [OverseerSpeechTiming.Beat] = []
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
        say(script: OverseerSpeechTiming.script(markdown), now: now)
    }

    /// Say a prepared script (OverseerVoice passes one retimed to its audio).
    func say(script s: OverseerSpeechTiming.Script, now: Date = Date()) {
        guard !s.words.isEmpty else { return }
        still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        script = s
        startedAt = now.timeIntervalSinceReferenceDate
        // Said while held: it starts when the hold lifts.
        if held { heldAt = startedAt }
    }

    /// A reply spoken as it's made: the same line, retimed as each sentence arrives. Its clock
    /// keeps running (no restart), so what's typed stays typed.
    func retime(script s: OverseerSpeechTiming.Script) {
        guard script?.text == s.text else { return }
        script = s
    }

    /// A new message from the user: the last reply's line goes.
    func clear() { script = nil }

    /// He was told to stop: everything left is typed at once, and the line then holds and fades as
    /// usual from now.
    func finishNow(now: Date = Date()) {
        guard let s = script else { return }
        let e = max(0, at(now.timeIntervalSinceReferenceDate))
        script = OverseerSpeechTiming.Script(
            text: s.text,
            words: s.words.map { .init(end: $0.end, onset: min($0.onset, e), weight: $0.weight) },
            letters: s.letters.map { min($0, e) },
            duration: min(s.duration, e))
    }

    func elapsed(at t: TimeInterval) -> Double { at(t) }

    /// For NightSkyModel's tick: 0…1, the Overseer's talking flash now.
    func talkLevel(at t: TimeInterval) -> Double {
        guard let script, !still else { return 0 }
        return held ? 0 : OverseerSpeechTiming.talk(beats, duration: script.duration, at: at(t))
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

/// The Starchart's keys that reach past the sky: "/" puts you in the Ask the Overseer box, and Esc
/// closes whatever panel is open (the box's own, or Quick Notes and Insights) before the sky's own
/// Esc. The views that own the panels register how to close them.
@MainActor @Observable
final class OverseerKeys {
    static let shared = OverseerKeys()
    /// Bumped by "/": the box opens and its field takes the keyboard.
    var focusRequest = 0
    /// Bumped by a click on the reply line: the conversation opens, at its latest message.
    var conversationRequest = 0
    /// Each closes its panel and says whether one was open.
    @ObservationIgnored var closers: [String: () -> Bool] = [:]

    /// Esc: the first open panel closes. False when none was open.
    func closePanel() -> Bool {
        for key in closers.keys.sorted() where closers[key]?() == true { return true }
        return false
    }
}

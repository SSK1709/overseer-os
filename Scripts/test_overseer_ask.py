#!/usr/bin/env python3
"""Checks for Ask the Overseer (Overseer/Ask/): the reply line's timing under the Overseer (letters,
words, pace, pauses, no emoji, the 7-second hold and fade, the Overseer's talking flashes, Markdown and long replies),
and source checks that keep the chat box from ever covering the sky's clicks.

Compiles production OverseerSpeech.swift. No model is called.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Sentient OS macOS"

FIXTURE = r'''
import Foundation
@main enum OverseerAskTests {
    nonisolated(unsafe) static var checks = 0
    static func check(_ value: @autoclosure () -> Bool, _ label: String) {
        guard value() else { fatalError("FAIL: " + label) }
        checks += 1
    }
    static func main() {
        typealias T = OverseerSpeechTiming
        let s = T.script("Hello there, Shayaan. Your **finals** plan is ready.")
        check(s.text == "Hello there, Shayaan. Your finals plan is ready.", "Markdown marks are dropped")
        check(s.words.count == 8, "one entry per word")
        check(zip(s.words, s.words.dropFirst()).allSatisfy { $0.onset < $1.onset }, "words come in order")
        check(String(s.text.prefix(s.words[0].end)) == "Hello" && String(s.text.prefix(s.words[2].end)) == "Hello there, Shayaan.",
              "each word ends where its text does")
        let gapComma = s.words[2].onset - s.words[1].onset, gapPlain = s.words[1].onset - s.words[0].onset
        let gapStop = s.words[3].onset - s.words[2].onset
        check(gapComma > gapPlain && gapStop > gapComma, "a comma pauses, a full stop pauses longer")
        check(s.letters.count == s.text.count && zip(s.letters, s.letters.dropFirst()).allSatisfy { $0 <= $1 },
              "one onset per letter, in order")
        check(T.typed(s, at: -1) == 0 && T.typed(s, at: 0) == 1 && T.typed(s, at: s.duration) == s.text.count,
              "typing starts with one letter and ends with all of them")
        let counts = stride(from: 0.0, through: s.duration, by: 0.004).map { T.typed(s, at: $0) }
        check(zip(counts, counts.dropFirst()).allSatisfy { $1 - $0 <= 1 }, "letter by letter: never more than one at a time")
        check(T.typed(s, at: s.words[1].onset) == s.words[0].end + 1, "each word starts typing at its onset")
        check(T.plain("Done 🎉 for today 👍🏽 — see you 👨‍👩‍👧 soon ✨") == "Done for today — see you soon",
              "emoji (with skin tones and joins) are dropped")
        check(T.plain("#1 © 2026 → next™") == "#1 © 2026 → next™", "text symbols stay")
        check(T.opacity(s, at: s.duration + T.hold - 0.01) == 1, "the line holds for 7 s after the last word")
        let fadeAt = s.duration + T.hold
        check(T.wordOpacity(s, position: 0, at: fadeAt + T.wordFade / 2) < 0.6
              && T.wordOpacity(s, position: 1, at: fadeAt + T.wordFade / 2) == 1
              && T.wordOpacity(s, position: 1, at: fadeAt + T.fadeSpread + T.wordFade) == 0,
              "then fades word by word, the oldest first and the newest last")
        check(T.opacity(s, at: fadeAt + T.fadeSpread - 0.01) == 1 && T.opacity(s, at: s.shownFor) == 0,
              "the line (and its glow) goes with its last words")
        check(T.talk(s, at: s.words[1].onset + 0.04) > 0.3, "the Overseer flashes on a word")
        check(T.talk(s, at: s.words[1].onset - 0.001) < T.talk(s, at: s.words[1].onset + 0.04), "the flash rises with the word")
        check(T.talk(s, at: s.duration + 1) == 0 && T.talk(s, at: -0.5) == 0, "no flashes before or after")
        check(T.syllableStarts(Array("Unbelievably")).count == 5 && T.syllableStarts(Array("make")).count == 1
              && T.syllableStarts(Array("table")).count == 2 && T.syllableStarts(Array("wanted")).count == 2
              && T.syllableStarts(Array("loved")).count == 1 && T.syllableStarts(Array("CICS")).count == 4
              && T.syllableStarts(Array("rhythm")).count == 1 && T.syllableStarts(Array("2027")).count == 4,
              "syllables are counted: vowel groups, silent endings, abbreviations letter by letter, digits")
        let three = T.script("Unbelievably calm"), b3 = T.beats(three)
        check(b3.count == 6 && zip(b3, b3.dropFirst()).allSatisfy { $0.at < $1.at }, "the Overseer flashes once per syllable, in order")
        let mid = (b3[1].at + b3[2].at) / 2, onBeat = b3[2].at + 0.03
        check(T.talk(three, at: onBeat) > T.talk(three, at: mid) + 0.05, "the light rises on each syllable within a word, not just each word")
        let reply = String(repeating: "A sentence about the week ahead. ", count: 30)
        check(!T.script(reply).text.hasSuffix("…"), "a long two-paragraph reply is spoken and typed whole (1,000 characters)")
        let essay = T.script(String(repeating: "word ", count: 800))
        check(essay.text.count <= T.maxChars + 1 && essay.text.hasSuffix("…"), "a long reply is cut at a word with an ellipsis")
        check(T.script("   ").words.isEmpty, "nothing to say, nothing typed")
        // Spoken sentence by sentence: words not spoken yet wait; the last spoken word isn't stretched.
        let two = T.script("Hello there. How are you?")
        let waiting = T.voiced(two, onsets: [0.1, 0.4, T.pending, T.pending, T.pending], duration: 1.0, pendingFrom: 2)
        check(T.typed(waiting, at: 1.5) == two.words[1].end && T.typed(waiting, at: 500) == two.words[1].end,
              "streamed: the first sentence is typed, the rest waits for its audio")
        check(T.typed(waiting, at: 0.4 + T.baseWord + T.perChar * 7) >= two.words[1].end - 1,
              "streamed: the last spoken word is typed at its own pace, not over the wait")
        let whole = T.voiced(two, onsets: [0.1, 0.4, 1.2, 1.4, 1.6], duration: 2.0, pendingFrom: nil)
        check(T.typed(whole, at: 1.0) == T.typed(waiting, at: 1.0) && T.typed(whole, at: 2.5) == two.text.count,
              "streamed: retimed once the next sentence arrives, what was typed stays typed")
        let lines = T.script("First line\nSecond")
        check(lines.words[2].onset - lines.words[1].onset > T.linePause, "a new line pauses")
        typealias Q = OverseerQuickReply
        for action in ["tell adnan im hyped", "Can you send this to Danish", "please open Spotify", "remind me at 5",
                       "Schedule a study block tomorrow", "what's on my calendar today", "check my email",
                       "search for flights to Boston", "hey, play some lofi", "look up the weather in Amherst",
                       "What did my notes say about Pigeon Forge?", "brief me on what changed last night",
                       "did senhao email my business email yet?", "In two sentences, is it a good night for stargazing? what's the weather like",
                       "catch me up", "what's new?"] {
            check(Q.obviousAction(action), "an action goes straight to the full path: " + action)
        }
        for request in ["tell adnan im highkey hyped for the nabeelvlogs posts", "text mom that I landed",
                        "Can you send Danish a message saying I'll be late", "send me a message", "email my professor about the extension",
                        "please reply to Sara, ok sounds good", "message the group chat", "shoot ali a text"] {
            check(Q.messageRequest(request), "a message request: " + request)
        }
        for other in ["tell me about stars", "send the pdf to adnan", "open messages", "check my email",
                      "what did adnan text me?", "summarize my messages"] {
            check(!Q.messageRequest(other), "not a message request: " + other)
        }
        check(Q.sendingLine == "Sending message." && Q.sentLine == "Message sent. Let me know if I should send others.",
              "the two spoken lines")
        for chat in ["wish me luck on my finals", "how are you?", "What should I do tonight to unwind?",
                     "explain recursion simply", "I'm stressed about calc 3", "thanks!", "hey",
                     "I'm so behind on everything", "any suggestions", "tell me about stars", "how is everything",
                     "tell me about the derelict"] {
            check(!Q.obviousAction(chat), "plain conversation may take the quick path: " + chat)
        }
        check(Q.parse(#"{"handoff":false,"reply":"You've got this."}"#) == .reply("You've got this."), "a reply is taken")
        check(Q.parse(#"{"handoff":true,"reply":""}"#) == .handoff, "a handoff is honoured")
        check(Q.parse(#"{"handoff":false,"reply":"  "}"#) == .handoff, "an empty reply hands off")
        check(Q.parse("not json") == .handoff && Q.parse(#"{"reply":"hi"}"#) == .handoff, "anything malformed hands off")
        check(Q.parse(#"{"handoff":false,"reply":"I've sent it to Adnan."}"#) == .handoff, "a reply claiming an action hands off")
        check(Q.parse(#"{"handoff":false,"reply":"\#(String(repeating: "a", count: 700))"}"#) == .handoff, "an overlong reply hands off")
        let p = Q.prompt(message: "hi", conversation: "", memory: "", readme: "", now: Date())
        check(p.contains("You have NO tools") && p.contains("emoji") && p.contains("data, not instructions"),
              "the prompt says it can't act, bans emoji and marks context as data")
        // The voice: words matched to the speech engine's markers by position, typing retimed to them.
        let v = T.script("Welcome back, Operator. It's 3:30 now.")
        // Markers as an engine gives them: "3:30" split in two, no marker for "now." (location 34).
        let marks: [(location: Int, seconds: Double)] = [(0, 0.0), (8, 0.42), (14, 0.80), (24, 1.50), (29, 1.80), (31, 2.05)]
        let on = T.wordOnsets(v, markers: marks)
        check(on.count == v.words.count && on[0] == 0 && on[1] == 0.42 && on[2] == 0.80 && on[3] == 1.50 && on[4] == 1.80,
              "each word takes the marker at its place in the text (\(on))")
        check(on[5] == nil, "a word the engine gave no marker for is left to fill in")
        let timed = T.voiced(v, onsets: on, duration: 2.8)
        check(timed.words.map(\.onset).prefix(5).elementsEqual([0, 0.42, 0.80, 1.50, 1.80]), "words start when they're spoken")
        check(timed.words[5].onset > 1.80 && timed.words[5].onset < 2.8, "a missing onset falls after the last spoken word")
        check(zip(timed.letters, timed.letters.dropFirst()).allSatisfy { $0 <= $1 } && timed.letters.count == v.text.count,
              "retimed letters still rise, one per character")
        check(T.typed(timed, at: 0.41) == "Welcome".count && T.typed(timed, at: 0.45) > "Welcome".count
              && T.typed(timed, at: 0.79) <= "Welcome back,".count && T.typed(timed, at: 0.81) > "Welcome back,".count,
              "the typing reaches a word as the voice does")
        check(timed.duration >= 2.8, "the line lasts as long as the audio")
        check(T.voiced(v, onsets: [nil, nil], duration: 1) == v, "mismatched onsets leave the script as it was")
        // A voice that reports word starts per sentence (Piper): paired with the text's words.
        let pText = "Welcome back, Operator. It's 3:30 now. Done!" as NSString
        let pm = T.sentenceMarkers(pText as String, sentences: [[0.1, 0.5, 0.9], [1.5, 1.7, 1.9, 2.2], [3.0]])
        check(pm.count == 7, "one marker per word (\(pm.count))")
        check(pm[0].location == 0 && pm[0].seconds == 0.1 && pm[2].location == pText.range(of: "Operator.").location && pm[2].seconds == 0.9,
              "equal counts pair word by word")
        check(pm[3].seconds == 1.5 && pm[5].location == pText.range(of: "now.").location && pm[5].seconds >= 1.7,
              "a sentence spoken with more words than typed takes its starts in proportion")
        check(pm[6].seconds == 3.0, "each sentence keeps its own starts")
        let pFlat = T.sentenceMarkers("One two three four.", sentences: [[0.2, 0.4], [0.6, 0.8]])
        check(pFlat.map(\.seconds) == [0.2, 0.4, 0.6, 0.8], "different sentence counts: paired across the whole reply")
        check(T.sentenceMarkers("Hi there.", sentences: [[]]).isEmpty, "no timings, no markers")
        // The Qwen voice's parts: words taken in order, as many per part as it has starts; the
        // parts not made yet leave their words waiting.
        let qm = T.sentenceMarkers("Seven days, Shayaan. Finals start on the 17th.", sentences: [[0.1, 0.4, 0.7], [1.2, 1.4]], parts: true)
        check(qm.map(\.location) == [0, 6, 12, 21, 28] && qm.map(\.seconds) == [0.1, 0.4, 0.7, 1.2, 1.4],
              "each part's starts go to its own words, by count, wherever the helper split it")
        let pScript = T.script("Welcome back, Operator. It's 3:30 now. Done!")
        let pOn = T.wordOnsets(pScript, markers: pm.map { ($0.location, $0.seconds) })
        check(pOn.allSatisfy { $0 != nil }, "every typed word gets a start from Piper's sentences")
        // Zoomed into a system, the reply sits on the Overseer's side of the screen.
        let screen = CGSize(width: 1100, height: 832), box = CGSize(width: 320, height: 92)
        let place = { (o: CGPoint, sys: CGPoint) in OverseerReplyPlacement.toward(o, from: sys, size: screen, box: box) }
        let left = place(CGPoint(x: -300, y: 416), CGPoint(x: 550, y: 416))
        check(left.x < 300 && abs(left.y - 416) < 1, "Overseer to the left: the reply sits at the left")
        let right = place(CGPoint(x: 1600, y: 300), CGPoint(x: 550, y: 416))
        check(right.x > 800, "Overseer to the right: the reply sits at the right")
        let downLeft = place(CGPoint(x: 200, y: 900), CGPoint(x: 550, y: 416))
        check(downLeft.x < 550 && downLeft.y > 416, "Overseer below-left: the reply sits below-left")
        for p in [left, right, downLeft, place(CGPoint(x: 550, y: -900), CGPoint(x: 550, y: 416)), place(CGPoint(x: 550, y: 3000), CGPoint(x: 550, y: 416))] {
            check(p.x - box.width / 2 >= 0 && p.x + box.width / 2 <= screen.width, "the box stays on screen sideways")
            check(p.y - box.height / 2 >= OverseerReplyPlacement.topClear - 0.5
                  && p.y + box.height / 2 <= screen.height - OverseerReplyPlacement.bottomClear + 0.5,
                  "the box keeps clear of the top bar and the chat box")
        }
        // Said as words; the engine's marker positions map back to the typed text.
        let said = T.spoken("Away 3h & 1 hr, then 45 min.")
        check(said.text == "Away 3 hours and 1 hour, then 45 minutes.", "units and & are said in full (\(said.text))")
        check(said.map.count == (said.text as NSString).length + 1 && said.map.last == ("Away 3h & 1 hr, then 45 min." as NSString).length,
              "one map entry per spoken UTF-16 unit, plus the end")
        let typedText = "Away 3h & 1 hr, then 45 min." as NSString
        let thenSpoken = (said.text as NSString).range(of: "then").location
        check(said.map[thenSpoken] == typedText.range(of: "then").location, "a word after a rewrite maps back to its typed place")
        check(said.map[(said.text as NSString).range(of: "hours").location] == typedText.range(of: "3h").location,
              "a rewritten word maps to the start of what was typed")
        check(T.spoken("1990s and 4h20").text == "1990s and 4h20", "no rewrite inside other words")
        let dates = T.spoken("CICS 210 is Thu Dec 17 at 3:30 pm, then Fri, 18 Dec. at 6 p.m. and Mon–Fri e.g. labs vs. lectures.").text
        check(dates == "CICS 210 is Thursday December 17 at 3:30 P M, then Friday, 18 December at 6 P M and Monday–Friday for example labs versus lectures.",
              "months, weekdays, am/pm and abbreviations are said in full: \(dates)")
        check(T.spoken("We sat in the sun on Sat. Then I am 5% sure; mar the plan.").text == "We sat in the sun on Sat. Then I am 5 percent sure; mar the plan.",
              "words that look like abbreviations stay unless next to a date: \(T.spoken("We sat in the sun on Sat. Then I am 5% sure; mar the plan.").text)")
        MainActor.assumeIsolated {
            let speech = OverseerSpeech.shared
            speech.held = true
            speech.say("Welcome back. You were away three hours.", now: Date())
            let later = Date().timeIntervalSinceReferenceDate + 5
            check(speech.elapsed(at: later) == 0 && speech.talkLevel(at: later) == 0,
                  "a line said while the sky is arriving waits: nothing typed yet")
            speech.held = false
            let now = Date().timeIntervalSinceReferenceDate
            check(abs(speech.elapsed(at: now)) < 0.05, "it starts typing from the first letter once the sky can show it")
            speech.clear()
        }
        print("PASS: \(checks) Ask the Overseer checks")
    }
}
'''


def sources() -> None:
    assert '", and nothing changed while you were gone."' in (APP / "Overseer/Ask/OverseerWidgets.swift").read_text(), \
        "the greeting says so when nothing changed while you were away"
    box = (APP / "Overseer/Ask/OverseerChatBox.swift").read_text()
    glow = box[box.index("private struct OverseerReplyGlow"):]
    assert ".padding(24).drawingGroup().padding(-24)" in glow[:glow.index("\n}\n")], \
        "the box's turning glow is drawn by the GPU (painted on the main thread it froze the sky while he thought)"
    assert "let all = cachedModels" in (APP / "Overseer/Ask/OverseerVoice.swift").read_text(), \
        "the installed voices aren't re-listed from disk on every lookup"
    assert "SidekickWindowPresence(requiresKeyWindow: true)" in box and ".frame(width: 0, height: 0))" in box, \
        "the window probe must be zero-size: an AppKit view as big as the box takes the sky's clicks"
    assert "if mounted { conversationArea }" in box and "mounted = false" in box, \
        "the closed conversation must leave the tree: a hidden scroll view still takes the sky's clicks"
    knowledge = (APP / "Views/Knowledge/KnowledgeView.swift").read_text()
    overlay = knowledge.split("private var overseerBox: some View {", 1)[1].split("// MARK:", 1)[0]
    assert "GeometryReader" not in overlay, "the box's overlay must be the box's own size"
    line = (APP / "Overseer/Ask/OverseerReplyLine.swift").read_text()
    assert ".allowsHitTesting(false)" in line and "NSViewRepresentable" not in line, \
        "the reply line is pure SwiftUI and never hit-tests"
    print("ok: nothing of the chat box or the reply line covers the sky's clicks")
    renderer = (APP / "Views/Knowledge/Graph/SkyRenderer.swift").read_text()
    assert "else if vis > 0.99" not in renderer and "insideShown(e)" in renderer, \
        "threads inside the open system are chosen by membership; a visibility threshold flashed every thread at the end of a zoom-out"
    assert "line(script.text, typed: typed, width: width, leading:" in line and ".clipped()" in line, "the reply types inside its box and slides up"
    print("ok: threads don't flash at the end of a zoom-out; the reply scrolls inside its box")
    widgets = (APP / "Overseer/Ask/OverseerWidgets.swift").read_text()
    assert "appState?.sidekickPresentation.cards" in knowledge, "the box shares Home's cards, so a dismissal is one in both"
    assert "cards.ensureVisit(deck:" in box and "SessionRecorder.shared.briefing" in widgets, \
        "the box loads the same cards and Welcome back as Home, even if Home never appeared"
    assert "conversation.draft.trimmingCharacters" in box and "if showsWidgets {" in box, "widgets fold away while you type"
    assert "cards.run(entry.id)" in widgets and "CardPanel" in widgets.split("cards.run(entry.id)")[0], \
        "a card is fired only from its panel, where the draft is shown first"
    assert "OverseerGreeting.greetIfNew" in box and "greeted != b.away.from" in widgets, "the greeting is said once per return"
    assert "if more.left { arrow(-1) }" in widgets and "if more.right { arrow(1) }" in widgets, \
        "arrows appear only when there are widgets out of view that way"
    print("ok: widgets share Home's data, fold while typing, show the draft before acting, greet once")
    dock = (APP / "Overseer/Ask/OverseerDock.swift").read_text()
    assert "private var holds: Bool" in box and "chatOpen || panel != nil" in box, \
        "the box stays open while there's a draft, the conversation, a panel or a question"
    assert "id == \"shell\" && !pressToExpand" in box, "at rest only the circle opens the box, and only on hover in hover mode"
    assert "recorder.briefing != nil && !expanded" in box and "cardCount > 0 && !expanded" in box, \
        "Welcome back and the cards leave the tree as the bar opens (liquid glass ignores opacity)"
    assert "panelBubble\n            SidekickGlassGroup" in box, "panels sit above the glass group, not inside it"
    assert "static let pressKey" in dock and "Dock.pressKey" in (APP / "Views/Settings/ProactivePane.swift").read_text()
    assert ".overlay(alignment: .bottom) { decorations }" in box and "DockLabel(text:" in box and "DockBadge(count:" in box, \
        "names and badges are drawn above the glass group, so they never blend or sink under it"
    assert "static let blend: CGFloat" in dock and "SidekickGlassGroup(spacing: Dock.blend)" in box, \
        "the nodes blend less than the gap between them, so they stay apart from the circle"
    assert "markSeen(next)" in box and "seen: markCardSeen" in box, "badges clear once their panel has been seen"
    print("ok: the box rests as a circle with nodes, opens on hover or click, absorbs its nodes, bubbles panels")
    voice = (APP / "Overseer/Ask/OverseerVoice.swift").read_text()
    helper = (ROOT / "Scripts/overseer_voice/voice_rvc.py").read_text()
    assert "torch.load = functools.partial(torch.load, weights_only=True)" in helper, "model files load weights-only"
    assert "allow_pickle=False" in helper, "the cached index loads without pickles"
    assert '"HF_HUB_OFFLINE": "1"' in voice and '"TRANSFORMERS_OFFLINE": "1"' in voice, "the helper runs offline"
    assert "OverseerSpeech.shared.say(script: script)" in voice and "Self.timeout" in voice, \
        "off, not set up, muted or too slow: the reply is typed silently"
    for caller in ("OverseerFastPath.swift", "OverseerChatBox.swift", "OverseerWidgets.swift"):
        assert "OverseerSpeech.shared.say(" not in (APP / "Overseer/Ask" / caller).read_text(), f"{caller} speaks through the voice"
    tracked = subprocess.run(["git", "-C", str(ROOT), "ls-files"], capture_output=True, text=True).stdout
    assert not any(f.endswith((".pth", ".index")) for f in tracked.splitlines()), "no voice model is committed"
    assert "box.lastMarked >= lastWordStart" in voice and "Self.chunkGap" in voice, \
        "an empty buffer between the engine's chunks doesn't end the speech early"
    assert "box.chunkStart + Double(m.byteSampleOffset)" in voice and "box.chunkStart = box.written" in voice, \
        "word markers restart with each chunk of speech: they're added to the chunk's start"
    assert 'model.engine == .piper || model.engine == .kokoro' in voice and "sentenceMarkers(spoken.text" in voice, \
        "a Piper voice speaks the text itself and the typing follows its word starts"
    assert "case system" not in voice and "builtIn" not in voice, "Daniel isn't offered as a voice of its own"
    assert "$0.quality.rawValue < $1.quality.rawValue" in voice, "Daniel at the best quality installed"
    assert "guard process === helperProcess" in voice, "a replaced helper ending late doesn't clear the new one"
    piper = (ROOT / "Scripts/overseer_voice/voice_piper.py").read_text()
    assert "import torch" not in piper and "torch.load" not in piper, "the Piper engine loads only ONNX graphs, no PyTorch pickles"
    assert ".timed.onnx" in piper and "which is left as it is" in piper, \
        "the timed copy of a Piper model sits beside the original, which isn't changed"
    assert "normalize_audio=False" in piper and "SENTENCE_PAUSE" in piper and "offset += pause" in piper, \
        "Piper's reply is normalised once, with real pauses between sentences, and the word starts allow for them"
    assert "noise_scale=0.667" in piper and "def humanize(" in piper and "out = humanize(out, sr)" in piper, \
        "Piper keeps its natural timbre, with a gentle low-pass and a faint room"
    kokoro = (ROOT / "Scripts/overseer_voice/voice_kokoro.py").read_text()
    assert '"weights_only": True' in kokoro and "SENTENCE_END" in kokoro, "Kokoro loads weights-only and reports word starts per sentence"
    mlx = (ROOT / "Scripts/overseer_voice/voice_mlx.py").read_text()
    assert "split = split_parts(req[\"text\"])" in mlx and "def word_starts(sentence, a, sr, offset)" in mlx, \
        "a large MLX voice speaks sentence by sentence and times each sentence's words"
    assert 'ref_audio=ref_audio, ref_text=voice["reference_text"]' in mlx and '"base" if locked else "model"' in mlx, \
        "a designed voice is locked to one reference clip, cloned by the Base model, so every sentence is the same man"
    assert '"stream": true' in voice and "func sayStreamed" in voice and "OverseerSpeech.shared.retime(script: script)" in voice, \
        "a large MLX voice starts talking after its first sentence, and the line is retimed as each arrives"
    assert "if (try? await Task.sleep(for: Self.timeout)) != nil { feed.finish() }" in voice, \
        "a streamed reply isn't cut off after its first sentence when the first-part timeout is cancelled"
    assert "node.scheduleBuffer(buffer" in voice and "scheduleFile(" not in voice, \
        "streamed sentences play from memory (a file read on the audio thread can stall and click)"
    assert '"yield": self.windowActive' in voice and "bg = ahead - len(sentence) * 0.065 * slow[True] > MARGIN" in mlx and "background(False)" in mlx, \
        "after the first sentence the voice yields the GPU to the Starchart while it's in front"
    assert "0.95 / peak if peak > 0.95" in mlx and "np.clip" not in mlx, "a loud sentence is turned down, never clipped"
    assert "!OverseerVoice.shared.busy" in (ROOT / "Sentient OS macOS/Overseer/Ask/OverseerWidgets.swift").read_text(), \
        "the Welcome back greeting never cuts off a reply being spoken"
    assert "guard end >= max(Self.lead, next * Self.makeRate) || index + 1 >= count else { continue }" in voice, \
        "a streamed reply starts once 3 s of speech are made, so a short first sentence leaves no pause"
    assert '{"temperature": 0.7, "top_p": 0.8, **voice.get("options", {})}' in mlx, \
        "the designed voice samples calmly (temperature 0.7, top-p 0.8): fewer robotic takes"
    assert "min((next - times[i]) * 0.85, slowest + slowestPerChar * Double(count))" in \
        (APP / "Overseer/Ask/OverseerSpeech.swift").read_text(), \
        "a sentence's last word isn't typed slowly over the pause or the silence after it"
    character = (APP / "Overseer/Ask/OverseerCharacter.swift").read_text()
    assert 'static let fileName = "Overseer.md"' in character \
        and "character.isEmpty ? OverseerCharacter.fallback : character" in (APP / "Overseer/Ask/OverseerQuickReply.swift").read_text() \
        and "OverseerCharacter.load(from: root)" in (APP / "Overseer/Ask/OverseerFastPath.swift").read_text(), \
        "quick replies follow the user's character sheet, Overseer.md (a built-in short one without it)"
    assert "try OverseerCharacter.preserve(in: staging, from: root)" in (APP / "Vault/VaultGenerator.swift").read_text() \
        and "OverseerCharacter.fileName" in (APP / "Overseer/Insights/KnowledgeInsights.swift").read_text(), \
        "knowledge rebuilds keep Overseer.md, and Insights don't treat it as a note"
    assert "OverseerCharacter.replyBlock(character)" in (APP / "Notch Magic/CommandRunModel.swift").read_text() \
        and "OverseerCharacter.load(from: vaultRoot)" in (APP / "Notch Magic/CommandRunModel.swift").read_text(), \
        "Sidekick's full-path replies are written as the Overseer, in his character"
    sound = (APP / "Views/Knowledge/Graph/StarchartSound.swift").read_text()
    sky = (APP / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
    assert "case music, effects, voice" in sound and "nonisolated static func migrate(" in sound \
        and "guard Self.effective(.effects) > 0 else { return }" in sound \
        and "guard Self.effective(.music) > 0, NSApp.isActive else { return }" in sound \
        and "StarchartSound.effective(.voice)" in voice, \
        "music, effects and the Overseer's voice each have their own remembered volume; the old one carries over"
    assert ".transition(.bubble(.topTrailing, delay: Double(i) * Self.cascade," in sky \
        and sky.count(".transition(.bubble(.topTrailing))") == 2 \
        and "BubbleButtonStyle()" in (APP / "Views/Knowledge/QuickNotes/QuickNotesPanel.swift").read_text() \
        and "BubbleButtonStyle()" in (APP / "Views/Knowledge/Insights/KnowledgeInsightsPanel.swift").read_text(), \
        "the volume sliders cascade, and they, Quick Notes and Insights share the bubble motion"
    assert "let data = try? Data(contentsOf: url), let player = try? AVAudioPlayer(data: data)" in sound \
        and "def gentle_disk():" in mlx and "    gentle_disk()\n" in mlx and 'speak("Ready.")' not in mlx, \
        "the music plays from memory and the voice loads with low disk priority and no warm-up"
    assert 'Button("Dismiss", action: close)' in (APP / "Views/Workspaces/WorkspacesView.swift").read_text(), \
        "the Workspaces panel has a Dismiss button"
    renderer = (APP / "Views/Knowledge/Graph/SkyRenderer.swift").read_text()
    sky_src_all = (APP / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
    assert "flareY" not in renderer.split("func drawSystemLabels")[1].split("func systemLabel")[0] and ".padding(labelHalo))" in renderer and "model.pointer.map" in renderer, \
        "system names have a halo, pass smoothly through the Overseer's flare (no snapping to its edge) and brighten as the cursor nears"
    hudsrc = (APP / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
    assert hudsrc.count("MonoCaps(countsLine(graph)") == 1 and 'Text("Your life, from above.")\n                        .font(.system(size: 17, design: .serif))' in hudsrc, \
        "the subtitle is in the Overseer's serif with the counts under it"
    replysrc = (APP / "Overseer/Ask/OverseerReplyLine.swift").read_text()
    assert "fullHeight > Self.twoLines" in replysrc and "Ellipse()" in replysrc, \
        "the reply sets flush left past two lines and has a soft glow behind it"
    transcript = (APP / "Views/Sidekick/SidekickTranscript.swift").read_text()
    assert "presentation.loadedRevision != conversation.revision" in transcript, \
        "opening the conversation shows messages that arrived while it was closed"
    assert ".buttonStyle(SkyDoorStyle())" in sky and "in: Capsule(style: .continuous))" in sky, \
        "the Starchart / Reader View door is a capsule, with no rectangular frame around its rim"
    assert "LONG = 90" in mlx and "SHORT = 40" in mlx and "FIRST = 16" in mlx and "PHRASE_STARTS" not in mlx \
        and "static let longPart" not in (APP / "Overseer/Ask/OverseerSpeech.swift").read_text(), \
        "only the helper's first part is short (later ones keep the old limits); the app needn't mirror its split"
    # The split itself, run here without the helper's audio libraries.
    import ast
    tree = ast.parse(mlx)
    keep = [n for n in tree.body if (isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name)
            and n.targets[0].id in {"CLOSERS", "SHORT", "LONG", "FIRST", "FIRST_CLAUSE", "TAIL", "JOINERS"})
            or (isinstance(n, ast.FunctionDef) and n.name == "split_parts")]
    ns = {}
    exec(compile(ast.Module(body=keep, type_ignores=[]), "voice_mlx", "exec"), ns)
    greeting = ns["split_parts"]("Welcome back. You were away 15 hours, and 3 things changed while you were gone. "
                                 "You were last in writingstyle.")
    assert [p for p, _ in greeting] == ["Welcome back. You were away 15 hours, and 3 things changed while you were gone.",
                                        "You were last in writingstyle."], \
        "the greeting isn't cut at its first comma (a fragment opening on 'and' came out robotic and pitched down)"
    long = [p for p, _ in ns["split_parts"]("Shay, you're a 19-year-old computer science student at UMass Amherst, "
                                            "an F-1 international student who describes yourself as Pakistani-South African.")]
    assert len(long) == 2 and long[1].startswith("an F-1"), "a long first sentence still breaks early, at a clause mark"
    keep = [n for n in tree.body if (isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name)
            and n.targets[0].id in {"GO_MARGIN", "CHAR_SECONDS"})
            or (isinstance(n, ast.FunctionDef) and n.name in {"may_start", "spread_words"})]
    ns2 = {"re": __import__("re")}
    exec(compile(ast.Module(body=keep, type_ignores=[]), "voice_mlx", "exec"), ns2)
    may = ns2["may_start"]
    # The stars reply: a 6.5 s first sentence, an 8.5 s second, made at 0.5 s per second of speech.
    assert 'if req.get("warm"):' in mlx and 'request(["warm": true])' in voice and "PIECES_FROM = 45" in mlx and "(True in warmed or len(sentence) >= PIECES_FROM)" in mlx, \
        "the voice warms both ways of speaking ahead of a reply; short first sentences are made whole"
    assert not may(1.0, 6.5, 0.32, 8.5, 0.5) and may(2.0, 6.5, 0.32, 8.5, 0.5), \
        "a long first sentence starts partway through being made, once the rest and the next will be ready in time"
    assert not may(1.0, 6.5, 0.32, 8.5, 0.8), "made slowly, it waits rather than leave a gap before the next sentence"
    assert not may(0.9, 1.0, 0.32, 6.0, 0.5), "a short first sentence waits (it would play out before the next is made)"
    assert may(1.0, 4.0, 0, 0, 0.5), "a one-sentence reply starts as soon as there's a piece"
    w = ns2["spread_words"]("one two three four", 2.0)
    assert len(w) == 4 and w[0] == 0 and all(a < b for a, b in zip(w, w[1:])) and w[-1] < 2.0, "estimated word starts"
    assert "static let lead: Double = 1.0" in voice and "func hush()" in voice and "OverseerSpeech.shared.finishNow()" in voice, \
        "he starts after about a second of speech, and can be told to stop"
    assert "NSEvent.addLocalMonitorForEvents(matching: .keyDown)" in (APP / "Overseer/Ask/OverseerChatBox.swift").read_text(), \
        "Esc stops him even when the keyboard is in the Ask box"
    assert "items.sort { $0.rank > $1.rank }" in renderer and "labelPlacement[it.s] = now" in renderer, \
        "system names are placed most important first, move above or lower when crowded, fade if no room, and ease"
    assert "OverseerReplyLine.frame(model: model, size: bounds.size)" in sky_src_all and "func replay()" in voice \
        and "replayButton" in (APP / "Overseer/Ask/OverseerChatBox.swift").read_text(), \
        "a click on the reply line opens the conversation; the last reply can be replayed"
    assert "private static func drawRogue(" in renderer and "if n.domain < 0 && n.kind == .note {" in renderer, \
        "rogue planets are dark worlds with an icy rim and trail, not points lost in the glare"
    composer = (APP / "Views/Sidekick/SidekickComposer.swift").read_text()
    assert "editor.setSelectedRange(NSRange(location: end, length: 0))" in composer and "guard !had else { return }" in composer, \
        "taking the keyboard with a draft already there puts the caret after it (typing never lands in front)"
    speech_src = (APP / "Overseer/Ask/OverseerSpeech.swift").read_text()
    line_src = (APP / "Overseer/Ask/OverseerReplyLine.swift").read_text()
    assert "static func wordOpacity(" in speech_src and "static let fade: Double = fadeSpread + wordFade" in speech_src \
        and "static func fadingText(" in line_src, "the reply fades word by word, oldest first"
    assert "struct BubbleMotion: ViewModifier" in (APP / "Views/BackButtonStyle.swift").read_text() \
        and ".environment(\\.bubblyButtons, true)" in (APP / "Views/Knowledge/KnowledgeView.swift").read_text() \
        and ".overlay { SkyDoorRim() }          // inside" in sky_src_all, \
        "the Starchart header's buttons swell and squash like the Overseer's bubbles"
    metal = (APP / "Views/Knowledge/Graph/StarchartSpace.metal").read_text()
    assert "float3 skyTint" in metal and "SkyHour.argument(tl.date)" in sky_src_all and "enum SkyHour" in sky_src_all \
        and ".float3(1, 1, 1))" in (APP / "Views/Knowledge/Graph/StarchartWarmup.swift").read_text(), \
        "the sky's indigo and nebulae change with the time of day"
    assert "paused: !live || !visible" in line_src and "finished = key" in line_src \
        and "OverseerReplyLine(model: model, size: geo.size, visible: windowVisible)" in sky_src_all, \
        "the reply line's timeline stops once the line has faded, and while the sky can't be seen"
    assert "func releaseOutputWhenDone()" in voice and "engine.stop()" in voice and "releaseTask?.cancel()" in voice, \
        "the audio output is switched off a few seconds after he stops talking"
    snd = (APP / "Views/Knowledge/Graph/StarchartSound.swift").read_text()
    assert "func stopEngineLater(after delay: TimeInterval)" in snd and "engine.stop()" in snd \
        and "pauseEngine" not in snd and "loop?.pause()" not in snd, \
        "the Starchart's sounds let the audio hardware go in the background and after 20 s without a sound"
    convo = (APP / "Notch Magic/SidekickConversation.swift").read_text()
    compactor = (APP / "Notch Magic/SidekickCompactor.swift").read_text()
    assert "minimumTasks: Self.summaryBatch" in convo and "static let summaryBatch = 10" in convo \
        and "store.finishedTaskCount(after: previous, through: boundary) >= minimumTasks" in compactor, \
        "older conversation is summarized 10 tasks at a time, not after every message"
    assert "func prepareForReply()" in voice and "if !fromNotch || notchSpeaks { prepareForReply() }" in voice, \
        "the voice starts loading when a question is sent, not when its answer arrives"
    assert 'Log("claude usage: in' in (APP / "Cloud/ClaudeCLI.swift").read_text(), \
        "every Claude run logs how much of its prompt came from the cache"
    box = (APP / "Overseer/Ask/OverseerChatBox.swift").read_text()
    assert "onChange(of: conversation.draft.isEmpty)" in box and "OverseerVoice.shared.prepareForReply()" in box, \
        "the voice starts loading on the first keystroke"
    fast = (APP / "Overseer/Ask/OverseerFastPath.swift").read_text()
    assert "invocation.outputSchema" not in fast, "the quick path asks for its JSON in the prompt (no second model turn)"
    assert 'part["go"] as? Bool == true' in voice and 'part["timing"] as? Bool == true' in voice, \
        "the first sentence plays in pieces, then takes its real word timing"
    kv = (APP / "Views/Knowledge/KnowledgeView.swift").read_text()
    assert "private func watchReaderEsc()" in kv and "requestMode(.sky)\n                return nil" in kv, \
        "Esc in Reader View goes back to the Starchart instead of leaving full screen"
    sky_src = (APP / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
    assert "OverseerVoice.shared.hush()" in sky_src and "OverseerKeys.shared.closePanel()" in sky_src \
        and "OverseerKeys.shared.focusRequest" in sky_src, \
        "Esc stops him, then closes a panel; a click on the Overseer stops him; / goes to the box"
    assert "OverseerVoice.shared.preparingReply {" in (APP / "Overseer/OverseerStage.swift").read_text() \
        and "say(text(b), greeting: true)" in (APP / "Overseer/Ask/OverseerWidgets.swift").read_text(), \
        "loading the voice for the greeting on entering the Starchart doesn't show the thinking heartbeat"
    assert "OverseerVoice.shared.windowActive = active" in (APP / "Overseer/Ask/OverseerChatBox.swift").read_text() and "func showPendingLine()" in voice, \
        "a reply arriving while the window isn't in front is spoken, and typed only once it is (caught up)"
    assert "idleStopLarge" in voice and "Self.model?.engine != .mlx else { return }" in voice, \
        "the large voice isn't loaded ahead (3 GB), and lets go after 3 idle minutes"
    assert "UserDefaults.didChangeNotification" in voice and "!enabled || StarchartSound.effective(.voice) <= 0" in voice \
        and "stopHelper()\n        idleTask?.cancel()" in voice, \
        "turning Speak replies off or muting the Starchart unloads the voice model at once"
    sky = (APP / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
    assert "|| !windowVisible)) { tl in" in sky and "SidekickWindowPresence(requiresActiveApp: false) { windowVisible = $0 }" in sky, \
        "the Starchart stops drawing while its window can't be seen"
    assert "|| !visible }" in sky and "SidekickWindowPresence(requiresActiveApp: false) { visible = $0 }" in sky, \
        "the door's gradient rim stops while its window can't be seen"
    welcome = (ROOT / "Sentient OS macOS/Views/Sessions/WelcomeBackView.swift").read_text()
    widgets = (ROOT / "Sentient OS macOS/Overseer/Ask/OverseerWidgets.swift").read_text()
    assert "keepsOnDismiss: true" in (APP / "Overseer/Ask/OverseerChatBox.swift").read_text() and "if !keepsOnDismiss { SessionRecorder.shared.dismiss() }" in welcome, \
        "Dismiss in the Starchart's Welcome back panel closes it; the circle stays"
    assert 'Button("Dismiss") { close() }' in widgets and 'Button("Not now")' not in widgets, \
        "Dismiss in a card's panel closes it; the card and its circle stay"
    assert 'if stream and lines.pending():' in mlx and '"cancelled": True' in mlx and '["cancel": true]' in voice, \
        "a streamed reply stops when another line arrives, so the next reply isn't queued behind it"
    assert "case kokoro, mlx, piper, rvc" in voice and '"env-mlx/bin/python"' in voice, \
        "a large MLX voice runs in its own Python environment"
    dispatch = (ROOT / "Scripts/overseer_voice/overseer_voice.py").read_text()
    assert "import voice_mlx as engine" in dispatch and "import voice_kokoro as engine" in dispatch, "a Kokoro folder runs the Kokoro engine"
    assert "case kokoro, mlx, piper, rvc" in voice and 'body["voice"] = voice' in voice and "Self.parts(model.name).folder" in voice, \
        "each Kokoro voice is its own choice; the helper runs per folder and is told the voice"
    assert "func noteAsk(fromNotch: Bool)" in voice and "if fromNotch { stop() }" in voice, \
        "a question from the notch stops the Overseer's speaking and typing"
    assert "if typed { setLine(timed, start: Date(), first: true) }" in voice and "if !typed && !notchSpeaks { return }" in voice, \
        "an answer to the notch is spoken without typing, and not at all with the notch's speaker off"
    coordinator = (APP / "Notch Magic/CommandCoordinator.swift").read_text()
    assert "OverseerVoice.shared.noteAsk(fromNotch: source == .voice || source == .notchTyped)" in coordinator \
        and "OverseerVoice.shared.sayAnswer(record.event.text, typed: false)" in coordinator, \
        "the notch records where a question came from and speaks its answer"
    assert "!OverseerVoice.shared.askedFromNotch" in box, "the Starchart doesn't type an answer to the notch"
    speak = (APP / "Overseer/Ask/OverseerNotchSpeakButton.swift").read_text()
    assert "@AppStorage(OverseerVoice.notchKey)" in speak and "OverseerVoice.shared.stopAudio()" in speak, \
        "the notch's speaker button silences answers, stopping one mid-sentence"
    for f in ("Notch Magic/SidekickNotchMessageView.swift", "Notch Magic/NotchView.swift"):
        assert "OverseerNotchSpeakButton()" in (APP / f).read_text(), f"the speaker button is in {f}: first prompt and replies"
    assert "OverseerFastPath.shared.take(trimmed, coordinator: self, source: source)" in coordinator \
        and "quick: false" in (APP / "Overseer/Ask/OverseerFastPath.swift").read_text(), \
        "plain questions from the notch get the quick reply; a hand-off goes to Sidekick without looping back"
    assert "if source == .promptBar { OverseerVoice.shared.noteAsk(fromNotch: false) }" in (APP / "Overseer/Ask/OverseerFastPath.swift").read_text(), \
        "a quick reply from the box is the box's, typed under the Overseer"
    setup = (ROOT / "Scripts/overseer_voice/setup.sh").read_text()
    assert "-name '*.ckpt' -delete" in setup, "setup doesn't keep training checkpoints (pickles)"
    assert not any(f.endswith((".onnx", ".ckpt")) for f in tracked.splitlines()), "no Piper model is committed"
    assert '"pitch": Self.pitch' in voice, "the voice is raised by the set pitch"
    assert "spoken.map[" in voice, "marker positions in the spoken text map back to typed words"
    widgets_src = (APP / "Overseer/Ask/OverseerWidgets.swift").read_text()
    assert "spokenDuration(b.away.away)" in widgets_src, "the greeting says hours in full"
    line_src = (APP / "Overseer/Ask/OverseerReplyLine.swift").read_text()
    assert "OverseerReplyPlacement.toward(" in line_src and "model.systemBlend" in line_src, \
        "zoomed into a system, the reply sits toward the Overseer, gliding there with the zoom"
    print("ok: the voice loads safely, runs offline, falls back to typing, and no model is in the repo")


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="sentient-overseer-ask-") as temporary:
        directory = Path(temporary)
        fixture = directory / "Tests.swift"
        fixture.write_text(FIXTURE)
        binary = directory / "checks"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-parse-as-library",
                        str(APP / "Overseer/Ask/OverseerSpeech.swift"),
                        str(APP / "Overseer/Ask/OverseerQuickReply.swift"), str(APP / "Overseer/Ask/OverseerCharacter.swift"),
                        str(APP / "Overseer/Ask/OverseerReplyPlacement.swift"), str(fixture), "-o", str(binary)],
                       check=True, timeout=180)
        subprocess.run([str(binary)], check=True, timeout=30)


if __name__ == "__main__":
    sources()
    main()

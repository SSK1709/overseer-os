# Ask the Overseer (Overseer/Ask/): the Starchart as the front door

The Overseer is Sidekick, drawn in the sky instead of the notch: one assistant, two faces. This
folder holds its Starchart front end. Nothing here is a second assistant. Everything goes through
Sidekick's `CommandCoordinator` and its one `SidekickConversation`.

Built so far: step 1 (the Starchart opens first), step 2 (the chat box and the full
conversation) and step 3 (replies under the Overseer, the talking flashes; the heartbeat was already
there) and step 4 (the widgets), and step 5 (the voice). Still to come, in order: the Welcome back and proactive-card widgets in the box; a voice; Reduce Motion throughout. See
`Overseer OS.md`, change 19 and Planned.

## The front door (`OverseerFrontDoor.swift`)

`overseer.frontDoor` in UserDefaults: `starchart` (default) or `classic`. Settings → Sidekick →
Ask the Overseer → Open to.

- **Launch.** `RootView.onAppear` calls `MainNavigation.land(on:)`, which sets the page with no
  transition and only when nothing has navigated yet (`previousPage == nil`, still on Home).
- **Reopen.** The Dock and menu bar go through `HomeWindowOpening.openFrontDoor()`. Every other
  `HomeWindowOpening.open()` caller (Sidekick's transcript from the notch, update notices,
  onboarding) still opens Home on purpose.
- **The way back.** With the Starchart as the front door, Knowledge's `HomeNavigationButton` reads
  **Classic view** (`classic: true`).
- Home's code is untouched, so upstream merges stay clean.

## The chat box (`OverseerChatBox.swift`)

Overlaid at the bottom of the Starchart by `KnowledgeView.overseerBox`. The overlay is the box's
own size, because anything spanning the sky would take its clicks. Sky mode only.

- **Composer.** `SidekickComposer` with `placeholder: "Ask the Overseer…"`, `autoFocus: false`
  (the sky needs the keyboard for Esc and zoom) and `glassTint: .black.opacity(0.55)` (darker,
  still see-through; `SidekickGlass.tint`).
- **Presentation.** `KnowledgeView` owns its own `SidekickPresentation`, so the Starchart's scroll,
  follow and paging state never fights Home's (`AppState.sidekickPresentation`).
- **The notch.** `CommandCoordinator.starchartChatFocused` is true while the box is on screen in the
  key window (`SidekickWindowPresence`). Together with `homeWindowFocused` it decides whether the
  notch shows a finished reply (`mainWindowShowsChat`).
- **Read receipts.** `conversation.isVisible` is true only while the panel is open in the key
  window.
- **Ask about stars.** The selection's **Ask Sidekick** writes "About “A”, “B”: " into the draft
  (if empty) and focuses the box.

### The conversation, growing out of the box

The box and the conversation are one glass shape (`sidekickGlass` on the container; the composer
is `bare`, with no glass of its own). Above the field sits `SidekickTranscript`, at most 55 % of
the sky (220 to 520 pt), then a hairline. It opens on send (`onAccepted`), when a task asks a
question, and on a navigation request.

Motion (`OverseerChatBox.Motion`):

| | |
|---|---|
| Rise | `spring(response: 0.38, dampingFraction: 0.8)`: the top edge rises, about 5 % past, and settles |
| Text in | `easeOut(0.2)` after 0.14 s |
| Text out | `easeIn(0.12)` |
| Sink | `timingCurve(0.5, 0, 0.75, 0.3, duration: 0.26)`: eases in |
| Reduce Motion | `easeOut(0.14)` |

The transcript keeps its full height inside a frame that grows from 0 (bottom-aligned, clipped),
so only the frame animates. It's mounted collapsed and risen on the next frame. After the sink
finishes (`withAnimation` completion) it's removed from the tree. **Keep it that way:** AppKit
views (the transcript's scroll view, the window probe) take clicks by AppKit's own hit-testing,
even under `allowsHitTesting(false)` or at opacity 0, and anything over the sky blocked its clicks
in the first version. For the same reason `SidekickWindowPresence` is a zero-size background.

### The reply glow (`OverseerReplyGlow`)

An angular gradient in `GlowHalo.stops` stroked on the box's border: a 1.25 pt line plus a
blurred 6 pt one. Strength is 1 when an assistant message lands (`previewMessage` changes to an
`assistantMessage`; held 2.6 s), 0.45 while a run is going, and otherwise 0. It fades in over
0.3 s and out over 1.2 s. It turns at 40° a second through a 30 fps `TimelineView`, paused when
the glow is off or under Reduce Motion.

## Replies under the Overseer (`OverseerSpeech.swift`, `OverseerReplyLine.swift`)

`OverseerChatBox` calls `OverseerSpeech.shared.say(text)` when `previewMessage` becomes an
`assistantMessage` less than 60 s old while the Starchart is presented, and `clear()` on each send.

`OverseerSpeechTiming` is pure and tested:

| | |
|---|---|
| Text | Inline Markdown dropped; emoji dropped (`isEmojiPresentation`, or `isEmoji` at U+2190 and up, plus ZWJ, VS16 and keycaps; ©, ™, digits and # stay); whitespace folded; cut at a word near 3,000 characters with "…" (a safety cap; at 600, two-paragraph replies stopped partway) |
| Word onset | previous + 0.07 s + 0.017 s × characters, + 0.1 s after `,;:—`, + 0.2 s after `.!?…`, + 0.18 s per new line |
| Letters | a word's characters (with the gap before it) spread evenly from its onset over `0.07 + 0.017 × n` s; `letters` has one onset per character |
| Typed | the number of letter onsets passed (binary search) |
| Hold, fade | 7 s after the last letter, then 0.8 s linear |
| Flash | per syllable (`beats`) `weight × e^(−13x)(1 − e^(−60x)) × 1.25`, summed, capped at 1; weight 0.62 on a word's first syllable, 0.48 on the rest. Syllables (`syllableStarts`): one per vowel group (y counts), a silent final "e" (not "-le" after a consonant) and "-ed" (not after t or d) dropped, one per digit, one per letter in a 2–5-letter all-caps abbreviation. A word's first syllable is at its onset; later ones at the onset of their letter in `letters`, so they follow the voice. `OverseerSpeech` works the beats out once per script (`didSet`), not per frame |

`NightSkyModel.reactToPresence` sets `holeBeat = max(waitBeat, work heartbeat, 0.9 × talk)`, so the
flash brightens and swells the Overseer through the channel the heartbeat already uses (no shader
change). `talkLevel` is 0 with no script, so it costs nothing at rest. While
`OverseerSpeech.speaking(at:)` (typing, plus 0.4 s), the work heartbeat's target is 0 and
`advancePulses` is handed `.idle`, so the heartbeat, its chime and the thread pulses rest while it
speaks. Runs typically go on 2 to 4 s after `message_user` (completion and process exit).

`CommandRunModel.capturesScreen` is asked once when a run starts. The box sets it to skip
`ScreenCapture.grab()` when `starchartChatFocused` (the box is shown in the key window) and there's
one `NSScreen`. Measured on a one-line question: about 0.2 s of capture and a 400 to 700 KB image.

`OverseerReplyLine` is drawn inside `NightSkyView`'s sky stack, between the `starchartSpace` shader
and the stars' `Canvas`, so the line sits in the sky: stars and labels draw over it. It's 17 pt
`.serif` (MarkdownView's heading design), white at 0.88 opacity, shadow `black 0.5, radius 10`, with 4 pt line spacing, inside an invisible 440 × 100 pt box (four lines, about 60 characters each). The whole reply is measured first in a hidden copy (`fullHeight`); past two lines (`twoLines`, 52 pt) it sets flush left, otherwise centred. A black ellipse at 0.38, blurred 26 pt, 70 pt wider than the box and as tall as what's showing plus 44 pt, sits behind it outside the mask. The text (typed
letters, plus the rest of the current word drawn clear, so a word never jumps lines mid-way) is
measured with `onGeometryChange`. Past the box, it's offset up by the overflow (`easeOut 0.22`),
clipped, and masked with a 24 pt fade at the top. The top is `max(24, 0.95 × shadow radius) + 6` pt below the
Overseer's centre, or the frame sits 220 pt above the bottom when the Overseer is near an edge.
With a system focused (or still shown while zooming out), the box narrows to `sideWidth` (320 pt)
and moves to `OverseerReplyPlacement.toward`: along the system → Overseer direction, out to an
ellipse inside 28 pt margins, clamped below the top bar (`topClear` 96) and above the chat box
(`bottomClear` 150); blended from the galaxy spot by `systemBlend`, so it glides with the zoom
(`NightSkyModel.systemOnScreen`). It's a `TimelineView(.animation(60 fps))` paused when there's no line, with
`allowsHitTesting(false)` and no AppKit views.  `lineHidden` follows `chatOpen`.

Sending from the box calls `requestNavigation()` (Home uses it to scroll). The box sets `ownSend` in
`onAccepted`, which runs before SwiftUI delivers that change, and skips that one request, so the
conversation stays closed and the reply is said under the Overseer.

When the voice comes (step 5), replace the computed word onsets with the speech engine's word
boundaries and build `letters` from them the same way.

## Quick replies (`OverseerQuickReply.swift`, `OverseerFastPath.swift`)

`SidekickComposer.intercept` offers each typed message (not recovery answers) to
`OverseerFastPath.take` first. It declines, and the composer sends as usual, when the setting
(`overseer.quickReplies`, default on) is off, a quick reply is already thinking, a run or clear is
going, a question is pending, a reply reference is set, `contextPreview()` is unavailable, or
`OverseerQuickReply.obviousAction` matches. `obviousAction` strips polite openers ("please",
"can you", "hey,"…) and matches a leading doing word, or anywhere: calendar, email, inbox,
messages, schedule, weather, screen, page, URLs, iMessage, WhatsApp, Gmail, Slack, the time, news,
notes, vault, knowledge base, "what did I write", files.

Taken, it reads `SidekickConversation.contextPreview()` (the same `SidekickContext.build` a task
gets, without writing), `CustomInstructions.sidekickSnapshot().text` and the README (first 6,000
characters). It runs `FrontierRun.run` with `.gpt6luna` (Haiku 5.5 on Claude), effort low,
read-only, tools off, no web, no user config, a 25 s timeout, feature `overseer-quick`, and the
schema `{handoff: bool, reply: string}`. `OverseerQuickReply.parse` hands off on malformed JSON,
`handoff: true`, an empty reply, more than 600 characters, or a reply claiming an action
("I've sent", "I opened", "Done!"…). A reply is recorded with `conversation.begin` →
`run.message(.answer, completion: .done)` → `conversation.finish(.success)`, so `previewMessage`
changes and the box says it. If a task started meanwhile, `begin` throws and the reply is only said.
A handoff calls `coordinator.submit(.computer, .promptBar)`; if that's refused, the words go back
into the draft.

While `thinking`, `OverseerPresence.current()` reports a starting run (`.thinking`: the
heartbeat), the box glows at 0.45, and the composer is `held`.

Measured (one display, Claude): a quick reply 3.6 s from send (2.8 s in `claude exec`, prompt
20 KB); a handoff decided in 2.1 s, then the full path as usual.

## Glass when the window isn't focused

`SidekickGlass` with a tint (only the Starchart's box) adds `black 0.5` under the content when
`controlActiveState` is neither `.key` nor `.active`. Liquid glass in an inactive window is drawn
lighter and without its tint; the layer keeps the box its usual dark shade.

## The circle and its nodes (`OverseerDock.swift`, `OverseerChatBox.swift`)

- **Shell.** One view, `shell`: a ZStack of the bar (laid out at `barWidth`, the available width
  up to 640, measured with `onGeometryChange`) and the circle's face, framed to
  `Dock.circle` (46) or to `barWidth` × the bar's height, clipped and glassed with a radius of 23 or
  18. `expanded` drives the shape (`Dock.open`/`Dock.close` springs) and `barShown` the contents
  (`Dock.contentIn`/`contentOut`). `barMounted` puts the bar in the tree a frame before it grows
  and removes it once it's a circle again.
- **Open or not.** `wantsBar = holds || engaged`. `holds`: the conversation, a panel, a pending
  question or a draft. `engaged` follows the pointer through `region(_:_:)`: entering the shell
  engages in hover mode (or a click on the face in either mode); open, the nodes and panel count
  too. Leaving everything starts `Dock.hoverGrace` (0.45 s) or `pressGrace` (1.5 s). The setting
  is `Dock.pressKey`, in Settings → Sidekick → Ask the Overseer.
- **Nodes.** `DockNode`: a plain 30 pt glass circle, offset to `Dock.around(angle)` on a 48 pt
  orbit: Workspaces 158°, Welcome back 90°, cards 22°. The group blends at `Dock.blend` (3 pt),
  under the 10 pt gaps, so nodes stay apart from the circle and each other.
- **Names and badges** are drawn by `decorations`, an overlay on the glass group (so glass never
  covers or blends them), at `nodeCenter(id)`. The hovered node's `DockLabel` rises above it
  (`Dock.label`); `DockBadge` sits on its top-right edge. Counts come from `badge(id)`: the
  briefing's count until `overseer.dock.seenWelcome` matches its `away.from`; cards not in
  `overseer.dock.seenCards` (marked as `OverseerCardsPanel` shows each); Workspaces 1 for an
  unseen restore with trouble (`WorkspaceManager.lastReport`). `markSeen` runs on `openPanel`. Welcome back and the cards are removed while `expanded` (liquid glass draws children
  itself, so fading them wouldn't hide them) with the `absorb` transition; Workspaces moves to
  `Dock.workspacesBeside`, outside the bar's bottom-left corner.
- **Glass.** The dock is wrapped in `SidekickGlassGroup` (a `GlassEffectContainer` on macOS 26)
  and each shape has a `morph` identity (`glassEffectID`), so they blend and morph.
- **Panels.** `OverseerPanel` (`.welcome`, `.cards(id)`, `.workspaces`), opened by `openPanel`
  (toggles; closes the conversation first) and shown by `panelBubble` in a VStack above the glass
  group. Welcome back and cards size to their content; Workspaces is capped at 380 pt.
  `OverseerCardsPanel` steps through cards and closes itself when none are left.

## The voice (`OverseerVoice.swift`, `Scripts/overseer_voice/`)

- **Entry.** Every caller says a reply through `OverseerVoice.shared.say` (the box's replies, quick
  replies' fallback, the greeting); a send calls `stop()`. It builds the script and, if the voice
  can't be used (`enabled`, `installed`, the Starchart's volume above 0), types it at once.
- **The notch.** `CommandCoordinator.submit` calls `noteAsk(fromNotch:)` for every accepted
  question (`.voice`/`.notchTyped` are the notch; the box's `onAccepted` also says not); from the
  notch it calls `stop()`. The box's reply hook skips answers while `askedFromNotch`; the
  coordinator's `.present` (the notch showing a fresh assistant message) calls `say(text, typed:
  false)`: audio only, no `OverseerSpeech` line, no typed fallback, nothing if `notchSpeaks` is
  off (`notchKey`, the speaker button `OverseerNotchSpeakButton`, in both `NotchView`'s typing row
  and `SidekickNotchMessageView`'s reply row, which also `stopAudio()`s).
- **Notch quick replies.** `submit` (sources `.voice`/`.notchTyped`, no reply reference, no
  completion handler, `quick` true) offers the text to `OverseerFastPath.take(_:coordinator:source:)`
  before launching; taken, the notch shows `.running` with "Thinking…" (or the voice read-back).
  The reply is recorded with the notch's source, so the attention policy presents it and the
  voice speaks it untyped; a hand-off re-submits with `quick: false`. `quickReplyFinished` clears
  the status and closes a notch left in `.running` with nothing running after 1.5 s. The box's
  quick path marks its question `noteAsk(fromNotch: false)`.
- **Smooth thinking.** `OverseerReplyGlow` is drawn in a `drawingGroup()` (padding 24 for its
  blur): painted by SwiftUI on the CPU, its conic gradient stalled the main thread 77–101 ms at a
  time while thinking. `OverseerVoice.model` reads `cachedModels` (10 s), not the folder walk.
  `prepareForReply` warms each helper once (`helperWarmed`); the helper's warm phrase is short and
  its piece run stops on a pending request. Once warmed (`True in warmed`), every first part goes
  in pieces. DEBUG: `com.overseeros.debug.openBox` and `com.overseeros.debug.ask` (text in
  `userInfo`) let `Scripts/profile_overseer_ask.sh` type and send a question.
- **Message tasks.** `CommandCoordinator.submit` passes full-run requests to
  `OverseerVoice.noteRequest`; `OverseerQuickReply.messageRequest` decides. `routeAttention` calls
  `noteActing` once the running task has an activity ("Sending message.", spoken where the answer
  would be: the notch with its speaker on, or the Starchart in front). The box and the notch speak
  answers through `sayAnswer`, which holds a message task's answer; `runFinished` calls
  `noteRunFinished`, and whichever comes second speaks: `sentLine` on success, the held answer
  otherwise.
- **Loading ahead.** `prepareForReply()` (from `noteAsk`, and from `OverseerChatBox` when the draft
  stops being empty) starts the helper and, for MLX, sends `{"warm": true}`: the helper makes a
  throwaway phrase whole and in pieces once per lifetime (each path is slow the first time),
  skipping what's left if a real request is waiting. The idle stop still unloads it after 3 min.
- **First sentence in pieces.** With `stream`, a first part of `PIECES_FROM` (45) characters or
  more is made with the model's own streaming (`streaming_interval` 1 s). Each piece is a
  `{"part": 0, "chunk": k, "go", "words"}` line: `words` is `spread_words`' estimate over
  `CHAR_SECONDS` per character, and `go` is `may_start`: the first sentence plus its pause must
  outlast making the rest of it and the next part at the measured rate, with `GO_MARGIN` spare.
  The pause is its own silent chunk; then `{"part": 0, "timing": true, "words"}` brings the real
  word timing. `sayStreamed` starts on a piece once `go` and `pieceLead` (0.5 s) agree, otherwise
  on the timing line by the old rule. One gain for the reply comes from the first piece
  (`piece_gain`, at most 2.5×), with `soft_limit` rounding later peaks instead of rescaling.
- **Quick path output.** No `outputSchema`: the prompt asks for the JSON on one line (the schema
  cost Claude a second turn, 4.0 s vs 1.7 s median); `jsonResult` and `parse` take it from there.
- **Spoken form.** `OverseerSpeechTiming.spoken` rewrites "3h"/"2 hrs"/"45 min"/"&" into words for
  the engine and returns a map from each spoken UTF-16 offset back to the typed text, so markers
  still land on typed words.
- **Models.** `OverseerVoice.models` lists `Voice/models/<name>` folders holding a `.onnx` (Piper) or
  `.pth` (RVC), and each `voices/*.pt` of a Kokoro folder as `kokoro/<voice>` (`parts` splits it;
  `label` shows "George (British, Kokoro)"); `model` is the Settings choice (`modelKey`), else `preferredModels`, else the
  first. The helper is started with that folder (Kokoro requests carry `voice`); a different folder stops it (`stopHelper`) and
  the next reply starts the new one. `helperEnded` ignores a replaced process ending late.
- **Piper.** `{"text", "out"}` → `voice_piper.py` writes the WAV and returns `sentences`: per
  spoken chunk, each word's start (the first sounding phoneme after a space or `^`, from
  `phoneme_alignments`). `sentenceMarkers` pairs them with the spoken text's words (split at
  `.!?`; word by word when counts match, in proportion when they don't, across the whole reply if
  the sentence counts differ), then `spoken.map` → `wordOnsets` → `voiced`. No timings: the
  script's own onsets, scaled to the audio. Alignments need the model's duration output; if the
  graph lacks it, the helper adds the single `Ceil` node's output to a `*.timed.onnx` copy (needs
  the `onnx` package; without it, no timings). Smoothing (`SMOOTH` and friends): `noise_scale` 0.667,
  `noise_w_scale` 0.7, `normalize_audio=False`; 0.35 s between chunks (`PAUSES`: 0.42 after `?`,
  0.4 after `!`, read from the chunk's phonemes; word starts include it), `FADE` 8 ms at chunk
  edges; then `humanize`: a 2nd-order 7.8 kHz low-pass and a seeded 0.15 s noise-tail room at 7 %;
  then the whole reply peak-normalised to 0.85.
- **MLX (Qwen3-TTS).** A folder with `voice.json` (`instruct`, `lang_code`, `options` passed to
  `generate`) and `model/` (an mlx-audio model) is `.mlx`: the helper runs with
  `env-mlx/bin/python` (`OverseerVoice.python(for:)`), and `overseer_voice.py` picks
  `voice_mlx.py`. Sentences (split at `.!?…` + space) are generated one by one with 0.32 s between;
  `word_starts` finds the voiced span (frames above -38 dB of the sentence's peak), matches the
  longest silent gaps (≥ 90 ms) to the clause breaks (words ending `,;:—–`; if the counts differ the
  sentence is one clause), and spreads each clause's words by letters + 1. Whole reply to 0.9 peak.
  Locked voice: if `base/` exists and `voice.json` names `reference` (default `reference.wav`) and
  `reference_text`, the Base model is loaded instead and every sentence is generated with
  `ref_audio` (resampled to the model's rate once, one `mx.array` so its encoding is cached) and
  `ref_text`. The ready line reports `"locked": true`. Sampling defaults to
  `{"temperature": 0.7, "top_p": 0.8}`, merged under `voice.json`'s `options`.
  Streaming: the app sends `"stream": true`; the helper writes `<out>-<i>.wav` per sentence (gain
  fixed from the first sentence, 0.32 s pause appended to all but the last) and prints
  `{"part", "of", "out", "seconds", "words"}` (words from the part's start), then the usual answer
  with `"parts"`. It reads stdin unbuffered (`Lines`); a line arriving mid-reply (the next reply,
  or `{"cancel": true}` from `stopStream()`) stops it with `{"ok": false, "cancelled": true}`, and a
  cancel line gets no answer. `OverseerVoice.sayStreamed` routes parts by file stem
  (`partHandlers`), schedules each on one `AVAudioPlayerNode` at the previous part's end (or now +
  50 ms if late), and rebuilds the line: unknown sentences get `OverseerSpeechTiming.pending`, and
  `voiced(_:onsets:duration:pendingFrom:)` holds those words while the last spoken word is typed at
  its own pace. `OverseerSpeech.retime(script:)` swaps the script without restarting its clock.
  The 15 s timeout applies to the first part only. Parts are read into an `AVAudioPCMBuffer` and
  scheduled with `scheduleBuffer` (no file reads on the audio thread). The request carries
  `OverseerCharacter` (`Overseer.md` at the vault root, capped at 8,000 characters, or
  `fallback`) goes into `OverseerQuickReply.prompt` as "WHO YOU ARE", after the rules, which it
  shapes the sound of but can't override. `VaultGenerator.swapStagingIntoVault` calls
  `OverseerCharacter.preserve` before every swap; `KnowledgeInsights` skips the file.
  Start-up: `voice_mlx.gentle_disk()` sets the process's disk I/O to `IOPOL_UTILITY`
  (`setiopolicy_np`), and there's no warm-up sentence before `ready`. The Starchart's music is an
  `AVAudioPlayer(data:)` from memory.
  Volume: the voice plays at `StarchartSound.effective(.voice)` (the Overseer slider, 0 when the
  speaker button mutes), follows it live while speaking, and unloads at 0.
  `OverseerSpeech.spoken` applies `spokenRules` (regex → replacement, earliest first, overlaps
  skipped), keeping the UTF-16 map back to the typed text. Parts settle at least `SHORT` (40)
  characters long; `sentenceMarkers(..., parts: true)` (the Qwen voice only; Piper and Kokoro still
  split at every sentence) takes the words in order, as many per part as it carries starts, so the
  app never mirrors the helper's split.
  Full path: `CommandRunModel.commandPrompt(..., character:)` adds `OverseerCharacter.replyBlock`
  before the STATUS block. Parts: `voice_mlx.split_parts` splits at `.!?`, line breaks and a clause mark past `LONG` (90),
  but its first part ends at the first clause or sentence mark past `FIRST` (16) characters, so
  it's made quickly; later parts keep the limits above. (Short, growing parts cut before phrase
  starts were tried: 2.6–5.7 s to the first word, but flatter and about 14% slower, so dropped.)
  Measured with the voice loaded: about 3.5–6.5 s to the first word, no gaps;
  each part message carries `"next"` (estimated seconds of the next part), and playback starts
  once `end >= max(lead, next × makeRate)`. The helper backgrounds a part only if
  `ahead − est × slow[bg] > MARGIN`, with `slow` learnt per reply.
  `OverseerSpeechTiming.voiced` caps each word's typing span at `slowest + slowestPerChar × letters`
  (0.1 s + 0.06 s), so a sentence's last word isn't spread over the gap after it.
  `"yield": windowActive`: before each sentence the helper calls
  `setpriority(PRIO_DARWIN_PROCESS, 0, PRIO_DARWIN_BG)` if more than `AHEAD` (4 s) of speech is
  made but not yet played (playback counted from the first part), else back to normal, and
  restores it after the reply, so the Starchart keeps the GPU. The app queues parts unplayed until
  `OverseerVoice.lead` (1 s, was 3 s) is made or the last part arrives, then plays. `say(_:typed:greeting:)`:
  the greeting's preparation isn't `preparingReply`, which is what `OverseerStage` and the chat
  box's glow read as thinking. Each part's gain is the first part's, turned down to a 0.95 peak if
  louder (no clipping). `OverseerVoice.windowActive` (from the chat box's window probe) holds the
  line: `setLine` types it only while the window is key, else `showPendingLine()` shows it, started
  at the audio's start, when the window becomes key while still speaking. `busy` (preparing, or
  before `speakingUntil`) stops `OverseerGreeting.greetIfNew` from cutting off a reply. A large
  MLX voice stops after `idleStopLarge` (3 min) and isn't loaded by `warm()` (it loads with the
  first reply). `OverseerVoice.init` watches `UserDefaults.didChangeNotification`: when silenced
  (`enabledKey` off, or `StarchartSound.storedVolume()` 0) `unloadIfSilenced()` stops the audio,
  ends the helper and cancels the idle timer.
- **Kokoro.** `voice_kokoro.py`: `KModel` (local `config.json` + `kokoro*.pth`, weights-only),
  `KPipeline` "b" (British) or "a" (American voices), voice style files loaded on first use. Word
  starts are the tokens' `start_ts` (plus earlier chunks' length), split at `.!?` tokens; 6 ms
  edge fades, whole reply to 0.9 peak, 24 kHz. Its pronunciation needs spaCy's `en_core_web_sm`,
  installed by setup (misaki otherwise pip-installs it on first use).
- **Render (RVC).** `AVSpeechSynthesizer.write` (voice `sourceVoice`, Daniel) writes `tmp/tts-N.caf` and
  collects `.word` markers (UTF-16 location, `byteSampleOffset` ÷ bytes per frame = sample). The
  engine sends an empty buffer after every chunk (a long reply has several), so writing ends only
  when the last word has been marked and an empty buffer follows, or `chunkGap` (0.8 s) passes
  with nothing new after one. Marker offsets restart at zero with each chunk: each is added to the
  bytes written when the chunk began (`chunkStart`), and a marker that would go backwards starts a
  new chunk. The helper converts (with `pitch`, +4 semitones, applied to RMVPE's f0) it to `tmp/voice-N.wav`. `OverseerSpeechTiming.wordOnsets` matches markers to
  words by position (an engine may split "3:30"); `voiced` retimes the script: each word at its
  onset (missing ones filled between neighbours, never going backwards), letters over 85 % of the
  time to the next word, duration the audio's.
- **Play.** The script is said and the `AVAudioPlayer` started together; if the sky's clock is held
  (still arriving) both wait. `preparing` drives the heartbeat (`OverseerPresence`) and the box's
  soft glow. Over `timeout` (15 s): typed silently. Log lines start with 🗣️.
- **Helper.** `overseer_voice.py` (picks `voice_piper` or `voice_rvc` by the folder's files, and
  puts its own folder on the path, since `-I` doesn't), started by `warm()` when the box appears
  and kept alive; one JSON
  request per line on stdin, one reply per line on stdout (`{"ready":true}` once loaded). Run as
  `env/bin/python -I` with `HF_HUB_OFFLINE`/`TRANSFORMERS_OFFLINE`; stderr goes to
  `Voice/helper.log`. Closing its stdin ends it (after 15 min idle, or when the app quits).
- **Conversion.** Pads 0.4 s, ContentVec (`HubertModel`, last hidden state) → 50 fps features,
  blended 60 % with the 8 nearest of the model's index features (1/d² weights), upsampled to
  100 fps; RMVPE f0 (CPU) → coarse pitch; unpitched frames keep 67 % of the source (protect 0.33);
  `SynthesizerTrnMs768NSFsid.infer` on MPS; trimmed. faiss reads the index once in a subprocess
  (its OpenMP clashes with torch's) into `*.index.npy`, loaded with `allow_pickle=False`; every
  `torch.load` is weights-only.
- **Setup.** `Scripts/overseer_voice/setup.sh [model.zip|folder] [name]` installs into
  `models/<name>` (deleting `.ckpt` files) and moves an older `model/` folder into `models/`; rerun
  after changing the helper (it copies the three `.py` files into the Voice folder).

## The speech clock's hold

`OverseerSpeech.held` freezes the line's clock (`at(_:)`): while held, nothing is typed and the
Overseer doesn't flash, and a line said meanwhile starts from its first letter when the hold
lifts. NightSkyView (the main Starchart only) holds it while the sky is arriving or before its
entrance is ready, the times the line can't be seen. Without it, the greeting said on launch
finished typing behind the arrival and appeared whole.

## Widgets (`OverseerWidgets.swift`)

A row inside the box's glass, between the conversation and the field, shown while
`showsWidgets` (the draft is empty, no recovery question is pending, and
`OverseerWidgets.hasAny`). It's removed, not hidden, when folded (`Motion.widgets`, a spring of
0.3 s), since its `ScrollView` is an AppKit view.

- **Data.** `SessionRecorder.shared.briefing` and Home's `ForYouModel`
  (`appState.sidekickPresentation.cards`, passed in by KnowledgeView). The box's `onAppear` sets
  `cards.coordinator`, `run.proactiveCards` and calls `cards.ensureVisit(deck:)` with the
  `BriefingDeck.key` setting, as HomeView does; both are idempotent, so Home and the box share
  one deal. `OverseerWidgets.shown` keeps real cards (`action != nil`) that are dealt, not
  flying and not sealed.
- **Welcome back.** A chip with `SessionMemory.duration` and `briefing.count`, opening Home's own
  `WelcomeBackPanel` as a panel.
- **Cards.** A chip with the card's accent and title (a spinner while working, a check when done),
  and an × (`cards.dismiss`). The panel `CardPanel` shows the kicker, title, body and the draft
  (`action.preparedContent`): rendered with `MarkdownView` when it looks like Markdown, monospaced
  for plans, plain otherwise. Its buttons are the card's `offer` (`cards.run`, which submits
  through Sidekick exactly as Home does, disabled while a run is going), Edit in classic view
  (`MainNavigation.show(.home)`) and Dismiss, which only closes the panel (the card stays; the ×
  on its chip removes it). The Welcome back panel is `WelcomeBackPanel(keepsOnDismiss: true)`:
  Dismiss closes it without `SessionRecorder.dismiss()`, so its circle stays.
- **Arrows.** `onScrollGeometryChange` tracks the offset, content and visible widths. A chevron
  overlays an edge only while there's more that way, over a short dark fade. A click scrolls
  `ScrollPosition` by 80 % of the visible width (clamped), with a 0.38 s spring.
- **Greeting.** `OverseerGreeting.greetIfNew` says a templated line once per `briefing.away.from`,
  when the box is presented in the key window, the conversation is closed and nothing is running.
  It's called on appear, on a new briefing, and when the window becomes active.

## Verification

- `Scripts/overseer_deploy.sh`, then check that the app opens to the Starchart, Classic view goes
  to Home, the tab opens and closes the conversation, and the sky still takes clicks around the
  box. Check clicks with the window in front: the sky's view doesn't take the first click in an
  inactive window, so background clicks (for example from computer use) never zoom.
- `Scripts/profile_starchart_zooms.sh` with the box on screen.
- `Scripts/test_overseer_ask.py`: the reply timing, the quick path's routing and answer checks,
  plus source checks that nothing of the box or
  the reply line covers the sky's clicks.
- With the voice set up, send something short: the 🗣️ log line shows "speaking N s, ready in M ms"
  and the typing follows the voice; "last word at" should sit just under the audio's length.
- Come back after 30 minutes away: the Welcome back chip and greeting appear. Open a card: its
  draft shows before anything is sent; × removes it on Home too, Dismiss only closes the panel.
- Send something short from the box: the conversation stays closed, the reply types out under the
  Overseer letter by letter as it flashes, emoji left out, and it fades 7 s after the last word.

### Stopping him, and the sky's keys

`OverseerVoice.hush()`: if `isTalking` (preparing, audio playing, or the line still typing) it
calls `stopAudio()` (cancels the helper's stream), types the reply if it hadn't started
(`replying`), and `OverseerSpeech.finishNow()` sets every word and letter onset to `min(onset,
now)`, so the rest appears at once and the line holds 7 s and fades. Called by Esc in the sky
(`SkyEventCatcher.keyDown`, first), by Esc anywhere in the window while he's talking and the
Starchart is in front (`OverseerChatBox.escMonitor`, an `NSEvent` local monitor: after a question
the keyboard is in the field, so the sky never sees Esc) and by a click within `max(30, 1.3 × radius)` of the Overseer
while talking (that click does nothing else). `OverseerKeys` (in `OverseerSpeech.swift`): "/" with
no modifier bumps `focusRequest` (the box opens via `engaged`, or focuses via `localFocus`); Esc then
calls `closePanel()`, which tries the registered `closers` ("box": the box's panel; "sky": Quick
Notes and Insights) before the sky's own Esc (obelisk, selection, system, reader).

`OverseerReplyLine.frame(model:size:)` is the line's box in sky coordinates while a line shows
(the anchor is a static function shared with the view). `SkyEventCatcher.mouseUp` in `.pan` (a
still click on empty sky, so stars in front of the line still win) bumps
`OverseerKeys.conversationRequest`, and the box calls `setChat(true)`. `OverseerVoice.lastSaid` is
the last typed line passed to `say`; `replay()` says it again. The ↻ button sits beside the tab.

The line fades word by word: `OverseerSpeechTiming.wordOpacity(_:position:at:)` (position 0…1
among the words on view, about the last four lines; `fadeSpread` 1.3 s, `wordFade` 0.5 s) and
`OverseerReplyLine.fadingText`, which sets neighbouring words at the same opacity as one run.
`opacity(_:at:)` is now the whole line's (and glow's), gone with the last words; `fade` is
`fadeSpread + wordFade`.


//
//  OverseerVoice.swift
//  Sentient OS macOS
//
//  Ask the Overseer, step 5: the Overseer speaks its replies, in a voice model the user chooses
//  (Settings → Sidekick → Ask the Overseer → Voice), run by a local helper
//  (Scripts/overseer_voice/overseer_voice.py) kept running so the model stays loaded:
//  - Kokoro (one folder, several voices: models/kokoro/voices/*.pt) or a Piper model speaks the
//    text itself and reports when each word starts;
//  - a large MLX model (a folder with voice.json, e.g. Qwen3-TTS VoiceDesign) speaks it in a voice
//    designed from a description, run by its own Python environment (env-mlx);
//  - an RVC v2 model converts macOS's speech engine (Daniel, which reports word timings) into its
//    voice, keeping the timing.
//  Either way the typing under the Overseer and its talking flashes are retimed to the real audio
//  (OverseerSpeechTiming.voiced) and start the moment it plays.
//  Everything stays on this Mac: the helper runs offline from
//  ~/Library/Application Support/SentientOS/Voice (set up by Scripts/overseer_voice/setup.sh).
//  No voice model ships with the fork. Off, not set up, muted (the Starchart's volume) or too
//  slow (over `timeout`), the reply is typed as before, without sound.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md (The voice)
//

import AVFoundation
import Foundation
import os

@MainActor @Observable
final class OverseerVoice {
    static let shared = OverseerVoice()

    /// Silenced (Speak replies off in Settings, or the Starchart's sound muted): whatever he's saying
    /// stops and the voice model is unloaded at once, so a large one gives its memory back.
    private init() {
        silencedWatch = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { OverseerVoice.shared.unloadIfSilenced() }
        }
    }
    @ObservationIgnored private var silencedWatch: NSObjectProtocol?
    private var silenced: Bool { !enabled || StarchartSound.effective(.voice) <= 0 }

    private func unloadIfSilenced() {
        // The Overseer slider moved: what's playing follows it.
        let level = Float(StarchartSound.effective(.voice))
        if level > 0 { streamNode?.volume = level; player?.volume = level }
        guard silenced, helperProcess != nil || busy else { return }
        stopAudio()
        stopHelper()
        idleTask?.cancel()
        Log("🗣️ voice: silenced, model unloaded")
    }
    /// Settings → Sidekick → Ask the Overseer → Speak replies.
    static let enabledKey = "overseer.voice"
    /// The notch's speaker button: answers to questions asked from the notch are spoken (never
    /// typed in the Starchart) unless it's off.
    static let notchKey = "overseer.voice.notch"
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SentientOS/Voice", isDirectory: true)
    /// The speech engine's voice: male, so the pitch suits a male voice model.
    static let sourceVoice = "com.apple.voice.compact.en-GB.Daniel"
    /// The RVC source voice, Daniel, at the best quality installed (Premium or Enhanced, downloaded
    /// in System Settings → Accessibility → Spoken Content, are smoother than the compact one).
    static var daniel: AVSpeechSynthesisVoice? {
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.name.hasPrefix("Daniel") && $0.language == "en-GB" }
        return all.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(identifier: sourceVoice)
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("en") && $0.gender == .male }
    }

    /// Longest wait for the voice before the reply is typed silently instead.
    static let timeout: Duration = .seconds(15)
    /// The helper is stopped after this long without speaking (Piper holds about 200 MB, RVC 500 MB).
    static let idleStop: Duration = .seconds(15 * 60)
    /// A large MLX voice holds about 3 GB, so it's let go sooner (it reloads in about 3 s).
    static let idleStopLarge: Duration = .seconds(3 * 60)
    /// Silence after an empty buffer that means the speech engine has really finished.
    static let chunkGap: TimeInterval = 0.8
    /// A streamed reply starts once this much speech is made (or all of it), and only when the
    /// next part will be ready before this runs out. The helper makes its parts short at first and
    /// growing (voice_mlx.py split_parts), so about a second is enough (it was 3 s, with long
    /// first parts: he started 7–9 s after the reply).
    static let lead: Double = 1.0
    /// Speech in hand before he starts on pieces of the first sentence (the helper's "go" also has to agree).
    static let pieceLead: Double = 0.5
    /// Seconds to make a second of speech with the Starchart drawing (measured about 0.7).
    static let makeRate: Double = 0.8
    /// Semitones an RVC model sings above the speech engine (higher is brighter).
    static let pitch = 4.0
    /// Settings → Sidekick → Ask the Overseer → Voice: a folder name in Voice/models.
    static let modelKey = "overseer.voice.model"
    /// Chosen when nothing is: the first of these that's installed.
    static let preferredModels = ["jarvis"]
    static var modelsFolder: URL { folder.appendingPathComponent("models", isDirectory: true) }

    /// Being prepared (speech engine, then conversion): the Overseer shows it's thinking.
    private(set) var preparing = false
    /// Preparing a reply (not the greeting): the Overseer shows it's still thinking. Loading the
    /// voice for "Welcome back" on entering the Starchart isn't thinking.
    var preparingReply: Bool { preparing && !greeting }
    private var greeting = false
    private(set) var lastError: String?

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
    var notchSpeaks: Bool { UserDefaults.standard.object(forKey: Self.notchKey) as? Bool ?? true }

    /// Where the latest question was asked. The Starchart's box speaks and types replies as
    /// always; an answer to a question from the notch is only spoken, from the notch.
    private(set) var askedFromNotch = false
    /// Speaking (or about to): a greeting waits rather than cutting a reply off.
    var busy: Bool { preparing || Date() < speakingUntil }
    private var speakingUntil = Date.distantPast
    /// The Starchart's window is in front. A reply that arrives while it isn't is spoken but not
    /// typed; switching to the window mid-reply shows the line caught up with the voice.
    var windowActive = true {
        didSet { if windowActive && !oldValue { showPendingLine() } }
    }
    private var line: (script: OverseerSpeechTiming.Script, start: Date)?
    private var lineShown = false

    /// The reply's line, in time with its voice from `start`: typed now if the window is in front,
    /// otherwise kept until it is.
    private func setLine(_ script: OverseerSpeechTiming.Script, start: Date, first: Bool) {
        line = (script, start)
        if first { lineShown = false }
        if lineShown { OverseerSpeech.shared.retime(script: script) } else { showPendingLine() }
    }

    private func showPendingLine() {
        guard let line, !lineShown, windowActive, Date() < speakingUntil else { return }
        lineShown = true
        OverseerSpeech.shared.say(script: line.script, now: line.start)
    }

    /// A message being sent for the user (OverseerQuickReply.messageRequest): he says
    /// "Sending message." at Sidekick's first action, and "Message sent…" in place of Sidekick's
    /// answer when the run succeeds. Whichever of the answer and the run's end comes second speaks.
    private struct MessageTask {
        var announced = false
        var held: (text: String, typed: Bool)?
        var succeeded: Bool?
    }
    private var messageTask: MessageTask?
    /// The running helper was asked to warm up.
    private var helperWarmed = false

    /// A request went to Sidekick's full run (CommandCoordinator.submit).
    func noteRequest(_ text: String) {
        messageTask = OverseerQuickReply.messageRequest(text) ? MessageTask() : nil
    }

    /// Sidekick took its first action on the current request.
    func noteActing() {
        guard var task = messageTask, !task.announced else { return }
        task.announced = true
        messageTask = task
        // Only where his answer would be spoken: the notch (its speaker on) or the Starchart in front.
        guard enabled, askedFromNotch ? notchSpeaks : windowActive else { return }
        say(OverseerQuickReply.sendingLine, typed: !askedFromNotch)
    }

    /// Sidekick's answer, to be spoken (the Ask box and the notch call this rather than say()).
    func sayAnswer(_ text: String, typed: Bool = true) {
        guard var task = messageTask else { return say(text, typed: typed) }
        if let ok = task.succeeded {
            messageTask = nil
            say(ok ? OverseerQuickReply.sentLine : text, typed: typed)
        } else {
            task.held = (text, typed)
            messageTask = task
        }
    }

    /// The full run ended.
    func noteRunFinished(success: Bool) {
        guard var task = messageTask else { return }
        if let held = task.held {
            messageTask = nil
            say(success ? OverseerQuickReply.sentLine : held.text, typed: held.typed)
        } else {
            task.succeeded = success
            messageTask = task
        }
    }

    /// A question was accepted (CommandCoordinator.submit). From the notch: whatever the Overseer
    /// is saying or typing stops.
    func noteAsk(fromNotch: Bool) {
        askedFromNotch = fromNotch
        if fromNotch { stop() }
        if !fromNotch || notchSpeaks { prepareForReply() }
    }

    /// A question was just sent, so a reply is coming: start the voice now, so it loads while the
    /// AI thinks (3–10 s) instead of after the reply arrives. A large voice model isn't held ahead
    /// otherwise (warm()), and once loaded it still goes after 3 idle minutes. Most answers
    /// started speaking about 7.7 s after they arrived, ~2 s of it loading the model.
    func prepareForReply() {
        guard enabled, installed else { return }
        Task { @MainActor in
            guard await ensureHelper() else { return }
            if !isTalking { scheduleIdleStop() }
            // Warm both ways of making speech while there's time (the helper does it once, and
            // stops early if the real reply arrives).
            // Once per helper: a second request (keystroke, then send) cut the first short and
            // finished it while the reply was on its way.
            guard Self.model?.engine == .mlx, !helperWarmed else { return }
            helperWarmed = true
            if let reply = await request(["warm": true]), let ms = reply["ms"] as? Int, ms > 0 {
                Log("🗣️ voice: warmed up in \(ms) ms")
            }
        }
    }

    /// The notch's speaker button was turned off: the answer being spoken stops (nothing is typed).
    func stopAudio() {
        token &+= 1
        preparing = false
        speakingUntil = .distantPast
        line = nil
        player?.stop()
        stopStream()
    }

    /// The environment, the helper and a model are all there.
    var installed: Bool {
        guard let model = Self.model else { return false }
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: Self.python(for: model.engine).path) && fm.fileExists(atPath: Self.helper.path)
    }

    enum Engine { case kokoro, mlx, piper, rvc }

    /// The voices installed: folders in Voice/models holding a Piper (.onnx) or RVC (.pth) model,
    /// and each Kokoro voice ("kokoro/bm_george") in a Kokoro folder.
    static var models: [(name: String, engine: Engine)] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: modelsFolder, includingPropertiesForKeys: nil)) ?? []
        return folders.flatMap { folder -> [(name: String, engine: Engine)] in
            let files = fm.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            if files.contains(where: { $0.lastPathComponent.hasPrefix("kokoro") && $0.pathExtension == "pth" }) {
                return files.filter { $0.pathExtension == "pt" && $0.deletingLastPathComponent().lastPathComponent == "voices" }
                    .map { (folder.lastPathComponent + "/" + $0.deletingPathExtension().lastPathComponent, .kokoro) }
            }
            if files.contains(where: { $0.lastPathComponent == "voice.json" && $0.deletingLastPathComponent() == folder }) {
                return [(folder.lastPathComponent, .mlx)]
            }
            if files.contains(where: { $0.pathExtension == "onnx" }) { return [(folder.lastPathComponent, .piper)] }
            if files.contains(where: { $0.pathExtension == "pth" }) { return [(folder.lastPathComponent, .rvc)] }
            return []
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The model's folder in Voice/models, and (Kokoro) the voice in it.
    static func parts(_ name: String) -> (folder: String, voice: String?) {
        let split = name.split(separator: "/", maxSplits: 1).map(String.init)
        return (split[0], split.count > 1 ? split[1] : nil)
    }

    /// How a voice is shown in Settings: "George (British, Kokoro)", "Jarvis".
    static func label(_ name: String) -> String {
        let (folder, voice) = parts(name)
        guard let voice, voice.count > 3, voice.dropFirst(2).first == "_" else { return folder.capitalized }
        let accent = voice.hasPrefix("b") ? "British" : voice.hasPrefix("a") ? "American" : ""
        let who = voice.dropFirst(3).capitalized
        return "\(who) (\(accent.isEmpty ? "" : accent + ", ")\(folder.capitalized))"
    }

    /// The installed models, remembered for a few seconds: `models` walks every file in
    /// Voice/models (thousands, for a large model), and `model` is asked several times per reply,
    /// on the main thread (profiled in the stalls while he thought). The choice itself is read fresh;
    /// a newly installed model shows up within 10 s. Settings' list reads `models`.
    private static let modelCache = OSAllocatedUnfairLock<(at: Date, all: [(name: String, engine: Engine)])?>(initialState: nil)
    private static var cachedModels: [(name: String, engine: Engine)] {
        if let hit = modelCache.withLock({ $0 }), Date().timeIntervalSince(hit.at) < 10 { return hit.all }
        let all = models
        modelCache.withLock { $0 = (Date(), all) }
        return all
    }

    /// The chosen model, or the preferred one, or the first.
    static var model: (name: String, engine: Engine)? {
        let all = cachedModels
        let chosen = UserDefaults.standard.string(forKey: modelKey)
        return all.first { $0.name == chosen }
            ?? preferredModels.lazy.compactMap { p in all.first { $0.name == p } }.first
            ?? all.first
    }

    /// Large MLX models run in their own environment, so their packages can't clash with the rest.
    private static func python(for engine: Engine) -> URL {
        folder.appendingPathComponent(engine == .mlx ? "env-mlx/bin/python" : "env/bin/python")
    }
    private static var helper: URL { folder.appendingPathComponent("overseer_voice.py") }
    private static var scratch: URL { folder.appendingPathComponent("tmp", isDirectory: true) }

    private var token = 0
    private var player: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var helperProcess: Process?
    /// The model the running helper loaded; a different choice restarts it.
    private var helperModel: String?
    private var helperInput: FileHandle?
    private var helperReady = false
    private var readyWaiters: [CheckedContinuation<Bool, Never>] = []
    private var replyWaiters: [CheckedContinuation<[String: Any]?, Never>] = []
    private var outputBuffer = Data()
    private var idleTask: Task<Void, Never>?
    private var serial = 0
    /// Streamed replies (MLX): sentences play back to back on one node as they arrive.
    private var streamEngine: AVAudioEngine?
    private var streamNode: AVAudioPlayerNode?
    private var streamFormat: AVAudioFormat?
    private var streaming = false
    /// Parts of a streamed reply, by the stem of its output files (a cancelled reply's last part may
    /// still arrive while the next one starts).
    private var partHandlers: [String: ([String: Any]) -> Void] = [:]

    /// Speak a reply (or type it silently when the voice can't). `typed: false` (an answer to the
    /// notch) is only spoken: nothing under the Overseer, and nothing at all if it can't be.
    func say(_ markdown: String, typed: Bool = true, greeting: Bool = false) {
        self.greeting = greeting
        if typed { lastSaid = markdown }
        if !typed && !notchSpeaks { return }
        token &+= 1
        let current = token
        player?.stop()
        streamNode?.stop()
        line = nil
        speakingUntil = .distantPast
        let script = OverseerSpeechTiming.script(markdown)
        guard !script.words.isEmpty else { return }
        replying = (script, typed)
        guard enabled, installed, StarchartSound.effective(.voice) > 0 else {
            if typed { OverseerSpeech.shared.say(script: script) }
            return
        }
        preparing = true
        let began = Date()
        if Self.model?.engine == .mlx {
            sayStreamed(script, typed: typed, current: current, began: began)
            return
        }
        Task { @MainActor in
            let voiced = await withTaskGroup(of: (URL, OverseerSpeechTiming.Script)?.self) { group in
                group.addTask { await self.render(script) }
                group.addTask { try? await Task.sleep(for: Self.timeout); return nil }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            guard token == current else { return }
            preparing = false
            guard let (url, timed) = voiced else {
                Log("🗣️ voice: \(typed ? "typed silently" : "not spoken") (\(lastError ?? "timed out"))")
                if typed { OverseerSpeech.shared.say(script: script) }
                return
            }
            // The sky is still arriving: the line waits, so the voice does too.
            for _ in 0..<100 where typed && OverseerSpeech.shared.held { try? await Task.sleep(for: .milliseconds(100)) }
            guard token == current, !(!typed && !notchSpeaks), let audio = try? AVAudioPlayer(contentsOf: url) else {
                if token == current && typed { OverseerSpeech.shared.say(script: script) }
                return
            }
            audio.volume = Float(StarchartSound.effective(.voice))
            audio.prepareToPlay()
            player = audio
            let playing = audio.play()
            speakingUntil = Date().addingTimeInterval(audio.duration)
            if typed { setLine(timed, start: Date(), first: true) }
            Log("🗣️ voice: \(playing ? "speaking" : "couldn't play") \(String(format: "%.1f", audio.duration)) s, ready in \(Int(Date().timeIntervalSince(began) * 1000)) ms, last word at \(String(format: "%.1f", timed.words.last?.onset ?? 0)) s")
            scheduleIdleStop()
        }
    }

    /// A large MLX model is slow to make a whole reply, so it's spoken sentence by sentence as it's
    /// made: the Overseer starts talking once the first sentence is ready. Each part is scheduled
    /// on one player node right after the last (or, if it arrives late, as soon as it can), and the
    /// typed line is retimed as each arrives; words not spoken yet wait.
    private func sayStreamed(_ script: OverseerSpeechTiming.Script, typed: Bool, current: Int, began: Date) {
        Task { @MainActor in
            @MainActor func fail(_ why: String) {
                guard token == current else { return }
                preparing = false
                Log("🗣️ voice: \(typed ? "typed silently" : "not spoken") (\(why))")
                if typed { OverseerSpeech.shared.say(script: script) }
            }
            guard await ensureHelper(), token == current else { return fail(lastError ?? "no helper") }
            try? FileManager.default.createDirectory(at: Self.scratch, withIntermediateDirectories: true)
            clearScratch()
            serial &+= 1
            let stem = Self.scratch.appendingPathComponent("voice-\(serial)").path
            let text = script.text.hasSuffix("…") ? String(script.text.dropLast()) : script.text
            let spoken = OverseerSpeechTiming.spoken(text)
            let (parts, feed) = AsyncStream<[String: Any]>.makeStream()
            partHandlers[stem] = { feed.yield($0) }
            streaming = true
            // Only a real timeout ends the stream (cancelling the sleep, on the first part, must not).
            let timeout = Task { if (try? await Task.sleep(for: Self.timeout)) != nil { feed.finish() } }
            Task { @MainActor in
                // The Starchart in front: after the first sentence the helper yields the GPU to it
                // (otherwise its zooms drop frames while the voice is being made).
                _ = await self.request(["text": spoken.text, "out": stem + ".wav", "stream": true,
                                        "yield": self.windowActive])
                feed.finish()
            }
            defer {
                partHandlers[stem] = nil
                timeout.cancel()
            }
            var known: [Int: [Double]] = [:]
            var count = 0, end = 0.0, playing = false, playStart = Date(), queued = false
            var lastTimed: OverseerSpeechTiming.Script?
            @MainActor func retime() -> OverseerSpeechTiming.Script? {
                guard count > 0 || !known.isEmpty else { return nil }
                let sentences = (0..<max(count, (known.keys.max() ?? 0) + 1)).map { known[$0] ?? [OverseerSpeechTiming.pending] }
                let markers = OverseerSpeechTiming.sentenceMarkers(spoken.text, sentences: sentences, parts: true)
                let onsets = OverseerSpeechTiming.wordOnsets(script, markers: markers.map {
                    (spoken.map[min(max(0, $0.location), spoken.map.count - 1)], $0.seconds)
                })
                let waiting = onsets.firstIndex { ($0 ?? 0) >= OverseerSpeechTiming.pending }
                let timed = OverseerSpeechTiming.voiced(script, onsets: onsets, duration: end, pendingFrom: waiting)
                lastTimed = timed
                return timed
            }
            @MainActor func startPlaying(_ node: AVAudioPlayerNode, _ timed: OverseerSpeechTiming.Script) async -> Bool {
                preparing = false
                // The sky is still arriving: the line waits, so the voice does too.
                for _ in 0..<100 where typed && OverseerSpeech.shared.held { try? await Task.sleep(for: .milliseconds(100)) }
                guard token == current, !(!typed && !notchSpeaks) else { return false }
                node.volume = Float(StarchartSound.effective(.voice))
                node.play()
                playing = true
                playStart = Date()
                speakingUntil = playStart.addingTimeInterval(end)
                if typed { setLine(timed, start: playStart, first: true) }
                Log("🗣️ voice: speaking (sentence by sentence), started in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
                return true
            }
            // Where each sentence starts (its first piece, for the streamed first sentence).
            var sentenceStart: [Int: Double] = [:]
            for await part in parts {
                timeout.cancel()
                guard token == current else { break }
                guard let index = part["part"] as? Int, let path = part["out"] as? String else { continue }
                // The first sentence arrives in ~1 s pieces ("chunk", with estimated word timing),
                // then a timing-only message with the real timing once all of it is made.
                let piece = part["chunk"] != nil
                count = max(count, part["of"] as? Int ?? 0)
                if part["timing"] as? Bool == true {
                    let base = sentenceStart[index] ?? 0
                    known[index] = ((part["words"] as? [Any]) ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }.map { $0 + base }
                    if let timed = retime() {
                        if playing { if typed { setLine(timed, start: playStart, first: false) } }
                        else if end >= max(Self.lead, ((part["next"] as? NSNumber)?.doubleValue ?? 0) * Self.makeRate) || index + 1 >= count {
                            if queued, let node = streamNode { guard await startPlaying(node, timed) else { break } }
                        }
                    }
                    continue
                }
                guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
                      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                      (try? file.read(into: buffer)) != nil else { continue }
                guard let node = queued ? streamNode : streamNode(for: file.processingFormat) else { break }
                queued = true
                let rate = file.processingFormat.sampleRate
                // Right after the last part, or as soon as it can if it's late.
                var start = end
                if playing, let now = node.lastRenderTime.flatMap({ node.playerTime(forNodeTime: $0) }) {
                    start = max(end, Double(now.sampleTime) / now.sampleRate + 0.05)
                    if start > end + 0.01 {
                        Log("🗣️ voice: sentence \(index + 1) arrived late, a \(Int((start - end) * 1000)) ms pause")
                    }
                }
                // Played from memory: a file read on the audio thread can stall (and click) when
                // the Mac is short of memory.
                node.scheduleBuffer(buffer, at: playing ? AVAudioTime(sampleTime: AVAudioFramePosition(start * rate), atRate: rate) : nil,
                                    options: [], completionHandler: nil)
                end = start + Double(file.length) / rate
                if sentenceStart[index] == nil { sentenceStart[index] = start }
                // A piece's words are an estimate until the timing message replaces them.
                if let words = part["words"] as? [Any], !piece || known[index] == nil {
                    known[index] = words.compactMap { ($0 as? NSNumber)?.doubleValue }.map { $0 + (sentenceStart[index] ?? start) }
                }
                guard let timed = retime() else { continue }
                if !playing, piece {
                    // A piece: start once the helper says the rest of this sentence and the next one
                    // will be made before what's in hand runs out ("go"); otherwise keep queuing.
                    if part["go"] as? Bool == true, end >= Self.pieceLead {
                        guard await startPlaying(node, timed) else { break }
                    }
                } else if !playing {
                    // A short first sentence ("Welcome back.") plays out before the next is made:
                    // he starts once there's `lead` seconds of speech in hand, and enough to cover
                    // making the next part (the helper's "next" estimate; a long one took 8 s), or
                    // it's all made, so there's no pause mid-reply. Until then the parts queue.
                    let next = (part["next"] as? NSNumber)?.doubleValue ?? 0
                    guard end >= max(Self.lead, next * Self.makeRate) || index + 1 >= count else { continue }
                    guard await startPlaying(node, timed) else { break }
                } else {
                    speakingUntil = playStart.addingTimeInterval(end)
                    if typed { setLine(timed, start: playStart, first: false) }
                }
            }
            // Every part made (or the rest failed) before the lead was reached: play what there is.
            if !playing, queued, token == current, let node = streamNode, let timed = lastTimed {
                _ = await startPlaying(node, timed)
            }
            guard token == current else { return }
            streaming = false
            if !playing { return fail(lastError ?? "timed out") }
            Log("🗣️ voice: spoke \(String(format: "%.1f", end)) s in \(known.count) of \(count) sentences")
            scheduleIdleStop()
            releaseOutputWhenDone()
        }
    }

    /// One engine and player node for streamed replies, (re)connected for the parts' format; reset
    /// (nothing queued) for each new reply.
    private func streamNode(for format: AVAudioFormat) -> AVAudioPlayerNode? {
        releaseTask?.cancel()
        if let node = streamNode, let engine = streamEngine, engine.isRunning, streamFormat == format {
            node.stop()
            return node
        }
        streamEngine?.stop()
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { lastError = "the audio output couldn't start"; return nil }
        streamEngine = engine; streamNode = node; streamFormat = format
        return node
    }

    /// The audio output is switched off a few seconds after he stops talking. Left running, the
    /// engine kept the Mac's audio hardware awake and its I/O thread waking ~100 times a second
    /// until the app quit; starting it again for the next reply takes a few milliseconds.
    private var releaseTask: Task<Void, Never>?
    static let releaseAfter: Double = 4

    private func releaseOutputWhenDone() {
        releaseTask?.cancel()
        // A new reply cancels this when it takes the output (streamNode(for:)).
        releaseTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let wait = max(0, self.speakingUntil.timeIntervalSinceNow) + Self.releaseAfter
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                if self.streaming || self.speakingUntil > Date() { continue }
                guard let engine = self.streamEngine else { return }
                self.streamNode?.stop()
                engine.stop()
                self.streamEngine = nil; self.streamNode = nil; self.streamFormat = nil
                Log("🗣️ voice: audio output released")
                return
            }
        }
    }

    /// A streamed reply stops: its audio, and the helper (so the next reply isn't queued behind it).
    private func stopStream() {
        streamNode?.stop()
        releaseOutputWhenDone()
        guard streaming, let input = helperInput, var line = try? JSONSerialization.data(withJSONObject: ["cancel": true]) else { return }
        streaming = false
        line.append(0x0A)
        try? input.write(contentsOf: line)
    }

    /// The last line said under the Overseer, for the replay button by the conversation tab.
    private(set) var lastSaid: String?

    /// Say the last line again (voice and typing).
    func replay() {
        guard let lastSaid else { return }
        noteAsk(fromNotch: false)
        say(lastSaid)
    }

    /// The reply being said, so hush can show all of it (it may not be typed yet).
    private var replying: (script: OverseerSpeechTiming.Script, typed: Bool)?

    /// Talking, about to, or still typing.
    var isTalking: Bool {
        preparing || speakingUntil > Date()
            || OverseerSpeech.shared.speaking(at: Date().timeIntervalSinceReferenceDate)
    }

    /// Esc, or a click on the Overseer: he stops talking and the rest of the reply appears at once
    /// (a long answer runs for a minute or more). False when there was nothing to stop.
    @discardableResult func hush() -> Bool {
        guard isTalking else { return false }
        stopAudio()
        if let replying, replying.typed, OverseerSpeech.shared.script?.text != replying.script.text {
            OverseerSpeech.shared.say(script: replying.script)
        }
        OverseerSpeech.shared.finishNow()
        Log("🗣️ voice: hushed")
        return true
    }

    /// A new message from the user: the reply's line and voice stop.
    func stop() {
        token &+= 1
        preparing = false
        speakingUntil = .distantPast
        line = nil
        player?.stop()
        stopStream()
        OverseerSpeech.shared.clear()
    }

    /// The Starchart is on screen: load the models now, so the first reply isn't slowed.
    func warm() {
        // A large MLX voice (about 3 GB) isn't loaded ahead: on a 16 GB Mac, holding it just in case
        // pushed other apps into swap. It loads with the first reply (about 3 s more), then stays
        // until 3 idle minutes pass.
        guard enabled, installed, Self.model?.engine != .mlx else { return }
        Task { _ = await ensureHelper() }
    }

    // MARK: Speech engine → voice model

    private func render(_ script: OverseerSpeechTiming.Script) async -> (URL, OverseerSpeechTiming.Script)? {
        try? FileManager.default.createDirectory(at: Self.scratch, withIntermediateDirectories: true)
        clearScratch()
        serial &+= 1
        let source = Self.scratch.appendingPathComponent("tts-\(serial).caf")
        let output = Self.scratch.appendingPathComponent("voice-\(serial).wav")
        let typed = script.text.hasSuffix("…") ? String(script.text.dropLast()) : script.text
        let spoken = OverseerSpeechTiming.spoken(typed)
        if let model = Self.model, model.engine == .piper || model.engine == .kokoro || model.engine == .mlx {
            guard await ensureHelper() else { return nil }
            var body: [String: Any] = ["text": spoken.text, "out": output.path]
            if let voice = Self.parts(model.name).voice { body["voice"] = voice }
            guard let reply = await request(body), reply["ok"] as? Bool == true else {
                lastError = "the voice model couldn't speak the reply"
                return nil
            }
            let seconds = (reply["seconds"] as? Double) ?? 0
            let sentences = (reply["sentences"] as? [[Any]])?.map { $0.compactMap { ($0 as? NSNumber)?.doubleValue } } ?? []
            let markers = OverseerSpeechTiming.sentenceMarkers(spoken.text, sentences: sentences, parts: model.engine == .mlx)
            guard !markers.isEmpty else {
                // No word timings: the reply's own pace, stretched to the audio.
                let scale = script.duration > 0 ? seconds / script.duration : 1
                return (output, OverseerSpeechTiming.voiced(script, onsets: script.words.map { $0.onset * scale }, duration: seconds))
            }
            let onsets = OverseerSpeechTiming.wordOnsets(script, markers: markers.map {
                (spoken.map[min(max(0, $0.location), spoken.map.count - 1)], $0.seconds)
            })
            return (output, OverseerSpeechTiming.voiced(script, onsets: onsets, duration: seconds))
        }
        guard let (markers, frameSeconds) = await synthesize(spoken.text, to: source) else {
            lastError = "the speech engine gave no audio"
            return nil
        }
        guard await ensureHelper() else { return nil }
        guard let reply = await request(["in": source.path, "out": output.path, "pitch": Self.pitch]),
              reply["ok"] as? Bool == true else {
            lastError = "the voice model couldn't convert the speech"
            return nil
        }
        let seconds = (reply["seconds"] as? Double) ?? 0
        // Marker locations are in the spoken text: mapped back to the typed text's words.
        let onsets = OverseerSpeechTiming.wordOnsets(script, markers: markers.map {
            (spoken.map[min(max(0, $0.location), spoken.map.count - 1)], $0.sample * frameSeconds)
        })
        return (output, OverseerSpeechTiming.voiced(script, onsets: onsets, duration: seconds))
    }

    /// The speech engine into a file, with its word markers (UTF-16 location, sample frame).
    /// The engine works in chunks and sends an empty buffer after each one, not only at the end:
    /// it has finished once the last word has been marked and an empty buffer follows, or when
    /// nothing more arrives for `chunkGap` after one.
    private func synthesize(_ text: String, to url: URL) async -> ([(location: Int, sample: Double)], Double)? {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.daniel
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
        let lastWord = trimmed.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards).location
        let lastWordStart = lastWord == NSNotFound ? 0 : lastWord + 1
        final class Collect {
            var file: AVAudioFile?; var markers: [(Int, Double)] = []; var rate = 0.0; var bytesPerFrame = 4.0
            var done = false; var lastMarked = -1; var generation = 0
            /// Bytes written so far, and where the current chunk began: the engine's marker
            /// offsets restart at zero with each chunk, so they're added to the chunk's start.
            var written = 0.0; var chunkStart = 0.0; var lastSample = 0.0
        }
        let box = Collect()
        return await withCheckedContinuation { (continuation: CheckedContinuation<([(location: Int, sample: Double)], Double)?, Never>) in
            func finish() {
                guard !box.done else { return }
                box.done = true
                let ok = box.file != nil && box.rate > 0
                box.file = nil   // closes it
                continuation.resume(returning: ok ? (box.markers.map { (location: $0.0, sample: $0.1 / box.bytesPerFrame) }, 1 / box.rate) : nil)
            }
            synthesizer.write(utterance, toBufferCallback: { buffer in
                guard !box.done else { return }
                box.generation &+= 1
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    box.chunkStart = box.written
                    if box.lastMarked >= lastWordStart { finish(); return }
                    let generation = box.generation
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.chunkGap) {
                        if box.generation == generation { finish() }
                    }
                    return
                }
                if box.file == nil {
                    box.rate = pcm.format.sampleRate
                    box.bytesPerFrame = Double(max(1, pcm.format.streamDescription.pointee.mBytesPerFrame))
                    box.file = try? AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                                commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                try? box.file?.write(from: pcm)
                box.written += Double(pcm.frameLength) * box.bytesPerFrame
            }, toMarkerCallback: { markers in
                for m in markers where m.mark == .word {
                    var at = box.chunkStart + Double(m.byteSampleOffset)
                    // A marker that goes backwards belongs to a chunk whose start we missed.
                    if at + 0.05 * box.rate * box.bytesPerFrame < box.lastSample {
                        box.chunkStart = box.written; at = box.chunkStart + Double(m.byteSampleOffset)
                    }
                    box.lastSample = max(box.lastSample, at)
                    box.markers.append((m.textRange.location, at))
                    box.lastMarked = max(box.lastMarked, m.textRange.location)
                }
            })
        }
    }

    // MARK: The helper

    private func ensureHelper() async -> Bool {
        if let running = helperModel, running != Self.model.map({ Self.parts($0.name).folder }) { stopHelper() }
        if helperReady, helperProcess?.isRunning == true { return true }
        if helperProcess == nil || helperProcess?.isRunning != true { launchHelper() }
        guard helperProcess != nil else { return false }
        return await withCheckedContinuation { readyWaiters.append($0) }
    }

    private func launchHelper() {
        let process = Process()
        process.executableURL = Self.python(for: Self.model?.engine ?? .piper)
        guard let model = Self.model else { lastError = "no voice model installed"; return }
        let folder = Self.parts(model.name).folder
        helperModel = folder
        process.arguments = ["-I", Self.helper.path, Self.modelsFolder.appendingPathComponent(folder).path]
        // Offline: the helper never reaches the network.
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin",
                               "PYTORCH_ENABLE_MPS_FALLBACK": "1", "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1",
                               "TOKENIZERS_PARALLELISM": "false"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        let log = Self.folder.appendingPathComponent("helper.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        process.standardError = (try? FileHandle(forWritingTo: log)) ?? FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            Task { @MainActor in OverseerVoice.shared.received(data) }
        }
        process.terminationHandler = { ended in
            Task { @MainActor in OverseerVoice.shared.helperEnded(ended) }
        }
        do {
            try process.run()
            helperProcess = process
            helperInput = input.fileHandleForWriting
            helperReady = false
        } catch {
            lastError = "the voice helper couldn't start"
            helperProcess = nil
        }
    }

    private func received(_ data: Data) {
        guard !data.isEmpty else { return }
        outputBuffer.append(data)
        while let newline = outputBuffer.firstIndex(of: 0x0A) {
            let line = outputBuffer[outputBuffer.startIndex..<newline]
            outputBuffer.removeSubrange(outputBuffer.startIndex...newline)
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if json["part"] != nil {
                let out = json["out"] as? String ?? ""
                partHandlers.first { out.hasPrefix($0.key) }?.value(json)
            } else if json["ready"] as? Bool == true {
                helperReady = true
                let waiters = readyWaiters; readyWaiters = []
                waiters.forEach { $0.resume(returning: true) }
            } else if !replyWaiters.isEmpty {
                replyWaiters.removeFirst().resume(returning: json)
            }
        }
    }

    /// Only the current helper's end counts (a replaced one may end later).
    private func helperEnded(_ process: Process?) {
        guard process === helperProcess else { return }
        helperProcess = nil
        helperModel = nil
        helperInput = nil
        helperReady = false
        helperWarmed = false
        let ready = readyWaiters; readyWaiters = []
        ready.forEach { $0.resume(returning: false) }
        let replies = replyWaiters; replyWaiters = []
        replies.forEach { $0.resume(returning: nil) }
    }

    private func request(_ body: [String: Any]) async -> [String: Any]? {
        guard let input = helperInput, var line = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        line.append(0x0A)
        return await withCheckedContinuation { continuation in
            replyWaiters.append(continuation)
            do { try input.write(contentsOf: line) } catch {
                if !replyWaiters.isEmpty { replyWaiters.removeLast().resume(returning: nil) }
            }
        }
    }

    /// Another model was chosen: the running helper ends, and the next reply starts the new one.
    private func stopHelper() {
        helperInput?.closeFile()
        helperProcess?.terminate()
        helperEnded(helperProcess)
    }

    private func scheduleIdleStop() {
        idleTask?.cancel()
        idleTask = Task { @MainActor in
            try? await Task.sleep(for: Self.model?.engine == .mlx ? Self.idleStopLarge : Self.idleStop)
            guard !Task.isCancelled else { return }
            helperInput?.closeFile()   // the helper ends when its input closes
        }
    }

    /// Old audio from earlier replies.
    private func clearScratch() {
        let fm = FileManager.default
        let old = Date().addingTimeInterval(-120)
        for url in (try? fm.contentsOfDirectory(at: Self.scratch, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if date < old { try? fm.removeItem(at: url) }
        }
    }
}

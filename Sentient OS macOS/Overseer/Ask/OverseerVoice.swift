//
//  OverseerVoice.swift
//  Sentient OS macOS
//
//  Ask the Overseer, step 5: the Overseer speaks its replies. A reply is spoken by macOS's speech
//  engine (a male English voice, Daniel), which also reports when each word starts; the audio
//  is then turned into the user's own voice model (RVC v2) by a local helper,
//  Scripts/overseer_voice/overseer_voice.py, kept running so its models stay loaded. Conversion
//  keeps timing, so the typing under the Overseer and its talking flashes are retimed to the real
//  audio (OverseerSpeechTiming.voiced) and start the moment it plays.
//  Everything stays on this Mac: the helper runs offline from
//  ~/Library/Application Support/SentientOS/Voice (set up by Scripts/overseer_voice/setup.sh).
//  No voice model ships with the fork. Off, not set up, muted (the Starchart's volume) or too
//  slow (over `timeout`), the reply is typed as before, without sound.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md (The voice)
//

import AVFoundation
import Foundation

@MainActor @Observable
final class OverseerVoice {
    static let shared = OverseerVoice()
    /// Settings → Sidekick → Ask the Overseer → Speak replies.
    static let enabledKey = "overseer.voice"
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SentientOS/Voice", isDirectory: true)
    /// The speech engine's voice: male, so the pitch suits a male voice model.
    static let sourceVoice = "com.apple.voice.compact.en-GB.Daniel"
    /// Longest wait for the voice before the reply is typed silently instead.
    static let timeout: Duration = .seconds(15)
    /// The helper is stopped after this long without speaking (it holds about 1 GB).
    static let idleStop: Duration = .seconds(15 * 60)
    /// Silence after an empty buffer that means the speech engine has really finished.
    static let chunkGap: TimeInterval = 0.8
    /// Semitones the voice model sings above the speech engine (higher is brighter).
    static let pitch = 4.0

    /// Being prepared (speech engine, then conversion): the Overseer shows it's thinking.
    private(set) var preparing = false
    private(set) var lastError: String?

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    /// The environment, the helper and a model are all there.
    var installed: Bool {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: Self.python.path), fm.fileExists(atPath: Self.helper.path) else { return false }
        let model = Self.folder.appendingPathComponent("model", isDirectory: true)
        let found = fm.enumerator(at: model, includingPropertiesForKeys: nil)?.contains {
            ($0 as? URL)?.pathExtension == "pth"
        }
        return found ?? false
    }

    private static var python: URL { folder.appendingPathComponent("env/bin/python") }
    private static var helper: URL { folder.appendingPathComponent("overseer_voice.py") }
    private static var scratch: URL { folder.appendingPathComponent("tmp", isDirectory: true) }

    private var token = 0
    private var player: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var helperProcess: Process?
    private var helperInput: FileHandle?
    private var helperReady = false
    private var readyWaiters: [CheckedContinuation<Bool, Never>] = []
    private var replyWaiters: [CheckedContinuation<[String: Any]?, Never>] = []
    private var outputBuffer = Data()
    private var idleTask: Task<Void, Never>?
    private var serial = 0

    /// Speak a reply (or type it silently when the voice can't).
    func say(_ markdown: String) {
        token &+= 1
        let current = token
        player?.stop()
        let script = OverseerSpeechTiming.script(markdown)
        guard !script.words.isEmpty else { return }
        guard enabled, installed, StarchartSound.storedVolume() > 0 else {
            OverseerSpeech.shared.say(script: script)
            return
        }
        preparing = true
        let began = Date()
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
                Log("🗣️ voice: typed silently (\(lastError ?? "timed out"))")
                OverseerSpeech.shared.say(script: script)
                return
            }
            // The sky is still arriving: the line waits, so the voice does too.
            for _ in 0..<100 where OverseerSpeech.shared.held { try? await Task.sleep(for: .milliseconds(100)) }
            guard token == current, let audio = try? AVAudioPlayer(contentsOf: url) else {
                if token == current { OverseerSpeech.shared.say(script: script) }
                return
            }
            audio.volume = Float(StarchartSound.storedVolume())
            audio.prepareToPlay()
            player = audio
            OverseerSpeech.shared.say(script: timed)
            let playing = audio.play()
            Log("🗣️ voice: \(playing ? "speaking" : "couldn't play") \(String(format: "%.1f", audio.duration)) s, ready in \(Int(Date().timeIntervalSince(began) * 1000)) ms, last word at \(String(format: "%.1f", timed.words.last?.onset ?? 0)) s")
            scheduleIdleStop()
        }
    }

    /// A new message from the user: the reply's line and voice stop.
    func stop() {
        token &+= 1
        preparing = false
        player?.stop()
        OverseerSpeech.shared.clear()
    }

    /// The Starchart is on screen: load the models now, so the first reply isn't slowed.
    func warm() {
        guard enabled, installed else { return }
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
        utterance.voice = AVSpeechSynthesisVoice(identifier: Self.sourceVoice)
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("en") && $0.gender == .male }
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
        if helperReady, helperProcess?.isRunning == true { return true }
        if helperProcess == nil || helperProcess?.isRunning != true { launchHelper() }
        guard helperProcess != nil else { return false }
        return await withCheckedContinuation { readyWaiters.append($0) }
    }

    private func launchHelper() {
        let process = Process()
        process.executableURL = Self.python
        process.arguments = ["-I", Self.helper.path, Self.folder.appendingPathComponent("model").path]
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
        process.terminationHandler = { _ in
            Task { @MainActor in OverseerVoice.shared.helperEnded() }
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
            if json["ready"] as? Bool == true {
                helperReady = true
                let waiters = readyWaiters; readyWaiters = []
                waiters.forEach { $0.resume(returning: true) }
            } else if !replyWaiters.isEmpty {
                replyWaiters.removeFirst().resume(returning: json)
            }
        }
    }

    private func helperEnded() {
        helperProcess = nil
        helperInput = nil
        helperReady = false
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

    private func scheduleIdleStop() {
        idleTask?.cancel()
        idleTask = Task { @MainActor in
            try? await Task.sleep(for: Self.idleStop)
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

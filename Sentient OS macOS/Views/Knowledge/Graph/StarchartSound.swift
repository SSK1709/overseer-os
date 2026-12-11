//
//  StarchartSound.swift
//  Sentient OS macOS
//
//  The Starchart's sound design. Entering plays the zoom-in sweep and the arrival together and
//  starts the background music; leaving plays the exit and fades the music out. Zooming into and
//  out of a solar system, a note that needs the user (it pulses), opening, marking (⌘-click),
//  deselecting and hovering bodies each have their own sound. The music pauses while Sentient is in the
//  background. Three volumes, each remembered (sliders that cascade down from the speaker button):
//  the music, the effects, and the Overseer's voice (OverseerVoice reads its own). The speaker
//  button itself mutes all three (`volume`, 0 or 1); 0 anywhere is silent.
//
//  Nothing here blocks the main thread (it runs every frame of the sky). The cues are decoded once
//  into PCM buffers and played through an AVAudioEngine whose player nodes are already attached and
//  connected, so a play is a buffer schedule. Starting audio hardware is slow (an AVAudioPlayer's
//  first play() blocked for ~210 ms on the entrance frame), so every audio call runs on one serial
//  queue, and the engine is woken when the Starchart opens (before its graph has loaded) and
//  stopped a few seconds after it closes, when the app goes to the background, and after 20 s
//  without a sound (the next sound starts it again), so it never holds the audio hardware awake
//  for nothing. The music streams from its file through an AVAudioPlayer, also
//  driven only from that queue.
//  Files: Views/Knowledge/Graph/Sounds/ (bundled). Called from NightSkyModel and NightSkyView.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import AVFoundation
import AppKit

@MainActor
final class StarchartSound {
    static let shared = StarchartSound()
    static let mutedKey = "starchart.soundMuted"      // before the slider: on or off
    static let volumeKey = "starchart.volume"

    nonisolated enum Cue: String, CaseIterable, Sendable {
        case zoomEnter = "UIStarchartZoomEnterRedux"
        case enter = "UIStarchartEnterRedux"
        case exit = "UIStarchartExitRedux"
        case zoomIn = "UIStarchartGalaxyZoomInRedux"
        case zoomOut = "UIStarchartGalaxyZoomOutRedux"
        case nextNode = "UIStarchartNextNodeRedux"
        case select = "UIStarchartPlanetTeleportRedux"
        case mark = "UIStarchartClickNodeRedux"   // ⌘/⇧-click selects a body
        case deselect = "UIStarchartPlanetDeselect"
        case hover = "UIStarchartPlanetHoverRedux"
        case obelisk = "ArchonShardEphemeraShowA"  // clicking the obelisk opens its panel

        var volume: Float {
            switch self {
            case .hover: 0.22
            case .deselect: 0.5
            case .select, .nextNode, .obelisk: 0.6
            case .mark: 0.5
            default: 0.7
            }
        }

        /// The shortest gap between two plays (hover fires on every new body under the pointer).
        var minimumGap: TimeInterval { self == .hover ? 0.09 : 0.05 }

        /// Voices per cue, so quick repeats overlap instead of cutting each other off.
        /// nextNode is 2 s long and sounds on every heartbeat (about every second), so two overlap.
        var voices: Int {
            switch self {
            case .hover: 3
            case .nextNode: 2
            default: 1
            }
        }
    }

    nonisolated static let loopName = "UIStarchartLoopRedux"
    nonisolated static let loopVolume: Float = 0.32

    /// Everything that touches audio objects lives here and runs on `queue` only.
    private let audio = Audio()
    private var lastPlayed: [Cue: Date] = [:]
    private var wantsLoop = false
    private var loopGeneration = 0
    private var preloaded = false
    private var sleepGeneration = 0
    /// The Starchart is open (between wake and sleepSoon).
    private var awake = false
    /// No sound for this long with no music playing, in front: the engine stops (the next sound
    /// starts it again). Left running, it held the audio hardware awake (headphones too) for as
    /// long as the Starchart was open, the app in the background included.
    static let idleStop: TimeInterval = 20
    private var observers: [NSObjectProtocol] = []

    /// The three things with their own volume.
    nonisolated enum Channel: String, CaseIterable, Sendable {
        case music, effects, voice
        var key: String { "starchart.volume.\(rawValue)" }
        var title: String {
            switch self {
            case .music: "Music"
            case .effects: "Effects"
            case .voice: "Overseer"
            }
        }
        var symbol: String {
            switch self {
            case .music: "music.note"
            case .effects: "sparkles"
            case .voice: "waveform"
            }
        }
    }

    /// The speaker button: 1 = sound on, 0 = everything muted. (Before the three sliders this was
    /// the one volume, 0…1; `migrate` carries that level into each channel.)
    var volume: Double {
        get { Self.storedVolume() }
        set {
            let wasMusic = Self.effective(.music) > 0
            UserDefaults.standard.set(min(max(newValue, 0), 1), forKey: Self.volumeKey)
            apply(musicWasOn: wasMusic)
        }
    }

    /// One channel's own level, 0…1.
    func setLevel(_ channel: Channel, _ value: Double) {
        let wasMusic = Self.effective(.music) > 0
        UserDefaults.standard.set(min(max(value, 0), 1), forKey: channel.key)
        apply(musicWasOn: wasMusic)
    }

    /// The cues' mixer and the music follow the levels now (the voice reads its own).
    private func apply(musicWasOn: Bool) {
        let fx = Float(Self.effective(.effects)), music = Float(Self.effective(.music))
        audio.run { a in
            a.setLevel(fx)
            a.musicLevel = music
            if fx <= 0 { a.stopAllCues() }
            if music <= 0 { a.loop?.stop() }
            else if let loop = a.loop, loop.isPlaying { loop.setVolume(StarchartSound.loopVolume * music, fadeDuration: 0.12) }
        }
        if music > 0, !musicWasOn, wantsLoop { resumeLoop() }
    }

    var muted: Bool { volume <= 0 }

    /// The speaker button's state, 0 (muted) or 1.
    nonisolated static func storedVolume(_ defaults: UserDefaults = .standard) -> Double {
        migrate(defaults)
        if defaults.object(forKey: volumeKey) != nil { return min(max(defaults.double(forKey: volumeKey), 0), 1) }
        return defaults.bool(forKey: mutedKey) ? 0 : 1
    }

    /// A channel's slider, 0…1.
    nonisolated static func level(_ channel: Channel, _ defaults: UserDefaults = .standard) -> Double {
        migrate(defaults)
        guard defaults.object(forKey: channel.key) != nil else { return 1 }
        return min(max(defaults.double(forKey: channel.key), 0), 1)
    }

    /// What a channel actually plays at: its slider, unless the speaker button has muted it all.
    nonisolated static func effective(_ channel: Channel, _ defaults: UserDefaults = .standard) -> Double {
        storedVolume(defaults) > 0 ? level(channel, defaults) : 0
    }

    /// Once: the single volume from before becomes each channel's level, and the speaker button on
    /// (or muted, if it was 0, with the channels at full for when it's turned back on).
    nonisolated static func migrate(_ defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: Channel.music.key) == nil else { return }
        let old: Double = defaults.object(forKey: volumeKey) != nil
            ? min(max(defaults.double(forKey: volumeKey), 0), 1)
            : (defaults.bool(forKey: mutedKey) ? 0 : 1)
        for channel in Channel.allCases { defaults.set(old > 0 ? old : 1, forKey: channel.key) }
        defaults.set(old > 0 ? 1.0 : 0.0, forKey: volumeKey)
    }

    private init() {
        let center = NotificationCenter.default
        // In the background the music fades and stops and the engine stops with it; back in
        // front (the Starchart still open), both start again.
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let sound = StarchartSound.shared
                sound.fadeLoop(to: 0, pauseAfter: true)
                sound.stopEngineLater(after: 1.5)
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let sound = StarchartSound.shared
                guard sound.awake else { return }
                sound.sleepGeneration += 1
                sound.audio.run { $0.startEngine() }
                if sound.wantsLoop { sound.resumeLoop() }
                sound.stopEngineLater(after: Self.idleStop)
            }
        })
    }

    /// Decode every cue and open the music, off the main thread. Called when the Knowledge window
    /// mounts; safe to call again.
    func preload() {
        guard !preloaded else { return }
        preloaded = true
        let fx = Float(Self.effective(.effects)), music = Float(Self.effective(.music))
        audio.run { $0.setLevel(fx); $0.musicLevel = music; $0.load() }
    }

    /// The Starchart is opening: start the audio hardware now, so the entrance plays on time.
    func wake() {
        sleepGeneration += 1
        awake = true
        preload()
        audio.run { $0.startEngine() }
        stopEngineLater(after: Self.idleStop)
    }

    /// Stop the engine after `delay` unless a sound needs it by then (each sound and wake pushes it
    /// back). The music has its own player, so it doesn't need the engine.
    private func stopEngineLater(after delay: TimeInterval) {
        sleepGeneration += 1
        let generation = sleepGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.sleepGeneration == generation else { return }
                self.audio.run { $0.stopEngine() }
            }
        }
    }

    /// The Starchart closed: let the exit sound and the music's fade finish, then pause the engine.
    func sleepSoon() {
        awake = false
        sleepGeneration += 1
        let generation = sleepGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.sleepGeneration == generation, !self.wantsLoop else { return }
                self.audio.run { $0.stopEngine() }
            }
        }
    }

    func play(_ cue: Cue) {
        guard Self.effective(.effects) > 0 else { return }
        let now = Date()
        if let last = lastPlayed[cue], now.timeIntervalSince(last) < cue.minimumGap { return }
        lastPlayed[cue] = now
        audio.run { $0.play(cue) }
        stopEngineLater(after: Self.idleStop)
    }

    /// Start (or keep) the background music, fading in.
    func startLoop() {
        wantsLoop = true
        resumeLoop()
    }

    /// Fade the music out and stop it.
    func stopLoop() {
        wantsLoop = false
        fadeLoop(to: 0, pauseAfter: true)
    }

    private func resumeLoop() {
        guard Self.effective(.music) > 0, NSApp.isActive else { return }
        loopGeneration += 1
        audio.run { a in
            guard let loop = a.loop else { return }
            if !loop.isPlaying { loop.volume = 0; loop.play() }
            loop.setVolume(Self.loopVolume * a.musicLevel, fadeDuration: 1.6)
        }
    }

    private func fadeLoop(to volume: Float, pauseAfter: Bool) {
        loopGeneration += 1
        let generation = loopGeneration
        let fade: TimeInterval = 1.2
        audio.run { a in
            guard let loop = a.loop, loop.isPlaying else { return }
            loop.setVolume(volume, fadeDuration: fade)
        }
        guard pauseAfter else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.05) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.loopGeneration == generation else { return }
                // Stopped, not paused (a paused player can keep its audio stream open); it keeps
                // its place, and play() picks up from there.
                self.audio.run { $0.loop?.stop() }
            }
        }
    }

    // MARK: The audio side (serial queue only)

    nonisolated private final class Audio: @unchecked Sendable {
        private let queue = DispatchQueue(label: "starchart.sound", qos: .userInitiated)
        private let engine = AVAudioEngine()
        private var buffers: [Cue: AVAudioPCMBuffer] = [:]
        private var nodes: [Cue: [AVAudioPlayerNode]] = [:]
        private var nextVoice: [Cue: Int] = [:]
        private(set) var loop: AVAudioPlayer?
        private var loaded = false
        /// The effects' volume, 0…1 (the cues' mixer).
        private(set) var level: Float = 1
        /// The music's volume, 0…1 (times loopVolume).
        var musicLevel: Float = 1

        nonisolated func setLevel(_ value: Float) {
            level = value
            engine.mainMixerNode.outputVolume = value
        }

        /// Run `work` on the audio queue (never blocks the caller).
        nonisolated func run(_ work: @escaping @Sendable (Audio) -> Void) {
            queue.async { work(self) }
        }

        nonisolated func load() {
            guard !loaded else { return }
            loaded = true
            for cue in Cue.allCases {
                guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav"),
                      let file = try? AVAudioFile(forReading: url),
                      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                      (try? file.read(into: buffer)) != nil else { continue }
                buffers[cue] = buffer
                nodes[cue] = (0..<cue.voices).map { _ in
                    let node = AVAudioPlayerNode()
                    engine.attach(node)
                    engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
                    return node
                }
            }
            // Played from memory (the 4 MB file, decoded as it plays): streamed from disk, its reads
            // starved while the voice model loaded, and the music ticked like a Geiger counter.
            if let url = Bundle.main.url(forResource: StarchartSound.loopName, withExtension: "m4a"),
               let data = try? Data(contentsOf: url), let player = try? AVAudioPlayer(data: data) {
                player.numberOfLoops = -1
                player.volume = 0
                player.prepareToPlay()
                loop = player
            }
        }

        nonisolated func startEngine() {
            load()
            guard !engine.isRunning else { return }
            engine.prepare()
            try? engine.start()
        }

        /// Stops the engine and lets the audio hardware go (paused, it can stay claimed).
        nonisolated func stopEngine() {
            stopAllCues()
            if engine.isRunning { engine.stop() }
        }

        nonisolated func play(_ cue: Cue) {
            startEngine()
            guard let buffer = buffers[cue], let pool = nodes[cue], !pool.isEmpty else { return }
            let index = (nextVoice[cue] ?? 0) % pool.count
            nextVoice[cue] = index + 1
            let node = pool[index]
            node.stop()
            node.volume = cue.volume
            node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            node.play()
        }

        nonisolated func stopAllCues() {
            nodes.values.flatMap { $0 }.forEach { $0.stop() }
        }
    }
}

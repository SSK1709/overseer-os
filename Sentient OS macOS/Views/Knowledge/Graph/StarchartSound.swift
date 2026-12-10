//
//  StarchartSound.swift
//  Sentient OS macOS
//
//  The Starchart's sound design. Entering plays the zoom-in sweep and the arrival together and
//  starts the background music; leaving plays the exit and fades the music out. Zooming into and
//  out of a solar system, a note that needs the user (it pulses), opening, marking (⌘-click),
//  deselecting and hovering bodies each have their own sound. The music pauses while Sentient is in the
//  background. One volume (a slider by the speaker button, remembered) sets it all; 0 is silent.
//
//  Nothing here blocks the main thread (it runs every frame of the sky). The cues are decoded once
//  into PCM buffers and played through an AVAudioEngine whose player nodes are already attached and
//  connected, so a play is a buffer schedule. Starting audio hardware is slow (an AVAudioPlayer's
//  first play() blocked for ~210 ms on the entrance frame), so every audio call runs on one serial
//  queue, and the engine is woken when the Starchart opens (before its graph has loaded) and paused
//  a few seconds after it closes. The music streams from its file through an AVAudioPlayer, also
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
    private var observers: [NSObjectProtocol] = []

    /// 0…1, every sound and the music. Defaults to full; a Starchart muted before the slider existed
    /// starts at 0.
    var volume: Double {
        get { Self.storedVolume() }
        set {
            let v = min(max(newValue, 0), 1)
            let wasMuted = muted
            UserDefaults.standard.set(v, forKey: Self.volumeKey)
            let level = Float(v)
            if v <= 0 {
                audio.run { $0.setLevel(0); $0.stopAllCues(); $0.loop?.pause() }
            } else {
                audio.run { a in
                    a.setLevel(level)
                    if let loop = a.loop, loop.isPlaying { loop.setVolume(Self.loopVolume * level, fadeDuration: 0.12) }
                }
                if wasMuted, wantsLoop { resumeLoop() }
            }
        }
    }

    var muted: Bool { volume <= 0 }

    nonisolated static func storedVolume(_ defaults: UserDefaults = .standard) -> Double {
        if defaults.object(forKey: volumeKey) != nil { return min(max(defaults.double(forKey: volumeKey), 0), 1) }
        return defaults.bool(forKey: mutedKey) ? 0 : 1
    }

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { StarchartSound.shared.fadeLoop(to: 0, pauseAfter: true) }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if StarchartSound.shared.wantsLoop { StarchartSound.shared.resumeLoop() } }
        })
    }

    /// Decode every cue and open the music, off the main thread. Called when the Knowledge window
    /// mounts; safe to call again.
    func preload() {
        guard !preloaded else { return }
        preloaded = true
        let level = Float(volume)
        audio.run { $0.setLevel(level); $0.load() }
    }

    /// The Starchart is opening: start the audio hardware now, so the entrance plays on time.
    func wake() {
        sleepGeneration += 1
        preload()
        audio.run { $0.startEngine() }
    }

    /// The Starchart closed: let the exit sound and the music's fade finish, then pause the engine.
    func sleepSoon() {
        sleepGeneration += 1
        let generation = sleepGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.sleepGeneration == generation, !self.wantsLoop else { return }
                self.audio.run { $0.pauseEngine() }
            }
        }
    }

    func play(_ cue: Cue) {
        guard !muted else { return }
        let now = Date()
        if let last = lastPlayed[cue], now.timeIntervalSince(last) < cue.minimumGap { return }
        lastPlayed[cue] = now
        audio.run { $0.play(cue) }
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
        guard !muted, NSApp.isActive else { return }
        loopGeneration += 1
        audio.run { a in
            guard let loop = a.loop else { return }
            if !loop.isPlaying { loop.volume = 0; loop.play() }
            loop.setVolume(Self.loopVolume * a.level, fadeDuration: 1.6)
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
                self.audio.run { $0.loop?.pause() }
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
        /// The volume, 0…1: the cues' mixer and the music's share.
        private(set) var level: Float = 1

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
            if let url = Bundle.main.url(forResource: StarchartSound.loopName, withExtension: "m4a"),
               let player = try? AVAudioPlayer(contentsOf: url) {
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

        nonisolated func pauseEngine() {
            stopAllCues()
            if engine.isRunning { engine.pause() }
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

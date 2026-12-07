//
//  StarchartSound.swift
//  Sentient OS macOS
//
//  The Starchart's sound design. Entering plays the zoom-in sweep and the arrival together and
//  starts the background music; leaving plays the exit and fades the music out. Zooming into and
//  out of a solar system, a note that needs the user (it pulses), selecting, deselecting and
//  hovering bodies each have their own sound. The music pauses while Sentient is in the
//  background. One switch mutes it all (remembered).
//  Files: Views/Knowledge/Graph/Sounds/ (bundled). Called from NightSkyModel.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import AVFoundation
import AppKit

@MainActor
final class StarchartSound {
    static let shared = StarchartSound()
    static let mutedKey = "starchart.soundMuted"

    nonisolated enum Cue: String, CaseIterable, Sendable {
        case zoomEnter = "UIStarchartZoomEnterRedux"
        case enter = "UIStarchartEnterRedux"
        case exit = "UIStarchartExitRedux"
        case zoomIn = "UIStarchartGalaxyZoomInRedux"
        case zoomOut = "UIStarchartGalaxyZoomOutRedux"
        case nextNode = "UIStarchartNextNodeRedux"
        case select = "UIStarchartPlanetTeleportRedux"
        case deselect = "UIStarchartPlanetDeselect"
        case hover = "UIStarchartPlanetHoverRedux"

        var volume: Float {
            switch self {
            case .hover: 0.22
            case .deselect: 0.5
            case .select, .nextNode: 0.6
            default: 0.7
            }
        }

        /// The shortest gap between two plays (hover fires on every new body under the pointer).
        var minimumGap: TimeInterval { self == .hover ? 0.09 : 0.05 }

        /// Players kept per cue, so quick repeats overlap instead of cutting each other off.
        var voices: Int { self == .hover ? 3 : 1 }
    }

    nonisolated static let loopName = "UIStarchartLoopRedux"
    static let loopVolume: Float = 0.32

    private var players: [Cue: [AVAudioPlayer]] = [:]
    private var nextVoice: [Cue: Int] = [:]
    private var lastPlayed: [Cue: Date] = [:]
    private var loop: AVAudioPlayer?
    private var wantsLoop = false
    private var loopGeneration = 0
    private var observers: [NSObjectProtocol] = []
    private var preloading = false

    /// Players built off the main thread (decoding the files there hitched the entrance).
    nonisolated private struct Loaded: @unchecked Sendable {
        var players: [Cue: [AVAudioPlayer]] = [:]
        var loop: AVAudioPlayer?
    }

    var muted: Bool {
        get { UserDefaults.standard.bool(forKey: Self.mutedKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.mutedKey)
            if newValue {
                players.values.flatMap { $0 }.forEach { $0.stop() }
                loop?.pause()
            } else if wantsLoop {
                resumeLoop()
            }
        }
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

    /// Decode every cue and the music ahead of time, off the main thread, so the first play is
    /// instant. Called when the Knowledge window appears; safe to call again.
    func preload() {
        guard !preloading, players.isEmpty || loop == nil else { return }
        preloading = true
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { () -> Loaded in
                var out = Loaded()
                for cue in Cue.allCases {
                    guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav") else { continue }
                    out.players[cue] = (0..<cue.voices).compactMap { _ in
                        let p = try? AVAudioPlayer(contentsOf: url)
                        p?.prepareToPlay()
                        return p
                    }
                }
                if let url = Bundle.main.url(forResource: StarchartSound.loopName, withExtension: "m4a"),
                   let p = try? AVAudioPlayer(contentsOf: url) {
                    p.numberOfLoops = -1
                    p.volume = 0
                    p.prepareToPlay()
                    out.loop = p
                }
                return out
            }.value
            for (cue, pool) in loaded.players where players[cue] == nil { players[cue] = pool }
            if loop == nil { loop = loaded.loop }
            preloading = false
        }
    }

    func play(_ cue: Cue) {
        guard !muted else { return }
        let now = Date()
        if let last = lastPlayed[cue], now.timeIntervalSince(last) < cue.minimumGap { return }
        lastPlayed[cue] = now
        guard let player = voice(for: cue) else { return }
        player.currentTime = 0
        player.volume = cue.volume
        player.play()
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
        if loop == nil, let url = Bundle.main.url(forResource: Self.loopName, withExtension: "m4a") {
            loop = try? AVAudioPlayer(contentsOf: url)
            loop?.numberOfLoops = -1
            loop?.volume = 0
            loop?.prepareToPlay()
        }
        guard let loop else { return }
        loopGeneration += 1
        if !loop.isPlaying { loop.volume = 0; loop.play() }
        loop.setVolume(Self.loopVolume, fadeDuration: 1.6)
    }

    private func fadeLoop(to volume: Float, pauseAfter: Bool) {
        guard let loop, loop.isPlaying else { return }
        loopGeneration += 1
        let generation = loopGeneration
        let fade: TimeInterval = 1.2
        loop.setVolume(volume, fadeDuration: fade)
        guard pauseAfter else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.05) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.loopGeneration == generation else { return }
                self.loop?.pause()
            }
        }
    }

    private func voice(for cue: Cue) -> AVAudioPlayer? {
        if players[cue] == nil {
            guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav") else { return nil }
            players[cue] = (0..<cue.voices).compactMap { _ in
                let p = try? AVAudioPlayer(contentsOf: url)
                p?.prepareToPlay()
                return p
            }
        }
        guard let pool = players[cue], !pool.isEmpty else { return nil }
        let index = (nextVoice[cue] ?? 0) % pool.count
        nextVoice[cue] = index + 1
        return pool[index]
    }
}

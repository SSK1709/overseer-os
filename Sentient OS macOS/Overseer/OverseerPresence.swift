//
//  OverseerPresence.swift
//  Sentient OS macOS
//
//  One presence signal for the whole app: what the Overseer is doing right now, derived from
//  Sidekick's run and notch state and from the knowledge processor. The Constellation View's black
//  hole wears it (disk brightness and spin, a coloured halo, a slow pulse) and its HUD names it.
//  It is computed on demand, never published per frame: NightSkyModel reads it inside its frame
//  tick and eases toward the state's look; SwiftUI only re-renders the caption when it changes.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import Foundation

nonisolated enum OverseerPresence: String, Sendable, CaseIterable {
    case idle        // nothing happening
    case attentive   // Sidekick's field is open (typing or listening)
    case thinking    // a request is starting (planning, before its first action)
    case acting      // a request is running
    case waiting     // Sidekick asked the user something and is waiting
    case done        // a request just finished well (brief)
    case failed      // a request just failed (brief)
    case updating    // the knowledge base is being built or updated

    /// What the presence is computed from, as plain values (the live app fills it in `current()`).
    struct Inputs: Sendable, Equatable {
        enum Notch: Sendable, Equatable { case hidden, input, running, message, recovery, succeeded, failed, stopped, other }
        var notch: Notch = .hidden
        var runRunning = false
        var runStarting = false
        var questionPending = false
        var knowledgeUpdating = false
    }

    /// Most specific first: a finish flourish, then a question, then live work, then the open
    /// field, then background knowledge work.
    static func resolve(_ inputs: Inputs) -> OverseerPresence {
        switch inputs.notch {
        case .succeeded: return .done
        case .failed: return .failed
        default: break
        }
        if inputs.questionPending || inputs.notch == .recovery { return .waiting }
        if inputs.runRunning || inputs.notch == .running { return inputs.runStarting ? .thinking : .acting }
        if inputs.notch == .input { return .attentive }
        if inputs.knowledgeUpdating { return .updating }
        return .idle
    }

    /// How the black hole looks in this state. `energy` scales the disk's light, `spin` its turning
    /// rate; the halo is a ring of light just outside the shadow, pulsing at `pulseHz` when set.
    struct Look: Sendable, Equatable {
        var energy: Double
        var spin: Double
        var halo: SIMD3<Double>
        var haloStrength: Double
        var pulseHz: Double
        var caption: String?
    }

    var look: Look {
        switch self {
        case .idle: Look(energy: 1, spin: 1, halo: [0.75, 0.85, 1], haloStrength: 0, pulseHz: 0, caption: nil)
        case .attentive: Look(energy: 1.05, spin: 1, halo: [0.75, 0.85, 1], haloStrength: 0.12, pulseHz: 0, caption: nil)
        case .thinking: Look(energy: 1.12, spin: 1.6, halo: [0.45, 0.85, 1], haloStrength: 0.3, pulseHz: 0.7, caption: "Sidekick is thinking")
        case .acting: Look(energy: 1.35, spin: 2.6, halo: [0.6, 0.9, 1], haloStrength: 0.38, pulseHz: 0, caption: "Sidekick is working")
        case .waiting: Look(energy: 0.95, spin: 0.7, halo: [1, 0.72, 0.3], haloStrength: 0.42, pulseHz: 0.45, caption: "Sidekick needs you")
        case .done: Look(energy: 1.5, spin: 1.4, halo: [0.6, 1, 0.75], haloStrength: 0.55, pulseHz: 0, caption: "Done")
        case .failed: Look(energy: 0.7, spin: 0.8, halo: [1, 0.35, 0.3], haloStrength: 0.4, pulseHz: 0, caption: "Sidekick couldn’t finish")
        case .updating: Look(energy: 1.15, spin: 1.3, halo: [0.7, 0.55, 1], haloStrength: 0.26, pulseHz: 0.3, caption: "Updating your knowledge")
        }
    }
}

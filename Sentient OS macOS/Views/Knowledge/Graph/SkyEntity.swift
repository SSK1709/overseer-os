//
//  SkyEntity.swift
//  Sentient OS macOS
//
//  The Starchart's entity model: the sky shows more than notes. Every body has a kind, and its
//  identity stays a URL whose scheme says what it is:
//    file:              a note in the vault (and sentient-example: in the onboarding example)
//    overseer-agent:    an agent (its contract is a Markdown file, opened in its place)
//    overseer-project:  a project
//    overseer-obelisk:  the obelisk at the centre of the agents' solar system (no star there)
//    overseer-wreck:    the wrecked ship at the centre of the Derelict (Derelict.swift)
//    overseer-lost:     a deleted note drifting in the Derelict, until it is reborn
//  Notes come from the vault walk in SkyGraph.build. Every other kind comes from a source
//  (EntitySource.swift) as a SkyEntity, which build merges in: it joins a solar system by name,
//  threads to notes or other entities by identity, and takes the same physics as a note. Only the
//  drawing (SkyRenderer.drawStars) and a few commands (open, history, link) differ by kind.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import Foundation

nonisolated enum SkyEntityKind: String, Sendable, CaseIterable {
    case note, agent, project, obelisk, wreck, lost

    static let agentScheme = "overseer-agent"
    static let projectScheme = "overseer-project"
    static let obeliskScheme = "overseer-obelisk"
    static let wreckScheme = "overseer-wreck"
    static let lostScheme = "overseer-lost"

    /// The kind an identity names. Anything that isn't an Overseer scheme is a note.
    init(identity url: URL) {
        switch url.scheme {
        case Self.agentScheme: self = .agent
        case Self.projectScheme: self = .project
        case Self.obeliskScheme: self = .obelisk
        case Self.wreckScheme: self = .wreck
        case Self.lostScheme: self = .lost
        default: self = .note
        }
    }

    /// An identity for a non-note body: `overseer-agent:morning-brief`.
    func identity(_ slug: String) -> URL? {
        let scheme: String
        switch self {
        case .note: return nil
        case .agent: scheme = Self.agentScheme
        case .project: scheme = Self.projectScheme
        case .obelisk: scheme = Self.obeliskScheme
        case .wreck: scheme = Self.wreckScheme
        case .lost: scheme = Self.lostScheme
        }
        let clean = slug.lowercased().unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        guard !clean.isEmpty else { return nil }
        return URL(string: "\(scheme):\(clean)")
    }

    /// A system's centre that is no note: the obelisk, the wreck. Its system is held out of orbit.
    var isLandmark: Bool { self == .obelisk || self == .wreck }

    /// What the hover card calls it.
    var label: String {
        switch self {
        case .note: "Note"
        case .agent: "Agent"
        case .project: "Project"
        case .obelisk: "Obelisk"
        case .wreck: "Derelict"
        case .lost: "Lost note"
        }
    }
}

/// A body that is not a note, as a source supplies it.
nonisolated struct SkyEntity: Sendable, Equatable {
    let id: URL                  // overseer-agent:… / overseer-project:…
    let title: String
    let preview: String          // the hover card's one line
    /// The solar system (top-level folder name) it joins; nil = it drifts near the hole.
    var system: String? = nil
    /// Identities it is threaded to: note file URLs or other entities' ids. Unknown ones are dropped.
    var links: [URL] = []
    /// The file that defines it (an agent's contract), opened from the sky in its place.
    var document: URL? = nil
    /// Stands in for a note's word count when sizing it.
    var weight: Int = 200
    var recentlyChanged = false
    /// Waiting for the user (an agent awaiting approval): it pulses, and the Starchart chimes.
    var needsAttention = false

    var kind: SkyEntityKind { SkyEntityKind(identity: id) }
}

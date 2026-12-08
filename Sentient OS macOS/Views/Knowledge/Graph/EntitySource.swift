//
//  EntitySource.swift
//  Sentient OS macOS
//
//  Where the Starchart's non-note bodies come from (see SkyEntity.swift). A source reads its own
//  store (the agent contracts in the vault, later projects) and returns SkyEntity values;
//  SkyGraph.build asks every registered source once per graph build, off the main thread, so a
//  source must be cheap, synchronous and never throw: on any failure it returns what it has.
//  Register a source by adding it to `SkyEntitySources.all`: Sentient's agents (AgentSkySource),
//  agents already running outside it (OutsideAgentSource), the obelisk at their centre
//  (AgentObeliskSource), projects (ProjectSkySource), and the Derelict: its wreck (WreckSource)
//  and the deleted notes drifting round it (DerelictSource, Derelict.swift).
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import Foundation

protocol SkyEntitySource {
    /// The kind this source supplies (its entities' ids use that kind's scheme).
    var kind: SkyEntityKind { get }
    func entities(in vault: KnowledgeVault) -> [SkyEntity]
}

enum SkyEntitySources {
    static let all: [any SkyEntitySource] = [AgentObeliskSource(), AgentSkySource(), OutsideAgentSource(), ProjectSkySource(),
                                               WreckSource(), DerelictSource()]

    /// Every source's entities, keeping only well-formed ones: an id of the source's own
    /// (non-note) kind, a title, and no id seen before.
    static func entities(in vault: KnowledgeVault, sources: [any SkyEntitySource] = all) -> [SkyEntity] {
        var seen = Set<URL>()
        var out: [SkyEntity] = []
        for source in sources where source.kind != .note {
            for e in source.entities(in: vault)
            where e.kind == source.kind && !e.title.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert(e.id).inserted {
                out.append(e)
            }
        }
        return out
    }
}

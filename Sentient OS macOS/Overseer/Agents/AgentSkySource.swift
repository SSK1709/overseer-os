//
//  AgentSkySource.swift
//  Sentient OS macOS
//
//  The Starchart's agents: one body per agent contract (Agents/*.md), in the solar system its
//  contract names, threaded to its report note. Its contract file is shown as the agent rather than
//  as a note (SkyGraph.merge), and opening the agent opens the contract. The hover card says where
//  it stands (waiting for approval, next run, paused, needs fixing) and what its last run found.
//  Registered in SkyEntitySources.all. Doc: Overseer/Agents/Documentation - Agents.md
//

import Foundation

struct AgentSkySource: SkyEntitySource {
    var kind: SkyEntityKind { .agent }

    func entities(in vault: KnowledgeVault) -> [SkyEntity] {
        Self.entities(root: vault.root)
    }

    nonisolated static func entities(root: URL, registry: OverseerAgentRegistry = .shared, now: Date = Date()) -> [SkyEntity] {
        OverseerAgentRegistry.contracts(root: root).compactMap { contract -> SkyEntity? in
            guard let id = SkyEntityKind.agent.identity(contract.name) else { return nil }
            let state = registry.state(contract.name)
            let standing = registry.status(contract, now: now)
            var preview = standing.label
            if let problem = contract.problems.first { preview += ": " + problem }
            else if let summary = state.lastSummary, !summary.isEmpty { preview += " · " + summary }
            let report = root.appendingPathComponent(contract.reportPath)
            return SkyEntity(id: id, title: contract.name, preview: preview, system: contract.system,
                             links: FileManager.default.fileExists(atPath: report.path) ? [report.standardizedFileURL] : [],
                             document: contract.url,
                             weight: max(200, contract.instructions.count / 4),
                             recentlyChanged: state.lastRun.map { now.timeIntervalSince($0) < 86_400 } ?? false,
                             needsAttention: standing == .needsApproval)
        }
    }
}

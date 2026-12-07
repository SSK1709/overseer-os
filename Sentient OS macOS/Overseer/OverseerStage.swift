//
//  OverseerStage.swift
//  Sentient OS macOS
//
//  The live app surface Overseer actions drive (OverseerInterface). It holds at most one pending
//  "show these notes" request for the Knowledge window to pick up, and a revision the window
//  watches to reload after an action changed the vault.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import Foundation
import Observation

@MainActor
@Observable
final class OverseerStage: OverseerInterface {
    static let shared = OverseerStage()

    struct Spotlight: Equatable {
        let id = UUID()
        let urls: [URL]
        let open: URL?
        var history = false     // also present `open`'s History sheet
    }

    /// The newest unconsumed request; KnowledgeView applies it once its notes are loaded.
    private(set) var spotlight: Spotlight?
    /// Bumped after an action changed the knowledge base.
    private(set) var vaultRevision = 0

    private init() {}

    var editorBusy: Bool { VaultActivity.shared.editorBusy }

    func spotlight(urls: [URL], open: URL?) {
        spotlight = Spotlight(urls: urls, open: open)
        HomeWindowOpening.open(.knowledge)
    }

    func showHistory(url: URL) {
        spotlight = Spotlight(urls: [url], open: url, history: true)
        HomeWindowOpening.open(.knowledge)
    }

    func vaultChanged() {
        vaultRevision += 1
        VaultActivity.shared.markChanged()
    }

    func consume(_ request: Spotlight) {
        if spotlight?.id == request.id { spotlight = nil }
    }

    static func liveContext() -> OverseerActionContext {
        OverseerActionContext(root: VaultGenerator.vaultRoot, chronicle: .shared, ui: shared)
    }
}

//
//  OverseerStage.swift
//  Sentient OS macOS
//
//  The live app surface Overseer actions drive (OverseerInterface). It holds at most one pending
//  "show these notes" request for the Knowledge window to pick up, and a revision the window
//  watches to reload after an action changed the vault.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import AppKit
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
        var review = false      // present the Review sheet (AI changes)
    }

    /// The newest unconsumed request; KnowledgeView applies it once its notes are loaded.
    private(set) var spotlight: Spotlight?
    /// Bumped after an action changed the knowledge base.
    private(set) var vaultRevision = 0
    /// What the Knowledge window shows while it is the current page; nil otherwise. Read by
    /// OverseerContext at request start. Not observed (nothing redraws from it).
    @ObservationIgnored var knowledgeFocus: OverseerContext.Knowledge?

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

    func showReview() {
        spotlight = Spotlight(urls: [], open: nil, review: true)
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

extension OverseerContext {
    /// Read on the main actor at request start, before the agent takes the screen.
    @MainActor static func capture() -> OverseerContext {
        guard let focus = OverseerStage.shared.knowledgeFocus else { return OverseerContext() }
        let window = NSApp.windows.first(where: SentientOSApp.isHomeWindow)
        let visible = window.map { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false
        return OverseerContext(knowledge: focus, knowledgeVisible: visible)
    }
}

extension OverseerPresence {
    /// The live app's Sidekick (set when CommandCoordinator starts).
    @MainActor static weak var coordinator: CommandCoordinator?

    /// The presence now. Cheap: reads a handful of properties; safe to call every frame.
    @MainActor static func current() -> OverseerPresence {
        var inputs = Inputs()
        if let coordinator {
            switch coordinator.phase {
            case .hidden: inputs.notch = .hidden
            case .opening, .typing, .listening, .transcribing: inputs.notch = .input
            case .running: inputs.notch = .running
            case .message: inputs.notch = .message
            case .recovery: inputs.notch = .recovery
            case .finishing(.success): inputs.notch = .succeeded
            case .finishing(.failed): inputs.notch = .failed
            case .finishing(.stopped): inputs.notch = .stopped
            case .notice: inputs.notch = .other
            }
            inputs.runRunning = coordinator.run.isRunning
            inputs.runStarting = coordinator.run.isStarting
            inputs.questionPending = coordinator.run.recovery.isPending
        }
        switch ProcessingCoordinator.shared.state {
        case .processing, .preparing, .loadingModel: inputs.knowledgeUpdating = true
        default: break
        }
        return resolve(inputs)
    }
}

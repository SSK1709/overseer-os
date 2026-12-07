//
//  ChronicleRecorder.swift
//  Sentient OS macOS
//
//  How the app feeds the Chronicle. The store (Chronicle.swift) knows nothing about the app; this
//  file owns the shared instance and the moments that record:
//    - launch (Home admission): a baseline, catching edits made while Sentient was closed
//    - the Knowledge editor's changes, debounced (VaultActivity.markChanged)
//    - every vault swap, before and after (VaultGenerator.swapStagingIntoVault)
//  Recording always happens off the main thread and never fails the action that triggered it.
//  Doc: Chronicle/Documentation - Chronicle (Knowledge History).md
//

import Foundation

extension Chronicle {
    /// The app's history store: `~/Library/Application Support/SentientOS/Chronicle/`.
    nonisolated static let shared = Chronicle(directory: URL.sentientSupport.appendingPathComponent("Chronicle", isDirectory: true))
}

@MainActor
enum ChronicleRecorder {
    private static var editorTask: Task<Void, Never>?
    private static let editorDebounce: Duration = .seconds(2)

    /// Home admission: record anything that changed while the app was closed, then tidy up.
    static func recordLaunchBaseline() {
        let root = VaultGenerator.vaultRoot
        Task.detached(priority: .utility) {
            Chronicle.shared.snapshot(root: root, reason: .outside)
            Chronicle.shared.pruneIfDue()
        }
    }

    /// The Knowledge editor saved, created or deleted something. A burst of changes records once.
    static func vaultEdited() {
        let root = VaultGenerator.vaultRoot
        editorTask?.cancel()
        editorTask = Task {
            try? await Task.sleep(for: editorDebounce)
            guard !Task.isCancelled else { return }
            _ = await Task.detached(priority: .utility) {
                Chronicle.shared.snapshot(root: root, reason: .editor)
            }.value
        }
    }

    /// Factory Reset erased the knowledge base; its history goes with it.
    static func eraseForReset() {
        editorTask?.cancel(); editorTask = nil
        Chronicle.shared.wipe()
    }
}

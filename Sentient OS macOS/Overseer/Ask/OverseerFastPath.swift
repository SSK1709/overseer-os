//
//  OverseerFastPath.swift
//  Sentient OS macOS
//
//  Quick replies for plain conversation from the Starchart's box and the notch. Sidekick's full path is built
//  for doing things on the computer (a ~50 KB prompt, tools, a screenshot) and takes 5 to 9 s even
//  for "good luck on my finals". Here a light model (the luna tier: Haiku on Claude) reads only the
//  recent conversation, Sidekick's memory and the vault's README, and either answers in a sentence
//  or two or hands the message back. Anything that does something, or needs live information,
//  goes to the full path untouched: obvious actions skip the light model entirely, and it hands off
//  whenever it isn't sure. It's the same assistant: the exchange is recorded through Sidekick's own
//  conversation API, so Home, the notch and later requests all see it.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import Foundation
import Observation

// The routing decisions and the prompt are in OverseerQuickReply.swift (pure, tested).

/// The live quick path: one at a time, from the box or the notch.
@MainActor @Observable
final class OverseerFastPath {
    static let shared = OverseerFastPath()

    /// The light model is answering: the Overseer shows thinking, and the box holds new sends.
    private(set) var thinking = false

    static var enabled: Bool { UserDefaults.standard.object(forKey: OverseerQuickReply.key) as? Bool ?? true }

    /// Take `text` if it's for the quick path. Returns false to let the box send it to Sidekick
    /// as usual (an action, a question waiting on an answer, a running task, or the setting off).
    func take(_ text: String, coordinator: CommandCoordinator, source: TriggerSource = .promptBar) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.enabled, !thinking, !value.isEmpty, !coordinator.run.isRunning, !coordinator.run.isClearingChat,
              !coordinator.run.recovery.isPending, coordinator.run.conversation.replyReference == nil,
              !OverseerQuickReply.obviousAction(value) else { return false }
        let conversation = coordinator.run.conversation
        guard let context = conversation.contextPreview() else { return false }
        if source == .promptBar { OverseerVoice.shared.noteAsk(fromNotch: false) }
        thinking = true
        let started = Date()
        Log("▶︎ Overseer quick path (\(value.count) chars)")
        Task { @MainActor in
            let memory = CustomInstructions.sidekickSnapshot().text
            let readme = await Self.readme()
            let root = VaultGenerator.vaultRoot
            let character = await Task.detached(priority: .userInitiated) { OverseerCharacter.load(from: root) }.value
            var invocation = CodexCLI.Invocation(prompt: OverseerQuickReply.prompt(
                message: value, conversation: context, memory: memory, readme: readme, character: character, now: Date()))
            invocation.model = .gpt6luna; invocation.effort = .low
            invocation.sandbox = .readOnly; invocation.toolsDisabled = true
            invocation.webSearch = false; invocation.includeUserConfig = false
            // No outputSchema: on Claude it adds a second model turn (median 4.0 s vs 1.7 s with the
            // JSON asked for in the prompt). parse() hands off anything that isn't the JSON.
            invocation.timeout = 25
            invocation.feature = "overseer-quick"
            let decision: OverseerQuickReply.Decision
            do { decision = OverseerQuickReply.parse(try await FrontierRun.run(invocation).jsonResult) }
            catch { Log("Overseer quick path failed (\(error.localizedDescription)); handing to Sidekick"); decision = .handoff }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            thinking = false
            switch decision {
            case .reply(let reply):
                Log("Overseer quick reply in \(ms) ms (\(source.rawValue))")
                record(value, reply: reply, source: source, coordinator: coordinator)
            case .handoff:
                Log("Overseer quick path handed off after \(ms) ms")
                if !coordinator.submit(value, mode: .computer, source: source, quick: false), source == .promptBar {
                    conversation.draft = value      // busy after all: give the words back
                }
            }
            if source != .promptBar { coordinator.quickReplyFinished() }
        }
        return true
    }

    /// The exchange goes into Sidekick's one conversation like any finished request.
    private func record(_ text: String, reply: String, source: TriggerSource, coordinator: CommandCoordinator) {
        let conversation = coordinator.run.conversation
        do {
            let (run, _) = try conversation.begin(request: text, source: source.rawValue, taskID: UUID())
            try run.message(reply, kind: .answer, priority: .normal, completion: .done)
            conversation.finish(run, outcome: .success, status: "DONE — answered", finalText: reply)
        } catch {
            // A task started meanwhile (from the notch): still say it, just not in the history.
            Log("Overseer quick reply not recorded (\(error.localizedDescription))")
            OverseerVoice.shared.say(reply, typed: source == .promptBar)
        }
    }

    private static func readme() async -> String {
        let url = VaultGenerator.vaultRoot.appendingPathComponent("README.md")
        return await Task.detached(priority: .userInitiated) {
            let text = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.count > OverseerQuickReply.readmeLimit
                ? String(text.prefix(OverseerQuickReply.readmeLimit)) + "\n[… truncated]" : text
        }.value
    }
}

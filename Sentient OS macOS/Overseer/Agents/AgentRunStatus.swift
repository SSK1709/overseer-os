//
//  AgentRunStatus.swift
//  Sentient OS macOS
//
//  What you see of an agent run: the card the Starchart shows from the moment you press Run Now
//  (waiting, and why; running, and for how long; finished, with what it found; or what went wrong),
//  the notification when it ends, and the Run Now queue kept on disk so a restart doesn't lose it.
//  Pure (no UI, no scheduler); AgentScheduler keeps the live card, AgentRunBanner draws it.
//  Doc: Overseer/Agents/Documentation - Agents.md
//

import Foundation

nonisolated struct AgentRunCard: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case waiting(String)     // why it hasn't started
        case running
        case done(String)        // the report's first line
        case failed(String)
    }

    let name: String
    /// The agent's body in the Starchart.
    let agentID: URL
    /// Its report note.
    let report: URL
    var phase: Phase
    /// When the current phase began.
    var since: Date
    /// You asked for this run (Run Now), rather than its schedule.
    var asked: Bool

    var isLive: Bool {
        switch phase { case .waiting, .running: true; default: false }
    }

    var title: String {
        switch phase {
        case .waiting: "Waiting to run"
        case .running: "Running"
        case .done: "Finished"
        case .failed: "Didn't finish"
        }
    }

    var detail: String {
        switch phase {
        case .waiting(let why): "Starts when \(why) finishes."
        case .running: "Its report goes to Agents/Reports/\(name).md."
        case .done(let summary): summary.isEmpty ? "Its report is ready." : summary
        case .failed(let why): why
        }
    }
}

nonisolated enum AgentRunStatus {
    /// A finished card stays up this long (or until closed).
    static let showFinishedFor: TimeInterval = 10 * 60

    /// What a waiting run is waiting for.
    enum Blocker: Equatable, Sendable {
        case agent(String)          // another agent is running
        case job(String)            // the obelisk's inscription, or reading the knowledge base for insights
        case sidekick
        case editor
        case knowledgeUpdate
    }

    /// The first thing in the way, as the end of "Starts when … finishes."
    static func reason(_ blockers: [Blocker]) -> String? {
        guard let first = blockers.first else { return nil }
        switch first {
        case .agent(let name): return "“\(name)”"
        case .job(let what): return what
        case .sidekick: return "Sidekick's task"
        case .editor: return "the note you're editing"
        case .knowledgeUpdate: return "the knowledge update"
        }
    }

    /// The card still belongs on screen.
    static func isVisible(_ card: AgentRunCard?, now: Date = Date()) -> Bool {
        guard let card else { return false }
        return card.isLive || now.timeIntervalSince(card.since) < showFinishedFor
    }

    /// The cards still on screen, the one that matters most first: the running one, then those
    /// waiting in queue order, then finished ones, newest first.
    static func ordered(_ cards: [AgentRunCard], queue: [String], running: String?, now: Date = Date()) -> [AgentRunCard] {
        func rank(_ c: AgentRunCard) -> (Int, Int, TimeInterval) {
            switch c.phase {
            case .running: return (0, 0, 0)
            case .waiting: return (1, queue.firstIndex(of: c.name) ?? queue.count, 0)
            default: return (2, 0, -c.since.timeIntervalSince1970)
            }
        }
        return cards.filter { isVisible($0, now: now) }.sorted { rank($0) < rank($1) }
    }

    /// The drop-down's label: "3 agents".
    static func dropDownLabel(_ count: Int) -> String { "\(count) agents" }

    /// The notification a run's end deserves: (title, body).
    static func notice(_ card: AgentRunCard) -> (String, String)? {
        switch card.phase {
        case .done(let summary): return ("\(card.name) finished", summary.isEmpty ? "Its report is ready." : summary)
        case .failed(let why): return ("\(card.name) didn't finish", why)
        default: return nil
        }
    }

    // MARK: The Run Now queue, on disk

    static func loadQueue(_ url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url), let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    static func saveQueue(_ names: [String], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if names.isEmpty { try? FileManager.default.removeItem(at: url); return }
        if let data = try? JSONEncoder().encode(names) { try? data.write(to: url, options: .atomic) }
    }
}

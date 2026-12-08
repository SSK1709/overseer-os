//
//  OverseerAgentRegistry.swift
//  Sentient OS macOS
//
//  The agents the knowledge base defines (`Agents/*.md`, top level only) and what Sentient
//  remembers about each, outside the vault: the contract text the user approved (by hash), whether
//  it is paused, and its last run. A contract that changed since approval (edited by the user, an
//  agent, or the nightly update) is not run until the user approves it again.
//  Also keeps the Agents, Projects and Quick Notes folders through knowledge base updates (`preserve`), the way
//  writingstyle.md is kept, so the nightly rewrite can neither change nor delete an agent or project.
//  Used by AgentScheduler (runs), AgentRunner (state after a run), AgentSkySource (the Starchart).
//  Doc: Overseer/Agents/Documentation - Agents.md
//

import Foundation

nonisolated struct AgentState: Codable, Sendable, Equatable {
    var approvedHash: String?
    /// The version the user declined to approve: it stops asking until the file changes.
    var deniedHash: String?
    var approvedAt: Date?
    var paused = false
    var lastRun: Date?
    var lastOutcome: String?         // "done", "failed: …"
    var lastSummary: String?         // the report's first line
    /// Missed runs (the Mac was off or asleep) older than the grace period move the clock here.
    var skippedUntil: Date?
}

nonisolated enum AgentStanding: Sendable, Equatable {
    case invalid                     // the contract has problems
    case needsApproval               // never approved, or changed since
    case denied                      // the user declined this version; asks again once it changes
    case paused
    case manual                      // approved; runs only when asked
    case scheduled(Date)             // approved; next run

    var label: String {
        switch self {
        case .invalid: "Needs fixing"
        case .needsApproval: "Waiting for your approval"
        case .denied: "Denied: it won't run unless you approve it"
        case .paused: "Paused"
        case .manual: "Runs when you ask"
        case .scheduled(let d): "Next run " + d.formatted(date: .abbreviated, time: .shortened)
        }
    }
    var isApproved: Bool {
        switch self { case .manual, .scheduled: true; default: false }
    }
}

nonisolated final class OverseerAgentRegistry: @unchecked Sendable {
    static let shared = OverseerAgentRegistry(stateFile: URL.sentientSupport
        .appendingPathComponent("Agents", isDirectory: true).appendingPathComponent("state.json"))

    /// A run missed by more than this (the Mac was off) is skipped rather than run late.
    static let missedRunGrace: TimeInterval = 6 * 3600

    private let stateFile: URL
    private let lock = NSLock()
    private var cache: [String: AgentState]?

    init(stateFile: URL) { self.stateFile = stateFile }

    // MARK: Contracts

    /// Every `Agents/*.md` (not Reports/, not hidden), parsed, by name.
    static func contracts(root: URL) -> [AgentContract] {
        let folder = root.appendingPathComponent(AgentContract.folder, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.filter { $0.lowercased().hasSuffix(".md") && !$0.hasPrefix(".") }.sorted().compactMap { file in
            let url = folder.appendingPathComponent(file)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return AgentContract.parse(text, url: url, path: "\(AgentContract.folder)/\(file)")
        }
    }

    // MARK: State

    private func key(_ name: String) -> String { name.lowercased() }

    func state(_ name: String) -> AgentState {
        lock.lock(); defer { lock.unlock() }
        return loadLocked()[key(name)] ?? AgentState()
    }

    func update(_ name: String, _ change: (inout AgentState) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var all = loadLocked()
        var s = all[key(name)] ?? AgentState()
        change(&s)
        all[key(name)] = s
        cache = all
        do {
            try FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(all).write(to: stateFile, options: .atomic)
        } catch {
            // State is a convenience; losing a write only means an agent asks again or reruns.
        }
    }

    private func loadLocked() -> [String: AgentState] {
        if let cache { return cache }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let loaded = (try? Data(contentsOf: stateFile)).flatMap { try? dec.decode([String: AgentState].self, from: $0) } ?? [:]
        cache = loaded
        return loaded
    }

    /// Forget everything (factory reset).
    func wipe() {
        lock.lock(); defer { lock.unlock() }
        cache = [:]
        try? FileManager.default.removeItem(at: stateFile.deletingLastPathComponent())
    }

    // MARK: Approval

    func approve(_ contract: AgentContract, now: Date = Date()) {
        guard contract.isValid else { return }
        update(contract.name) { $0.approvedHash = contract.hash; $0.approvedAt = now; $0.paused = false; $0.skippedUntil = nil; $0.deniedHash = nil }
    }

    /// Decline this version: it never runs, and stops asking (no pulse) until the file changes.
    func deny(_ contract: AgentContract) {
        update(contract.name) { $0.deniedHash = contract.hash; $0.approvedHash = nil; $0.approvedAt = nil }
    }

    /// Forget an agent entirely (it was deleted): a reborn contract asks for approval again.
    func forget(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        var all = loadLocked()
        guard all.removeValue(forKey: key(name)) != nil else { return }
        cache = all
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(all).write(to: stateFile, options: .atomic)
    }

    func setPaused(_ name: String, _ paused: Bool) { update(name) { $0.paused = paused } }

    // MARK: When

    /// The schedule's clock starts at the later of approval, the last run and the last skip.
    func anchor(_ s: AgentState) -> Date? {
        [s.approvedAt, s.lastRun, s.skippedUntil].compactMap { $0 }.max()
    }

    func status(_ contract: AgentContract, now: Date = Date(), calendar: Calendar = .current) -> AgentStanding {
        guard contract.isValid else { return .invalid }
        let s = state(contract.name)
        guard s.approvedHash == contract.hash else { return s.deniedHash == contract.hash ? .denied : .needsApproval }
        if s.paused { return .paused }
        guard let anchor = anchor(s), let next = contract.schedule.next(after: anchor, calendar: calendar) else { return .manual }
        return .scheduled(next)
    }

    enum Due: Equatable { case run, skip, wait }

    /// Whether a scheduled run is due now: run it, skip it (missed by too long), or wait.
    func due(_ contract: AgentContract, now: Date = Date(), calendar: Calendar = .current) -> Due {
        guard case .scheduled(let next) = status(contract, now: now, calendar: calendar), next <= now else { return .wait }
        return now.timeIntervalSince(next) > Self.missedRunGrace ? .skip : .run
    }

    // MARK: Keeping agents through knowledge base updates

    /// The folders the user owns outright: agents (and their reports), projects and Quick Notes.
    static let preservedFolders = [AgentContract.folder, ProjectSkySource.folder, QuickNotes.folder]

    /// Make `staging`'s Agents, Projects and Quick Notes folders exactly the live ones, so a build or nightly
    /// update can't change, add or delete an agent, a report or a project. Called just before every swap.
    static func preserve(in staging: URL, from live: URL, folders: [String] = preservedFolders) throws {
        let fm = FileManager.default
        for folder in folders {
            let staged = staging.appendingPathComponent(folder, isDirectory: true)
            let current = live.appendingPathComponent(folder, isDirectory: true)
            if fm.fileExists(atPath: staged.path) { try fm.removeItem(at: staged) }
            if fm.fileExists(atPath: current.path) { try fm.copyItem(at: current, to: staged) }
        }
    }
}

//
//  SessionMemory.swift
//  Sentient OS macOS
//
//  Where you left off, and what happened while you were away. Sentient keeps a small local record:
//  the stretches you were at the Mac (stints), the notes you opened in Knowledge, and, only if you
//  turn it on, the apps and documents you used. When you come back after a while, `briefing` puts
//  together what you were doing before you left and what changed since: notes the knowledge update,
//  Sidekick, agents or other apps changed, AI changes waiting for review, agents that ran or are
//  waiting, and new insights. All of it stays in Application Support (never in the vault, so never
//  mirrored), is kept 14 days and goes with Factory Reset or Settings' "Forget".
//  Pure Foundation; the live wiring is SessionRecorder.
//  Doc: Overseer/Sessions/Documentation - Session Memory.md
//

import Foundation

nonisolated enum SessionMemory {
    /// Gaps shorter than this (no input, screen locked or asleep) are the same stint.
    static let continuity: TimeInterval = 5 * 60
    /// Back after at least this long away counts as a return and gets a briefing.
    static let awayThreshold: TimeInterval = 30 * 60
    /// How far back before you left "where you left off" looks.
    static let leftOffWindow: TimeInterval = 3 * 3600
    static let retention: TimeInterval = 14 * 24 * 3600
    static let maxStints = 400, maxNotes = 300, maxApps = 3000

    // MARK: The record

    /// A stretch of time you were at the Mac.
    struct Stint: Codable, Sendable, Equatable {
        var start: Date
        var end: Date
    }

    struct NoteVisit: Codable, Sendable, Equatable {
        let path: String
        let at: Date
    }

    /// Time in one app (one window title or document), recorded only with app memory on.
    struct AppVisit: Codable, Sendable, Equatable {
        let bundleID: String
        let name: String
        var title: String?
        var document: String?        // a file path, when the app reports one
        let start: Date
        var end: Date
    }

    /// Away from `from` until `to`.
    struct Return: Codable, Sendable, Equatable {
        let from: Date
        let to: Date
        var away: TimeInterval { to.timeIntervalSince(from) }
    }

    struct Log: Codable, Sendable, Equatable {
        var stints: [Stint] = []
        var notes: [NoteVisit] = []
        var apps: [AppVisit] = []
        /// The latest return, and whether its briefing was dismissed.
        var lastReturn: Return?
        var dismissed: Bool = false
    }

    // MARK: Presence

    /// You were at the Mac at `at` (your last input, with the screen awake and unlocked).
    /// Extends the current stint, or starts a new one; returns the return when the gap was long.
    @discardableResult
    static func present(at: Date, in log: inout Log) -> Return? {
        if let last = log.stints.last {
            if at <= last.end { return nil }
            if at.timeIntervalSince(last.end) <= continuity {
                log.stints[log.stints.count - 1].end = at
                return nil
            }
        }
        let previous = log.stints.last?.end
        log.stints.append(Stint(start: at, end: at))
        guard let previous, at.timeIntervalSince(previous) >= awayThreshold else { return nil }
        let back = Return(from: previous, to: at)
        log.lastReturn = back
        log.dismissed = false
        return back
    }

    static func noteOpened(_ path: String, at: Date, in log: inout Log) {
        if let last = log.notes.last, last.path == path, at.timeIntervalSince(last.at) < 60 { return }
        log.notes.append(NoteVisit(path: path, at: at))
    }

    /// The app in front is now `bundleID` (with this window title and document), or nothing (nil).
    /// Closes the visit before it at `at` unless it's the same app, title and document.
    static func appInFront(_ app: (bundleID: String, name: String, title: String?, document: String?)?, at: Date, in log: inout Log) {
        // The visit before is still open if it was extended within `continuity`; one older than
        // that ended when you went away and stays as it was.
        if let i = log.apps.indices.last, at.timeIntervalSince(log.apps[i].end) <= continuity {
            let open = log.apps[i]
            log.apps[i].end = max(open.end, at)
            if let app, open.bundleID == app.bundleID, open.title == app.title, open.document == app.document { return }
        }
        guard let app else { return }
        log.apps.append(AppVisit(bundleID: app.bundleID, name: app.name, title: app.title, document: app.document, start: at, end: at))
    }

    /// Drop what's older than the retention and keep each list within its cap.
    static func prune(_ log: inout Log, now: Date) {
        let cutoff = now.addingTimeInterval(-retention)
        log.stints = Array(log.stints.filter { $0.end >= cutoff }.suffix(maxStints))
        log.notes = Array(log.notes.filter { $0.at >= cutoff }.suffix(maxNotes))
        log.apps = Array(log.apps.filter { $0.end >= cutoff }.suffix(maxApps))
        if let r = log.lastReturn, r.to < cutoff { log.lastReturn = nil }
    }

    /// Apps that never go in the record: Sentient itself, the lock screen, password managers.
    static func ignored(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        let exact: Set<String> = ["com.overseeros.app", "com.apple.loginwindow", "com.apple.screensaver.engine",
                                  "com.apple.keychainaccess", "com.apple.passwords", "com.apple.securityagent"]
        let prefixes = ["com.1password", "com.agilebits", "com.bitwarden", "com.lastpass", "com.dashlane", "in.sinew.enpass"]
        return exact.contains(id) || prefixes.contains { id.hasPrefix($0) }
    }

    // MARK: The briefing

    /// A change to a note while you were away (from the Chronicle).
    struct Change: Sendable, Equatable {
        let at: Date
        let path: String
        let kind: String            // created, edited, deleted, linkAdded, linkRemoved
        let by: String?             // ai, editor, outside, restore, agent
    }

    struct AgentRun: Sendable, Equatable {
        let name: String
        let at: Date
        let outcome: String?        // "done", "failed: …"
        let summary: String?
    }

    struct Inputs: Sendable {
        var changes: [Change] = []
        var reviewsWaiting = 0
        var agents: [AgentRun] = []
        var agentsWaiting: [String] = []
        var insightsWritten: Date?
        var insightsCount = 0
        /// Which note paths exist now (left-off notes that are gone are left out).
        var noteExists: @Sendable (String) -> Bool = { _ in true }
    }

    struct AppTime: Sendable, Equatable {
        let bundleID: String
        let name: String
        let seconds: TimeInterval
        let documents: [String]
        let titles: [String]
    }

    /// Who changed notes, and which.
    struct ChangeGroup: Sendable, Equatable {
        let by: String
        let notes: [String]

        var label: String {
            let n = notes.count == 1 ? "1 note" : "\(notes.count) notes"
            return switch by {
            case "ai": "The knowledge update changed \(n)"
            case "agent": "Sidekick changed \(n)"
            case "insight": "You applied fixes from Insights to \(n)"
            case "editor": "You changed \(n) in Knowledge"
            case "restore": "\(n.prefix(1).uppercased() + n.dropFirst()) restored from History"
            default: "\(n.prefix(1).uppercased() + n.dropFirst()) changed outside Sentient"
            }
        }
    }

    struct Briefing: Sendable, Equatable {
        let away: Return
        /// Where you left off.
        var notes: [String] = []
        var apps: [AppTime] = []
        /// What happened since.
        var changes: [ChangeGroup] = []
        var reviewsWaiting = 0
        var agents: [AgentRun] = []
        var agentsWaiting: [String] = []
        var newInsights = 0

        var leftOffIsEmpty: Bool { notes.isEmpty && apps.isEmpty }
        var whileAwayIsEmpty: Bool { changes.isEmpty && reviewsWaiting == 0 && agents.isEmpty && agentsWaiting.isEmpty && newInsights == 0 }
        var isEmpty: Bool { leftOffIsEmpty && whileAwayIsEmpty }
        /// How many things it has to say (for the capsule).
        var count: Int { changes.count + (reviewsWaiting > 0 ? 1 : 0) + agents.count + (agentsWaiting.isEmpty ? 0 : 1) + (newInsights > 0 ? 1 : 0) }
    }

    static let order = ["ai", "agent", "insight", "outside", "editor", "restore"]

    /// The briefing for a return: what you were doing in the hours before `away.from`, and what
    /// changed between `away.from` and now.
    static func briefing(_ away: Return, log: Log, inputs: Inputs, now: Date) -> Briefing {
        var b = Briefing(away: away)
        // Where you left off: the stint you left, up to `leftOffWindow` of it.
        let stintStart = log.stints.last { $0.start < away.from && $0.end <= away.from.addingTimeInterval(1) }?.start ?? away.from
        let since = max(stintStart, away.from.addingTimeInterval(-leftOffWindow))
        var seen = Set<String>()
        for visit in log.notes.reversed() where visit.at >= since && visit.at <= away.from {
            guard inputs.noteExists(visit.path), seen.insert(visit.path).inserted else { continue }
            b.notes.append(visit.path)
            if b.notes.count == 6 { break }
        }
        var apps: [String: (name: String, seconds: TimeInterval, last: Date, documents: [String], titles: [String])] = [:]
        for visit in log.apps where visit.end >= since && visit.start <= away.from {
            let seconds = min(visit.end, away.from).timeIntervalSince(max(visit.start, since))
            var entry = apps[visit.bundleID] ?? (visit.name, 0, visit.end, [], [])
            entry.seconds += max(seconds, 0)
            entry.last = max(entry.last, visit.end)
            if let d = visit.document, !entry.documents.contains(d) { entry.documents.append(d) }
            if let t = visit.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !entry.titles.contains(t) { entry.titles.append(t) }
            apps[visit.bundleID] = entry
        }
        b.apps = apps.filter { $0.value.seconds >= 60 }
            .sorted { $0.value.last != $1.value.last ? $0.value.last > $1.value.last : $0.key < $1.key }
            .prefix(5)
            .map { AppTime(bundleID: $0.key, name: $0.value.name, seconds: $0.value.seconds,
                           documents: Array($0.value.documents.suffix(3).reversed()), titles: Array($0.value.titles.suffix(3).reversed())) }
        // While you were away.
        var byWho: [String: [String]] = [:]
        for change in inputs.changes where change.at > away.from && change.at <= now {
            let who = change.by ?? "outside"
            if !(byWho[who]?.contains(change.path) ?? false) { byWho[who, default: []].append(change.path) }
        }
        // The Chronicle records what it finds before a change as `outside`; a note that a named
        // change (the update, Sidekick, you) also touched belongs only to that one.
        let named = Set(byWho.filter { $0.key != "outside" }.flatMap(\.value))
        byWho["outside"] = byWho["outside"]?.filter { !named.contains($0) }
        byWho = byWho.filter { !$0.value.isEmpty }
        b.changes = byWho.keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
            .map { ChangeGroup(by: $0, notes: byWho[$0] ?? []) }
        b.reviewsWaiting = inputs.reviewsWaiting
        b.agents = inputs.agents.filter { $0.at > away.from && $0.at <= now }.sorted { $0.at > $1.at }
        b.agentsWaiting = inputs.agentsWaiting.sorted()
        if let written = inputs.insightsWritten, written > away.from { b.newInsights = inputs.insightsCount }
        return b
    }

    /// "9 h", "45 min", "2 days".
    static func duration(_ t: TimeInterval) -> String {
        let minutes = Int(t / 60)
        if minutes < 60 { return "\(max(minutes, 1)) min" }
        let hours = Int((t / 3600).rounded())
        if hours < 48 { return "\(hours) h" }
        return "\(Int((t / 86400).rounded())) days"
    }

    // MARK: Storage

    static var folder: URL { URL.sentientSupport.appendingPathComponent("Sessions", isDirectory: true) }
    static var file: URL { folder.appendingPathComponent("sessions.json") }

    static func load(file: URL = file) -> Log {
        guard let data = try? Data(contentsOf: file), let log = try? decoder.decode(Log.self, from: data) else { return Log() }
        return log
    }

    static func save(_ log: Log, file: URL = file) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? encoder.encode(log) else { return }
        try? data.write(to: file, options: .atomic)
    }

    static func erase(folder: URL = folder) {
        try? FileManager.default.removeItem(at: folder)
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()

    // MARK: For Sidekick

    static func json(_ b: Briefing?, log: Log, remembersApps: Bool, now: Date) -> [String: Any] {
        let stamp: (Date) -> String = { ISO8601DateFormatter().string(from: $0) }
        var out: [String: Any] = ["now": stamp(now)]
        if let current = log.stints.last { out["at_the_mac_since"] = stamp(current.start) }
        out["remembers_apps_and_documents"] = remembersApps
        guard let b else { out["last_return"] = NSNull(); return out }
        out["last_return"] = [
            "away_from": stamp(b.away.from), "back_at": stamp(b.away.to), "away": duration(b.away.away),
            "left_off": [
                "notes": b.notes,
                "apps": b.apps.map { ["app": $0.name, "minutes": Int($0.seconds / 60), "documents": $0.documents, "windows": $0.titles] as [String: Any] },
            ],
            "while_away": [
                "note_changes": b.changes.map { ["by": $0.by, "notes": $0.notes] as [String: Any] },
                "ai_changes_awaiting_review": b.reviewsWaiting,
                "agent_runs": b.agents.map { ["agent": $0.name, "at": stamp($0.at), "outcome": $0.outcome ?? "", "summary": $0.summary ?? ""] },
                "agents_waiting_for_approval": b.agentsWaiting,
                "new_insights": b.newInsights,
            ] as [String: Any],
        ] as [String: Any]
        return out
    }
}

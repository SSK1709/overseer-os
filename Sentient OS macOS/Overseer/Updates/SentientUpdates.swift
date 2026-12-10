//
//  SentientUpdates.swift
//  Sentient OS macOS
//
//  The pure side of Sentient Updates: the status Scripts/overseer_update.sh writes
//  (Application Support/SentientOS/Updates/status.json), and the decisions the app makes from it:
//  when to look for a new Sentient OS, when it's safe to install one, and what to say about it.
//  The live side (running the script, notifications) is SentientUpdater.
//  Doc: Overseer/Updates/Documentation - Sentient Updates.md
//

import Foundation

nonisolated enum SentientUpdates {
    /// How often an automatic check runs.
    static let checkInterval: TimeInterval = 24 * 3600
    /// How long the Mac must be left alone before an automatic install quits and relaunches the app.
    static let idleToInstall: TimeInterval = 10 * 60
    /// A step that has said nothing for this long died with its script (the Mac slept or restarted).
    static let staleAfter: TimeInterval = 90 * 60
    /// The Claude Code chat that built the fork; problems are handed to it unless
    /// Updates/claude-session names another.
    static let defaultClaudeSession = "14d1231b-482e-45e9-ade4-2f75a831dce8"

    enum State: String, Codable, Sendable {
        case checking, available, merging, building, testing, ready, installing, updated, upToDate, postponed, problem, offline, rolledBack
    }

    struct Status: Codable, Sendable, Equatable {
        var state: State
        var step: String
        var summary: String
        /// When the script last wrote (seconds since 1970).
        var updated: Double
        /// When a check last finished.
        var checked: Double?
        var branch: String?
        var upstream: String?
        var version: String?
        var commits: String?
        var log: String?
        var report: String?
        var built: String?
    }

    static func decode(_ data: Data) -> Status? { try? JSONDecoder().decode(Status.self, from: data) }

    /// A build Scripts/overseer_deploy.sh installed or set aside (Updates/installed.json, and
    /// Updates/Previous/build.json for the one a rollback would put back).
    struct Build: Codable, Sendable, Equatable {
        var version: String?
        var build: String?
        var commit: String?
        /// When it was installed (seconds since 1970).
        var installed: Double?
    }

    static func decodeBuild(_ data: Data) -> Build? { try? JSONDecoder().decode(Build.self, from: data) }

    /// The build a rollback would put back, if one was kept.
    static func previousURL(in updates: URL) -> URL { updates.appendingPathComponent("Previous/build.json") }
    static func previousAppURL(in updates: URL) -> URL { updates.appendingPathComponent("Previous/Sentient OS.app") }

    /// "Overseer 3.2.4 (build 31) · a1b2c3d · installed 9 Dec 2026 at 22:10"
    static func describe(_ build: Build) -> String {
        var parts = ["Overseer " + (build.version ?? "?") + (build.build.map { " (build \($0))" } ?? "")]
        if let commit = build.commit, !commit.isEmpty { parts.append(commit) }
        if let installed = build.installed {
            parts.append("installed " + Date(timeIntervalSince1970: installed).formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    static func url(in updates: URL) -> URL { updates.appendingPathComponent("status.json") }

    /// A step is running right now (and hasn't gone stale).
    static func isWorking(_ status: Status?, now: Date = Date()) -> Bool {
        guard let status else { return false }
        switch status.state {
        case .checking, .merging, .building, .testing, .installing:
            return now.timeIntervalSince1970 - status.updated < staleAfter
        default: return false
        }
    }

    /// Time for an automatic check: never while one runs or an update waits to be installed, and
    /// otherwise once a day. (After a problem the script itself waits for the fix until Sentient OS
    /// moves on again.)
    static func isDue(_ status: Status?, auto: Bool, now: Date = Date()) -> Bool {
        guard auto, !isWorking(status, now: now) else { return false }
        guard let status else { return true }
        if status.state == .ready || status.state == .postponed { return false }
        guard let checked = status.checked else { return true }
        return now.timeIntervalSince1970 - checked >= checkInterval
    }

    /// Install a ready update by itself only when the Mac has been left alone for a while and
    /// Sentient isn't in the middle of something, since installing quits and relaunches the app.
    static func shouldInstall(_ status: Status?, auto: Bool, idle: TimeInterval, busy: Bool) -> Bool {
        guard auto, !busy, idle >= idleToInstall, let status else { return false }
        return status.state == .ready || status.state == .postponed
    }

    /// The line Settings shows.
    static func headline(_ status: Status?) -> String {
        guard let status else { return "Not checked yet." }
        return status.summary.isEmpty ? status.state.rawValue : status.summary
    }

    /// The notification a newly reached state deserves, if any: (title, body).
    static func notice(_ status: Status) -> (String, String)? {
        let version = status.version.map { "Sentient OS \($0)" } ?? "Sentient OS"
        switch status.state {
        case .updated: return ("Overseer is up to date", "Merged \(version), installed and checked.")
        case .problem: return ("A Sentient OS update needs a fix", status.summary + " Opened in Claude Code.")
        case .ready: return ("\(version) is ready", "Merged, built and tested. Install it from Settings → System, or leave the Mac for a while.")
        case .rolledBack: return ("Overseer rolled back", status.summary)
        default: return nil
        }
    }

    /// A key that changes whenever the script reaches a new state, so each is announced once.
    static func noticeKey(_ status: Status) -> String { "\(status.state.rawValue)@\(Int(status.updated))" }
}

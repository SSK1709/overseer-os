//
//  AgentDisplay.swift
//  Sentient OS macOS
//
//  What an agent with `display: desktop` shows on the desktop: a title, one line under it and up to
//  12 rows (label, value, and optionally the time of day the row is about). The agent fills it in
//  as part of its answer; Sentient keeps the latest one per agent and draws it (AgentDesktopPanels),
//  marking the next timed row itself as the day goes on, so the agent never has to run again just to
//  move the marker. Also: the part of the run's prompt and schema that asks for it, and the plain
//  check of what an agent's instructions ask for that it can't do (shown when approving it).
//  Pure (Foundation only). Doc: Overseer/Agents/Documentation - Agents.md
//

import Foundation

nonisolated struct AgentDisplay: Codable, Sendable, Equatable {
    struct Row: Codable, Sendable, Equatable {
        var label: String
        var value: String
        /// The time of day this row is about, "HH:mm" (24-hour) on the run's day, or nil.
        var at: String?
    }

    var name: String
    var title: String
    var subtitle: String
    var rows: [Row]
    /// When the run that produced it finished.
    var updated: Date

    static let maxRows = 12
    static let maxText = 120

    // MARK: From the agent

    /// The agent's `display` object, tidied: text trimmed and capped, at most 12 rows, times checked.
    /// Nil when there's nothing to show.
    static func from(_ object: Any?, name: String, updated: Date) -> AgentDisplay? {
        guard let obj = object as? [String: Any] else { return nil }
        func text(_ v: Any?) -> String {
            let s = ((v as? String) ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return s.count > maxText ? String(s.prefix(maxText - 1)) + "…" : s
        }
        let rows = ((obj["items"] as? [Any]) ?? (obj["rows"] as? [Any]) ?? []).compactMap { item -> Row? in
            guard let r = item as? [String: Any] else { return nil }
            let label = text(r["label"]), value = text(r["value"])
            guard !label.isEmpty || !value.isEmpty else { return nil }
            return Row(label: label, value: value, at: clock(r["at"] as? String))
        }.prefix(maxRows)
        let title = text(obj["title"]).isEmpty ? name : text(obj["title"])
        guard !rows.isEmpty || !text(obj["subtitle"]).isEmpty else { return nil }
        return AgentDisplay(name: name, title: title, subtitle: text(obj["subtitle"]), rows: Array(rows), updated: updated)
    }

    /// "05:42", "5:42", "17:05" → "05:42" / "17:05"; anything else → nil.
    static func clock(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h), (0..<60).contains(m),
              parts[1].count == 2 else { return nil }
        return String(format: "%02d:%02d", h, m)
    }

    // MARK: As the day goes on

    /// The moment a row is about, on the run's day.
    func date(of row: Row, calendar: Calendar = .current) -> Date? {
        guard let at = row.at, let h = Int(at.prefix(2)), let m = Int(at.suffix(2)) else { return nil }
        return calendar.date(bySettingHour: h, minute: m, second: 0, of: updated)
    }

    /// It's still the day it was made for.
    func isToday(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        calendar.isDate(updated, inSameDayAs: now)
    }

    /// The first timed row still ahead (only on the day it was made for).
    func nextIndex(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard isToday(now: now, calendar: calendar) else { return nil }
        return rows.indices.first { i in date(of: rows[i], calendar: calendar).map { $0 > now } ?? false }
    }

    /// A timed row whose time has gone by (today), or any timed row on a later day.
    func isPast(_ index: Int, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let when = date(of: rows[index], calendar: calendar) else { return false }
        return !isToday(now: now, calendar: calendar) || when <= now
    }

    /// "in 1 h 12 min", "in 8 min", "now".
    static func countdown(to date: Date, from now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        return minutes % 60 == 0 ? "in \(minutes / 60) h" : "in \(minutes / 60) h \(minutes % 60) min"
    }

    /// The footer: "Updated 3:05 PM", or "From yesterday · updates at the next run".
    func footer(now: Date = Date(), calendar: Calendar = .current) -> String {
        if isToday(now: now, calendar: calendar) {
            return "Updated " + updated.formatted(date: .omitted, time: .shortened)
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now).map { calendar.isDate(updated, inSameDayAs: $0) } ?? false
        let day = yesterday ? "yesterday" : updated.formatted(date: .abbreviated, time: .omitted)
        return "From \(day) · updates at its next run"
    }

    // MARK: Storage (Application Support/SentientOS/Agents/Displays)

    static var folder: URL {
        URL.sentientSupport.appendingPathComponent("Agents", isDirectory: true).appendingPathComponent("Displays", isDirectory: true)
    }

    static func file(_ name: String, in folder: URL = folder) -> URL {
        let safe = name.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        return folder.appendingPathComponent(safe + ".json")
    }

    static func load(_ name: String, in folder: URL = folder) -> AgentDisplay? {
        guard let data = try? Data(contentsOf: file(name, in: folder)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(AgentDisplay.self, from: data)
    }

    static func store(_ display: AgentDisplay, in folder: URL = folder) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(display) { try? data.write(to: file(display.name, in: folder), options: .atomic) }
    }

    static func remove(_ name: String, in folder: URL = folder) {
        try? FileManager.default.removeItem(at: file(name, in: folder))
    }

    // MARK: Asking the agent for it

    static let schemaProperty = """
    "display":{"type":"object","additionalProperties":false,"properties":{\
    "title":{"type":"string"},"subtitle":{"type":"string"},\
    "items":{"type":"array","items":{"type":"object","additionalProperties":false,"properties":{\
    "label":{"type":"string"},"value":{"type":"string"},"at":{"type":"string"}},\
    "required":["label","value","at"]}}},\
    "required":["title","subtitle","items"]}
    """

    static let promptSection = """
    DESKTOP DISPLAY
    Sentient shows a small card from you on the user's desktop until your next run. Fill in display:
    - title: a few words (often your name).
    - subtitle: one short line of context, like the date and place.
    - items: up to 12 rows, each a label and a value, short enough for a narrow card. at: the time of
      day the row is about, today, as 24-hour HH:mm (e.g. "17:05"); "" if it isn't about a time.
      Sentient marks the next upcoming row itself as time passes, so don't mark it yourself.
    Put the essentials in display; the report can say more.
    """
}

// MARK: - What instructions ask for that the agent can't do

nonisolated enum AgentReach {
    /// Things the instructions ask for that this agent can't do, in plain words ("show anything on
    /// your desktop or screen"). A conservative word check, so the approval dialog can warn; the run
    /// itself is also told to say what it couldn't do.
    static func outOfReach(_ contract: AgentContract) -> [String] {
        let text = " " + contract.instructions.lowercased() + " "
        func mentions(_ patterns: [String]) -> Bool {
            patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
        }
        var found: [String] = []
        if contract.display != .desktop, contract.engine == .sentient,
           mentions([#"\bdesktop\b"#, #"\bon (my|the) screen\b"#, #"\bwidget\b"#, #"\bpop ?up\b"#, #"\bmenu bar\b"#, #"\bwallpaper\b"#]) {
            found.append("show anything on your desktop or screen (add display: desktop to the contract for a desktop card)")
        }
        if mentions([#"\bemail (me|it|them)\b"#, #"\btext me\b"#, #"\bsend (me )?(a |an )?(message|email|text|dm)\b"#, #"\bmessage me\b"#,
                     #"\bpost (it |this )?(to|in|on)\b"#, #"\bslack\b"#]) {
            found.append("send email or messages")
        }
        if mentions([#"\b(set|add|create) (a |an )?(reminder|alarm|calendar event|event)\b"#, #"\bremind me\b"#]) {
            found.append("set reminders, alarms or calendar events (you do get a notification when each run ends)")
        }
        if contract.engine == .sentient, !contract.browser.allowsOpening,
           mentions([#"\bopen\b[^.\n]{0,40}\b(web ?sites?|web ?pages?|sites?|links?|urls?|tabs?)\b"#,
                     #"\b(in|on) (my |a |the )?(web )?(browser|safari|chrome|firefox|arc)\b"#,
                     #"\bopen https?://"#]) {
            found.append("open websites in your browser (add browser: yes to the contract)")
        }
        if contract.engine == .sentient,
           mentions([#"\b(save|write|export|create) (it |this |that |them )?(to|as|in) (a )?(file|folder|pdf|csv|~/|/)"#,
                     #"\bopen (the )?(app|application|finder)\b"#]) {
            found.append("create files or open apps (only a Claude Code agent with edit access can write files)")
        }
        return found
    }
}

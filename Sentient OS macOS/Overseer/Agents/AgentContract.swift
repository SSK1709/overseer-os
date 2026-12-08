//
//  AgentContract.swift
//  Sentient OS macOS
//
//  An agent is a Markdown file in the knowledge base: `Agents/<Name>.md`. Its frontmatter is the
//  contract (when it runs, which recorded edits it may make, whether it may search the web, where
//  it sits in the Starchart); its body is the instructions. The file name is the agent's name.
//
//      ---
//      schedule: weekdays 08:30        manual · hourly · every 6 hours · daily 09:00 ·
//                                      weekdays 08:30 · weekly mon 09:00
//      edits: link_notes               none (default) · link_notes
//      web: no                         yes / no (default no)
//      system: Projects                the solar system it joins (default: Agents)
//      engine: sentient                sentient (default) · claude-code
//      folder: ~/Desktop/Attendance    claude-code only: where it works (default: the knowledge base)
//      access: read                    claude-code only: read (default) · edit · full
//      display: desktop                none (default) · desktop: a card on your desktop (sentient only)
//      browser: yes                    no (default) · yes · aladhan.com, …: pages it may open (sentient only)
//      ---
//      # Morning Brief
//      Read what changed overnight and write me a short brief…
//
//  engine: sentient (default): a read-only model run over the knowledge base; it always writes its
//  report, and may make only the edits listed, through the Overseer action registry (recorded,
//  undoable). engine: claude-code: your own Claude Code (`claude -p`, with your login, MCP servers
//  and skills) works in `folder` with the tools `access` allows; its final message is the report.
//  Pure parsing and scheduling: no I/O, so tests can drive it directly.
//  Used by OverseerAgentRegistry, AgentRunner, AgentScheduler. Doc: Overseer/Agents/Documentation - Agents.md
//

import Foundation
import CryptoKit

nonisolated enum AgentSchedule: Sendable, Equatable {
    case manual
    case everyHours(Int)                         // 1…24, counted from the last run
    case daily(hour: Int, minute: Int)
    case weekdays(hour: Int, minute: Int)
    case weekly(weekday: Int, hour: Int, minute: Int)   // weekday: 1 = Sunday … 7 = Saturday

    static let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    static let dayNames = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]

    /// Parses `manual`, `hourly`, `every 6 hours` / `every 6h`, `daily 09:00`, `weekdays 8:30`,
    /// `weekly mon 09:00`. Time defaults to 09:00. Nil when it can't be read.
    init?(_ raw: String) {
        let words = raw.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let head = words.first else { self = .manual; return }
        func time(_ s: String?) -> (Int, Int)? {
            guard let s else { return (9, 0) }
            let parts = s.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
            return (parts[0], parts[1])
        }
        switch head {
        case "manual", "never", "off":
            guard words.count == 1 else { return nil }
            self = .manual
        case "hourly":
            guard words.count == 1 else { return nil }
            self = .everyHours(1)
        case "every":
            var rest = words.dropFirst().joined()                   // "6hours", "6h", "6hrs"
            for unit in ["hours", "hour", "hrs", "hr", "h"] where rest.hasSuffix(unit) { rest = String(rest.dropLast(unit.count)); break }
            guard let n = Int(rest), (1...24).contains(n) else { return nil }
            self = .everyHours(n)
        case "daily":
            guard words.count <= 2, let t = time(words.dropFirst().first) else { return nil }
            self = .daily(hour: t.0, minute: t.1)
        case "weekdays":
            guard words.count <= 2, let t = time(words.dropFirst().first) else { return nil }
            self = .weekdays(hour: t.0, minute: t.1)
        case "weekly":
            guard words.count >= 2, words.count <= 3,
                  let day = Self.days.firstIndex(where: { words[1].hasPrefix($0) }),
                  let t = time(words.count == 3 ? words[2] : nil) else { return nil }
            self = .weekly(weekday: day + 1, hour: t.0, minute: t.1)
        default:
            return nil
        }
    }

    /// The first time strictly after `date` that this schedule fires. Nil for manual.
    func next(after date: Date, calendar: Calendar = .current) -> Date? {
        func at(_ hour: Int, _ minute: Int, matching ok: (Date) -> Bool) -> Date? {
            var day = calendar.startOfDay(for: date)
            for _ in 0..<15 {
                if let candidate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                   candidate > date, ok(candidate) { return candidate }
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
                day = tomorrow
            }
            return nil
        }
        switch self {
        case .manual: return nil
        case .everyHours(let n): return date.addingTimeInterval(TimeInterval(n) * 3600)
        case .daily(let h, let m): return at(h, m) { _ in true }
        case .weekdays(let h, let m): return at(h, m) { !calendar.isDateInWeekend($0) }
        case .weekly(let wd, let h, let m): return at(h, m) { calendar.component(.weekday, from: $0) == wd }
        }
    }

    /// "Weekdays at 08:30".
    var label: String {
        func t(_ h: Int, _ m: Int) -> String { String(format: "%02d:%02d", h, m) }
        switch self {
        case .manual: return "Runs when you ask"
        case .everyHours(1): return "Every hour"
        case .everyHours(let n): return "Every \(n) hours"
        case .daily(let h, let m): return "Daily at \(t(h, m))"
        case .weekdays(let h, let m): return "Weekdays at \(t(h, m))"
        case .weekly(let wd, let h, let m): return "\(Self.dayNames[wd - 1]) at \(t(h, m))"
        }
    }
}

/// Who carries out the instructions.
nonisolated enum AgentEngine: String, Sendable, Equatable {
    case sentient                    // Sentient's own read-only model run (the default)
    case claudeCode                  // your Claude Code, headless (`claude -p`), in a folder you name

    var label: String { self == .sentient ? "Sentient" : "Claude Code" }
}

/// Where an agent's result is shown besides its report note.
nonisolated enum AgentDisplayPlace: String, Sendable, Equatable {
    case none
    case desktop                     // a card on the desktop, behind your windows (AgentDesktopPanels)
}

/// What a Claude Code agent may do with its tools.
nonisolated enum AgentAccess: String, Sendable, Equatable {
    case read                        // read and search files (and the web, if web: yes); change nothing
    case edit                        // also create and edit files; no shell commands
    case full                        // anything Claude Code can do, commands included, unasked

    var label: String {
        switch self {
        case .read: "It can read files in that folder and your knowledge base, but not change them."
        case .edit: "It can read, create and edit files there (no shell commands)."
        case .full: "It can do anything Claude Code can do there, including running commands, without asking first."
        }
    }
}

nonisolated struct AgentContract: Sendable, Equatable {
    /// The edits an agent may be allowed: reversible registry actions (recorded, undoable).
    /// Read actions are unnecessary (it reads the files), interface actions would move the user's
    /// windows while they work, and restore_note needs version ids an agent can't look up.
    static let grantableEdits = ["overseer_link_notes"]
    static let folder = "Agents"
    static let reportsFolder = "Reports"
    static let defaultSystem = "Agents"

    let name: String
    let url: URL
    let path: String                 // relative to the knowledge base, e.g. "Agents/Morning Brief.md"
    let schedule: AgentSchedule
    let edits: [String]              // full action names, each in grantableEdits
    let web: Bool
    let system: String
    let instructions: String         // the body, frontmatter removed
    var engine: AgentEngine = .sentient
    var folder: String? = nil        // claude-code: its working folder, ~ expanded; nil = the knowledge base
    var access: AgentAccess = .read  // claude-code: its tools
    var display: AgentDisplayPlace = .none
    var browser: AgentBrowserAccess = .none
    let hash: String                 // SHA-256 of the whole file: what the user approves
    let problems: [String]           // anything that keeps it from running, in plain words

    var id: URL { SkyEntityKind.agent.identity(name) ?? URL(string: "overseer-agent:agent")! }
    var isValid: Bool { problems.isEmpty }
    var reportPath: String { "\(Self.folder)/\(Self.reportsFolder)/\(name).md" }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func parse(_ text: String, url: URL, path: String) -> AgentContract {
        let name = url.deletingPathExtension().lastPathComponent
        var fields: [String: String] = [:]
        var body = text
        var problems: [String] = []
        let lines = text.components(separatedBy: "\n")
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for line in lines[1..<end] {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
                guard let colon = trimmed.firstIndex(of: ":") else { problems.append("Can't read the line “\(trimmed)”."); continue }
                let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("[") && value.hasSuffix("]") { value = String(value.dropFirst().dropLast()) }
                if value.count >= 2, let q = value.first, q == "\"" || q == "'", value.last == q { value = String(value.dropFirst().dropLast()) }
                fields[key] = value
            }
            body = lines[(end + 1)...].joined(separator: "\n")
        } else {
            problems.append("It has no contract: start the file with a --- block (schedule, edits).")
        }

        let known: Set<String> = ["schedule", "edits", "web", "system", "engine", "folder", "access", "display", "browser"]
        for key in fields.keys.sorted() where !known.contains(key) { problems.append("Unknown setting “\(key)”.") }

        var schedule = AgentSchedule.manual
        if let raw = fields["schedule"] {
            if let parsed = AgentSchedule(raw) { schedule = parsed }
            else { problems.append("Can't read the schedule “\(raw)”.") }
        }
        var edits: [String] = []
        for raw in (fields["edits"] ?? "").split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() })
        where !raw.isEmpty && raw != "none" {
            let full = raw.hasPrefix("overseer_") ? raw : "overseer_" + raw
            if grantableEdits.contains(full) { if !edits.contains(full) { edits.append(full) } }
            else { problems.append("“\(raw)” isn't an edit an agent can be given (allowed: link_notes).") }
        }
        var web = false
        if let raw = fields["web"]?.lowercased() {
            switch raw {
            case "yes", "true", "on": web = true
            case "no", "false", "off", "": web = false
            default: problems.append("web should be yes or no.")
            }
        }
        var engine = AgentEngine.sentient
        if let raw = fields["engine"]?.lowercased() {
            switch raw.replacingOccurrences(of: " ", with: "-") {
            case "", "sentient": engine = .sentient
            case "claude-code", "claudecode", "claude": engine = .claudeCode
            default: problems.append("engine should be sentient or claude-code.")
            }
        }
        var access = AgentAccess.read
        if let raw = fields["access"]?.lowercased(), !raw.isEmpty {
            if let a = AgentAccess(rawValue: raw) { access = a } else { problems.append("access should be read, edit or full.") }
            if engine != .claudeCode { problems.append("access only applies with engine: claude-code.") }
        }
        var folder: String?
        if let raw = fields["folder"], !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            if engine != .claudeCode { problems.append("folder only applies with engine: claude-code.") }
            else if !expanded.hasPrefix("/") { problems.append("folder should be a full path, like ~/Desktop/Project.") }
            else { folder = (expanded as NSString).standardizingPath }
        }
        if engine == .claudeCode && !edits.isEmpty {
            problems.append("A Claude Code agent makes its own changes: use access (read, edit or full) instead of edits.")
        }
        var display = AgentDisplayPlace.none
        if let raw = fields["display"]?.lowercased(), !raw.isEmpty {
            if let d = AgentDisplayPlace(rawValue: raw) { display = d } else { problems.append("display should be none or desktop.") }
            if display == .desktop && engine == .claudeCode { problems.append("display: desktop works only with Sentient's own engine.") }
        }
        var browser = AgentBrowserAccess.none
        if let raw = fields["browser"] {
            if let b = AgentBrowserAccess(raw) { browser = b } else { problems.append("browser should be yes, no, or a list of sites like aladhan.com.") }
            if browser.allowsOpening && engine == .claudeCode { problems.append("browser works only with Sentient's own engine.") }
        }
        let system = fields["system"].map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } ?? defaultSystem
        let instructions = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if instructions.isEmpty { problems.append("It has no instructions below the contract.") }
        if SkyEntityKind.agent.identity(name) == nil { problems.append("Its file name needs letters or digits.") }
        return AgentContract(name: name, url: url, path: path, schedule: schedule, edits: edits, web: web,
                             system: system, instructions: instructions, engine: engine, folder: folder, access: access,
                             display: display, browser: browser, hash: hash(text), problems: problems)
    }

    /// The file a new agent starts as.
    static func template(name: String) -> String {
        """
        ---
        schedule: manual
        edits: none
        web: no
        system: \(defaultSystem)
        ---
        # \(name)

        Write what this agent should do each time it runs, as you would brief a person.
        It reads your knowledge base (it can't change notes unless you list edits above) and
        writes a report to Agents/Reports/\(name).md.

        Schedules: manual · hourly · every 6 hours · daily 09:00 · weekdays 08:30 · weekly mon 09:00
        Edits it may make: link_notes (add a Related link between two notes)
        To show its result on your desktop as a small card, add: display: desktop
        To let it open web pages in your browser, add: browser: yes (or browser: site.com, other.org)
        To have your Claude Code do the work instead (your login, MCP servers and skills), add:
          engine: claude-code   folder: ~/path/to/work/in   access: read · edit · full
        (full lets it run commands unattended; edits don't apply to it)
        Nothing runs until you approve the agent from its star in the Starchart (right-click).
        Any change to this file pauses it until you approve it again.
        """
    }
}

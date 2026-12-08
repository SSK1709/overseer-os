//
//  ObeliskCommand.swift
//  Sentient OS macOS
//
//  "Command the Obelisk": the user describes an agent in their own words in the obelisk's panel,
//  and one hermetic model run (no tools, no files) turns that into a contract: a name, a schedule,
//  web, edits or a Claude Code engine, and the instructions. The app checks every field (an
//  unreadable schedule becomes manual, an unknown engine sentient, a relative folder is dropped),
//  writes `Agents/<Name>.md` as a recorded change, and the agent appears in the sky waiting for
//  approval like any other: nothing runs until the user approves it.
//  Pure: prompt, schema, parse, contract text. The live call is AgentScheduler.commandObelisk.
//  Doc: Overseer/Agents/Documentation - Agents.md
//

import Foundation

nonisolated enum ObeliskCommand {

    /// What the model proposes.
    struct Draft: Sendable, Equatable {
        var name: String
        var schedule: String
        var web: Bool
        var edits: Bool                  // link_notes
        var engine: AgentEngine
        var folder: String?
        var access: AgentAccess
        var instructions: String
        var desktop = false              // display: desktop
        var browser = false              // browser: yes
    }

    static let maxRequest = 2000

    static let schema = """
    {"type":"object","additionalProperties":false,"properties":{\
    "name":{"type":"string"},"schedule":{"type":"string"},"web":{"type":"boolean"},"link_notes":{"type":"boolean"},\
    "engine":{"type":"string","enum":["sentient","claude-code"]},"folder":{"type":"string"},\
    "access":{"type":"string","enum":["read","edit","full"]},"instructions":{"type":"string"},"desktop":{"type":"boolean"},"browser":{"type":"boolean"}},\
    "required":["name","schedule","web","link_notes","engine","folder","access","instructions","desktop","browser"]}
    """

    static func prompt(_ request: String, existing: [String], now: Date, timeZone: TimeZone = .current) -> String {
        let when = now.formatted(Date.FormatStyle(date: .complete, time: .shortened, timeZone: timeZone))
        let asked = request.count > maxRequest ? String(request.prefix(maxRequest)) : request
        return """
        You design agents for Sentient, the user's knowledge base app. It is \(when). An agent is an
        automation: on a schedule it reads the user's knowledge base (Markdown notes written from their
        email, calendar, files and activity) and writes them a report. The user has asked for one, in their
        own words below. Turn that into the agent's contract.

        - name: 1 to 4 words, Title Case, letters, digits and spaces only. Not one of: \(existing.isEmpty ? "(none yet)" : existing.joined(separator: ", ")).
        - schedule: exactly one of: manual · hourly · every N hours (N 1-24) · daily HH:MM · weekdays HH:MM ·
          weekly mon HH:MM (sun…sat), 24-hour time. Use what the user said; if they gave no timing, manual.
        - web: true only if the work needs the internet.
        - link_notes: true only if the user wants it to connect related notes.
        - engine: "claude-code" only if the user asks for Claude Code, or the work needs to act outside the
          knowledge base (change files in a project folder, run commands, use their tools). Otherwise "sentient".
        - folder: for claude-code, the full path it should work in if the user named one (~ allowed); else "".
        - access: for claude-code, "read" unless it must change files ("edit") or run commands ("full").
          For sentient, "read".
        - desktop: true if the user wants the result shown on their desktop or screen (a small card Sentient
          keeps on the desktop). Only with engine "sentient".
        - browser: true if the user wants it to open a website or page in their browser. Only with engine
          "sentient".
        - instructions: the agent's brief, written to the agent in the second person, 3 to 8 sentences:
          what to look at, what to produce, what to leave out. Plain text, no Markdown headings.

        THE USER'S REQUEST
        <<<
        \(asked)
        >>>

        Answer with JSON only: {"name": "...", "schedule": "...", "web": false, "link_notes": false,
        "engine": "sentient", "folder": "", "access": "read", "instructions": "...", "desktop": false, "browser": false}.
        """
    }

    /// The model's answer, every field checked; nil without a usable name and instructions.
    static func parse(_ result: String, existing: [String] = []) -> Draft? {
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
              let obj = (try? JSONSerialization.jsonObject(with: Data(text[s...e].utf8))) as? [String: Any] else { return nil }
        let rawName = (obj["name"] as? String) ?? ""
        let words = rawName.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == " " ? String($0) : " " }
            .joined().split(separator: " ").prefix(6)
        var name = words.joined(separator: " ")
        let instructions = ((obj["instructions"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !instructions.isEmpty else { return nil }
        // Never over an existing agent: "Inbox Sweep 2".
        let taken = Set(existing.map { $0.lowercased() })
        if taken.contains(name.lowercased()) {
            var n = 2
            while taken.contains("\(name) \(n)".lowercased()) { n += 1 }
            name = "\(name) \(n)"
        }
        let schedule = (obj["schedule"] as? String).flatMap { raw -> String? in
            let t = raw.trimmingCharacters(in: .whitespaces).lowercased()
            return AgentSchedule(t) == nil ? nil : t
        } ?? "manual"
        let engine: AgentEngine = ((obj["engine"] as? String) ?? "").lowercased() == "claude-code" ? .claudeCode : .sentient
        var folder: String?
        var access = AgentAccess.read
        if engine == .claudeCode {
            let raw = ((obj["folder"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("/") || raw.hasPrefix("~/") { folder = raw }
            access = AgentAccess(rawValue: (obj["access"] as? String) ?? "") ?? .read
        }
        return Draft(name: name, schedule: schedule, web: obj["web"] as? Bool ?? false,
                     edits: engine == .sentient && (obj["link_notes"] as? Bool ?? false),
                     engine: engine, folder: folder, access: access, instructions: instructions,
                     desktop: engine == .sentient && (obj["desktop"] as? Bool ?? false),
                     browser: engine == .sentient && (obj["browser"] as? Bool ?? false))
    }

    /// The contract file for a draft.
    static func contract(_ d: Draft) -> String {
        var lines = ["---", "schedule: \(d.schedule)", "edits: \(d.edits ? "link_notes" : "none")", "web: \(d.web ? "yes" : "no")",
                     "system: \(AgentContract.defaultSystem)"]
        if d.engine == .claudeCode {
            lines.append("engine: claude-code")
            if let folder = d.folder { lines.append("folder: \(folder)") }
            lines.append("access: \(d.access.rawValue)")
        }
        if d.desktop { lines.append("display: desktop") }
        if d.browser { lines.append("browser: yes") }
        lines += ["---", "# \(d.name)", "", d.instructions]
        return lines.joined(separator: "\n") + "\n"
    }
}

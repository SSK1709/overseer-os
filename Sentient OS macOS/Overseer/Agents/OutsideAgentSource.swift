//
//  OutsideAgentSource.swift
//  Sentient OS macOS
//
//  Agents that already run on this Mac outside Sentient, shown in the Starchart next to its own
//  (the same set the Cowork Dashboard tracks):
//    - your own scheduled scripts: user launch agents (~/Library/LaunchAgents) that run a script
//      kept in your home folder (not an app's helper), e.g. the class auto-answer job. Schedule
//      from the plist; the latest status from the last line of its log (StandardOutPath).
//    - Claude routines the Cowork Dashboard follows (its routines.json), while they're enabled.
//    - Claude desktop scheduled tasks (scheduled-tasks.json), while they're enabled.
//  Look-only: Sentient doesn't run, approve or change them, and reads nothing on the Desktop (no
//  folder-access prompt), only plists, logs and app data under ~/Library.
//  Registered in SkyEntitySources.all. Doc: Overseer/Agents/Documentation - Agents.md
//

import Foundation

struct OutsideAgentSource: SkyEntitySource {
    var kind: SkyEntityKind { .agent }

    func entities(in vault: KnowledgeVault) -> [SkyEntity] {
        Self.entities(home: Self.homeOverride ?? FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Tests point this at a fixture home so the sky never shows the machine's real agents.
    nonisolated(unsafe) static var homeOverride: URL?

    nonisolated static let system = AgentContract.defaultSystem
    nonisolated static let scriptExtensions: Set<String> = ["py", "sh", "js", "mjs", "rb", "swift", "ts", "zsh", "bash"]

    nonisolated static func entities(home: URL, now: Date = Date()) -> [SkyEntity] {
        launchAgents(home: home, now: now) + routines(home: home) + scheduledTasks(home: home)
    }

    nonisolated static func entity(_ name: String, _ preview: String, recently: Bool = false) -> SkyEntity? {
        guard let id = SkyEntityKind.agent.identity("outside " + name) else { return nil }
        return SkyEntity(id: id, title: name, preview: preview, system: system, weight: 220, recentlyChanged: recently)
    }

    // MARK: Scheduled scripts (launchd)

    nonisolated static func launchAgents(home: URL, now: Date) -> [SkyEntity] {
        let dir = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let library = home.appendingPathComponent("Library").path + "/"
        return files.filter { $0.hasSuffix(".plist") }.sorted().compactMap { file -> SkyEntity? in
            guard let data = FileManager.default.contents(atPath: dir.appendingPathComponent(file).path),
                  let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  plist["Disabled"] as? Bool != true else { return nil }
            let args = plist["ProgramArguments"] as? [String] ?? (plist["Program"] as? String).map { [$0] } ?? []
            guard let script = args.first(where: { a in
                a.hasPrefix(home.path + "/") && !a.hasPrefix(library) && scriptExtensions.contains((a as NSString).pathExtension.lowercased())
            }) else { return nil }
            let name = title(fromScript: script)
            var parts = [schedule(plist)]
            var recently = false
            if let log = (plist["StandardOutPath"] as? String) ?? (plist["StandardErrorPath"] as? String),
               let (when, text) = lastLogLine(URL(fileURLWithPath: log)) {
                let age = when.map { now.timeIntervalSince($0) }
                if let age, age < 2 * 3600, text.hasPrefix("Watching") || text.hasPrefix("Running") { parts[0] = "Running now" }
                parts.append(text + (when.map { " (" + $0.formatted(date: .abbreviated, time: .shortened) + ")" } ?? ""))
                recently = age.map { $0 < 86_400 } ?? false
            }
            return entity(name, "Runs outside Sentient · " + parts.joined(separator: " · "), recently: recently)
        }
    }

    /// `auto_answer.py` → "Auto Answer".
    nonisolated static func title(fromScript path: String) -> String {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// "Mon, Wed, Fri at 10:05", "Every 30 min", "At login".
    nonisolated static func schedule(_ plist: [String: Any]) -> String {
        let raw = plist["StartCalendarInterval"]
        let entries = (raw as? [[String: Any]]) ?? (raw as? [String: Any]).map { [$0] } ?? []
        if !entries.isEmpty {
            let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            var byTime: [String: [Int]] = [:]
            var order: [String] = []
            for e in entries {
                let h = e["Hour"] as? Int, m = e["Minute"] as? Int ?? 0
                let time = h.map { String(format: "%02d:%02d", $0, m) } ?? String(format: "every hour at :%02d", m)
                if byTime[time] == nil { order.append(time); byTime[time] = [] }
                if let w = e["Weekday"] as? Int { byTime[time]!.append(w % 7) }
            }
            return order.map { time in
                let w = Set(byTime[time]!).sorted { ($0 + 6) % 7 < ($1 + 6) % 7 }   // Monday first
                let when = w.isEmpty ? "Daily" : w.map { days[$0] }.joined(separator: ", ")
                return time.hasPrefix("every") ? "\(when), \(time)" : "\(when) at \(time)"
            }.joined(separator: "; ")
        }
        if let s = plist["StartInterval"] as? Int { return s % 3600 == 0 ? "Every \(s / 3600) h" : "Every \(max(1, s / 60)) min" }
        return plist["RunAtLoad"] as? Bool == true ? "At login" : "On demand"
    }

    /// The log's last non-empty line, with its leading "YYYY-MM-DD HH:MM:SS" time if it has one.
    /// Reads only the file's tail.
    nonisolated static func lastLogLine(_ url: URL) -> (Date?, String)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
        guard let data = try? handle.readToEnd(),
              let line = String(decoding: data, as: UTF8.self).split(separator: "\n")
                .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let text = String(line).trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if text.count > 19, let d = f.date(from: String(text.prefix(19))) {
            let rest = text.dropFirst(19).trimmingCharacters(in: .whitespaces)
            return (d, rest.count > 120 ? String(rest.prefix(119)) + "…" : rest)
        }
        return (nil, text.count > 120 ? String(text.prefix(119)) + "…" : text)
    }

    // MARK: Claude routines and scheduled tasks

    nonisolated static func routines(home: URL) -> [SkyEntity] {
        let file = home.appendingPathComponent("Library/Application Support/Cowork Dashboard/routines.json")
        guard let data = FileManager.default.contents(atPath: file.path),
              let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        return all.keys.sorted().compactMap { key -> SkyEntity? in
            guard let trigger = (all[key] as? [String: Any])?["trigger"] as? [String: Any],
                  trigger["enabled"] as? Bool == true, let name = trigger["name"] as? String else { return nil }
            let cron = (trigger["cron"] as? String).map { " · " + $0.replacingOccurrences(of: #"CRON_TZ=\S+\s*"#, with: "", options: .regularExpression) } ?? ""
            return entity(name, "Claude routine" + cron)
        }
    }

    nonisolated static func scheduledTasks(home: URL) -> [SkyEntity] {
        let base = home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
        let fm = FileManager.default
        var out: [SkyEntity] = []
        var seen = Set<String>()
        for kind in ["claude-code-sessions", "local-agent-mode-sessions"] {
            let top = base.appendingPathComponent(kind)
            for a in (try? fm.contentsOfDirectory(atPath: top.path)) ?? [] {
                for b in (try? fm.contentsOfDirectory(atPath: top.appendingPathComponent(a).path)) ?? [] {
                    let file = top.appendingPathComponent(a).appendingPathComponent(b).appendingPathComponent("scheduled-tasks.json")
                    guard let data = fm.contents(atPath: file.path),
                          let tasks = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["scheduledTasks"] as? [[String: Any]] else { continue }
                    for t in tasks where t["enabled"] as? Bool != false {
                        guard let name = (t["title"] ?? t["name"] ?? t["description"]) as? String,
                              seen.insert(((t["id"] ?? t["taskId"]) as? String) ?? name).inserted else { continue }
                        let when = ((t["cronExpression"] ?? t["schedule"] ?? t["cron"]) as? String).map { " · " + $0 } ?? ""
                        if let e = entity(name, "Claude scheduled task" + when) { out.append(e) }
                    }
                }
            }
        }
        return out
    }
}

//
//  KnowledgeActions.swift
//  Sentient OS macOS
//
//  The first Overseer actions: showing notes in the Starchart, reading the Chronicle,
//  and small, recorded changes (restore a version, link two notes, add a note). Every change goes through
//  `Chronicle.recordChange`, so the user can see it in History and undo it there.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import Foundation

nonisolated enum KnowledgeActions {
    static let all: [OverseerAction] = [showNotes, openHistory, openReview, changes, noteHistory, restoreNote, linkNotes, addNote, insights, runAgent]

    private static var noteProperty: [String: Any] { ["type": "string", "minLength": 1, "maxLength": 500,
        "description": "A vault-relative path such as \"Projects/Atlas.md\", or a note's exact title."] }

    // MARK: Show

    static let showNotes = OverseerAction(
        name: "overseer_show_notes", risk: .interface,
        summary: "Open Sentient's Knowledge window on the Starchart with these notes lit and labelled, so the user can see them in context. Optionally open one in the reader. Changes nothing on disk.",
        properties: { [
            "notes": ["type": "array", "minItems": 1, "maxItems": 12, "items": noteProperty],
            "open": noteProperty.merging(["description": "Optional: one of the notes to open in the reader."]) { $1 },
        ] },
        required: ["notes"],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["notes", "open"])
            var notes: [OverseerNotes.Note] = []
            for reference in try arguments.strings("notes", count: 1...12) {
                let note = try OverseerNotes.resolve(reference, root: context.root)
                if !notes.contains(note) { notes.append(note) }
            }
            let open = try arguments.optionalString("open").map { try OverseerNotes.resolve($0, root: context.root) }
            let urls = notes.map(\.url) + (open.map { [$0.url] } ?? []).filter { url in !notes.contains { $0.url == url } }
            await context.ui.spotlight(urls: urls, open: open?.url)
            return try OverseerJSON.encode(["displayed": true, "notes": notes.map(\.path),
                                            "opened": open?.path ?? NSNull()])
        })

    static let openHistory = OverseerAction(
        name: "overseer_open_history", risk: .interface,
        summary: "Open a note in Sentient's Knowledge reader with its History window showing: every recorded version, what changed in each, and a Restore button the user can press. Use when the user wants to see or browse a note's history themselves. Changes nothing on disk.",
        properties: { ["note": noteProperty] },
        required: ["note"],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["note"])
            let note = try OverseerNotes.resolve(try arguments.string("note"), root: context.root)
            await context.ui.showHistory(url: note.url)
            return try OverseerJSON.encode(["displayed": true, "note": note.path,
                                            "versions": context.chronicle.versions(of: note.path).count])
        })

    static let openReview = OverseerAction(
        name: "overseer_open_review", risk: .interface,
        summary: "Open Sentient's Review window: every note the nightly update created, changed or deleted that the user has not reviewed, with the changes and Keep / Revert buttons for the user to press, plus fixes proposed from Insights with Apply / Dismiss. Use when the user wants to review or check what the AI changed. Changes nothing on disk; never keep or revert on the user's behalf.",
        properties: { [:] },
        required: [],
        perform: { data, context in
            _ = try OverseerArguments(data, allowed: [])
            let pending = context.chronicle.pendingReviews()
            await context.ui.showReview()
            let fixes = InsightFixes.current(root: context.root)
            return try OverseerJSON.encode(["displayed": true, "awaiting_review": pending.count,
                                            "notes": pending.prefix(20).map { ["path": $0.path, "change": $0.kind.rawValue] },
                                            "proposed_fixes": fixes.prefix(20).map { ["fix": $0.title, "summary": $0.summary] }])
        })

    static let insights = OverseerAction(
        name: "overseer_knowledge_insights", risk: .read,
        summary: "What Sentient noticed reading the whole knowledge base: notes that should link to each other, possible duplicates, facts that may be out of date, emerging topics across solar systems, and a one-line summary of each solar system. Each suggestion is checked against the notes as they are now. Changes nothing.",
        properties: { [:] },
        required: [],
        perform: { data, context in
            _ = try OverseerArguments(data, allowed: [])
            return try OverseerJSON.encode(KnowledgeInsights.json(KnowledgeInsights.current(root: context.root)))
        })

    // MARK: Read the Chronicle

    static let changes = OverseerAction(
        name: "overseer_knowledge_changes", risk: .read,
        summary: "What changed in the knowledge base recently, from the Chronicle: notes created, edited and deleted, links added and removed, and who caused each change (ai = nightly update, editor = the user, agent = Sidekick, outside = another app, restore = History).",
        properties: { [
            "since_hours": ["type": "number", "minimum": 1, "maximum": 720, "description": "How far back to look. Default 24."],
        ] },
        required: [],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["since_hours"])
            let hours = try arguments.optionalNumber("since_hours", range: 1...720) ?? 24
            let since = Date().addingTimeInterval(-hours * 3600)
            let events = context.chronicle.events(since: since)
            let limit = 300
            let kept = events.suffix(limit)
            var order: [String] = []
            var byPath: [String: [[String: Any]]] = [:]
            for event in kept {
                if byPath[event.path] == nil { order.append(event.path) }
                var entry: [String: Any] = ["at": OverseerJSON.timestamp(event.at), "kind": event.kind.rawValue,
                                            "by": event.reason?.rawValue ?? "unknown"]
                if let detail = event.detail { entry["link"] = detail }
                byPath[event.path, default: []].append(entry)
            }
            return try OverseerJSON.encode([
                "since": OverseerJSON.timestamp(since),
                "history_starts": context.chronicle.earliestSnapshot().map(OverseerJSON.timestamp) ?? NSNull(),
                "notes": order.map { ["path": $0, "changes": byPath[$0] ?? []] },
                "truncated": events.count > limit,
            ])
        })

    static let noteHistory = OverseerAction(
        name: "overseer_note_history", risk: .read,
        summary: "Every recorded version of one note, newest first, with who caused it. Pass version to also get that version's full text.",
        properties: { [
            "note": noteProperty,
            "version": ["type": "integer", "minimum": 1, "description": "Optional: a version id from this tool's list, to read its text."],
        ] },
        required: ["note"],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["note", "version"])
            let note = try OverseerNotes.resolve(try arguments.string("note"), root: context.root)
            let versions = context.chronicle.versions(of: note.path)
            var result: [String: Any] = [
                "note": note.path,
                "versions": versions.prefix(50).map { ["version": $0.snapshot, "at": OverseerJSON.timestamp($0.at),
                                                       "by": $0.reason.rawValue, "bytes": $0.size] },
            ]
            if let wanted = try arguments.optionalNumber("version", range: 1...Double(Int64.max)) {
                guard let version = versions.first(where: { Double($0.snapshot) == wanted }),
                      let text = context.chronicle.content(hash: version.hash) else {
                    throw OverseerActionError.arguments("version \(Int64(wanted)) is not a recorded version of \(note.path)")
                }
                let limit = 60_000
                result["text"] = String(text.prefix(limit))
                result["text_truncated"] = text.count > limit
            }
            return try OverseerJSON.encode(result)
        })

    // MARK: Recorded changes

    static let restoreNote = OverseerAction(
        name: "overseer_restore_note", risk: .reversible,
        summary: "Put one note back to an earlier recorded version. The current text is recorded first, so the user can undo this from the note's History. Only when the user asked for it.",
        properties: { [
            "note": noteProperty,
            "version": ["type": "integer", "minimum": 1, "description": "A version id from overseer_note_history."],
        ] },
        required: ["note", "version"],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["note", "version"])
            let note = try OverseerNotes.resolve(try arguments.string("note"), root: context.root)
            guard let wanted = try arguments.optionalNumber("version", range: 1...Double(Int64.max)) else {
                throw OverseerActionError.arguments("version is required")
            }
            let versions = context.chronicle.versions(of: note.path)
            guard let version = versions.first(where: { Double($0.snapshot) == wanted }),
                  let text = context.chronicle.content(hash: version.hash) else {
                throw OverseerActionError.arguments("version \(Int64(wanted)) is not a recorded version of \(note.path)")
            }
            guard await !context.ui.editorBusy else { throw OverseerActionError.editorBusy }
            if version.snapshot == versions.first?.snapshot,
               (try? String(contentsOf: note.url, encoding: .utf8)) == text {
                return try OverseerJSON.encode(["note": note.path, "restored": false, "reason": "already the current version"])
            }
            do { try context.chronicle.restore(path: note.path, content: text, root: context.root, reason: .agent) }
            catch { throw OverseerActionError.failed(error.localizedDescription) }
            await context.ui.vaultChanged()
            return try OverseerJSON.encode(["note": note.path, "restored": true, "version": version.snapshot,
                                            "undo": "The replaced text is kept in this note's History."])
        })

    static let linkNotes = OverseerAction(
        name: "overseer_link_notes", risk: .reversible,
        summary: "Add a [[wikilink]] from one note to another as a \"Related: [[Target]]\" line at the end of the first note, if it does not already link there. Recorded in the Chronicle and undoable from History. Only when the user asked for it.",
        properties: { [
            "from": noteProperty.merging(["description": "The note that gains the link."]) { $1 },
            "to": noteProperty.merging(["description": "The note it should link to."]) { $1 },
        ] },
        required: ["from", "to"],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["from", "to"])
            let from = try OverseerNotes.resolve(try arguments.string("from"), root: context.root)
            let to = try OverseerNotes.resolve(try arguments.string("to"), root: context.root)
            guard from != to else { throw OverseerActionError.arguments("a note cannot link to itself") }
            guard await !context.ui.editorBusy else { throw OverseerActionError.editorBusy }
            let link = try KnowledgeEdits.link(from: from, to: to, root: context.root, chronicle: context.chronicle, reason: .agent)
            let linked = link.linked
            let target = link.target
            if linked { await context.ui.vaultChanged() }
            return try OverseerJSON.encode(["from": from.path, "to": to.path, "linked": linked,
                                            "already_linked": !linked, "link": "[[\(target)]]"])
        })

    /// Folders a new solar-system note may not go in: agents' contracts and the Quick Notes list.
    static let reservedFolders = ["agents", QuickNotes.folder.lowercased()]

    static let addNote = OverseerAction(
        name: "overseer_add_note", risk: .reversible,
        summary: "Add a new note for the user. kind \"quick\" puts it in their Quick Notes (a Notes-app-style list on the Starchart; the first line is its title). kind \"solar_system\" writes it as \"<system>/<title>.md\", a note in a solar system of the Starchart. Recorded in the Chronicle and undoable from History. Only when the user asked for a note, and only once they have said which kind.",
        properties: { [
            "kind": ["type": "string", "enum": ["quick", "solar_system"], "description": "Which the user chose."],
            "text": ["type": "string", "minLength": 1, "maxLength": 20000, "description": "The note's body, Markdown."],
            "title": ["type": "string", "minLength": 1, "maxLength": 120, "description": "Its title: the file name of a solar_system note; for a quick note, its first line (optional)."],
            "system": ["type": "string", "minLength": 1, "maxLength": 200, "description": "For solar_system: its folder (vault-relative, e.g. \"Projects\"); an existing one where it fits."],
        ] },
        required: ["kind", "text"],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["kind", "text", "title", "system"])
            let kind = try arguments.string("kind", max: 20)
            let text = try arguments.string("text", max: 20000)
            let title = try arguments.optionalString("title", max: 120)
            guard await !context.ui.editorBusy else { throw OverseerActionError.editorBusy }
            switch kind {
            case "quick":
                var body = text
                if let title, QuickNotes.title(text) != title { body = title + "\n\n" + text }
                let note: QuickNotes.Note
                do { note = try context.chronicle.recordChange(root: context.root, reason: .agent) { try QuickNotes.create(body, root: context.root) } }
                catch { throw OverseerActionError.failed(error.localizedDescription) }
                await context.ui.vaultChanged()
                return try OverseerJSON.encode(["kind": "quick", "added": true, "title": note.title,
                                                "path": QuickNotes.folder + "/" + note.url.lastPathComponent,
                                                "where": "Quick Notes (the drop-down on the Starchart)"])
            case "solar_system":
                guard let title else { throw OverseerActionError.arguments("a solar_system note needs a title") }
                guard let system = try arguments.optionalString("system", max: 200) else {
                    throw OverseerActionError.arguments("a solar_system note needs a system (its folder)")
                }
                let name = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let parts = system.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
                guard !name.isEmpty, !name.hasPrefix("."), !parts.isEmpty,
                      parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
                      !reservedFolders.contains(parts[0].lowercased()) else {
                    throw OverseerActionError.arguments("use a plain title and a solar system folder in the vault (not Agents or Quick Notes)")
                }
                let path = parts.joined(separator: "/") + "/" + name + ".md"
                let url = context.root.appendingPathComponent(path)
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    throw OverseerActionError.arguments("a note already exists at \(path); pick another title")
                }
                let body = text.hasPrefix("# ") ? text : "# \(name)\n\n" + text
                do {
                    try context.chronicle.recordChange(root: context.root, reason: .agent) {
                        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try (body.hasSuffix("\n") ? body : body + "\n").write(to: url, atomically: true, encoding: .utf8)
                    }
                } catch { throw OverseerActionError.failed(error.localizedDescription) }
                await context.ui.vaultChanged()
                return try OverseerJSON.encode(["kind": "solar_system", "added": true, "path": path,
                                                "system": parts.joined(separator: "/")])
            default:
                throw OverseerActionError.arguments("kind must be quick or solar_system")
            }
        })

    static let runAgent = OverseerAction(
        name: "overseer_run_agent", risk: .arrange,
        summary: "Run one of the user's agents (Agents/<Name>.md) now, as if they pressed Run Now. Use it when the user asks for an agent, or when what they say is what an agent's instructions say it is for (\"runs when I tell Sidekick I'm stressed\"): run the agent rather than doing its work yourself, so it acts within what the user approved (it can only open the pages, show the card or make the edits its contract allows). Pass what they said as asked. It starts once your current task ends, so finish your turn promptly and tell the user it's on its way; its result goes to its report note and a notification. Only approved agents run.",
        properties: { [
            "name": ["type": "string", "minLength": 1, "maxLength": 120, "description": "The agent's name: its file name in Agents/ without .md."],
            "asked": ["type": "string", "maxLength": 1000, "description": "What the user said that called for it, in their words."],
        ] },
        required: ["name"],
        perform: { data, context in
            let arguments = try OverseerArguments(data, allowed: ["name", "asked"])
            let name = try arguments.string("name", max: 120)
            let asked = try arguments.optionalString("asked", max: 1000)
            let run = await context.ui.runAgent(named: name, asked: asked)
            guard let exact = run.name else {
                throw OverseerActionError.failed("there's no agent named \"\(name)\" (agents: \(run.agents.isEmpty ? "none" : run.agents.joined(separator: ", ")))")
            }
            if let problem = run.problem {
                return try OverseerJSON.encode(["agent": exact, "started": false, "why": problem])
            }
            return try OverseerJSON.encode(["agent": exact, "started": true, "report": run.report ?? "",
                                            "note": "It runs in the background once your task ends; Sentient shows its progress and notifies the user. Don't do its work yourself."])
        })
}

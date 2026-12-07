//
//  KnowledgeActions.swift
//  Sentient OS macOS
//
//  The first Overseer actions: showing notes in the Constellation View, reading the Chronicle,
//  and two small, recorded changes (restore a version, link two notes). Every change goes through
//  `Chronicle.recordChange`, so the user can see it in History and undo it there.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import Foundation

nonisolated enum KnowledgeActions {
    static let all: [OverseerAction] = [showNotes, openHistory, changes, noteHistory, restoreNote, linkNotes]

    private static var noteProperty: [String: Any] { ["type": "string", "minLength": 1, "maxLength": 500,
        "description": "A vault-relative path such as \"Projects/Atlas.md\", or a note's exact title."] }

    // MARK: Show

    static let showNotes = OverseerAction(
        name: "overseer_show_notes", risk: .interface,
        summary: "Open Sentient's Knowledge window on the Constellation View with these notes lit and labelled, so the user can see them in context. Optionally open one in the reader. Changes nothing on disk.",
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
            let pathTarget = String(to.path.dropLast(3))
            let titleIsUnique = OverseerNotes.list(root: context.root).filter { $0.title.lowercased() == to.title.lowercased() }.count == 1
            let target = titleIsUnique ? to.title : pathTarget
            guard await !context.ui.editorBusy else { throw OverseerActionError.editorBusy }
            let linked: Bool
            do {
                linked = try context.chronicle.recordChange(root: context.root, reason: .agent) {
                    let text = try String(contentsOf: from.url, encoding: .utf8)
                    let existing = WikiLinks.targetSet(in: text)
                    if existing.contains(target.lowercased()) || existing.contains(pathTarget.lowercased())
                        || (titleIsUnique && existing.contains(to.title.lowercased())) { return false }
                    let separator = text.isEmpty || text.hasSuffix("\n\n") ? "" : (text.hasSuffix("\n") ? "\n" : "\n\n")
                    try (text + separator + "Related: [[\(target)]]\n").write(to: from.url, atomically: true, encoding: .utf8)
                    return true
                }
            } catch { throw OverseerActionError.failed(error.localizedDescription) }
            if linked { await context.ui.vaultChanged() }
            return try OverseerJSON.encode(["from": from.path, "to": to.path, "linked": linked,
                                            "already_linked": !linked, "link": "[[\(target)]]"])
        })
}

#!/usr/bin/env python3
"""Compile and execute the production Overseer action registry against a fixture vault.

A fake interface stands in for the app's windows. All filesystem activity is in an owned
temporary directory. No model, account, network, real knowledge base, preferences or Keychain
is used.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "Sentient OS macOS"

FIXTURE = r'''
import Foundation

nonisolated enum WritingStyle { static let fileName = ".fixture-writing-style.md" }
nonisolated enum AgentContract { static let folder = "Agents" }
enum ProjectSkySource { nonisolated static let folder = "Overseer Projects" }
nonisolated enum SessionRecorder {
    static func sidekickJSON() async -> [String: Any] {
        var log = SessionMemory.Log()
        SessionMemory.present(at: Date(timeIntervalSince1970: 0), in: &log)
        SessionMemory.present(at: Date(timeIntervalSince1970: 7200), in: &log)
        let briefing = SessionMemory.briefing(log.lastReturn!, log: log, inputs: .init(), now: Date(timeIntervalSince1970: 7300))
        return SessionMemory.json(briefing, log: log, remembersApps: false, now: Date(timeIntervalSince1970: 7300))
    }
}
import CoreGraphics
final class WorkspaceManager {
    static let shared = WorkspaceManager()
    var workspaces: [Workspaces.Workspace] = []
    var restores: [(UUID, Bool?)] = []
    static func projects() -> [String] { ["Qahwa"] }
    func setProject(_ id: UUID, _ project: String?) {
        if let i = workspaces.firstIndex(where: { $0.id == id }) { workspaces[i].project = project }
    }
    func restore(_ id: UUID, hideOthers: Bool? = nil) async -> Workspaces.Report? {
        guard let w = workspaces.first(where: { $0.id == id }) else { return nil }
        restores.append((id, hideOthers))
        var r = Workspaces.Report(name: w.name); r.windows = 2; r.placed = 1; r.unplaced = ["Xcode"]; r.notes = 1
        return r
    }
    func saveCurrent(name: String, project: String? = nil, replacing: UUID? = nil) async -> Workspaces.Workspace? {
        let live = [Workspaces.LiveApp(bundleID: "com.apple.TextEdit", name: "TextEdit",
                                       windows: [.init(title: "Plan", document: "/tmp/Plan.txt", frame: CGRect(x: 0, y: 30, width: 600, height: 400))])]
        if let replacing, let i = workspaces.firstIndex(where: { $0.id == replacing }) {
            workspaces[i] = Workspaces.recapture(workspaces[i], apps: live, front: nil, notes: ["Projects/Atlas.md"], now: Date())
            return workspaces[i]
        }
        let w = Workspaces.capture(name: name, project: project, apps: live, front: "com.apple.TextEdit", notes: [], now: Date())
        workspaces.insert(w, at: 0)
        return w
    }
    nonisolated static func sidekickJSON() async -> [String: Any] {
        let list = await MainActor.run { shared.workspaces }
        return Workspaces.json(list, accessibility: true)
    }
}
extension URL { nonisolated static var sentientSupport: URL { FileManager.default.temporaryDirectory.appendingPathComponent("overseer-test-support-\(ProcessInfo.processInfo.processIdentifier)") } }

@MainActor final class FakeUI: OverseerInterface {
    var editorBusy = false
    var shown: [([URL], URL?)] = []
    var changes = 0
    func spotlight(urls: [URL], open: URL?) { shown.append((urls, open)) }
    var histories: [URL] = []
    var reviews = 0
    func showHistory(url: URL) { histories.append(url) }
    func showReview() { reviews += 1 }
    func vaultChanged() { changes += 1 }
    var agentRuns: [(String, String?)] = []
    func runAgent(named name: String, asked: String?) -> OverseerAgentRun {
        guard name.lowercased() == "stress quran opener" else { return OverseerAgentRun(name: nil, report: nil, problem: nil, agents: ["Stress Quran Opener", "Paused One"]) }
        agentRuns.append((name, asked))
        return OverseerAgentRun(name: "Stress Quran Opener", report: "Agents/Reports/Stress Quran Opener.md", problem: nil, agents: [])
    }
}

@main struct Tests {
    nonisolated(unsafe) static var checks = 0
    static let fm = FileManager.default
    static func check(_ result: Bool, _ message: String) { precondition(result, message); checks += 1 }
    static func write(_ text: String, _ path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    static func call(_ name: String, _ arguments: [String: Any], _ context: OverseerActionContext) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: arguments)
        let result = try await OverseerActionRegistry.invoke(name, arguments: data, context: context)
        return try JSONSerialization.jsonObject(with: result) as! [String: Any]
    }
    static func fails(_ name: String, _ arguments: [String: Any], _ context: OverseerActionContext,
                      _ matches: (OverseerActionError) -> Bool) async -> Bool {
        do { _ = try await call(name, arguments, context); return false }
        catch let error as OverseerActionError { return matches(error) }
        catch { return false }
    }

    static func main() async throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let vault = base.appendingPathComponent("Vault", isDirectory: true)
        let chronicle = Chronicle(directory: base.appendingPathComponent("Chronicle", isDirectory: true))
        let ui = FakeUI()
        let context = OverseerActionContext(root: vault, chronicle: chronicle, ui: ui)

        try write("# Atlas\n\nThe project.\n", "Projects/Atlas.md", in: vault)
        try write("# Mira\n\nA person.", "People/Mira.md", in: vault)
        try write("# Notes A\n", "Notes.md", in: vault)
        try write("# Notes B\n", "Archive/Notes.md", in: vault)
        try write("secret", ".private/Hidden.md", in: vault)
        try write("outside", "../Outside.md", in: vault)
        chronicle.snapshot(root: vault, reason: .ai)

        // Registry shape: every action listed with a risk-labelled schema.
        let schemas = OverseerActionRegistry.schemas
        check(schemas.count == OverseerActionRegistry.all.count && schemas.count == 14, "schema count")
        check(Set(OverseerActionRegistry.names).count == schemas.count, "duplicate names")
        check(OverseerActionRegistry.names.allSatisfy { $0.hasPrefix("overseer_") }, "name prefix")
        for schema in schemas {
            let description = schema["description"] as? String ?? ""
            check(description.hasPrefix("[") && (schema["inputSchema"] as? [String: Any])?["additionalProperties"] as? Bool == false,
                  "schema \(schema["name"] ?? "?")")
        }
        check(!OverseerActionRegistry.all.contains { $0.risk == .irreversible }, "irreversible action exists")
        check(OverseerActionRegistry.instructions.contains("overseer_show_notes"), "instructions")

        // Note resolution: path, title, case, ambiguity, hidden files and traversal.
        check(try OverseerNotes.resolve("Projects/Atlas.md", root: vault).path == "Projects/Atlas.md", "path")
        check(try OverseerNotes.resolve("projects/atlas", root: vault).path == "Projects/Atlas.md", "path without extension")
        check(try OverseerNotes.resolve("  mira ", root: vault).path == "People/Mira.md", "title")
        do { _ = try OverseerNotes.resolve("Notes", root: vault); check(false, "ambiguous title resolved") }
        catch OverseerActionError.ambiguous(_, let paths) { check(paths == ["Archive/Notes.md", "Notes.md"], "ambiguous paths") }
        for bad in ["../Outside.md", "../Outside", ".private/Hidden.md", "Hidden", "/etc/hosts.md", "Projects//Atlas.md", "Nope"] {
            do { _ = try OverseerNotes.resolve(bad, root: vault); check(false, "\(bad) resolved") }
            catch { check(error is OverseerActionError, "\(bad) error type") }
        }
        check(OverseerNotes.list(root: vault).count == 4, "list count")

        // Arguments: unknown keys and wrong types are refused.
        check(await fails("overseer_show_notes", ["notes": ["Atlas"], "extra": 1], context) { if case .arguments = $0 { true } else { false } }, "unknown key")
        check(await fails("overseer_show_notes", ["notes": []], context) { if case .arguments = $0 { true } else { false } }, "empty notes")
        check(await fails("overseer_knowledge_changes", ["since_hours": true], context) { if case .arguments = $0 { true } else { false } }, "bool number")
        check(await fails("overseer_missing", [:], context) { if case .arguments = $0 { true } else { false } }, "unknown action")

        // Show: resolves, de-duplicates, includes the opened note, changes nothing.
        let shown = try await call("overseer_show_notes", ["notes": ["Atlas", "Projects/Atlas.md", "Mira"], "open": "Archive/Notes.md"], context)
        check(shown["notes"] as? [String] == ["Projects/Atlas.md", "People/Mira.md"], "shown \(shown)")
        check(shown["opened"] as? String == "Archive/Notes.md", "opened")
        check(ui.shown.count == 1 && ui.shown[0].0.count == 3 && ui.shown[0].1?.lastPathComponent == "Notes.md", "ui spotlight")
        check(ui.changes == 0, "show changed the vault")

        // Open history: resolves the note, asks the interface, changes nothing.
        let opened = try await call("overseer_open_history", ["note": "atlas"], context)
        check(opened["note"] as? String == "Projects/Atlas.md" && opened["versions"] as? Int == 1, "open history \(opened)")
        check(ui.histories.map(\.lastPathComponent) == ["Atlas.md"] && ui.changes == 0, "history shown")
        check(await fails("overseer_open_history", ["note": "Notes"], context) { if case .ambiguous = $0 { true } else { false } }, "ambiguous history")
        check(await fails("overseer_open_history", ["note": "Atlas", "version": 1], context) { if case .arguments = $0 { true } else { false } }, "history extra key")
        check(ui.histories.count == 1, "failed calls opened history")
        let review = try await call("overseer_open_review", [:], context)
        check(review["displayed"] as? Bool == true && review["awaiting_review"] as? Int == 0 && ui.reviews == 1, "open review \(review)")
        check(await fails("overseer_open_review", ["x": 1], context) { if case .arguments = $0 { true } else { false } }, "review extra key")

        // Link: appends once, recorded as agent, idempotent, refuses self links and busy editor.
        let linked = try await call("overseer_link_notes", ["from": "Mira", "to": "Projects/Atlas.md"], context)
        check(linked["linked"] as? Bool == true && linked["link"] as? String == "[[Atlas]]", "link \(linked)")
        let mira = try String(contentsOf: vault.appendingPathComponent("People/Mira.md"), encoding: .utf8)
        check(mira == "# Mira\n\nA person.\n\nRelated: [[Atlas]]\n", "link text \(mira.debugDescription)")
        check(ui.changes == 1, "link did not report a change")
        let again = try await call("overseer_link_notes", ["from": "Mira", "to": "Atlas"], context)
        check(again["linked"] as? Bool == false && again["already_linked"] as? Bool == true, "link twice")
        check(ui.changes == 1, "no-op link reported a change")
        let ambiguousTarget = try await call("overseer_link_notes", ["from": "Atlas", "to": "Archive/Notes.md"], context)
        check(ambiguousTarget["link"] as? String == "[[Archive/Notes]]", "ambiguous target uses its path")
        check(await fails("overseer_link_notes", ["from": "Atlas", "to": "projects/atlas"], context) { if case .arguments = $0 { true } else { false } }, "self link")
        ui.editorBusy = true
        check(await fails("overseer_link_notes", ["from": "Atlas", "to": "Mira"], context) { $0 == .editorBusy }, "busy editor")
        ui.editorBusy = false
        check(!(try String(contentsOf: vault.appendingPathComponent("Projects/Atlas.md"), encoding: .utf8)).contains("[[Mira]]"), "busy editor wrote")

        // History and changes: the agent's edit is attributed.
        let history = try await call("overseer_note_history", ["note": "Mira"], context)
        let versions = history["versions"] as? [[String: Any]] ?? []
        check(versions.count == 2 && versions[0]["by"] as? String == "agent" && versions[1]["by"] as? String == "ai", "history \(versions)")
        let oldID = versions[1]["version"] as! Int
        let old = try await call("overseer_note_history", ["note": "Mira", "version": oldID], context)
        check(old["text"] as? String == "# Mira\n\nA person.", "old text")
        check(await fails("overseer_note_history", ["note": "Mira", "version": 999], context) { if case .arguments = $0 { true } else { false } }, "bad version")
        let changes = try await call("overseer_knowledge_changes", [:], context)
        let notes = changes["notes"] as? [[String: Any]] ?? []
        let miraChanges = notes.first { $0["path"] as? String == "People/Mira.md" }?["changes"] as? [[String: Any]] ?? []
        check(miraChanges.contains { $0["kind"] as? String == "edited" && $0["by"] as? String == "agent" }, "edit attributed \(miraChanges)")
        check(miraChanges.contains { $0["kind"] as? String == "linkAdded" && $0["link"] as? String == "atlas" }, "link event")
        check(changes["truncated"] as? Bool == false && changes["history_starts"] is String, "changes envelope")

        // Restore: back to the old text, the replaced text kept, attributed to the agent.
        try write("# Mira\n\nTyped elsewhere.\n", "People/Mira.md", in: vault)
        let restored = try await call("overseer_restore_note", ["note": "Mira", "version": oldID], context)
        check(restored["restored"] as? Bool == true, "restore \(restored)")
        check(try String(contentsOf: vault.appendingPathComponent("People/Mira.md"), encoding: .utf8) == "# Mira\n\nA person.", "restored text")
        let after = chronicle.versions(of: "People/Mira.md")
        check(after[0].reason == .agent && after[1].reason == .outside, "restore history \(after.map(\.reason))")
        check(chronicle.content(hash: after[1].hash) == "# Mira\n\nTyped elsewhere.\n", "replaced text kept")
        ui.editorBusy = true
        check(await fails("overseer_restore_note", ["note": "Mira", "version": oldID], context) { $0 == .editorBusy }, "busy restore")
        ui.editorBusy = false
        let latest = chronicle.versions(of: "People/Mira.md")[0].snapshot
        let same = try await call("overseer_restore_note", ["note": "Mira", "version": latest], context)
        check(same["restored"] as? Bool == false, "restoring the current version wrote")

        // Context assembler: Knowledge state plus recent changes, bounded, escaped, empty when idle.
        let empty = Chronicle(directory: base.appendingPathComponent("Empty", isDirectory: true))
        check(OverseerContext().promptBlock(root: vault, chronicle: empty).isEmpty, "idle context not empty")
        let sky = OverseerContext(knowledge: .init(mode: .starchart, note: nil, editing: false,
                                                   pointedAt: vault.appendingPathComponent("People/Mira.md")), knowledgeVisible: true)
        let skyState = sky.stateJSON(root: vault, chronicle: empty)
        let skyWindow = skyState["knowledge_window"] as? [String: Any] ?? [:]
        check(skyWindow["view"] as? String == "starchart" && skyWindow["star_under_pointer"] as? String == "People/Mira.md"
              && skyWindow["on_screen"] as? Bool == true && skyWindow["open_note"] == nil, "sky context \(skyWindow)")
        check(skyState["changed_last_24h"] == nil, "changes without history")
        let inSystem = OverseerContext(knowledge: .init(mode: .starchart, note: nil, editing: false, pointedAt: nil,
                                                        system: "People"), knowledgeVisible: true)
        let systemWindow = inSystem.stateJSON(root: vault, chronicle: empty)["knowledge_window"] as? [String: Any] ?? [:]
        check(systemWindow["open_solar_system"] as? String == "People" && sky.stateJSON(root: vault, chronicle: empty)
              .description.contains("open_solar_system") == false, "open solar system reaches the context")
        let entities = OverseerContext(knowledge: .init(mode: .starchart, note: nil, editing: false,
            pointedAt: URL(string: "overseer-agent:morning-brief"),
            selected: [URL(string: "overseer-project:launch")!, URL(string: "https://example.com/x")!,
                       vault.appendingPathComponent("People/Mira.md")]), knowledgeVisible: true)
        let entityWindow = entities.stateJSON(root: vault, chronicle: empty)["knowledge_window"] as? [String: Any] ?? [:]
        check(entityWindow["star_under_pointer"] as? String == "overseer-agent:morning-brief"
              && entityWindow["selected_stars"] as? [String] == ["overseer-project:launch", "People/Mira.md"],
              "agents and projects are named by id; other URLs stay out \(entityWindow)")
        let reader = OverseerContext(knowledge: .init(mode: .reader, note: vault.appendingPathComponent("Projects/Atlas.md"),
                                                      editing: true, pointedAt: vault.appendingPathComponent("People/Mira.md")))
        let readerState = reader.stateJSON(root: vault, chronicle: chronicle)
        let readerWindow = readerState["knowledge_window"] as? [String: Any] ?? [:]
        check(readerWindow["open_note"] as? String == "Projects/Atlas.md" && readerWindow["editing_unsaved_possible"] as? Bool == true
              && readerWindow["star_under_pointer"] == nil && readerWindow["on_screen"] as? Bool == false, "reader context \(readerWindow)")
        let recent = readerState["changed_last_24h"] as? [String: Any] ?? [:]
        let recentNotes = recent["most_recent"] as? [[String: Any]] ?? []
        check(recentNotes.first?["path"] as? String == "People/Mira.md", "newest change first \(recentNotes)")
        check((recentNotes.first?["by"] as? [String])?.contains("agent") == true, "change attribution")
        let outside = OverseerContext(knowledge: .init(mode: .reader, note: URL(fileURLWithPath: "/etc/hosts"), editing: false, pointedAt: nil))
        check((outside.stateJSON(root: vault, chronicle: empty)["knowledge_window"] as? [String: Any])?["open_note"] == nil, "outside note leaked")
        let many = (0..<20).map { Chronicle.Event(at: Date(), kind: .edited, path: "n\($0).md", detail: nil, reason: .ai) }
        let bounded = OverseerContext.recentChanges(many)
        check(bounded.total == 20 && bounded.notes.count == OverseerContext.maxRecentNotes && bounded.notes[0]["path"] as? String == "n19.md", "bounded")
        try write("# <tag>\n", "<b>.md", in: vault)
        let tagged = OverseerContext(knowledge: .init(mode: .reader, note: vault.appendingPathComponent("<b>.md"), editing: false, pointedAt: nil))
        let block = tagged.promptBlock(root: vault, chronicle: empty)
        check(block.contains("\\u003Cb\\u003E.md") && !block.contains("<b>") && block.contains("background context only"), "escaping")

        // Command surface edits: a user link (editor), its undo, and undo refused after a later edit.
        let atlasNote = KnowledgeEdits.note(for: vault.appendingPathComponent("Projects/Atlas.md"), root: vault)!
        let notesNote = KnowledgeEdits.note(for: vault.appendingPathComponent("Notes.md"), root: vault)!
        check(KnowledgeEdits.note(for: URL(fileURLWithPath: "/etc/hosts"), root: vault) == nil, "outside note")
        check(KnowledgeEdits.note(for: vault.appendingPathComponent("Missing.md"), root: vault) == nil, "missing note")
        let before = try String(contentsOf: notesNote.url, encoding: .utf8)
        let userLink = try KnowledgeEdits.link(from: notesNote, to: atlasNote, root: vault, chronicle: chronicle, reason: .editor)
        check(userLink.linked && userLink.previous == before && userLink.written.hasSuffix("Related: [[Atlas]]\n"), "user link")
        check(chronicle.versions(of: "Notes.md")[0].reason == .editor, "user link attributed to the editor")
        check(try KnowledgeEdits.undo(userLink, root: vault, chronicle: chronicle, reason: .editor), "undo")
        check(try String(contentsOf: notesNote.url, encoding: .utf8) == before, "undo text")
        check(try !KnowledgeEdits.undo(userLink, root: vault, chronicle: chronicle, reason: .editor), "double undo")
        let second = try KnowledgeEdits.link(from: notesNote, to: atlasNote, root: vault, chronicle: chronicle, reason: .editor)
        try write(second.written + "More typed later.\n", "Notes.md", in: vault)
        check(try !KnowledgeEdits.undo(second, root: vault, chronicle: chronicle, reason: .editor), "undo over a later edit")
        check((try String(contentsOf: notesNote.url, encoding: .utf8)).hasSuffix("More typed later.\n"), "later edit kept")
        let noop = try KnowledgeEdits.link(from: notesNote, to: atlasNote, root: vault, chronicle: chronicle, reason: .editor)
        check(!noop.linked && noop.previous == noop.written, "no-op link")
        check(try !KnowledgeEdits.undo(noop, root: vault, chronicle: chronicle, reason: .editor), "undo of a no-op")

        // Selected stars reach the context in the Starchart only, bounded.
        let picked = (0..<25).map { vault.appendingPathComponent("p\($0).md") }
        let selectedState = OverseerContext(knowledge: .init(mode: .starchart, note: nil, editing: false, pointedAt: nil,
                                                             selected: picked)).stateJSON(root: vault, chronicle: empty)
        let selectedWindow = selectedState["knowledge_window"] as? [String: Any] ?? [:]
        check((selectedWindow["selected_stars"] as? [String])?.count == OverseerContext.maxSelected
              && selectedWindow["selected_stars_omitted"] as? Int == 5, "selected bound \(selectedWindow)")
        let readerSelected = OverseerContext(knowledge: .init(mode: .reader, note: nil, editing: false, pointedAt: nil,
                                                              selected: picked)).stateJSON(root: vault, chronicle: empty)
        check((readerSelected["knowledge_window"] as? [String: Any])?["selected_stars"] == nil, "reader selection leaked")

        // Command palette matching: notes by title, commands by name, verbs, and staying out of requests.
        let paletteNotes = [
            OverseerNotes.Note(url: vault.appendingPathComponent("Projects/Atlas.md"), path: "Projects/Atlas.md"),
            OverseerNotes.Note(url: vault.appendingPathComponent("People/Mira.md"), path: "People/Mira.md"),
            OverseerNotes.Note(url: vault.appendingPathComponent("Atlas Budget.md"), path: "Atlas Budget.md"),
            OverseerNotes.Note(url: vault.appendingPathComponent("Work/Data atlas review.md"), path: "Work/Data atlas review.md"),
        ]
        func titles(_ q: String, _ pending: Int = 0) -> [String] { OverseerPalette.items(for: q, notes: paletteNotes, pendingReviews: pending).map(\.title) }
        check(titles("a").isEmpty && titles("").isEmpty, "too short")
        check(titles("atlas") == ["Atlas", "Atlas Budget", "Data atlas review"], "ranking \(titles("atlas"))")
        check(titles("budg") == ["Atlas Budget"], "word prefix")
        check(titles("las").count == 3 && titles("la").isEmpty, "substring needs 3")
        let skyItems = OverseerPalette.items(for: "constel", notes: paletteNotes, pendingReviews: 0)
        check(skyItems.first?.action == .starchart, "starchart command")
        check(OverseerPalette.items(for: "starchart", notes: paletteNotes, pendingReviews: 0).first?.title == "The Starchart",
              "the Starchart by name")
        check(titles("review", 3).first == "Review 3 AI changes", "review command first \(titles("review", 3))")
        check(titles("review", 1).first == "Review 1 AI change", "singular")
        let historyItems = OverseerPalette.items(for: "history mira", notes: paletteNotes, pendingReviews: 0)
        check(historyItems.count == 1 && historyItems[0].action == .noteHistory(paletteNotes[1].url), "history verb")
        let find = OverseerPalette.items(for: "find atlas", notes: paletteNotes, pendingReviews: 0)
        check(find.count == 3 && find[0].action == .showInSky(paletteNotes[0].url), "find verb")
        check(OverseerPalette.items(for: "open a", notes: paletteNotes, pendingReviews: 0).isEmpty, "verb too short")
        check(titles("send the atlas budget to mira and ask about the timeline").isEmpty, "long request")
        check(titles("atlas\nmira").isEmpty, "multi-line")
        check(OverseerPalette.items(for: "atlas", notes: (0..<50).map { OverseerNotes.Note(url: vault.appendingPathComponent("Atlas \($0).md"), path: "Atlas \($0).md") },
                                    pendingReviews: 0).count == OverseerPalette.maxRows, "row bound")
        check(Set(OverseerPalette.items(for: "atlas", notes: paletteNotes, pendingReviews: 0).map(\.id)).count == 3, "unique ids")

        // Presence: the most specific state wins, and every state has a sane look.
        typealias P = OverseerPresence
        check(P.resolve(.init()) == .idle, "idle")
        check(P.resolve(.init(notch: .input)) == .attentive, "attentive")
        check(P.resolve(.init(notch: .running, runRunning: true, runStarting: true)) == .thinking, "thinking")
        check(P.resolve(.init(notch: .running, runRunning: true)) == .acting, "acting")
        check(P.resolve(.init(notch: .hidden, runRunning: true)) == .acting, "acting with the notch hidden")
        check(P.resolve(.init(notch: .hidden, runRunning: true, questionPending: true)) == .waiting, "waiting")
        check(P.resolve(.init(notch: .recovery)) == .waiting, "recovery phase waits")
        check(P.resolve(.init(notch: .succeeded, runRunning: true, knowledgeUpdating: true)) == .done, "done wins")
        check(P.resolve(.init(notch: .failed)) == .failed, "failed")
        check(P.resolve(.init(notch: .stopped)) == .idle, "stopped is quiet")
        check(P.resolve(.init(knowledgeUpdating: true)) == .updating, "updating")
        check(P.resolve(.init(notch: .input, knowledgeUpdating: true)) == .attentive, "field beats updating")
        check(P.resolve(.init(runRunning: true, knowledgeUpdating: true)) == .acting, "work beats updating")
        for state in P.allCases {
            let look = state.look
            check(look.energy > 0.5 && look.energy < 2 && look.spin > 0.5 && look.spin < 3
                  && (0...1).contains(look.haloStrength) && look.halo.min() >= 0 && look.halo.max() <= 1, "look \(state)")
            check((look.caption == nil) == [.idle, .attentive].contains(state), "caption \(state)")
        }
        check(P.idle.look.haloStrength == 0 && P.idle.look.energy == 1 && P.idle.look.spin == 1, "idle is the resting sky")

        // Add a note: a quick note or a solar system note, recorded, never over another.
        let changesBefore = ui.changes
        let quick = try await call("overseer_add_note", ["kind": "quick", "text": "Milk, eggs", "title": "Groceries"], context)
        let quickPath = quick["path"] as? String ?? ""
        let quickText = (try? String(contentsOf: vault.appendingPathComponent(quickPath), encoding: .utf8)) ?? ""
        check(quick["added"] as? Bool == true && quickPath.hasPrefix(QuickNotes.folder + "/") && quickText == "Groceries\n\nMilk, eggs"
              && quick["title"] as? String == "Groceries", "quick note \(quick)")
        check(QuickNotes.all(root: vault).count == 1 && ui.changes == changesBefore + 1, "quick note listed and reported")
        let star = try await call("overseer_add_note", ["kind": "solar_system", "title": "Launch Plan", "system": "Projects", "text": "Ship in March."], context)
        let starText = (try? String(contentsOf: vault.appendingPathComponent("Projects/Launch Plan.md"), encoding: .utf8)) ?? ""
        check(star["path"] as? String == "Projects/Launch Plan.md" && starText == "# Launch Plan\n\nShip in March.\n", "solar system note \(star)")
        check(chronicle.versions(of: "Projects/Launch Plan.md").first?.reason == .agent, "added note recorded as the agent's")
        check(await fails("overseer_add_note", ["kind": "solar_system", "title": "Launch Plan", "system": "Projects", "text": "x"], context) { if case .arguments = $0 { true } else { false } }, "never over a note")
        check(await fails("overseer_add_note", ["kind": "solar_system", "title": "X", "system": "../Out", "text": "x"], context) { if case .arguments = $0 { true } else { false } }, "no escaping the vault")
        check(await fails("overseer_add_note", ["kind": "solar_system", "title": "X", "system": "Agents", "text": "x"], context) { if case .arguments = $0 { true } else { false } }, "not in Agents")
        check(await fails("overseer_add_note", ["kind": "solar_system", "text": "x", "system": "Projects"], context) { if case .arguments = $0 { true } else { false } }, "needs a title")
        check(await fails("overseer_add_note", ["kind": "note", "text": "x"], context) { if case .arguments = $0 { true } else { false } }, "kind is checked")
        ui.editorBusy = true
        check(await fails("overseer_add_note", ["kind": "quick", "text": "x"], context) { $0 == .editorBusy }, "busy editor")
        ui.editorBusy = false
        check(OverseerActionRegistry.instructions.contains("A solar system note or a quick note?"), "Sidekick asks which kind")
        // Running an agent: through the app, with what the user said; never Sidekick doing its work.
        let ran = try await call("overseer_run_agent", ["name": "stress quran opener", "asked": "im stressed"], context)
        check(ran["started"] as? Bool == true && ran["agent"] as? String == "Stress Quran Opener"
              && ui.agentRuns.count == 1 && ui.agentRuns[0].1 == "im stressed", "an agent runs, with what the user said: \(ran)")
        check(await fails("overseer_run_agent", ["name": "Nope"], context) { if case .failed(let why) = $0 { why.contains("Stress Quran Opener") } else { false } },
              "an unknown agent lists the real ones")
        check(await fails("overseer_run_agent", ["name": "x", "extra": 1], context) { if case .arguments = $0 { true } else { false } }, "arguments are checked")
        check(OverseerActionRegistry.instructions.contains("overseer_run_agent") && OverseerActionRegistry.instructions.contains("no shell commands like open -a"),
              "Sidekick is told to run agents rather than do their work")
        // Knowledge insights: read-only, the stored reading as it stands against the notes.
        try? fm.removeItem(at: KnowledgeInsights.folder)
        let none = try await call("overseer_knowledge_insights", [:], context)
        check(none["read"] as? Bool == false, "insights before any reading say so")
        KnowledgeInsights.store(.init(fingerprint: "x", written: Date(), notesRead: 2,
                                      links: [.init(from: "Projects/Atlas.md", to: "Projects/Launch Plan.md", why: "Same launch."),
                                              .init(from: "Projects/Atlas.md", to: "Projects/Gone.md", why: "No such note.")]))
        let insights = try await call("overseer_knowledge_insights", [:], context)
        check((insights["missing_links"] as? [[String: Any]])?.map { $0["to"] as? String } == ["Projects/Launch Plan.md"],
              "insights name only notes that exist (\(insights))")
        check(OverseerActionRegistry.all.first { $0.name == "overseer_knowledge_insights" }?.risk == .read
              && OverseerActionRegistry.instructions.contains("overseer_knowledge_insights"), "insights are a read action Sidekick is told about")
        try? fm.removeItem(at: KnowledgeInsights.folder)
        // Since you left: read-only, the session memory's briefing as JSON.
        let left = try await call("overseer_since_you_left", [:], context)
        check((left["last_return"] as? [String: Any])?["away"] as? String == "2 h" && left["remembers_apps_and_documents"] as? Bool == false,
              "since you left returns the latest return (\(left))")
        check(await fails("overseer_since_you_left", ["x": 1], context) { if case .arguments = $0 { true } else { false } }, "since you left takes no arguments")
        check(OverseerActionRegistry.all.first { $0.name == "overseer_since_you_left" }?.risk == .read
              && OverseerActionRegistry.instructions.contains("overseer_since_you_left"), "since you left is a read action Sidekick is told about")
        // Workspaces: list, save (no silent replace, projects must exist), restore by name.
        let emptyList = try await call("overseer_workspaces", [:], context)
        check((emptyList["workspaces"] as? [Any])?.isEmpty == true && emptyList["accessibility_allowed"] as? Bool == true, "no workspaces yet")
        check(await fails("overseer_restore_workspace", ["name": "Thesis"], context) {
            if case .failed(let d) = $0 { d.contains("no saved workspaces") } else { false } }, "restoring with none saved says so")
        let savedW = try await call("overseer_save_workspace", ["name": "Thesis", "project": "qahwa"], context)
        check(savedW["name"] as? String == "Thesis" && savedW["project"] as? String == "Qahwa" && savedW["replaced"] as? Bool == false,
              "save links the project by its real name (\(savedW))")
        check(await fails("overseer_save_workspace", ["name": "thesis"], context) {
            if case .failed(let d) = $0 { d.contains("replace true") } else { false } }, "a same-named workspace isn't replaced silently")
        check(await fails("overseer_save_workspace", ["name": "Other", "project": "Nope"], context) {
            if case .failed(let d) = $0 { d.contains("Qahwa") } else { false } }, "an unknown project is refused, naming the real ones")
        check(await fails("overseer_save_workspace", ["name": "Other", "replace": "yes"], context) {
            if case .arguments = $0 { true } else { false } }, "replace must be a boolean")
        let replaced = try await call("overseer_save_workspace", ["name": "THESIS", "replace": true], context)
        check(replaced["replaced"] as? Bool == true && WorkspaceManager.shared.workspaces.count == 1
              && WorkspaceManager.shared.workspaces[0].notes == ["Projects/Atlas.md"], "replace refills the same workspace")
        let restoredW = try await call("overseer_restore_workspace", ["name": "thesis", "hide_others": true], context)
        check(restoredW["windows_placed"] as? Int == 1 && restoredW["apps_not_placed"] as? [String] == ["Xcode"]
              && (restoredW["summary"] as? String)?.contains("1 of 2 windows") == true, "restore reports what was placed (\(restoredW))")
        check(WorkspaceManager.shared.restores.last?.1 == true, "hide_others is passed through")
        _ = try await call("overseer_restore_workspace", ["name": "Thesis"], context)
        check(WorkspaceManager.shared.restores.last?.1 == false, "others stay unless asked")
        check(await fails("overseer_restore_workspace", ["name": "Nope"], context) {
            if case .failed(let d) = $0 { d.contains("Thesis") } else { false } }, "an unknown name lists the saved ones")
        let listed = try await call("overseer_workspaces", [:], context)
        let entry = (listed["workspaces"] as? [[String: Any]])?.first
        check(entry?["name"] as? String == "Thesis" && ((entry?["apps"] as? [[String: Any]])?.first?["documents"] as? [String]) == ["Plan.txt"],
              "the list names apps and document file names (\(listed))")
        let risks = Dictionary(uniqueKeysWithValues: OverseerActionRegistry.all.map { ($0.name, $0.risk) })
        check(risks["overseer_workspaces"] == .read && risks["overseer_restore_workspace"] == .arrange && risks["overseer_save_workspace"] == .arrange
              && OverseerActionRegistry.instructions.contains("overseer_restore_workspace"), "workspace actions' risks, and Sidekick is told about them")
        // The palette offers workspaces.
        let ws = [OverseerPalette.Workspace(id: UUID(), name: "Research", detail: "3 apps"), OverseerPalette.Workspace(id: UUID(), name: "Thesis", detail: "2 apps")]
        func wtitles(_ q: String) -> [String] { OverseerPalette.items(for: q, notes: paletteNotes, pendingReviews: 0, workspaces: ws).map(\.title) }
        check(wtitles("research").first == "Restore “Research”", "a workspace by name")
        check(wtitles("restore th") == ["Restore “Thesis”"] && wtitles("workspaces").count == 2, "restore verb and the full list")
        check(OverseerPalette.items(for: "thesis", notes: [], pendingReviews: 0, workspaces: ws).first?.action == .workspace(ws[1].id), "it restores that workspace")
        check(wtitles("atlas") == titles("atlas"), "workspaces don't crowd notes they don't match")
        print("Overseer actions: \(checks) checks passed")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="sentient-overseer-") as directory:
    directory = Path(directory)
    source = directory / "OverseerTests.swift"
    source.write_text(FIXTURE)
    executable = directory / "tests"
    subprocess.run(["swiftc", "-parse-as-library", "-swift-version", "6", "-default-isolation", "MainActor", str(source),
                    str(APP / "Overseer/Actions/OverseerAction.swift"), str(APP / "Overseer/Actions/KnowledgeActions.swift"),
                    str(APP / "Overseer/Actions/OverseerActionRegistry.swift"), str(APP / "Views/Knowledge/QuickNotes/QuickNotes.swift"), str(APP / "Overseer/Insights/KnowledgeInsights.swift"), str(APP / "Overseer/Ask/OverseerCharacter.swift"), str(APP / "Overseer/Insights/InsightFixes.swift"), str(APP / "Overseer/OverseerContext.swift"),
                    str(APP / "Overseer/Actions/SessionActions.swift"), str(APP / "Overseer/Sessions/SessionMemory.swift"),
                    str(APP / "Overseer/Actions/WorkspaceActions.swift"), str(APP / "Overseer/Workspaces/Workspaces.swift"),
                    str(APP / "Overseer/KnowledgeEdits.swift"), str(APP / "Overseer/Palette/OverseerPalette.swift"),
                    str(APP / "Overseer/OverseerPresence.swift"),
                    str(APP / "Chronicle/Chronicle.swift"), str(APP / "Chronicle/ChronicleDatabase.swift"),
                    str(APP / "Chronicle/WikiLinks.swift"),
                    "-o", str(executable)], check=True)
    work = directory / "work"
    work.mkdir()
    subprocess.run([str(executable), str(work)], check=True, timeout=60)

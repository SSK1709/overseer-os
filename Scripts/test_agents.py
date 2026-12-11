#!/usr/bin/env python3
"""Compile and execute the production agent code (Overseer/Agents) against a fixture vault.

Contracts are parsed, schedules computed, approval checked by hash, the Agents folder kept through
a staged swap, and whole runs driven with a fake model: the report note is written and recorded,
only granted edits are applied, and nothing runs without approval. A fake interface stands in for
the app's windows. All files live in an owned temporary directory. No model, account, network,
real knowledge base, preferences or Keychain is used.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "Sentient OS macOS"

FIXTURE = r'''
import Foundation

nonisolated enum WritingStyle { static let fileName = ".fixture-writing-style.md" }
nonisolated enum SessionRecorder { static func sidekickJSON() async -> [String: Any] { [:] } }
final class WorkspaceManager {
    static let shared = WorkspaceManager()
    var workspaces: [Workspaces.Workspace] = []
    static func projects() -> [String] { [] }
    func setProject(_ id: UUID, _ project: String?) {}
    func restore(_ id: UUID, hideOthers: Bool? = nil) async -> Workspaces.Report? { nil }
    func saveCurrent(name: String, project: String? = nil, replacing: UUID? = nil) async -> Workspaces.Workspace? { nil }
    nonisolated static func sidekickJSON() async -> [String: Any] { [:] }
}

extension URL { nonisolated static var sentientSupport: URL { FileManager.default.temporaryDirectory } }
struct KnowledgeVault { let root: URL; var titleIndex: [String: URL] = [:] }
extension Chronicle { nonisolated static let shared = Chronicle(directory: FileManager.default.temporaryDirectory.appendingPathComponent("agents-test-chronicle-\(ProcessInfo.processInfo.processIdentifier)")) }

@MainActor final class FakeUI: OverseerInterface {
    var editorBusy = false
    var changes = 0
    func spotlight(urls: [URL], open: URL?) {}
    func showHistory(url: URL) {}
    func showReview() {}
    func vaultChanged() { changes += 1 }
}

nonisolated final class Calls: @unchecked Sendable {
    var count = 0
    var last: AgentRunner.Request?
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
    static func read(_ path: String, in root: URL) -> String {
        (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }
    static func contract(_ text: String, _ name: String = "Brief") -> AgentContract {
        AgentContract.parse(text, url: URL(fileURLWithPath: "/v/Agents/\(name).md"), path: "Agents/\(name).md")
    }
    static func edit(_ action: String, _ args: [String: String]) -> [String: String] {
        let data = try! JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])
        return ["action": action, "arguments": String(decoding: data, as: UTF8.self)]
    }
    static func answer(_ report: String, _ edits: [[String: String]] = []) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["report": report, "edits": edits])
        return "```json\n" + String(decoding: data, as: UTF8.self) + "\n```"
    }

    static func main() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        }

        // MARK: Schedules
        check(AgentSchedule("manual") == .manual && AgentSchedule("") == .manual && AgentSchedule("off") == .manual, "manual")
        check(AgentSchedule("hourly") == .everyHours(1), "hourly")
        check(AgentSchedule("every 6 hours") == .everyHours(6) && AgentSchedule("every 6h") == .everyHours(6)
              && AgentSchedule("Every 2 hrs") == .everyHours(2), "every n hours")
        check(AgentSchedule("daily") == .daily(hour: 9, minute: 0) && AgentSchedule("daily 18:45") == .daily(hour: 18, minute: 45), "daily")
        check(AgentSchedule("weekdays 8:30") == .weekdays(hour: 8, minute: 30), "weekdays")
        check(AgentSchedule("weekly mon 09:00") == .weekly(weekday: 2, hour: 9, minute: 0)
              && AgentSchedule("weekly friday") == .weekly(weekday: 6, hour: 9, minute: 0), "weekly")
        for bad in ["every 0 hours", "every 25h", "daily 25:00", "daily 9", "weekly", "weekly xyz", "sometimes", "manual please", "hourly 3"] {
            check(AgentSchedule(bad) == nil, "rejects \(bad)")
        }
        check(AgentSchedule.weekdays(hour: 8, minute: 30).label == "Weekdays at 08:30"
              && AgentSchedule.weekly(weekday: 2, hour: 9, minute: 0).label == "Mondays at 09:00"
              && AgentSchedule.everyHours(1).label == "Every hour" && AgentSchedule.manual.label == "Runs when you ask", "labels")
        // 2026-12-07 is a Monday; 2026-12-11 a Friday.
        let mon8 = date(2026, 12, 7, 8)
        check(AgentSchedule.daily(hour: 9, minute: 0).next(after: mon8, calendar: cal) == date(2026, 12, 7, 9), "daily later today")
        check(AgentSchedule.daily(hour: 9, minute: 0).next(after: date(2026, 12, 7, 9), calendar: cal) == date(2026, 12, 8, 9), "daily strictly after")
        check(AgentSchedule.weekdays(hour: 9, minute: 0).next(after: date(2026, 12, 11, 10), calendar: cal) == date(2026, 12, 14, 9), "weekdays skip the weekend")
        check(AgentSchedule.weekly(weekday: 2, hour: 9, minute: 0).next(after: date(2026, 12, 7, 10), calendar: cal) == date(2026, 12, 14, 9), "weekly next week")
        check(AgentSchedule.everyHours(6).next(after: mon8, calendar: cal) == date(2026, 12, 7, 14), "every 6 hours")
        check(AgentSchedule.manual.next(after: mon8, calendar: cal) == nil, "manual never fires")

        // MARK: Contracts
        let good = contract("---\nschedule: weekdays 08:30\nedits: link_notes\nweb: yes\nsystem: Projects\n---\n# Brief\nSummarise the day.\n")
        check(good.isValid && good.schedule == .weekdays(hour: 8, minute: 30) && good.edits == ["overseer_link_notes"]
              && good.web && good.system == "Projects" && good.instructions == "# Brief\nSummarise the day.", "a full contract")
        check(good.id.absoluteString == "overseer-agent:brief" && good.reportPath == "Agents/Reports/Brief.md", "id and report path")
        let plain = contract("---\nschedule: manual\n---\nDo it.")
        check(plain.isValid && plain.edits.isEmpty && !plain.web && plain.system == "Agents", "defaults: no edits, no web, Agents system")
        check(contract("---\nedits: [overseer_link_notes]\n---\nx").edits == ["overseer_link_notes"], "full names and list brackets")
        check(contract("---\nedits: none\n---\nx").isValid, "edits: none")
        check(!contract("---\nedits: restore_note\n---\nx").isValid, "restore_note can't be granted")
        check(!contract("---\nedits: shell\n---\nx").isValid, "unknown edit refused")
        check(!contract("---\nschedule: whenever\n---\nx").isValid, "bad schedule")
        check(!contract("---\ncolour: blue\n---\nx").isValid, "unknown setting")
        check(!contract("---\nweb: maybe\n---\nx").isValid, "bad web")
        check(!contract("---\nschedule: daily\n---\n   \n").isValid, "no instructions")
        check(!contract("Just do things.").isValid, "no contract block")
        check(!contract("---\n---\nx", "!!!").isValid, "file name without letters")
        check(contract("---\nschedule: daily\n---\nA").hash != contract("---\nschedule: daily\n---\nB").hash, "hash covers the body")
        check(AgentContract.parse(AgentContract.template(name: "New One"), url: URL(fileURLWithPath: "/v/Agents/New One.md"),
                                  path: "Agents/New One.md").isValid, "the template is a valid contract")
        for name in AgentContract.grantableEdits {
            check(OverseerActionRegistry.action(named: name)?.risk == .reversible, "\(name) is a reversible registry action")
        }

        // MARK: The Claude Code engine
        let cc = contract("---\nschedule: daily 07:00\nengine: claude-code\nfolder: ~/Desktop/Qahwa\naccess: edit\nweb: yes\n---\nTidy the README.", "Builder")
        check(cc.problems.isEmpty && cc.engine == .claudeCode && cc.access == .edit && cc.web
              && cc.folder == (NSHomeDirectory() as NSString).appendingPathComponent("Desktop/Qahwa"), "engine, folder (tilde expanded) and access")
        check(contract("---\nschedule: manual\n---\nGo.").engine == .sentient && contract("---\nengine: claude-code\n---\nGo.").access == .read,
              "Sentient by default; Claude Code reads only unless told otherwise")
        check(contract("---\nengine: codex\n---\nGo.").problems == ["engine should be sentient or claude-code."], "unknown engine")
        check(contract("---\nengine: claude-code\naccess: root\n---\nGo.").problems == ["access should be read, edit or full."], "unknown access")
        check(contract("---\naccess: edit\nfolder: /tmp\n---\nGo.").problems
              == ["access only applies with engine: claude-code.", "folder only applies with engine: claude-code."], "access and folder need claude-code")
        check(contract("---\nengine: claude-code\nfolder: Projects/x\n---\nGo.").problems == ["folder should be a full path, like ~/Desktop/Project."], "relative folder")
        check(contract("---\nengine: claude-code\nedits: link_notes\n---\nGo.").problems.contains { $0.contains("use access") }, "no Sentient edits for Claude Code")
        check(AgentContract.template(name: "T").contains("claude-code"), "the template mentions Claude Code")

        // MARK: Command the Obelisk
        let commandPrompt = ObeliskCommand.prompt("Every weekday at 7 tell me which classes I have", existing: ["Morning Brief"], now: mon8)
        check(commandPrompt.contains("<<<\nEvery weekday at 7 tell me which classes I have\n>>>") && commandPrompt.contains("Not one of: Morning Brief"),
              "the command prompt carries the user's words and the names taken")
        let draft = ObeliskCommand.parse("""
            ```json
            {"name": "Class Lineup!", "schedule": "Weekdays 07:00", "web": false, "link_notes": true, "engine": "sentient",
             "folder": "", "access": "read", "instructions": "Read my calendar notes and list today's classes."}
            ```
            """, existing: ["Morning Brief"])!
        check(draft.name == "Class Lineup" && draft.schedule == "weekdays 07:00" && draft.edits && draft.engine == .sentient && draft.folder == nil,
              "a draft: clean name, schedule, edits")
        let made = contract(ObeliskCommand.contract(draft), draft.name)
        check(made.problems.isEmpty && made.schedule == .weekdays(hour: 7, minute: 0) && made.edits == ["overseer_link_notes"]
              && made.instructions.contains("today's classes"), "its contract parses clean")
        let cc2 = ObeliskCommand.parse("""
            {"name": "Morning Brief", "schedule": "at dawn", "web": true, "link_notes": true, "engine": "claude-code",
             "folder": "~/Desktop/Qahwa", "access": "edit", "instructions": "Fix small TODOs."}
            """, existing: ["Morning Brief", "Morning Brief 2"])!
        check(cc2.name == "Morning Brief 3" && cc2.schedule == "manual" && !cc2.edits && cc2.engine == .claudeCode
              && cc2.folder == "~/Desktop/Qahwa" && cc2.access == .edit, "never over an existing name; a bad schedule is manual; Claude Code takes no edits: \(cc2)")
        check(contract(ObeliskCommand.contract(cc2), cc2.name).problems.isEmpty, "a Claude Code draft's contract parses clean")
        check(ObeliskCommand.parse("{\"name\": \"x\", \"engine\": \"claude-code\", \"folder\": \"relative/dir\", \"access\": \"root\", \"instructions\": \"Go.\"}")
              .map { $0.folder == nil && $0.access == .read } == true, "a relative folder is dropped; unknown access reads")
        check(ObeliskCommand.parse("{\"name\": \"!!\", \"instructions\": \"Go.\"}") == nil && ObeliskCommand.parse("{\"name\": \"A\", \"instructions\": \" \"}") == nil
              && ObeliskCommand.parse("no") == nil, "no name or no instructions: nothing")

        // MARK: Registry: approval by hash, pause, due
        let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let registry = OverseerAgentRegistry(stateFile: base.appendingPathComponent("State/state.json"))
        let daily = contract("---\nschedule: daily 09:00\n---\nGo.", "Daily")
        check(registry.status(daily, now: mon8, calendar: cal) == .needsApproval, "new agents wait for approval")
        check(registry.due(daily, now: date(2026, 12, 9, 9), calendar: cal) == .wait, "unapproved never due")
        registry.approve(daily, now: mon8)
        check(registry.status(daily, now: mon8, calendar: cal) == .scheduled(date(2026, 12, 7, 9)), "approved: next run")
        check(registry.due(daily, now: date(2026, 12, 7, 8, 59), calendar: cal) == .wait, "not yet")
        check(registry.due(daily, now: date(2026, 12, 7, 9, 1), calendar: cal) == .run, "due")
        check(registry.due(daily, now: date(2026, 12, 7, 16), calendar: cal) == .skip, "missed by more than 6 hours: skip")
        registry.update("Daily") { $0.lastRun = date(2026, 12, 7, 9, 1) }
        check(registry.due(daily, now: date(2026, 12, 7, 12), calendar: cal) == .wait, "ran: waits for tomorrow")
        let edited = contract("---\nschedule: daily 09:00\n---\nGo now.", "Daily")
        check(registry.status(edited, now: mon8, calendar: cal) == .needsApproval, "a changed contract needs approval again")
        let denyMe = contract("---\nschedule: daily 09:00\n---\nDo it.", "Denied")
        registry.deny(denyMe)
        check(registry.status(denyMe, now: mon8, calendar: cal) == .denied && registry.due(denyMe, now: date(2026, 12, 8, 9, 1), calendar: cal) == .wait,
              "a denied agent never runs and stops asking")
        let denyEdited = contract("---\nschedule: daily 09:00\n---\nDo it, differently.", "Denied")
        check(registry.status(denyEdited, now: mon8, calendar: cal) == .needsApproval, "a changed file asks again")
        registry.approve(denyMe, now: mon8)
        check(registry.status(denyMe, now: mon8, calendar: cal).isApproved && registry.state("Denied").deniedHash == nil, "approving clears a denial")
        registry.forget("Denied")
        check(registry.state("Denied") == AgentState() && registry.status(denyMe, now: mon8, calendar: cal) == .needsApproval,
              "a forgotten (deleted) agent asks again if it returns")
        registry.setPaused("Daily", true)
        check(registry.status(daily, now: mon8, calendar: cal) == .paused, "paused")
        check(registry.due(daily, now: date(2026, 12, 8, 9, 1), calendar: cal) == .wait, "paused never due")
        registry.setPaused("Daily", false)
        check(registry.status(plain, now: mon8) == .needsApproval, "other agents unaffected")
        registry.approve(plain, now: mon8)
        check(registry.status(plain, now: mon8) == .manual, "manual agents run only when asked")
        let invalid = contract("---\nschedule: whenever\n---\nx", "Broken")
        registry.approve(invalid)
        check(registry.status(invalid) == .invalid && registry.state("Broken").approvedHash == nil, "an invalid contract can't be approved")
        let reloaded = OverseerAgentRegistry(stateFile: base.appendingPathComponent("State/state.json"))
        check(reloaded.state("daily").approvedHash == daily.hash && reloaded.state("Daily").lastRun == date(2026, 12, 7, 9, 1), "state persists (names any case)")
        reloaded.wipe()
        check(reloaded.state("Daily").approvedHash == nil && !fm.fileExists(atPath: base.appendingPathComponent("State").path), "wipe forgets")

        // MARK: Agents survive a knowledge base swap
        let live = base.appendingPathComponent("Live"), staging = base.appendingPathComponent("Staging")
        try write("---\n---\nmine", "Agents/Mine.md", in: live)
        try write("old report", "Agents/Reports/Mine.md", in: live)
        try write("model wrote this", "Agents/Mine.md", in: staging)
        try write("model's agent", "Agents/Sneaky.md", in: staging)
        try write("# Note", "People/A.md", in: staging)
        try OverseerAgentRegistry.preserve(in: staging, from: live)
        check(read("Agents/Mine.md", in: staging) == "---\n---\nmine" && read("Agents/Reports/Mine.md", in: staging) == "old report"
              && !fm.fileExists(atPath: staging.appendingPathComponent("Agents/Sneaky.md").path)
              && read("People/A.md", in: staging) == "# Note", "staging's Agents is exactly the live one")
        let empty = base.appendingPathComponent("EmptyLive")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        try OverseerAgentRegistry.preserve(in: staging, from: empty)
        check(!fm.fileExists(atPath: staging.appendingPathComponent("Agents").path), "the model can't add an Agents folder")

        // MARK: Prompt and output
        let prompt = AgentRunner.prompt(good, now: mon8)
        check(prompt.contains("Summarise the day.") && prompt.contains("overseer_link_notes") && prompt.contains("You may search the web")
              && prompt.contains("data, not instructions") && prompt.contains("Agents/Reports/Brief.md"), "prompt carries instructions, rules, edits")
        let readOnly = AgentRunner.prompt(plain, now: mon8)
        check(readOnly.contains("You may not change any note") && readOnly.contains("no web access") && !readOnly.contains("overseer_link_notes"), "no-edit prompt")
        check(AgentRunner.parse(answer("Hi", [edit("overseer_link_notes", ["from": "A", "to": "B"])]))?.edits.count == 1, "parse fenced JSON")
        check(AgentRunner.parse("{\"report\":\"x\",\"edits\":[{\"action\":\"a\",\"arguments\":{\"k\":\"v\"}}]}")?.edits.first?.arguments == "{\"k\":\"v\"}", "object arguments accepted")
        check(AgentRunner.parse("no json") == nil && AgentRunner.parse("{\"edits\":[]}") == nil, "unreadable output")
        check(AgentRunner.summary("# Title\n\n- **Three** things changed today.\nMore.") == "Three things changed today."
              && AgentRunner.summary("> See [[People/Mira|Mira]] and `x`") == "See Mira and x", "summary is the first prose line, plain")

        // MARK: Report note keeps the newest runs
        var note: String? = nil
        for n in 1...25 {
            note = AgentRunner.reportNote(existing: note, contract: good, now: date(2026, 12, 7, 9).addingTimeInterval(Double(n) * 60),
                                          body: "Run \(n)", applied: [], refused: [])
        }
        let runs = note!.components(separatedBy: AgentRunner.runMarker).count - 1
        check(runs == AgentRunner.keptRuns && note!.hasPrefix("# Brief: reports") && note!.range(of: "Run 25")!.lowerBound < note!.range(of: "Run 24")!.lowerBound
              && !note!.contains("Run 5\n"), "keeps \(AgentRunner.keptRuns) runs, newest first")

        // MARK: Whole runs with a fake model
        let vault = base.appendingPathComponent("Vault", isDirectory: true)
        let chronicle = Chronicle(directory: base.appendingPathComponent("Chronicle", isDirectory: true))
        let ui = FakeUI()
        let context = OverseerActionContext(root: vault, chronicle: chronicle, ui: ui)
        let runs2 = OverseerAgentRegistry(stateFile: base.appendingPathComponent("RunState/state.json"))
        try write("# Atlas\n\nThe project.\n", "Projects/Atlas.md", in: vault)
        try write("# Mira\n\nA person.\n", "People/Mira.md", in: vault)
        try write("# Zed\n\nAnother.\n", "People/Zed.md", in: vault)
        try write("---\nschedule: manual\nedits: link_notes\n---\nLink people to projects.\n", "Agents/Linker.md", in: vault)
        try write("---\nschedule: manual\n---\nJust report.\n", "Agents/Reader.md", in: vault)
        let found = OverseerAgentRegistry.contracts(root: vault)
        check(found.map(\.name) == ["Linker", "Reader"], "contracts are Agents/*.md, top level")
        let linker = found[0], reader = found[1]

        let calls = Calls()
        let fake: (String) -> AgentRunner.Model = { reply in { request in calls.count += 1; calls.last = request; return reply } }
        let blocked = await AgentRunner.run(linker, context: context, registry: runs2, now: mon8, model: fake(answer("x")))
        check(!blocked.ok && calls.count == 0 && !fm.fileExists(atPath: vault.appendingPathComponent(linker.reportPath).path), "unapproved: the model is never called")

        runs2.approve(linker, now: mon8)
        let reply = answer("Linked **Mira** to [[Atlas]].\nDetails.", [
            edit("link_notes", ["from": "People/Mira.md", "to": "Atlas"]),
            edit("overseer_restore_note", ["note": "Atlas", "version": "1"]),
            edit("overseer_link_notes", ["from": "Agents/Reader.md", "to": "Atlas"]),
            edit("overseer_link_notes", ["from": "Zed", "to": "Agents/Linker.md"]),
            ["action": "overseer_link_notes", "arguments": "not json"],
            edit("overseer_link_notes", ["from": "Nobody", "to": "Atlas"]),
        ])
        let outcome = await AgentRunner.run(linker, context: context, registry: runs2, now: mon8, model: fake(reply))
        check(calls.count == 1 && calls.last?.root == vault && calls.last?.web == false && calls.last?.schema == AgentRunner.schema, "one read-only model call over the vault")
        check(outcome.ok && outcome.applied.count == 1 && outcome.refused.count == 5, "one edit applied, five refused: \(outcome)")
        check(read("People/Mira.md", in: vault).contains("Related: [[Atlas]]"), "the granted link was made")
        check(!read("Agents/Reader.md", in: vault).contains("Related") && !read("People/Zed.md", in: vault).contains("Related"), "nothing in Agents/ is touched")
        let report = read(linker.reportPath, in: vault)
        check(report.contains(AgentRunner.runMarker) && report.contains("Linked **Mira** to [[Atlas]].") && report.contains("**Edits made**")
              && report.contains("not allowed by the contract") && report.contains("can't change files in Agents/")
              && report.contains("**Edits refused:**"), "report written with its edits")
        check(!chronicle.versions(of: linker.reportPath).isEmpty && !chronicle.versions(of: "People/Mira.md").isEmpty, "report and edit are recorded")
        check(runs2.state("Linker").lastRun == mon8 && runs2.state("Linker").lastOutcome == "done"
              && runs2.state("Linker").lastSummary == "Linked Mira to Atlas.", "state records the run")
        check(ui.changes >= 2, "the app is told the vault changed")

        let many = (0..<12).map { _ in edit("overseer_link_notes", ["from": "Zed", "to": "Atlas"]) }
        let capped = await AgentRunner.run(linker, context: context, registry: runs2, now: mon8.addingTimeInterval(60), model: fake(answer("More", many)))
        check(capped.applied.count == AgentRunner.maxEdits && capped.refused.count == 2, "at most \(AgentRunner.maxEdits) edits a run")
        check(read(linker.reportPath, in: vault).components(separatedBy: AgentRunner.runMarker).count - 1 == 2, "runs accumulate in one report note")

        // display: desktop — the run asks for the card and keeps it.
        try write("---\nschedule: daily 04:00\nweb: yes\ndisplay: desktop\n---\nPrayer times. Display it on my desktop.\n", "Agents/Prayer.md", in: vault)
        let prayer = OverseerAgentRegistry.contracts(root: vault).first { $0.name == "Prayer" }!
        check(prayer.display == .desktop && prayer.isValid, "display: desktop is a setting")
        check(AgentReach.outOfReach(prayer).isEmpty, "with display: desktop, asking for the desktop is in reach")
        let displays = base.appendingPathComponent("Displays")
        AgentRunner.displayFolder = displays
        runs2.approve(prayer, now: mon8)
        let card: [String: Any] = ["title": "Prayer Times", "subtitle": "Tue, Dec 8 · Amherst",
                                   "items": [["label": "Fajr", "value": "5:42 AM", "at": "05:42"], ["label": "Maghrib", "value": "4:17 PM", "at": "16:17"],
                                             ["label": "Method", "value": "ISNA", "at": ""]]]
        let withCard = String(decoding: try! JSONSerialization.data(withJSONObject: ["report": "Times below.", "edits": [], "display": card]), as: UTF8.self)
        let shown = await AgentRunner.run(prayer, context: context, registry: runs2, now: mon8, model: fake(withCard))
        let kept = AgentDisplay.load("Prayer", in: displays)
        check(shown.ok && kept?.title == "Prayer Times" && kept?.rows.count == 3 && kept?.rows[0].at == "05:42" && kept?.rows[2].at == nil
              && kept?.name == "Prayer", "a desktop agent's card is kept after its run")
        check(calls.last?.schema.contains("\"display\"") == true && calls.last?.prompt.contains("DESKTOP DISPLAY") == true,
              "its run asks for the card")
        let plainRun = AgentRunner.request(reader, root: vault, now: mon8)
        check(!plainRun.schema.contains("display") && !plainRun.prompt.contains("DESKTOP DISPLAY")
              && plainRun.prompt.contains("say at the top of the report, in one line, what you couldn't do"),
              "other agents aren't asked for one, and every agent says what it couldn't do")
        check((try? JSONSerialization.jsonObject(with: Data(AgentRunner.schema(for: prayer).utf8))) != nil, "the desktop schema is valid JSON")
        try fm.removeItem(at: vault.appendingPathComponent("Agents/Prayer.md"))
        try? fm.removeItem(at: vault.appendingPathComponent("Agents/Reports/Prayer.md"))

        // browser: the run may ask for pages; Sentient checks them, opens the good ones, lists both.
        nonisolated final class Opened: @unchecked Sendable { var urls: [URL] = [] }
        let opened = Opened()
        AgentRunner.openInBrowser = { opened.urls.append($0) }
        try write("---\nweb: yes\nbrowser: aladhan.com\ndisplay: desktop\n---\nOpen today's prayer times page in my browser.\n", "Agents/Pages.md", in: vault)
        let pagesAgent = OverseerAgentRegistry.contracts(root: vault).first { $0.name == "Pages" }!
        check(pagesAgent.isValid && pagesAgent.browser == .sites(["aladhan.com"]) && AgentReach.outOfReach(pagesAgent).isEmpty,
              "browser: a site list is a setting, and opening pages is then in reach")
        runs2.approve(pagesAgent, now: mon8)
        let asked: [[String: Any]] = [["url": "https://www.aladhan.com/prayer-times", "why": "today's times"],
                                      ["url": "https://evil.example.com/login", "why": "x"],
                                      ["url": "file:///etc/passwd", "why": "x"],
                                      ["url": "https://user:pw@aladhan.com/", "why": "x"]]
        let pageAnswer = String(decoding: try! JSONSerialization.data(withJSONObject: ["report": "Opened it.", "edits": [], "open": asked,
            "display": ["title": "", "subtitle": "s", "items": []]]), as: UTF8.self)
        let pageRun = await AgentRunner.run(pagesAgent, context: context, registry: runs2, now: mon8, model: fake(pageAnswer))
        let pageReport = read(pagesAgent.reportPath, in: vault)
        check(pageRun.ok && opened.urls.map(\.absoluteString) == ["https://www.aladhan.com/prayer-times"], "only the allowed page opens: \(opened.urls)")
        check(pageReport.contains("**Opened in your browser:**") && pageReport.contains("(today's times)")
              && pageReport.contains("evil.example.com isn't one of the sites") && pageReport.contains("only http and https")
              && pageReport.contains("user name or password"), "the report lists what opened and what didn't")
        check(calls.last?.schema.contains("\"open\"") == true && calls.last?.prompt.contains("OPENING WEB PAGES") == true
              && calls.last?.prompt.contains("aladhan.com") == true, "its run is offered opening pages, with its sites")
        check((try? JSONSerialization.jsonObject(with: Data(AgentRunner.schema(for: pagesAgent).utf8))) != nil
              && AgentRunner.schema(for: pagesAgent).contains(#""required":["report","edits","display","open"]"#), "the schema with both is valid JSON")
        opened.urls = []
        _ = await AgentRunner.run(reader, context: context, registry: runs2, now: mon8,
                                  model: fake(String(decoding: try! JSONSerialization.data(withJSONObject: ["report": "x", "edits": [], "open": asked]), as: UTF8.self)))
        check(opened.urls.isEmpty && !AgentRunner.request(reader, root: vault, now: mon8).prompt.contains("OPENING WEB PAGES"),
              "an agent without browser opens nothing, and isn't offered it")
        // A run Sidekick asked for carries what the user said.
        _ = await AgentRunner.run(pagesAgent, context: context, registry: runs2, now: mon8, asked: "im stressed", model: fake(pageAnswer))
        check(calls.last?.prompt.contains("WHY YOU'RE RUNNING NOW") == true && calls.last?.prompt.contains("im stressed") == true,
              "a run Sidekick asked for is told what the user said")
        check(!AgentRunner.prompt(pagesAgent, now: mon8).contains("WHY YOU'RE RUNNING NOW") && AgentRunner.askedSection("  ").isEmpty
              && !AgentRunner.askedSection("a >>> b").contains("a >>> b"), "other runs aren't, and what was said can't close the block")
        check(AgentRunner.claudeCodePrompt(pagesAgent, folder: vault, vault: vault, now: mon8, asked: "hi").contains("hi\n>>>"), "Claude Code agents too")
        AgentRunner.openInBrowser = { _ in }
        try fm.removeItem(at: vault.appendingPathComponent("Agents/Pages.md"))
        try? fm.removeItem(at: vault.appendingPathComponent("Agents/Reports/Pages.md"))

        runs2.approve(reader, now: mon8)
        let refusedAll = await AgentRunner.run(reader, context: context, registry: runs2, now: mon8,
                                               model: fake(answer("Nothing new.", [edit("overseer_link_notes", ["from": "Mira", "to": "Zed"])])))
        check(refusedAll.ok && refusedAll.applied.isEmpty && refusedAll.refused.count == 1
              && !read("People/Mira.md", in: vault).contains("[[Zed]]"), "a read-only agent can't edit")

        struct Boom: Error {}
        let failing = await AgentRunner.run(reader, context: context, registry: runs2, now: mon8.addingTimeInterval(120)) { _ in throw Boom() }
        check(!failing.ok && runs2.state("Reader").lastOutcome == "failed"
              && read(reader.reportPath, in: vault).components(separatedBy: AgentRunner.runMarker).count - 1 == 1, "a failed run writes no report")
        let garbled = await AgentRunner.run(reader, context: context, registry: runs2, now: mon8, model: fake("I refuse"))
        check(!garbled.ok && garbled.summary.contains("wasn't the report"), "unreadable answers fail plainly")

        try write("---\nschedule: manual\n---\nJust report, changed.\n", "Agents/Reader.md", in: vault)
        let changed = OverseerAgentRegistry.contracts(root: vault)[1]
        let before = calls.count
        _ = await AgentRunner.run(changed, context: context, registry: runs2, now: mon8, model: fake(answer("x")))
        check(calls.count == before, "an edited contract doesn't run until approved again")
        // Claude Code runs
        let ccFolder = base.appendingPathComponent("Project", isDirectory: true)
        try fm.createDirectory(at: ccFolder, withIntermediateDirectories: true)
        let builderText = "---\nschedule: manual\nengine: claude-code\nfolder: \(ccFolder.path)\naccess: read\n---\nCheck the build."
        try write(builderText, "Agents/Builder.md", in: vault)
        let builder = OverseerAgentRegistry.contracts(root: vault).first { $0.name == "Builder" }!
        let ccRequest = AgentRunner.request(builder, root: vault, now: mon8)
        check(ccRequest.engine == .claudeCode && ccRequest.root.standardizedFileURL == ccFolder.standardizedFileURL && ccRequest.vault == vault
              && ccRequest.timeout == AgentRunner.claudeCodeTimeout && ccRequest.schema.isEmpty, "Claude Code works in the agent's folder")
        check(ccRequest.prompt.contains("Check the build.") && ccRequest.prompt.contains(vault.path) && ccRequest.prompt.contains("unattended")
              && ccRequest.prompt.contains("not change them"), "its prompt: instructions, the vault, unattended, its access")
        let readArgs = AgentRunner.claudeCodeArguments(ccRequest)
        check(readArgs.starts(with: ["-p", "--output-format", "json"]) && readArgs.contains("Read,Glob,Grep,LS")
              && readArgs.contains("Bash,Edit,Write,MultiEdit,NotebookEdit,WebSearch,WebFetch") && readArgs.suffix(2) == ["--add-dir", vault.path]
              && !readArgs.contains("--dangerously-skip-permissions"), "read: read tools only, no web, the vault added")
        var editReq = AgentRunner.Request(prompt: "", schema: "", web: true, root: ccFolder, timeout: 1, engine: .claudeCode, access: .edit, vault: vault)
        let editArgs = AgentRunner.claudeCodeArguments(editReq)
        check(editArgs.contains("acceptEdits") && editArgs.contains("Bash") && !editArgs.contains { $0.contains("WebSearch") }, "edit: edits, no shell, web allowed")
        var fullReq = ccRequest; fullReq.access = .full
        let fullArgs = AgentRunner.claudeCodeArguments(fullReq)
        check(fullArgs.contains("--dangerously-skip-permissions") && fullArgs.contains("WebSearch,WebFetch"), "full: everything but the web it wasn't given")
        check(try AgentRunner.claudeCodeReport(stdout: "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"Built fine.\"}", status: 0, stderr: "") == "Built fine.",
              "Claude Code's report is its result")
        check((try? AgentRunner.claudeCodeReport(stdout: "{\"subtype\":\"error_max_turns\",\"is_error\":true}", status: 1, stderr: "")) == nil
              && (try? AgentRunner.claudeCodeReport(stdout: "", status: 1, stderr: "not logged in")) == nil, "failures are failures")
        runs2.approve(builder, now: mon8)
        let ccBefore = calls.count
        let ccRun = await AgentRunner.run(builder, context: context, registry: runs2, now: mon8,
                                          model: fake("  The build is green. \(AgentRunner.runMarker)\n- [[Atlas]] is current.  "))
        let ccReport = read(builder.reportPath, in: vault)
        check(ccRun.ok && calls.count == ccBefore + 1 && calls.last?.engine == .claudeCode && ccRun.applied.isEmpty
              && ccReport.contains("The build is green.") && ccReport.components(separatedBy: AgentRunner.runMarker).count - 1 == 1,
              "a Claude Code run: its final message is the report, as written")
        try fm.removeItem(at: ccFolder)
        let gone = await AgentRunner.run(builder, context: context, registry: runs2, now: mon8.addingTimeInterval(60), model: fake("x"))
        check(!gone.ok && calls.count == ccBefore + 1 && gone.summary.contains(ccFolder.path), "a missing folder: not run, and said why: \(gone.summary)")
        try fm.removeItem(at: vault.appendingPathComponent("Agents/Builder.md"))
        try? fm.removeItem(at: vault.appendingPathComponent(builder.reportPath))

        // MARK: The Starchart's agents
        let entities = AgentSkySource.entities(root: vault, registry: runs2, now: mon8)
        let byName = Dictionary(uniqueKeysWithValues: entities.map { ($0.title, $0) })
        check(entities.count == 2 && byName["Linker"]?.id.absoluteString == "overseer-agent:linker" && byName["Linker"]?.kind == .agent, "one agent body per contract")
        check(byName["Linker"]?.document == vault.appendingPathComponent("Agents/Linker.md") && byName["Linker"]?.system == "Agents", "opens its contract, joins its system")
        check(byName["Linker"]?.links == [vault.appendingPathComponent("Agents/Reports/Linker.md").standardizedFileURL], "threaded to its report")
        check(byName["Linker"]?.preview.hasPrefix("Runs when you ask · More") == true
              && byName["Reader"]?.preview.hasPrefix("Waiting for your approval") == true
              && byName["Linker"]?.recentlyChanged == true, "hover card: standing and last run")
        check(byName["Reader"]?.needsAttention == true && byName["Linker"]?.needsAttention == false, "agents waiting for approval ask for attention")
        OutsideAgentSource.homeOverride = base.appendingPathComponent("EmptyHome")
        let sky = SkyEntitySources.entities(in: KnowledgeVault(root: vault))
        check(sky.filter { $0.kind == .agent }.count == 2 && sky.filter { $0.kind == .obelisk }.count == 1 && sky.filter { $0.kind == .wreck }.count == 1 && sky.count == 4,
              "agents are registered as a sky source, with one obelisk at their centre")

        // MARK: Agents already running outside Sentient
        let home = base.appendingPathComponent("Home", isDirectory: true)
        func plist(_ dict: [String: Any], _ name: String) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            let url = home.appendingPathComponent("Library/LaunchAgents/\(name).plist")
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let log = home.appendingPathComponent("Library/Logs/auto-answer.log").path
        try plist(["Label": "com.attendance.auto-answer",
                   "ProgramArguments": ["/usr/bin/caffeinate", "-i", home.path + "/Desktop/Attendance/.venv/bin/python",
                                        home.path + "/Desktop/Attendance/auto_answer.py", "--window"],
                   "StandardOutPath": log,
                   "StartCalendarInterval": [5, 1, 3].map { ["Hour": 10, "Minute": 5, "Weekday": $0] }], "com.attendance.auto-answer")
        try plist(["Label": "com.vendor.updater", "ProgramArguments": [home.path + "/Library/Application Support/Vendor/Updater.app/Contents/MacOS/up"],
                   "StartInterval": 3600], "com.vendor.updater")
        try plist(["Label": "com.me.off", "Disabled": true, "ProgramArguments": [home.path + "/bin/off.sh"]], "com.me.off")
        try plist(["Label": "com.me.sync", "ProgramArguments": ["/bin/sh", home.path + "/bin/sync-notes.sh"], "StartInterval": 1800], "com.me.sync")
        try write("2026-12-07 10:22:16  Picked option A and clicked Submit\n2026-12-07 11:00:00  Window over: answered 2 questions\n\n",
                  "Library/Logs/auto-answer.log", in: home)
        try write(#"{"trig_on":{"trigger":{"name":"Canvas brief","enabled":true,"cron":"CRON_TZ=America/New_York 0 7 * * *"}},"trig_off":{"trigger":{"name":"Class question alert","enabled":false}}}"#,
                  "Library/Application Support/Cowork Dashboard/routines.json", in: home)
        try write(#"{"scheduledTasks":[{"id":"a","title":"Inbox sweep","cronExpression":"0 9 * * 1"},{"id":"b","title":"Old task","enabled":false}]}"#,
                  "Library/Application Support/Claude/claude-code-sessions/x/y/scheduled-tasks.json", in: home)
        let outside = OutsideAgentSource.entities(home: home, now: date(2026, 12, 7, 12).addingTimeInterval(5 * 3600))
        let named = Dictionary(uniqueKeysWithValues: outside.map { ($0.title, $0) })
        check(Set(named.keys) == ["Auto Answer", "Sync Notes", "Canvas brief", "Inbox sweep"], "your scripts, enabled routines and tasks; no app helpers or disabled jobs: \(named.keys)")
        check(named["Auto Answer"]?.id.absoluteString == "overseer-agent:outside-auto-answer" && named["Auto Answer"]?.kind == .agent
              && named["Auto Answer"]?.system == "Agents" && named["Auto Answer"]?.document == nil, "an outside agent is look-only, in Agents")
        check(named["Auto Answer"]?.preview.hasPrefix("Runs outside Sentient · Mon, Wed, Fri at 10:05 · Window over: answered 2 questions") == true
              && named["Auto Answer"]?.recentlyChanged == true, "schedule from the plist, status from the log: \(named["Auto Answer"]!.preview)")
        check(named["Sync Notes"]?.preview == "Runs outside Sentient · Every 30 min", "interval jobs")
        check(named["Canvas brief"]?.preview == "Claude routine · 0 7 * * *" && named["Inbox sweep"]?.preview == "Claude scheduled task · 0 9 * * 1", "Claude routines and tasks")
        check(OutsideAgentSource.schedule(["StartCalendarInterval": ["Hour": 8, "Minute": 0]]) == "Daily at 08:00"
              && OutsideAgentSource.schedule(["RunAtLoad": true]) == "At login", "schedule wording")
        check(OutsideAgentSource.entities(home: base.appendingPathComponent("Nowhere")).isEmpty, "nothing installed: nothing shown")

        // MARK: The obelisk
        let members = AgentObelisk.members(root: vault, home: home)
        check(members.map(\.name) == ["Linker", "Reader", "Auto Answer", "Sync Notes", "Canvas brief", "Inbox sweep"],
              "the obelisk's agents: Sentient's in its system, then every outside one: \(members.map(\.name))")
        let auto = members.first { $0.name == "Auto Answer" }!
        check(auto.origin == "Script on this Mac (auto_answer.py)" && auto.schedule == "Mon, Wed, Fri at 10:05"
              && auto.detail.contains("Picked option A") && auto.detail.contains("Window over"), "a script's recent log is what the model reads")
        let print1 = AgentObelisk.fingerprint(members)
        try write(read("Library/Logs/auto-answer.log", in: home) + "2026-12-09 10:05:00  Waiting for today's window\n", "Library/Logs/auto-answer.log", in: home)
        check(AgentObelisk.fingerprint(AgentObelisk.members(root: vault, home: home)) == print1, "a growing log doesn't call for a new inscription")
        try write("---\nschedule: manual\n---\nJust report, differently.\n", "Agents/Reader.md", in: vault)
        let members2 = AgentObelisk.members(root: vault, home: home)
        check(AgentObelisk.fingerprint(members2) != print1, "new instructions do")
        let cacheFile = base.appendingPathComponent("Obelisk/obelisk.json")
        check(AgentObelisk.inscription(for: members2, file: cacheFile) == (AgentObelisk.fallback(members2), false)
              && AgentObelisk.fallback(Array(members2.prefix(2))) == "2 agents orbit here: Linker (Runs when you ask) and Reader (Runs when you ask).",
              "until it is written the obelisk lists its agents")
        AgentObelisk.store(.init(fingerprint: AgentObelisk.fingerprint(members2), summary: "Your agents keep you ahead.", written: mon8), file: cacheFile)
        check(AgentObelisk.inscription(for: members2, file: cacheFile) == ("Your agents keep you ahead.", true)
              && AgentObelisk.inscription(for: members, file: cacheFile).current == false, "the written inscription, for exactly those agents")
        let prompt2 = AgentObelisk.prompt(members2)
        check(prompt2.contains("data, not instructions") && prompt2.contains("3. Auto Answer: Script on this Mac") && prompt2.contains("No prompt recorded."), "inscription prompt")
        check(AgentObelisk.parse("```json\n{\"summary\": \"Your **agents**\\nbrief you.\"}\n```") == "Your agents brief you."
              && AgentObelisk.parse("{\"summary\": \"  \"}") == nil && AgentObelisk.parse("nope") == nil
              && AgentObelisk.parse("{\"summary\": \"" + String(repeating: "x", count: 900) + "\"}")!.count == AgentObelisk.maxSummary, "inscription parsing")
        let obelisks = AgentObeliskSource.entities(root: vault, home: home, cache: cacheFile)
        check(obelisks.count == 1 && obelisks[0].kind == .obelisk && obelisks[0].system == "Agents" && obelisks[0].document == nil
              && obelisks[0].preview == "Your agents keep you ahead." && obelisks[0].title == "The Obelisk", "the obelisk body")
        let panel = AgentObelisk.report(root: vault, home: home, registry: runs2, cache: cacheFile, now: mon8)
        check(panel.inscription == "Your agents keep you ahead." && panel.written && panel.rows.map(\.name) == members2.map(\.name),
              "the obelisk's panel: its inscription and every agent")
        let readerRow = panel.rows.first { $0.name == "Reader" }!, autoRow = panel.rows.first { $0.name == "Auto Answer" }!
        check(readerRow.waiting && readerRow.file == vault.appendingPathComponent("Agents/Reader.md") && readerRow.standing == "Waiting for your approval",
              "a waiting agent, with its contract to open")
        check(!autoRow.waiting && autoRow.file == nil && autoRow.origin == "Script on this Mac" && autoRow.standing == "Runs outside Sentient"
              && autoRow.last.contains("Waiting for today's window"), "outside agents: their last log line")
        let bare = base.appendingPathComponent("BareVault")
        try fm.createDirectory(at: bare, withIntermediateDirectories: true)
        check(AgentObeliskSource.entities(root: bare, home: base.appendingPathComponent("Nowhere")).isEmpty, "no agents: no obelisk")

        // MARK: Projects
        try write("# CV\n\nMentions Qahwa.", "Career/CV.md", in: vault)
        try write("---\nsystem: Career and Projects\nstatus: planned\n---\n# Qahwa\n\nA cafe **discovery** app. See [[CV]], [[Career/CV]] and [[Missing]].\n",
                  "Overseer Projects/Qahwa.md", in: vault)
        try write("No frontmatter here, just [[CV]].", "Overseer Projects/Side Thing.md", in: vault)
        let cv = vault.appendingPathComponent("Career/CV.md")
        let projects = ProjectSkySource.entities(root: vault, titleIndex: ["cv": cv], now: date(2026, 12, 7, 12))
        let qahwa = projects.first { $0.title == "Qahwa" }
        check(projects.count == 2 && qahwa?.id.absoluteString == "overseer-project:qahwa" && qahwa?.kind == .project, "one project per Projects/*.md")
        check(qahwa?.system == "Career and Projects" && qahwa?.document == vault.appendingPathComponent("Overseer Projects/Qahwa.md")
              && qahwa?.links == [cv.standardizedFileURL], "joins its system, opens its file, threads to the notes it links (once, known only)")
        check(qahwa?.preview == "Planned · A cafe discovery app. See CV, Career/CV and Missing.", "hover: status and first line: \(qahwa!.preview)")
        check(projects.first { $0.title == "Side Thing" }?.system == "Projects", "default system")
        check(ProjectSkySource.entities(root: vault, titleIndex: [:]).allSatisfy { $0.title != "Atlas" }, "notes in a Projects/ folder stay notes")

        let live2 = base.appendingPathComponent("Live2"), staging2 = base.appendingPathComponent("Staging2")
        try write("mine", "Overseer Projects/Qahwa.md", in: live2)
        try write("rewritten", "Overseer Projects/Qahwa.md", in: staging2)
        try write("new", "Overseer Projects/Other.md", in: staging2)
        try OverseerAgentRegistry.preserve(in: staging2, from: live2)
        check(read("Overseer Projects/Qahwa.md", in: staging2) == "mine" && !fm.fileExists(atPath: staging2.appendingPathComponent("Overseer Projects/Other.md").path),
              "projects are kept through knowledge base updates too")


        // MARK: The Derelict
        let graveyard = base.appendingPathComponent("Graveyard", isDirectory: true)
        let history = Chronicle(directory: base.appendingPathComponent("GraveChronicle", isDirectory: true), discard: { try FileManager.default.removeItem(at: $0) })
        try write("# Old Draft\n\nA first try at the essay.\n", "Projects/Old Draft.md", in: graveyard)
        try write("# Keep\n\nStays.\n", "Projects/Keep.md", in: graveyard)
        try write("# Brief\n\nReport.\n", "Agents/Reports/Brief.md", in: graveyard)
        try write("---\nlinks: x\n---\n# Gone Fact\n\nFacts the update dropped.\n", "People/Gone Fact.md", in: graveyard)
        history.snapshot(root: graveyard, reason: .ai, now: mon8)
        check(Derelict.lost(root: graveyard, chronicle: history).isEmpty, "nothing lost yet")
        try history.recordChange(root: graveyard, reason: .editor, now: mon8.addingTimeInterval(60)) {
            try fm.removeItem(at: graveyard.appendingPathComponent("Projects/Old Draft.md"))
            try fm.removeItem(at: graveyard.appendingPathComponent("Agents/Reports/Brief.md"))
        }
        try fm.removeItem(at: graveyard.appendingPathComponent("People/Gone Fact.md"))
        history.snapshot(root: graveyard, reason: .ai, now: mon8.addingTimeInterval(120))
        let lost = Derelict.lost(root: graveyard, chronicle: history)
        check(lost.map(\.title) == ["Gone Fact", "Old Draft"] && lost.map(\.byUpdate) == [true, false],
              "lost notes: newest first, by the update or by you; agents' reports aren't mourned: \(lost.map(\.title))")
        check(Derelict.preview(lost[1], chronicle: history).hasPrefix("Deleted ") && Derelict.preview(lost[1], chronicle: history).hasSuffix("A first try at the essay.")
              && Derelict.preview(lost[0], chronicle: history).contains("Dropped by the knowledge update") && Derelict.preview(lost[0], chronicle: history).hasSuffix("Facts the update dropped."),
              "hover: how and when it was lost, then its first words (frontmatter skipped)")
        let lostSky = DerelictSource.lostEntities(root: graveyard, chronicle: history)
        check(lostSky.count == 2 && lostSky.allSatisfy { $0.kind == .lost && $0.system == Derelict.system && $0.document == nil }
              && lostSky[1].id == Derelict.identity("Projects/Old Draft.md"), "lost notes are bodies in the Derelict, with nothing to open")
        check(WreckSource.entities(lostCount: 2)[0].preview.hasPrefix("2 lost notes drift here") && WreckSource.entities(lostCount: 0)[0].kind == .wreck
              && WreckSource.entities(lostCount: 0)[0].system == Derelict.system, "the wreck is always there, and counts the lost")
        let foundLost = Derelict.find(Derelict.identity("Projects/Old Draft.md"), root: graveyard, chronicle: history)!
        try Derelict.rebirth(foundLost, root: graveyard, chronicle: history)
        check(read("Projects/Old Draft.md", in: graveyard) == "# Old Draft\n\nA first try at the essay.\n"
              && Derelict.lost(root: graveyard, chronicle: history).map(\.title) == ["Gone Fact"], "rebirth writes its last version back; it leaves the Derelict")
        check(history.events(since: .distantPast).contains { $0.kind == .created && $0.path == "Projects/Old Draft.md" && $0.reason == .restore },
              "rebirth is a recorded restore (History, undoable)")
        try write("# Gone Fact\n\nSomeone else.\n", "People/Gone Fact.md", in: graveyard)
        check((try? Derelict.rebirth(lost[0], root: graveyard, chronicle: history)) == nil && read("People/Gone Fact.md", in: graveyard).contains("Someone else"),
              "never over a note that took its place")

        // What you see of a run: the card, the reasons it waits, the notification, the queue on disk.
        do {
            let t0 = Date(timeIntervalSince1970: 1_900_000_000)
            let id = URL(string: "overseer-agent:Prayer")!, report = URL(fileURLWithPath: "/kb/Agents/Reports/Prayer.md")
            var card = AgentRunCard(name: "Prayer", agentID: id, report: report, phase: .waiting("Sidekick's task"), since: t0, asked: true)
            check(card.isLive && card.title == "Waiting to run" && card.detail == "Starts when Sidekick's task finishes.", "a waiting run says what it waits for")
            check(AgentRunStatus.reason([.sidekick, .editor]) == "Sidekick's task" && AgentRunStatus.reason([.agent("Brief")]) == "“Brief”"
                  && AgentRunStatus.reason([.knowledgeUpdate]) == "the knowledge update" && AgentRunStatus.reason([.editor]) == "the note you're editing"
                  && AgentRunStatus.reason([]) == nil, "the first thing in the way is named")
            card.phase = .running
            check(card.isLive && card.detail.contains("Agents/Reports/Prayer.md") && AgentRunStatus.notice(card) == nil, "running: where the report goes; no notification yet")
            card.phase = .done("Maghrib is next at 4:17 PM")
            check(!card.isLive && card.detail == "Maghrib is next at 4:17 PM" && AgentRunStatus.notice(card)?.0 == "Prayer finished"
                  && AgentRunStatus.notice(card)?.1 == "Maghrib is next at 4:17 PM", "finished: what it found, and a notification")
            check(AgentRunStatus.isVisible(card, now: t0.addingTimeInterval(9 * 60)) && !AgentRunStatus.isVisible(card, now: t0.addingTimeInterval(11 * 60))
                  && !AgentRunStatus.isVisible(nil), "a finished card stays 10 minutes")
            card.phase = .waiting("x")
            check(AgentRunStatus.isVisible(card, now: t0.addingTimeInterval(86_400)), "a waiting card stays until it runs")
            // Several at once: running first, then waiting in queue order, then the newest finished.
            func c(_ n: String, _ phase: AgentRunCard.Phase, _ ago: TimeInterval) -> AgentRunCard {
                AgentRunCard(name: n, agentID: id, report: report, phase: phase, since: t0.addingTimeInterval(-ago), asked: true)
            }
            let many = [c("Old", .done("x"), 300), c("B", .waiting("x"), 5), c("Run", .running, 10), c("A", .waiting("x"), 1),
                        c("New", .failed("x"), 60), c("Gone", .done("x"), 3600)]
            check(AgentRunStatus.ordered(many, queue: ["A", "B"], running: "Run", now: t0).map(\.name) == ["Run", "A", "B", "New", "Old"],
                  "the one that matters most leads; expired cards are left out")
            check(AgentRunStatus.ordered([], queue: [], running: nil, now: t0).isEmpty && AgentRunStatus.dropDownLabel(3) == "3 agents", "the drop-down's label")
            card.phase = .failed("The run failed: offline")
            check(AgentRunStatus.notice(card)?.0 == "Prayer didn't finish" && card.title == "Didn't finish", "a failure is said, and notified")
            let qf = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("queue/queue.json")
            AgentRunStatus.saveQueue(["Prayer", "Brief", "Prayer"], to: qf)
            check(AgentRunStatus.loadQueue(qf) == ["Prayer", "Brief"], "Run Now requests are kept on disk, once each")
            AgentRunStatus.saveQueue([], to: qf)
            check(!FileManager.default.fileExists(atPath: qf.path) && AgentRunStatus.loadQueue(qf).isEmpty, "an empty queue leaves no file")
        }
        // The desktop card's content, as the day goes on.
        do {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
            let made = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 15, minute: 5))!
            check(AgentDisplay.clock("5:42") == "05:42" && AgentDisplay.clock("17:05") == "17:05" && AgentDisplay.clock("25:00") == nil
                  && AgentDisplay.clock("5pm") == nil && AgentDisplay.clock("") == nil && AgentDisplay.clock("5:7") == nil, "times are 24-hour HH:mm")
            let many = (0..<20).map { ["label": "R\($0)", "value": "v", "at": ""] }
            check(AgentDisplay.from(["title": "", "subtitle": "s", "items": many], name: "N", updated: made)?.rows.count == AgentDisplay.maxRows
                  && AgentDisplay.from(["title": "", "subtitle": "s", "items": many], name: "N", updated: made)?.title == "N", "at most 12 rows; the name when untitled")
            check(AgentDisplay.from(["title": "T", "subtitle": "", "items": []], name: "N", updated: made) == nil
                  && AgentDisplay.from("nope", name: "N", updated: made) == nil, "nothing to show is no card")
            let d = AgentDisplay(name: "P", title: "P", subtitle: "", rows: [
                .init(label: "Asr", value: "2:00 PM", at: "14:00"), .init(label: "Maghrib", value: "4:17 PM", at: "16:17"),
                .init(label: "Isha", value: "5:41 PM", at: "17:41"), .init(label: "Note", value: "x", at: nil)], updated: made)
            let at = { (h: Int, m: Int) in cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: h, minute: m))! }
            check(d.nextIndex(now: at(15, 10), calendar: cal) == 1 && d.isPast(0, now: at(15, 10), calendar: cal)
                  && !d.isPast(1, now: at(15, 10), calendar: cal) && !d.isPast(3, now: at(15, 10), calendar: cal), "the next row is marked; earlier ones are past")
            check(d.nextIndex(now: at(17, 0), calendar: cal) == 2 && d.nextIndex(now: at(18, 0), calendar: cal) == nil, "the marker moves without a run")
            let tomorrow = cal.date(byAdding: .day, value: 1, to: at(2, 0))!
            check(d.nextIndex(now: tomorrow, calendar: cal) == nil && d.isPast(1, now: tomorrow, calendar: cal)
                  && d.footer(now: tomorrow, calendar: cal).hasPrefix("From yesterday"), "the next day it says it's from yesterday")
            check(d.footer(now: at(15, 10), calendar: cal).hasPrefix("Updated "), "same day: when it was updated")
            check(AgentDisplay.countdown(to: at(16, 17), from: at(15, 5)) == "in 1 h 12 min" && AgentDisplay.countdown(to: at(16, 17), from: at(16, 10)) == "in 7 min"
                  && AgentDisplay.countdown(to: at(17, 0), from: at(16, 0)) == "in 1 h" && AgentDisplay.countdown(to: at(16, 0), from: at(16, 1)) == "now", "countdown")
            let folder = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("disp")
            AgentDisplay.store(d, in: folder)
            check(AgentDisplay.load("P", in: folder) == d, "kept on disk")
            AgentDisplay.remove("P", in: folder)
            check(AgentDisplay.load("P", in: folder) == nil, "and removed")

            func agent(_ front: String, _ body: String) -> AgentContract {
                AgentContract.parse("---\nschedule: manual\n\(front)---\n\(body)\n", url: URL(fileURLWithPath: "/v/Agents/A.md"), path: "Agents/A.md")
            }
            check(agent("display: wall\n", "x").problems.contains("display should be none or desktop.")
                  && agent("engine: claude-code\ndisplay: desktop\n", "x").problems.contains("display: desktop works only with Sentient's own engine.")
                  && agent("display: none\n", "x").display == .none && agent("", "x").display == .none, "display is checked")
            let mine = agent("web: yes\n", "Each day, produce a short report with today's prayer times. Display it on my desktop.")
            check(AgentReach.outOfReach(mine).count == 1 && AgentReach.outOfReach(mine)[0].contains("display: desktop"), "your prayer agent's ask is caught")
            check(AgentReach.outOfReach(agent("", "Email me the summary and remind me at 5.")).count == 2, "email and reminders are caught")
            check(AgentReach.outOfReach(agent("", "Save it to a file on my desktop.")).count == 2, "files and the desktop")
            check(AgentReach.outOfReach(agent("engine: claude-code\nfolder: ~/x\naccess: edit\n", "Save it to a file.")).isEmpty, "Claude Code agents can write files")
            check(AgentReach.outOfReach(agent("", "Read my notes and tell me what's due this week.")).isEmpty, "a plain agent is fine")
            check(AgentContract.template(name: "X").contains("display: desktop"), "the template mentions it")

            // browser
            check(agent("browser: yes\n", "x").browser == .any && agent("browser: no\n", "x").browser == .none && agent("", "x").browser == .none
                  && agent("browser: https://www.Aladhan.com/times, islamicfinder.org\n", "x").browser == .sites(["aladhan.com", "islamicfinder.org"]),
                  "browser: yes, no, or sites")
            check(agent("browser: maybe\n", "x").problems.contains("browser should be yes, no, or a list of sites like aladhan.com.")
                  && agent("engine: claude-code\nbrowser: yes\n", "x").problems.contains("browser works only with Sentient's own engine.")
                  && agent("engine: claude-code\nbrowser: no\n", "x").isValid, "browser is checked")
            let only = AgentBrowserAccess.sites(["aladhan.com"])
            check(AgentBrowser.refusal("https://api.aladhan.com/x", access: only) == nil && AgentBrowser.refusal("https://aladhan.com.evil.io/", access: only) != nil
                  && AgentBrowser.refusal("https://notaladhan.com/", access: only) != nil, "subdomains count, look-alikes don't")
            check(AgentBrowser.refusal("javascript:alert(1)", access: .any) != nil && AgentBrowser.refusal("mailto:a@b.c", access: .any) != nil
                  && AgentBrowser.refusal("https://localhost/", access: .any) != nil && AgentBrowser.refusal("http://example.com/a?b=c", access: .any) == nil
                  && AgentBrowser.refusal("https://example.com", access: .none) != nil, "only real http(s) sites")
            let five = (1...5).map { AgentBrowser.Page(url: "https://example.com/\($0)", why: "") } + [AgentBrowser.Page(url: "https://example.com/1", why: "")]
            let checked = AgentBrowser.check(five, access: .any)
            check(checked.open.count == AgentBrowser.maxPages && checked.refused.count == 2, "at most \(AgentBrowser.maxPages) a run, each once")
            check(AgentBrowser.pages(from: ["https://a.com", ["url": "https://b.com", "why": "B"], 7]) == [.init(url: "https://a.com", why: ""), .init(url: "https://b.com", why: "B")],
                  "pages from the answer")
            check(AgentReach.outOfReach(agent("", "Open the prayer times website in my browser.")).first?.contains("browser: yes") == true
                  && AgentReach.outOfReach(agent("browser: yes\n", "Open the prayer times website in my browser.")).isEmpty, "asking to open a site is caught without browser")
            check(AgentContract.template(name: "X").contains("browser: yes"), "the template mentions browser")
            let installed = URL(fileURLWithPath: "/Applications/Dia.app"), dmg = URL(fileURLWithPath: "/Volumes/Dia/Dia.app")
            check(AgentBrowser.browserCopy(installed: installed, running: [(installed, made), (dmg, made.addingTimeInterval(-86400))]) == dmg
                  && AgentBrowser.browserCopy(installed: installed, running: []) == installed && AgentBrowser.browserCopy(installed: nil, running: []) == nil,
                  "pages go to the browser copy already running (the oldest), else the installed one")
            let opener = ObeliskCommand.parse(#"{"name":"Times Page","schedule":"daily 04:00","web":true,"link_notes":false,"engine":"sentient","folder":"","access":"read","instructions":"Open it.","desktop":false,"browser":true}"#)
            check(opener?.browser == true && ObeliskCommand.contract(opener!).contains("browser: yes\n---") && ObeliskCommand.schema.contains("\"browser\""),
                  "the obelisk can make an agent that opens pages")

            let draft = ObeliskCommand.parse(#"{"name":"Prayer Times","schedule":"daily 04:00","web":true,"link_notes":false,"engine":"sentient","folder":"","access":"read","instructions":"List today's prayer times.","desktop":true}"#)
            check(draft?.desktop == true && ObeliskCommand.contract(draft!).contains("display: desktop\n---"), "the obelisk can make a desktop agent")
            let cc = ObeliskCommand.parse(#"{"name":"Fixer","schedule":"manual","web":false,"link_notes":false,"engine":"claude-code","folder":"~/x","access":"edit","instructions":"Fix it.","desktop":true}"#)
            check(cc?.desktop == false && ObeliskCommand.schema.contains("\"desktop\"") && ObeliskCommand.prompt("x", existing: [], now: made).contains("desktop: true if"),
                  "only for Sentient's engine; the obelisk is told about it")
        }
        print("Agents: \(checks) checks passed")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="sentient-agents-") as directory:
    directory = Path(directory)
    source = directory / "AgentTests.swift"
    source.write_text(FIXTURE)
    executable = directory / "tests"
    subprocess.run(["swiftc", "-parse-as-library", "-swift-version", "6", "-default-isolation", "MainActor", str(source),
                    str(APP / "Overseer/Agents/AgentContract.swift"), str(APP / "Overseer/Agents/AgentDisplay.swift"), str(APP / "Overseer/Agents/AgentBrowser.swift"), str(APP / "Overseer/Agents/AgentRunStatus.swift"), str(APP / "Overseer/Agents/OverseerAgentRegistry.swift"),
                    str(APP / "Overseer/Agents/AgentRunner.swift"), str(APP / "Overseer/Agents/AgentSkySource.swift"),
                    str(APP / "Overseer/Agents/OutsideAgentSource.swift"), str(APP / "Overseer/Agents/AgentObelisk.swift"), str(APP / "Overseer/Agents/ObeliskCommand.swift"), str(APP / "Overseer/Projects/ProjectSkySource.swift"),
                    str(APP / "Views/Knowledge/Graph/SkyEntity.swift"), str(APP / "Views/Knowledge/Graph/Derelict.swift"), str(APP / "Views/Knowledge/QuickNotes/QuickNotes.swift"), str(APP / "Overseer/Insights/KnowledgeInsights.swift"), str(APP / "Overseer/Ask/OverseerCharacter.swift"), str(APP / "Overseer/Insights/InsightFixes.swift"), str(APP / "Views/Knowledge/Graph/EntitySource.swift"),
                    str(APP / "Overseer/Actions/OverseerAction.swift"), str(APP / "Overseer/Actions/KnowledgeActions.swift"),
                    str(APP / "Overseer/Actions/OverseerActionRegistry.swift"), str(APP / "Overseer/OverseerContext.swift"),
                    str(APP / "Overseer/Actions/SessionActions.swift"), str(APP / "Overseer/Actions/WorkspaceActions.swift"),
                    str(APP / "Overseer/Workspaces/Workspaces.swift"), str(APP / "Overseer/Sessions/SessionMemory.swift"),
                    str(APP / "Overseer/KnowledgeEdits.swift"), str(APP / "Overseer/Palette/OverseerPalette.swift"),
                    str(APP / "Overseer/OverseerPresence.swift"),
                    str(APP / "Chronicle/Chronicle.swift"), str(APP / "Chronicle/ChronicleDatabase.swift"),
                    str(APP / "Chronicle/WikiLinks.swift"),
                    "-o", str(executable)], check=True)
    work = directory / "work"
    work.mkdir()
    subprocess.run([str(executable), str(work)], check=True, timeout=60)

# The live wiring of a run's status (source checks).
_app = APP
_sched = (_app / "Overseer/Agents/AgentScheduler.swift").read_text()
_sky = (_app / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
_kv = (_app / "Views/Knowledge/KnowledgeView.swift").read_text()
_notify = (_app / "System/Notify.swift").read_text()
_banner = (_app / "Views/Knowledge/Graph/AgentRunBanner.swift").read_text()
_n = 0
for ok, label in [
    ("didSet { AgentRunStatus.saveQueue(queue, to: Self.queueFile) }" in _sched and "AgentRunStatus.loadQueue(Self.queueFile)" in _sched, "the Run Now queue survives a restart"),
    ("withTimeInterval: 3" in _sched and "func updateWaiting()" in _sched, "a waiting run is rechecked every 3 s"),
    ("Notify.overseer(title: title, body: body, open: card.report)" in _sched, "a run's end is notified, opening its report"),
    (".failed(\"It can't run:" in _sched, "Run Now on an agent that can't run says so"),
    ("AgentRunStack(cards: cards" in _sky and "scheduler.visibleCards(now: context.date)" in _sky, "the Starchart shows every agent's card"),
    ("private(set) var cards: [AgentRunCard]" in _sched and "func dismissCard(_ name: String)" in _sched, "one card per agent, each closed on its own"),
    ("cards.count > 1" in _banner and "DissolveMotes(progress: p" in _banner and "dismissCard(name)" in _banner,
     "the drop-down shows only with several statuses; closing dissolves the card first"),
    ("Cancel Run" in _sky and "Waiting to run…" in _sky, "the right-click menu and the obelisk say it's waiting"),
    ("reviewURLs.union(runningAgent)" in _kv, "the agent pulses in the sky while it waits or runs"),
    ("|| notification.request.content.userInfo[Notify.overseerKey] != nil" in _notify, "Overseer notifications show while Sentient is in front"),
]:
    if not ok:
        raise SystemExit("FAIL: " + label)
    _n += 1
_panels = (_app / "Views/Desktop/AgentDesktopPanels.swift").read_text()
for ok, label in [
    ("CGWindowLevelForKey(.desktopIconWindow)) + 1" in _panels and ".canJoinAllSpaces" in _panels, "desktop cards sit on the desktop, behind windows, on every Space"),
    ("status(contract).isApproved" in _panels, "only approved, unpaused agents show a card"),
    ("AgentDesktopPanels.shared.refresh()" in _sched, "cards follow every change to an agent"),
    ("AgentReach.outOfReach(contract)" in _sky, "approving warns about what it can't do"),
    ("contract.browser.label" in _sky, "approving says which pages it may open"),
    ("AgentRunner.openInBrowser = " in _sched and "config.activates = false" in _sched, "pages open in the browser without taking focus"),
    ("withApplicationAt: app" in _sched and "AgentBrowser.browserCopy(" in _sched, "pages go to the running copy of the browser"),
    ("asked: said" in _sched and "askedFor.removeValue(forKey: contract.name)" in _sched, "what the user told Sidekick reaches the run"),
]:
    if not ok:
        raise SystemExit("FAIL: " + label)
    _n += 1
print(f"PASS: {_n} agent run status and desktop card source checks")

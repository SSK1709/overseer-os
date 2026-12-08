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

extension URL { nonisolated static var sentientSupport: URL { FileManager.default.temporaryDirectory } }
struct KnowledgeVault { let root: URL }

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

        // MARK: Registry: approval by hash, pause, due
        let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let registry = AgentRegistry(stateFile: base.appendingPathComponent("State/state.json"))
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
        let reloaded = AgentRegistry(stateFile: base.appendingPathComponent("State/state.json"))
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
        try AgentRegistry.preserve(in: staging, from: live)
        check(read("Agents/Mine.md", in: staging) == "---\n---\nmine" && read("Agents/Reports/Mine.md", in: staging) == "old report"
              && !fm.fileExists(atPath: staging.appendingPathComponent("Agents/Sneaky.md").path)
              && read("People/A.md", in: staging) == "# Note", "staging's Agents is exactly the live one")
        let empty = base.appendingPathComponent("EmptyLive")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        try AgentRegistry.preserve(in: staging, from: empty)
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
        let runs2 = AgentRegistry(stateFile: base.appendingPathComponent("RunState/state.json"))
        try write("# Atlas\n\nThe project.\n", "Projects/Atlas.md", in: vault)
        try write("# Mira\n\nA person.\n", "People/Mira.md", in: vault)
        try write("# Zed\n\nAnother.\n", "People/Zed.md", in: vault)
        try write("---\nschedule: manual\nedits: link_notes\n---\nLink people to projects.\n", "Agents/Linker.md", in: vault)
        try write("---\nschedule: manual\n---\nJust report.\n", "Agents/Reader.md", in: vault)
        let found = AgentRegistry.contracts(root: vault)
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
        let changed = AgentRegistry.contracts(root: vault)[1]
        let before = calls.count
        _ = await AgentRunner.run(changed, context: context, registry: runs2, now: mon8, model: fake(answer("x")))
        check(calls.count == before, "an edited contract doesn't run until approved again")

        // MARK: The Starchart's agents
        let entities = AgentSkySource.entities(root: vault, registry: runs2, now: mon8)
        let byName = Dictionary(uniqueKeysWithValues: entities.map { ($0.title, $0) })
        check(entities.count == 2 && byName["Linker"]?.id.absoluteString == "overseer-agent:linker" && byName["Linker"]?.kind == .agent, "one agent body per contract")
        check(byName["Linker"]?.document == vault.appendingPathComponent("Agents/Linker.md") && byName["Linker"]?.system == "Agents", "opens its contract, joins its system")
        check(byName["Linker"]?.links == [vault.appendingPathComponent("Agents/Reports/Linker.md").standardizedFileURL], "threaded to its report")
        check(byName["Linker"]?.preview.hasPrefix("Runs when you ask · More") == true
              && byName["Reader"]?.preview.hasPrefix("Waiting for your approval") == true
              && byName["Linker"]?.recentlyChanged == true, "hover card: standing and last run")
        let sky = SkyEntitySources.entities(in: KnowledgeVault(root: vault))
        check(sky.count == 2 && sky.allSatisfy { $0.kind == .agent }, "agents are registered as a sky source")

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
                    str(APP / "Overseer/Agents/AgentContract.swift"), str(APP / "Overseer/Agents/AgentRegistry.swift"),
                    str(APP / "Overseer/Agents/AgentRunner.swift"), str(APP / "Overseer/Agents/AgentSkySource.swift"),
                    str(APP / "Views/Knowledge/Graph/SkyEntity.swift"), str(APP / "Views/Knowledge/Graph/EntitySource.swift"),
                    str(APP / "Overseer/Actions/OverseerAction.swift"), str(APP / "Overseer/Actions/KnowledgeActions.swift"),
                    str(APP / "Overseer/Actions/OverseerActionRegistry.swift"), str(APP / "Overseer/OverseerContext.swift"),
                    str(APP / "Overseer/KnowledgeEdits.swift"), str(APP / "Overseer/Palette/OverseerPalette.swift"),
                    str(APP / "Overseer/OverseerPresence.swift"),
                    str(APP / "Chronicle/Chronicle.swift"), str(APP / "Chronicle/ChronicleDatabase.swift"),
                    str(APP / "Chronicle/WikiLinks.swift"),
                    "-o", str(executable)], check=True)
    work = directory / "work"
    work.mkdir()
    subprocess.run([str(executable), str(work)], check=True, timeout=60)

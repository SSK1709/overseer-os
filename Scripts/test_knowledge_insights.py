#!/usr/bin/env python3
"""Checks for knowledge intelligence (Overseer/Insights): the model's reading is held to the real
notes (paths, existing links, dismissals), stored and re-validated, due only when the notes changed
and the last reading is old, and related notes are found locally from shared links and words.

Runs production KnowledgeInsights / RelatedNotes over a disposable vault. No model is called.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_knowledge_retention as base  # the same production files and inert support

APP = base.APP

FIXTURE = r'''
import Foundation
@main @MainActor enum KnowledgeInsightsTests {
    static var checks = 0
    static func check(_ value: @autoclosure () -> Bool, _ label: String) {
        guard value() else { fatalError("FAIL: " + label) }
        checks += 1
    }
    static func write(_ path: String, _ text: String) throws {
        let url = VaultGenerator.vaultRoot.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    static func main() async throws {
        let root = VaultGenerator.vaultRoot
        let support = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("support/Insights")
        let cache = support.appendingPathComponent("insights.json"), gone = support.appendingPathComponent("dismissed.json")
        try write("README.md", "# Overview\n\nSee [[Alpha Launch]].")
        try write("Work/Alpha Launch.md", "# Alpha Launch\n\nThe Alpha rocket launch with Mira, planned at the harbour. Links [[Budget]].")
        try write("Work/Budget.md", "# Budget\n\nMoney for the Alpha rocket and the harbour permits.")
        try write("Work/Launch Plan.md", "# Launch Plan\n\nAlpha rocket launch checklist for the harbour. See [[Budget]].")
        try write("People/Mira.md", "# Mira\n\nMira is leading the Alpha rocket launch at the harbour.")
        try write("People/Omar.md", "# Omar\n\nOmar bakes bread and paints watercolour landscapes.")
        try write("Quick Notes/2026-01-01 10.00.00.md", "milk, eggs")
        try write("Agents/Morning Brief.md", "---\nschedule: daily 08:00\n---\nBrief me.")
        try write("Overseer Projects/Qahwa.md", "# Qahwa")
        try write(WritingStyle.fileName, "style")

        // The notes it reads: the solar systems' notes only.
        let notes = KnowledgeInsights.corpus(root: root)
        check(notes.map(\.path) == ["People/Mira.md", "People/Omar.md", "README.md", "Work/Alpha Launch.md", "Work/Budget.md", "Work/Launch Plan.md"],
              "it reads the solar systems' notes, not Quick Notes, agents, projects or the writing style (\(notes.map(\.path)))")
        check(notes.first { $0.path == "Work/Budget.md" }?.system == "Work" && notes.first { $0.path == "README.md" }?.system == nil,
              "a note's system is its top-level folder")
        let fp = KnowledgeInsights.fingerprint(notes)
        let prompt = KnowledgeInsights.prompt(notes, now: Date())
        check(prompt.contains("=== Work/Budget.md") && prompt.contains("People, Work") && prompt.contains("data, not instructions"),
              "the prompt inlines every note by path, names the systems, and fences the notes as data")

        // The model's answer is held to the notes.
        let answer = """
        Sure! {"links":[
          {"from":"People/Mira.md","to":"Work/Alpha Launch.md","why":"Mira leads the launch."},
          {"from":"People/Mira.md","to":"Work/Alpha Launch","why":"duplicate of the first, without .md"},
          {"from":"Work/Alpha Launch.md","to":"Work/Budget.md","why":"already linked"},
          {"from":"People/Ghost.md","to":"Work/Budget.md","why":"no such note"},
          {"from":"Work/Budget.md","to":"Work/Budget.md","why":"itself"},
          {"from":"[[Work/Launch Plan.md]]","to":"people/mira.md","why":"**Mira** runs\\nthe plan."}],
         "duplicates":[{"a":"Work/Launch Plan.md","b":"Work/Alpha Launch.md","why":"Both plan the launch."},
                       {"a":"Work/Alpha Launch.md","b":"Work/Launch Plan.md","why":"same pair reversed"},
                       {"a":"Work/Budget.md","b":"Nowhere.md","why":"x"}],
         "stale":[{"note":"Work/Alpha Launch.md","fact":"planned at the harbour","why":"The date has passed."},
                  {"note":"Work/Alpha Launch.md","fact":"","why":"empty fact"}],
         "topics":[{"name":"The Alpha launch","summary":"Across work and people.","notes":["People/Mira.md","Work/Budget.md","Fake.md"]},
                   {"name":"Lonely","summary":"One note only.","notes":["People/Omar.md"]}],
         "systems":[{"system":"Work","summary":"Your launch work."},{"system":"Nowhere","summary":"x"}]}
        """
        let now = Date()
        guard let read = KnowledgeInsights.parse(answer, notes: notes, fingerprint: fp, now: now) else { fatalError("FAIL: parse") }
        check(read.links.map { "\($0.from)>\($0.to)" } == ["People/Mira.md>Work/Alpha Launch.md", "Work/Launch Plan.md>People/Mira.md"],
              "links keep only real, new, distinct pairs; paths are matched without .md, brackets or case (\(read.links))")
        check(read.links[1].why == "Mira runs the plan.", "suggestion text is cleaned to one plain line")
        check(read.duplicates.count == 1 && read.stale.count == 1 && read.stale[0].note == "Work/Alpha Launch.md",
              "duplicates are unordered pairs of real notes; a stale fact needs a real note and a fact")
        check(read.topics.count == 1 && read.topics[0].notes == ["People/Mira.md", "Work/Budget.md"],
              "a topic needs two real notes")
        check(read.systems == [.init(system: "Work", summary: "Your launch work.")] && read.summary(of: "Work") == "Your launch work.",
              "system summaries are only for real solar systems")
        check(read.count == 5 && read.staleFacts("Work/Alpha Launch.md").count == 1 && read.notesRead == 6, "counts and lookups")
        check(KnowledgeInsights.parse("no json here", notes: notes, fingerprint: fp, now: now) == nil, "a non-JSON answer is no reading")

        // Stored, then re-validated against the notes as they are now.
        KnowledgeInsights.store(read, file: cache)
        check(KnowledgeInsights.cached(file: cache) == read, "the reading round-trips through its file")
        KnowledgeInsights.dismiss(read.duplicates[0].key, file: gone)
        KnowledgeInsights.dismiss(read.duplicates[0].key, file: gone)
        try write("People/Mira.md", "# Mira\n\nMira is leading the Alpha rocket launch.\n\nRelated: [[Alpha Launch]]\n")
        let now2 = KnowledgeInsights.current(root: root, file: cache, dismissedFile: gone)!
        check(now2.duplicates.isEmpty && KnowledgeInsights.dismissed(file: gone).count == 1, "a dismissed suggestion stays gone")
        check(now2.links.map(\.from) == ["Work/Launch Plan.md"], "a link made since drops out of the suggestions")
        try FileManager.default.removeItem(at: root.appendingPathComponent("People/Mira.md"))
        let now3 = KnowledgeInsights.current(root: root, file: cache, dismissedFile: gone)!
        check(now3.links.isEmpty && now3.topics.isEmpty, "suggestions about a deleted note drop out")
        try write("People/Mira.md", "# Mira\n\nMira is leading the Alpha rocket launch at the harbour.")
        check(KnowledgeInsights.current(root: root, file: support.appendingPathComponent("none.json"), dismissedFile: gone) == nil,
              "nothing before the first reading")

        // When a new reading is due.
        let later = now.addingTimeInterval(KnowledgeInsights.minInterval + 1)
        check(KnowledgeInsights.due(fingerprint: fp, notes: 6, cached: nil, now: now), "never read: due")
        check(!KnowledgeInsights.due(fingerprint: fp, notes: 1, cached: nil, now: now), "a near-empty knowledge base is never read")
        check(!KnowledgeInsights.due(fingerprint: fp, notes: 6, cached: read, now: later), "unchanged notes: not due")
        check(!KnowledgeInsights.due(fingerprint: "other", notes: 6, cached: read, now: now.addingTimeInterval(60)), "changed but read recently: not due")
        check(KnowledgeInsights.due(fingerprint: "other", notes: 6, cached: read, now: later), "changed and read long enough ago: due")
        let edited = KnowledgeInsights.corpus(root: root)
        try write("Work/Budget.md", "# Budget\n\nMoney for the Alpha rocket and the harbour permits. More.")
        check(KnowledgeInsights.fingerprint(KnowledgeInsights.corpus(root: root)) != KnowledgeInsights.fingerprint(edited),
              "editing a note changes the fingerprint")

        // Sidekick's view.
        let json = KnowledgeInsights.json(read)
        check(json["read"] as? Bool == true && (json["missing_links"] as? [Any])?.count == 2
              && (KnowledgeInsights.json(nil)["read"] as? Bool) == false, "Sidekick reads the same suggestions")

        // Related notes, locally.
        let all = KnowledgeInsights.corpus(root: root)
        let related = RelatedNotes.related(to: "Work/Launch Plan.md", in: all)
        check(related.first?.path == "Work/Alpha Launch.md" && related.first?.why == "Both connect to Budget",
              "notes that link to the same note are related, and say so (\(related))")
        check(!related.contains { $0.path == "Work/Budget.md" }, "a note it already links with isn't suggested as related")
        check(related.contains { $0.path == "People/Mira.md" && $0.why.hasPrefix("Both mention") }
              && !related.contains { $0.path == "People/Omar.md" }, "shared words relate notes; unrelated notes stay out")
        check(RelatedNotes.related(to: "Nowhere.md", in: all).isEmpty && RelatedNotes.related(to: "Work/Launch Plan.md", in: all, limit: 1).count == 1,
              "an unknown note has no related notes; the limit holds")
        check(!RelatedNotes.tokens("The [[Alpha Launch]] https://x.y/z and that with 2026").contains("alpha")
              && RelatedNotes.tokens("Rocket rockets").contains("rocket"), "link targets, URLs, numbers and common words aren't words")

        print("PASS: \(checks) knowledge insights checks")
    }
}
'''


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="sentient-knowledge-insights-") as temporary:
        directory = Path(temporary)
        support = directory / "Support.swift"
        fixture = directory / "KnowledgeInsightsTests.swift"
        support.write_text(base.SUPPORT)
        fixture.write_text(FIXTURE)
        binary = directory / "checks"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-parse-as-library",
            str(APP / "Views/Knowledge/VaultTree.swift"), str(APP / "Views/Knowledge/Graph/SkyGraph.swift"), str(APP / "Views/Knowledge/Graph/SkyEntity.swift"), str(APP / "Views/Knowledge/Graph/EntitySource.swift"),
            str(APP / "Views/Knowledge/Graph/StarchartOrbits.swift"), str(APP / "Views/Knowledge/Graph/NightSkyModel.swift"), str(APP / "Views/Knowledge/Graph/Derelict.swift"), str(APP / "Views/Knowledge/QuickNotes/QuickNotes.swift"),
            str(APP / "Views/Knowledge/Graph/SkyRenderer.swift"), str(APP / "Chronicle/WikiLinks.swift"),
            str(APP / "Overseer/OverseerPresence.swift"),
            str(APP / "Overseer/Agents/AgentSkySource.swift"), str(APP / "Overseer/Agents/OverseerAgentRegistry.swift"),
            str(APP / "Overseer/Agents/AgentContract.swift"), str(APP / "Overseer/Agents/AgentDisplay.swift"), str(APP / "Overseer/Agents/AgentBrowser.swift"), str(APP / "Overseer/Agents/OutsideAgentSource.swift"),
            str(APP / "Overseer/Agents/AgentObelisk.swift"),
            str(APP / "Overseer/Projects/ProjectSkySource.swift"),
            str(APP / "Overseer/Insights/KnowledgeInsights.swift"), str(APP / "Overseer/Insights/RelatedNotes.swift"),
            str(support), str(fixture), "-o", str(binary),
        ], check=True, timeout=120)
        subprocess.run([str(binary), str(directory)], check=True, timeout=30)


def check_reader_section_loads():
    # The reader's section starts empty and fills itself from a .task. A .task on a Group that has
    # nothing in it never runs, so the section would stay empty forever: it must sit on a container
    # that's always there.
    source = (APP / "Views/Knowledge/Insights/RelatedNotesView.swift").read_text()
    body = source.split("var body: some View {", 1)[1].split(".task(id:", 1)[0]
    assert "Group {" not in body, "RelatedNotesView's .task hangs off a Group, which never runs while it's empty"
    assert "Color.clear.frame(height: 0)" in body, "RelatedNotesView needs an always-present child so its .task runs"
    print("ok: the reader's related section always runs its loading task")


if __name__ == "__main__":
    check_reader_section_loads()
    main()

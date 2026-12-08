#!/usr/bin/env python3
"""Checks for session memory (Overseer/Sessions): stints and returns, the notes and apps recorded,
the Welcome back briefing (where you left off, what happened while you were away), pruning, storage
and Sidekick's JSON; and that the live wiring keeps its privacy promises (apps off by default, no
dark-wake returns, password managers never recorded, erased by Factory Reset).

Runs production SessionMemory in Swift 6. No app, no model.
"""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Sentient OS macOS"

SUPPORT = r'''
import Foundation
extension URL { nonisolated static var sentientSupport: URL { URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("support") } }
'''

FIXTURE = r'''
import Foundation
@main enum SessionMemoryTests {
    nonisolated(unsafe) static var checks = 0
    static func check(_ value: @autoclosure () -> Bool, _ label: String) {
        guard value() else { fatalError("FAIL: " + label) }
        checks += 1
    }
    static func main() {
        typealias M = SessionMemory
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
        var log = M.Log()

        // Stints and returns
        check(M.present(at: at(0), in: &log) == nil && log.stints.count == 1, "the first presence starts a stint, no return")
        check(M.present(at: at(4), in: &log) == nil && log.stints.count == 1 && log.stints[0].end == at(4), "a short gap extends the stint")
        check(M.present(at: at(3), in: &log) == nil && log.stints[0].end == at(4), "an older input changes nothing")
        check(M.present(at: at(20), in: &log) == nil && log.stints.count == 2 && log.lastReturn == nil, "a 16-minute gap is a new stint but not a return")
        M.noteOpened("Work/Plan.md", at: at(21), in: &log)
        M.noteOpened("Work/Plan.md", at: at(21.5), in: &log)
        check(log.notes.count == 1, "the same note opened twice within a minute is one visit")
        M.noteOpened("People/Mira.md", at: at(25), in: &log)
        M.noteOpened("Gone.md", at: at(26), in: &log)
        M.appInFront(("com.apple.TextEdit", "TextEdit", "Draft.txt", "/tmp/Draft.txt"), at: at(21), in: &log)
        M.appInFront(("com.apple.TextEdit", "TextEdit", "Draft.txt", "/tmp/Draft.txt"), at: at(21.5), in: &log)
        check(log.apps.count == 1 && log.apps[0].end == at(21.5), "the same app, window and document extends one visit")
        M.appInFront(("com.apple.Safari", "Safari", "Docs", nil), at: at(21.8), in: &log)
        check(log.apps.count == 2 && log.apps[0].end == at(21.8), "switching apps closes the visit before at the switch")
        M.appInFront(("com.apple.Safari", "Safari", "Docs", nil), at: at(25), in: &log)   // the minute heartbeat
        M.appInFront(("com.apple.Safari", "Safari", "Docs", nil), at: at(30), in: &log)
        _ = M.present(at: at(30), in: &log)
        M.appInFront(("com.apple.Safari", "Safari", "Mail", nil), at: at(200), in: &log)
        check(log.apps[1].end == at(30) && log.apps.count == 3, "a visit left when you went away keeps its end")
        log.apps.removeLast()
        let back = M.present(at: at(150), in: &log)
        check(back == M.Return(from: at(30), to: at(150)) && log.lastReturn == back && !log.dismissed, "two hours away is a return")
        check(back?.away == 7200 && M.duration(7200) == "2 h" && M.duration(600) == "10 min" && M.duration(3 * 86400) == "3 days", "durations read plainly")

        // The briefing
        var inputs = M.Inputs()
        inputs.changes = [
            .init(at: at(10), path: "Old.md", kind: "edited", by: "ai"),            // before leaving: not news
            .init(at: at(60), path: "Work/Plan.md", kind: "edited", by: "ai"),
            .init(at: at(61), path: "Work/Plan.md", kind: "linkAdded", by: "ai"),
            .init(at: at(62), path: "Work/Budget.md", kind: "created", by: "ai"),
            .init(at: at(90), path: "People/Mira.md", kind: "edited", by: "agent"),
            .init(at: at(95), path: "Elsewhere.md", kind: "edited", by: nil),
            .init(at: at(89), path: "People/Mira.md", kind: "edited", by: "outside"),   // the snapshot before Sidekick's change
        ]
        inputs.reviewsWaiting = 2
        inputs.agents = [.init(name: "Morning Brief", at: at(100), outcome: "done", summary: "Three things today."),
                         .init(name: "Old Agent", at: at(5), outcome: "done", summary: nil)]
        inputs.agentsWaiting = ["Zeta", "Inbox Sweep"]
        inputs.insightsWritten = at(120)
        inputs.insightsCount = 7
        inputs.noteExists = { $0 != "Gone.md" }
        let b = M.briefing(back!, log: log, inputs: inputs, now: at(151))
        check(b.notes == ["People/Mira.md", "Work/Plan.md"], "left-off notes: newest first, once each, only ones that still exist")
        check(b.apps.map(\.name) == ["Safari"], "apps used under a minute are left out")
        check(abs((b.apps.first?.seconds ?? 0) - 492) < 0.01 && b.apps.first?.titles == ["Docs"], "time in an app counts from the stint you left")
        check(b.changes.map(\.by) == ["ai", "agent", "outside"], "changes grouped by who, the knowledge update first")
        check(b.changes[0].notes == ["Work/Plan.md", "Work/Budget.md"], "each note once per group")
        check(b.changes[0].label == "The knowledge update changed 2 notes" && b.changes[1].label == "Sidekick changed 1 note"
              && b.changes[2].label == "1 note changed outside Sentient", "group labels")
        check(!b.changes[2].notes.contains("People/Mira.md"), "a note a named change touched isn't also counted as outside")
        check(b.agents.map(\.name) == ["Morning Brief"], "only agent runs while you were away")
        check(b.agentsWaiting == ["Inbox Sweep", "Zeta"] && b.reviewsWaiting == 2 && b.newInsights == 7, "waiting agents, reviews, insights")
        check(b.count == 3 + 1 + 1 + 1 + 1 && !b.isEmpty, "the capsule's count")
        inputs.insightsWritten = at(20)
        check(M.briefing(back!, log: log, inputs: inputs, now: at(151)).newInsights == 0, "insights read before you left aren't new")
        let quiet = M.briefing(M.Return(from: at(500), to: at(600)), log: M.Log(), inputs: M.Inputs(), now: at(601))
        check(quiet.isEmpty, "nothing to say: an empty briefing")

        // The left-off window stops at the start of the stint you left
        var two = M.Log()
        _ = M.present(at: at(0), in: &two)
        M.noteOpened("Earlier.md", at: at(1), in: &two)
        _ = M.present(at: at(100), in: &two)
        M.noteOpened("Later.md", at: at(101), in: &two)
        _ = M.present(at: at(102), in: &two)
        let r2 = M.present(at: at(400), in: &two)!
        check(M.briefing(r2, log: two, inputs: M.Inputs(), now: at(401)).notes == ["Later.md"], "notes from an earlier stint aren't where you left off")

        // Ignored apps
        check(M.ignored("com.overseeros.app") && M.ignored("com.1password.1password") && M.ignored("com.apple.keychainaccess")
              && M.ignored("com.bitwarden.desktop") && !M.ignored("com.apple.Safari"), "Sentient, the lock screen and password managers are never recorded")

        // Pruning
        var old = log
        old.notes.append(.init(path: "Ancient.md", at: at(-30 * 24 * 60)))
        old.notes.sort { $0.at < $1.at }
        M.prune(&old, now: at(200))
        check(!old.notes.contains { $0.path == "Ancient.md" } && old.notes.count == 3, "older than 14 days is dropped")
        M.prune(&old, now: at(150 + 15 * 24 * 60))
        check(old.lastReturn == nil && old.stints.isEmpty, "a return older than 14 days goes too")
        var many = M.Log()
        for i in 0..<(M.maxNotes + 50) { many.notes.append(.init(path: "N\(i).md", at: at(Double(i)))) }
        M.prune(&many, now: at(Double(M.maxNotes + 50)))
        check(many.notes.count == M.maxNotes && many.notes.last?.path == "N\(M.maxNotes + 49).md", "lists keep their newest within the cap")

        // Storage
        let file = URL.sentientSupport.appendingPathComponent("Sessions/sessions.json")
        log.dismissed = true
        M.save(log, file: file)
        check(M.load(file: file) == log, "the record round-trips through its file")
        check(M.file.path.hasPrefix(URL.sentientSupport.path) && M.file.path.hasSuffix("Sessions/sessions.json"), "it lives in Application Support")
        try? "junk".write(to: file, atomically: true, encoding: .utf8)
        check(M.load(file: file) == M.Log(), "an unreadable file starts fresh")
        M.erase(folder: file.deletingLastPathComponent())
        check(!FileManager.default.fileExists(atPath: file.path), "erase removes it")
        var again = M.Log()
        _ = M.present(at: at(0), in: &again)
        again.lastReturn = M.Return(from: at(-60), to: at(0)); again.dismissed = true
        _ = M.present(at: at(100), in: &again)
        check(!again.dismissed && again.lastReturn?.to == at(100), "a new return brings the briefing back")

        // Sidekick's JSON
        let json = M.json(b, log: log, remembersApps: false, now: at(151))
        let last = json["last_return"] as? [String: Any]
        let leftOff = last?["left_off"] as? [String: Any], away = last?["while_away"] as? [String: Any]
        check(json["remembers_apps_and_documents"] as? Bool == false && last?["away"] as? String == "2 h", "the JSON says how long and what's remembered")
        check((leftOff?["notes"] as? [String]) == b.notes && (away?["ai_changes_awaiting_review"] as? Int) == 2
              && (away?["agents_waiting_for_approval"] as? [String]) == ["Inbox Sweep", "Zeta"], "the JSON carries the briefing")
        check(M.json(nil, log: M.Log(), remembersApps: true, now: at(0))["last_return"] is NSNull, "no return yet: null")
        check(JSONSerialization.isValidJSONObject(json), "the JSON is valid")

        print("PASS: \(checks) session memory checks")
    }
}
'''


def source_checks() -> int:
    read = lambda p: (APP / p).read_text()
    recorder = read("Overseer/Sessions/SessionRecorder.swift")
    checks = [
        ("UserDefaults.standard.bool(forKey: appsKey)" in recorder, "remembering apps is off unless turned on"),
        ("if Self.remembersApps { SessionMemory.appInFront" in recorder, "apps are recorded only with the setting on"),
        ("CGSSessionScreenIsLocked" in recorder and "CGDisplayIsAsleep" in recorder,
         "a locked screen or sleeping display (a dark wake) is never presence"),
        ("SessionMemory.ignored(id)" in recorder, "ignored apps are filtered before recording"),
        ("AXIsProcessTrusted()" in recorder and "AXUIElementSetMessagingTimeout" in recorder,
         "window titles only with Accessibility, never hanging on a stuck app"),
        ("SessionRecorder.eraseForReset()" in read("Ingestion/FactoryReset.swift"), "Factory Reset erases it"),
        ("SessionRecorder.shared.start()" in read("App/AppState.swift"), "it starts with Home"),
        ("SessionRecorder.shared.noteOpened(note)" in read("Views/Knowledge/KnowledgeView.swift"), "the reader records the open note"),
        ("WelcomeBackCapsule()" in read("Views/HomeView.swift"), "Home shows the capsule"),
        ("SessionRecorder.appsKey" in read("Views/Settings/ProactivePane.swift")
         and "SessionRecorder.shared.forget()" in read("Views/Settings/ProactivePane.swift"), "Settings has the switch and Forget"),
        ("SessionActions.all" in read("Overseer/Actions/OverseerActionRegistry.swift")
         and "overseer_since_you_left" in read("Overseer/Actions/OverseerActionRegistry.swift"), "Sidekick has the action"),
        (all("session" not in re.sub(r"\\\(.*?\)\)?", "", line).lower() for line in re.findall(r'Log\("(.*?)"\)', recorder)),
         "log lines avoid words the scrubber redacts"),
    ]
    for ok, label in checks:
        assert ok, "FAIL: " + label
    return len(checks)


def main() -> None:
    count = source_checks()
    with tempfile.TemporaryDirectory(prefix="sentient-session-memory-") as temporary:
        directory = Path(temporary)
        (directory / "Support.swift").write_text(SUPPORT)
        (directory / "Tests.swift").write_text(FIXTURE)
        binary = directory / "checks"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-parse-as-library",
                        str(APP / "Overseer/Sessions/SessionMemory.swift"),
                        str(directory / "Support.swift"), str(directory / "Tests.swift"), "-o", str(binary)],
                       check=True, timeout=180)
        subprocess.run([str(binary), str(directory)], check=True, timeout=30)
    print(f"PASS: {count} session memory source checks")


if __name__ == "__main__":
    main()

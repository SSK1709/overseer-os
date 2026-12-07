#!/usr/bin/env python3
"""Compile and execute the production Chronicle (knowledge history) against a fixture vault.

All filesystem activity is in an owned temporary directory. No model, account, network, real
knowledge base, preferences or Keychain is used.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "Sentient OS macOS"

FIXTURE = r'''
import Foundation

@main struct Tests {
    nonisolated(unsafe) static var checks = 0
    static let fm = FileManager.default
    static func check(_ result: Bool, _ message: String) {
        precondition(result, message); checks += 1
    }
    static func write(_ text: String, _ path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let vault = base.appendingPathComponent("Vault", isDirectory: true)
        let store = base.appendingPathComponent("Chronicle", isDirectory: true)
        let chronicle = Chronicle(directory: store)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Reads never create history; a missing vault records nothing.
        check(chronicle.versions(of: "a.md").isEmpty && chronicle.earliestSnapshot() == nil, "empty reads")
        check(!fm.fileExists(atPath: store.path), "a read created the history folder")
        check(chronicle.snapshot(root: vault, reason: .outside, now: t0) == nil, "missing vault recorded")

        // Baseline: hidden files ignored, no events for the first snapshot.
        try write("# A\n\nSee [[B]].\n", "a.md", in: vault)
        try write("# B\n", "Projects/b.md", in: vault)
        try write("secret", ".hidden/x.md", in: vault)
        try write("not markdown", "notes.txt", in: vault)
        let first = chronicle.snapshot(root: vault, reason: .ai, now: t0)
        check(first != nil, "baseline not recorded")
        check(chronicle.events(since: .distantPast).isEmpty, "baseline produced events")
        check(chronicle.earliestSnapshot() == t0, "earliest snapshot time")
        check(chronicle.versions(of: ".hidden/x.md").isEmpty, "hidden file recorded")

        // Unchanged vault: same snapshot returned, nothing new.
        check(chronicle.snapshot(root: vault, reason: .outside, now: t0.addingTimeInterval(60)) == first, "duplicate snapshot")

        // Edit with link changes, a creation and a deletion.
        try write("# A\n\nSee [[C|the c note]] and [[D#part]].\n", "a.md", in: vault)
        try write("# C\n", "c.md", in: vault)
        try fm.removeItem(at: vault.appendingPathComponent("Projects/b.md"))
        let second = chronicle.snapshot(root: vault, reason: .editor, now: t0.addingTimeInterval(120))
        check(second != nil && second != first, "edit not recorded")
        let events = chronicle.events(since: t0.addingTimeInterval(100))
        func has(_ kind: Chronicle.Event.Kind, _ path: String, _ detail: String? = nil) -> Bool {
            events.contains { $0.kind == kind && $0.path == path && $0.detail == detail }
        }
        check(has(.edited, "a.md"), "edit event")
        check(has(.created, "c.md"), "create event")
        check(has(.deleted, "Projects/b.md"), "delete event")
        check(has(.linkAdded, "a.md", "c") && has(.linkAdded, "a.md", "d"), "link added events")
        check(has(.linkRemoved, "a.md", "b"), "link removed event")
        check(chronicle.events(since: t0.addingTimeInterval(200)).isEmpty, "events since filter")

        // Versions: newest first, each with its content.
        let versions = chronicle.versions(of: "a.md")
        check(versions.count == 2, "a.md should have 2 versions, has \(versions.count)")
        check(versions[0].reason == .editor && versions[1].reason == .ai, "version order/reasons")
        check(chronicle.content(hash: versions[1].hash) == "# A\n\nSee [[B]].\n", "old content")
        check(chronicle.content(hash: "../../etc/passwd") == nil, "unsafe hash accepted")

        // Restore: the replaced text stays recoverable.
        try write("# A\n\nTyped in another editor.\n", "a.md", in: vault)
        try chronicle.restore(path: "a.md", content: chronicle.content(hash: versions[1].hash)!, root: vault,
                              now: t0.addingTimeInterval(300))
        let restored = chronicle.versions(of: "a.md")
        check(try String(contentsOf: vault.appendingPathComponent("a.md"), encoding: .utf8) == "# A\n\nSee [[B]].\n", "restore wrote")
        check(restored.count == 4 && restored[0].reason == .restore && restored[1].reason == .outside, "restore history \(restored.map(\.reason))")
        check(chronicle.content(hash: restored[1].hash) == "# A\n\nTyped in another editor.\n", "outside edit lost on restore")

        // Retention: a year later only the newest snapshot (and its content) survives.
        let objects = store.appendingPathComponent("objects")
        func objectCount() -> Int {
            ((try? fm.subpathsOfDirectory(atPath: objects.path)) ?? []).filter { $0.contains("/") }.count
        }
        let before = objectCount()
        chronicle.pruneIfDue(now: t0.addingTimeInterval(400 * 86_400), force: true)
        let kept = chronicle.versions(of: "a.md")
        check(kept.count == 1 && kept[0].reason == .restore, "prune kept \(kept.count) versions of a.md")
        check(chronicle.versions(of: "c.md").count == 1, "prune dropped the newest snapshot")
        check(objectCount() < before && objectCount() == 2, "unreferenced content not collected (\(before) → \(objectCount()))")

        // Wipe removes everything; the store can start again afterwards.
        chronicle.wipe()
        check(!fm.fileExists(atPath: store.path), "wipe left files")
        check(chronicle.snapshot(root: vault, reason: .outside) != nil, "store unusable after wipe")

        // Review: AI changes wait for Keep or Revert; user changes never do.
        let r0 = Date()
        let review = Chronicle(directory: base.appendingPathComponent("Review", isDirectory: true),
                               discard: { try FileManager.default.removeItem(at: $0) })   // never the real Trash
        let rv = base.appendingPathComponent("ReviewVault", isDirectory: true)
        try write("# Plan\n\nv1\n", "plan.md", in: rv)
        try write("# Old\n", "old.md", in: rv)
        try write("# Mine\n", "mine.md", in: rv)
        review.snapshot(root: rv, reason: .outside, now: r0)
        check(review.pendingReviews(now: r0).isEmpty, "baseline queued")
        // A nightly swap: outside snapshot (with a user edit), then the AI's changes.
        try write("# Mine\n\nuser edit\n", "mine.md", in: rv)
        review.snapshot(root: rv, reason: .outside, now: r0.addingTimeInterval(10))
        check(review.pendingReviews(now: r0).isEmpty, "user edit queued")
        try write("# Plan\n\nv2 by AI\n", "plan.md", in: rv)
        try write("# New\n", "Topics/new.md", in: rv)
        try fm.removeItem(at: rv.appendingPathComponent("old.md"))
        review.snapshot(root: rv, reason: .ai, now: r0.addingTimeInterval(20))
        var pending = review.pendingReviews(now: r0.addingTimeInterval(30))
        check(Set(pending.map(\.path)) == ["plan.md", "Topics/new.md", "old.md"], "pending \(pending.map(\.path))")
        func item(_ path: String) -> Chronicle.ReviewItem { pending.first { $0.path == path }! }
        check(item("plan.md").kind == .edited && item("Topics/new.md").kind == .created && item("old.md").kind == .deleted, "kinds")
        check(review.content(hash: item("plan.md").beforeHash!) == "# Plan\n\nv1\n", "before text")
        // Revert an edit: the pre-update text is back, and the AI's text stays in History.
        check(try review.revert(item("plan.md"), root: rv, now: r0.addingTimeInterval(40)) == .reverted, "revert edit")
        check(try String(contentsOf: rv.appendingPathComponent("plan.md"), encoding: .utf8) == "# Plan\n\nv1\n", "reverted text")
        check(review.versions(of: "plan.md")[0].reason == .restore && review.versions(of: "plan.md").contains { $0.reason == .ai }, "revert history")
        // Revert a deletion brings it back; revert a creation moves it to the Trash.
        check(try review.revert(item("old.md"), root: rv) == .reverted, "revert delete")
        check(try String(contentsOf: rv.appendingPathComponent("old.md"), encoding: .utf8) == "# Old\n", "brought back")
        check(try review.revert(item("Topics/new.md"), root: rv) == .reverted, "revert create")
        check(!fm.fileExists(atPath: rv.appendingPathComponent("Topics/new.md").path), "created note not trashed")
        check(review.pendingReviews(now: r0.addingTimeInterval(50)).isEmpty, "decided items still pending")
        // A second update; the note is edited afterwards, so Revert refuses and Keep clears it.
        try write("# Plan\n\nv3 by AI\n", "plan.md", in: rv)
        review.snapshot(root: rv, reason: .ai, now: r0.addingTimeInterval(60))
        try write("# Plan\n\nv3 by AI\nand my note\n", "plan.md", in: rv)
        pending = review.pendingReviews(now: r0.addingTimeInterval(70))
        check(pending.count == 1 && pending[0].earlierUpdates == 0, "second update \(pending)")
        check(try review.revert(pending[0], root: rv) == .changedSince, "revert over user edit")
        check((try String(contentsOf: rv.appendingPathComponent("plan.md"), encoding: .utf8)).hasSuffix("and my note\n"), "user edit lost")
        review.accept(pending[0])
        check(review.pendingReviews(now: r0.addingTimeInterval(80)).isEmpty, "accept")
        // Two unreviewed updates fold into one item; changes older than the window drop out.
        try write("# Plan\n\nv4\n", "plan.md", in: rv); review.snapshot(root: rv, reason: .ai, now: r0.addingTimeInterval(90))
        try write("# Plan\n\nv5\n", "plan.md", in: rv); review.snapshot(root: rv, reason: .ai, now: r0.addingTimeInterval(100))
        pending = review.pendingReviews(now: r0.addingTimeInterval(110))
        check(pending.count == 1 && pending[0].earlierUpdates == 1 && review.content(hash: pending[0].beforeHash!) == "# Plan\n\nv4\n", "folded")
        check(review.pendingReviews(now: r0.addingTimeInterval(Chronicle.reviewWindow + 200)).isEmpty, "window")

        // Paths, links, diff.
        check(Chronicle.relativePath(of: vault.appendingPathComponent("x/y.md"), root: vault) == "x/y.md", "relative path")
        check(Chronicle.relativePath(of: URL(fileURLWithPath: "/elsewhere/y.md"), root: vault) == nil, "outside path")
        check(WikiLinks.targets(in: "[[A|x]] [[B#h]] [[ ]] [[C]]") == ["A", "B", "C"], "wikilink targets")
        let diff = LineDiff.lines(from: "1\n2\n3\n4\n5\n6\n7\n8\n9\n10", to: "1\n2\n3\n4\n5\nsix\n7\n8\n9\n10", context: 1)
        check(diff == [.skipped(4), .same("5"), .removed("6"), .added("six"), .same("7"), .skipped(3)], "diff \(diff)")
        check(LineDiff.counts(diff) == (1, 1), "diff counts")
        check(LineDiff.lines(from: "same", to: "same") == [.skipped(1)], "unchanged diff")

        print("Chronicle: \(checks) checks passed")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="sentient-chronicle-") as directory:
    directory = Path(directory)
    source = directory / "ChronicleTests.swift"
    source.write_text(FIXTURE)
    executable = directory / "tests"
    subprocess.run(["swiftc", "-parse-as-library", "-swift-version", "6", "-default-isolation", "MainActor", str(source),
                    str(APP / "Chronicle/Chronicle.swift"), str(APP / "Chronicle/ChronicleDatabase.swift"),
                    str(APP / "Chronicle/WikiLinks.swift"), str(APP / "Chronicle/LineDiff.swift"),
                    "-o", str(executable)], check=True)
    work = directory / "work"
    work.mkdir()
    subprocess.run([str(executable), str(work)], check=True, timeout=60)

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

#!/usr/bin/env python3
"""Checks for Workspaces (Overseer/Workspaces): what saving keeps (real windows only, never Sentient
or password managers), names, pairing saved windows with open ones, fitting frames onto the screens
there are now, which documents to open and which apps to hide, the restore report, storage and
Sidekick's JSON; and that the live wiring keeps its promises (Accessibility with a timeout, nothing
quit or closed, launched in the background, erased by Factory Reset, hooked into Home, the Starchart
and the palette).

Runs production Workspaces (and SessionMemory, for its ignored apps) in Swift 6. No app, no model.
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
import CoreGraphics
@main enum WorkspacesTests {
    nonisolated(unsafe) static var checks = 0
    static func check(_ value: @autoclosure () -> Bool, _ label: String) {
        guard value() else { fatalError("FAIL: " + label) }
        checks += 1
    }
    static func main() {
        typealias W = Workspaces
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        func win(_ title: String?, _ doc: String? = nil, _ frame: CGRect = CGRect(x: 0, y: 30, width: 800, height: 600),
                 standard: Bool = true, minimized: Bool = false) -> W.LiveWindow {
            W.LiveWindow(title: title, document: doc, frame: frame, minimized: minimized, standard: standard)
        }

        // Capture: real windows only, never Sentient, the lock screen or password managers.
        let live: [W.LiveApp] = [
            .init(bundleID: "com.apple.dt.Xcode", name: "Xcode", windows: [win("App.swift", "/p/App.swift"), win("Find", nil, r(0, 0, 300, 40), standard: false)]),
            .init(bundleID: "com.overseeros.app", name: "Sentient OS", windows: [win("Knowledge")]),
            .init(bundleID: "com.1password.1password", name: "1Password", windows: [win("Vault")]),
            .init(bundleID: "com.apple.Music", name: "Music", windows: []),
            .init(bundleID: "com.tiny.app", name: "Tiny", windows: [win("Palette", nil, r(0, 0, 100, 60))]),
            .init(bundleID: "com.apple.Safari", name: "  Safari ", hidden: true, windows: (0..<20).map { win("Tab \($0)") }),
            .init(bundleID: "com.apple.dt.Xcode", name: "Xcode again", windows: [win("Other")]),
            .init(bundleID: "com.apple.Notes", name: "Notes", windows: [win(" ", nil, r(10, 40, 500, 400), minimized: true)]),
        ]
        let w = W.capture(name: "Thesis", project: "Qahwa", apps: live, front: "com.1password.1password",
                          notes: ["A.md", "B.md", "A.md"], now: t0)
        check(w.apps.map(\.bundleID) == ["com.apple.dt.Xcode", "com.apple.Safari", "com.apple.Notes"],
              "only apps with a real window; Sentient, password managers, windowless and tiny-windowed apps left out; each app once")
        check(w.apps[0].windows.count == 1 && w.apps[0].windows[0].document == "/p/App.swift", "panels and palettes aren't windows")
        check(w.apps[1].windows.count == W.maxWindowsPerApp && w.apps[1].hidden && w.apps[1].name == "Safari", "windows capped per app; hidden kept; names tidied")
        check(w.apps[2].windows[0].title == nil && w.apps[2].windows[0].minimized, "a blank title is no title; minimized is remembered")
        check(w.front == nil, "the front app is kept only if it's in the workspace")
        check(w.notes == ["A.md", "B.md"] && w.created == t0 && w.updated == t0 && w.restored == nil, "notes once each; dates")
        check(w.windowCount == 14 && w.detail == "3 apps · 14 windows · 2 notes", "the detail line (\(w.detail))")
        let one = W.capture(name: "x", project: nil, apps: [live[0]], front: "com.apple.dt.Xcode", notes: [], now: t0)
        check(one.detail == "1 app · 1 window" && one.front == "com.apple.dt.Xcode", "singular detail; a captured front app is kept")
        check(W.capture(name: "x", project: nil, apps: [], front: nil, notes: (0..<50).map { "\($0).md" }, now: t0).notes.count == W.maxNotes, "notes capped")
        let many = (0..<50).map { W.LiveApp(bundleID: "app.\($0)", name: "\($0)", windows: [win("w")]) }
        check(W.capture(name: "x", project: nil, apps: many, front: nil, notes: [], now: t0).apps.count == W.maxApps, "apps capped")
        var used = w; used.restored = t0.addingTimeInterval(50)
        let again = W.recapture(used, apps: [live[0]], front: nil, notes: [], now: t0.addingTimeInterval(100))
        check(again.id == w.id && again.name == "Thesis" && again.project == "Qahwa" && again.created == t0
              && again.restored == used.restored && again.updated == t0.addingTimeInterval(100) && again.apps.count == 1,
              "updating keeps the name, project and history and refills the rest")
        check(w.apps[0].documents == ["/p/App.swift"], "an app's documents")

        // Names
        check(W.tidy("  Deep\nwork  ") == "Deep work" && W.tidy("   ") == nil && W.tidy(String(repeating: "x", count: 99))?.count == W.maxName, "names tidied")
        let list = [w, W.capture(name: "Thesis 2", project: nil, apps: [], front: nil, notes: [], now: t0)]
        check(W.named("THESIS", in: list)?.id == w.id && W.named("nope", in: list) == nil, "found by name, any case")
        check(W.unique("thesis", in: list) == "thesis 3" && W.unique("Research", in: list) == "Research", "names stay unique")
        var older = W.capture(name: "Old", project: "qahwa", apps: [], front: nil, notes: [], now: t0.addingTimeInterval(-500))
        older.restored = t0.addingTimeInterval(10)
        check(W.forProject("QAHWA", in: list + [older]).map(\.name) == ["Old", "Thesis"], "a project's workspaces, most recently used first")

        // Pairing saved windows with open ones
        let saved = [W.Window(title: "Draft — Edited", document: nil, frame: .init(r(0, 0, 500, 500))),
                     W.Window(title: "Notes", document: "/d/notes.txt", frame: .init(r(0, 0, 500, 500))),
                     W.Window(title: "Inbox", document: nil, frame: .init(r(0, 0, 500, 500))),
                     W.Window(title: "Gone", document: nil, frame: .init(r(0, 0, 500, 500)))]
        let open = [win("Inbox"), win("Renamed", "/d/notes.txt"), win("Sheet", standard: false), win("Draft"), win("Something else")]
        let pairs = W.match(saved: saved, live: open).map { "\($0.saved)-\($0.live)" }
        check(pairs == ["0-3", "1-1", "2-0", "3-4"], "document, then title, then a title within the other, then what's left; never a sheet (\(pairs))")
        check(W.match(saved: saved, live: []).isEmpty && W.match(saved: [], live: open).isEmpty, "nothing to pair")
        check(W.match(saved: [saved[2], saved[2]], live: [win("Inbox")]).count == 1, "each open window used once")

        // Fitting frames onto today's screens
        let screens = [r(0, 25, 1440, 875), r(1440, 0, 1920, 1080)]
        check(W.fit(r(100, 100, 800, 600), screens: screens) == r(100, 100, 800, 600), "a visible window stays put")
        check(W.fit(r(1300, 100, 300, 300), screens: screens) == r(1300, 100, 300, 300), "half on one screen, half on another: stays")
        check(W.fit(r(3200, 100, 800, 600), screens: screens) == r(2560, 100, 800, 600), "mostly off the right edge: slid back onto that screen")
        check(W.fit(r(5000, 2000, 800, 600), screens: screens) == r(640, 300, 800, 600), "on a screen that's gone: onto the first screen")
        check(W.fit(r(5000, 0, 3000, 2000), screens: screens) == r(0, 25, 1440, 875), "too big for it: shrunk to fit")
        check(W.fit(r(1, 2, 3, 4), screens: []) == r(1, 2, 3, 4), "no screens known: unchanged")
        check(W.near(r(0, 0, 100, 100), r(3, -2, 104, 97)) && !W.near(r(0, 0, 100, 100), r(6, 0, 100, 100)), "near means within 4 points")

        // What to open and what to hide
        let xcode = w.apps[0]
        var two = xcode; two.windows.append(.init(title: "B", document: "/p/B.swift", frame: .init(r(0, 0, 500, 500))))
        two.windows.append(.init(title: "C", document: "/p/Gone.swift", frame: .init(r(0, 0, 500, 500))))
        check(W.documentsToOpen(two, open: [win("App.swift", "/p/App.swift")]) { $0 != "/p/Gone.swift" } == ["/p/B.swift"],
              "documents not already open that still exist")
        check(W.toHide(w, running: ["com.apple.Safari", "com.apple.mail", "com.overseeros.app", "com.apple.finder", "com.apple.mail", "com.spotify.client"])
              == ["com.apple.mail", "com.spotify.client"], "others hidden, never Sentient or the Finder, once each")

        // The report
        var rep = W.Report(name: "Thesis"); rep.windows = 5; rep.placed = 5
        check(rep.summary == "Restored “Thesis”. All 5 windows are back where they were.", rep.summary)
        rep.placed = 3; rep.unplaced = ["Xcode", "Figma", "Mail"]; rep.launched = ["Mail"]; rep.missingApps = ["Sketch"]
        rep.missingDocuments = 1; rep.notes = 2; rep.hidden = 4
        check(rep.summary == "Restored “Thesis”. 3 of 5 windows are back where they were. Couldn't place windows for Xcode, Figma and Mail. Opened Mail. Not installed any more: Sketch. 1 document no longer exists. 2 notes open in Knowledge. Hid 4 other apps.", rep.summary)
        var noAX = W.Report(name: "R"); noAX.windows = 2; noAX.accessibility = false; noAX.unplaced = ["X"]; noAX.missingDocuments = 2
        check(noAX.summary.contains("allow Accessibility") && !noAX.summary.contains("Couldn't place") && noAX.summary.contains("2 documents no longer exist."), noAX.summary)
        check(W.Report(name: "Notes only").summary == "Restored “Notes only”.", "a workspace of notes")

        // Storage
        let file = URL.sentientSupport.appendingPathComponent("Workspaces/workspaces.json")
        check(W.file == file, "it lives in Application Support/…/Workspaces, outside the vault")
        check(W.load().isEmpty, "nothing saved yet")
        W.save(list)
        check(W.load() == list, "saved and loaded")
        W.save((0..<60).map { W.capture(name: "\($0)", project: nil, apps: [], front: nil, notes: [], now: t0) })
        check(W.load().count == W.maxWorkspaces, "capped")
        try? Data("not json".utf8).write(to: file)
        check(W.load().isEmpty, "a damaged file reads as none")
        W.erase()
        check(!FileManager.default.fileExists(atPath: file.path), "erased")

        // For Sidekick
        let json = W.json([w], accessibility: false)
        let entry = (json["workspaces"] as? [[String: Any]])?.first
        check(json["accessibility_allowed"] as? Bool == false && entry?["name"] as? String == "Thesis" && entry?["project"] as? String == "Qahwa"
              && entry?["notes"] as? [String] == ["A.md", "B.md"] && entry?["last_restored"] == nil
              && ((entry?["apps"] as? [[String: Any]])?.first?["documents"] as? [String]) == ["App.swift"], "Sidekick's list: file names, not paths")
        check(JSONSerialization.isValidJSONObject(json), "valid JSON")
        print("PASS: \(checks) workspaces checks")
    }
}
'''


def source_checks() -> int:
    manager = (APP / "Overseer/Workspaces/WorkspaceManager.swift").read_text()
    checks = 0

    def check(ok: bool, label: str) -> None:
        nonlocal checks
        if not ok:
            raise SystemExit("FAIL: " + label)
        checks += 1

    check("AXUIElementSetMessagingTimeout(app, 0.25)" in manager and "AXUIElementSetMessagingTimeout(w, 0.25)" in manager,
          "every Accessibility read has a timeout, so a stuck app can't hang Sentient")
    check(not re.search(r"\.(terminate|forceTerminate)\(|kAXCloseButton|performClose", manager), "restoring quits and closes nothing")
    check("configuration.activates = false" in manager, "apps open in the background; the front app comes forward last")
    check("SessionMemory.ignored(id)" in manager and "processIdentifier != getpid()" in manager, "never Sentient or password managers")
    check("guard AXIsProcessTrusted() else { return [] }" in manager, "no Accessibility, no window reads")
    check("URL.sentientSupport" in (APP / "Overseer/Workspaces/Workspaces.swift").read_text(), "stored outside the vault")
    check("WorkspaceManager.eraseForReset()" in (APP / "Ingestion/FactoryReset.swift").read_text(), "Factory Reset erases workspaces")
    check("WorkspacesCapsule()" in (APP / "Views/HomeView.swift").read_text(), "Home shows the capsule")
    sky = (APP / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
    check("kind == .project { addWorkspaceCommands" in sky, "a project in the Starchart offers its workspaces")
    coordinator = (APP / "Notch Magic/CommandCoordinator.swift").read_text()
    check("case .workspace(let id): Task { await WorkspaceManager.shared.restore(id) }" in coordinator
          and "workspaces: paletteWorkspaces" in coordinator, "the palette restores workspaces")
    check("WorkspaceActions.all" in (APP / "Overseer/Actions/OverseerActionRegistry.swift").read_text(), "Sidekick has the actions")
    return checks


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="sentient-workspaces-") as d:
        d = Path(d)
        (d / "Support.swift").write_text(SUPPORT)
        (d / "Tests.swift").write_text(FIXTURE)
        exe = d / "tests"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-parse-as-library",
                        str(d / "Support.swift"), str(d / "Tests.swift"),
                        str(APP / "Overseer/Workspaces/Workspaces.swift"), str(APP / "Overseer/Sessions/SessionMemory.swift"),
                        "-o", str(exe)], check=True)
        subprocess.run([str(exe), str(d)], check=True, timeout=60)
    print(f"PASS: {source_checks()} workspaces source checks")


if __name__ == "__main__":
    main()

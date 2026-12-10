#!/usr/bin/env python3
"""Checks for Sentient Updates (Overseer/Updates): Scripts/overseer_update.sh run for real against
throwaway git repositories (a "Sentient OS" and a fork of it with `main` and `custom`), with the
build, tests, deploy and Claude Code hand-off stubbed; then the app's decisions (SentientUpdates in
Swift 6) on the status the script wrote; then source checks on the live wiring.

Covers: up to date; a check that changes nothing; merge, build and the test gate (fork suites,
suites the update changed, known failures, suites that need arguments) ending ready without
touching the checkout; install waiting for a clean checkout, then fast-forwarding custom and main
and deploying; a conflict handed to Claude Code (resuming the chat, or a forked copy while it's
open) and then left alone until Try again; failed builds, tests and deploys; a second run while
one is going; custom moving on between merge and install.
"""
from pathlib import Path
import json
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Sentient OS macOS"
SCRIPT = ROOT / "Scripts/overseer_update.sh"
checks = 0


def check(ok: bool, label: str) -> None:
    global checks
    if not ok:
        raise SystemExit("FAIL: " + label)
    checks += 1
    print("ok:", label)


def git(repo: Path, *args: str) -> str:
    return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True).stdout.strip()


def commit(repo: Path, files: dict, message: str) -> None:
    for name, text in files.items():
        p = repo / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "-m", message)


def pbx(version: str, build: int) -> str:
    return f"MARKETING_VERSION = {version};\nCURRENT_PROJECT_VERSION = {build};\n"


class Fixture:
    def __init__(self, d: Path):
        self.d = d
        self.up = d / "sentient"
        self.fork = d / "fork"
        self.updates = d / "updates"
        self.up.mkdir()
        git(self.up, "init", "-q", "-b", "main")
        commit(self.up, {"Sentient OS macOS.xcodeproj/project.pbxproj": pbx("3.2.4", 31), "shared.txt": "one\ntwo\nthree\n",
                         "Scripts/test_upstream.py": "print('ok')\n"}, "Sentient 3.2.4")
        subprocess.run(["git", "clone", "-q", "-o", "upstream", str(self.up), str(self.fork)], check=True)
        git(self.fork, "checkout", "-q", "-b", "custom")
        commit(self.fork, {
            "overseer.txt": "fork\n",
            "Scripts/overseer_test_suites.txt": "# suites\ntest_pass\ntest_known\ntest_args\n",
            "Scripts/overseer_known_test_failures.txt": "# known\ntest_known\n",
            "Scripts/test_pass.py": "print('pass')\n",
            "Scripts/test_known.py": "raise SystemExit(1)\n",
            "Scripts/test_args.py": "import sys\nprint('test_args.py: error: the following arguments are required: --app', file=sys.stderr)\nsys.exit(2)\n",
        }, "Overseer")
        self.handoff = d / "handoff.sh"
        self.handoff.write_text(f"#!/bin/bash\ncp \"$1\" {d}/handed.command\n")
        self.handoff.chmod(0o755)

    def env(self, **extra) -> dict:
        e = dict(os.environ)
        e.update(OVERSEER_REPO=str(self.fork), OVERSEER_UPDATES_DIR=str(self.updates), OVERSEER_BUILD_CMD="true",
                 OVERSEER_DEPLOY_CMD=f"echo deployed >> {self.d}/deployed", OVERSEER_HANDOFF_CMD=str(self.handoff),
                 OVERSEER_CLAUDE_SESSION="abc-123", OVERSEER_SESSION_OPEN="0",
                 GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
        e.update(extra)
        return e

    def run(self, *args: str, **extra) -> int:
        return subprocess.run([str(SCRIPT), *args], env=self.env(**extra), timeout=300).returncode

    def status(self) -> dict:
        return json.loads((self.updates / "status.json").read_text())

    def handed(self) -> str:
        p = self.d / "handed.command"
        text = p.read_text() if p.exists() else ""
        if p.exists():
            p.unlink()
        return text


def script_checks(d: Path) -> Path:
    os.environ.update(GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
    f = Fixture(d / "a")  # Fixture makes its own folders under d/a
    custom0 = git(f.fork, "rev-parse", "custom")

    # Nothing new.
    f.run("run")
    s = f.status()
    check(s["state"] == "upToDate" and "3.2.4 (build 31)" in s["summary"] and s.get("checked"), "up to date, with the version, and marked checked")
    check(not (f.updates / "worktree").exists(), "nothing merged when there's nothing new")

    # Sentient OS moves on.
    commit(f.up, {"Sentient OS macOS.xcodeproj/project.pbxproj": pbx("3.2.5", 32), "feature.txt": "new\n",
                  "Scripts/test_upstream.py": "print('changed')\n"}, "Sentient 3.2.5")
    f.run("check")
    s = f.status()
    check(s["state"] == "available" and "3.2.5 (build 32)" in s["summary"] and "1 new commits" in s["summary"], "check says what's available")
    check(git(f.fork, "rev-parse", "custom") == custom0 and git(f.fork, "rev-parse", "main") != git(f.fork, "rev-parse", "upstream/main"),
          "check changes no branch")

    f.run("run")
    s = f.status()
    check(s["state"] == "ready" and s["branch"] == "sync/sentient-3.2.5-b32", "merged, built and tested: ready, on its own branch")
    check(git(f.fork, "rev-parse", "custom") == custom0 and git(f.fork, "status", "--porcelain") == "", "the checkout isn't touched before install")
    check((f.updates / "worktree/feature.txt").exists() and (f.updates / "worktree/overseer.txt").exists(), "the worktree has both sides")
    summary = (f.updates / "tests-summary.txt").read_text()
    check("pass  test_pass" in summary and "known test_known" in summary and "skip  test_args" in summary
          and "pass  test_upstream" in summary, "test gate: fork suites, the update's changed suites, known failures, suites needing arguments")
    check(s.get("built") == git(f.updates / "worktree", "rev-parse", "HEAD"), "records which commit was built")

    # Install waits for a clean checkout on custom.
    (f.fork / "overseer.txt").write_text("editing\n")
    f.run("install")
    check(f.status()["state"] == "postponed" and git(f.fork, "rev-parse", "custom") == custom0, "uncommitted work: install waits")
    git(f.fork, "checkout", "-q", "--", "overseer.txt")

    f.run("install")
    s = f.status()
    check(s["state"] == "updated" and "3.2.5" in s["summary"], "installed")
    check(git(f.fork, "rev-parse", "custom") != custom0 and (f.fork / "feature.txt").exists(), "custom moved up to the merge")
    check(git(f.fork, "rev-parse", "main") == git(f.fork, "rev-parse", "upstream/main"), "main mirrors Sentient OS")
    check((f.d / "deployed").read_text().count("deployed") == 1, "deployed once")
    check(not (f.updates / "worktree").exists() and "sync/sentient-3.2.5-b32" not in git(f.fork, "branch"), "worktree and branch cleaned up")

    # A conflict goes to Claude Code.
    commit(f.fork, {"shared.txt": "one\nOVERSEER\nthree\n"}, "fork edits shared")
    commit(f.up, {"shared.txt": "one\nSENTIENT\nthree\n", "Sentient OS macOS.xcodeproj/project.pbxproj": pbx("3.2.6", 33)}, "Sentient 3.2.6")
    custom1 = git(f.fork, "rev-parse", "custom")
    f.run("run")
    s = f.status()
    check(s["state"] == "problem" and s["step"] == "merge" and "1 files" in s["summary"], "a conflict is a problem at the merge step")
    report = (f.updates / "problem.md").read_text()
    check("shared.txt" in report and "Sentient 3.2.6" in report and "left as they were" in report, "the report names the file, the commits, and that nothing changed")
    check(s.get("report") == str(f.updates / "problem.md") and git(f.fork, "rev-parse", "custom") == custom1, "custom untouched; report recorded")
    handed = f.handed()
    check("--resume abc-123 " in handed and "--fork-session" not in handed and "problem.md" in handed and "overseer_update.sh install" in handed,
          "handed to the Claude Code chat with the report and how to finish")
    check(f"cd '{f.fork}' && " in handed, "Claude Code starts in the checkout")

    f.run("run")
    check(f.status()["state"] == "problem" and f.handed() == "", "a later automatic run leaves the problem (and its worktree) for the fix")

    f.run("run", "--force", OVERSEER_SESSION_OPEN="1")
    check("--resume abc-123 --fork-session" in f.handed(), "Try again; while the chat is open, a forked copy is resumed")

    f.run("handoff")
    check("--resume abc-123" in f.handed(), "Open in Claude Code hands it over again")

    # A run while another is going.
    lock = f.updates / "lock"
    lock.mkdir()
    (lock / "pid").write_text(str(os.getpid()))
    before = f.status()
    check(f.run("run", "--force") == 3 and f.status() == before, "one run at a time")
    (lock / "pid").unlink()
    lock.rmdir()

    # Build, test and deploy failures.
    g = Fixture(d / "b")
    commit(g.up, {"feature.txt": "x\n"}, "Sentient next")
    g.run("run", OVERSEER_BUILD_CMD="echo 'App.swift:1: error: nope'; false")
    s = g.status()
    check(s["state"] == "problem" and s["step"] == "build" and "nope" in (g.updates / "problem.md").read_text() and g.handed(),
          "a failed build is handed over with its errors")
    g.run("run", "--force")
    custom_b = git(g.fork, "rev-parse", "custom")
    (g.fork / "Scripts").mkdir(exist_ok=True)
    commit(g.fork, {"Scripts/test_pass.py": "raise SystemExit('broken by the update')\n"}, "a failing suite")
    g.run("install")  # custom moved on since the merge: merges again, and the suite now fails
    s = g.status()
    check(s["state"] == "problem" and s["step"] == "tests" and "FAIL  test_pass" in (g.updates / "problem.md").read_text(),
          "custom moved on: merged again; a failing suite is a problem")
    check("broken by the update" in (g.updates / "problem.md").read_text(), "the report has the suite's output")
    commit(g.fork, {"Scripts/test_pass.py": "print('fixed')\n"}, "fix")
    g.run("run", "--force")
    check(g.status()["state"] == "ready", "fixed: ready again")
    g.run("install", OVERSEER_DEPLOY_CMD="echo 'FAILED: wake helper running'; false")
    s = g.status()
    check(s["state"] == "problem" and s["step"] == "install" and "wake helper" in (g.updates / "problem.md").read_text()
          and git(g.fork, "rev-parse", "custom") != custom_b, "a failed check after installing is handed over (custom already moved)")

    h = Fixture(d / "c")
    commit(h.up, {"feature.txt": "x\n"}, "Sentient next")
    h.run("run", OVERSEER_TEST_CMD="echo boom; false")
    check(h.status()["step"] == "tests" and "boom" in (h.updates / "problem.md").read_text(), "a custom test command's failure is reported")
    h.run("run", OVERSEER_REMOTE="nowhere")
    check(h.status()["state"] == "problem", "can't reach GitHub while waiting on a fix: the problem stays")
    i = Fixture(d / "e")
    i.run("run", OVERSEER_REMOTE="nowhere")
    check(i.status()["state"] == "offline" and not i.handed(), "can't reach GitHub: offline, not handed to Claude Code")

    # Rolling back.
    i.run("rollback", OVERSEER_ROLLBACK_CMD=f"echo rolled >> {i.d}/rolled")
    check(i.status()["state"] == "upToDate" and "no previous build" in i.status()["summary"] and not (i.d / "rolled").exists(),
          "rollback with nothing kept: says so, does nothing")
    prev = i.updates / "Previous"
    (prev / "Sentient OS.app").mkdir(parents=True)
    (prev / "build.json").write_text('{"version": "3.2.4", "build": "31", "commit": "a1b2c3d", "installed": 1}')
    i.run("rollback", OVERSEER_ROLLBACK_CMD=f"echo rolled >> {i.d}/rolled")
    s = i.status()
    check(s["state"] == "rolledBack" and "Overseer 3.2.4 (build 31), commit a1b2c3d" in s["summary"]
          and (i.d / "rolled").read_text() == "rolled\n", "rollback runs the deploy's rollback and names the build")
    i.run("rollback", OVERSEER_ROLLBACK_CMD="echo 'FAILED: wake helper running'; false")
    s = i.status()
    report = (i.updates / "problem.md").read_text()
    check(s["state"] == "problem" and s["step"] == "rollback" and "wake helper" in report and "Merging:" not in report
          and i.handed(), "a rollback that fails its checks is a problem for Claude Code")
    return f.updates / "status.json"


SWIFT = r'''
import Foundation
@main enum T {
    nonisolated(unsafe) static var n = 0
    static func check(_ v: @autoclosure () -> Bool, _ l: String) { guard v() else { fatalError("FAIL: " + l) }; n += 1 }
    static func main() {
        typealias U = SentientUpdates
        let real = U.decode(try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        check(real?.state == .problem && real?.report != nil && real?.branch != nil, "decodes the status the script wrote")
        let now = Date(timeIntervalSince1970: 2_000_000)
        func s(_ st: U.State, updated: Double = 2_000_000 - 60, checked: Double? = nil) -> U.Status {
            U.Status(state: st, step: "x", summary: "Sum.", updated: updated, checked: checked)
        }
        check(U.isWorking(s(.building), now: now) && !U.isWorking(s(.building, updated: 2_000_000 - 2 * 3600), now: now), "a step that went quiet is stale")
        check(!U.isWorking(s(.ready), now: now) && !U.isWorking(nil), "ready isn't working")
        check(U.isDue(nil, auto: true, now: now) && !U.isDue(nil, auto: false, now: now), "never checked: due, if automatic")
        check(!U.isDue(s(.upToDate, checked: 2_000_000 - 3600), auto: true, now: now)
              && U.isDue(s(.upToDate, checked: 2_000_000 - 25 * 3600), auto: true, now: now), "once a day")
        check(!U.isDue(s(.testing), auto: true, now: now) && !U.isDue(s(.ready), auto: true, now: now)
              && !U.isDue(s(.postponed), auto: true, now: now), "not while working or waiting to install")
        check(U.isDue(s(.offline), auto: true, now: now), "offline: tries again at the next tick")
        check(U.shouldInstall(s(.ready), auto: true, idle: 11 * 60, busy: false)
              && U.shouldInstall(s(.postponed), auto: true, idle: 11 * 60, busy: false), "installs when left alone")
        check(!U.shouldInstall(s(.ready), auto: true, idle: 60, busy: false)
              && !U.shouldInstall(s(.ready), auto: true, idle: 3600, busy: true)
              && !U.shouldInstall(s(.ready), auto: false, idle: 3600, busy: false)
              && !U.shouldInstall(s(.problem), auto: true, idle: 3600, busy: false), "never while in use, busy, off, or broken")
        check(U.headline(nil) == "Not checked yet." && U.headline(s(.ready)) == "Sum.", "headline")
        var p = s(.problem); p.version = "3.2.6 (build 33)"
        check(U.notice(p)?.0 == "A Sentient OS update needs a fix" && U.notice(p)!.1.contains("Claude Code"), "a problem is announced")
        var up = s(.updated); up.version = "3.2.6 (build 33)"
        check(U.notice(up)!.1.contains("Sentient OS 3.2.6") && U.notice(s(.testing)) == nil && U.notice(s(.upToDate)) == nil, "only outcomes are announced")
        check(U.noticeKey(s(.ready)) != U.noticeKey(s(.ready, updated: 5)), "each new outcome is announced once")
        check(U.defaultClaudeSession.count == 36, "a Claude chat to hand problems to")
        let b = U.decodeBuild(#"{"version": "3.2.4", "build": "31", "commit": "a1b2c3d", "installed": 1}"#.data(using: .utf8)!)
        check(b?.version == "3.2.4" && U.describe(b!).hasPrefix("Overseer 3.2.4 (build 31) · a1b2c3d · installed "), "describes a kept build")
        check(U.describe(U.Build()) == "Overseer ?" && U.decodeBuild(Data("{}".utf8)) != nil, "a build with nothing known")
        check(U.decode(#"{"state":"rolledBack","step":"rollback","summary":"Rolled back.","updated":1}"#.data(using: .utf8)!)?.state == .rolledBack,
              "decodes a rollback")
        var rb = s(.rolledBack); rb.summary = "Rolled back to Overseer 3.2.4."
        check(U.notice(rb)?.1 == "Rolled back to Overseer 3.2.4." && !U.isWorking(rb, now: now) && !U.shouldInstall(rb, auto: true, idle: 3600, busy: false),
              "a rollback is announced and installs nothing")
        print("PASS: \(n) Sentient Updates decisions")
    }
}
'''


def source_checks() -> None:
    script = SCRIPT.read_text()
    check("git worktree add" in script and 'git merge --ff-only' in script, "merges in its own worktree; custom only fast-forwards")
    check('--porcelain --untracked-files=no' in script and 'git branch --show-current)" != "$FORK"' in script, "installs only onto a clean custom")
    check("dangerously" not in script and "--permission-mode" not in script and "open -a Terminal" in script,
          "Claude Code runs in Terminal with your usual permissions")
    check("handoff.command" in script and "ps -ax -o command= | grep -qE -- \"--resume[= ]$id( |$)\"" in script, "resumes the chat, or a copy if it's open")
    deploy = (ROOT / "Scripts/overseer_deploy.sh").read_text()
    for item in ["code signature", "designated requirement", "Team ID", "wake helper running", "wake helper armed", "3:00 wake scheduled", "login item enabled"]:
        check(item in deploy, f"deploy checks: {item}")
    check("exit 1" in deploy, "a failed check fails the deploy")
    check("2UT5YJ255C" not in deploy and "WUZF9VTQZ6" not in deploy and "Signing.local.xcconfig" in deploy
          and "PRODUCT_BUNDLE_IDENTIFIER" in deploy, "signing and bundle ID come from the project's config, not one Mac")
    check('mv "build/Sentient OS.app" "$PREV/Sentient OS.app"' in deploy and "--rollback" in deploy
          and '"$UPDATES/installed.json"' in deploy, "every install keeps the build it replaces; --rollback puts it back")
    check("the one you had is back" in deploy, "a failed copy puts the old build back")
    check("rollback) cmd_rollback" in script, "the update script can roll back")
    group = (APP / "Views/Settings/SentientUpdatesGroup.swift").read_text()
    check('"Roll back"' in group and "confirmRollback" in group and "updater.rollBack()" in group, "Settings has Roll back, with a confirmation")
    updater = (APP / "Overseer/Updates/SentientUpdater.swift").read_text()
    check('nohup \\"$0\\" \\"$@\\"' in updater, "the script runs detached, so it outlives the relaunch")
    check("SENTIENT_SELFTEST" in updater, "never in self-tests")
    app_state = (APP / "App/AppState.swift").read_text()
    check("SentientUpdater.shared.start()" in app_state and "SentientUpdater.shared.isBusy" in app_state, "started at launch, knowing when Sentient is busy")
    check("guard ClaudeHookInstaller.isInstalled() else { return }" in app_state, "Agent Watch's Claude Code hooks aren't added at launch")
    check("SentientUpdatesGroup()" in (APP / "Views/Settings/SystemPane.swift").read_text(), "Settings → System shows it")
    suites = (ROOT / "Scripts/overseer_test_suites.txt").read_text()
    check("test_overseer_updates" in suites and "test_workspaces" in suites, "the update gate runs the fork's suites")


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="overseer-updates-") as d:
        d = Path(d)
        for sub in "abce":
            (d / sub).mkdir()
        status = script_checks(d)
        (d / "U.swift").write_text(SWIFT)
        exe = d / "u"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-parse-as-library", str(d / "U.swift"),
                        str(APP / "Overseer/Updates/SentientUpdates.swift"), "-o", str(exe)], check=True)
        subprocess.run([str(exe), str(status)], check=True, timeout=60)
    source_checks()
    print(f"Sentient Updates: {checks} script and source checks passed")


if __name__ == "__main__":
    main()

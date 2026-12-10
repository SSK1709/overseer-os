# Sentient Updates (Overseer/Updates/): bringing new Sentient OS releases into the fork

Overseer is a fork (`custom`) of Sentient OS (`upstream/main`, mirrored by the local `main`). This
feature merges each new Sentient OS release into the fork, builds and tests it off to the side,
installs it when the Mac is left alone, and hands any problem to Claude Code.

## Pieces

| Piece | Job |
|---|---|
| `Scripts/overseer_update.sh` | The pipeline: `check`, `run`, `install`, `handoff`. Writes `status.json`. |
| `Scripts/overseer_deploy.sh` | Installs a build into `build/Sentient OS.app`, relaunches it and checks signing, Team ID, the wake helper, the 3:00 wake and the login item. Exits 1 on any failed check. Also the routine deploy for every change. |
| `Scripts/overseer_test_suites.txt` | The fork's suites, always run after a merge. |
| `Scripts/overseer_known_test_failures.txt` | Sentient OS suites already failing on the fork; they don't block. |
| `SentientUpdates.swift` | Pure: the status record and the decisions (due, installable, stale, what to announce). |
| `SentientUpdater.swift` | Live: the daily schedule, running the script detached, reading status, notifications. |
| `../../Views/Settings/SentientUpdatesGroup.swift` | Settings → System → Sentient OS updates. |

Everything the script keeps is in `Application Support/SentientOS/Updates/`: `status.json`,
`problem.md`, `handoff.command`, `claude-session`, `worktree/`, `DerivedData/`, `build.log`,
`tests/`, `tests-summary.txt`, `logs/` (one log per run).

## The script

Overridable through the environment (the tests use this): `OVERSEER_REPO`, `OVERSEER_UPDATES_DIR`,
`OVERSEER_REMOTE` (`upstream`), `OVERSEER_UPSTREAM_BRANCH` (`main`), `OVERSEER_FORK_BRANCH`
(`custom`), `OVERSEER_MIRROR_BRANCH` (`main`), `OVERSEER_BUILD_CMD`, `OVERSEER_TEST_CMD`,
`OVERSEER_DEPLOY_CMD`, `OVERSEER_HANDOFF_CMD`, `OVERSEER_CLAUDE_SESSION`, `OVERSEER_SESSION_OPEN`,
`OVERSEER_NO_HANDOFF`.

- **One at a time:** a lock folder holding the running pid (a dead pid's lock is taken over). A
  second run exits 3.
- **`check`:** fetch; `upToDate` or `available` (with the version from the Xcode project's
  `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, and the commit count). Changes no branch.
- **`run [--force]`:** fetch. Up to date → `upToDate` (and `main` moves to Sentient OS's latest).
  Otherwise a fresh worktree on `sync/sentient-<version>-b<build>` from `custom`, then:
  1. merge Sentient OS (conflict → problem `merge`, left mid-merge for the fix);
  2. build into `Updates/DerivedData` (failure → problem `build`, with the `error:` lines);
  3. the test gate: the fork's suites plus every `Scripts/test_*.py` the update changed (not
     `*_live`), each with a 15-minute limit, in parallel. Exit 2 with argparse's "arguments are
     required" is a skip; a known failure is `known`; anything else fails (→ problem `tests`, with
     each suite's errors and last lines);
  4. `ready`, with the branch and the commit that was built.
  While a problem waits for its fix (its worktree still there, Sentient OS unchanged), `run` does
  nothing and doesn't touch the status; `--force` (Try again) starts over.
- **`install`:** needs a ready branch. If the checkout isn't on `custom` with no uncommitted tracked
  changes → `postponed`. If `custom` moved on since the merge, it merges again (`run --force`).
  Otherwise `git merge --ff-only` into `custom`, `main` to Sentient OS's latest, and the deploy:
  the prebuilt app when the branch tip is what was built, otherwise a fresh build (after a fix).
  A failed check → problem `install` (the report says `custom` already moved). Success → `updated`;
  the worktree and branch are removed.
- **Unreachable GitHub** → `offline` (not a problem, nothing handed over); the app tries again at
  its next tick.

## Handing problems to Claude Code

`problem.md` has the step, a one-line summary, the Sentient OS commits, the branch, worktree and log
paths, and up to 150 lines of details. Then `handoff` writes `handoff.command` and opens it in
Terminal (`open -a Terminal`):

```sh
cd '<checkout>' && '<claude>' --resume <id> [--fork-session] '<prompt>'
```

- `<id>` comes from `Updates/claude-session`, which the app writes once with this project's chat
  (`SentientUpdates.defaultClaudeSession`); edit the file to point at another chat. With no id, a
  new chat starts.
- `--fork-session` when that chat is open in the Claude app right now (a running process with
  `--resume=<id>`, found with `ps`, as `pgrep` can't see those arguments), so two programs never
  write one transcript.
- The prompt points at the report and the worktree and asks for the usual finish: build, test,
  commit code and docs separately with the features document, then `overseer_update.sh install`.
- It's interactive in Terminal with the user's own Claude Code permissions; nothing is bypassed.

## The app

`SentientUpdater.start()` runs from `AppState.startAfterHome` (never with `SENTIENT_SELFTEST`).
It reads `status.json` every 5 s (only when its modification date changes) and every 10 minutes
(first 2 minutes after launch) decides:

- `SentientUpdates.shouldInstall`: automatic on, state `ready` or `postponed`, 10 minutes without a
  keyboard or mouse event (`CGEventSource.secondsSinceLastEventType`), and Sentient not busy
  (`processing.isBusy` or a running command, set by AppState) → `install`;
- otherwise `SentientUpdates.isDue`: automatic on, nothing running (a step quiet for 90 minutes is
  stale), not waiting to install, and the last check 24 h ago or more → `run`.

The script is started as `bash -c 'nohup "$0" "$@" >/dev/null 2>&1 &'`, so it's reparented to
launchd and survives the app quitting during an install. Each new `updated`, `problem` or `ready`
posts one notification (keyed by state and time in `updates.lastNotice`), if notifications are
allowed. Preferences: `updates.sentientAuto` (default on), `updates.repo` (default `~/sentient-os`).

## Verification

```sh
python3 Scripts/test_overseer_updates.py
```

Runs the real script against throwaway repositories with the build, tests, deploy and hand-off
stubbed: up to date; check; merge to ready without touching the checkout; the test gate; install
waiting for a clean checkout, then fast-forwarding and deploying; a conflict handed over (resume,
and a forked copy while open), then left alone, then Try again; failed build, tests and deploy;
custom moving on; one run at a time; offline. Then the app's decisions in Swift 6 on the status the
script wrote, and source checks on the wiring.

## Keeping the previous build and rolling back

`Scripts/overseer_deploy.sh` keeps whatever it replaces. Before installing, it moves
`build/Sentient OS.app` to `Updates/Previous/Sentient OS.app`, and that build's record to
`Updates/Previous/build.json`. The record (`version`, `build`, `commit`, `installed`) is copied from
`Updates/installed.json`, which every deploy writes for the build it installs. For a build from
this checkout, the commit is `git rev-parse --short HEAD`, with `+changes` when tracked files are
modified. If the copy fails, the old app is put back.

`overseer_deploy.sh --rollback` moves the kept build to `Updates/rollback-stage` and installs it
through the same path, so the current build becomes the kept one. It restores the staged record as
`installed.json` and runs the usual checks. Rolling back twice returns you to where you started.

`overseer_update.sh rollback` wraps it under the same one-at-a-time lock. It writes
`installing/rollback`, then `rolledBack` with "Rolled back to Overseer <version> (build N), commit
<sha>", or a `problem` at step `rollback`, handed to Claude Code like any other problem. With
nothing kept it says so and does nothing. `OVERSEER_ROLLBACK_CMD` replaces the deploy in tests.

In the app, `SentientUpdater.previous` reads `Previous/build.json` (only while the kept app exists),
and `SentientUpdatesGroup` shows it as "Previous build" with **Roll back**. Roll back asks for
confirmation, then runs the script detached like Install now. `SentientUpdates.describe` formats
the build line; `State.rolledBack` is announced once with the script's summary.

Signing is no longer hard-coded. The deploy script reads the bundle ID from the Xcode project and
the team from `Signing.xcconfig` / `Signing.local.xcconfig` (the local file wins), with
`OVERSEER_BUNDLE_ID` / `OVERSEER_TEAM` as overrides. The designated-requirement check confirms the
app is signed with a real certificate rather than ad hoc, so privacy grants survive rebuilds.

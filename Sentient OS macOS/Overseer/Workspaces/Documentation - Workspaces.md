# Workspaces (Overseer/Workspaces/): apps, windows, documents and notes that go together

A workspace is a named set of what you have open for one kind of work: the apps, where each window
was and what it showed, the documents those windows had open, and notes from Knowledge. It can
belong to a project in the Starchart. **Save what's open** records the Mac as it is; **Restore**
brings it back. Everything stays on this Mac.

## Where to find it

- **Home → Workspaces** (top bar, after Welcome back; hidden in the narrow conversation layout):
  your workspaces, newest first, each with app icons, "3 apps · 7 windows · 2 notes", its project and
  **Restore**. The ⋯ menu has **Update to What's Open Now**, **Project** (link to one of the
  Starchart's projects, or None), **Rename…** and **Delete…** (only Sentient's record goes). Below the
  list, name a new one and press **Save what's open**. **Hide other apps when restoring** is
  remembered (key `workspaces.hideOthers`, off by default). The latest restore's outcome shows under
  its row.
- **The Starchart:** right-click a project → **Restore Workspace “…”** for each workspace linked to
  it (up to 4, most recently used first), and **Save What's Open as This Project's Workspace** (a new
  workspace named after the project and linked to it).
- **The palette in the notch:** type a workspace's name, `restore <name>`, `workspace <name>`, or
  `workspaces` for the list; ⏎ restores it.
- **Sidekick:** "set up my thesis workspace", "save this as Research", "what workspaces do I have?"

## What saving records

`WorkspaceManager.saveCurrent` reads every regular app that's running (never Sentient, the lock
screen or the password managers in `SessionMemory.ignored`) through Accessibility, each call with a
0.25 s timeout. `Workspaces.capture` keeps:

- apps with at least one real window: a standard window (not a sheet, panel or dialog) at least
  120×80 points; up to 12 windows per app, 30 apps;
- per window: title, document path (`AXDocument`, file URLs only), frame (global, top-left origin)
  and whether it's minimized; per app: whether it's hidden;
- the app in front (if it's in the workspace);
- the notes you opened in Knowledge in the last 3 hours (`SessionRecorder.recentNotes`, from session
  memory's note visits), up to 20.

Without Accessibility nothing about apps can be read, so a workspace saved then has only notes; the
panel says so. **Update** refills a workspace and keeps its name, project and dates.

## What restoring does

`WorkspaceManager.restore`, one at a time:

1. For each app: if it isn't installed any more, it's reported. If it isn't running, it opens in
   the background (`activates = false`) with its documents that still exist. If it's running, it's
   unhidden and any of its documents no window shows yet are opened.
2. The notes open in Knowledge, lit in the Starchart (`OverseerStage.spotlight`), the first in the
   reader.
3. Windows go back where they were (with Accessibility). Every 0.4 s it pairs saved windows with
   open ones (`Workspaces.match`: same document, then same title, then a title containing the other,
   then what's left, in order; each open window once) and sets each one's size, position and size
   again (a window moving to a bigger screen can only grow once it's there), and minimizes or
   unminimizes it. Apps restore their own frames as they launch, so it keeps checking until every
   window has stayed put for two checks, up to 8 s when it launched something (2 s otherwise).
   A frame on a screen that's gone, or mostly off-screen, is moved onto the screen it overlaps most
   (or the first), shrunk if it must (`Workspaces.fit`, against each screen's visible area).
4. Apps saved hidden are hidden again; with **Hide other apps**, every other running app is hidden
   (never Sentient or the Finder). The app that was in front comes forward last.

It quits nothing, closes nothing and deletes nothing. The report (`Workspaces.Report.summary`)
says how many windows were placed, which apps' windows couldn't be, which apps were opened or aren't
installed, documents that no longer exist, notes opened and apps hidden.

**Limits.** macOS has no public way to move a window to another Space or into full screen, so a
window on another Space may not be listed or placed; Stage Manager may regroup windows after they're
placed. Apps that don't support Accessibility, or don't report their documents, are opened but not
arranged, and the report names them.

## Sidekick

| Tool | Risk | What it does |
|---|---|---|
| `overseer_workspaces` | read | The saved workspaces: name, project, apps with window counts and document file names, notes, when saved and last restored; whether Accessibility is allowed. |
| `overseer_restore_workspace` | arrange | Restores one by name; `hide_others` only if the user asked. Returns the report. |
| `overseer_save_workspace` | arrange | Saves what's open under a name, optionally linked to a project (which must exist). Replaces a same-named workspace only with `replace: true`, which Sidekick is told to ask about first. |

`arrange` is a risk level of its own: it opens apps and documents and moves their windows, or saves
Sentient's record of them, and never quits, closes or deletes anything.

## Storage

`Application Support/SentientOS/Workspaces/workspaces.json`, up to 40 workspaces. It's outside the
vault, so the MCP mirror never sees it. Factory Reset erases it.

## Files

| File | Job |
|---|---|
| `Workspaces.swift` | Pure Foundation and CoreGraphics: the record, capture and its filters, names, window pairing, fitting frames to screens, documents to open, apps to hide, the report, storage, Sidekick's JSON. |
| `WorkspaceManager.swift` | The live side: reading apps and windows through Accessibility, saving, restoring (open, place, hide, bring forward), rename, project, delete, reset. |
| `../Actions/WorkspaceActions.swift` | Sidekick's three tools. |
| `../../Views/Workspaces/WorkspacesView.swift` | Home's capsule and drop-down. |

Hooks: `HomeView.topBar` shows the capsule; `NightSkyView.addWorkspaceCommands` adds the project
right-click items; `OverseerPalette` (`.workspace`) and `CommandCoordinator` offer and run them in
the palette; `FactoryReset` erases them.

## Verification

```sh
python3 Scripts/test_workspaces.py
```

Compiles `Workspaces` in Swift 6 and checks capture (real windows only, ignored apps, caps, hidden
and minimized, the front app, notes), updating, names, a project's workspaces, window pairing,
fitting frames onto screens, documents to open, apps to hide, the report's wording, storage (caps, a
damaged file) and Sidekick's JSON. Source checks confirm the live promises: Accessibility timeouts,
nothing quit or closed, apps launched in the background, ignored apps, Factory Reset and the hooks.
`test_overseer_actions.py` checks the three Sidekick tools and the palette.

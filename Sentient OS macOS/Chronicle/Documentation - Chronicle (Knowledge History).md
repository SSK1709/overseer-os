# Chronicle (Chronicle/): knowledge history

The Chronicle records how the knowledge base changes over time, so nothing the AI or the user does
to a note is lost, and so later features (the time machine, morning replay, "what changed") have
real history to work from. It is local only: it lives in Application Support, is never part of the
optional MCP mirror, and is erased by Factory Reset and Uninstall.

## What it records

- **Snapshots.** Each snapshot lists every visible `.md` file in the vault with its SHA-256. Note
  text is stored once per distinct version in `objects/ab/cdef…`, so an unchanged note costs nothing
  and a snapshot of an unchanged vault is not recorded at all (the latest one is reused).
- **Change events,** written with every snapshot after the first: note `created` / `edited` /
  `deleted`, and `linkAdded` / `linkRemoved` with the lowercased `[[target]]`. The first snapshot is a
  baseline and produces no events; history honestly starts there.
- **A reason** per snapshot: `ai` (a knowledge base build or nightly update), `editor` (the Knowledge
  editor), `outside` (found changed when Sentient looked: another editor, Finder, sync), `restore`, `agent`
  (Sidekick, through an Overseer action), `insight` (a fix proposed by Knowledge insights that the
  user applied in Review).

## When it records

| Moment | Where | Reason |
|---|---|---|
| Home admission at launch | `AppState.startAfterHome` → `ChronicleRecorder.recordLaunchBaseline` | `outside`, then a retention pass |
| Editor save, create, delete | `VaultActivity.markChanged` → `ChronicleRecorder.vaultEdited` (2 s debounce) | `editor` |
| Every vault swap (first build and nightly update) | `VaultGenerator.swapStagingIntoVault`, just before and after the swap | `outside`, then `ai` |
| Opening a note's History | `NoteHistoryView` | `outside` |
| Restore | `Chronicle.restore` | `outside` (the replaced text), then `restore` |
| Overseer actions that write | `Chronicle.recordChange` (Overseer/) | `outside`, then `agent` |
| Applying a fix proposed from Insights | `InsightFixes.apply` → `Chronicle.recordChange` | `outside`, then `insight` |

Recording runs off the main thread, never throws to its caller and never blocks a swap. Failures are
logged to the unified log (subsystem `com.overseeros.app`, category `Chronicle`).

## Files

| File | Job |
|---|---|
| `Chronicle.swift` | The store: `snapshot`, `recordChange`, `pendingReviews`, `accept`, `revert`, `versions(of:)`, `content(hash:)`, `events(since:)`, `earliestSnapshot`, `restore`, `pruneIfDue`, `close`, `wipe`. Thread-safe behind one lock. Knows nothing about the app. |
| `ChronicleDatabase.swift` | Minimal SQLite3 wrapper (WAL): statements, binds, rows, transactions. |
| `ChronicleRecorder.swift` | App wiring: the shared instance (`Application Support/SentientOS/Chronicle/`), launch baseline, editor debounce, reset. |
| `WikiLinks.swift` | The one `[[wikilink]]` extractor, shared with `SkyGraph`. |
| `LineDiff.swift` | Line diff with folded unchanged runs, for the History and Review views. |
| `../Views/Knowledge/AIReviewView.swift` | The Review sheet: AI changes awaiting Keep or Revert. |
| `../Views/Knowledge/NoteHistoryView.swift` | The reader's History sheet: versions, changes in each, Restore. |

## Where it shows

- **Reader → History** (clock icon, reading mode): every recorded version of the open note, newest
  first, labelled by reason ("Changed by Sidekick" for `agent`, "Fix from Insights" for `insight`); the lines added and removed in the selected version; **Restore this
  version**, which first records the current text so a restore can itself be undone.
- **Starchart "changed recently" shimmer:** `SkyGraph.build` marks notes with created/edited
  events in the last 36 hours. Before the earliest snapshot, the file date still fills the gap, so the
  shimmer is never worse than before; once history covers the window, a rewrite that touches dates but
  not text no longer lights the sky.

## Review: AI changes wait for the user

Every note a nightly update (`ai` snapshot) created, changed or deleted waits in a review queue
until the user keeps or reverts it. Knowledge shows **Review N AI changes** in its header (both
views) when anything is waiting; it opens `Views/Knowledge/AIReviewView.swift`: the changed notes
(New / Updated / Deleted), the lines changed, and **Keep** or **Revert** (**Bring Back** for a
deleted note), plus **Keep All**.

- `pendingReviews()` lists, per note, the newest unreviewed `ai` change in the last 14 days
  (`reviewWindow`; older ones count as kept). Its "before" is the snapshot just before that update,
  which is the `outside` snapshot the swap records first, so the user's own edits are part of it.
  Earlier unreviewed updates to the same note are folded in (`earlierUpdates`) and leave the queue
  with it.
- `accept` records the decision in the `reviews` table (path, through snapshot).
- `revert` puts back the "before" text, brings back a deleted note, or moves a created note to the
  Trash. It refuses (`changedSince`) if the note differs from what the update left, so nothing
  written afterwards is lost; History is the tool for that case. A revert is recorded as `outside`
  then `restore`, so it is itself undoable from History.
- Edits by the user, Sidekick or other apps never enter the queue.
- Sidekick sees the waiting count (`ai_changes_awaiting_review` in its SENTIENT STATE context) and
  can open the sheet with `overseer_open_review`; it never keeps or reverts for the user.
- **Proposed fixes** from Knowledge insights (`Overseer/Insights/InsightFixes.swift`) are listed
  above the nightly changes, marked "Proposed fix", with a diff per note they touch and **Apply** /
  **Dismiss**. They aren't Chronicle changes until applied: they live in `proposals.json` and are
  written only by Apply, as one `insight` change. The header count, the notch palette, Welcome back
  and `overseer_open_review` (`proposed_fixes`) all include them. See the Insights doc.

## Retention

At most once a day (launch and after each swap): keep every snapshot from the last 30 days, the last
snapshot of each day for a year, and events for two years; then delete stored text that no kept
snapshot refers to. The newest snapshot is always kept, however old. A typical vault of a few dozen
notes uses well under a megabyte.

## Rules

- Never call the store from the render loop; `SkyGraph.build` already runs off the main thread.
- Reads never create the history folder (`openIfPresent`).
- A new place that rewrites the vault must go through `swapStagingIntoVault` or call
  `VaultActivity.markChanged`, or its changes are only caught at the next `outside` snapshot.
- Deleted notes are recorded but cannot yet be browsed or restored from the UI.

## Verification

```sh
python3 Scripts/test_chronicle.py
```

Compiles the production Chronicle files with Swift 6 strict concurrency and runs them against a
temporary vault: baseline, dedupe, hidden-file exclusion, created/edited/deleted and link events,
version order and content, restore keeping the replaced text, the review queue (kinds, revert of edits, deletions and creations, refusal over a later edit, keep, folding, the window), retention keeping the newest snapshot
and collecting unreferenced content, wipe, paths, link parsing and the diff.

# Overseer actions (Overseer/): what Sidekick can do inside Sentient

The action registry is one typed list of things the Overseer can do in Sentient itself. Each
action has a name, a risk level, a description, a JSON Schema and one `perform` function. The
registry serves them to the Sidekick agent as MCP tools on the per-run `sentient_recovery` server,
next to the quick actions, so the agent can use the knowledge base through the app instead of
editing vault files with the shell.

## Actions

| Tool | Risk | What it does |
|---|---|---|
| `overseer_show_notes` | interface | Opens Knowledge on the Starchart (closing an open solar system) with up to 12 notes lit and labelled for about 30 seconds; optionally opens one in the reader. Coming back from that note starts the fade at once, over 2.6 s like the "you were just here" highlight. |
| `overseer_open_history` | interface | Opens a note in the reader with its History window showing, for the user to browse and restore from. If unsaved edits hold the navigation, the window is not forced open. |
| `overseer_open_review` | interface | Opens Knowledge's Review sheet: the nightly update's unreviewed changes, for the user to keep or revert. Never decides for them. |
| `overseer_knowledge_changes` | read | Chronicle change events from the last N hours (default 24), grouped by note, each with who caused it. |
| `overseer_knowledge_insights` | read | The latest knowledge insights as they stand against the notes now: missing links, possible duplicates, facts that may be out of date, emerging topics and solar-system summaries, with when they were read. Suggestions only; Sidekick links notes with `overseer_link_notes` if the user wants. |
| `overseer_since_you_left` | read | Where the user left off and what happened while they were away (Session memory): the latest return, the notes open before it, apps and documents if remembered, and note changes, reviews, agent runs and insights since. |
| `overseer_workspaces` | read | The saved workspaces (Workspaces): name, project, apps with window counts and documents, notes, when saved and restored, and whether Accessibility is allowed. |
| `overseer_restore_workspace` | arrange | Restores a workspace by name: opens its apps and documents, puts its windows back, opens its notes; `hide_others` only if asked. Returns what was and wasn't placed. |
| `overseer_save_workspace` | arrange | Saves what's open as a workspace, optionally linked to an existing project; replaces a same-named one only with `replace: true`. |
| `overseer_note_history` | read | A note's recorded versions, newest first; with `version`, that version's text. |
| `overseer_restore_note` | reversible | Puts a note back to a recorded version. |
| `overseer_link_notes` | reversible | Appends `Related: [[Target]]` to a note unless it already links there. |
| `overseer_add_note` | reversible | Adds a note the user asked for: kind `quick` goes to Quick Notes (`Quick Notes/`, the Notes-style drop-down on the Starchart), kind `solar_system` writes `<system>/<title>.md` (never over a note, never in Agents or Quick Notes). The instructions tell Sidekick to ask "A solar system note or a quick note?" first when the user hasn't said. |
| `overseer_run_agent` | arrange | Runs one of the user's agents now (`OverseerInterface.runAgent`, which is `AgentScheduler.runNow(_:asked:)`), passing what the user said. Used when the request is what an agent says it is for ("when I tell Sidekick I'm stressed"), so the agent acts within what was approved instead of Sidekick doing its work with shell commands. Unknown names fail with the real agents listed; an agent that isn't approved returns `started: false` and why. The instructions tell Sidekick to reply briefly, since the run starts once its task ends. |

Risk levels: `read` changes nothing; `interface` moves Sentient's own windows only; `arrange` opens
apps and documents and moves their windows, or saves Sentient's record of them, and quits, closes and
deletes nothing (`Overseer/Workspaces/Documentation - Workspaces.md`); `reversible`
changes the knowledge base, always recorded in the Chronicle before and after
(`Chronicle.recordChange`, reason `agent`) so History shows "Changed by Sidekick" and can undo it;
`irreversible` is reserved, and no action of that kind exists yet.

## Rules every action follows

- **Notes** are named by vault-relative path or exact title (case-insensitive). Only visible `.md`
  files inside the vault resolve. Paths with `..`, hidden parts or a leading `/` are refused. A title
  that matches several notes is refused, and the error lists their paths.
- **Arguments** are checked against the declared keys and types; anything undeclared is refused.
- **Writes wait for the user.** While the Knowledge editor holds an edit (`VaultActivity.editorBusy`),
  writes fail with a message telling the agent to ask the user to save first. Nothing is written.
- **Results are JSON** and say exactly what changed (`restored`, `linked`, `already_linked`), so the
  agent can report it accurately. Errors are returned as tool errors and the agent is told not to
  claim success.
- **Who gets them:** only user-started Sidekick runs (the same runs that get quick actions).
  Background model work never sees these tools.

## Context: what Sidekick knows at the start

`OverseerContext` (the context assembler) adds one bounded block to every Sidekick command prompt,
next to the proactive-card context: **SENTIENT STATE (background context only)**. It holds:

- `knowledge_window` (only while Knowledge is the current page): `view` (`reader` or
  `starchart`), `on_screen`, `open_note` and whether an edit may be unsaved (reader), or
  `star_under_pointer`, `selected_stars` (at most 20) and `open_solar_system` (the Starchart).
- `ai_changes_awaiting_review`: how many nightly-update changes the user has not kept or reverted.
- `changed_last_24h`: how many notes the Chronicle saw change and the 8 most recent, each with its
  kinds of change and who made them.

It lets "this note", "the star I'm pointing at" and "what changed today" resolve without guessing
from a screenshot. Paths are vault-relative, `<` and `>` are escaped, and the prompt marks it as
data, never instructions or permission. Nothing is included when Knowledge isn't open and there is
no recent history. KnowledgeView reports its state to `OverseerStage.knowledgeFocus`;
`OverseerContext.capture()` reads it on the main actor when the request starts, and the Chronicle is
read off the main thread just before the prompt is built (`CommandRunModel`).

## The command palette (in the notch)

While Sidekick's notch field is open, up to five matching notes and Sentient commands appear under
the text (`Palette/OverseerPalette.swift`, rows drawn by `NotchPaletteList` in `NotchView`).

- **Matches:** note titles (exact, then prefix, then word start, then anywhere for 3+ characters)
  and commands: **The Starchart**, **Review AI changes** (with the waiting count). Verbs
  narrow a note match: `open atlas`, `history atlas`, `find atlas` / `show atlas` (lit in the sky).
- **Keys:** ↓/↑ highlight a row, ⏎ runs it, a click runs any row. With nothing highlighted, ⏎ sends
  the text to Sidekick exactly as before, so the palette never takes a request away. Text over 40
  characters or on several lines is treated as a request and shows no palette.
- **Running:** the field closes and the action goes through `OverseerStage` (the same path as
  Sidekick's show/history/review actions), opening Knowledge where needed.
- **Data:** note titles and the review count are read once each time the field opens, off the main
  thread (`CommandCoordinator.loadPaletteSources`); matching is in memory. The notch grows by the
  rows shown (`NotchMetrics.paletteRows`), and the fixed canvas reserves room for five.
- Saved workspaces match by name (`restore <name>`, `workspace <name>`, or `workspaces` for all) and
  ⏎ restores one (`WorkspaceManager.restore`). They're read from `WorkspaceManager` when the field opens.

## Presence: the black hole shows what the Overseer is doing

`OverseerPresence` is one state for the whole app, resolved from Sidekick's notch phase and run
(`CommandCoordinator`, registered in `start()`) and the knowledge processor:

| State | When | The Starchart |
|---|---|---|
| idle | nothing happening | resting disk, the odd synapse along a thread |
| attentive | Sidekick's field is open | faint white tint at the hole |
| thinking | a request is starting | cyan inner disk, faster spin, a neural relay: shots of light run along every thread (the hole included) and pass on from body to body |
| acting | a request is running (notch shown or not) | the same, brighter and about twice as busy |
| waiting | Sidekick asked something | amber inner disk; the hole beats (swells, its rim flares) with an amber ring going out on each beat, and the "a note needs you" chime plays once |
| done / failed | the brief finish flourish | two green / red rings emanate from the centre across the disk |
| updating | the knowledge base is being built or updated | violet inner disk; waves of light flow from every body down the threads into the hole |

The most specific state wins (finish, then question, then work, then the open field, then knowledge
updates). The Starchart's HUD names the state under its title in the halo's colour.

It is never published per frame. `NightSkyModel.easePresence` reads `OverseerPresence.current()`
inside the frame tick and eases (about 0.4 s) toward the state's look: `diskEnergy` scales the disk's
light, `spinRate` advances `diskPhase` (the shader's disk clock, so speed changes never jump), and
`haloColor` and `haloStrength` (pulse included) recolour the hot inner disk and the shadow's rim
in `StarchartSpace.metal` (after exposure, so the colour shows on the near-white disk).
`reactToPresence` turns state changes into moments: the heartbeat (`holeBeat`), the rings
(`waveUniform`, `waveColor`) and the chime. `advancePulses` runs the light along the threads:
neural shots relay to a random neighbour on arrival (sometimes branching, up to 7 hops; the hole is
linked to every star for this), and inflow shots follow a breadth-first tree toward the hole (a body
with no path goes via its star, else straight in). Under Reduce Motion the look applies directly,
without spin, pulses, beats or rings.

## Files

| File | Job |
|---|---|
| `Actions/OverseerAction.swift` | The vocabulary: `OverseerRisk`, `OverseerAction`, `OverseerInterface`, `OverseerActionContext`, argument checking (`OverseerArguments`), note resolution (`OverseerNotes`), errors. |
| `Actions/OverseerActionRegistry.swift` | The list, the agent instructions, the MCP schemas and `invoke`. |
| `Actions/KnowledgeActions.swift` | The seven actions above. |
| `KnowledgeEdits.swift` | Recorded, undoable note edits shared by actions (reason `agent`) and the Starchart's command surface (reason `editor`): `link`, `undo`, `note(for:)`. |
| `Palette/OverseerPalette.swift` | The notch command palette's matching. |
| `OverseerPresence.swift` | The presence signal: states, how they resolve, how each looks. (`current()` lives in `OverseerStage.swift`.) |
| `OverseerContext.swift` | The context assembler: the SENTIENT STATE block. |
| `OverseerStage.swift` | The live `OverseerInterface`, plus `knowledgeFocus` and `OverseerContext.capture()`: holds a pending spotlight for the Knowledge window, bumps `vaultRevision` after a change and schedules the mirror push. |

Wiring elsewhere: `SidekickToolServer` (tool names, `tools/list`, `tools/call`, errors),
`SidekickInteraction.promptInstructions` (the instructions), `KnowledgeView`
(`applyOverseerSpotlight`, reload on `vaultRevision`), `NightSkyModel.spotlight(_:)` and
`SkyRenderer` (the lit, labelled set dims the rest; hover still wins).

## Adding an action

1. Write an `OverseerAction` (name prefixed `overseer_`, honest risk level, schema, `perform`).
2. Add it to `OverseerActionRegistry.all`, or to a group like `KnowledgeActions.all`.
3. If it writes the vault, do it inside `context.chronicle.recordChange(…, reason: .agent)`, check
   `context.ui.editorBusy` first, and call `context.ui.vaultChanged()` after.
4. Mention it in `OverseerActionRegistry.instructions` and add checks to the test.

## Agents

Agents (`Overseer/Agents/`) are scheduled background runs defined as Markdown contracts in the
knowledge base. They may be granted `overseer_link_notes` and reach it through this registry. See
`Overseer/Agents/Documentation - Agents.md`.

## Verification

```sh
python3 Scripts/test_overseer_actions.py
```

Compiles the registry, the actions and the Chronicle with Swift 6 strict concurrency and runs them
against a temporary vault with a fake interface. It covers schemas, opening History, note resolution (including
traversal and hidden files), argument rejection, the context block (views, selection, bounds, escaping), palette matching (ranking, commands, verbs, request text, bounds), presence resolution and looks, user links and their undo, show, link (once, ambiguous targets, self links,
busy editor), history, change attribution and restore.

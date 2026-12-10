# Overseer OS: every change, how to use it, and how it works

Overseer OS is a personal fork of Sentient OS (branch `custom`). This document lists everything the
fork adds or changes, in plain terms: what each feature is, how to use it, how it works underneath,
and ideas for where it could go next.

**Keeping it current.** This document is updated in the same change as the feature itself, every
time something is added, changed or removed. Each feature section ends with "Possible next steps";
when one of those gets built it moves into the feature's description.

Last updated: 9 December 2026 (several Gmail accounts through Apple Mail, each email naming its inbox; titles laid out ahead of the first zoom).

---

## Contents

1. [The fork's own identity](#1-the-forks-own-identity)
2. [The Starchart: your knowledge as a galaxy](#2-the-starchart-your-knowledge-as-a-galaxy)
3. [More than notes in the sky: agents, projects, the obelisk](#3-more-than-notes-in-the-sky-agents-projects-the-obelisk)
4. [Acting from the sky: select, link, ask](#4-acting-from-the-sky-select-link-ask)
5. [The Chronicle: history and restore for every note](#5-the-chronicle-history-and-restore-for-every-note)
6. [Review: keep or revert what the nightly update changed](#6-review-keep-or-revert-what-the-nightly-update-changed)
7. [Overseer actions: what Sidekick can do in Sentient](#7-overseer-actions-what-sidekick-can-do-in-sentient)
8. [Sidekick knows what you're looking at](#8-sidekick-knows-what-youre-looking-at)
9. [The command palette in the notch](#9-the-command-palette-in-the-notch)
10. [Presence: the light shows what Sidekick is doing](#10-presence-the-light-shows-what-sidekick-is-doing)
11. [Agents](#11-agents)
12. [The Derelict: deleted notes, and bringing them back](#12-the-derelict-deleted-notes-and-bringing-them-back)
13. [Quick Notes](#13-quick-notes)
14. [Knowledge insights](#14-knowledge-insights)
15. [Session memory and Welcome back](#15-session-memory-and-welcome-back)
16. [Workspaces](#16-workspaces)
17. [Sentient OS updates](#17-sentient-os-updates)
18. [Several email accounts](#18-several-email-accounts)
19. [Still to build](#19-still-to-build)
20. [How changes are made and checked](#20-how-changes-are-made-and-checked)

The letters in brackets (A to K) refer to the ideas in the "Overseer OS Direction" plan.

---

## 1. The fork's own identity

### What it is
Overseer OS runs as its own app, separate from the official Sentient OS, so the two can live on the
same Mac without fighting over permissions or background helpers.

### What changed
- **Its own bundle ID and name:** `com.overseeros.app`, shown as Overseer OS. Sharing the official
  ID tied the fork's background items to the upstream team's signature, so macOS refused to launch
  its wake helper once the fork was signed with its own certificate.
- **Its own wake helper:** the overnight wake helper has its own service name, so it registers
  alongside the official one instead of being rejected by it. If macOS has the helper approved but
  pinned to an older signature (it then fails every launch), setup re-registers it once.
- **Auto-update is off:** Sparkle updates are disabled, so an official update can never replace the
  fork. New Sentient OS releases are merged into the fork's source instead (section 17).
- **Sentient OS 3.2.4 is merged in** (8 December 2026), bringing Sentient OS's Agent Watch: Home's
  Agents drop-down watches the Claude Code and Codex sessions you're running and can answer for
  ones you hand over. Two fork changes came with it:
  - The fork's own agent registry is now `OverseerAgentRegistry`, since Agent Watch brings an
    `AgentRegistry` of its own (section 11's agents and Agent Watch are different features).
  - Agent Watch's hooks go into your Claude Code settings (`~/.claude/settings.json`) only when you
    press Install in Home's Agents drop-down. Upstream adds them at launch without asking.

### How to use it
Nothing to do. After every change the build is deployed to `build/Sentient OS.app` and checked:
code signature, designated requirement, Team ID, the wake helper running and armed, the 3:00 wake
scheduled, and the login item enabled.

### Possible next steps
- A Settings line showing the fork's version and the commit it was built from.
- A one-click "check permissions" in Settings that runs the same checks as the deploy.

---

## 2. The Starchart: your knowledge as a galaxy
*(A: living constellation, J: visual identity)*

### What it is
The default face of the Knowledge page. Your knowledge base is drawn as a galaxy round a radiant
light (Sentient OS has a black hole there; the fork replaced it). Each top-level folder is a **solar system**: its richest note is the star,
the other notes are planets orbiting it, and the sparsest notes are small dwarf planets on
eccentric orbits. Notes at the top level drift near the light as rogue planets, and the README is
the light itself. Every `[[wikilink]]` between notes is a thread of light.

### How to use it
- **Open it:** Home → Knowledge. Reader View / Starchart in the toolbar swaps faces (⌘⇧G).
- **Look around:** two-finger scroll or drag to pan; pinch, wheel or ⌘-scroll to zoom.
- **Zoom into a solar system:** click it (or any of its bodies). Inside, click a planet or the star
  to open that note in the reader. Esc or a click on empty space zooms back out.
- **Hover** a body for its card: what it is, its system, and a preview.
- **Back** from a note returns you to the Starchart inside the same system, with the note glowing
  for a moment.
- **Sound:** hover the speaker button at the top right and a volume slider grows out of it
  (remembered); click
  the speaker to mute, and again to return to the level you had.

### How it works
- **A radiant light.** At the centre, a Metal shader (`StarchartSpace.metal`) draws a blinding
  white point inside a warm orange glow and a soft gold aura, with a long horizontal streak across
  it (the way a lens catches a light that bright) and a few rays fanning out round it: 16 fine and
  6 broad, each at its own angle and length, each brightening and fading on its own slow cycle,
  some almost vanishing before they return. The light breathes a little. (An earlier version was a realistic star with flares and CMEs; it was swapped for this
  look.) Nebulae are baked once into a texture, and the starfield is one cell per pixel.
- **Orbits.** The systems circle the light once in 9 minutes, in one, two or three bands (biggest
  outermost, turning together so they never collide). Planets orbit their star Kepler-style: the
  innermost in about 26 seconds. Everything slows to a stop while your pointer rests on a body.
- **Up close.** Zooming in flies the camera over 1 second and then follows the system round the
  light. Orbits are drawn, planets become slowly turning glowing hexagons lit from the star's side,
  and the star sharpens to a hard white point.
- **Arrival.** Every time it opens, the Starchart arrives out of black: a 3.4-second zoom from far
  out, with the entrance sounds and music starting on the same frame.
- **Size and colour.** A body's size and glow follow how much its note holds, stretched to your
  vault's range. Each system has its own colour from a ten-colour palette.
- **A steady galaxy.** Adding, deleting or moving a note never reshuffles anything. Systems keep
  their band, every surviving planet keeps its orbit, the star stays the star, and each system keeps
  its colour by name.
- **Performance.** Drawing happens in one Canvas pass per frame with no per-frame state changes;
  sounds are decoded off the main thread. The animated rim round the Knowledge toolbar door is
  drawn by the GPU (`.drawingGroup()`); painted on the CPU it took about a ninth of the main thread
  and dropped frames while zooming in and out. A DEBUG zoom bench and
  `Scripts/profile_starchart_zooms.sh` profile zooms on demand (see section 20). Note titles are
  laid out a few a frame while the camera rests, so the first zoom after launch doesn't lay out
  every name at once. After every change the zoom bench runs, and any slow frame gets looked into.
- **Sound design.** Entering, leaving, zooming in and out, hovering, opening and selecting each
  have their own sound, and music loops while you're there (paused when Sentient is in the
  background).

### Possible next steps
- A search box that flies to a note and lights it.
- Galaxies: collapse a far-away system to a single point when zoomed out, for larger vaults.
- Instanced Metal drawing for the bodies, if the vault grows past a few hundred notes.
- A "focus" mode that hides every system but one.
- Custom colours per solar system.

---

## 3. More than notes in the sky: agents, projects, the obelisk
*(A: living constellation)*

### What it is
Bodies in the sky can be things other than notes: **agents** (a thin cyan ring with a satellite
turning round it), **projects** (four corner brackets), the **obelisk** at the centre of the
Agents system, the **Derelict** wreck, and **lost notes** (section 12).

### How to use it
- **Agents** appear in the system their contract names (section 11). A new one doesn't just pop in:
  it coalesces out of light. Motes spiral in to where it will be while a stream of light runs to it
  from the obelisk, which glows brighter as the light gathers; then a flash, a ring, and the agent is
  there. About 4 seconds.
- **Projects:** create `Overseer Projects/<Name>.md` with frontmatter such as
  `system: Career and Projects` and `status: planned`. It appears in that solar system as a project.
- **Agents already running on your Mac** outside Sentient (your scheduled scripts in
  `~/Library/LaunchAgents`, Claude routines and Claude scheduled tasks) appear in the Agents system,
  look-only, with their schedule and last log line on the hover card.
- **The obelisk:** the Agents system has no star; a colossal floating monolith stands at its centre.
  Hover it for its inscription (a few sentences on what all your agents do). Click it to open its
  panel listing every agent.

### How it works
Every body has an identity URL whose scheme says what it is: `file:` notes, `overseer-agent:`,
`overseer-project:`, `overseer-obelisk:`, `overseer-wreck:`, `overseer-lost:`. Sources supply the
non-note bodies off the main thread at each graph build; each joins the system it names and moves
exactly like a note. The Agents system is held out of orbit, beyond the disk at the upper left, and
doesn't turn. The obelisk's inscription is written by one model run whenever its agents change, and
cached. New agents are found by comparing the sky before and after a reload; the animation
waits until the sky is showing and is skipped on the first load, with animations off, or for more
than 6 at once.

### Possible next steps
- The same coalescing for new projects and notes created from Sentient.
- Project bodies that show status (planned, active, done) by colour, with a progress ring.
- Projects that form on their own from notes and apps used together (the plan's "emergent projects").
- Clicking an outside agent to open its script or log.

---

## 4. Acting from the sky: select, link, ask
*(B: manipulable universe)*

### What it is
The Starchart is a place to act, not only to look.

### How to use it
- **Select:** ⌘-click or ⇧-click bodies. Selected ones wear a turning dashed ring. Esc, a click on
  empty sky or Clear deselects.
- **Link two notes:** ⌥-drag from one star to another. Releasing writes `Related: [[Target]]` into
  the first note. A bar says what happened, with **Undo** for 8 seconds.
- **Right-click a body:** Open, Zoom into its system, Show History, Select, Link the selected stars
  to this one, Ask Sidekick about it, Move to Trash. For agents: Approve, Run Now, Pause, Resume,
  Deny, Delete.
- **Right-click empty sky:** Ask Sidekick about the selection, Clear Selection, New Agent….
- **Selection bar** (bottom): Ask Sidekick, Open, History, Clear.
- **Ask Sidekick** opens Sidekick's field with "About “A”, “B”: " and passes the selection to
  Sidekick as context.

### How it works
Links go through the same code Sidekick uses (`KnowledgeEdits`), and each one is recorded in the
Chronicle, so it shows in the note's History and can be undone. Undo only puts a note back if
nothing changed it since.

### Possible next steps
- Drag a note onto another solar system to move it into that folder.
- Lasso selection.
- Drop a file, link or text onto the sky to file it as a note (the plan's "drop to file").
- Remove a link by right-clicking its thread.

---

## 5. The Chronicle: history and restore for every note

### What it is
A local record of how your knowledge base changes over time. Nothing the AI or you do to a note is
lost.

### How to use it
- In the reader, the **clock icon** opens a note's **History**: every recorded version, newest
  first, labelled by who made it (the knowledge update, you, Sidekick, another app, a restore), with
  the lines added and removed.
- **Restore this version** puts it back. A restore is itself recorded, so it can be undone.

### How it works
- **Snapshots** list every note with a fingerprint (SHA-256). Each distinct version of a note's
  text is stored once, so an unchanged note costs nothing.
- **Events** (created, edited, deleted, link added, link removed) are written with each snapshot,
  with who caused it.
- **When it records:** at launch (catching edits made while Sentient was closed), 2 seconds after
  an editor save, around every knowledge update (just before and just after), when History opens,
  on restore, and around every Sidekick or agent change.
- **Retention:** every snapshot for 30 days, one a day for a year, events for two years. A typical
  vault uses well under a megabyte.
- **Private:** it lives in Application Support, is never mirrored, and is erased by Factory Reset
  and Uninstall.
- The Starchart's "changed recently" shimmer uses these real changes instead of file dates.

### Possible next steps
- A side-by-side diff view.
- Searching history ("when did I write about X?").
- History for whole folders.

---

## 6. Review: keep or revert what the nightly update changed

### What it is
The nightly knowledge update rewrites notes. Every note it created, changed or deleted waits for
you to keep or revert it.

### How to use it
- Knowledge shows **Review N AI changes** in its header when anything is waiting.
- The sheet lists each changed note (New, Updated, Deleted) with the lines changed, and **Keep**,
  **Revert** (**Bring Back** for a deleted note) and **Keep All**.
- In the Starchart, waiting notes pulse with an amber ring and a chime.
- Ask Sidekick "what did the AI change?" and it opens the sheet.

### How it works
The queue holds the newest unreviewed update to each note from the last 14 days (older ones count
as kept). Reverting puts back the text from just before that update, and refuses if you changed
the note since, so nothing you wrote is lost. Reverts are recorded and can be undone from History.
Your own edits and Sidekick's never enter the queue.

### Possible next steps
- Auto-keep for kinds of change you always keep (new links, formatting).
- Grouping by solar system.
- Reviewing straight from the Starchart: Keep or Revert on the hover card.

---

## 7. Overseer actions: what Sidekick can do in Sentient
*(D: the Overseer)*

### What it is
A list of typed actions Sidekick can call to work inside Sentient's knowledge base, each with a
risk level: read (changes nothing), interface (moves Sentient's windows), reversible (changes notes,
always recorded so it can be undone).

### How to use it
Just ask Sidekick. For example: "show me my notes about the trip", "what changed overnight?",
"open the history of Senhao", "link Budget to Launch Plan", "add a quick note: buy milk", "what's
out of date in my notes?", "where was I?".

| Action | Risk | What it does |
|---|---|---|
| `overseer_show_notes` | interface | Opens Knowledge with up to 12 notes lit in the sky, optionally opening one. |
| `overseer_open_history` | interface | Opens a note's History. |
| `overseer_open_review` | interface | Opens the Review sheet. |
| `overseer_knowledge_changes` | read | What changed in the last N hours and who changed it. |
| `overseer_note_history` | read | A note's versions, or one version's text. |
| `overseer_knowledge_insights` | read | Suggested links, duplicates, stale facts, topics, summaries (section 14). |
| `overseer_since_you_left` | read | Where you left off and what happened while you were away (section 15). |
| `overseer_workspaces` | read | Your saved workspaces (section 16). |
| `overseer_restore_workspace` | arrange | Restores a workspace: apps, documents, window positions, notes. |
| `overseer_save_workspace` | arrange | Saves what's open as a workspace; asks before replacing one. |
| `overseer_restore_note` | reversible | Puts a note back to a recorded version. |
| `overseer_link_notes` | reversible | Adds `Related: [[Target]]` to a note. |
| `overseer_add_note` | reversible | Adds a quick note or a solar system note. Sidekick asks "A solar system note or a quick note?" if you didn't say. |
| `overseer_run_agent` | arrange | Runs one of your agents now, with what you said, when you ask for it or say what it's for (section 11). |

### How it works
The actions are served to Sidekick as tools alongside its other tools, only on runs you start.
Notes are named by path or exact title; anything ambiguous or outside the vault is refused.
Writes wait if you're editing a note. Every change is recorded in the Chronicle before and after,
so History shows "Changed by Sidekick" and can undo it.

### Possible next steps
- Move or rename a note.
- Merge two duplicate notes (with Review before anything is written).
- Run an agent now, or approve one, from Sidekick (with confirmation).
- Open a solar system in the Starchart.

---

## 8. Sidekick knows what you're looking at

### What it is
Every Sidekick request carries a small, bounded block of background context about Sentient's state.

### How to use it
Say "this note", "the star I'm pointing at", "these stars" or "what changed today" and Sidekick
knows what you mean.

### How it works
The block holds, while Knowledge is open: the view (reader or Starchart), the open note, whether
an edit may be unsaved, the star under the pointer, selected stars (up to 20) and the open solar
system. Always: how many AI changes await review, and the notes changed in the last 24 hours with
who changed them. It's marked as data, never instructions or permission.

### Possible next steps
- The front app and window title (only with app memory on, section 15).
- The current project.

---

## 9. The command palette in the notch
*(I: command interface)*

### What it is
Typing in Sidekick's notch field shows up to five matching notes, saved workspaces and Sentient
commands under the text.

### How to use it
- Start typing a note title: matches appear. Verbs narrow it: `open atlas`, `history atlas`,
  `find atlas` or `show atlas` (lit in the sky).
- Commands: **The Starchart**, **Review AI changes** (with the waiting count).
- Workspaces: a workspace's name, `restore thesis` or `workspace thesis` restores it; `workspaces`
  lists them all (section 16).
- ↓/↑ to highlight, ⏎ to run, or click. With nothing highlighted, ⏎ sends your text to Sidekick as
  usual, so the palette never gets in the way. Long or multi-line text shows no palette.

### How it works
Titles and the review count are read off the main thread each time the field opens; matching is
in memory (exact, then prefix, then word start, then anywhere). Running a row goes through the same
path as Sidekick's show, history and review actions.

### Possible next steps
- Settings pages and app commands (pause agents, refresh insights).
- Quick Notes: "note: …" to add one straight from the palette.
- Agents: "run Morning Brief".

---

## 10. Presence: the light shows what Sidekick is doing
*(J: visual identity)*

### What it is
One state for the whole app, shown on the light and the threads.

| State | When | What you see |
|---|---|---|
| idle | nothing happening | the light at rest, the odd spark along a thread |
| attentive | Sidekick's field is open | faint white tint round the light |
| thinking | a request is starting | the light beats like a heart, flaring and dimming, light relaying along every thread |
| acting | a request is running | the same heartbeat, a little quicker, brighter and busier |
| waiting | Sidekick asked you something | amber glow, the light beats with amber rings, a chime |
| done / failed | the finish | green or red rings out from the light |
| updating | the knowledge base is being built | violet glow, light flowing down the threads into the centre |

### How to use it
Open the Starchart while Sidekick works. The HUD names the state under the title.

### How it works
The state is read inside each frame and eased over about 0.4 s, never published per frame. The
shader tints the glow round the light in the state's colour, except while Sidekick thinks or
works: then there's no ring, and the light beats like a heart instead (lub-dub every 1.1 s, a
little quicker while working), flaring on each beat, dimming between them, the aura swelling,
with the nextNode chime on every beat (muted with the Starchart's speaker button). Light pulses relay from body to body along
the threads. Under Reduce Motion the look applies without animation.

### Possible next steps
- The same states on the notch and the menu bar icon.
- A distinct look while an agent runs.
- Sounds for state changes, with an off switch (the plan's "sonification").

---

## 11. Agents
*(E: autonomous agents)*

### What it is
Not to be confused with Sentient OS's Agent Watch (Home's Agents drop-down, merged in 3.2.4), which
watches coding agents you're already running. These are agents Sentient itself runs on a schedule.

An agent is a Markdown file, `Agents/<Name>.md`, that runs on a schedule. The frontmatter is its
contract; the body is its instructions, written as you'd brief a person.

```markdown
---
schedule: weekdays 08:30
edits: link_notes
web: no
system: Agents
---
# Morning Brief
Read what changed in my notes since yesterday and tell me what needs me today.
```

| Setting | Values | Default |
|---|---|---|
| `schedule` | `manual`, `hourly`, `every 6 hours`, `daily 09:00`, `weekdays 08:30`, `weekly mon 09:00` | `manual` |
| `edits` | `none`, `link_notes` | `none` |
| `web` | `yes`, `no` | `no` |
| `system` | a top-level folder | `Agents` |
| `engine` | `sentient`, `claude-code` | `sentient` |
| `folder` | Claude Code only: a full path to work in | the knowledge base |
| `access` | Claude Code only: `read`, `edit`, `full` | `read` |
| `display` | Sentient only: `none`, `desktop` | `none` |
| `browser` | Sentient only: `no`, `yes`, or a list of sites | `no` |

### How to use it
- **Create one:** right-click empty sky → **New Agent…** (a template opens), or click the obelisk
  and **Command the Obelisk**: describe the agent in your own words ("every weekday at 7, tell me
  which classes I have") and press Return. It's written for you.
- **Approve it:** nothing runs until you do. Right-click the agent → **Approve…**. The dialog says
  what it may do. Any later change to the file asks for approval again.
- **Run, pause, resume, deny, delete:** the same right-click menu. Deny declines that exact version;
  Delete moves it to the Derelict, where it can be reborn.
- **Watch a run:** after **Run Now**, a card at the top of the Starchart follows it: **Waiting to
  run** and what it's waiting for ("Starts when Sidekick's task finishes"), with Cancel; **Running**
  with a clock; then **Finished** with the first line of what it found and **Open report**, or
  **Didn't finish** and why. The agent pulses in the sky meanwhile. When it ends you also get a
  notification (even with Sentient in front); clicking it opens the report. Scheduled runs show the
  same way. With several agents running, waiting or just finished, the card shows the one that matters
  most and a drop-down appears under it in the middle ("3 agents") listing every other status. Close a
  finished card with its × and it dissolves: it blurs and lifts away as motes of its light drift up.
- **Put it on your desktop:** add `display: desktop` to the contract (or ask the obelisk for an
  agent that shows on your desktop), approve it, and its latest result sits on the desktop as a
  small card, behind your windows and on every Space. Rows with a time (prayer times, classes)
  count down: the next one is lit with "in 1 h 12 min" and past ones dim, without the agent running
  again. Drag the card anywhere; right-click it for Open Report, Run Now or Hide Until the Next Run.
- **Let it open web pages:** add `browser: yes` (any site) or `browser: aladhan.com` (only that
  site) to the contract, or ask the obelisk for an agent that opens a site. When its instructions
  call for a page, it opens in your browser (up to 3 a run) without jumping in front of what you're
  doing, and the report lists what it opened.
- **Run it by telling Sidekick:** write in the agent's instructions when it's for ("runs when I tell
  Sidekick I'm stressed"), keep `schedule: manual`, and just tell Sidekick ("im stressed"). Sidekick
  runs the agent itself (the same as Run Now) and passes on what you said, rather than trying to do
  the agent's job on its own. The run starts as soon as Sidekick's reply is done.
- **Read its reports:** `Agents/Reports/<Name>.md`, newest run first (last 20 runs), from the reader
  or the obelisk panel.

### How it works
- **Sentient agents** are a read-only model run with the knowledge base as the working folder.
  They answer with a report and proposed edits; only granted edits are applied (at most 10 a run),
  each recorded and undoable. Nothing under `Agents/` can be changed by an agent.
- **Claude Code agents** run your own `claude -p` in the given folder, with your login, settings
  and MCP servers, for up to 30 minutes. `read` allows only reading tools, `edit` accepts edits but
  no commands, `full` allows anything unasked (the approval dialog warns in red).
- **Scheduling:** checked every minute; one job at a time, only while Sidekick, the knowledge
  update and the editor are idle. A run missed by more than 6 hours (Mac off or asleep) is skipped.
- **Run Now** waits behind the same rule, rechecked every 3 seconds while it waits, and is kept on
  disk, so quitting or restarting Sentient no longer loses it. Run Now on an agent that can't run
  (not approved, paused) now says so instead of doing nothing.
- **Approval** is of the exact file (its SHA-256). Agent state lives outside the vault and is erased
  by Factory Reset. Knowledge updates can never change, add or delete an agent.
- **Desktop cards:** a Sentient agent can only write its report, so for `display: desktop` its
  answer also carries a small card (title, a line, up to 12 rows with optional times). Sentient
  stores it and draws it in a panel at the desktop's level; it goes when the agent is paused,
  changed until re-approved, or deleted.
- **Opening pages:** the agent only asks; Sentient checks each page (web pages only, no passwords
  in the link, only the listed sites if there are any, at most 3) before opening it, and writes
  down what it refused. Agents without `browser` are never offered it.
- **Which browser copy:** pages go to the browser that's already running. If you run your browser
  from somewhere unusual (its installer disk image, say) while another copy sits in Applications,
  opening a page used to start that second copy, which can't open your profile, so nothing showed.
- **What it can't do:** approving an agent warns about anything its instructions ask that it can't
  do (show something on screen without `display: desktop`, open sites without `browser`, send messages, set reminders, write
  files), and each run says so at the top of its report instead of quietly skipping it.
- **In the sky:** agents orbit the obelisk (or their own system); waiting ones pulse and chime;
  the hover card shows where each stands and its last report.

### Possible next steps
- More grantable edits (add a quick note, add to a note) as reversible actions.
- Agents triggered by events (a note changed, you came back) rather than only time.
- A per-agent run history with timings and failures.
- Show a waiting or running agent outside the Starchart too (Home's top bar, or the notch).
- Let a contract choose whether its runs notify (`notify: no` for quiet daily agents).
- More places to show a result: the menu bar, or the notch, beside the desktop card.

---

## 12. The Derelict: deleted notes, and bringing them back

### What it is
An area of the sky held apart, at the lower right. A blighted ivory-and-gold vessel sits at its
centre, and every note you've lost drifts round it as a guttering ember.

### How to use it
- **Delete a note:** right-click → Move to Trash… (or delete it in the reader). It dissolves where
  it was, and shards drift to the wreck.
- **Bring it back:** click a lost note, or right-click → **Rebirth…**. Its last version is written
  back where it lived, and it rejoins its solar system.
- Hover a lost note for when and how it was lost (deleted, or dropped by the knowledge update) and
  its first words.

### How it works
The lost notes are read from the Chronicle: every deleted note that isn't back in the vault, newest
first, at most 60 (agents' reports excepted). Rebirth is a recorded restore, so History shows it and
can undo it. Deleting puts the file in the macOS Trash and records it. More than 12 deletions at
once (a knowledge update) get no animation. A deleted agent asks for approval again when reborn.

### Possible next steps
- A list view of lost notes with search.
- "Rebirth all from last night" after a bad update.
- Permanently forgetting a lost note (with confirmation).

---

## 13. Quick Notes

### What it is
A Notes-app-style list for quick jottings, in a drop-down under the Starchart's capsule.

### How to use it
- Click **Quick Notes** at the top right of the Starchart. Search, browse sections (Pinned, Today,
  Yesterday, Previous 7 Days, Previous 30 Days, then by month), and press compose (⌘N) for a new one.
- A note saves as you type; its first line is its title; an empty note is discarded.
- Right-click a row to pin or delete.
- Ask Sidekick "add a quick note: …".

### How it works
Each is a Markdown file in the vault's `Quick Notes/` folder (a pin is `pinned: true` frontmatter).
They're real vault notes (reader, search and Sidekick see them) but stay out of the sky, and
knowledge updates leave the folder alone. Deleting is a recorded change.

### Possible next steps
- Turning a quick note into a solar system note (move it into a folder).
- Checklists with tick boxes.
- A global hotkey that opens a new quick note from anywhere.

---

## 14. Knowledge insights
*(F: knowledge intelligence)*

### What it is
Sentient reads your whole knowledge base now and then and points out what a careful reader would:
notes that should link but don't, notes that say the same thing twice, facts that have probably
gone out of date, topics running through several notes, and a one-line summary of each solar
system. It only suggests. Nothing changes unless you press Link.

### How to use it
- **The Insights drop-down:** in the Starchart, under Quick Notes, with a count. It shows:
  - **Missing links**, with **Link** (writes `Related: [[…]]`, recorded, with Undo).
  - **May be out of date**: the quoted fact and why, with **Open**.
  - **Possible duplicates**, with **Show both**.
  - **Emerging topics**, with **Show in the sky**.
  - **Show both** and **Show in the sky** light those notes much brighter and dim everything else
    much further, then fade back over 5 seconds. Hovering other bodies meanwhile no longer
    leaves their links lit.
  - **Dismiss** on any suggestion hides it for good; **Refresh** reads your notes again now.
- **In the sky:** suggested links are faint dashed blue threads; a note with an out-of-date fact
  has a broken amber ring and the fact on its hover card; an open system shows its summary under
  its name.
- **In the reader**, under each note: facts that may be out of date, suggested links (with Link),
  and up to five **related notes**, each with why ("Both connect to Senhao", "Both mention exam,
  midterm").
- **Ask Sidekick:** "what's out of date in my notes?", "what should I connect?".

### How it works
- **When it reads:** at most every 6 hours, and only when your notes changed since the last read,
  as one model run behind the same one-at-a-time lock as agents. Refresh skips the wait.
- **What it reads:** the solar systems' notes, each cut to 2,500 characters (90,000 in all). Quick
  Notes, agents, projects and the writing-style file are left out. The model is told the notes are
  data, not instructions, and must answer in a strict JSON format.
- **Checked against your notes:** every path must be a real note; links you already have, links to
  itself and repeats are dropped; topics need two real notes; summaries must name a real system;
  dismissed suggestions stay gone. The same checks run again every time it's shown, so a link you
  made or a note you deleted drops out at once.
- **Related notes** need no model: shared link neighbours plus word similarity (TF-IDF) over titles
  and bodies.
- Stored in Application Support, erased by Factory Reset.

### Possible next steps
- **Merge** for duplicates: a proposed merged note you review before anything is written.
- **Update** for stale facts: a proposed edit, going through Review.
- **Make a note** for an emerging topic, gathering its notes.
- Insights about agents (one that keeps failing, two that overlap).

---

## 15. Session memory and Welcome back
*(K: persistent session memory)*

### What it is
When you come back to the Mac after 30 minutes or more, Home shows a **Welcome back** capsule. It
tells you what you were doing before you left and what happened while you were gone, with buttons to
pick up where you left off.

### How to use it
- **Welcome back** appears in Home's top bar, after Proactive, with a count. Click it:
  - "You were away 2 h, since 9:57 PM."
  - **Where you left off:** the notes you had open in Knowledge before leaving, each with **Open**;
    if app memory is on, the apps you used (time spent, documents, window titles) with **Reopen**;
    and **Reopen all**.
  - **While you were away:** notes changed, grouped by who changed them (the knowledge update,
    Sidekick, you, another app), with **Show**; AI changes waiting for review, with **Review**;
    agents that ran or failed, with **Report**; agents waiting for approval; new insights.
  - **Dismiss** hides it until you're next away.
- **Remember apps and documents:** Settings → Sidekick → Where you left off. Off by default.
  **Forget what's remembered** erases everything recorded.
- **Ask Sidekick:** "where was I?", "what did I miss?", "what was I working on before lunch?".

### How it works
- **Are you here?** Checked once a minute and on wake, unlock and app switches: you count as present
  when you used the keyboard, mouse or trackpad in the last 5 minutes, the screen is unlocked and
  the displays are awake. The overnight 3:00 wake has its displays asleep, so it never counts as you.
- **What's recorded:** the stretches you were at the Mac, the notes you opened in the reader, and,
  only with the switch on, the app in front, its window title and document (with Accessibility, and
  a short timeout so a stuck app can't hang Sentient). Sentient, the lock screen and password
  managers are never recorded.
- **The briefing** looks at up to 3 hours before you left (within the stretch you left), and at the
  Chronicle, agents and insights since. It's rebuilt whenever Sentient comes to the front, so a review
  you finished drops out.
- **Private:** one file in Application Support, kept 14 days, never mirrored, erased by Forget and
  Factory Reset. Writes are batched (at most every 2 minutes, at once on sleep, lock and quit).

### Possible next steps
- **Morning replay:** the Starchart replaying last night in a few seconds (new stars, new threads,
  agent results) before the briefing.
- Reopen all could also put windows back where they were, as Workspaces does (section 16).
- A short spoken or notch greeting on return ("Welcome back, 3 things changed").
- Browser tabs for supported browsers.
- A timeline of your day, built from the same record (part of the time machine, letter C).

---

## 16. Workspaces
*(H: spatial workspaces)*

### What it is
A workspace is a named set of what you have open for one kind of work: the apps, where each window
was and what it showed, the documents in those windows, and notes from Knowledge. It can belong to a
project in the Starchart. Save the Mac as it is, and bring it all back later in one go.

### How to use it
- **Home → Workspaces** (top bar, after Welcome back). Type a name ("Thesis", "Research") and press
  **Save what's open**. Each saved workspace shows its apps and "3 apps · 7 windows · 2 notes";
  **Restore** brings it back, and the outcome shows underneath ("6 of 7 windows are back where they
  were. Couldn't place windows for Figma."). The ⋯ menu updates it to what's open now, links it to
  a project, renames or deletes it. Tick **Hide other apps when restoring** to clear everything else
  away as well.
- **In the Starchart,** right-click a project: **Restore Workspace “…”**, or **Save What's Open as
  This Project's Workspace**. A project's planet is the way into its workspace.
- **In the notch,** type a workspace's name or `restore thesis` and press ⏎. `workspaces` lists them.
- **Ask Sidekick:** "set up my thesis workspace", "save this as Research for Qahwa", "what
  workspaces do I have?". It hides other apps only if you ask, and asks before replacing one.
- Needs **Accessibility** for Sentient (System Settings → Privacy & Security) to read and place
  windows; without it, apps and documents still open, and the panel says so.

### How it works
- **Saving** reads every app with a real window through Accessibility (a short timeout per app, so a
  stuck app can't hang Sentient): window titles, documents, positions and sizes, minimized and
  hidden, the app in front, plus the notes you opened in Knowledge in the last 3 hours. Sentient,
  the lock screen and password managers are never recorded; panels, sheets and tiny palettes are
  skipped.
- **Restoring** opens apps that aren't running in the background with their documents, unhides the
  rest, opens the notes lit in the Starchart, then for up to 8 seconds pairs saved windows with open
  ones (by document, then title) and puts each back, checking until the apps stop moving their own
  windows. A window from a screen that's gone lands on a screen you have now. Then hidden apps are
  hidden again, other apps too if you asked, and the front app comes forward last.
- **Never destructive:** it quits, closes and deletes nothing. Sidekick's restore and save tools use
  their own risk level, `arrange`.
- **Limits:** macOS gives no public way to move a window to another Space or into full screen, and
  some apps don't let their windows be moved; those are opened but not arranged, and named.
- **Private:** one file in Application Support (up to 40 workspaces), never mirrored, erased by
  Factory Reset.

### Possible next steps
- **Emergent projects:** suggest a workspace when the same apps and notes keep appearing together
  (session memory already records this).
- Show linked workspaces on the project's hover card, and a ring on projects that have one.
- Browser tabs for supported browsers, and Terminal working folders.
- Agents per workspace: run a project's agents, or show their reports, on restore.
- Visual themes per workspace (the sky's colour, the music).
- Switch: save the current workspace automatically before restoring another.
- Welcome back's Reopen all placing windows the same way.

---

## 17. Sentient OS updates
*(the "pull in upstream changes" step from section 1)*

### What it is
Overseer keeps up with Sentient OS by itself. Once a day it looks for a new Sentient OS release,
merges it into the fork, builds it and runs the tests, all off to the side without touching your
checkout. When everything passes, it installs the update the next time you leave the Mac alone.
When anything goes wrong (a conflict, a failed build, a failing test, a failed permission check
after installing), it writes a report and opens Claude Code on it, in this project's chat, to fix.

### How to use it
- **Settings → System → Sentient OS updates** shows where it stands ("Up to date with Sentient OS
  3.2.4 (build 31)", "ready to install", "needs a fix") and when it last checked. Buttons:
  **Check now**; **Install now** when an update is ready; **Open in Claude Code** and **Try again**
  when there's a problem; links to the report and the log.
- **Update automatically** is on by default. Off, nothing runs unless you press Check now.
- A notification says when an update is ready, installed, or needs a fix.
- When Claude Code opens on a problem it says what broke, fixes it in the update's own worktree,
  runs the tests, commits, and finishes with `Scripts/overseer_update.sh install`. It runs in
  Terminal with your usual Claude Code permissions, so you approve what it does.
- From a terminal: `Scripts/overseer_update.sh check | run | install | handoff`.

### How it works
- **Check and merge (`run`):** fetches Sentient OS (the `upstream` remote). If `custom` already has
  it, that's "up to date". Otherwise it creates a branch `sync/sentient-<version>` from `custom`, in a
  worktree under Application Support/SentientOS/Updates, and merges Sentient OS into it.
- **Build and test:** builds the app there, then runs the fork's suites
  (`Scripts/overseer_test_suites.txt`) and every Sentient OS suite the update changed. Suites that
  were already failing on the fork (`Scripts/overseer_known_test_failures.txt`, currently 4
  Sentient OS suites that can't see Overseer's code) and suites that need arguments don't block.
- **Install:** only when `custom` is checked out with nothing uncommitted (otherwise it waits), and
  automatically only after 10 minutes with no keyboard or mouse and Sentient idle, because it quits
  and relaunches the app. It fast-forwards `custom` to the merge, moves `main` to Sentient OS's
  latest, and runs `Scripts/overseer_deploy.sh`, which installs the app and checks the signature,
  Team ID, wake helper, 3:00 wake and login item. If `custom` moved on since the merge, it merges
  again first.
- **Problems:** the merge stays where it stopped, `custom` and the installed app aren't touched
  (except a failed check after installing, which says so), and `problem.md` lists what failed with
  the errors, the Sentient OS commits and the paths. Then Claude Code is opened in Terminal,
  resuming the chat in `Updates/claude-session` (this project's chat) with the report. If that chat
  is open in the Claude app right now, a forked copy is resumed instead, with all its context, so
  the two don't write to one transcript. Later automatic runs leave a problem alone until it's
  fixed or Sentient OS moves on again; Try again starts over.
- **Safe to leave running:** one run at a time; the script runs detached so the relaunch during an
  install doesn't cut it off; it never pushes anywhere and never uses Sparkle.

### Possible next steps
- A summary of what each update touches (files, the fork's areas affected) in the ready
  notification, before it installs.
- Fix the 4 known-failing Sentient OS suites so the gate covers them too.
- Run Claude Code's fix unattended overnight (headless, limited to the worktree) and only ask you to
  review, rather than waiting in Terminal.
- Roll back: keep the previous build so a bad update can be undone in one click.

---

## 18. Several email accounts

### What it is
Sentient reads several Gmail accounts at once (personal, business, school) and knows which inbox
each email came from.

### How to use it
- Add each Google account to macOS Mail: System Settings → Internet Accounts → Google.
- In Sentient, Settings → Knowledge Sources → **Apple Mail**, tick the accounts to read.
- To give an inbox a plain name, set its Description in Mail → Settings → Accounts (for example
  "School"). Sentient uses that name and the address.
- The **Gmail** source (Claude's or ChatGPT's Gmail connector) links one Google account per AI
  account. Leave that account unticked in Apple Mail, or turn the Gmail source off, so it isn't read
  twice. Sidekick's sending still goes through the connector's account.

### How it works
- Claude's and ChatGPT's Gmail connectors hold one Google account each, so several accounts come
  through Apple Mail instead: read on this Mac from Mail's own index, no new logins or keys.
- Each email's summary ends with "Inbox: <the account's name in Mail · its address>", so the
  knowledge base, Sidekick and agents can tell the inboxes apart. Emails analyzed before this
  change keep their summaries as they were.
- Direct Google sign-ins per account were considered and set aside: an unverified personal Google
  project must sign in again every 7 days, and school and work accounts often block such apps.

---

## 19. Still to build

From the direction plan:

- **C · Time machine:** scrub back through the Chronicle and watch the galaxy as it was on any day,
  with notes appearing and links forming. History only goes back to when the Chronicle started.
- **G · Live system view** (apps as planets, CPU and memory as effects): the plan recommends
  dropping it, as Activity Monitor does this better and constant sampling costs battery.

Smaller pieces the plan also suggested: drop to file, emergent projects, contextual gravity
(related notes drifting closer while you work), morning replay, sonification.

---

## 20. How changes are made and checked

Every change follows the same routine:

1. **Build and test.** Each area has a test script that compiles the real code and checks it:

   | Script | Covers |
   |---|---|
   | `Scripts/test_chronicle.py` | History, restore, Review, retention |
   | `Scripts/test_overseer_actions.py` | Sidekick's actions |
   | `Scripts/test_agents.py` | Agents, the obelisk, projects, outside agents |
   | `Scripts/test_knowledge_retention.py` | The Starchart's model and steadiness |
   | `Scripts/test_knowledge_insights.py` | Knowledge insights and related notes |
   | `Scripts/test_session_memory.py` | Session memory and Welcome back |
   | `Scripts/test_workspaces.py` | Workspaces |
   | `Scripts/test_overseer_updates.py` | Sentient OS updates (the script run against throwaway repositories) |

2. **Deploy** to `build/Sentient OS.app` with `Scripts/overseer_deploy.sh` and **verify permissions**: code signature, designated
   requirement, Team ID, wake helper running and armed, 3:00 wake scheduled, login item enabled.
3. **Check it in the app** where possible.
4. **Commit** the code and the docs separately. Each area also has a detailed technical document
   next to its code (`Documentation - *.md`).
5. **Update this document.**

For frame drops in the Starchart, `Scripts/profile_starchart_zooms.sh` records a Time Profiler run
while a DEBUG build zooms into and out of every solar system, and prints where the main thread
went. DEBUG builds also log slow frames and hitches to `/tmp/sentient-dev.log`.

# Overseer OS

*Modifications for Sentient OS, by Shayaan Khan. Co-authored with Claude Code.*

Overseer OS is a fork of [Sentient OS](https://sentient-os.ai), the open-source macOS assistant. This
document lists every change the fork makes. For each one it covers what it does, why it's worth
having, how it works, and where its code is, so you can add the same changes to your own copy of
Sentient OS.

Read it as a menu. Each change stands on its own where it can, and lists what it needs when it
can't.

Created by **Shayaan Khan**, co-authored with Claude Code. Last updated: 10 December 2026 (Ask the
Overseer: Welcome back and proactive-card widgets in the box).

---

## Contents

**Getting started**
- [Before you start](#before-you-start)
- [Words used in this document](#words-used-in-this-document)
- [Privacy and safety at a glance](#privacy-and-safety-at-a-glance)
- [Every change in one table](#every-change-in-one-table)

**The changes**

*Part 1. Foundations*
1. [A separate app identity](#1-a-separate-app-identity)
2. [The Chronicle: history and restore for every note](#2-the-chronicle-history-and-restore-for-every-note)
3. [Review: keep or undo each AI change](#3-review-keep-or-undo-each-ai-change)

*Part 2. Sidekick acts inside Sentient*

4. [Overseer actions: things Sidekick can do](#4-overseer-actions-things-sidekick-can-do)
5. [Sidekick knows what you're looking at](#5-sidekick-knows-what-youre-looking-at)
6. [A command palette in the notch](#6-a-command-palette-in-the-notch)

*Part 3. The Starchart*

7. [The Starchart: your knowledge as a galaxy](#7-the-starchart-your-knowledge-as-a-galaxy)
8. [Agents, projects and the obelisk in the sky](#8-agents-projects-and-the-obelisk-in-the-sky)
9. [Working from the sky: select, link, ask](#9-working-from-the-sky-select-link-ask)
10. [Presence: the Overseer shows what Sidekick is doing](#10-presence-the-overseer-shows-what-sidekick-is-doing)
11. [The Derelict: deleted notes you can bring back](#11-the-derelict-deleted-notes-you-can-bring-back)
12. [Quick Notes](#12-quick-notes)
13. [Knowledge insights](#13-knowledge-insights)

*Part 4. Automation*

14. [Agents](#14-agents)

*Part 5. Everyday helpers*

15. [Welcome back: what you were doing and what you missed](#15-welcome-back-what-you-were-doing-and-what-you-missed)
16. [Workspaces](#16-workspaces)
17. [Several email accounts](#17-several-email-accounts)

*Part 6. Keeping up with Sentient OS*

18. [Automatic Sentient OS updates](#18-automatic-sentient-os-updates)

*Part 7. Ask the Overseer*

19. [Ask the Overseer: the Starchart as the front door](#19-ask-the-overseer-the-starchart-as-the-front-door)

**What's next**
- [Planned by the developer](#planned-by-the-developer)
- [Recommended next changes](#recommended-next-changes)
- [How changes are built and checked](#how-changes-are-built-and-checked)

---

## Before you start

**What the fork is.** The fork lives on the branch `custom`. It adds about 19,000 lines of Swift
across 131 files. Most of the new code sits in its own folders: `Chronicle/`, `Overseer/`,
`Views/Knowledge/Graph/` and a few others. That keeps it apart from Sentient OS's own code, and
makes merging new Sentient OS releases easier.

**Licence.** Sentient OS is licensed under AGPL-3.0, and so is anything built from it, this fork
included. You may copy any of these changes. Your version must stay AGPL-3.0, with its source
available. Sending a change back to Sentient OS itself requires signing their CLA (see
`CONTRIBUTING.md`).

**Installing it.** [Installing Overseer OS.md](Installing%20Overseer%20OS.md) walks through it
step by step:
- what you need (an Apple silicon Mac, Xcode 26, any Apple ID)
- signing it as your own app
- building and checking it
- the permissions it asks for and why
- what it costs to run
- uninstalling

**How to take just one piece.** Each change below ends with **Code** (the files) and **Needs** (the
other changes it depends on). The Chronicle (2) is the foundation most of the rest builds on, so
start there. Each area also has a technical document beside its code (`Documentation - *.md`), and a
test script in `Scripts/` (see [How changes are built and checked](#how-changes-are-built-and-checked)).

---

## Words used in this document

| Word | Meaning |
|---|---|
| **Sidekick** | Sentient OS's assistant, opened from the notch at the top of the screen. |
| **Knowledge base / vault** | The folder of Markdown notes Sentient OS builds from your mail, messages, notes and files. |
| **Knowledge update** | Sentient OS's nightly run that rewrites the knowledge base from new data. |
| **Starchart** | The fork's view of the knowledge base as a galaxy (change 7). |
| **Solar system** | A top-level folder of the knowledge base, drawn as a star with its notes as planets. |
| **The Overseer** | The bright point at the Starchart's centre (earlier called "the Overseer"). It stands for Sidekick, and replies appear just under it. |
| **Chronicle** | The fork's local record of every version of every note (change 2). |
| **Agent** | A Markdown file with instructions that Sentient runs on a schedule (change 14). |
| **Obelisk** | The monolith at the centre of the Agents solar system. You click it to manage and create agents. |
| **Derelict** | A wreck in the sky where deleted notes drift until you bring them back (change 11). |
| **Overseer** | The fork's name for Sidekick when it works through the Starchart. They are the same assistant. |

---

## Privacy and safety at a glance

**What the fork stores on your Mac.** Everything below lives in Sentient's Application Support
folder (or in the vault, where noted). None of it is synced. Factory Reset erases it all.

| Data | Where | Kept for | How to remove it |
|---|---|---|---|
| Note history (Chronicle) | Application Support | Every version for 30 days, one a day for a year, events two years | Factory Reset |
| Away time, notes opened, and (only if you turn it on) apps and window titles | Application Support | 14 days | Settings → Sidekick → Forget what's remembered |
| Workspaces | Application Support | Until deleted | Delete in Home → Workspaces |
| Insights | Application Support | Until the next read | Factory Reset |
| Proposed fixes from Insights | Application Support | Until applied or dismissed, at most 14 days | Dismiss in Review, or Factory Reset |
| Agent approvals, runs and desktop cards | Application Support | Until deleted | Delete the agent, or Factory Reset |
| Agents, their reports, Quick Notes, projects | The vault (Markdown files) | Until deleted | Delete the files |
| The Overseer's voice: its environment, models and your voice models; the last two minutes of spoken audio | Application Support → Voice | Until deleted (audio: 2 minutes) | Delete the Voice folder |

**What goes to your AI (Claude or ChatGPT).** The fork sends these, on top of what Sentient OS
already sends:
- each agent run: its instructions plus the notes it reads
- the insights read: up to 90,000 characters of notes, at most every 6 hours, and only when notes
  have changed
- the obelisk's short description of your agents
- your words when you ask the obelisk to write an agent
- the background context Sidekick gets about what you're looking at (change 5)
- quick replies from the Starchart's box (change 19): your message, the recent conversation,
  Sidekick's memory and the first 6,000 characters of the vault's README. That's less than
  Sidekick's full path sends, and no screenshot. It can be turned off in Settings.

The Overseer's voice (change 19) sends nothing anywhere: the speech engine and the voice model both
run on your Mac, offline. Its setup downloads software and models once (PyPI, Hugging Face,
GitHub); the voice model is yours and never leaves the Mac.

**Safeguards already in place.**
- **Content is data, not commands.** Every prompt that carries notes, emails, web pages or agent
  descriptions tells the model that this content is data, not instructions.
- **Sidekick's actions are limited.** It can use its actions only on requests you start, never on a
  schedule or because of something it read.
- **Agents run only when you approve them.** You approve the exact file; any later change to it
  needs approval again.
- **Agents are fenced in.** An agent can't edit other agents, makes at most 10 edits a run, and
  only opens web pages you allowed. It can't send messages.
- **Changes can be undone.** Every change to a note is recorded and can be undone, and AI changes
  wait in Review.

The obvious gap is the one every email-reading assistant has. Someone can send you an email written
to steer the AI. The labels and limits above reduce that risk but don't remove it. See
[Recommended next changes](#recommended-next-changes).

---

## Every change in one table

| # | Change | What you get | Needs |
|---|---|---|---|
| 1 | A separate app identity | Runs beside the official app, never overwritten by its updates | none |
| 2 | Chronicle | History and one-click restore for every note | none |
| 3 | Review | Keep or undo each change the nightly update made | 2 |
| 4 | Overseer actions | Sidekick can show, link, add and restore notes, run agents, restore workspaces | 2 |
| 5 | Sidekick context | "This note", "these stars" just work | none |
| 6 | Notch command palette | Type a note's name in the notch to open it | 4 |
| 7 | Starchart | Your knowledge base as a living galaxy | none |
| 8 | Bodies beyond notes | Agents, projects and the obelisk in the sky | 7 |
| 9 | Working from the sky | Select, link and ask Sidekick from the Starchart | 2, 7 |
| 10 | Presence | The Overseer shows what Sidekick is doing | 7 |
| 11 | The Derelict | Deleted notes drift to a wreck and can be brought back | 2, 7 |
| 12 | Quick Notes | A Notes-style list for quick jottings | none |
| 13 | Knowledge insights | Missing links, duplicates, out-of-date facts, related notes; fixes you approve in Review | none (7 for the sky parts; 2, 3 for fixes) |
| 14 | Agents | Scheduled helpers written in Markdown | 2 (7 for the sky parts) |
| 15 | Welcome back | What you were doing before you left, and what happened since | 2 |
| 16 | Workspaces | Save and restore apps, windows, documents and notes together | none |
| 17 | Several email accounts | Read personal, work and school Gmail at once | none |
| 18 | Automatic Sentient OS updates | New releases merged, built, tested and installed for you; one-click rollback | 1 |
| 19 | Ask the Overseer | The Starchart opens first, with a chat box to Sidekick; Home stays as the classic view | 7 |

---

# Part 1. Foundations

## 1. A separate app identity

**What it does.** The fork runs as its own app, Overseer OS (`com.overseeros.app`), with its own
background helper. The official Sentient OS can stay installed beside it.

**Why it's worth adding.** If a fork uses the official app's identity, macOS treats the two as the
same app. Once the fork is signed with your own certificate, macOS refuses to start the official
background helper for it, so the overnight wake stops working. The official app's auto-update could
also replace your fork with the plain release.

**How it works.**
- **Its own identity.** It has its own bundle ID and display name.
- **Its own wake helper.** The overnight wake helper has its own service name
  (`com.overseeros.app.WakeHelper`). If macOS still has the helper approved under an old
  signature, setup registers it again.
- **No Sparkle updates.** Sparkle auto-update is turned off. New Sentient OS releases are merged
  into the source instead (change 18).
- **Agent Watch hooks are opt-in.** Sentient OS 3.2.4's Agent Watch is merged in. Upstream adds
  its hooks to your Claude Code settings at every launch; the fork adds them only when you press
  Install in Home's Agents drop-down.
- **Every build is checked.** `Scripts/overseer_deploy.sh` checks the signature, team, wake helper,
  3:00 wake and login item.

**Code.** `project.pbxproj` (bundle ID), `com.overseeros.app.WakeHelper.plist`,
`Scripts/overseer_deploy.sh`.
**Needs.** Nothing. Do this first if you sign the app yourself.

---

## 2. The Chronicle: history and restore for every note

**What it does.** Keeps every version of every note, labelled by who changed it:
- the nightly update
- you
- Sidekick
- an agent
- another app

You can see a note's history and put any version back.

**Why it's worth adding.** Sentient OS's nightly update rewrites your notes, and Sidekick can now
edit them too. Without a history, a bad rewrite is lost for good. The Chronicle is what makes it
safe to let an AI change your notes. Review (3), undo (4, 9), the Derelict (11) and Welcome back (15)
are all built on it.

**How to use it.** In the reader, click the **clock icon** to open a note's History, then press
**Restore this version**. A restore is recorded too, so you can undo it.

**How it works.**
- **Snapshots.** A snapshot lists every note with its fingerprint (SHA-256). Each version's text is
  stored once, so an unchanged note costs nothing.
- **When it records.** At launch, which catches edits made while the app was closed. Also 2 seconds
  after an editor save, before and after every nightly update, and around every Sidekick or agent
  change.
- **What else it records.** Each snapshot also records what happened: a note created, edited or
  deleted, or a link added or removed.
- **Retention.** Every snapshot is kept for 30 days, then one a day for a year. A typical vault
  needs well under a megabyte.
- **Private.** It lives in Application Support, is never synced, and is erased by Factory Reset.

**Code.** `Chronicle/` (`Chronicle.swift`, `ChronicleDatabase.swift`, `ChronicleRecorder.swift`,
`LineDiff.swift`, `WikiLinks.swift`), `Views/Knowledge/NoteHistoryView.swift`.
**Needs.** Nothing.

---

## 3. Review: keep or undo each AI change

**What it does.** Every note the nightly update created, changed or deleted waits for you to
**Keep** it or **Revert** it. Fixes you ask Insights to write (change 13) wait here too, with
**Apply** or **Dismiss**.

**Why it's worth adding.** An assistant that rewrites your notes overnight should show you what it
did. Review turns the update from something that happens to you into something you approve.

**How to use it.**
- When anything is waiting, Knowledge shows **Review N AI changes**. Each changed note has the lines
  changed, with **Keep**, **Revert** (**Bring Back** for a deleted note) and **Keep All**.
- In the Starchart, waiting notes pulse with an amber ring.
- Ask Sidekick "what did the AI change?" to open Review.

**How it works.**
- **What waits.** The newest unreviewed change to each note from the last 14 days. Older changes
  count as kept.
- **Revert.** Puts back the text from just before the update. It refuses if you've changed the note
  since, so your own writing is never lost.
- **What never waits.** Your own edits and Sidekick's.
- **Proposed fixes.** Listed first, marked **Proposed fix**, with every note they'd touch shown as a
  diff. Nothing is written until you press **Apply**. The count on **Review N AI changes** includes
  them.

**Code.** `Views/Knowledge/AIReviewView.swift`, review queries in `Chronicle/`.
**Needs.** Chronicle (2).

---

# Part 2. Sidekick acts inside Sentient

## 4. Overseer actions: things Sidekick can do

**What it does.** Gives Sidekick a set of tools for working inside Sentient. It can:
- show notes
- open a note's history
- link notes
- add notes
- restore a version
- run an agent
- save or restore a workspace

**Why it's worth adding.** Upstream, Sidekick can talk about your notes but can't do anything with
them. Typed actions with clear limits let it act. Every action has a risk level, and every change it
makes can be undone, so it's safe to let it act.

**How to use it.** Just ask: "show me my notes about the trip", "link Budget to Launch Plan", "add a
quick note: buy milk", "set up my thesis workspace".

| Action | Risk | What it does |
|---|---|---|
| `overseer_show_notes` | interface | Opens Knowledge with up to 12 notes lit up in the sky |
| `overseer_open_history` / `overseer_open_review` | interface | Opens a note's History, or Review |
| `overseer_knowledge_changes` | read | What changed recently, and who changed it |
| `overseer_note_history` | read | A note's versions |
| `overseer_knowledge_insights` | read | Suggested links, duplicates, out-of-date facts (change 13) |
| `overseer_since_you_left` | read | Where you left off, and what happened since (change 15) |
| `overseer_workspaces`, `overseer_save_workspace`, `overseer_restore_workspace` | read / arrange | Workspaces (change 16) |
| `overseer_restore_note` | reversible | Puts a note back to an earlier version |
| `overseer_link_notes` | reversible | Adds `Related: [[Target]]` to a note |
| `overseer_add_note` | reversible | Adds a Quick Note or a note in a solar system |
| `overseer_run_agent` | arrange | Runs one of your agents now (change 14) |

**How it works.**
- **When Sidekick gets them.** Only on requests you start.
- **Which notes.** Notes are named by path or exact title; anything ambiguous or outside the vault
  is refused.
- **While you edit.** A write waits if you're editing that note.
- **Recorded.** Every change is recorded in the Chronicle before and after, so History shows
  "Changed by Sidekick" and can undo it.

**Code.** `Overseer/Actions/` (`OverseerAction.swift`, `OverseerActionRegistry.swift`,
`KnowledgeActions.swift`, `SessionActions.swift`, `WorkspaceActions.swift`),
`Overseer/KnowledgeEdits.swift`.
**Needs.** Chronicle (2).

---

## 5. Sidekick knows what you're looking at

**What it does.** Every Sidekick request carries a small note of what's on screen in Sentient: the
open note, the star under your pointer, the stars you've selected, and what changed today.

**Why it's worth adding.** "This note", "these stars" and "what changed today" just work, with no
copying or naming.

**How it works.** A short block of context goes with each request:
- **While Knowledge is open:** the view, the open note, the star under the pointer, up to 20
  selected stars, and the open solar system.
- **Always:** how many AI changes are waiting for review, and the notes changed in the last 24
  hours.

It's marked as data, never as instructions or permission.

**Code.** `Overseer/OverseerContext.swift`.
**Needs.** Nothing. Some fields only fill in with the Starchart (7) and Review (3).

---

## 6. A command palette in the notch

**What it does.** As you type in Sidekick's notch field, up to five matching notes, workspaces and
commands appear under the text.

**Why it's worth adding.** Opening a note is quicker by typing its name than by asking the AI or
browsing folders. It also costs nothing: no AI call.

**How to use it.**
- Type part of a title, or a verb plus a title: `open atlas`, `history atlas`, `show atlas`.
- `restore thesis` restores a workspace.
- Use ↓/↑ and ⏎ to pick. With nothing highlighted, ⏎ sends your text to Sidekick as usual, so the
  palette never gets in the way.

**How it works.** Note titles are read in the background when the field opens. Matching runs in
memory: exact, then prefix, then word start, then anywhere.

**Code.** `Overseer/Palette/OverseerPalette.swift`.
**Needs.** Overseer actions (4).

---

# Part 3. The Starchart

## 7. The Starchart: your knowledge as a galaxy

**What it does.** It replaces the Knowledge page's graph with a galaxy:
- each top-level folder is a **solar system**, its richest note the star and the other notes its
  planets
- every `[[wikilink]]` is a thread of light
- a radiant light sits at the centre

Everything orbits slowly, with sound and music.

**Why it's worth adding.** A knowledge base you never look at is one you don't trust. The Starchart
makes yours something you want to open. Big notes are bright. New links show up as threads. Things
the AI is doing show on the Overseer. The fork's plan is to make the Starchart Sentient's main screen
(see [Ask the Overseer](#ask-the-overseer)).

**How to use it.**
- **Open it:** Home → Knowledge. ⌘⇧G switches between Starchart and Reader.
- **Move around:** scroll or drag to pan; pinch or ⌘-scroll to zoom.
- **Zoom into a system:** click a solar system. Click a planet to open its note.
- **Go back:** Esc, or click empty sky.
- **Hover** a body for a card with a preview.
- **Sound:** hover the speaker icon at the top right and a volume slider slides out. Click the icon
  to mute.

**How it works.**
- **Drawing.** Everything is drawn in one SwiftUI Canvas pass per frame. The centre light, its rays
  and the glow come from a Metal shader (`StarchartSpace.metal`). Nebulae are drawn once into a
  texture.
- **Orbits.** Systems circle the Overseer once every 9 minutes. Planets orbit their stars
  Kepler-style. Everything slows to a stop while your pointer rests on a body.
- **A steady galaxy.** Adding, deleting or moving a note never reshuffles the sky: systems keep
  their place, planets their orbit, and systems their colour.
- **Size and colour.** A body's size and glow follow how much its note holds, scaled to your vault.
- **Smooth.** Sounds are decoded off the main thread. The animated toolbar rim is drawn on the GPU.
  Note titles are laid out ahead of the first zoom. After every change, a zoom benchmark checks for
  dropped frames (`Scripts/profile_starchart_zooms.sh`).

**Code.** `Views/Knowledge/Graph/` (`NightSkyView.swift`, `NightSkyModel.swift`, `SkyRenderer.swift`,
`StarchartOrbits.swift`, `StarchartSpace.metal`, `StarchartNebula.swift`, `StarchartSound.swift`,
`StarchartWarmup.swift`), sounds in the app's resources.
**Needs.** Nothing.

---

## 8. Agents, projects and the obelisk in the sky

**What it does.** Bodies in the sky can be more than notes:
- **agents:** a ring with a satellite
- **projects:** corner brackets
- **the obelisk:** a monolith at the centre of the Agents system
- **outside agents:** scheduled scripts and Claude routines already on your Mac, shown look-only

A new agent forms out of light: motes spiral in from the obelisk over about 4 seconds.

**Why it's worth adding.** Your agents and projects belong to the same picture as your notes.
Putting them in the sky means you see everything that works for you in one place.

**How to use it.**
- **Create a project.** Write `Overseer Projects/<Name>.md` with `system:` and `status:` in its
  frontmatter.
- **Manage agents.** Hover the obelisk for a summary of what your agents do. Click it to list and
  manage them.

**How it works.** Every body has an address whose scheme says what it is (`file:`,
`overseer-agent:`, `overseer-project:`, `overseer-obelisk:`, `overseer-wreck:`, `overseer-lost:`).
Each source supplies its bodies in the background, and they move exactly like notes. The obelisk's
summary is written by one AI run whenever your agents change, and then cached.

**Code.** `Views/Knowledge/Graph/SkyEntity.swift`, `EntitySource.swift`,
`Overseer/Agents/AgentSkySource.swift`, `OutsideAgentSource.swift`, `AgentObelisk.swift`,
`Overseer/Projects/ProjectSkySource.swift`.
**Needs.** Starchart (7). Agents (14) for agent bodies.

---

## 9. Working from the sky: select, link, ask

**What it does.** You can act on the Starchart, not just look at it:
- **Select:** ⌘-click or ⇧-click bodies.
- **Link notes:** ⌥-drag from one star to another to link the two notes.
- **Right-click a body:** Open, History, Link, Ask Sidekick, Move to Trash.
- **Right-click an agent:** Approve, Run Now, Pause, Delete.

**Why it's worth adding.** Linking two notes should be one gesture, not editing two files. "Ask
Sidekick about these" with three stars selected is quicker than typing their names.

**How it works.**
- **Linking** writes `Related: [[Target]]` into the first note. Undo stays available for 8 seconds.
- **Recorded.** Links go through the same code as Sidekick's (`KnowledgeEdits`) and are recorded in
  the Chronicle.
- **Undo** only puts a note back if nothing else has changed it since.

**Code.** `NightSkyView.swift`, `NightSkyModel.swift` (selection, link drag, menus),
`Overseer/KnowledgeEdits.swift`.
**Needs.** Chronicle (2), Starchart (7).

---

## 10. Presence: the Overseer shows what Sidekick is doing

**What it does.** The Overseer at the centre shows Sidekick's state:

| State | What you see |
|---|---|
| Resting | A calm light |
| Listening (field open) | A faint white tint |
| Thinking or working | The Overseer beats like a heart, flaring and dimming, with a soft chime on each beat; pulses run along the threads |
| Waiting for you | An amber glow and a chime |
| Done or failed | A green or red ring spreads out |
| Knowledge update running | A violet glow, with light flowing into the centre |

**Why it's worth adding.** You can tell at a glance whether Sidekick is busy, done or waiting on
you, without opening anything. It's also the groundwork for [Ask the Overseer](#ask-the-overseer),
where the light at the centre became the Overseer, the assistant's face.

**How it works.**
- **Smooth changes.** The state is read each frame and eased over about 0.4 seconds.
- **The heartbeat.** It goes lub-dub every 1.1 seconds, a little faster while Sidekick is working.
- **Reduce Motion.** Turning it on removes the animation.

**Code.** `Overseer/OverseerPresence.swift`, `OverseerStage.swift`, `NightSkyModel.swift`,
`StarchartSpace.metal`.
**Needs.** Starchart (7).

---

## 11. The Derelict: deleted notes you can bring back

**What it does.** A wreck floats in a corner of the sky, and every deleted note drifts round it as
a dying ember. Click one to bring it back.

**Why it's worth adding.** The nightly update sometimes drops notes, and people delete things by
mistake. The Derelict makes losses visible and makes bringing a note back one click.

**How it works.**
- **What drifts there.** Lost notes are read from the Chronicle: every deleted note not back in the
  vault, newest first, up to 60.
- **Bringing one back.** Rebirth writes the note's last version back where it lived. It's recorded,
  so it can be undone.
- **Deleting** dissolves the note into shards that drift to the wreck. The file goes to the macOS
  Trash.

**Code.** `Views/Knowledge/Graph/Derelict.swift`.
**Needs.** Chronicle (2), Starchart (7).

---

## 12. Quick Notes

**What it does.** A Notes-app-style list for quick jottings, opened from a drop-down on the
Starchart. It has search, pinning, and sections by date.

**Why it's worth adding.** Not every thought needs a place in the knowledge base. Quick Notes gives
them somewhere to live that Sidekick can still find.

**How it works.**
- **Plain files.** Each note is a Markdown file in the vault's `Quick Notes/` folder. Search and
  Sidekick see them; the Starchart leaves them out.
- **The nightly update** leaves the folder alone.
- **Sidekick** can add one: "add a quick note: …".

**Code.** `Views/Knowledge/QuickNotes/`.
**Needs.** Nothing.

---

## 13. Knowledge insights

**What it does.** Every so often, Sentient reads your knowledge base and points out:
- notes that should link but don't
- notes that say the same thing twice
- facts that are probably out of date
- topics running through several notes
- a one-line summary of each solar system

It only suggests. For an out-of-date fact or two duplicate notes, it can also write the fix, but
that fix waits in Review (change 3). Nothing changes until you press **Link** or **Apply**.

**Why it's worth adding.** A knowledge base built by AI drifts: facts go stale and notes repeat each
other. Insights catch this without you rereading everything. Proposed fixes go one step further: you
don't have to do the fixing yourself, only check it.

**How to use it.**
- **In the Starchart:** the Insights drop-down. **Show in the sky** lights up the notes concerned
  for 5 seconds.
- **In the reader:** each note shows its related notes, with the reason they're related.
- **Ask Sidekick:** "what's out of date in my notes?"
- **Propose fix** (on an out-of-date fact) or **Propose merge** (on two duplicates). The row shows
  **Writing…**, then **Review fix**, which opens Review with the change ready to apply or dismiss.

**How it works.**
- **When it reads.** One AI run at most every 6 hours, and only when your notes have changed.
- **Checked.** Every answer is checked against your real notes: the note must exist, the link must
  not exist yet, and dismissed suggestions stay gone.
- **Related notes** need no AI: they come from shared links plus word similarity.
- **Writing a fix.** One AI run, read-only, behind the same lock as agents, so it waits for any
  agent or Sidekick task to finish. For an out-of-date fact, the AI rewrites that one note: it
  corrects the fact if your notes say what happened, otherwise it marks it as past or unconfirmed,
  and changes nothing else. For duplicates, it writes one note holding everything both said and
  picks which note to keep. Links to the other note are pointed at the kept one (agents' files are
  left alone), and the other note goes to the Trash, where the Derelict can bring it back.
- **Checked.** A fix that changes nothing, or loses too much of the note (under half for an update,
  under 60% of the longer note for a merge), is thrown away.
- **Applying.** Every change is written as one recorded change, shown in History as **Fix from
  Insights**, so it can be undone. If any of the notes changed since the fix was written, nothing is
  written and you're asked to propose it again. Applying a fix also dismisses the insight. Fixes
  you leave alone are dropped after 14 days.

**Code.** `Overseer/Insights/` (`InsightFixes.swift` for fixes), `Views/Knowledge/Insights/`, the
fix queue in `Overseer/Agents/AgentScheduler.swift`.
**Needs.** Nothing for the reader. Starchart (7) for the sky parts. Chronicle (2) and Review (3) for
proposed fixes.

---

# Part 4. Automation

## 14. Agents

**What it does.** An agent is a Markdown file in your vault, `Agents/<Name>.md`, that Sentient runs
on a schedule. The top of the file (its frontmatter) is a contract saying what the agent may do. The
body is its instructions, written as you would brief a person.

```markdown
---
schedule: weekdays 08:30
edits: link_notes
web: no
---
# Morning Brief
Read what changed in my notes since yesterday and tell me what needs me today.
```

| Setting | Values | Default |
|---|---|---|
| `schedule` | `manual`, `hourly`, `every 6 hours`, `daily 09:00`, `weekdays 08:30`, `weekly mon 09:00` | `manual` |
| `edits` | `none`, `link_notes` | `none` |
| `web` | `yes`, `no` | `no` |
| `engine` | `sentient` (a read-only AI run) or `claude-code` (your own Claude Code) | `sentient` |
| `access` | Claude Code only: `read`, `edit`, `full` | `read` |
| `display` | `none`, `desktop` (its result as a card on your desktop) | `none` |
| `browser` | `no`, `yes`, or a list of sites it may open | `no` |

Not to be confused with Sentient OS's Agent Watch, which watches coding agents you're already
running.

**Why it's worth adding.** Sidekick only works when you ask. Agents do the recurring jobs: a morning
brief, today's classes, a weekly tidy. Plain-text contracts keep you in control of what each one may
do.

**How to use it.**
- **Create one.** Right-click empty sky → **New Agent…**, or click the obelisk and describe the
  agent in plain words ("every weekday at 7, tell me which classes I have").
- **Approve it.** Nothing runs until you approve. The dialog says what the agent may do, and warns
  about anything it asks for but can't do.
- **Run Now.** A card follows the run from waiting to finished, and a notification links to the
  report.
- **Read its reports** in `Agents/Reports/<Name>.md`. The last 20 runs are kept.
- **Run it by telling Sidekick.** Write when it's for ("runs when I tell Sidekick I'm stressed")
  and Sidekick will run it.

**How it works.**
- **Sentient agents** run as a read-only AI session. They answer with a report and suggested edits;
  only edits the contract allows are applied (at most 10 a run), each recorded and undoable.
- **Claude Code agents** run your own `claude -p` for up to 30 minutes. `full` access allows
  anything, and the approval dialog warns in red.
- **Approval** is for the exact file (its SHA-256). Any change asks again.
- **Fenced in.** No agent can change anything under `Agents/`, and the nightly update can never
  touch agents.
- **One at a time.** Only one job runs at a time, and only while Sidekick, the nightly update and
  the editor are idle. A run missed by more than 6 hours is skipped.
- **Web pages.** The agent asks; Sentient checks each page (web only, allowed sites only, at most 3
  a run) and opens it in your running browser without taking focus.

**Code.** `Overseer/Agents/` (`AgentContract.swift`, `AgentRunner.swift`, `AgentScheduler.swift`,
`OverseerAgentRegistry.swift`, `AgentRunStatus.swift`, `AgentDisplay.swift`, `AgentBrowser.swift`,
`ObeliskCommand.swift`), `Views/Desktop/AgentDesktopPanels.swift`,
`Views/Knowledge/Graph/AgentRunBanner.swift`.
**Needs.** Chronicle (2) for edits. Starchart (7) for the sky parts.

---

# Part 5. Everyday helpers

## 15. Welcome back: what you were doing and what you missed

**What it does.** When you return after 30 minutes or more, Home shows a **Welcome back** button.
Click it to see:
- **Where you left off:** the notes you had open, each with **Open**.
- **What happened while you were away:** notes changed and who changed them, AI changes to review,
  and agents that ran.
- **Your apps and documents**, if you turn that on, with **Reopen all**.

**Why it's worth adding.** Coming back to a task costs time. This shows you where you were and
what changed in one place. Ask Sidekick "where was I?" for the same answer.

**How it works.**
- **Are you there?** You count as present if you used the keyboard or mouse in the last 5 minutes
  with the screen unlocked. The overnight wake never counts.
- **App memory** is off by default (Settings → Sidekick → Where you left off). When on, it records
  the app in front and its window title. It never records Sentient, the lock screen or password
  managers.
- **Kept 14 days** in one local file. **Forget what's remembered** erases it.

**Code.** `Overseer/Sessions/`, `Views/Sessions/WelcomeBackView.swift`.
**Needs.** Chronicle (2).

---

## 16. Workspaces

**What it does.** Saves what you have open for one kind of work under a name:
- the apps
- each window's position
- the documents
- notes from Knowledge

Later, it brings it all back in one go.

**Why it's worth adding.** Setting up a thesis session or a coding session takes a dozen clicks
every time. A workspace does it in one, and can belong to a project in the Starchart.

**How to use it.**
- **Save:** Home → **Workspaces**, type a name, then **Save what's open**.
- **Restore** from the same place, by right-clicking a project in the Starchart, or by typing
  `restore thesis` in the notch.
- **Ask Sidekick:** "set up my thesis workspace".
- **Permission:** it needs Accessibility to place windows.

**How it works.**
- **Saving** reads each app's windows through Accessibility, with a short timeout so a stuck app
  can't hang Sentient.
- **Restoring** opens the apps and documents. It then matches saved windows to open ones and puts
  each back where it was.
- **Nothing is lost.** It never quits, closes or deletes anything.
- **Limits.** macOS has no public way to move a window to another Space or into full screen. Some
  apps also refuse to be moved. Restore names any window it couldn't place.

**Code.** `Overseer/Workspaces/`, `Views/Workspaces/WorkspacesView.swift`.
**Needs.** Nothing.

---

## 17. Several email accounts

**What it does.** Reads several Gmail accounts at once (personal, business, school) and labels each
email with the inbox it came from.

**Why it's worth adding.** Claude's and ChatGPT's Gmail connectors link one Google account each.
Most people have more than one.

**How to use it.**
- **Add the accounts** to macOS Mail: System Settings → Internet Accounts → Google.
- **Tick them** in Sentient: Settings → Knowledge Sources → **Apple Mail**.
- **Name each inbox** (optional): set its Description in Mail → Settings → Accounts, for example
  "School".
- **Avoid duplicates:** leave the account your AI's Gmail connector uses unticked, so it isn't read
  twice.

**How it works.**
- **Read locally.** Mail is read on your Mac from Apple Mail's own index (this needs Full Disk
  Access). No new logins or keys are needed.
- **Inbox label.** Each email's summary ends with "Inbox: <name> · <address>", so Sidekick and
  agents can tell the inboxes apart.
- **Why not sign in to Google directly?** That was considered and set aside: a personal Google
  project must sign in again every 7 days, and school and work accounts often block such apps.

**Limits.** Sending email still goes through the connector's one account.

**Code.** `Sources/AppleMailSource.swift` (`inboxLine`), `Ingestion/IterativeRun+AppleMail.swift`.
**Needs.** Nothing.

---

# Part 6. Keeping up with Sentient OS

## 18. Automatic Sentient OS updates

**What it does.** Once a day it checks for a new Sentient OS release. When one appears, it:
1. merges the release into the fork, in a separate copy of the code
2. builds the app and runs the tests
3. installs the update the next time you leave the Mac alone

If something breaks, it writes a report and opens Claude Code on it. Every install also keeps the
build it replaced, so a bad update, or a bad build of your own, can be undone in one click.

**Why it's worth adding.** A fork that falls behind its upstream dies. Merging by hand is the chore
that makes people abandon forks. This does the merge for you, and nothing reaches the installed app
until it builds and passes the tests.

**How to use it.**
- **Status and controls:** Settings → System → Sentient OS updates shows where things stand, with
  **Check now** and **Install now**.
- **Turning it off:** **Update automatically** is on by default. Off, nothing runs until you press
  Check now.
- **Rolling back:** Settings → System → **Previous build** names the build that was installed
  before this one (version, commit, when). **Roll back** asks first, then quits and reopens
  Overseer as that build. The one you had becomes the previous build, so rolling back again returns
  you.
- **From a terminal:** `Scripts/overseer_update.sh check | run | install | rollback | handoff`.

**How it works.**
- **Merge.** It works on a branch `sync/sentient-<version>`, in a separate worktree. Your checkout
  is untouched.
- **Tests.** It runs the fork's test suites plus every Sentient OS suite the release changed.
- **Install.** Only with nothing uncommitted, and only after 10 idle minutes, because it restarts
  the app. Then it runs the deploy checks.
- **When something fails,** the installed app is left alone. The report goes to Claude Code in
  Terminal, where you approve each step under your usual permissions.
- **Never pushes.** It never pushes anywhere and never uses Sparkle.
- **Keeping the previous build.** `Scripts/overseer_deploy.sh` runs for every install: the
  update's, and every build you deploy yourself. Before replacing the app, it moves the old one to
  `Updates/Previous`, with a record of its version, build and commit.
- **Rolling back.** `--rollback` installs that kept build the same way and swaps the two. It then
  runs the same checks: signature, wake helper, 3:00 wake, login item.
- **Your data stays.** Notes and settings aren't touched. A newer build's stored data is normally
  readable by an older one, but going back across many releases isn't tested.
- **What's next.** Your next build or update replaces the rolled-back app.

**Code.** `Overseer/Updates/`, `Scripts/overseer_update.sh`, `Scripts/overseer_deploy.sh`,
`Views/Settings/SentientUpdatesGroup.swift`.
**Needs.** A separate app identity (1).

---

# Part 7. Ask the Overseer

## 19. Ask the Overseer: the Starchart as the front door

*Being built in steps. Steps 1 to 4 are done; the rest are in [Planned](#ask-the-overseer).*

**What it does.**
- Sentient opens to the **Starchart** instead of Home.
- A **chat box** sits at the bottom of the sky. Type to the Overseer there.
- A **Conversation** tab on top of the box opens the whole conversation. The box itself grows upward
  to hold it, as one shape, and sinks back down when you close it.
- The box's border **glows** in Sentient's colours when the Overseer replies, and more softly while
  it works.
- **Replies appear under the Overseer.** Its reply is typed out letter by letter just below it, in
  the serif of the notes' headings, set into the sky (stars pass in front of it). The Overseer
  flashes and swells a little with each syllable. The line fades 7 seconds after the last word. While it
  works, the Overseer beats like a heart (as in change 10). The heartbeat stops while it speaks.
- **Quick replies.** Plain conversation from the box ("wish me luck", "any advice for calc 3?")
  gets a light, fast answer in about 3.5 seconds instead of 6 to 9. Anything that does something
  still goes to Sidekick, as before.
- **Quicker from the sky.** Asked from the box with one screen, no screenshot is sent: it would
  only show the Starchart.
- **A circle at rest.** The box sits as a small glass circle with a chat bubble, ringed by three
  smaller nodes, set apart from it: **Workspaces**, **Welcome back** and the **proactive cards**.
  Each shows a badge when there's something new, which clears once you've looked. Point at the
  circle and it swells into the full bar (or click it, if you prefer). Point at a node and its name
  bubbles up above it; press it and the bar opens with that node's panel bubbling up above it. Open, the bar
  takes Welcome back and the cards in as its widgets, and Workspaces settles just outside its
  bottom-left corner. It shrinks back into the circle a moment after the pointer leaves, unless
  you're typing, reading the conversation or a panel is open.
- **Widgets in the box.** Just above the text field: **Welcome back** ("Welcome back · away 3 h ·
  2 things changed") and Sentient OS's **proactive cards**, side by side. They fold away while you
  type. When you come back after a while, the Overseer also greets you under it.
- **A voice.** The Overseer says its replies aloud in a voice model you supply (a Piper voice or
  an RVC v2 model; none ships with the fork), in step with the typing and its flashes. It all runs
  on your Mac. With more than one installed, you choose which in Settings.
- **Dark in the background too.** The box keeps its dark glass when Sentient isn't the focused
  window.
- Home is still there, as the **classic view**, one button away.

**Why it's worth adding.** The aim is to make Sentient feel like a productive companion, not an
efficiency maximizer: something you talk with, somewhere with a presence. The Starchart is the
fork's most distinctive view, so it becomes the place you meet the assistant. Home isn't deleted:
it's Sentient OS's own code (so updates merge cleanly), it's a plain, non-visual way in, and it's
lighter on battery.

**How to use it.**
- **Talk:** type in **Ask the Overseer…** and press Return. Dictation works as on Home.
- **The whole conversation:** click **Conversation** above the box; **Hide conversation** puts it
  back. It opens by itself when a task needs an answer from you. Sending from the box leaves it
  closed, so the reply appears under the Overseer; very long replies are cut there with "…", and emoji
  are left out. The conversation has the whole reply.
- **Ask about stars:** select stars and choose **Ask Sidekick**. Their names go into the box, ready
  for your question.
- **Classic view:** the button at the top left opens Home. Knowledge on Home comes back.
- **Choose what opens first:** Settings → Sidekick → Ask the Overseer → **Open to**: Starchart or
  Classic view.
- **The circle:** point at it to open the box. To open it with a click instead, turn on
  Settings → Sidekick → Ask the Overseer → **Click to open the box**. Press a node to go straight
  to its panel; press it again (or its chip) to close the panel.
- **Widgets:** click **Welcome back** for where you left off and what changed, with the same
  Open, Review and Reopen buttons as Home (change 15). Click a card to read it, including the draft
  it would send, then do it, **Edit in classic view**, or **Dismiss**. **Dismiss** in a panel only
  closes it: the Welcome back circle and the card stay. The **×** on a card's chip removes the
  card, on Home too. When there are more widgets than fit, a small arrow appears at that edge;
  click it to scroll.
- **The voice:** set it up once with your model:
  `Scripts/overseer_voice/setup.sh path/to/your-model.zip [name]` (a zip or a folder; about 700 MB
  of downloads, kept in Application Support). Run it again with another model to add it, then pick
  it in Settings → Sidekick → Ask the Overseer → **Voice**. Replies are spoken at the Starchart's
  volume; the speaker slider at the top right sets it, and muting it leaves replies typed only.
  Turn it off in Settings → Sidekick → Ask the Overseer → **Speak replies**.
- **Asking from the notch:** the answer is spoken (not typed in the Starchart). The speaker button
  beside the notch's microphone (in the first prompt and when replying) turns that off, stopping
  an answer mid-sentence. Plain conversation from the notch gets a quick reply too.
- **Quick replies:** on by default. Turn them off in Settings → Sidekick → Ask the Overseer →
  **Quick replies** to send everything through Sidekick's full path.

**How it works.**
- **One assistant, two faces.** The box is Sidekick's own composer over Sidekick's one conversation,
  with the same memory, actions, agents and history as Home and the notch. Only where it's drawn
  differs. The Starchart keeps its own scroll position in the conversation, so it never fights
  Home's.
- **The front door.** Launch, and reopening the window from the Dock or menu bar, land on the page
  you chose. Anything that opens Home on purpose (Sidekick's transcript from the notch, update
  notices) still does.
- **The notch.** While the box is on screen in the front window, the notch doesn't repeat a finished
  reply, just as it doesn't while Home is showing the conversation.
- **The keyboard.** The box never takes the keyboard by itself, because the sky uses it (Esc, zoom).
  Click it to type.
- **Growing out of the box.** The box and the conversation are one glass shape. Opening, its top
  edge rises in 0.38 s with a slight spring (about 5 %), and the text fades in over the last 0.2 s.
  Closing, the text fades out in 0.12 s and the top sinks back in 0.26 s, speeding up as it goes.
  The conversation keeps its full size and is revealed by the growing shape, so it's never laid out
  again mid-animation. Under Reduce Motion it's a plain 0.14 s fade.
- **The sky keeps its clicks.** Once closed, the conversation is removed entirely. AppKit views left
  over the sky, even hidden ones, would take its clicks. That happened in the first version of this
  step, so solar systems couldn't be clicked.
- **The glow.** Fades in over 0.3 s when a reply lands, holds 2.6 s, and fades out over 1.2 s. It
  turns slowly at 30 frames a second, and only while it shows.
- **The reply under the Overseer.** It types letter by letter, a little quicker than speech: a
  word takes 0.07 s plus 0.017 s a letter, its letters spread evenly over that time, and a comma adds
  0.1 s, a full stop 0.2 s, a new line 0.18 s. A 15-word sentence takes about 2.5 s. Every syllable gives the Overseer a quick flash (rising in about
  20 ms, falling over about 0.08 s), a word's first syllable a little stronger, and the same signal swells it
  slightly, as its heartbeat does. The line holds for 7 s after the last word, then fades over
  0.8 s, and goes as soon as you send something new.
- **Set into the sky.** The line is drawn between deep space and the stars, so stars and their names
  pass in front of it. It's 17 pt serif (the notes' headings), white at 88 % opacity with only a soft
  shadow, and its top sits just under the Overseer's glow. It follows the Overseer as you pan and
  zoom. Zoomed into a solar system, it glides with the zoom to the side of the screen the Overseer
  lies toward from that system (in a narrower box, 320 pt, so it keeps clear of the planets): with
  the Overseer up and to the left of the system, the reply types at the top left. When the Overseer
  is off screen otherwise, it sits just above the box.
- **A box it scrolls in.** The reply types inside an invisible box four lines tall (480 × 92 pt).
  When the text reaches the bottom, it slides up a line at a time (0.22 s), and the oldest lines
  fade out behind the box's top edge (a 24 pt fade). A word being typed keeps its place, so it
  never jumps to the next line halfway through.
- **Plain text only.** Markdown is shown as plain text, emoji are left out (text symbols such as ©
  and → stay), and the line stops only past 3,000 characters (a safety cap; long replies are spoken and typed whole). Only fresh replies appear, never ones
  loaded from history. It never takes clicks, and while the conversation is open the line isn't
  shown (the Overseer still flashes). Under Reduce Motion the line appears whole and the Overseer
  doesn't flash.
- **Thinking never beats over speaking.** A request usually keeps running for 2 to 4 seconds after
  its reply lands, while Sidekick confirms it's finished. While a reply is typing, the heartbeat
  and the pulses along the threads rest, so the Overseer is only speaking. If work is still going
  when the reply has finished typing, the heartbeat comes back.
- **No screenshot when it would only show the sky.** Every Sidekick request normally sends a
  screenshot of your displays so it can see what you're looking at. When you ask from the box with
  the window in front and only one display, the screenshot would only show the Starchart, so none is
  taken. That makes the request smaller and a little quicker. With a second display, screenshots are
  still taken.
- **Quick replies, and when they hand off.** Sidekick's full path is built for doing things on
  your computer: a prompt of about 55 KB with its tools, your whole note list and its safety rules.
  Even "hey" takes 5 to 9 seconds. Plain conversation from the box takes a light path instead:
  - **Obvious actions skip it.** Messages that start with a doing word ("tell", "send", "open",
    "remind", "search", "check"…, after "please", "can you" or "hey") or that mention your
    calendar, email, messages, notes, the web or the screen go straight to Sidekick.
  - **Everything else goes to the light model** (the light tier: Haiku 5.5 on Claude). It gets only
    the recent conversation, Sidekick's memory and the vault's README (about 20 KB in all), has no
    tools, and answers in one to three plain sentences.
  - **It hands off whenever it isn't sure.** If the message needs an action, live information or
    notes it can't see, it passes it to Sidekick unchanged. A malformed, empty or overlong answer,
    or one claiming it did something, also hands off. A handoff costs about 2 seconds.
  - **It's the same assistant.** A quick reply is saved in Sidekick's one conversation, so Home,
    the notch and later requests see it. While it thinks, the Overseer shows its heartbeat and the
    box holds new sends.
  - **Measured:** a plain question answered in 3.6 s (2.8 s of it the model), against 5.5 to
    6.5 s for the reply and 9 s in all on the full path.
- **One glass shape.** The circle and the bar are the same view: its width, height and corner
  radius spring between the two (open: a 0.44 s spring that overshoots slightly, like a bubble
  filling out; close: a firmer 0.36 s one), while the bar's contents fade in late and out early.
  The bar is laid out at full width throughout and the shape only reveals it, so nothing reflows
  mid-animation. With macOS 26's liquid glass, the circle, nodes and bar share one glass group, so
  nodes near the circle melt into it, and as the bar opens Welcome back and the cards are removed
  and their glass merges into the bar's (on earlier macOS they shrink and fade toward the middle).
- **Nodes apart, names above.** The nodes sit 48 pt from the circle's centre, a 10 pt gap, and the
  glass only blends shapes within 3 pt, so they stay close without joining the circle or each other. A node's name is a small
  dark capsule that rises above it (not glass, so it can't merge), and the names and badges are
  drawn above the glass group, so nothing dims them.
- **Badges.** Welcome back counts what changed while you were away, until you open its panel for
  that return. The cards count the ones you haven't viewed yet; each card stops counting once it's
  been shown in the panel (remembered across launches). Workspaces shows 1 when the latest restore
  had trouble (a window not placed, an app or document missing), until you open Workspaces.
- **When it stays open.** A draft, the conversation, a panel, or a question from Sidekick keeps it
  open; otherwise it closes 0.45 s after the pointer leaves (1.5 s in click mode). At rest only the
  circle opens it, so hovering a node just shows its name.
- **Panels** bubble up from the bar (a 0.4 s spring, scaling from its top edge) and sit above the
  glass group, so the glass never draws over them. They're Home's own Welcome back and Workspaces
  panels, and the card panel, which steps through several cards.
- **The widgets share Home's data.** Welcome back is change 15's briefing, and the cards are
  Home's own card model, so the two views always agree. The box loads them itself, because with
  the Starchart as the front door Home may not have opened yet. Only real cards appear (not the
  demo decks or the welcome gift).
- **Nothing is sent from a chip.** A card acts only from its panel, after you've seen the draft.
  It then runs in the conversation, exactly as from Home, and the conversation opens to show it.
  Research briefs are rendered like notes. Message drafts are shown exactly as they'd be sent.
- **Folding.** The widgets fold away (a 0.3 s spring) as soon as the field has text, and while
  Sidekick is asking you something. They come back when the field is empty.
- **The greeting.** Once per return, when the sky is in front of you and nothing is running, the
  Overseer types "Welcome back. You were away 3 hours, and 2 things changed while you were gone.
  You were last in …" under itself. It's built from the briefing, with no model call. On launch
  the sky is still arriving (its overlays hidden), so the line's clock holds until the sky has
  arrived; the greeting then types from its first letter instead of appearing already typed.
- **Dark when the window isn't focused.** In an inactive window, the system draws liquid glass
  lighter and drops its tint, so the box turned grey. Now a dark layer sits under the box's
  contents while the window is inactive, keeping it the same shade. Home's glass is unchanged.
- **Asked from the notch.** A question asked from the notch (typed or spoken) stops whatever the
  Overseer is saying or typing in the Starchart. Its answer is spoken only, when the notch shows
  it, and never typed under the Overseer, so the Starchart doesn't type behind the app you're
  working in. A speaker button beside the notch's microphone, in the first prompt and in the reply
  row, turns spoken answers off and back on, and turning it off stops the one being spoken.
  Plain conversation from the notch (typed or spoken) now takes the quick path too: "hey" took
  5.8 s through Sidekick's full path (a screenshot and a 73 KB computer-use prompt) and now takes
  about 2 s, with "Thinking…" in the notch meanwhile. Actions, replies to a message, and anything
  the light model hands back still go to Sidekick.
- **Siri's voices can't be used.** macOS keeps the Siri voices for its own features (Spoken
  Content); they aren't offered to apps, not even to the `say` command. Kokoro is the nearest in
  quality.
- **A designed voice (Qwen3-TTS).** A large speech model (Qwen3-TTS 1.7B VoiceDesign, Apache 2.0,
  8-bit MLX build, about 2.9 GB) speaks in a voice made from a written description, kept in the
  model's `voice.json`: here a calm, articulate British man with a warm baritone, measured and
  gently expressive. No real person's voice is copied. It runs on the Mac's GPU through
  mlx-audio, in its own Python environment (`env-mlx`) so its packages can't clash with the
  others. It doesn't report word timings, so each sentence is generated on its own (exact sentence
  starts) and its words are spread over the sentence's voiced span by length, clause by clause,
  with silent gaps in the audio matched to the commas. Measured on an M5 with 16 GB: about twice
  real time (a 10 s, three-sentence reply in 4.8 s), about 3.2 GB while warm. It speaks once the
  whole reply is ready.
  - **One man, every sentence.** A voice-design model invents a new speaker on every call, so
    sentence by sentence it sounded like different people (their typical pitch ranged 79–124 Hz).
    The voice is now locked: one reference clip (`reference.wav` plus its words in `voice.json`),
    made once from the description and chosen by ear, is cloned for every sentence by Qwen3-TTS
    1.7B **Base** (8-bit, 2.9 GB, in `base/`). Pitch across sentences now varies by about 8 Hz.
    It's a little slower: about 1.5× real time (15 s of speech in 10 s). Without a reference the
    design model speaks from the description alone.
  - **Calmer sampling.** At the model's own settings (temperature 0.9, no top-p) some takes came
    out flat and robotic, at random; the app's playback was checked and isn't the cause (rendered
    through the same audio chain, it matches the file to 45 dB). The voice now samples at
    temperature 0.7, top-p 0.8, chosen by ear from five takes of each; `options` in `voice.json`
    overrides it.
  - **Starts talking after the first sentence.** The reply is spoken sentence by sentence as
    it's made: the helper writes each sentence as soon as it's ready, and the app plays them back
    to back on one audio player (a late one starts as soon as it can). The typed line is retimed as
    each arrives, and words not spoken yet wait, so the typing never runs ahead of the voice.
    Measured live: a 22 s reply started 4.5 s after the text arrived, including loading the voice
    (warm, the wait is roughly the time to make the first sentence, 1–3 s), against about 10 s
    before. A new question or the speaker button stops the rest of the reply being made.
  - **Asked while you're elsewhere.** A reply that arrives while the Starchart's window isn't in
    front is spoken but not typed; switch to the window mid-reply and the line appears caught up
    with the voice, then types along with it. The Welcome back greeting never cuts off a reply
    being spoken (it's said next time instead).
  - **Smooth zooms while he talks.** Making speech uses the GPU, which the Starchart needs too:
    zooming while a reply was being made dropped frames (29 hitches up to 800 ms in the zoom
    benchmark, against 4 small ones otherwise). While the window is in front, a sentence is made at
    background priority whenever more than 4 s of speech is already made and not yet played
    (hitches roughly halved), and at full speed otherwise, so he never runs dry.
  - **No pause after a short first sentence.** He starts once 3 s (now 1 s) of speech is made (or all of
    it): "Welcome back." alone (1.6 s) used to play out before the next sentence was ready, leaving
    a 2.4 s pause.
  - **His character is a note you write.** `Overseer.md` at the top of your knowledge base is his
    character sheet: who he is, how he talks, what he cares about, what he never does, and a few
    example exchanges (examples shape tone more than adjectives do). Quick replies follow it for
    tone and manner; the reply rules (short, spoken, no tools, hand actions to Sidekick) stay in
    the app and the note can't change them. Without the note he uses a short built-in character:
    a warm, straight-talking friend who cares about your work and your wellbeing, never corny,
    pushy or falsely reassuring. Knowledge-base rebuilds keep your copy, as they do
    writingstyle.md, and Insights don't treat it as a note; in the Starchart it drifts near the
    Overseer, like any loose note. Sidekick's full path uses it too, for its reply to you only (not
    for what it does, what it may do, or its STATUS line): plain and specific, a list only when the
    content needs one, and no closing offer just to keep going.
  - **Click the reply to see it in the conversation.** A click on the line under the Overseer
    (not on a star in front of it, and not a drag) opens the conversation at its latest message.
  - **Replay.** A small ↻ button beside the "Conversation" tab says the last reply again, voice
    and typing; it's greyed out while he's talking.
  - **The greeting says when nothing changed.** "Welcome back. You were away 3 hours, and
    nothing changed while you were gone." It used to stop at how long you were away.
  - **No more freezes while he thinks.** The Ask box's turning glow (a rainbow gradient with a
    blur, redrawn 30 times a second while he thinks) was painted by the CPU on the main thread:
    77–101 ms stalls that froze the sky. It's now drawn by the GPU, the same fix as the toolbar
    rim. The voice's model lookup, which re-listed thousands of files several times per reply on
    the main thread, is now remembered for 10 s. The voice warms up once per load (not twice),
    with a shorter phrase that gives way when the answer arrives. Once warm, every first part is
    spoken in pieces: a short opening clause ("Saturn is the sixth planet from the Sun,") used
    to wait for the next part too, 4.5–7.8 s before a word; now about 1 s.
    `Scripts/profile_overseer_ask.sh "question"` profiles the main thread during a real ask
    (DEBUG build; it uses one AI request).
  - **Message tasks get short spoken lines.** When you ask him to send someone a message
    ("tell Adnan…", "text mom that…", "send Danish a message saying…", "email my professor…"),
    he says "Sending message." when Sentient takes its first action, and "Message sent. Let me
    know if I should send others." when the run succeeds, instead of reading Sentient's account
    of what it did. The conversation still keeps Sentient's full answer. If the send fails or is
    stopped, he reads Sentient's explanation as before. "Tell me…" and "send the file…" aren't
    treated as messages.
  - **Faster quick answers.** The quick path now asks the model for its JSON answer in the
    prompt instead of through `--json-schema`, which made Claude take a second turn. Replays:
    median 4.0 s before, 1.7 s after. Anything that isn't valid JSON still hands off to the full run.
  - **He starts talking about 1 s into a long reply.** A first sentence of 45 characters or more is
    now made and played in pieces of about a second, instead of waiting for the whole sentence
    (3.6–5 s before). He only starts on a piece when the rest of that sentence and the next one
    will be ready before what's in hand runs out, so there's no gap mid-reply; otherwise he waits
    as before. Word timing on the reply line is estimated until the sentence is done, then
    corrected. Measured on "tell me about stars": sound after 1.1 s instead of 3.8–5.3 s, no gaps.
    Short first sentences ("Welcome back, Shay.") are still made whole.
  - **The voice loads on your first keystroke** in the Ask box (no AI call), then warms up both
    ways of making speech (about 3 s, hidden while you type and he thinks). Without the warm-up
    the first reply after loading could pause about 1 s between sentences.
  - **Prompt-cache logging.** Every Claude run now logs a "claude usage:" line in the dev log:
    how much of its prompt came from the cache, how much was written to it, and how long it took.
    Use it to check whether a prompt change actually gets cached.
  - **His voice starts sooner.** The voice model now starts loading the moment you send a
    question, while the AI is still thinking, instead of when the answer arrives. Answers started
    speaking about 7.7 s after they arrived (median); about 2 s of that was loading the model,
    which is now hidden. The model still unloads after 3 idle minutes.
  - **Fewer detours through the quick path.** Briefings ("brief me", "catch me up", "what
    changed", "what's new") and questions about email, weather, news or the nightly update now go
    straight to the full run: the quick path spent about 2.6 s on each before handing it over.
    "Tell me about…" now counts as conversation and takes the quick path (it went to the full
    run because "tell" usually means "tell someone something").
  - **Background summaries in batches.** To keep each reply's context short, Sidekick
    summarizes the conversation that has left the 15 most recent exchanges. It did that one
    exchange at a time: a Sonnet call after every message once past 15 (127 calls in a few days,
    about 3 s each). It now waits until 10 exchanges are due and summarizes them together: about
    a tenth of the calls. Nothing is lost meanwhile: every reply already carries the 30 latest
    exchanges word for word. It also remembers further back: replies carry only the last 8
    summaries (within 12 KB), which covered 8 exchanges; batched they cover roughly 40.
  - **Much less power while idle.** With its window hidden the app used about 13% CPU doing
    nothing; it now uses under 1%. Three things ran for no reason:
    - The reply line under the Overseer redrew 60 times a second forever after any reply, even
      once faded and with the window hidden. It now stops when the line has faded, and while the
      sky can't be seen.
    - The voice's audio output stayed on after he spoke, until the app quit. It's now switched
      off 4 s after he stops (starting it for the next reply takes milliseconds).
    - The Starchart's sound effects engine held the audio hardware (headphones too) for as long
      as the Starchart was open, background included, and the music was only paused there. Now
      the engine stops in the background and after 20 s without a sound, and the music stops
      (keeping its place) instead of pausing. Music you've turned on still plays in front.
  - **Typing never lands in front of your draft.** When the Ask field takes the keyboard with
    text already in it (pressing "/" after clicking away, or the box opening), the cursor now
    goes after the text. AppKit could leave it at the start, so the next letters went in front:
    two messages were stored as "lled an all-nighter againI pu".
  - **The reply fades word by word.** After its 7 s hold, the words fade in reading order, oldest
    first: each over half a second, the last starting 1.3 s after the first. Words that have
    slid out of view count as the oldest. The dark glow behind the line goes with the last words.
  - **Header buttons move like bubbles.** Classic view, Use with your AIs and the Reader View door
    swell a little under the pointer and squash when pressed, springing back with a small
    overshoot, like the Ask the Overseer nodes. Use with your AIs is now a capsule like the other
    two, and the door's glowing rim moves with it. (Only in the Starchart and Reader header;
    Settings keeps its buttons. Still with Reduce Motion.)
  - **The sky follows the time of day.** The deep indigo and the nebulae (never the stars) turn a
    little warmer around sunset (about 7 pm), rose-violet at dusk, cooler and bluer late at night,
    soft rose at dawn, and plain from 9 am to 4:30 pm, blended smoothly by your Mac's clock.
  - **Rogue planets stand out.** Loose notes at the top of the vault (not in any folder) orbit
    close to the Overseer, where points of light vanished into its glare. Each is now a dark
    world: a near-black disc with a slowly turning band, an icy crescent on the side facing the
    Overseer (its only light), a cold haze and a short icy trail along its path.
  - **System names don't crowd.** Names are placed most important first (the hovered system,
    then the larger ones): under their system if there's room, otherwise above it, otherwise a
    little lower; a name with no room fades back. A change of place eases in over a few frames,
    so names never jump while you zoom.
  - **Esc in Reader View goes back to the Starchart.** Reader View had no Esc of its own (except
    while editing), so Esc fell through to the window, which takes a full-screen window out of
    full screen. Now it returns to the Starchart. It still cancels an edit while editing, clears
    a text field you're typing in, and closes a sheet or popover first.
  - **Stop him talking.** Esc, or a click on the Overseer while he's talking, stops the voice
    and shows the rest of the reply at once; the line then fades as usual. The click does
    nothing else (normally it opens the root note).
  - **He starts talking a little sooner.** The voice is made in parts. The first part now ends
    at the first full stop past 16 characters, so it's made quickly, and he starts once
    about a second of speech is ready (it was 3 s) and the next part will arrive in time. Every
    later part keeps the usual lengths. (A version with short parts throughout started in 2.6–5.7 s
    but sounded flatter and about 14% slower, because each part is read as a whole sentence; it
    was dropped.) Measured with the voice loaded: about 3.5–6.5 s from the reply to his first word,
    no gaps. The app places each part's words by count, so it doesn't copy the helper's rules.
    The first part ends at a comma only in a sentence longer than 90 characters, past 40
    characters, where at least 25 characters of the sentence are left and they don't start with a
    joining word ("and", "which", "so"…). Each part is made on its own and read as a whole
    utterance, so cutting "Welcome back. You were away 15 hours," off left the fragment "and 3
    things changed while you were gone." on its own: it came out robotic, about 4–5 semitones
    lower, with the widest pitch swing in every take. The greeting's first sentence is now one
    part.
  - **Keys in the sky.** "/" opens the Ask the Overseer box and puts you in it. Esc stops him if
    he's talking, then closes whatever panel is open (Welcome back, cards, Workspaces, Quick
    Notes, Insights), then does what it did before (the obelisk, the selection, the solar system).
    Esc stops him even when the keyboard is in the Ask box (where it is after you ask him
    something): a window-level key monitor catches it while he's talking.
  - **The Starchart's text, tidied.**
    - *System names* are brighter (about 55% instead of 26%), with a soft dark halo baked in so
      they read over the flares and rays, including the Overseer's horizontal flare, which names
      pass straight through (an earlier version pushed them off it, which held them at its edge and
      then flipped them across, so they looked like they snapped to it). Names brighten as the
      cursor nears them (within about 240 pt).
    - *Two typefaces in the sky:* the Overseer's serif for "Your life, from above." (and a solar
      system's name and summary when zoomed in), tracked capitals for the map: names, counts,
      hints and now "Private by design". Sans is kept for controls.
    - *The counts* (notes, threads, solar systems) sit under the subtitle instead of in the
      bottom-left corner. The hints on the right are at most 400 pt wide, so in a narrow window
      they wrap instead of running into "Private by design".
    - *The reply under the Overseer* is about 60 characters a line (440 pt), with more line
      spacing. Past two lines it sets flush left, decided before it starts typing so it never
      jumps. A soft dark glow sits behind it, as tall as what's showing.
  - **Workspaces has a Dismiss button.** Opened from its node by the box (or from Home), the panel
    had no way to close it except clicking its node again; a Dismiss beside "Hide other apps when
    restoring" closes it, as the cards panel's does.
  - **Long replies are spoken whole.** The line under the Overseer used to stop at about 600
    characters, so a two-paragraph answer ("tell me about myself", 1,018 characters) was cut off
    mid-reply. The cap is now 3,000, a safety limit only.
  - **The conversation shows what arrived while it was closed.** Asked from the box with the
    conversation closed, the new question and answer were saved but the conversation, opened
    afterwards, still showed the old page. It now checks on opening whether anything is newer
    than what it last read, and fetches it.
  - **The Overseer flashes on every syllable**, not once a word: "unbelievably" is five flashes.
    Syllables are counted from vowel groups (silent endings left out, abbreviations such as
    "CICS" letter by letter) and placed where the voice says them.
  - **The Starchart / Reader View door is a clean capsule.** Its glowing capsule rim sat inside
    the toolbar buttons' rounded-rectangle frame; the door now has its own capsule style (same font,
    height, fill and hover), so the rim is its only edge.
  - **The Knowledge screen is now "Cosmos".** It's the intended home screen and holds both the
    Starchart and your notes (Reader View), so it's named for the whole of it: the header, the Home
    navigation button (now a moon-and-stars icon), the Settings transition's label, and the
    palette's place for notes at the top of the knowledge base. "Knowledge Sources", "Reset
    Knowledge" and the like still say Knowledge: they're about the knowledge base, not the screen.
    Code names (`KnowledgeView`, `.knowledge`) are unchanged, to keep upstream merges clean.
  - **A quieter, quicker start.** Loading the voice model reads 2.9 GB from disk; with the Mac
    short of memory, the Starchart's music (streamed from disk) starved and ticked like a Geiger
    counter while the greeting waited, and the sky froze for half a second twice. Now the helper's
    disk reads give way to everything else's (utility I/O priority), the music plays from memory,
    and the helper skips its warm-up sentence (it only starts when a reply is waiting, and that
    reply warms it just as well). The launch greeting started in 7.7 s instead of 9.2 s, with no
    freezes.
  - **Three volumes.** Hovering the Starchart's speaker cascades three sliders down out of it,
    one after another: **Music**, **Effects** and **Overseer** (his voice), each remembered. The
    speaker button mutes or unmutes all three; moving a slider while muted turns sound back on.
    The single volume from before carries over to all three. The Overseer slider at 0 silences
    him and unloads his voice model, like muting.
  - **One bubble motion.** The volume sliders, Quick Notes and Insights open the same way, like
    iOS: the panel swells out of its button on a lively spring, a touch past full size, coming
    into focus as it grows, and shrinks back in, quicker, on the way out. The buttons swell
    slightly under the pointer and squeeze when pressed. (`StarchartBubble.swift`.)
  - **Abbreviations said in full.** He said "Dec" as "deck". Before speaking, the reply's spoken
    copy expands months and weekdays next to a date ("Thu Dec 17" → "Thursday December 17";
    "Sat" and "Mar" alone are left, being words too), "am"/"pm" after a time (as letters, not
    the verb), units after a number (h, min, sec, wk, yr), "%", "e.g.", "i.e.", "etc.", "vs",
    "approx", "w/", "No. 5" and titles before a name (Dr., Mr., Mrs., Ms., Prof.). The typed text
    is unchanged.
  - **No short parts.** The model makes very short pieces flat and robotic, and splitting at
    commas made more of them ("and sleep."). A part is now at least 40 characters: a short
    sentence joins the next.
  - **No gaps in long replies.** Full-path replies have bullet lists and long sentences; one part
    took longer to make than the last took to say, leaving pauses of up to 8 s. Now:
    - parts break at each line break, and a sentence past 90 characters also breaks at its next
      comma, semicolon, colon or dash (a short 0.12 s pause there); the typed line groups its words
      the same way, so it stays in step;
    - the helper says about how long the next part will be, and he starts only once there's enough
      speech in hand to cover making it (as well as the 3 s lead);
    - he gives the GPU to the Starchart only when he's far enough ahead to make the next part at
      background speed, learnt as he goes, with 1.5 s to spare. The pause when you switched to
      Sentient was this: the Starchart, paused while hidden, started drawing again and his
      background-priority sentence crawled.
  - **The last word doesn't crawl.** A voiced word is typed no slower than unhurried speech
    (0.1 s + 0.06 s a letter); the pause after a sentence and the silence at the end of a reply
    were being typed into its last word.
  - **Entering the Starchart doesn't look like thinking.** Loading the voice for the Welcome back
    greeting no longer shows the thinking heartbeat; only a reply being prepared does. The model's 3 GB isn't loaded ahead when the Starchart opens; it loads
    with the first reply (about 3 s more) and is let go after 3 minutes without speaking (a 16 GB
    Mac was swapping heavily with it held).
  - **Silence him to free the memory.** Turning **Speak replies** off (Settings → Sidekick → Ask
    the Overseer) or muting the Starchart's speaker stops whatever he's saying and unloads the
    voice model at once: measured, Sentient went from about 3.4 GB to 158 MB. Replies are typed
    silently while he's silenced; turn it back on and the voice loads with the next reply.
- **The Starchart rests when you can't see it.** With its window on another desktop, minimized
  or covered, the sky and the gradient rim on the Reader View button stop drawing, and pick up
  where they were when it's seen again (it still animates beside another app in front). Measured:
  Sentient went from about 53 % of a CPU core to about 5 % while hidden (the rest is the physical
  tap sensor).
  - **No clicks.** Each sentence is played from memory (a file read during playback can stall when
    the Mac is short of memory, and stutter), and a sentence louder than the first is turned down
    to fit rather than clipped. A sentence that arrives after the one before has finished is
    logged ("arrived late, a … ms pause").
- **Three kinds of voice model.** **Kokoro** (Kokoro-82M, Apache-2.0) is the most natural: one
  folder with several voices (British and American, each listed on its own in Settings), word
  starts reported directly, about 0.7 s to speak a 7 s reply. A **Piper** voice (`.onnx` + `.onnx.json`) speaks the text itself:
  no macOS speech step, lighter (no PyTorch, about 500 MB while warm), and it reports how long each
  speech sound lasts, so the typing follows each word exactly. Many Piper models compute those
  lengths without outputting them; the helper then saves a copy of the model that does
  (`*.timed.onnx`, beside the original, which isn't changed). Piper's own output sounds choppy
  over several sentences: it brings each sentence to full volume separately (short ones jump
  louder) and leaves less pause between sentences than at a comma. So the helper normalises the
  whole reply once (to 85 % peak), puts 350 ms between sentences (420 ms after a question, 400 ms
  after an exclamation) with 8 ms fades at their edges, and lets the rhythm vary a little less.
  Flattening the timbre as well made it sound robotic, so that keeps Piper's natural variation;
  instead a gentle low-pass (7.8 kHz) takes off the vocoder's metallic edge and a faint small-room
  tail (7 %) takes away the dry, synthetic closeness. Measured with a Jarvis voice: a
  24 s reply ready 4.3 s after the text arrived, last word typed at 23.6 s. An **RVC v2** model
  (`.pth`) converts macOS's speech instead, as below.
- **The voice (RVC).** A reply's plain text (the same text that's typed) is spoken by macOS's speech
  engine with a male English voice (Daniel), written to a file along with the engine's word
  markers. A local helper (`Scripts/overseer_voice/overseer_voice.py`, kept running so its models
  stay loaded) converts it into your voice model: ContentVec reads the speech, RMVPE tracks its
  pitch, the model's own features are blended in from its index, and RVC's synthesizer renders the
  new voice on the Mac's GPU. Conversion keeps timing, so each word's marker still says when it's
  spoken. The words are matched to the markers by position in the text, and the typing and the
  Overseer's flashes are retimed to them; the line starts the moment the audio does.
  - **Measured:** a 2.3 s reply ready 0.6 s after the text arrived, an 8.5 s one after 2.2 s. The
    first reply after launch waits about 5 s while the models load (they load when the Starchart
    appears). The helper uses about 500 MB and stops after 15 minutes without speaking.
  - **Said as words.** Short forms are spoken in full ("3h" → "3 hours", "45 min" → "45 minutes",
    "&" → "and") while the typed text stays as written; the greeting itself now says "3 hours".
  - **The whole reply.** The speech engine delivers long replies in chunks, each ending with an
    empty buffer. Speech ends only once the reply's last word has been reached, so a reply is never
    cut off after its first chunk while the typing carries on. The engine also restarts its word
    timings at zero with each chunk, so each chunk's timings are added to where it starts in the
    audio; without that, the typing fell further behind the voice with every sentence. Measured on
    a 22 s, three-sentence reply: every word within 30 ms, the last word typed at 21.4 s.
  - **Pitch.** The model sings 4 semitones above the speech engine (`OverseerVoice.pitch`), for a
    brighter voice.
  - **Falls back to typing** when the voice is off, not set up, muted, or not ready within 15 s.
    While it's being prepared, the Overseer shows its heartbeat. A new message stops the voice.
  - **Safe loading.** RVC files are Python pickles, so every one is loaded weights-only (anything
    but tensors and plain values is refused), the index is cached as a plain array, and the helper
    runs with the network off (`HF_HUB_OFFLINE`). Piper models are ONNX graphs, which load without
    running any Python; setup deletes training checkpoints (`.ckpt`, pickles) a model folder may
    include.
  - **Setup.** `setup.sh` builds `~/Library/Application Support/SentientOS/Voice`: a private Python
    3.12 environment (PyTorch, Piper and friends from PyPI), RMVPE and ContentVec from Hugging
    Face, RVC's inference code (MIT) from its GitHub repository, the helper, and your models in
    `models/<name>`.
- **The glass.** The box is darker than Home's (a black tint inside the glass), and still
  see-through.

**Code.** `Overseer/Ask/` (`OverseerFrontDoor.swift`, `OverseerChatBox.swift`, `OverseerSpeech.swift`,
`OverseerReplyLine.swift`, `OverseerQuickReply.swift`, `OverseerFastPath.swift`, `OverseerWidgets.swift`,
`OverseerDock.swift`, `OverseerVoice.swift`, `OverseerReplyPlacement.swift`) and
`Scripts/overseer_voice/` (the helper `overseer_voice.py`, its engines `voice_piper.py` and
`voice_rvc.py`, and `setup.sh`), wired in
`Views/Knowledge/KnowledgeView.swift`, `Views/RootView.swift`, `App/MainNavigation.swift`,
`App/HomeWindowOpening.swift`, `Views/MenuBarView.swift`. Small hooks in Sentient OS's own files:
`SidekickGlass` (an optional liquid-glass identity, so shapes can morph into each other),
`SidekickComposer` (placeholder, no automatic focus, a glass tint, a send hook for quick replies),
`SidekickConversation.contextPreview()` (the context without starting a task),
`CommandRunModel.capturesScreen`, `OverseerPresence.current()` (thinking during a quick reply), `SidekickGlass` (the tint, and the dark layer when the window is inactive),
`CommandCoordinator.starchartChatFocused` (the notch), and the setting in `ProactivePane`. The
light's flash is one line in `NightSkyModel` (added to its heartbeat), and the reply line is placed
in `NightSkyView`. Tested by `Scripts/test_overseer_ask.py`.
**Needs.** Starchart (7). The voice also needs Python 3.12 (Homebrew), about 700 MB of downloads
and your own voice model (Piper or RVC v2).

---

# What's next

## Planned by the developer

These have been decided by Shayaan and are waiting to be built, in this order.

### Ask the Overseer
**What it will be.** A chat box at the bottom of the Starchart, so you can talk to the assistant
without leaving the sky.
- **Short replies:** typed out under the Overseer. They fade after 7 seconds if you don't
  answer.
- **A full chat:** a tab opens above the box for the whole conversation.
- **Widgets inside the box.** Small widgets sit just above the text field, and fold away while you
  type:
  - **Welcome back:** when you return, a widget reads "Welcome back · away 2 h · 3 things changed".
    It opens into where you left off and what changed, with the same Open, Review and Reopen buttons
    as change 15, while the Overseer greets you, typed just under it.
  - **Proactive cards:** Sentient OS's suggestions (an overdue reply, a renewal, your finals plan)
    appear as compact widgets, each with its own actions. Several scroll side by side, and each can
    be dismissed.
- **Heavy work** (agents, commands, the notch's Sidekick) shows the heartbeat from change 10.
- **Plain conversation** makes the Overseer flash and swell in time with the words.
- ~~**A voice:** replies can be spoken.~~ Built (change 19).

**Why.** To make Sentient feel like a productive companion, not an efficiency maximizer: something
you talk with, that shows it's listening and thinking, rather than a tool that just processes
requests. You meet a companion somewhere with a presence, so the Starchart becomes what Sentient
opens to. It is **one assistant with two faces**: the Overseer is Sidekick, with the same memory,
actions, agents and conversation, drawn in the sky instead of the notch. Quick questions take a fast
conversational path; anything that needs tools takes Sidekick's full path. It's built as a front end
on Sidekick's existing interface, not as a second assistant.

**Home stays, in the background.** The current home screen isn't deleted. It becomes the classic
view, a button away, and a setting chooses which one Sentient opens to. There are three reasons:
- **It's Sentient OS's own code.** Hiding it lets updates merge cleanly. Deleting it would make
  every update fight the deletion.
- **It's a plain, non-visual way in.** The galaxy shouldn't be the only one (see recommended change
  6).
- **It's light on battery.** It costs far less to keep open than the Starchart.

The widgets read the same data Home does, so the two always agree: dismissing a card in one
dismisses it in both. After living with the Starchart as the front door for a couple of weeks,
removing Home can be decided on what's actually still used there.

**In order:**
1. ~~The Starchart opens first, with a Home button and the setting.~~ Built (change 19).
2. ~~The chat box, going through Sidekick, and the full-chat tab.~~ Built (change 19), with the
   reply glow on the box.
3. ~~Replies under the Overseer, the heartbeat for heavy work, the talking flashes.~~ Built (change
   19). The heartbeat for heavy work already came from change 10.
4. ~~The Welcome back and proactive-card widgets.~~ Built (change 19), with the greeting under the
   Overseer.
5. ~~The voice.~~ Built (change 19): your Piper or RVC v2 model, run on your Mac, timed to the typing.
6. Reduce Motion throughout.

**A note on voices.** The voice is either a text-to-speech model (Kokoro, Piper) or a voice-conversion
model (RVC) applied after ordinary text-to-speech. A character's voice is a real actor's voice:
fine for personal use, but no voice model is bundled with the fork, for rights reasons. You supply
your own.

### True Assistant
**What it will be.** An optional, always-listening voice mode. You say a wake word you choose,
speak a command, and the assistant carries it out and answers in the voice you chose.

**Why.** It puts the assistant in the room with you, not just on the screen. It comes after Ask the
Overseer, which builds the conversation and voice it depends on.

### Time machine (from the original plan)
Scrub back through the Chronicle and watch the galaxy as it was on any day, with notes appearing and
links forming. History only goes back to when the Chronicle started recording.

---

## Recommended next changes

These are changes the fork doesn't have yet, suggested by Claude, the AI assistant Shayaan builds it with. To keep
the list short and useful, each suggestion went through a review by five AI advisors with different
angles: a sceptic, a first-principles thinker, an optimist, an outsider and a pragmatist. They
reviewed each other's answers. Of 12 suggestions, these are the ones that survived, in order. Several
were reworded along the way. One more, insights that propose fixes through Review, has since been
built (changes 3 and 13).

### 1. A "check my setup" button
**Done so far.** The install guide ([Installing Overseer OS.md](Installing%20Overseer%20OS.md)) and
signing read from your own `Signing.local.xcconfig`.

**What's left.** A button in Settings that runs the deploy script's checks and says in plain words
what's missing and how to fix it: signature, wake helper, 3:00 wake, login item.

**Why.** Until someone else can build and run it, none of the other changes can be adopted. When a
build doesn't work, this is the first thing a modder needs.

**First step.** Run the checks from the app and show the results in Settings → System.

### 2. One patch per feature
**What.** Each change in this document packaged as its own patch, listing the files it touches, so
it can be applied alone. Package the ones that conflict least with Sentient OS updates first; the
update pipeline (18) already records which those are. On/off switches per feature could come later.

**Why.** Today the only way in is the whole fork. A modder who wants just the Chronicle, or the
founders weighing one feature for Sentient OS itself, should be able to take that piece. Offering a
piece to Sentient OS goes through their CLA.

**First step.** A patch for the Chronicle (2), the foundation the rest builds on.

### 3. Written trust boundaries
**What.** A short threat model:
- what content the AI reads that someone else controls (emails, messages, web pages)
- what that content can never trigger
- which actions always need you

The safeguards in [Privacy and safety at a glance](#privacy-and-safety-at-a-glance) are the start.

**Why.** An assistant that reads your email can be sent an email written to steer it. Two planned
features raise the stakes: True Assistant, and agents that start on events such as "an email from X
arrived". Both should wait until the rule holds that nothing from outside can set off a risky action
without you.

**First step.** A test that feeds hostile instructions in an email summary through Sidekick and
agents, and checks that nothing acts on them.

### 4. What leaves the Mac, shown in the app
**What.** The two tables in [Privacy and safety at a glance](#privacy-and-safety-at-a-glance), but
inside Settings, with erase and export for each item:
- what goes to which AI, and when
- what's stored on the Mac

**Why.** The first thing a careful person asks about an assistant that reads mail, messages and
(later) the microphone is what gets sent away. It also covers other people's messages, which reach
the AI without their say. Showing this plainly is how you earn trust.

**First step.** Keep the tables in this document current. Build the Settings page after that.

### 5. A complete update gate
**Done so far.** One-click rollback (change 18), and the off switch (**Update automatically**).

**What's left.** Fix the 4 Sentient OS test suites that currently fail on the fork, so the update
gate covers them too.

**Why.** The pipeline installs merged builds while you're away. A gate with known holes isn't one.

**First step.** Find why each of the 4 suites can't see the fork's code.

### 6. Usable without the galaxy
**What.** Reduce Motion respected everywhere, and a plain list view that does everything the
Starchart does, before the Starchart becomes the main screen.

**Why.** If the home screen is retired, anyone who can't use a moving, visual galaxy is shut out.

**First step.** Check every Starchart animation against Reduce Motion.

**Left out on review.**
- **Search that flies to a note, a frame rate that follows the display, sending from a chosen
  inbox, and per-agent run history.** Worth doing, but they're polish rather than recommendations.
- **Agents that start on events.** On hold behind item 3.
- **A shared library of agents and an API for outside actions.** Each one widens what could go
  wrong before the trust boundaries exist.

---

## How changes are built and checked

Every change follows the same routine:

1. **Test.** Each area has a script that compiles the real code and checks it:

   | Script | Covers |
   |---|---|
   | `Scripts/test_chronicle.py` | History, restore, Review, retention |
   | `Scripts/test_overseer_actions.py` | Sidekick's actions |
   | `Scripts/test_agents.py` | Agents, the obelisk, projects, outside agents |
   | `Scripts/test_agent_watch.py` | Agent Watch with the fork's opt-in hooks |
   | `Scripts/test_knowledge_retention.py` | The Starchart's model and steadiness |
   | `Scripts/test_knowledge_insights.py` | Insights and related notes |
   | `Scripts/test_session_memory.py` | Welcome back |
   | `Scripts/test_workspaces.py` | Workspaces |
   | `Scripts/test_overseer_updates.py` | The update pipeline, against throwaway repositories |
   | `Scripts/test_settings_transition.py` | Settings |

   The fork's list is in `Scripts/overseer_test_suites.txt`.
2. **Deploy and verify.** `Scripts/overseer_deploy.sh` builds and installs the app, then checks the
   signature, team, wake helper, 3:00 wake and login item.
3. **Check smoothness.** `Scripts/profile_starchart_zooms.sh` zooms into and out of every solar
   system and reports where the time went. Debug builds log any slow frame to
   `/tmp/sentient-dev.log`, and any slow frame is fixed before moving on.
4. **Try it in the app.**
5. **Commit code and docs separately.** Each area's technical document lives beside its code. This
   document is updated with every change.

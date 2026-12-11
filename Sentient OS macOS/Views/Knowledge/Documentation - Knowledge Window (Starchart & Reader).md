# The Knowledge Window (Views/Knowledge/): the Starchart, reader, editor

The **Knowledge** page in the main window (the home's Knowledge door and onboarding finale open it)
shows the user their own knowledge base at `~/Sentient OS - Knowledge Base/`. Two faces over
the same folder:

- **The Starchart, the default face.** The knowledge base as a galaxy round a radiant light, the Overseer (the fork's replacement for Sentient's black hole): a blinding white point in a warm orange glow, fine rays fanning out in every direction and a long horizontal lens streak. Each top-level folder is a **solar system** orbiting the Overseer: its richest note is the star (with diffraction spikes), the rest are planets on their own orbits around it, and the sparsest notes are dwarf planets on small, eccentric orbits. Notes at the top level drift as rogue planets near the Overseer; the root README is the Overseer itself. Every body glows like a star (sized by richness, twinkling on a stable per-note phase) and every resolved `[[wikilink]]` is a thread. Bodies take their solar system's hue from a ten-colour palette. Clicking a solar system zooms into it: the camera follows it round the Overseer, its orbits are drawn, each planet becomes a translucent glowing hexagon that turns slowly, and the star sharpens to a hard white point with fine, crisp spikes. The first entrance unwinds everything out of the Overseer; within a session the Starchart keeps its camera, its clocks and the open system across Home and reader trips.
- **The reader:** an Obsidian-style split view: a folder-tree sidebar and rendered markdown, with editing, creation, and deletion.

Native toolbar buttons (`SkyDoor`, wearing a muted moving gradient rim so the other face is
discoverable) swap between them; ⌘⇧G either way. In the galaxy, clicking a solar system (or any of its
bodies) zooms into it; inside it, clicking a planet or the star opens that note in the reader. Esc or a
click on empty space zooms back out; Esc in the galaxy leaves for the reader. Back walks the wikilink
trail, and one more Back returns to the Starchart, still inside that system, with the note glowing for
a beat.

**Use with your AIs** is a quiet, permanently labeled action in the page header, visible in both
the Starchart and the Reader. It replaces the former Give AIs Knowledge item on Home. Opening it explains
the optional connection to ChatGPT, Claude, and other AIs, then opens the existing `ConnectAIsView`
setup. There are no automatic prompts or attention badges, and opening it never enables sharing.
It preserves the reader's current note and unsaved edits. The popover closes when leaving Knowledge.

Home ↔ Knowledge expands/retracts from the Knowledge navigation pill using the same bounded reveal
as Settings. The retained page keeps its reader, history and sky model. The Starchart's first
entrance starts after a cancellable 500ms gate so it does not compete with the page reveal; Reduce
Motion and direct secondary-page links skip the delay. Every time the Starchart opens it **arrives out
of a black screen**: the sky waits in black through the page reveal and while the graph builds, then
the first frame with a graph starts a 3.4 s ease-out zoom from 4.5% of the resting zoom (the camera's
own flight, so a re-opened system is followed), the black fading over 1.3 s and the names fading in
over the last part. The entrance sounds and the music start on that same frame, so the audio's zoom
and the picture's zoom line up. Clicks and the HUD wait for the arrival (the published `arriving`
flag is cleared asynchronously, never from the render); Esc still works. Without motion (Reduce
Motion or animations off) there is no arrival and the sounds play at once. Graph builds check cancellation and load revision before
publishing. An authoritative missing-vault result clears stale stars and interaction state; only
the explicit preview factory preserves mock data for a nil vault. Hidden sky, sun, empty-state orb and toolbar clocks pause; the outgoing sky remains
visible through reversal. Leaving explicitly clears focus/popovers and transient editor/navigation
gates, while all navigation still passes Save/Discard/Cancel for unsaved edits.

## Knowledge you can inspect and keep

These views show ordinary Markdown files, so the user can understand what Sentient knows, correct
a detail, add context or use a preferred editor. The graph is another view of the same notes, not a
separate hidden memory store. Local storage and chosen-model inference are separate: a hosted
frontier model can process notes to organize knowledge or carry out a task even when MCP sharing is off.

The root `writingstyle.md` support file is excluded from the tree, search and graph. Its one-time
writing examples remain editable through **Settings → Double Tap → Show writing examples in Finder**.
They are included in Double Tap requests and in the folder if optional MCP sharing is enabled.

## Files

| File | Job |
|---|---|
| `KnowledgeView.swift` | The window: the mode switch, the split view, navigation and the back trail, the editor, create / delete, the unsaved-edits guard, the sidebar's sync status line. |
| `VaultTree.swift` | Data: scans the folder into a `VaultNode` tree (folders including empty ones, `.md` notes, dotfiles skipped, README pinned out as "Overview"), builds the title index (lowercased filename stem → URL, the wikilink AND graph-edge resolver), and reads a note (strips YAML frontmatter, promotes the first `# H1` to the title). |
| `NoteHistoryView.swift` | The reader's History sheet (clock icon): the open note's recorded versions, the lines changed in each, and Restore. Data from the Chronicle; see `Chronicle/Documentation - Chronicle (Knowledge History).md`. |
| `MarkdownView.swift` | A hand-rolled block renderer for the vault's small verified subset (`#`/`##`/`###`, paragraphs, `- ` bullets, `---`, fenced code and box-drawing trees, inline bold / italic / code / links); `[[wikilinks]]` render as sky-blue links over a custom `sentient-wiki:` URL scheme (unresolved ones dim and inert). |
| `Graph/SkyGraph.swift` | Nodes and edges in one pass over the vault: body wikilinks resolved through the title index (`[[X|alias]]` and `[[X#heading]]` handled), domains = top-level folders biggest-first (stable palette; each becomes a solar system), hover-preview lines, and "changed in the last 36 h" flags with a bulk-change guard (a full rebuild must not shimmer the whole sky). Plus a seeded mock graph for previews. Merges entities from the registered sources after the notes. |
| `Graph/SkyEntity.swift` | The entity model: `SkyEntityKind` (note, agent, project, obelisk, wreck, lost) read from the identity's URL scheme (`file:` notes, `overseer-agent:`, `overseer-project:`, `overseer-obelisk:`, `overseer-wreck:`, `overseer-lost:`), clean slug identities, and `SkyEntity`, the value a source supplies (title, preview, solar system by name, links by identity, defining document, weight). |
| `Graph/Derelict.swift` | The Derelict: lost notes (deleted, by you or the knowledge update, and not back) read from the Chronicle with their last version; rebirth (a recorded restore to the old path); the wreck and lost-note sky sources. |
| `Insights/KnowledgeInsightsPanel.swift`, `Insights/RelatedNotesView.swift` | The Starchart's Insights drop-down and the reader's section under a note (may be out of date, suggested links, related notes). Data from `Overseer/Insights/`. |
| `QuickNotes/QuickNotes.swift`, `QuickNotes/QuickNotesPanel.swift` | Quick Notes: the files in `Quick Notes/` (create, save, pin, list, sections, dates, search) and the Notes-style drop-down on the Starchart. |
| `Graph/EntitySource.swift` | `SkyEntitySource` and the registry `SkyEntitySources.all` (empty until the agent registry adds the first). Keeps only titled entities of the source's own kind, once each. |
| `Graph/StarchartOrbits.swift` | Where every body is, every frame, deterministically: the solar systems (star = richest note; planets innermost-richest, Kepler-style periods; dwarf planets eccentric), their bands round the Overseer (one, two or three, biggest systems outermost, turning together so they never collide), rogue planets, the entrance spiral, and `StarchartGeometry` (the disk's tilt and foreshortening, shared with the shader). Its two clocks carry across reloads. |
| `Graph/StarchartSpace.metal` | The backdrop per pixel: deep space, nebulae (sampled from the baked texture), a one-cell-per-pixel starfield, and the Overseer at the centre (`centreLight`: the white point, its hot inner glow, the broad orange glow, the gold aura, two fans of rays from `rayFan` (16 fine, 6 broad, each ray its own angle, length and strength, fading in and out on its own slow cycle) and the horizontal streak; the whole light flares with `beat`), the presence halo and waves (in the notes' tilted plane), and a veil while a system is open. |
| `Graph/NightSkyModel.swift` | The brain: the graph + orbits + camera, advanced once per frame from the Canvas closure (no per-frame published writes), hit-testing (only the open system's bodies inside one), hover / focus / highlight blends, photon pulses, pan and zoom-at-cursor, entering and leaving a solar system (a 1 s camera flight, then following it), the attention set, the sound hooks, and `load()` (a rebuild keeps the clocks and the open system so re-entering never replays the entrance). |
| `Graph/SkyRenderer.swift` | All Canvas drawing, painter's order: orbit rings (open or hovered system) → solar-system names → the center breath → threads (resting ones batched; the hovered body's ignite; in an open system, threads with both ends in it brighten from 0.075/0.05 to 0.10 with `systemBlend` while the rest fade back. Membership is by system, never by a visibility threshold: `vis > 0.99` made every thread count as inside on the last frame of a zoom-out, a one-frame flash) → photon pulses → bodies (points of light in their system's hue; stars with spikes, which sharpen in an open system, where planets become ethereal hexagons: layered glow, faint fill, a rim lit from the star's side, an inner hexagon, spokes and vertex sparks) → the attention pulse → the command layer → titles (zoom-gated, collision-aware). No per-frame blur filters; every glow is a layered gradient. |
| `Graph/StarchartNebula.swift` | Bakes the nebula once (StarchartSpace.metal's `starchartNebula`, at 8 points per pixel over −1024…5120 × −1024…3072 pt, stored ×4 for 8-bit precision) and hands it to the shader as a texture. |
| `Graph/StarchartSound.swift` | The sound design (below): cues decoded into buffers off the main thread by `preload()` and played through an AVAudioEngine on a serial queue (woken on entry, paused after exit), hover throttled with three voices, the music faded in and out and paused while Sentient is in the background, the remembered mute switch. Sounds live in `Graph/Sounds/` (the music is AAC; the cues are WAV). |
| `Graph/NightSkyView.swift` | `TimelineView` + the shader + `Canvas`, the AppKit event catcher (two-finger scroll and drag pan, pinch / wheel / ⌘-scroll zoom, hover, click a system to zoom in, click a body inside to open it, empty click or Esc zooms out), the hover card, HUD whispers (the open system's name, the mute switch, the way back out), the empty state, `SkyDoor`. |

## Entities (more than notes)

Every body in the sky has a kind, and its identity is a URL whose scheme says which: `file:` notes
(and `sentient-example:` in the onboarding example), `overseer-agent:` agents, `overseer-project:`
projects. Notes come from the vault walk; every other kind comes from a `SkyEntitySource`, asked
once per graph build off the main thread. An entity joins the solar system it names (founding one
if no note lives there), or drifts near the Overseer; its links thread to notes or other entities by
identity (unknown ones are dropped); and it moves exactly like a note. A system's star is always a
note while it has one. What differs by kind:

| | Note | Agent / project |
|---|---|---|
| Look | Point of light; a hexagon in an open system | The same, plus a mark: an agent wears a thin dawn-cyan ring with a satellite turning round it, a project four corner brackets |
| Click / Open / History | The note | Its defining document (an agent's contract); nothing if it has none |
| ⌥-drag and "Link … to" | Yes | No (a link is a wikilink written into a note) |
| Select, Ask Sidekick | Yes | Yes; Sidekick's context names it by id (`overseer-agent:morning-brief`) |
| Hover card | Star / Planet · system | Agent (or Project) · system |

Three sources are registered: projects (`ProjectSkySource`, `Overseer Projects/*.md`), agents already
running outside Sentient (`OutsideAgentSource`, look-only), the obelisk at their centre (`AgentObeliskSource`:
the Agents system has no star; an obelisk stands there, and every agent orbits it; that system is out of orbit, held beyond the disk, and clicking the obelisk opens its panel of every agent), and Sentient's own agents (`AgentSkySource`): one body per `Agents/*.md` contract,
threaded to its report note. The contract file is not drawn twice: `SkyGraph.merge` puts the agent
in the contract note's place, keeping its threads. Right-click an agent to approve, run, pause or
resume it, a project to restore its workspaces or save what's open as one (`addWorkspaceCommands`,
see `Overseer/Workspaces/Documentation - Workspaces.md`), and empty sky for "New Agent…". Agents waiting for approval pulse, and the nextNode chime sounds with every pulse while one is on screen (`needsAttention`, `attentionPeriod`). See `Overseer/Agents/Documentation - Agents.md`.

## The reader and editor

Sidebar: a pinned "Overview" (the README), search, disclosure folders (a clipped accordion over a
plain `VStack`, deliberately not `LazyVStack`), a header "+" and a folder-hover "+" and right-click menus
for New note / New folder / Move to Trash. Reader: the rendered note with wikilink navigation, and a
toolbar of Edit, Move to Trash (hidden for the Overview), and an icon-only Reveal in Finder button
with a tooltip and accessibility label, leaving room for the optional AI connections action.

- **Under the note:** what knowledge insights know about it: facts that may be out of date, suggested links (with Link, a recorded change) and up to five related notes, each with why (`RelatedNotesView`). Hidden when there's nothing to say.
- **Code and tree blocks:** fenced code and adjacent box-drawing tree rows render verbatim in monospace, preserving indentation. Fence delimiters are omitted; an unterminated fence still displays its body. Ordinary prose keeps the existing inline markdown and wikilink behavior.
- **Editing:** Edit opens the RAW file (frontmatter included) in a `TextEditor`; Save writes atomically and re-renders. Navigating away with unsaved edits (a sidebar click, a wikilink, Back, or a mode switch) raises Save / Discard / Cancel; nothing is ever silently dropped. `VaultActivity.editorBusy` is set while editing, so the nightly updater skips a cycle rather than race the user.
- **Create / delete:** new notes are seeded `# Title` and open straight into edit; names are sanitized and uniqued. Delete moves notes AND folders to the macOS Trash (recoverable, no confirm). The create prompt is a system alert whose initial key view lands on the button row on macOS 26, so the field's focus is claimed a beat after presentation.
- **Cloud sync:** every save, create, or delete calls `VaultActivity.markChanged()`, which sets the persisted dirty flag and schedules ONE mirror push 30 s after the last change (the timer survives closing the window; a quit mid-debounce is caught by the launch catch-up). The sidebar header shows the state when the mirror is on: a calm white dot (never colored) plus "Synced to Cloud MCP / Will sync soon / Syncing…" with an "Encrypted" tag; mirror off shows "Saved locally on this Mac". A concurrent nightly merge is protected by the updater's swap-time freshness check.

## The Starchart mechanics

`NightSkyModel.tick(now:size:)` runs inside the Canvas closure every frame: it advances the orbits
(the systems go round the Overseer once in 9 minutes; the innermost planets go round their star in about
26 s), eases both motions to a stop while the pointer rests on a body or a link is being drawn, flies
and then follows the camera, eases the per-body ignite blends (the hovered body, its neighbors at 0.75,
the return-from-reader highlight decaying over ~2.6 s), dims the rest while a hover is up, and
schedules photon pulses once the entrance is over. Positions live in the disk's own plane;
`toScreen` / `toWorld` apply `StarchartGeometry`'s tilt (roll −0.18 rad, foreshortened to 0.78), the
same numbers the shader uses, so bodies sit in its clouds. The disk's outer radius follows the
outermost system. The hover card's frame is one source of truth shared by the SwiftUI overlay and the
renderer, so labels never slide under it. Bodies cannot be dragged; a drag anywhere pans.

**A solar system up close.** `enterSystem` saves the galaxy camera, flies in over 1 s to a zoom that
fits the system, then keeps it centred as it orbits (scroll still offsets the view; zooming well out
leaves). Only its bodies answer the pointer; the rest of the chart fades back and the vortex is veiled.
Its orbits are drawn (dwarf planets' dashed), planets' points of light give way to glowing hexagons
(their rim brightest toward the star), and the star's core and spikes sharpen. The HUD names the system
and offers the way back. `leaveSystem` flies back to the saved camera. A Sidekick spotlight closes an
open system first, since its notes may be anywhere.

**The Derelict.** An area of the sky held apart like the obelisk's system, parked opposite it
(lower right, `StarchartOrbits.derelictAngle`, out of orbit). At its centre is a derelict vessel
(`overseer-wreck:derelict`, `SkyRenderer.drawWreck`), loosely after Warframe's Orokin derelicts:
a lancet hull of tarnished ivory with gilded trim and a needle spire, a great golden crescent
arching over it, snapped, its broken piece drifting free, swept blades beneath, a torn breach in
its flank. A fleshy blight overruns it: clustered growths with pustules pulsing a sick amber out
of step, tendrils creeping over the plate and trailing into space, spores drifting off it, and
gilded debris turning round it. Up close: gold lit in a bright band, panel lines and raised
greebles, a row of dead ports with one still faintly lit, grime trailing aft, a highlight along
its back and shadow under its keel, a scorched breach glowing within, veins branching from each
growth and a wet sheen on the flesh. It is
always there, even when nothing has been lost. Round it drift lost notes (`overseer-lost:<path
slug>`, `drawLost`): every note the Chronicle saw deleted that isn't back in the vault, newest first,
at most 60, agents' reports excepted, as guttering ashen embers that become cracked hexagons up
close. The hover card says when and how it was lost (deleted, or dropped by the knowledge update)
and its first words. Clicking a lost note, or right-click → Rebirth…, writes its last version back
where it lived (`Derelict.rebirth`, `Chronicle.restore`, reason `restore`: History shows it and can
undo it); it rejoins its own solar system. A deleted agent drifts here too, and a reborn one asks
for approval again. The sky reloads whenever the vault's note count changes (`LoadKey.notes`).

**A steady galaxy.** A reload (a note added, deleted or moved) never reshuffles the systems:
each keeps the band it had (`StarchartOrbits(previous:)`, `bandByName`), and systems sit on a band
in name order, not size order, so one folder growing or shrinking moves nothing else. An open
system stays open; if its folder is gone, the camera eases back out to the galaxy. Inside a system
nothing rearranges either (`StarchartOrbits.placeSystem`): the star stays the star while it exists,
every surviving planet keeps its own orbit, and only a new planet gets a fresh one (planets used to
be placed by rank, so one deletion moved every planet after it). Each system keeps its colour by
name (`SkyGraph.hues`, carried over in `NightSkyModel.load`), not by its size rank. The sky reloads
whenever the set of notes changes (`NightSkyView.LoadKey.notes`), not only their count.

**Dissolving.** When a note or agent vanishes from the sky and its file is gone (a moved or renamed
note isn't lost), it dissolves where it was (`NightSkyModel.spawnDissolves`, drawn by
`SkyRenderer.drawDissolves`): a flash as the body gives way, then a dozen shards and a stream of
embers, each on its own curve, drift to the Derelict's wreck, cooling from white to amber, and the
wreck glows as they land. Its lost note stays hidden until they arrive (`lostReveal`, ~3 s in),
then fades in. More than 12 at once is a bulk change (the knowledge update) and gets no show; a
static sky (animations off) skips it. Right-click a note → Move to Trash… sends it to the macOS
Trash as a recorded change (History shows it), so it dissolves and can be reborn.

**Coalescing.** The other way round: an agent that appears in the sky (created from New Agent… or
the obelisk, reborn, renamed) gathers out of light where it will be (`NightSkyModel.spawnBirths`,
drawn by `SkyRenderer.drawBirths`). For 2 s, 44 motes spiral in on tightening curves with short
trails, a stream of cyan light runs to it from the obelisk along a bowed path, and a core gathers
and brightens; then a white flash and a ring as the body forms (`birthReveal` fades the body, its
attention ring and its name in around the flash), and a few sparks settle by 3.8 s. The obelisk
glows with it (`birthGlow`: rising with the light, peaking at the flash, easing back; added to its
glow in `drawStars` plus a bloom), and its `.obelisk` sound plays as it starts. It waits for the sky
to be showing (like dissolving), never runs on the first load, and skips more than 6 at once or a
static sky.

**Quick Notes.** Under the top-right "The Starchart" capsule sits a "Quick Notes" capsule of the
same look; it drops down `QuickNotesPanel`, laid out like the iPhone's Notes app: a large title,
search (every word, case ignored), sections (Pinned, Today, Yesterday, Previous 7 Days, Previous 30
Days, then by month) of grouped rows with title, date and preview, the note count and a compose
button (⌘N) at the bottom. A note opens in place ("‹ Quick Notes" goes back); it saves as you type,
its first line is its title, and a note left empty is discarded. Right-click a row (or use the
note's toolbar) to pin or delete; delete moves it to the macOS Trash as a recorded change. Each is a
Markdown file in the vault's `Quick Notes/` folder (`QuickNotes.swift`; a pin is `pinned: true`
frontmatter). They're vault notes (the reader, search and Sidekick see them) but stay out of the sky
and the Derelict, and knowledge updates keep the folder as it is (`OverseerAgentRegistry.preservedFolders`).
Sidekick adds to them with `overseer_add_note` (below). Opening the obelisk closes the drop-down.

**Insights.** Under Quick Notes sits an "Insights" capsule with how many suggestions are waiting; it
drops down `KnowledgeInsightsPanel` (the two drop-downs never show at once): missing links (Link,
with Undo), facts that may be out of date, possible duplicates and emerging topics, each with
Dismiss, and Refresh. In the sky, suggested links are ghost threads (faint dashed blue, static),
a note with an out-of-date fact gets a broken amber ring and the fact on its hover card, and the
open system's one-line summary sits under its name. See
`Overseer/Insights/Documentation - Knowledge Insights.md`.

**Attention.** Notes changed by the nightly AI update and still waiting in Review pulse with an
expanding amber ring and a warm glow; their hover card says so. KnowledgeView passes them in
(`attention:`) whenever it reloads. Agents waiting for approval join them. Every waiting body keeps
one shared 2.2 s beat (`NightSkyModel.attentionPeriod`): its ring is born on the beat and the
nextNode chime sounds with each beat while one is on screen.

**Sound design** (`StarchartSound`, Knowledge window only; embedded examples are silent):

| Moment | Sound |
|---|---|
| Entering the Starchart | `UIStarchartZoomEnterRedux` + `UIStarchartEnterRedux`, and the music `UIStarchartLoopRedux` fades in under them and loops |
| Leaving it | `UIStarchartExitRedux`; the music fades out (opening a note leaves quietly: its own sound already played) |
| Zooming into / out of a solar system | `UIStarchartGalaxyZoomInRedux` / `UIStarchartGalaxyZoomOutRedux` |
| A note needs you (it pulses) | `UIStarchartNextNodeRedux`, once after the entrance when any note is waiting, and when a new one appears |
| Sidekick needs you (the Overseer beats) | `UIStarchartNextNodeRedux`, once when it starts waiting |
| Sidekick thinking or working (the Overseer's heartbeat) | `UIStarchartNextNodeRedux` on every beat (two voices, so they overlap) |
| Opening a body | `UIStarchartPlanetTeleportRedux` |
| Selecting a body (⌘/⇧-click) | `UIStarchartClickNodeRedux` |
| Deselecting (or clearing the selection) | `UIStarchartPlanetDeselect` |
| Hovering a planet, star, rogue planet or the Overseer | `UIStarchartPlanetHoverRedux` (quiet, throttled) |

The music pauses while Sentient is in the background and resumes when it returns. Hovering the speaker
button at the top right cascades three sliders down out of it (`StarchartSound.Channel`: music,
effects, voice; each in `starchart.volume.<channel>`; the bubble transition, staggered
`NightSkyView.cascade` = 0.055 s apart, folding from the bottom; only in the view tree while open).
Effects set the cues' mixer, music the loop's share, and the Overseer's voice reads its own
(`StarchartSound.effective(.voice)`). The speaker button mutes and unmutes all three
(`starchart.volume`, now 0 or 1); a slider moved while muted unmutes. `StarchartSound.migrate`
runs once: the old single level becomes each channel's, the button on (or off if it was 0; a
Starchart muted with the old switch, `starchart.soundMuted`, counts as 0).

The volume sliders, Quick Notes and Insights share `StarchartBubble.swift`: `.bubble(anchor,
delay:, outDelay:)` scales from 0.5 at the anchor with a 5 pt blur and fade, on `Animation.bubble`
(spring 0.42 s, damping 0.66) in and `bubbleOut` (0.28 s, 0.92) out; `BubbleButtonStyle` swells
1.04 on hover and squeezes 0.92 when pressed.

The optional Home showcase reuses this same view and renderer with `SkyGraph.onboardingExample()`
and `NightSkyModel.preview(graph:)`. Its `sentient-example:` URLs are in-memory identities, never
vault files. Embedded mode hides the full-window HUD, does not claim keyboard focus, plays no sound,
and opens a note on click instead of zooming. A fitted camera keeps the sample inside compact
viewports; hover-card positions are clamped to the viewport. Ambient animation can pause
independently of input: pan, zoom, hover and solar systems still work under Reduce Motion (the
camera moves at once instead of flying).

## Presence (the Overseer shows what Sidekick is doing)

The Overseer and the threads wear the app's presence signal: a coloured glow (none while Sidekick thinks or works: the Overseer beats like a heart instead, `NightSkyModel.starchartLook` and `workWeight`), brightness, a neural relay of light along every thread while Sidekick thinks or works, a heartbeat
and the "a note needs you" chime while it waits for the user, green or red rings emanating from the
centre on a finish or failure, and light flowing down the threads into the Overseer while the
knowledge base updates. The HUD names the state. See `Overseer/Documentation - Overseer (Actions).md` (Presence).

## The command surface (acting from the sky)

The Starchart is also a place to act, not only to look. `NightSkyView` takes an optional
`SkyCommands` (history, link, ask); KnowledgeView supplies it, and embedded examples and previews
pass nil and stay look-only.

- **Select:** ⌘- or ⇧-click toggles a body. Selected bodies wear a turning dashed ring and are always
  named. A plain click on empty space in the galaxy, Esc, or Clear deselects. Selection is kept by URL across reloads
  (`NightSkyModel.selection`).
- **Link:** ⌥-drag from one star to another draws a thread; releasing on a star appends
  `Related: [[Target]]` to the first note. A bar at the top says what happened and offers **Undo**
  for 8 seconds. Undo only puts the note back if nothing changed it since.
- **Right-click a body:** Open, Zoom into its solar system (in the galaxy), Show History, Select/Deselect, Link the selected stars to this one,
  Ask Sidekick about it (or about the whole selection). Right-click on empty sky with a selection:
  Ask Sidekick, Clear Selection.
- **Selection bar** (bottom, while stars are selected): Ask Sidekick, Open and History for a single
  star, Clear.
- **Ask Sidekick** selects those stars, opens Sidekick's field with "About “A”, “B”: " (only if
  the field is empty), and the selection reaches Sidekick's SENTIENT STATE context as
  `selected_stars` (the open solar system, if any, as `open_solar_system`).

Links go through `KnowledgeEdits` (Overseer/), the same code Sidekick's `overseer_link_notes` uses,
recorded in the Chronicle with reason `editor`, so each one is also in the note's History.

## Design notes: the "Starlight" scheme

OLED-black reading pane against a moonlit-slate sidebar (`Theme.panel`, a cool graphite; the earlier
warm/amber identity read as a borrowed brand hue). Color means "alive / tappable": `Theme.knowledgeAccent`
(starlight periwinkle #8ea6ff) for selection and interactive chrome, `Theme.knowledgeLink` (a solid,
minimalist sky blue #6fb6ff, no gradients) for wikilinks, `Theme.dawnCyan` for the sky's "changed last
night" shimmer; bullets and everything non-interactive are neutral ink. Serif is the face of note names
only (the reader's title and headings, hover-card titles, star labels); all chrome speaks the SF display
voice. `WindowChrome` forces the transparent title bar at launch.

## Rules

- All navigation funnels through the unsaved-edits guard.
- No per-frame `@Published` / `@State` writes in the sky; no per-frame blur.
- Keep the backdrop cheap: it runs for every pixel at Retina, 60 times a second. Anything
  low-frequency and static (the nebula) is baked, not recomputed; the starfield evaluates only the
  pixel's own cell; nothing inside the shadow computes the sky. Measured on an M5 at 2880×1800:
  9.7 ms per frame before these rules, 2.25 ms after. Time a change with a compute kernel that
  calls `starchartSpace` (define `stitchable` empty first), not with ImageRenderer.
- No audio call on the main thread. Cues are decoded into PCM buffers and played through an
  `AVAudioEngine` whose player nodes are already connected; every audio call (and the music's
  AVAudioPlayer) runs on one serial queue. The engine is woken when the Starchart opens
  (`wake()`, before the graph loads) and paused 4 s after it closes (`sleepSoon()`). An
  AVAudioPlayer's first `play()` blocked the main thread for ~220 ms on the entrance frame.
- Take first-use costs before they can land mid-animation: `StarchartWarmup` compiles the space
  shader (`Shader.compile(as:)`) and loads the title fonts when the view mounts.
- Scope SwiftUI animations to the overlays (HUD, hover card); a transaction on the whole stack also
  wraps the live sky on every hover and zoom.
- Note titles never pop: each tries four spots round its body (below, above, right, left), keeps
  the one it had while it is free, and fades on any change (`NightSkyModel.labelMemory`). Inside
  an open solar system no name is dropped; a crowded one dims. Title sizes are measured once.
- No text layout per frame: solar-system names are set once into images (`SkyRenderer.systemLabel`)
  and drawn as images. Resolving tracked text for every label every frame cost more than drawing
  every star and dropped frames while zooming.
- The Canvas rasterizes asynchronously (`Canvas(rendersAsynchronously: true)`): encoding it for
  the GPU on the main thread was about a quarter of the main thread while zooming. Its closure
  still runs on the main thread (DEBUG logs if it ever doesn't).
- DEBUG builds log every frame gap over 45 ms while the sky animates, and over 24 ms while the
  camera moves ("Starchart hitch: … ms · zooming in · app in front") to `/tmp/sentient-dev.log`,
  and any frame whose tick + draw takes over 12 ms (6 ms while the camera moves). Gaps tagged
  "app in background" are macOS throttling a hidden window, not the sky. These only see the main
  thread: for drops they miss, record Instruments' Animation Hitches template against the app
  (`xcrun xctrace record --template 'Animation Hitches' --attach <pid>`) and compare the hitches,
  app-update and render tables.
- Animated chrome outside the Canvas is drawn by the GPU. The toolbar door's moving rim
  (`SkyDoorRim`: a turning conic gradient, blurred, stroked round a capsule, 30 times a second) is
  wrapped in `.drawingGroup()`, with 4 pt of padding inside the group for the blur. Without it,
  SwiftUI painted it on the CPU on the main thread: a Time Profiler run of the zoom bench put it at
  about a ninth of the main thread (824 samples in the conic shader alone, 3,259 in layer painting),
  enough to drop zoom frames. After: 0 in the conic shader, 1,949 in layer painting.
  `test_knowledge_retention.py` checks the rim stays in a drawing group.
- To profile zooms, run `Scripts/profile_starchart_zooms.sh` against a DEBUG build with the
  Starchart open. It records Time Profiler for 35 s while posting
  `com.overseeros.debug.starchartZoomBench`, which makes `NightSkyModel.runZoomBench()` enter each
  solar system for 2.5 s, leave, and wait 2 s ("Starchart bench: start/end" in the log), then prints
  the main thread's share in the sky's draw and tick and in CPU layer painting. Keep the window in
  front: a background window is throttled.
- Titles: `SkyRenderer.warmTitles` measures and resolves four not-yet-seen titles a frame while the
  camera rests (`titleSizes` caches sizes), so the first zoom after launch doesn't lay out every
  name it reveals in one frame.
- The disk's tilt lives in `StarchartGeometry` only; the shader receives it, never hard-codes it.
- Resolve live-vault wikilinks through `KnowledgeVault.titleIndex`; synthetic preview graphs use
  only their explicitly supplied in-memory note identities.

## Related docs

`Vault/Documentation - Knowledge Base (Vault).md` (what writes the folder), `Cloud/Documentation - Cloud - MCP Mirror.md`, `Overseer/Documentation - Overseer (Actions).md` (presence, spotlight, context), `Overseer/Insights/Documentation - Knowledge Insights.md` (the Insights drop-down, ghost threads, related notes), `Views/Documentation - Views - Home, Processing & Shared UI.md` (`Theme`, `Orb` performance rules).

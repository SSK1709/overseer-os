# Ask the Overseer (Overseer/Ask/): the Starchart as the front door

The Overseer is Sidekick, drawn in the sky instead of the notch: one assistant, two faces. This
folder holds its Starchart front end. Nothing here is a second assistant. Everything goes through
Sidekick's `CommandCoordinator` and its one `SidekickConversation`.

Built so far: step 1 (the Starchart opens first) and step 2 (the chat box and the full
conversation). The plan, in order: replies under the light, the heartbeat and talking flashes;
the Welcome back and proactive-card widgets in the box; a voice; Reduce Motion throughout. See
`Overseer OS.md`, change 19 and Planned.

## The front door (`OverseerFrontDoor.swift`)

`overseer.frontDoor` in UserDefaults: `starchart` (default) or `classic`. Settings → Sidekick →
Ask the Overseer → Open to.

- **Launch.** `RootView.onAppear` calls `MainNavigation.land(on:)`, which sets the page with no
  transition and only when nothing has navigated yet (`previousPage == nil`, still on Home).
- **Reopen.** The Dock and menu bar go through `HomeWindowOpening.openFrontDoor()`. Every other
  `HomeWindowOpening.open()` caller (Sidekick's transcript from the notch, update notices,
  onboarding) still opens Home on purpose.
- **The way back.** With the Starchart as the front door, Knowledge's `HomeNavigationButton` reads
  **Classic view** (`classic: true`).
- Home's code is untouched, so upstream merges stay clean.

## The chat box (`OverseerChatBox.swift`)

Overlaid at the bottom of the Starchart by `KnowledgeView.overseerBox`. The overlay is the box's
own size, because anything spanning the sky would take its clicks. Sky mode only.

- **Composer.** `SidekickComposer` with `placeholder: "Ask the Overseer…"`, `autoFocus: false`
  (the sky needs the keyboard for Esc and zoom) and `glassTint: .black.opacity(0.55)` (darker,
  still see-through; `SidekickGlass.tint`).
- **Presentation.** `KnowledgeView` owns its own `SidekickPresentation`, so the Starchart's scroll,
  follow and paging state never fights Home's (`AppState.sidekickPresentation`).
- **The notch.** `CommandCoordinator.starchartChatFocused` is true while the box is on screen in the
  key window (`SidekickWindowPresence`). Together with `homeWindowFocused` it decides whether the
  notch shows a finished reply (`mainWindowShowsChat`).
- **Read receipts.** `conversation.isVisible` is true only while the panel is open in the key
  window.
- **Ask about stars.** The selection's **Ask Sidekick** writes "About “A”, “B”: " into the draft
  (if empty) and focuses the box.

### The conversation, growing out of the box

The box and the conversation are one glass shape (`sidekickGlass` on the container; the composer
is `bare`, with no glass of its own). Above the field sits `SidekickTranscript`, at most 55 % of
the sky (220 to 520 pt), then a hairline. It opens on send (`onAccepted`), when a task asks a
question, and on a navigation request.

Motion (`OverseerChatBox.Motion`):

| | |
|---|---|
| Rise | `spring(response: 0.38, dampingFraction: 0.8)`: the top edge rises, about 5 % past, and settles |
| Text in | `easeOut(0.2)` after 0.14 s |
| Text out | `easeIn(0.12)` |
| Sink | `timingCurve(0.5, 0, 0.75, 0.3, duration: 0.26)`: eases in |
| Reduce Motion | `easeOut(0.14)` |

The transcript keeps its full height inside a frame that grows from 0 (bottom-aligned, clipped),
so only the frame animates. It's mounted collapsed and risen on the next frame. After the sink
finishes (`withAnimation` completion) it's removed from the tree. **Keep it that way:** AppKit
views (the transcript's scroll view, the window probe) take clicks by AppKit's own hit-testing,
even under `allowsHitTesting(false)` or at opacity 0, and anything over the sky blocked its clicks
in the first version. For the same reason `SidekickWindowPresence` is a zero-size background.

### The reply glow (`OverseerReplyGlow`)

An angular gradient in `GlowHalo.stops` stroked on the box's border: a 1.25 pt line plus a
blurred 6 pt one. Strength is 1 when an assistant message lands (`previewMessage` changes to an
`assistantMessage`; held 2.6 s), 0.45 while a run is going, and otherwise 0. It fades in over
0.3 s and out over 1.2 s. It turns at 40° a second through a 30 fps `TimelineView`, paused when
the glow is off or under Reduce Motion.

## Verification

- `Scripts/overseer_deploy.sh`, then check that the app opens to the Starchart, Classic view goes
  to Home, the tab opens and closes the conversation, and the sky still takes clicks around the
  box. Check clicks with the window in front: the sky's view doesn't take the first click in an
  inactive window, so background clicks (for example from computer use) never zoom.
- `Scripts/profile_starchart_zooms.sh` with the box on screen.

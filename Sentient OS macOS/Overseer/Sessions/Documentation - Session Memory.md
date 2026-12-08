# Session memory (Overseer/Sessions/): where you left off, and Welcome back

When you come back to the Mac after a while, Home shows a **Welcome back** capsule. It opens a
drop-down that answers two questions: what was I doing before I left, and what happened while I
was gone. Everything it uses stays on this Mac.

## What it records

`SessionMemory.Log`, in `Application Support/SentientOS/Sessions/sessions.json`:

- **Stints:** the stretches you were at the Mac. You count as present when you used the keyboard,
  mouse or trackpad in the last 5 minutes, the screen is unlocked and the displays are awake. A dark
  wake (the overnight run's 3:00 wake) has its displays asleep, so it is never you. A gap of more
  than 5 minutes starts a new stint.
- **Notes you opened** in Knowledge's reader (from `KnowledgeView`'s Sidekick focus).
- **Apps and documents**, only with **Settings → Sidekick → Remember apps and documents** on (off by
  default, key `sessionMemory.rememberApps`): the app in front, and with Accessibility granted,
  its focused window's title and document path (`AXTitle`, `AXDocument`, with a 0.25 s timeout so a
  stuck app can't hang Sentient). Sentient itself, the lock screen and password managers (1Password,
  Bitwarden, LastPass, Dashlane, Enpass, Keychain Access, Passwords) are never recorded.
- **The latest return:** away from / back at, and whether you dismissed its briefing.

Everything older than 14 days is dropped, and each list is capped (400 stints, 300 note visits,
3,000 app visits). The file is outside the vault, so the MCP mirror never sees it. **Forget what's
remembered** in the same Settings group erases it, and so does Factory Reset.

`SessionRecorder` checks once a minute, and also on wake, unlock, screen wake, app switch and when
Sentient comes to the front. It writes at most every 2 minutes, and at once on sleep, lock, quit and
every return.

## Welcome back

A return is being back after **30 minutes or more** away (including with Sentient quit or the Mac
off). Home's top bar then shows **Welcome back** with a count, after Proactive, until you press
Dismiss or the next return replaces it. The drop-down (`WelcomeBackPanel`):

- **Where you left off:** in the stint you left, up to 3 hours back: the notes you had open (newest
  first, ones since deleted left out) with **Open**, and, if remembered, apps you used for at least
  a minute, with time spent, documents and window titles, and **Reopen** (opens the documents in
  that app, or just the app). **Reopen all** does both and lights the notes in the Starchart.
- **While you were away**, from the Chronicle and the agents:
  - notes changed, grouped by who: the knowledge update, Sidekick, you in Knowledge, History
    restores, and changes from outside Sentient. A note that a named change touched is not also
    counted as outside (the Chronicle records what it finds before each change as `outside`).
    **Show** lights them, and appears only while one of them still exists;
  - AI changes waiting for review, with **Review**;
  - agents that ran (or failed), with their report's first line and **Report**;
  - agents waiting for your approval;
  - new insights (a reading written while you were away), with **Open**.

The briefing is built off the main thread and rebuilt whenever Sentient comes to the front, so it
stays current (a review you finished drops out). If it has nothing to say, there's no capsule.

## Sidekick

`overseer_since_you_left` (read) returns the latest return as JSON: how long you were away, where
you left off and what happened since, plus whether apps and documents are remembered. It reads the
record in memory, so notes opened a moment ago are included. Use it for "where was I", "what did I
miss", "what was I working on before lunch".

## Files

| File | Job |
|---|---|
| `SessionMemory.swift` | Pure Foundation: the record, presence and returns, note and app visits, pruning, ignored apps, the briefing, storage, Sidekick's JSON. |
| `SessionRecorder.swift` | The live side: presence checks (idle time, lock, display sleep), notifications, the front app through Accessibility, batched writes, the briefing for Home, Dismiss, Forget, reset. |
| `../Actions/SessionActions.swift` | `overseer_since_you_left`. |
| `../../Views/Sessions/WelcomeBackView.swift` | Home's capsule and drop-down. |

Hooks: `AppState.startAfterHome` starts it, `KnowledgeView` reports the open note,
`HomeView.topBar` shows the capsule, `ProactivePane` has the setting and Forget, `FactoryReset`
erases it.

## Verification

```sh
python3 Scripts/test_session_memory.py
```

Compiles `SessionMemory` in Swift 6 and checks stints, returns and their thresholds, note and app
visits, the briefing (left-off notes and apps, the stint boundary, change groups and their labels,
outside not double-counted, agent runs, waiting agents, reviews, new insights, an empty briefing),
ignored apps, pruning and caps, storage, a new return reopening a dismissed briefing, and Sidekick's
JSON. Source checks confirm the privacy wiring: apps off by default and only recorded with the
setting, no presence while locked or asleep, ignored apps filtered, Accessibility with a timeout,
Factory Reset, and the hooks. `test_overseer_actions.py` checks the Sidekick action.

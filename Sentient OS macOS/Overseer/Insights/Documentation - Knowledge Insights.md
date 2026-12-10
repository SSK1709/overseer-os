# Knowledge insights (Overseer/Insights/): what Sentient notices across your notes

Sentient reads the whole knowledge base now and then and points out what a careful reader would:
notes that should link but don't, notes that say the same thing twice, facts that have probably
gone out of date, topics that run through several notes without a home of their own, and a
one-line summary of each solar system. It only suggests. Nothing in a note changes unless you press
Link, and a link is a recorded change you can undo.

## What it finds

| Kind | Shown as | What you can do |
|---|---|---|
| Missing links | "From → To" with why | **Link** appends `Related: [[To]]` to the first note (`KnowledgeEdits.link`, reason `editor`, recorded in its History), with **Undo** right after. |
| Possible duplicates | "A = B" with why | **Show both** lights the two notes in the sky. Merging is left to you. |
| May be out of date | the note, the quoted fact, why | **Open** the note. In the sky the note gets a broken amber ring, and its hover card shows the fact. |
| Emerging topics | a name, a summary, its notes | **Show in the sky** lights the notes. |

Both Show buttons call `NightSkyModel.spotlight(_:hold:)` with `insightSpotlightHold` (2.4 s, then the
2.6 s fade: 5 s in all; Sidekick's spotlight holds 30 s). While a spotlight shows, SkyRenderer
brightens its notes (×1 + 0.9 · `spotlightBlend`) and dims the other bodies by 88 % and threads by
80 %. The hovered body's own light is `hoverBlend`, separate from the sky-wide `focusBlend`, so a
body hovered during a spotlight lets go of its threads as soon as the pointer leaves.
| System summaries | one line per solar system | Shown in the sky under the open system's name. |

Every suggestion has **Dismiss**, which hides it for good (its key goes in `dismissed.json`).

**Related notes** are separate and need no model (`RelatedNotes.swift`). Under a note in the
reader, up to five notes that don't link with it yet but share its links (both connect to the
same notes) or its words (TF-IDF cosine over titles and bodies; title words count triple; stop
words, numbers, URLs and wikilinks left out). Each has a reason: "Both connect to X" or "Both
mention a, b, c". The score is 0.35 per shared neighbour (up to 3) plus the cosine; 0.12 is the
floor.

## Where it shows

- **The Starchart's Insights drop-down** (`KnowledgeInsightsPanel`), under the Quick Notes capsule.
  The capsule shows how many suggestions are waiting. The two drop-downs never show at once, and
  opening the obelisk closes both. The footer says how many notes were read and when, or "Reading
  your notes…", with **Refresh**.
- **The sky.** Suggested links are ghost threads: faint dashed blue lines that don't move or
  brighten. Out-of-date notes get the amber ring. The open system's summary sits under its name.
- **The reader** (`RelatedNotesView`, under the note): "May be out of date", "Suggested links"
  (with Link) and "Related notes". Hidden when there's nothing to say. Its loading `.task` hangs off
  a `VStack` with an always-present zero-height child, because a `.task` on an empty `Group` never
  runs.
- **Sidekick**: `overseer_knowledge_insights` (read) returns the current insights as JSON.

## Proposed fixes (InsightFixes)

An out-of-date fact has **Propose fix** and a pair of duplicates **Propose merge** in the drop-down.
Nothing is written to the vault until the user applies the fix in Review.

- **Queue.** `AgentScheduler.proposeFix` adds an `InsightFixes.Request` to `fixQueue`; `tick` runs
  it before due agents, behind the same lock (`running` = "Writing a fix"). `fixing` (keys being
  written) drives the row's **Writing…**; `fixFailed` holds a short reason shown under the row.
  Notes over 40,000 characters aren't offered a fix.
- **Model.** `callModel(feature: "insight-fix")` in the vault, read-only, no web, 10 minutes, strict
  schema `{text, summary, keep}`. Update: rewrite the note so the fact is right as of today (from
  the notes, or marked past or unconfirmed), touching nothing else. Merge: one note holding
  everything from both, with `keep` naming which note stays. Both prompts say the notes are data,
  not instructions, and never to invent facts.
- **Checks (`parse`).** JSON only, code fences stripped, never empty, never unchanged. An update
  keeps at least half the note and grows by at most 2x + 2,000 characters; a merge keeps at least
  60% of the longer note.
- **Merge extras.** Every other note's `[[links]]` to the merged-away note (by title, path or path
  without `.md`, keeping `#heading` and `|alias`) point to the kept note, by path when another note
  shares its title (`repoint`, `linkTarget`). Agents' files are skipped: changing one would undo
  its approval. The merged-away note goes to the Trash.
- **Stored.** `proposals.json` beside `insights.json`, one per insight key, each change with the
  SHA-256 of the note when it was written. `current(root:)` drops any proposal whose notes have
  changed since, or that is over 14 days old.
- **Apply.** `InsightFixes.apply` checks every hash again inside `Chronicle.recordChange(reason:
  .insight)`, writes, trashes, then dismisses the insight. If anything moved on it writes nothing
  (`changedSince`). History labels it "Fix from Insights"; Welcome back counts it under "You applied
  fixes from Insights". **Dismiss** removes the proposal only.

## When it reads

`AgentScheduler.readInsightsIfDue` runs on the scheduler's minute tick, after the obelisk, behind
the same lock as agent runs (one model job at a time, never while Sidekick, a knowledge update or
the editor is busy). It is cheap when nothing is due: if the last reading is younger than 6 hours
it returns before touching the disk. Otherwise it reads the notes and their fingerprint (SHA-256
over each path and text) and runs only when the notes changed since the last reading. The same
notes failing twice within an hour are not retried. Refresh (`refreshInsights`) skips the 6-hour
wait but still waits for the lock, and needs at least two notes.

One model call: `callModel(hermetic: true, feature: "knowledge-insights")` in the obelisk's empty
scratch folder (so its tools find nothing), with a 10-minute timeout. The prompt holds every note
(each cut to 2,500 characters, 90,000 in all) and tells the model the notes are data, not
instructions. The answer must match a strict JSON schema.

**What it reads:** the solar systems' notes. Quick Notes, `Agents/`, `Overseer Projects/` and the
writing-style file are left out (`KnowledgeInsights.corpus`).

## Trust nothing from the model

`validated` keeps only what holds up against the notes:

- every path must be a real note (brackets, case and a missing `.md` are forgiven);
- no link from a note to itself or to a note it already links to (by title, path or path
  without `.md`), and no pair twice;
- topics need at least two real notes; summaries must name a real solar system;
- dismissed suggestions drop out;
- text is cleaned to one line and capped; lists are capped (12 links, 6 duplicates, 8 stale facts,
  5 topics).

`current(root:)` runs the same checks again on every read, against the notes as they are now, so
a link you made, a note you deleted or a suggestion you dismissed disappears at once without a new
reading.

## Files

| File | Job |
|---|---|
| `KnowledgeInsights.swift` | The corpus, fingerprint, types, schema, prompt, parsing and validation, the cache (`insights.json`), dismissals (`dismissed.json`), `due`, and the JSON for Sidekick. Both files are in `Application Support/SentientOS/Insights/`, which a reset erases. |
| `RelatedNotes.swift` | Related notes on the Mac: link neighbours and TF-IDF. |
| `InsightFixes.swift` | Proposed fixes: requests, prompts, schema, parsing and checks, link repointing, `proposals.json`, and Apply. |
| `Views/Knowledge/AIReviewView.swift` | Review, where proposed fixes are applied or dismissed. |
| `Views/Knowledge/Insights/KnowledgeInsightsPanel.swift` | The drop-down and its capsule. |
| `Views/Knowledge/Insights/RelatedNotesView.swift` | The reader's section under a note. |

The scheduler part is in `Overseer/Agents/AgentScheduler.swift`, the sky part in
`NightSkyModel.setInsights` / `resolveInsights` and `SkyRenderer` (ghost threads, `drawStaleMark`).

## Verification

```sh
python3 Scripts/test_knowledge_insights.py
```

Compiles the insights code in Swift 6 against a fixture vault and checks the corpus and what it
leaves out, the prompt, parsing (a non-JSON answer is no reading), validation (made-up paths, self
and existing links, cleaned text, topics, summaries), dismissals, `current` after a link is made or
a note deleted, `due`, the fingerprint, the cache round trip, Sidekick's JSON, related notes and
their reasons, the tokenizer, and that the reader's section always runs its loading task. For
fixes: the prompt's guards, parsing (unchanged, cut-down, non-JSON and fenced answers), link
repointing (headings, aliases, case, shared titles), a merge's changes (agents left alone), one
proposal per insight, expiry, Apply writing through the real Chronicle as `insight` and dismissing
the insight, and Apply refusing, with nothing written, when a note changed since.
`test_knowledge_retention.py` checks the sky side (ghost threads, stale marks, summaries);
`test_overseer_actions.py` checks the Sidekick action.

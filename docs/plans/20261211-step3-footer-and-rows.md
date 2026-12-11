---
reader: the agent building step 3 of the audit rulings, and the owner if they want to check the shape first
---

# Step 3: one footer and one row shape

<!-- sessions: sb-audit-4e@2026-12-11 -->

Step 3 makes every tab's footer and rows follow one shape, as the owner ruled on
2026-12-11 (`20261211-audit-rulings.md`). This page fixes the shape, then lists
what each tab feeds into it. Nothing here is built yet.

## The footer

At rest the footer reads `⏱ Read 2m ago · <icon> <what it depends on>`, then the
build id and the refresh button on the right. Either half is left out when the
tab has nothing true to put there. A toast still replaces the line briefly, as it
does today.

The sentence each tab shows now moves behind the (i) in the header. The (i)
already pins the key hints, so when it is on, the hint strip carries that
sentence too.

A read time is shown only where something really records when the data was
read. A tab that reads live from macOS, or polls every few seconds, shows no
age: "just now" forever says nothing.

| Tab | Read time from | Depends on (icon, phrase) |
|---|---|---|
| Approvals | none, it polls every 5 s | `hand.raised` Claude sessions |
| Agents | the policy store's `loadedAt` (`Policy.swift:329`) | `bolt` Claude hooks |
| Usage | the usage reading's own date (`Usage.swift:348`) | `chart.bar` Claude and Codex |
| Claude MCP, Hooks, Queue, Ledger, Library | `catalogReadAt` (`Policy.swift:471`, private today, to be exposed) | `folder` ~/.claude |
| Machine, Runtime | the machine snapshot's time (not recorded today; add it where the snapshot is taken) | `desktopcomputer` this Mac |
| Controls | none, read live | `apple.logo` macOS |
| Home | the bulb scan's date (`Lights.swift:361`) | `wifi` bulbs on the LAN |
| Remote | the snapshot's time, as Machine | `terminal` csync |
| Notes | the last sync (NotesSync, to be exposed) | `arrow.triangle.2.circlepath` GitHub |
| Saved | none recorded | `bookmark` the notes folder |
| Timers | none, live | none |
| Settings | none | none |

**Status, 2026-12-11 16:15: the footer is built and installed, and the suite
passes (129 passed, 0 failed).** Frames read so far:

- Controls in light shows "macOS" and the build id.
- Controls with hints on shows the tab's sentence.
- Agents in dark shows "Claude hooks". The snapshot draws before the policy
  store's first read lands, so its "Read" age appears only in the live app,
  which is UNCONFIRMED on screen.

Still open:

- Machine, Runtime and Remote show no age yet. Their snapshot time would be
  recorded in `App.swift`, which another session is editing.
- The age refreshes with the panel's 30-second ticker, which runs only while
  the panel is open.

## The row

The owner's rule: one line, with icons or coloured status dots. A second line is
allowed only when it is the chosen value in a few words, or "Default is X" with
undo and then snooze, all in the snooze grey.

Three row templates cover every tab seen in the audit frames:

1. **Switch row:** title, status dot or icon, control on the right. For example
   Controls, Runtime services, Agents policies.
2. **Item row:** title, one short state on the right (a count, "done", an age),
   with detail when the row opens. For example Queue, Ledger, Library, Claude
   MCP, Approvals.
3. **Setting row with a default:** title, control, and a second line "Default is
   X ↶ ⏸" in grey. For example the Usage thresholds and changed Agents policies.

What moves into the opened row: proposal bodies, plugin descriptions, cron
descriptions, commands and paths, and the repeated approval sentence.

## The 24-hour fold

Anything ended, gone off or done for more than 24 hours folds into one summary
row at the end of its section ("8 from ended sessions · Clear"). This covers
Approvals from ended sessions, timers that went off, struck-through cron duties
and finished deploy files.

The phone reads the Approvals group title "Left by ended sessions" to decide
whether this Mac's Switchboard is new enough. That title stays as it is until
csync reads the capability tokens instead (step 2, sent 2026-12-11).

## Checks before calling step 3 done

- Every tab captured with `--snapshot` in dark and light, read, and compared
  with the audit frames in `.claude/output/20261211-1432-tab-frames/`.
- `--json <tab>` still answers for every phone tab, and the suite passes.
- No row in any frame runs past two lines.

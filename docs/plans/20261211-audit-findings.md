# Switchboard audit: first findings

<!-- sessions: sb-audit-4e@2026-12-11 -->

Reader: the owner. This is the first pass of the audits described in
`20261211-audit-methods.md`. It groups what was found by its root, because
your round-5 ruling asked for the model behind the problems before any fix
list. Nothing here has been changed in code yet.

What this pass looked at: the dark frames of 15 of the 17 tabs. Hooks and
Library were skipped because they are built from the same parts as Ledger and
Queue. Light frames are captured but not read yet. Panel-open CPU is not
measured, because that needs the panel opened on your screen.

## De-clutter: five roots

### 1. Nothing ages out

Old history is drawn as if it were live state, and it sits at the top of tabs:

- **Approvals:** the "Left by ended sessions" group holds eight rows, 15 to 69
  days old, and fills the whole tab.
- **Timers:** four timers that "went off" 56 to 61 days ago are still listed
  with a Done button.
- **Notes:** pinned notes still say "missed 12 Oct".
- **Queue:**
  - Struck-through cron duties from ended sessions sort to the top.
  - The deploy queue shows three "done" files from 27 August.

The model to adopt: a tab shows what is live. Anything that has ended, gone off
or been done for more than a set time folds into one summary row, for example
"8 from ended sessions", with one button that clears them all.

### 2. Explanations where state belongs

Every tab's footer is a sentence about how the tab works, such as "Talks to
macOS directly; nothing to install." Some tabs say the same thing twice. Home
has a paragraph about the LAN above a footer that repeats it.

§16 asks for a footer that, at rest, says something useful, such as "Checked
2m ago". The model to adopt: the footer shows freshness or the hint for what is
under the pointer. Explanations move behind the (i).

### 3. Settings mixed into status

Usage puts 11 sliders under its two usage bars ("What acts on these numbers").
The ui-brief rule is that status outranks settings. The model to adopt: a
status tab leads with its readings, and its thresholds sit in a section that
opens on request.

### 4. Rows carry their full text

These rows run to three to seven lines each:

- Approval rows repeat "the session was asked to run it; if it is idle, it
  runs on your next message to it" on every row.
- Plugin descriptions.
- Proposal bodies.
- Cron descriptions.

The model to adopt: one line of state per row, with detail on open.

### 5. One thing, two homes

- **Open proposals:** the same 154 items appear in full in both Queue and
  Ledger.
- **Header subtitle:** the panel header repeats the tab's subtitle
  ("Sound · screen · radios").
- **Controls:** the Wi-Fi and Bluetooth section titles repeat their only row's
  title.

Removing the proposals section from one tab removes a surface, so it needs your
ruling. It is not a tab merge, which you ruled out on 2026-09-30.

### Smaller items

- **Icon-only sub-tabs:** in the Claude and Records spaces, the unchosen
  sub-tabs drop to icons when the row is tight, and a first-time reader cannot
  name them.
- **Machine:** shows "Reading..." on screen, which breaks the no-ellipsis rule
  in §16.
- **Claude MCP:** rows show full commands with home paths, which §15 keeps out
  of the panel.
- **Settings:**
  - General is mostly a 50-row keyboard reference.
  - §15 asks that non-standard keys be changeable, and none are.
- **Notes:** a note preview shows raw `###` markdown.

### Hooks and Library, and light mode

- **Hooks marks working gates as broken:** the tab labels Stop gates that run
  through `~/.claude/scripts/hooks/stop-gates.txt` as "not wired" and sorts them
  first as problems. Four of the six rows on screen are wired that way:
  `atone-stop-gate.sh`, `bare-id-cluster-stop.sh`, `creation-box-stop.py` and
  `credential-ask-stop.sh` (lines 3, 4, 19 and 21 of that file).
- **Library is the longest tab:** five sections, each with a three-to-five-line
  description per row. Root 4 applies here too.
- **Light mode:** the Usage and Approvals light frames match the dark layout,
  and nothing is unreadable. On Usage, the "Watch the weekly window" switch is
  grey while on, in both modes, so it reads as disabled. The other light frames
  are captured but not read.
- **`/ui-categorical-check`:** no defect checklist exists for Switchboard. The
  gcc one (`~/.claude/assets/reports/20260728-ui-categorical/patterns.md`) is
  written for web pages, so it was not run. One can be built from the
  Switchboard feedback rounds in `docs/plans/`.

## Perf

Idle is clean:

- With nothing open it runs at 0.0 to 0.6% CPU, with about nine wakeups a
  second.
- An 8-second `sample` shows no layout or drawing on the main thread. The
  §9 problem, where a closed panel keeps redrawing, is not happening.
- The panel's 30-second ticker stops when the panel closes
  (`PolicyPanel.swift:2060`).

Worth fixing:

- **Slow tabs:** `--time-tabs` measured Claude MCP at 507 ms, Queue at 300 ms
  and Hooks at 251 ms before their rows fill in. Each should show rows it
  already has and refresh in place (the §16 loading ladder).
- **Hover poll:** a 60 ms timer runs at all times, even with nothing open
  (`Hover.swift:110`). Its comment says "five times a second", but the timer is
  set to fire about 16 times a second. A tracking area on the status button
  would remove it.
- **Timers without tolerance:** eight repeating timers have none, starting
  with `App.swift:60` (the full list is in the methods doc).
- **No single-instance guard:** a second launch, such as a build run with an
  unknown flag, starts a full second app, and the running copy disappears. csync
  already guards against this from its side (`csync/agent/switchboard.go:33`).
- **Panel shape:** the panel is an arrowed `NSPopover` rather than the §15
  anchored panel (`PolicyPanel.swift:1490`).

## Seam with bfb and csync

These are in the methods doc, §5. The two that matter most for the owner:

- **Phone access:** there are three servers and three toggles (hub, bfb-phone,
  csync).
- **"What waits on me":** this is spread over three places (Switchboard
  Approvals, the bfb comment inbox, decision pages).

## Next

1. Read the light frames, Hooks and Library, and run `/ui-categorical-check`.
2. Measure panel-open CPU per tab. This needs one approved click sequence on
   your screen.
3. Put the five roots, the perf items and the seam's open questions on one
   decision page.

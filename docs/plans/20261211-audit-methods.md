# Switchboard audit: methods and baseline

<!-- sessions: sb-audit-4e@2026-12-11 -->

Reader: the owner, then the agent running the audits. This page says how each
audit is run with the gcc tools that exist today, and what was measured before
any change.

## Order

```
 1. capability list + every tab snapshotted, dark and light   (shared input)
        │
        ├── 2. perf audit        measure, then read the hot paths
        ├── 3. ergonomics audit  keys, hint line, waits, words
        └── 4. declutter audit   mental model first, then candidates
                 │
 5. seam survey (bfb, csync Android) ──┘
        │
 6. one ruled list on a decision page → build → re-measure
```

Step 1 comes first because two rules demand it: an existing surface gets a
capability list before any change (`/ui` precondition 2.1,
`rules/no-silent-ui-surface-deletion.md`), and a batch of Switchboard UI work
starts with a mental-model audit, not a fix list (memory
`feedback-model-before-fixes`).

## Fences from earlier rulings

- Spaces with sub-tabs stay. No tab merges, no search across tabs (owner,
  2026-09-30). Declutter works in the navigation layer, not by merging content.
- The Mac app standard is a floor, not a ceiling: keep what gives the app its
  character (`~/.claude/features/macos-menubar-widget.md` §15).
- A click can put a protection back but never take one away (`AGENTS.md`).
- Other sessions work in this repo: `Sources/App.swift` has 16 uncommitted lines
  that are not this session's.

## 2. Perf audit

Source: `macos-menubar-widget.md` §9, §10, §15 Resources, §16 loading ladder.

| Check | Instrument |
|---|---|
| Idle CPU with every surface closed is about 0% | `top -l 6 -s 10 -pid <pid> -stats pid,cpu,time,mem` |
| CPU with the panel open on each tab, and after it closes | same, plus `sample <pid> 8 -file out.txt`; look for `layoutIfNeeded` and CoreGraphics on the main thread |
| A closed panel is not fed by the live store | read each `@ObservedObject` the panel holds; §9 pattern is a second store fed only while open |
| Every repeating timer has a tolerance and stops when nothing reads it | `rg "scheduledTimer" Sources` and read each |
| Each tab's first fill | `Switchboard --time-tabs` |
| Every shell-out has a timeout | `rg "Process\(\)" Sources` and read each |
| Each wait follows the loading ladder | induce it, snapshot it |

### Baseline, 2026-12-11 14:33

- Idle, panel closed: 0.0 to 0.5% CPU, 150 MB, 4 to 7 threads. 26 min of CPU
  over 3 days 12 h of uptime, about 0.5% averaged across open and closed time.
- `--time-tabs`: plugins 507 ms (43 rows), queue 300 ms (206), rules 251 ms
  (256), ledger 103 ms (1305), library 81 ms (694). Plugins, queue and rules sit
  past half a second of combined wait.
- 13 repeating timers. Six have a tolerance. Without one: `App.swift:60` (15 s),
  `PolicyPanel.swift:1720` and `:2008` (30 s), `NotesRinger.swift:91` (5 s) and
  `:127` (2 s), `Timers.swift:125` (2 s) and `:297` (1 s), `Reorder.swift:46`
  (0.25 s). Whether each stops when unread is not yet checked.
- `Hover.swift:110` polls every 60 ms; check it runs only while a hover card is up.

## 3. Ergonomics audit

| Area | Rule | Instrument |
|---|---|---|
| Keyboard | Every shortcut listed in Settings, non-standard ones changeable (§15) | KeyDrive (`--drive-notes`), `docs/plans/20261010-keyboard-convention.md` |
| Hint line | The panel says what the pointer is over; `.help()` never shows in a panel (§16) | `rg "\.help\(" Sources` against which surface each sits on |
| Waits | Loading ladder, refresh keeps rows, no summary word before all parts answer (§16) | induce each wait, snapshot |
| Words | One idea per state line, verbs on buttons, no codes (§15 Words on screen) | read every string in the snapshots aloud |
| Page rules | Common action carries the weight, colour means state, one question one place | `~/.claude/conventions/ui-brief.md` "What the page must do" |
| Mined checklist | Bug classes the owner has caught before | `/ui-categorical-check` |

## 4. Declutter audit

1. Capability list per tab (one line per user-visible behaviour).
2. Snapshot every tab and Settings section, dark and light:
   `Switchboard --snapshot out.png --tab <tab> [--light]`.
3. `/ui-gripe` on each frame: what is fighting the reader, ranked by damage.
4. Mental-model pass: name the assumptions behind the clutter, write the
   coherence expectation, check it explains every item, apply it app-wide.
5. Candidates go to the owner on one decision page with the owner's own items
   marked must.

## Standards audit, 2026-12-11

`python3 ~/.claude/scripts/standards/standards.py audit .`: 21 pass, 2 fail, 5 by hand.

- FAIL "…" at `Sources/CatalogReaders.swift:325` is inside a code comment: a
  false positive in the audit script, not on-screen text.
- FAIL AnchoredPanel: real gap against the §15 Panel row. The main panel is an
  arrowed `NSPopover` (`PolicyPanel.swift:1490`), and so is the hover card
  (`Hover.swift:77`).
- The "second launch hands over" pass cites `NotesSync.swift:616`, which is the
  notes lock, not a single-instance guard. A launch of `build/` with an unknown
  flag (`--help`) started a full second app, and the installed copy was gone
  afterwards; relaunched with `open`. Cause unconfirmed.
- By hand: loading ladder, tooltips, idle CPU (baseline above), done-means-used.

## 5. Seam with bfb and csync Android

Survey: `.claude/output/20261211-1432-seam-survey/explore.md`. Citations
spot-checked against `csync/agent/switchboard.go:3,33-36,74`.

The seams that exist today:

- **The phone talks to Switchboard through the csync agent.** The agent runs the
  installed binary headless (`--json <tab>`, `--act`) and writes policy through
  `pol.sh`. It decides whether the binary is new enough by scanning it for UI
  sentences, so a reworded string can blank a phone tab.
- **Switchboard and bfb share the notes folder.** They share one spec
  (`mnt-sync/specs/notes.md`) and one repo lock. Switchboard writes the sync-state
  file that bfb reads, and Switchboard's comments go through `bfb-docs`.

The jobs done in more than one place:

- Three note editors, each with its own parser.
- Three phone servers: the hub on :5400, bfb-phone on :8446 and csync on :8790.
- Two copies of the Pi host and mesh-token path.
- Two notes-folder settings.
- Two writers to one policy store. The phone needs a fingerprint to write it and
  the Mac panel does not.
- "What waits on me" is split across Switchboard Approvals, the bfb comment inbox
  and decision pages.

The rulings that bind the seam:

- 2026-10-02: the three tools should "meld together" and stay separate
  projects. The contract between them carries data, not styling.
- 2026-10-03: nothing past step 1 gets built before a plan, an exploration and a
  review audit.
- 2026-11-01: mnt-sync is the one notes hub. This may supersede the 2026-10-03
  line that each app keeps its own notes, which is open question 5.
- 2026-12-08: csync is "the envelope around all my devices". The owner's
  complaint is "having to mentally reassemble the system while moving through it".

The survey's seven open questions go on the decision page in step 6.

Second-launch finding, now confirmed as a known class: the csync agent guards
against it because "an old build … launched as a second app" and "displaced the
owner's running one" (`csync/agent/switchboard.go:33-35`). Switchboard itself has
no single-instance guard, so an unknown flag still does this.

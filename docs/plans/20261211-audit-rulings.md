---
reader: the owner first, then the agent building Switchboard from these rulings
---

# Switchboard audit: rulings and build order

<!-- sessions: sb-audit-4e@2026-12-11 -->

You answered the audit decision page on 2026-12-11. This page says what you
decided, what is already built, and what gets built next, in order. Your answer
is kept word for word under Sources at the end.

## What you decided

- **Old history folds after 24 hours** into one summary row with a clear
  button. Approvals from ended sessions, timers that went off, and old deploy
  files stop filling the top of their tabs.
- **Footers show freshness, not explanations:** "⏱ Read 2m ago · icon, the
  service it depends on", or just the time. The bottom right shows only the
  build id.
- **Usage is where you make limit decisions,** because that is where you see
  the bars fill. Its thresholds stay beside the bars but are grouped by model
  family, with each family's switch first and its sliders under it. A family's
  sliders hide when its watch is off. The two families are the heavy models
  (Fable, Astra) and Codex/GPT, and the heavy-model sub-agent switches come
  here too. Reset counts show as a small badge, and only when an API reports
  them. The read time sits beside refresh. The bars get some flair.
- **Rows are one line.** A second line is allowed only for the chosen value
  in a few words, or for "Default is X" with undo then snooze, all in the
  snooze grey. Icons and status dots are preferred, and row templates are
  welcome.
- **Records (Queue and Ledger) and Settings are redone from scratch.** Records
  should read claude-ipc and frontdesk, so you can view and copy from them now
  and act on frontdesk items later.
- **Panel shape:** whichever is better for speed and looks, made the standard
  unless Switchboard pays a penalty.
- **Notes live on mnt-sync as the one store,** as long as offline sync and
  merging stay clean.
- **Phone:** one entry point, and one shared protocol and server that every app
  plugs into, both ways. Frontdesk already solved this for itself, so
  generalize that.
- **The four surfaces that wait on you stay separate,** because each has its
  own job. Decision pages hold one batch of decisions. bfb comments iterate on
  one document. Switchboard is the policy tool wired to the hooks. Frontdesk
  is the work queue. This is now written in the gcc Switchboard page.
- **The kanban board goes; decision pages stay.**
- You rejected the fix for the weekly switch that looks disabled.

## One coupling to settle before the kanban removal

The decision pages are served by the kanban server. Every page lives at
`/dp/<slug>/` on port 5106, and its Submit lands through that same server. That
is how your answers reached this session. Removing the server would break
Submit and phone access to every decision page.

Plan: keep one small server for decision pages only, remove the board views,
and rename it so its job is plain. Switchboard still lists a separate
decision-pages service on port 5197, which is the retired server. That entry
goes. This work is in `~/.claude`, not this repo.

A survey of every caller settled what stays and what goes.

What stays, because decision pages or their readers use it:

- The pages and their assets.
- Submit, seen, compose and parse.
- The Decisions list (the hub's decisions view), which the statusline link,
  the mod band and `decision-page.sh` all point at.
- The doc viewer.
- The phone listener, which already forwards only decision-page routes.

What goes:

- The board pages.
- About 30 board-only routes: boards, items, notes, drafts, milestones, tags
  and goals.
- The board's script files.
- The old "classic" decision view, the one page that loads the board's
  navbar.

Callers to repoint before anything is removed:

- Switchboard's Runtime row probes the board's list route to say the server
  is up. It moves to a decision-pages route, and the row is renamed.
- The `kanban.sh owed` and `check` verbs read board routes. They are retired
  with the board, and the board has been read-only since 2026-10-14.
- Submit's board-ruling step becomes dead code and goes with the board.

Default for the hub's front page: it opens straight on the Decisions list.
Full caller map: `.claude/output/20261211-1432-kanban-consumers/explore.md`.

## Build order

Each step ends with the test suite green and a dark and light frame of every
surface it touched.

| Step | What | Size |
|---|---|---|
| 1 | Safety and plumbing: one running copy, help on `--help`, a capability list for csync, the build id in the footer, a correct Hooks tab, no ellipsis on screen | small, **done** |
| 2 | csync reads the capability list instead of UI sentences. This must land before any wording change in steps 3 to 5, or a phone tab goes blank | small, csync repo, **sent** |
| 3 | Row templates, the 24-hour fold, footer freshness, labelled sub-tabs, no repeated titles, no commands in Claude MCP rows | medium |
| 4 | Usage as the limits cockpit, mocked first for you to look at | large |
| 5 | Panel shape measured against the anchored panel, plus the hover poll | medium |
| 6 | Records redo, planned and mocked first | large |
| 7 | Settings redo, planned and mocked first | large |
| 8 | One phone entry and one shared protocol, as a design doc you rule on before anything is built | cross-repo |
| 9 | Decision pages keep their server, and the board views go | small, `~/.claude` |
| 10 | The Pi address comes from one place that Switchboard, bfb and csync all read | small once csync has that place |

Step 10 cannot start as drafted. csync has no config entry for the Pi's
address: it is written out in more than 30 places across the csync repo, and
only one deploy script reads an override. csync needs one entry first, which
fits the shared-protocol design in step 8.

Steps 3, 5 and 9 are agent work that can start now. Steps 4, 6 and 7 each
need a mock you look at before any code. Step 8 needs a design doc you rule on
first, per your 2026-10-03 rule: plan, exploration and review before building.

## Where it stands, 2026-12-11 15:50

- **Step 1 is built and installed, and the suite passes (129 passed, 0
  failed).**
  - A second launch now hands over to the running copy and exits. A stray run
    with a made-up flag printed "already running", and the running copy kept
    going. Whether its panel actually opened on screen is unconfirmed, because
    the screen was locked.
  - `--help` and `--version --json` both work.
  - The footer shows the build id beside refresh, read in a dark frame of Hooks
    and a light frame of Controls.
  - The Hooks tab now counts:
    - Stop gates run through the stop arbiter's list.
    - Git checks run through gcc-gh's table.
    - Python helpers that other hooks import.

    Breaking the import check turned its new test red, so the test guards
    something real.
  - Four rows are still flagged, and correctly:
    - The entry-proof Stop gate and the git prose gate are wired nowhere.
    - The duplicate-symbol guard was retired.
    - The turn-changed helper has no caller.
  - Ellipses are gone from status text, except two in `App.swift`. That file
    holds another session's uncommitted edits, so it was left alone.
- **Step 2 is with csync.** The new build carries stable capability tokens. The
  three UI sentences csync scans for today stay unchanged until csync replies.
- **Step 5 has started.** The three timers that tick all the time now have a
  tolerance. The ones that run only while something rings or is dragged were
  left alone. The hover poll and the panel shape wait for a check on screen.

## Where it stands, 2026-12-11 17:00

You approved the kanban removal and asked for everything to be finished and
pushed, with csync last. Done and pushed so far:

- **Step 1 and the footer.** The tab footers show when each tab was read and
  what it depends on.
- **Step 9, the board retirement.**
  - In `~/.claude`: board routes answer 410 and the hub opens on Waiting. The
    decision-page tests pass, as do the tailnet test (27 of 27) and the smoke
    test (36 of 36).
  - In Switchboard: the Runtime row is now Decision Pages, and the Board sync
    switch is gone.
- **Step 3, the rows.**
  - Rows show a name and a few words.
  - History older than a day folds into one line, and ended cron duties fold
    into one row.
  - Sub-tabs keep their words, and Controls has no repeated titles.
  - The suite passes: 129 passed, 0 failed.

Steps 4 to 8 follow, then csync.

## Where it stands, 2026-12-11 18:30

Every step except 10 is built, installed and pushed. The suite passes (129
passed, 0 failed) after each one. You approved step 8 on 11 Dec; its gateway is built.

| Step | State |
|---|---|
| 4. Usage | Built |
| 5. Panel shape and hover | Built |
| 6. Records | Built |
| 7. Settings | Built |
| 8. One phone entry | Approved; gateway built |
| 10. One Pi address | Waits on step 8 |
| csync reads tokens | Built and running on the Mac |
| Approvals title | Renamed |

### 4. Usage

- Thresholds sit by model family under the bars they act on.
- The 5h sliders fold away while the 5h watch is off.
- The read age sits beside refresh, and Codex resets show as a badge.
- Number thresholds can now be snoozed.

### 5. Panel shape and hover

- The panel hangs flush under the icon, with no arrow.
- The hover listens to tracking areas instead of a 16 Hz timer. Idle wakeups
  fell from about 45 to 3 per 5 seconds.
- The Mac app standard's hover section was corrected to match.

### 6. Records

- Queue reads frontdesk cards and claude-ipc's open asks, beside schedules,
  duties and deploys.
- Ledger keeps mistakes, proposals and checkpoints.
- Items older than a day fold into one row.

### 7. Settings

- Settings is its own window in the System Settings layout.
- Keyboard has its own page.
- Two rulings relayed on 11 Dec are in: the Dock entry is off unless switched
  on, and long tips are cut down.

### 8 and 10. Phone entry and Pi address

The design is in `docs/plans/20261211-phone-protocol.md`. You approved it with
two conditions: nothing may depend on the csync app or the Pi, and pages must
not break on path prefixes. The csync agent now serves each app's pages on the
tailnet at the app's own port and its data under `/app/<name>/`. What is left
is listed in that doc. The single Pi address is still to do.

### csync and the Approvals title

- csync now judges Switchboard by its export tokens. The Mac's agent was rebuilt
  and restarted, and the phone reads Approvals, Queue, Usage and Library.
- With that in place, the Approvals section is now called "Ended sessions".

### Not checked on screen

- The hover card opening on a real pointer hover. The pattern matches
  audio-doctor and ntfsutil, but no hover was driven here.
- A click outside the new panel closing it.
- The Pi's own csync agent. Only the Mac's was rebuilt.

## Sources

Decision page `sb-audit-20261211`. The page's item ids map to the text above:
D1 history fold, D2 footer, D3 Usage, D4 rows, D5 Records, D6 panel shape,
D7 notes store, D8 phone, D9 the four surfaces, D10 kanban, fix-05 Settings,
fix-07 weekly switch, seam-01 capability list and build id. Items not named in
the answer were agreed as drafted: perf-01 to perf-04, fix-01 to fix-04,
fix-06, seam-02.

The answer, word for word:

```
D1b D2a D3a D4a D5a D6a D7a D8a D9b D10a
D2 note: "<stopwatch ascii symbol>Read 2m ago <dot>  <<suitable icon> one small phrase about whatever service / device is a dependency here, if not then omit>"
The explanation is too wordy and not all that useful
D3 note: They can stay where they are, colocated with usage read -> decide as per values
Also add a snooze option to it similar to the other gates
- "What acts on these numbers" -> AI smell, why can't you keep it terse
- Also why is the "Claude" and "just now" (read how long) take two rows, claude has no refresh while codex has, put the how long ago rading left of the refresh, vertically aligned and with a stopwatch symbol and some space right to it but aligned in the toolbar
- "1 free full reset available, ..." -> Word and space spam, just say "<icon> <n> Reset(s) available" and show this as a small badge right of the "Week" reading, implement for both claude and codex if you can check via the api, if nothing then stay silent you moron
- Hide the 5h sliders if 5h window watch is tuned off, and when enabled then show them right below the 5h window with some left indent (hide/show with some transition)
And the sliders / toggles here are randomly mixed, can they get categorized  for categorical relevance (eg: fable watch enable/disable followed by hide-abl fable sliders)
> in fact, lets generalize this for fable/astra and codex/gpt (both may or may not have 5h windows as per the plan), fable/astra are the heavy models that I can enable/dsiable for subagent use or configure warnings for), maybe bring some control over to this usage screen
>The core principle of my decisions for limits happen here after seeing the bar filling
Also see if you can make the bars have some flair
D4 note: Icons or colored status dots are recommended; feel free to make template presents of the row
Some rows can have 2 lines but only if the subtitle conveys either the selection in terse words OR shows the default value with undo and snooze (move the snooze to the right of the undo in such a case and color everything the same gray color as the snooze button)
D5 note: Need to rethink altogether what these both even show and what it means and the action controls and clearing them.
I'd like to redo this whole and also see if claude-ipc / frontdesk can be hooked to here for viewing and some copying of contents or commands, and later being able to interact with frontdesk items from here itself
D6 note: Whatever is better for performance and visual flair, go with that. Standardize if no penalty for the swicthboard specific case
Switchboard is the largest whale in the claude mac apps pool
D7 note: Yes, as long as offline sync / data reconciliation not being a mess can be ensured [whicch I'd want in mnt-sync in general]
D8 note: Yes, one phone entry please. Servers merge, specific service everyone can use; WHATEVER PROTOCOL LETS MULTIPLE APPS let me view whatever needs to be viewed on my phone bidirectionally / even send back stuff (which frontdesk has already solved for itself but can be generalized); don't want every app to repeat the work but just plug into the common protocol and servers
D9 note: There are more than 3, there's also frontdesk. But we can keep these separate since they have separate time horizons and context locality
- dp is just for one batch of decisions
- bfb is to iterate on one specific doc where I pick where to say what (inversion of how dp lets the agent decide what to show and ask me)
- switchboard is a general policy tool, the only one hooked to claude hooks
- frontdesk is the work queue
Note this down in gcc, they are separate because they serve separate use cases
D10 note: Get rid of the kanban server altogether, its only the dp stuff now that is well and widely used (the bfb integration is nice but I guess the serveris also needed?)
fix-05: agree: Need to redo settings altogether at this point
fix-07: DISAGREE
seam-01: agree: Bottom right footer of switchboard, left of the refresh button, show the version id ONLY  (can be the commit id or whatever build version or whatever, but only that), if it can be a datetime slug (human readable, 26-Nov-13_15-45) (date_time) can work too, or come up with your own its fine
```

Where each fact comes from:

- The four surfaces ruling is recorded in `~/.claude/features/mac-app-switchboard.md`,
  and the durable rulings in project memory `switchboard-audit-rulings-20261211`.
- The decision pages served by the kanban server: `~/.claude/features/decision-pages.md:98-101`.
- The retired decision-pages service on port 5197: `Sources/App.swift:606`.
- The csync request is claude-ipc message `msg-02019e7ccfec44e8`.
- The UI sentences csync scans for: `csync/agent/switchboard.go:95-101`.
- The Hooks wiring sources: `~/.claude/scripts/hooks/stop-gates.txt` and
  `~/.claude/scripts/gcc-gh/checks.json`.
- The unwired entry-proof gate came from gcc commit `6f18c26` (2026-12-10).
- The Pi address written out across csync: `rg "100\.65\.188\.9" ~/Code/Claude/csync`
  (for example `ops/pi-control/server.py:15`, `assist/context/pi.md:7`); the one
  override is `CSYNC_PI` in `ops/mac/pi-assist-deploy.sh:11`. Switchboard holds
  it at `Sources/PiLink.swift:13`.
- The findings and the seam map are in `20261211-audit-findings.md` and
  `20261211-audit-methods.md`, next to this file.

Commits for the 18:30 status: Usage 4cbceac; panel and hover 191c2ee, with
the standard fix in gcc aaadce1; Records dafdcc5; Settings 86125f3; phone
design and the Approvals rename fea50d9; csync tokens 63f320b in the csync
repo. The phone gateway: csync 978be78.

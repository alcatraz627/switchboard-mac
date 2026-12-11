---
reader: the owner, deciding how the Switchboard design round runs, then the agents that run it
status: plan answered 2026-12-11 (1a 2b 3a), shared fixes and the variant round next
---

# Switchboard design round: the plan

<!-- sessions: sb-audit-4e@2026-12-11 -->

This is the plan you asked for before any change. It covers:

- what visually pleasant, intuitive, ergonomic and easy to navigate mean for
  Switchboard, each with a check
- the surfaces: the hover card, the panel, Usage, the switches, Notes, the
  other knobs, the layout and the hierarchy
- how the round runs, and three questions for you at the end.

## What you said

> "see how we can make the switchboard less ugly and more ergonomic; those
> things are there but apparently they were at the cost of performance (the
> animations) and the ergonomics was fighting the visual consistency. Similar
> to the design work done for i-dream and others today by your peers, I'd wanna
> first formulate a plan for what it means to make switchboard visually
> pleasant, intuitive, ergonomic, and easy to navigate. The hover tooltip and
> the main dropdown, and specifics like the claude usage screen or the switches
> or the notes feature or other knobs; even the layout and how we set up the
> hierarchy."

Read plainly, three complaints sit in that:

1. **It looks ugly.** The pieces exist, but they do not read as one designed
   thing.
2. **Motion cost performance.** The animations that were meant to polish it
   made it heavier.
3. **Ergonomics fought consistency.** Each keyboard aid, hint and control was
   added where it was needed, in its own style, so being easy to use and
   looking consistent pulled against each other.

## What is actually wrong

Two read-only audits looked at every surface in dark and light and measured
what the app costs. Their reports are listed under Sources.

### The looks: the parts are fine, the grammar is not

Switchboard already shares one card shape, one section header and one footer.
It reads as ugly for four other reasons.

1. **Nothing leads.** Most tabs are a flat stack of equal rows, so the eye has
   nowhere to start. Agents is about 60 equal rows over 1,900 px. "Push to
   main" weighs the same as "Worktrees under _wt".
2. **One idea, drawn several ways.** Runtime shows on/off four ways in one
   tab: a green pill, an outlined pill, a switch with a word, and a count
   badge. The segmented pickers on Agents come in four widths with ragged
   edges.
3. **Names drift.** A tab, its subtitle, its sections and its hover page use
   different words for one thing:

   | Tab | Subtitle | Elsewhere |
   |---|---|---|
   | Home | Bulbs | the card says Lights, the hover page says Bulbs, and the hover card's first page is also "home" in code |
   | Claude MCP | Plugins · MCP | holds plugins and MCP servers |
   | Hooks | Rules · hooks | holds guards, rules and hook scripts |
   | Usage | Limits | |

4. **Unlabelled icon clusters.** Rows end in a snooze clock, a copy icon, a
   bare circle and a chevron. Their meaning is learned, not read. The panel's
   tooltips may never show, because macOS hides tooltips in this kind of
   panel, and there is no hint line to stand in for them.

Smaller slips:

- Notes previews show raw markdown, and Notes stacks six strips above the
  first note.
- The hover card's Now page has about ten things of equal weight, and the
  card's height jumps from 100 to 600 px between pages.
- The navigation chrome is three rows (title, spaces, sub-tabs) in two
  styles. Its loudest element is the current space, which only says where
  you already are.
- Saved has no keyboard path to its rows.
- The Settings Keyboard page cannot rebind keys, and ⌘K does not open the
  palette.
- Machine words reach the screen: "daily@04:00", ports and pids in second
  lines.

### The cost: motion is cheap, the background work is not

You suspected the animations. They are not the idle cost.

- **Idle is 0.46% CPU,** 4.6 times the guide's 0.1% target. Wakeups are about
  1.3 a second, and memory is 100 to 115 MB.
- **While closed, the app draws nothing.** An 8 second sample of the closed
  app found no animation frame and no SwiftUI redraw.
- **The one-shot motion is cheap and stays.** That covers section opens, the
  hover card's page turn, the reveal ring and the bar fill: all 130 or 260 ms,
  all on a change, all silenced by Reduce Motion.
- **One loop runs, by your choice.** The pulse on a working session's dot
  loops while that row is on screen. The Mac app guide bans endless loops, but
  you approved this one on 3 Oct, so it stays as a kept exception.

What does cost:

| Cost | Why it matters |
|---|---|
| The session scan every 15 s, panel closed | About 0.66 s of CPU a run, roughly ten times the app's own idle cost. It exists only to keep the menu bar count true |
| The notes sync every 30 s | Several git processes, then every note reloaded and republished |
| The menu bar icon redrawn on every session change | About half the busy main-thread samples, though only the count matters |
| Slow tabs: Claude MCP 755 ms, Queue 567 ms, Hooks 375 ms | Off the main thread, but a wait and a CPU burst on each open |
| Whole hover pages redrawn every second | The Sessions and Timers pages, while the card is open |
| Two blurs stacked | The panel and the hover card each draw a blur inside a popover that already blurs |

With the panel or card open, CPU stays low. Measured on your screen on 11 Dec,
60 seconds each, with a frame at the start and end of each minute:

| State | CPU |
|---|---|
| Closed | 0.23% |
| Hover card open (Now page) | 0.45% |
| Usage | 0.43% |
| Claude MCP | 0.45% |
| Agents | 0.45% and 0.65% (two runs) |
| Ledger | 0.45% |
| Queue | 0.48% |
| Notes | 0.45% |
| Runtime | 0.42% |

Every open state is under a fifth of the guide's 2% budget. So when it feels
clunky on opening, the cause is not CPU. The likelier causes are the waits
and the jumps:

- Tabs take 0.4 to 0.8 s to fill.
- The panel resizes as content lands.
- The hover card's height changes by up to 500 px between pages.

Those belong to the kit and the variant round, not to a speed fix.

One check could not be made by simulation. A simulated pointer never
triggered the hover card, on Switchboard or on Audio Doctor, so whether the
card opens on a real hover is still unconfirmed. The card was measured by
opening it with a right-click.

### The mental model behind both

Fixing the items one by one would repeat what caused them. Five beliefs
produced most of the list:

1. **"A tab is drawn by whoever builds it."** The kit holds parts but not a
   row grammar, so each reader assembles its own row: its own state glyph,
   its own right-edge actions, its own header.
2. **"Ergonomics means adding an aid where it is needed."** Snooze clocks,
   copy icons, key hints and tooltips were stuck onto rows one at a time.
   Each helped its row and made the set inconsistent. That is the "ergonomics
   fighting consistency" you named.
3. **"Every row matters equally."** No surface chooses a focal element, so
   nothing leads and dangerous switches look like trivia.
4. **"Each surface names itself."** Tab, subtitle, section and hover page are
   named in four places, so they drift.
5. **"Polish lives on screen, cost lives elsewhere."** Motion got a budget in
   October. The background work feeding the menu bar never did, and that is
   where the cost went.

The coherence the round should restore, as one sentence each:

- Every row is built from one grammar: a name, a state, one primary action,
  and its other actions behind focus or hover.
- Keyboard and mouse aids live in one place per surface, drawn the same way
  everywhere.
- Every screen names its focal element, and the rest steps back.
- Every thing has one name, used everywhere it appears.
- Work that feeds a closed surface is event-driven or rare, and every surface
  has a measured cost.

## What "good" means here, with a check for each

"Good" is judged against Switchboard's intent, a compact cockpit, not a roomy
dashboard. Your words: "meant to be quickly used keyboard-only if need be and
let me peek into the system and everything around".

| Quality | What it means for Switchboard | The check |
|---|---|---|
| Pleasant | One visual language: every row, control, icon, tint and heading drawn from one small set. Character comes from a few chosen pieces, not from each tab's own style | Two sibling tabs side by side differ only in content. Count distinct row and control styles across all tabs: the target is the kit's set and nothing else |
| Intuitive | Each screen has one focal thing, and the eye lands on it first. States read as words, dots and numbers. Nothing needs a sentence to explain itself | Per screen, name the focal element. At most two things compete with it, and there are at most three emphasis levels (`features/mac-apps/design.md`) |
| Ergonomic | Every action is reachable by key with the shared key set, and the mouse path is as short. Aids for the keyboard (hints, focus, numbers) are part of the design, not stickers on it | Every row and control operable by key per `features/mac-apps/keyboard.md`. Key hints show in the same place and style on every tab |
| Navigable | You always know where you are and how to get anywhere in two moves: space, then tab. Settings and the hover card follow the same map | From any tab, any other tab is two keys or one click away. The current space and tab are always visible. No tab is reachable only one way |
| Light | Polish costs nothing while closed and little while open. Motion follows the approved four verbs and stops when hidden | Idle under the measured baseline. Open CPU under 2% steady. No loop runs while the panel is closed (`features/mac-apps/perf.md`) |

## What stays, whatever the round decides

These are your earlier rulings and the app's character. The round may restyle
them but never removes them.

- Compact density. Do not make it roomier.
- Tabs stay separate contexts. No merged tabs and no cross-tab search (your
  ruling of 30 Sep). Spaces with sub-tabs stay the navigation model.
- The four owner surfaces stay separate (decision pages, bfb comments,
  Switchboard, frontdesk).
- The flair already there: the hover card launcher with need-you badges,
  scrolling over the icon to page through limits, approvals, bulbs and pinned
  notes, and the hold-⌘ key hints.
- Today's rulings: one-line rows, freshness footers with the build id, Usage
  as the limits cockpit, Records and Settings as rebuilt today.
- The motion contract you approved on 3 Oct: four verbs (arrive, leave,
  change, attention), one curve, two speeds, Reduce Motion honoured.
- A click can put a protection back but never take one away.
- Translucent by layer, never an opaque web-page look.

## How the round runs

The same shape as today's i-dream round, which you liked: diagnose first, fix
the shared parts, then let metaphors compete on the surfaces where taste is
open, and port only the pick.

```
 1 diagnose ──▶ 2 one kit ──▶ 3 variant round ──▶ 4 spec + review ──▶ 5 port ──▶ 6 verify
 (done: frames,   (rows, controls,  (3 to 4 metaphors,   (every finding     (by file,   (dark, light,
  perf, model)     motion, keys)     HTML at panel size)  dispositioned)     one owner)  perf, real screen)
```

1. **Diagnose.** Frames of every surface in dark and light, a motion and
   performance inventory, and the mental model behind the problems. It is
   done and written above.
2. **One kit before any look.** Problems that come from each tab doing its own
   thing get fixed once, in shared parts. It is not a taste call, so it needs
   no round, and every variant is built on it. The parts:
   - one row grammar
   - one control set
   - one place and style for key hints
   - one name per thing, kept in one table
   - one motion vocabulary, with what each piece costs
   - the background cost cut: the session count follows changes instead of
     a 15 s scan, notes sync on an edit instead of every 30 s, the menu bar
     icon redraws only when its count changes (done, b6b7cb3), and each
     surface keeps one blur. The working-session pulse stays: you approved it
     on 3 Oct, and it runs only while that list is on screen.
3. **A variant round where taste is open.** Three or four metaphors compete:
   - each mocked as HTML at the panel's real size, in dark and light
   - all on the same frozen data, covering the same surfaces (question 1)
   - you pick on one decision page, and may keep more than one as themes, as
     you did for i-dream.
4. **Spec and adversarial review** of the pick, with every finding
   dispositioned before code.
5. **Port by file**, one owner per file, onto the kit from step 2.
6. **Verify** every surface in dark and light, re-measure idle and open cost,
   and use it on the real screen. Motion and blur are judged on screen, since a
   still frame cannot show them.

## Who does what, and the cost

| Step | Who | Model | Why |
|---|---|---|---|
| 1 Diagnose | two read-only seats, then this session | Sonnet seats, Opus here | Frames and measurements are mechanical. The model of the problem is judgment |
| 2 One kit | this session | Opus | Shared parts touch every tab, so one owner avoids drift |
| 3 Variant round | one seat per metaphor, in parallel | Sonnet | Same as the i-dream round: each seat builds and reads its own frames |
| 4 Spec and review | this session writes, and one fresh seat reviews | Opus, review on Sonnet | The reviewer must not have written the spec |
| 5 Port | seats split by file | Sonnet | One owner per file |
| 6 Verify | this session | Opus | Frames, perf figures and the real screen |

Estimated cost: the round is about $10 to $20 in seats (three or four variant
seats plus one review), the same order as the i-dream round.

## Your answers, 11 Dec 2026

You answered "1a 2b 3a", and asked me to take over the laptop to measure the
open panel (done, above). That means:

| Question | Answer |
|---|---|
| 1. Surfaces in the round | The hover card, the panel chrome and navigation, Usage, Controls and Notes. Every other tab gets the kit and the picked look's tokens |
| 2. Metaphors | Four, including a wildcard |
| 3. Motion speeds | Keep the two approved on 3 Oct (130 ms and 260 ms), and correct the Mac app guide to match |

## The look, 11 Dec 2026

Four directions were mocked on the same data: Flight deck, Hardware, Signal box
and Exchange. You answered "D1c D2b", with the note "3 default, will add the
others later":

- **Signal box is the default look.** Each space is a coloured line, its tabs
  are stations, states are signal aspects, and the hover card is a departure
  board.
- **The other three come later as switchable themes.** They differ in
  structure, not only colour, so each is its own port after Signal box ships.
- **One flaw to fix in the spec:** the mock files Claude's own weekly
  thresholds under "Heavy models" instead of under Claude's week bar.

Mocks and frames: `.claude/output/20261211-sb-round/`. Decision page
`sb-look-round1`.

The questions as asked:

1. **Which surfaces go into the variant round?** Recommended: the hover card,
   the panel chrome and navigation (header, spaces, tab bar, footer), Usage,
   Controls (the switches) and Notes. Every other tab gets the kit from step 2
   and the picked look's tokens, without its own mock. The alternative is every
   tab mocked, which roughly triples the round.
2. **How many metaphors?** Recommended: three, each a different direction (for
   example an instrument panel, a printed field guide, a transit map), so the
   pick is between looks and not between tidy versions of today. Four if you
   want a wildcard.
3. **Motion speeds.** You approved two speeds for Switchboard on 3 Oct (130 ms
   and 260 ms, copied from the hub). The Mac app guide written today uses
   three (120, 200, 350 ms). Recommended: keep your two for Switchboard and
   correct the guide to match, since your ruling came first and the hub shares
   them.

## Sources

The two audits, written 11 Dec 2026, with their frames:

| Report | What it holds |
|---|---|
| `.claude/output/20261211-2057-design-plan/visual-ergonomics.md` | Every surface in dark and light: focal element, emphasis levels, inconsistencies, keyboard, copy, character, and a ranked top 15 with file:line |
| `.claude/output/20261211-2057-design-plan/perf-motion.md` | Motion and timer inventory with file:line, idle measurements, tab fill times, the idle sample, and a ranked top 10 of costs |
| `.claude/output/20261211-2057-design-plan/frames/` | 69 frames: every tab, hover card page and Settings page |

Claims checked against the code before use: the hover card's material
(`Sources/Hover.swift:65`), the palette keys (`Sources/Keys.swift:920`), the
one endless loop (`Sources/Motion.swift:66`) and the scan cadence
(`Sources/Sessions.swift:156`).

Earlier rulings this plan keeps:

| Ruling | Where |
|---|---|
| Spaces with sub-tabs, no tab merges, no cross-tab search (30 Sep) | project memory `switchboard-tab-navigation-ruling` |
| Model the problem before fixing a batch (1 Oct) | project memory `feedback-model-before-fixes` |
| The four motion verbs, one curve, two speeds (3 Oct) | `docs/plans/20261003-animation-direction.md` |
| Today's audit rulings: rows, footers, Usage, Records, Settings | `docs/plans/20261211-audit-rulings.md` |
| The Mac app guides: design, motion, perf, flair, keyboard, copy | `~/.claude/features/mac-apps/` |
| The variant-round method used for i-dream | `~/.claude/conventions/ui-variant-ideation.md` |

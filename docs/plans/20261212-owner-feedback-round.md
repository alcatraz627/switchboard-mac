---
reader: the owner, then the agent that builds the next round
status: paused 12 Dec at the owner's cut, after step 4 (see "Where round 2 stopped")
---

# Owner feedback, 12 Dec: the Signal box look is only skin deep

<!-- sessions: sb-audit-4e@2026-12-12 -->

## Why the redesign missed these

The "surface level" look was built in by the plan, not missed in the build.

1. The plan's answer 1a gave a design round to five surfaces: the hover card,
   the panel header and navigation, Usage, Controls and Notes.
2. Every other tab got "the shared fixes and the chosen look".
3. The spec (section 4.6) did that by swapping three shared row views for the
   Kit.
4. So Agents, Runtime, Queue, Ledger and the rest changed paint, not shape. They
   keep the same flat lists, the same order and the same weight on every row.

Notes is a separate case. Its slice (7) is not built yet, so the Notes frame is
still the old Notes. Its slice as specced only restyles strips and rows, so it
would have drawn the same complaint.

## The model that produced it, and the one that replaces it

| Old assumption | What it produced | Replacement |
|---|---|---|
| A look is tokens and row parts; apply them and a tab is "on the look" | Agents is 60 equal rows in new colours | A look is composition. Every tab answers, in order: what is the one thing to see first, what state is it in, then the rows grouped by meaning |
| Only mocked surfaces get composition | 12 tabs never got a focal point or a summary | Every tab gets a composition pass, mocked or not. A tab with no mock still names its focal element and its summary line in the spec |
| Sections are fixed headers | Long tabs (Agents' 13 Git and PR gates) cannot be put away | Every section folds, and the fold is remembered per tab and section |
| A switch's dependent rows are wired per screen | Weekly window read Off while its three thresholds stayed | One fold part (`KitFold`) for every switch with dependent rows; built this turn |
| Each data source gets its own group | Runtime and Home list overlapping services with different names; scheduled jobs show on Runtime and on Queue | One record shape for anything that runs, from every source, then group by what the owner does with it |

## The items

### Yours (must)

1. **Weekly window does not fold.** Fixed in code this turn, not yet seen in a
   frame (the build collided with the slice 6 agent's edits).
   - `Sources/KitFold.swift` is the one fold part.
   - Usage's four switch groups (weekly, 5h, Fable, Codex) all use it.
   - Posts on a bar now hide with their rows.
   - Guide: `docs/dev/design-kit.md`, "Folds".
2. **Codex: Astra limits like Fable, and two reviewer lanes.** See "Codex lanes"
   below.
3. **Agents is barren.** Needs the composition pass: focal summary, sections
   that fold, rare sections folded by default.
4. **Sections fold and stay folded.** Every `KitSection` gets a fold control,
   remembered per `tab::section`. Distinct from Settings' "hide this section",
   which removes it.
5. **Notes has no new look.** Slice 7, which should be widened from restyle to
   composition before it is built.
6. **Runtime and Home disagree.** One superset of what runs, then a regroup,
   possibly two tabs. See "What runs" below.
7. **The look is surface level everywhere.** The replacement model above,
   applied tab by tab.
8. **Animations.** Make load, change, click, hover and expand feel better, with
   performance first: nothing new that runs while the panel is closed, no
   endless loops beyond the approved working-session pulse, the two speeds only.

### Defaults taken (silence means agreement)

- Queue's Scheduled and Cron duties, and Runtime's Schedules, show the same
  jobs from two places. They merge into the new Schedules tab under item 6.
- Fold memory covers the hover card's sections too.
- Runtime splits into two tabs, Services and Schedules.
- The composition pass is specced and built directly, with frames for review,
  rather than another round of HTML mocks.
- The Claude Remote row is another session's uncommitted edit in `App.swift`.
  It is live in the installed app. The Services rework absorbs it and commits
  it, naming where it came from.

## Where round 2 stopped

The owner cut the session on 12 Dec to resume after the weekly reset. The build
spec is `.claude/output/20261212-sb-round2/SPEC.md`, with slices R2-1 to R2-5.

| Step | State |
|---|---|
| 1 Codex lanes and Astra limits | Done: gcc and Switchboard, pushed |
| 2 Spec | Done |
| R2-1 Folding sections, summary line, focal strip, press style | Done, pushed |
| R2-2 Services and Schedules | Done, pushed. Claude Remote starts through launchd; a pm2 copy counts as on |
| Astra review of round 2 so far | See `.claude/output/20261212-sb-round2/astra-review.md` |
| R2-3 Agents, Claude MCP, Hooks, Library shapes | Not started |
| R2-4 Queue, Ledger, Machine, Remote, Lights, Timers, Saved, Approvals shapes | Not started |
| R2-5 Notes, last raw colours, docs | Not started |
| Real-screen pass and CPU remeasure | Not started |

Interim state the owner will see: every tab other than Usage, Controls,
Services, Schedules and the hover card has the new rows and folding sections
but no focal strip or summary line yet. Agents' Gates and Git and PRs both start
folded until R2-3 merges them.

The astra review (`.claude/output/20261212-sb-round2/astra-review.md`, 19
findings) was partly acted on before the cut. Fixed:

- Peer apps sent the mesh token to the relay address, which is this Mac, so
  "On RPI" listed the Mac's own apps. The token now goes only to the peer's own
  tailnet address; the Pi's 7 real apps show.
- The Schedules header could name a run time already past as "next".
- A run recorded as unknown or missed showed as "ok".
- The pm2 Claude Remote line said the row never touches it; it now says Off stops it.

Open, for the next session (all in that file):

- high: starting Claude Remote through launchd may reuse the previous lease and
  working directory (`App.swift` near the Claude Remote row).
- high: hiding Services skips `jobs.py`, so a persisted Claude Remote timer can
  expire without restoring the switch.
- medium: merged owners can drop Decision Pages' only mouse Stop; a listening
  port can override a failed hub health check; tier-2 launchd servers listed
  twice; hiding Dev servers hides One-offs; the hide-key migration drops keys the
  phone Queue export still reads; disabled registry and launchd jobs get a next
  run; only the first time of a multi-time launchd schedule is read; a registry
  one-shot loses its next run; hiding Failing makes the summary say none failing;
  an unreadable registry reads as empty.
- low: gcc-cron failure opens Schedules; ⌥-click counts vanished sections.

Reviews go to Codex sol or astra (`review-lane.py`), not Claude seats (owner, 12 Dec).

## Build order

| Step | What | Who |
|---|---|---|
| 1 | Codex lanes and Astra limits: gcc registry, `policy.sh`, `review-lane.py`, then the Codex card | main session |
| 2 | Composition spec for every tab, the What-runs model, folding sections, the motion pass | one Opus seat, then a review |
| 3 | Shared parts: folding remembered sections, motion pass | Sonnet seat |
| 4 | Services and Schedules tabs on the What-runs model | Sonnet seat |
| 5 | Composition of Agents, Queue, Ledger, Library, Hooks, MCP, Machine, Remote, Around | Sonnet seats, split by file owner |
| 6 | Notes (the old slice 7, widened), raw colours, docs | Sonnet seat |

## Codex lanes

What exists today, in `~/.claude/scripts/review-lane/review-lane.py`:

- Two tiers: `normal` runs Codex `gpt-6.2-sol`, `smart` runs `gpt-6.2-astra`.
- Neither tier sets an effort.

What Codex offers now (`codex debug models`):

- sol and astra at 6.2; luna only at 6 (`gpt-6-luna`).
- Every model takes low, medium, high, xhigh and max. Sol and astra also take ultra.

Your ask, reconciled onto that:

| Lane | Icon | Picks | Effort |
|---|---|---|---|
| Quick (was `normal`) | one icon, used everywhere a quick review shows | luna, sol, astra | luna and sol always high; astra low, medium or high |
| Premium (was `smart`) | its own icon | sol, astra | sol high, xhigh or max; astra medium, high, xhigh or max |

Astra limits like Fable: a warn and a strong-warn threshold on Codex's week,
shown under the Codex card the way Fable's sit under Heavy models.

Where it lands:

1. Two new policy keys per lane (model and effort) in the gcc registry.
2. `review-lane.py` reads them instead of its hard-coded tiers.
3. The Codex card on Usage shows both lanes with their icons.

The registry and the review lane are gcc code. The stored values stay yours to set.

Open: luna exists only as `gpt-6-luna`, a generation behind sol and astra.

## What runs

Today four places list running things, each from its own source:

| Where | Lists | From |
|---|---|---|
| Runtime: Services | Decision pages, Session hub, ipc broker, Claude Remote, Warden | fixed rows in `App.swift` |
| Runtime: Databases, Dev servers, Local models | brew services, pm2 and the port ledger, one-offs, Ollama | `dbservices.py`, `devservers.py`, `models.py` |
| Runtime: Schedules, and Queue: Scheduled, Cron duties | LaunchAgents, gcc scheduler jobs, session cron duties | `jobs.py`, `CatalogReaders.swift` |
| Home (csync, :5000) | app pages on each device, the Pi's services | `~/.config/csync/apps/*.json` |

One record for all of them carries:

- name, and what kind it is (page, daemon, database, dev server, one-off, model);
- how long it lives (always on, on demand, temporary);
- which device, its address and its state;
- which registry owns it.

A likely split into two tabs:

- **Services:** what is running or can run, on every device, grouped by kind.
- **Schedules:** what runs on a clock.

Queue keeps only work waiting on someone.

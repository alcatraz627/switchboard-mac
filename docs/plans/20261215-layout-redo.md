---
reader: the agent that draws the layout options, then the owner who picks one
status: layout picked 2026-12-15, being built
---

# Switchboard layout redo: what is there now

<!-- sessions: keepw-fix-8e@2026-12-15 -->

The owner asked on 15 Dec 2026:

> "we do also need to redo the whole switchboard layout as a whole (in terms of
> tabs / groups / hierarchy), lets do it after you set this up and do it"

This file lists every tab and section, so a new layout can place each one and
nothing is dropped by accident. The options come after the Tailscale tab is
installed.

## What the owner asked for, 15 Dec 2026, 16:40

Verbatim:

> - See if it can be made as non-main-thread dependent as possible so the ui doesn't have to drag along synchronicity -> I am fine with a debounce for values being updated in the policy files
> - The Claude and Mac tabs and subtabs need to be rearranged for hierarchy, eg: the claude's first sub tab takes up switches that I don't change as much, the usage has claude + codex + keepwarm +  pace all crammed together when individually each is more likely to be used on a regular basis + visuals on top for each (changing with values, static or interactive), the pace needs an hourly granularity instead of just daily + the visual accomodation for the overrides and all that custom policy setting tools; I also want a similar fuzzy policy screen for setting the approximate "appetite" for subagent usage in model size and effort and quantity and class and all that [this one can be speced based on the recon done earlier)
> - The Mac -> Services has a nice visual on top, I'd like each tab / subtab to have one like this, and here its still hard to see the reserved ports / services / all that in a categorized-balanced way (very lopsided), controls are too primitive in some cases -> the visual style of switchboard is good in this case but the categorical hierarhcy is bad
> - Claude ->  MCP / Hooks / Library get 3 subtabs (for so much of just reading material I only want to be able to glance into occasionally) when my used policy + usage get only two tabs, either a third layer of tabs or something else.

As rows a build can be checked against:

| # | Ask | Done when |
|---|---|---|
| F1 | The panel never waits on slow work | No file write, process or read runs on the main thread when a control is used; a policy change shows at once and is written after a short pause |
| F2 | Claude's first tab is what is used daily | Switches that rarely change are not on it |
| F3 | Claude, Codex, keep-warm and pace are separate | Each has its own place, with a visual on top that follows its values |
| F4 | Pace by the hour | The curve and its overrides are drawn and set by hour, not only by day |
| F5 | A screen for sub-agent appetite | Model size, effort, quantity and class are set as a rough appetite, not as many exact switches |
| F6 | A visual on top of every tab and sub-tab | Each tab has one, as Services does |
| F7 | Services is balanced by category | Reserved ports and services read in even groups, and controls fit the job |
| F8 | Reading material takes less room | MCP, Hooks and Library no longer hold three of Claude's five tabs |

## Rulings a new layout has to answer to

| Ruling | Date | Still holds? |
|---|---|---|
| Spaces with sub-tabs, and it "should not feel like clumsy duplication" | 30 Sep | Reopened by this ask. Today's layout is the result of it |
| No merging tabs into long scrolling ones. It "goes against the separation we want" | 30 Sep | Treat as holding. An option that merges two tabs has to say so and say why |
| No search across every tab: "just not what I want really. Not at all." | 30 Sep | Holds |
| Every tab shows first the one thing to see, then its state, then rows grouped by meaning | 12 Dec | Holds |
| One place for who can reach what on the tailnet | 15 Dec | Holds. It is the new Tailscale tab |

## Every tab and section

Counts are from the installed app on 15 Dec 2026, read with `--json`. A dash
means that tab does not answer `--json`, so its rows were not counted.

| Space | Tab | Sections, with rows |
|---|---|---|
| Claude | Agents | Acting as you 5, Code 3, Deploy 3, Models 7, Machine 2, **Limits 30**, Gates 1, Git and PRs 16. Also Context, not in the count |
| Claude | Usage | Claude 1, Codex 1. The uncommitted build adds the weekly pace controls |
| Claude | MCP | Plugins 28, MCP servers 4, Project plugins 1, Project MCP servers 10 |
| Claude | Hooks | Guards, Rules 65, Hook scripts 192 |
| Claude | Library | Skills 89, Parked skills 31, Knowledge 141, Personas 38, Scripts 404 |
| Records | Ledger | Mistakes 310, Proposals 160, Checkpoints 20 |
| Records | Queue | Frontdesk 19, Agent asks 13, Deploy queue 0. Scheduled and Cron duties show on the phone only |
| Desk | Notes | - |
| Desk | Saved | - |
| Desk | Timers | - |
| Mac | Machine | Session, Drives, Repos |
| Mac | Services | Projects, Pages, Background, Databases, Dev servers, One-offs, Models, and one section per other device |
| Mac | Schedules | Failing 2, Every few minutes 1, Hourly 3, Daily 10, Weekly 9, Monthly 2, Once 1, At login 2, Session duties 1 |
| Mac | Controls | Sound, Display, Wi-Fi, Bluetooth |
| Around | Lights | - |
| Around | Remote | Console, one row per machine, invite |
| Around | Tailscale | Checks, Devices, This Mac, Open to the internet. Built, not installed |
| Header | Settings | its own window |
| Header | Approvals | shown while something waits |

The hover card's pages (Now, Sessions, Limits, Approvals, Lights, Notes, Timers,
Controls, Local models) and the desktop panels draw from the same sections, so a
section that moves has to keep working there too.

## What looks wrong today

Read from the counts and the names. None of it is ruled on by the owner yet.

1. **Agents is mostly one group.** Limits holds 30 of its 67 policy rows, and
   mixes six subjects: weekly pace, keep-warm, being away, the 5-hour window,
   Codex and Fable warnings, and sub-agents.
2. **Usage is split in two.** The bars are in Usage and most of the limits that
   act on them are in Agents.
3. **"What is running" is in three places.** Services lists pages and ports,
   Tailscale lists the same pages by who can open them, and Remote lists other
   machines.
4. **What you change is mixed with what you look up.** Library and Hooks hold
   about 1,000 rows that are read now and then, beside Agents and Usage, which
   are used daily.
5. **Two spaces hold two tabs or fewer** before the Tailscale tab: Records and
   Around. The name Around does not say what is inside.
6. **One thing has several names.** Session Hub is "Sessions" on Home, and
   Services is called Runtime in the guide.

## Next

1. Draw three or four layouts as pictures, each placing every row of the table
   above, and each led by one idea.
2. Put them on one decision page with a recommendation and a "none of these".
3. Build the picked one, then check this table again row by row.

## The pick, 15 Dec 2026

Layout A, pace as blocks, Appetite as a list, and keep-warm as a line per session. Sections fold only when they hold
sub-options, small detail becomes a subtitle, and helper text must not read as one block.

| # | What is built | Done when |
|---|---|---|
| P1 | Usage [Claude, Codex, Pace, Keep-warm, Appetite], Agents [Permissions, Reference, Ledger, Queue], Desk, Mac, Devices. Two rows of tabs | Every row of the table above has one place, read off the app with `--json` |
| P2 | Claude and Codex share one gauge | The same view draws both |
| P3 | Pace is blocks of hours with handles, an override, Apply and Reset | An hour's own number reaches `weekpace.py`, and Reset restores the saved shape |
| P4 | Keep-warm shows a line per idle session | The sessions are the real ones |
| P5 | Appetite is a grouped list with icons and colour | A row saved there is in `leans.py say` |
| P6 | A section folds only when it has sub-options, and says its state while closed | No section with one row folds |
| P7 | Small detail is a subtitle, and a path copies on click | Schedules rows |
| P8 | Helper text is one line that opens into separate lines, never a paragraph | Pace and Appetite |

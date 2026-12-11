---
reader: the owner, deciding whether to build this, then the agent that builds it
status: approved and built 2026-12-11, with the Pi agent rebuild and a page design review left
---

# One phone entry for every Mac app

<!-- sessions: sb-audit-4e@2026-12-11 -->

You asked for one phone entry and one shared protocol that every app plugs
into, both ways, generalised from how frontdesk already does it. That was the
eighth decision on the Switchboard audit page, 11 Dec 2026. This is the design,
and it is now built.

## Where it stands

Your phone reaches every Mac app with no csync app running and the Pi off. You
pin one page, Home, and find the rest from it.

| What | Where | State |
|---|---|---|
| Home, the one page to pin | `http://<device>:5000/` on every device running the agent | Live on the Mac and the Pi |
| Home as a phone app | `https://aakarshs-m5-pro.tail905820.ts.net:5443/`, then Install app | Live on the Mac |
| Each app's pages | Its own tailnet port, listed on Home | Live |
| Notices, held writes, signed calls, one Pi address | The csync agent | Live |
| csync app's Mac page | Lists Home first, then every app | Released in 3.92 |
| Pi control panel | Links to Home | Live |

Two things remain:

- **The Pi's agent needs a rebuild.** Until then the Pi's own Home lacks the
  install files and tile icons. The csync session has it.
- **Every page Home lists gets a design review.** You deferred this on 11 Dec
  2026. It is on the csync session's backlog and not started.

## What you decided, 11 Dec 2026

You approved the recommendations, with two conditions, quoted:

> "The csync agent -> I do intend to use things via csync, just ensure the
> bridge isn't contingent on my phone having a running csync app or the raspi
> being on; tailnet is good to have though"

> "Webpages under one address: AS LONG AS PATH ALIASING WON'T BE AN ISSUE, or we
> can do ports or even local tailent dns with subdomains if you want; whatever
> works, and having multiple ways as an escape atch can be fine too. All under
> tailnet"

What that changes in the design:

- **No phone app or Pi needed.** The bridge is the agent on the Mac. A phone
  browser on the tailnet reaches every app's pages with no csync app running
  and the Pi off. The Pi's hold queue stays optional, for writes made while the
  Mac is away.
- **Pages by port, not by path.** Path prefixes break any page that links to
  `/something` at its root, which is most of them. So each app's pages get a
  tailnet port of their own, served by the agent and passed to the app on
  localhost. The app keeps the port it has today, so every saved link still
  works. `/app/<name>/` stays for data calls from the csync app, where no page
  links are involved.
- **Subdomains later, as an escape hatch.** Tailscale can name each app
  (`bfb.<tailnet>.ts.net`), but that needs a change in the tailnet's admin
  settings, so it waits until you want it.

## Built so far, 11 Dec 2026 18:30

The gateway is live on this Mac. A browser on the tailnet opens each app's
pages with no token, no csync app and no Pi:

| App | Pages on the tailnet | Data through the agent |
|---|---|---|
| Sessions (hub) | `http://<mac>:5400` | `/app/hub/` |
| Frontdesk | `http://<mac>:5127` | `/app/frontdesk/`, and `/desk/` as before |
| Docs (bfb) | `http://<mac>:5123`, once bfb's server is on | `/app/bfb/` |
| Decision pages | `http://<mac>:5106`, served by itself as before | `/app/dp/` (only `/dp` and `/api/waiting`) |
| Switchboard | none, it has no pages | `/app/switchboard/`, and `/switchboard/` as before |

`<mac>` is the Mac's tailnet name or address. bfb's own phone port (8446)
still works when you switch it on in bfb, as a second way in.

Everything after this point was built the same day. "Where it stands" at the
top has the current state, and Sources at the end has the commits.

## The short version

The csync agent already does most of this for two apps, so the proposal makes
its pattern general.

- **What exists.** The agent on the Mac listens on port 8790, on the tailnet
  only, behind the mesh token. It runs Switchboard headless for
  `/switchboard/…` and passes `/desk/…` through to frontdesk. The Pi holds
  frontdesk cards while the Mac is asleep.
- **What changes.** Any app drops a small file saying where it listens and what
  it offers. The agent serves it under `/app/<name>/…` with the same sign-in
  and the same signing rules.
- **What you get.** The phone has one address and one list of apps. The three
  other phone servers fold in behind it: the session hub on 5400, bfb on 8446,
  and decision pages on the tailnet side of 5106.

```
 phone (csync app, or a browser)
        │  one address: the Mac's tailnet name, port 8790
        ▼
 ┌────────────── csync agent ──────────────┐
 │ mesh token on every call                │
 │ owner-signed request for anything that  │
 │ changes what agents may do              │
 │                                         │
 │ /app/<name>/…  ──► the app's own port   │
 │ /apps          ──► list of plugged apps │
 │ /send, /notify ──► phone (way back)     │
 └──────┬───────────┬───────────┬──────────┘
        ▼           ▼           ▼
   switchboard   frontdesk   bfb, hub, decision pages …
   (headless)    (port file) (port file)
        │
        ▼ Mac unreachable
   Pi hold queue: keeps phone writes, hands them over later
```

## What frontdesk already solved

Frontdesk is the model because it has every part the others lack:

- **Discovery by file.** Frontdesk writes its port to `~/.frontdesk/port`. The
  agent reads it on each call (`csync/agent/desk.go`, `deskPortPath`), so
  frontdesk can move ports and nothing else changes.
- **Passthrough.** `/desk/<path>` goes straight to frontdesk. The agent adds the
  sign-in and the size limits and nothing else.
- **Offline holding.** A device marked as a holder (the Pi) keeps cards while
  the Mac cannot be reached. Frontdesk lists and acknowledges them later.
- **One auth model.** Every call carries the mesh token. Anything that changes
  what agents may do also needs the owner's strict-key signature
  (`csync/AGENTS.md`).

Switchboard reaches the phone by an older path, which has two weak points:

- The agent runs the installed binary with `--json` and `--act`. It works, but
  it is code for one app inside csync.
- csync decides whether a build is new enough by scanning the binary for UI
  sentences. Capability tokens (`Switchboard --version --json`) are already
  replacing that.

## The protocol

### 1. An app says it is there

Each app writes one file, `~/.config/csync/apps/<name>.json`:

```json
{
  "name": "bfb",
  "title": "Docs",
  "port": 5123,
  "base": "/",
  "reads": ["/api/docs", "/api/comments"],
  "acts": [{ "path": "/api/comments", "method": "POST", "signed": false }],
  "web": true,
  "hold": false
}
```

- `port` and `base` say where it listens on localhost. Adding an app needs no
  change to the agent.
- `reads` and `acts` say what the phone may call. Anything not listed is refused
  at the agent, so an app cannot widen its own exposure by accident.
- `signed: true` on an act means it needs the owner's strict-key signature, the
  rule csync already applies to Switchboard policy and approvals.
- `web: true` means the app also serves pages the phone browser can open, under
  `/app/<name>/`.
- `hold: true` means the Pi keeps writes for this app while the Mac is away,
  the way it keeps frontdesk cards.

An app that has no server of its own (Switchboard today) can instead name a
command: `"run": ["~/Applications/Switchboard.app/Contents/MacOS/Switchboard", "--json"]`.
The agent then does what it does for Switchboard now, but from the file.

### 2. The phone finds the apps

`GET /apps` returns the list of files the agent found, with each app's title,
reads and acts, and whether it answered just now. The csync app draws its menu
from that list, so a new Mac app appears on the phone without a phone release.

### 3. Calls go through

`/app/<name>/<path>` is passed to the app's port (or command) after the agent
checks the token, the allow-list and the signature. Answers come back as they
are. Size and time limits are the ones `/desk/` uses today.

### 4. The way back

Today nothing on the Mac can reach the phone except csync's own `/send`. The
proposal adds `POST /notify` on the agent, localhost only, which any app calls
with a title, a line of text and an optional link back into `/app/<name>/…`.
The agent forwards it to the phone the way `/send` does, and the Pi keeps it if
the phone is away. Frontdesk's approval notices, Switchboard's "something waits
on you", and a decision page landing would all use it.

### 5. Offline

The Pi's hold queue becomes per app: `~/csync/hold/<name>/`, one file per write.
Only apps that set `hold: true` use it. When the Mac comes back, the agent hands
the held writes to the app in order and deletes each one the app accepts.

## What folds in

| Today | After |
|---|---|
| Session hub on 5400, its own tailnet bind | `/app/hub/`, localhost only |
| bfb phone server on 8446, toggled in bfb Settings | `/app/bfb/`, localhost only. The bfb toggle becomes "show on phone" in its file |
| Decision pages through the tailnet listener on 5106 | `/app/dp/`. The tailnet listener goes |
| Switchboard through csync's own code | `/app/switchboard/`, from its file and command |
| Frontdesk through `/desk/` | `/app/frontdesk/`. `/desk/` stays as an alias until the phone moves |
| Three copies of the Pi address and token path (Switchboard, bfb, csync) | One: the agent knows its peers, and apps ask it (`GET /peers` on localhost) |

The last row is also step 10 of the audit plan, the single Pi address. Today
csync writes the Pi's address out in more than 30 places, so that row starts in
csync.

## What stays

- Tailnet only, never public. The agent already binds to the tailnet address.
- The mesh token is not the owner. Anything that changes what agents may do
  still needs the phone's fingerprint-signed request.
- Each app keeps its own pages and its own look. The protocol carries data and
  routes, never styling (your 2026-10-02 rule).
- The four surfaces that wait on you stay separate (decision D9). This only
  changes how the phone reaches them.

## Order of work, once you rule

1. csync: the app file reader, `/apps`, and `/app/<name>/` passthrough, with
   frontdesk moved onto it first because it already fits.
2. Switchboard: write its file with the `run` form. csync drops its
   Switchboard-specific code once the phone reads through `/app/switchboard/`.
3. bfb, the session hub and decision pages: each writes its file and stops
   binding to the tailnet itself.
4. `/notify` and the per-app hold queue.
5. The single Pi address, through the agent's peers.

Each step is small and can ship alone. Steps 1 and 2 touch only csync and
Switchboard. Nothing on the phone changes until the csync app reads `/apps`.

## Questions for you

1. **The csync agent as the one entry.** Recommended: yes. It already holds the
   token, the signing rules, the Pi queue and the tailnet bind. The other
   choice is a new small gateway service, which would copy all four.
2. **Web pages under one address.** The session hub, bfb and decision pages
   would be served under `/app/<name>/`. Each has to accept a path prefix,
   which bfb and the hub may not do today. Recommended: yes, and an app that
   cannot yet keeps its own tailnet port until it can.
3. **Approving on the Mac versus the phone.** The phone needs a signed request
   to approve. The Mac panel does not ask. Recommended: keep it that way, since
   the Mac panel is already behind your login.

## Sources

Commits in the csync repo, all on main:

| Commit | What it added |
|---|---|
| 978be78 | App files, `/apps`, `/app/<name>/` and the tailnet page ports |
| 203373c | `/notify`, held writes, signed calls and `/local/pi` |
| 2e068b7 | Home at port 5000 |
| 95e650d | Home's five looks and the asleep state |
| 6b4e93d | The Pi control panel's link to Home |
| f168265 | Home as a phone app: manifest, offline worker, icons, colours, motion |

The Switchboard side is in switchboard-mac da8b8a3 and d77c563. The Pi rebuild
and the deferred review were handed to the csync session over claude-ipc on
11 Dec 2026.

# Device access (the Tailscale tab)

Reader: an agent about to change `Resources/lib/access.py` or the Tailscale tab.

The tab shows which of the owner's devices can open what on this Mac, and
changes csync's device list. `access.py list` reads, `access.py set` and
`access.py undo` write. Nothing about a device, a person or a port is written
in the code: names come from Tailscale, the csync app files, the port ledger
and the listening ports each time it is asked.

## What decides who can open a port

| Port is held by | Who can open it | Shown as |
|---|---|---|
| csync's agent, list in enforce mode, not published by Tailscale Serve | the listed devices | N devices |
| csync's agent, list in enforce mode, also published by Serve | any device: Serve reaches the agent from this Mac, and the agent never checks a caller on loopback | Any device |
| csync's agent, list in log or off mode | any device | Any device, and the list row says it refuses nobody |
| anything else | any device (Tailscale's rules allow every member device until they are read) | Any device |

The holder is read from the listening ports, not from the app files: an app file
can say csync serves a port that the app binds itself (Sessions does), and the
list does not guard that one.

## Settings

Every path, program and wait comes from the environment, so a test can point
each at a scratch folder and a fake program.

| Setting | Meaning | Default |
|---|---|---|
| `SB_ACCESS_CONFIG` | csync's config folder (`devices.json`, `auth.json`, `apps/`) | `~/.config/csync` |
| `SB_ACCESS_TAILSCALE` | the tailscale program | found on PATH |
| `SB_ACCESS_LSOF` | the lsof program | `lsof` |
| `SB_ACCESS_LEDGER` | the dev-server port ledger script, for port names | `~/.claude/scripts/dev-servers/ports.sh` |
| `SB_ACCESS_RESTART` | the command that restarts the agent | `launchctl kickstart -k gui/<uid>/com.csync.agent` |
| `SB_ACCESS_LOG` | the agent's log | `~/Library/Logs/csync-agent.log` |
| `SB_ACCESS_PORT` | the port the agent answers on, on loopback | `8790` |
| `SB_ACCESS_AGENT` | the agent's process name | `csync-agent` |
| `SB_ACCESS_WAIT` | seconds to wait for the agent after a restart | `25` |
| `SB_ACCESS_UNUSED` | days offline before a device counts as unused | `60` |

## How a change is kept

1. A lock on the config folder, so two changes in a row take turns.
2. The new list is written to a temporary file and moved into place; the old
   file stays as `devices.json.prev` for Undo.
3. The agent restarts. The change counts once the agent answers on its port and
   its log's next start line names the mode and device count just written.
4. If any step fails, the old file goes back, the agent restarts on it, and the
   answer says so.

A change never removes this Mac, never empties the list, and never touches a
file it cannot parse. Letting a device in (and an Undo that does) needs
`--confirmed`, which only the app's confirm dialog passes.

## Tests

`python3 tests/access-test.py` runs the helper against a scratch folder, a fake
tailscale, a fake lsof and a fake restart command. It never reads or writes the
real csync files.

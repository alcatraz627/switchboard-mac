# Changelog

## Unreleased

- **Rules are built from parts.** A rule opens into one line for each condition, joined by and / or, with true indents for a group. Conditions, whole rules and a snooze drag up, down and into each other. Add a condition from one menu that names each kind with its icon and what it reads now; those in use elsewhere sit beside it, ready to use again.
- **Every limit, permission and house rule takes rules.** They are tried first and saved with Apply, and the row shows what agents read now. The idle time of on-demand databases takes them too. A change made elsewhere since you began is named, and never written over without a second Apply.
- **Numbers step.** Every bounded number has a minus and a plus, and times and dates use one picker with a month to choose from.
- **Pace replays a past week on its own card.** It sits under Past weeks, leaves the chart at the top alone, and runs again when you change the schedule. Day, Days and Week answer at once.
- **Between agents shows the messages.** Open a row to read what one agent sent and the answers to it.
- **Local models is two groups.** Models holds the setting, what is loaded, downloads and files on disk; Memory holds the memory pressure and its guard.
- **Recent pages.** The clock at the top right lists the last eight pages you opened. Approvals is the last tab under Agents.
- A button's name shows in the panel's foot when you point at it. Facts in an opened row put the name over the value. All lights off and on is one switch that shows how they are.
- Keep-warm's night hours can fade in and out.
- **Lights, Remote and Tailscale share one picture.** The Mac stays in the middle, bulbs sit on a small ring around it and devices further out; on each tab the other kind shows as faint dots. Names that start with the same word sit together, each point keeps a small offset of its own, and the picture takes less height when there are few. Something that joins grows in, something that goes fades out, and the rest slide over once.
- **Lists read like cards.** An opened row on Queue, Ledger, Hooks and Library leads with its text, once, in reading size, and puts its facts in two small columns below. It used to stack a heading, a value and a rule for each, and say a skill's description twice. Skills, docs, personas and scripts say what they are in one line before you open them.
- **Queue shows Frontdesk's own stages.** Cards that wait on you and unsorted ones lead, then what is being worked on. A card with no agent yet said "with an agent", and one being worked on was folded away as settled. Each card shows its kind, project, agent and age. Agent asks is now Between agents: questions one agent left another, where nothing waits on you; what does is in Approvals. Deploy queue shows only while a deploy is running, waiting or a day old.
- **A confirm is a sheet on the panel.** Switchboard stays open while it asks, and a click inside the sheet no longer closes it. The buttons are Cancel and the action by name, never two Cancels. Return confirms an ordinary action; a delete takes a click or ⌘Return.
- **Charts answer the pointer.** A job on the Schedules clock and its row light each other, as a device and its row now do both ways. The pace chart gives the time, use, aim and stop under the pointer, and a keep-warm line names the nearest ping or end with its time.
- A click on a pinned heading goes to its section while the display sleeps; the eased scroll never ran then.
- `scripts/build.sh` prints its usage for `--help` and refuses an option it does not know. Before, either one built the app and replaced the running copy.
- **Local models shows what lm is doing.** Three sections lead the tab, each read from lm's own output while the tab is open. Downloads lists every unfinished model download with a progress track, size, speed and time left, and Pause, Resume, Cancel and Discard on each, plus a row to start one by name. Warm lists the models held in memory with how long each stays, with Keep and Unload on each and a menu to load an installed one. On disk lists the model files by size, unused ones first, and deletes an unused one after asking. Speed shows once lm's `download --json` reports it.
- **Databases started on demand show their idle time.** redis and postgres, which svc starts when an agent needs one, read how long they have sat unused against their limit, or the hold keeping them up and why. Start, Stop and Hold go through svc, so a start here counts there. Homebrew's newer `sh.brew.*` services are listed again; only the older `homebrew.mxcl.*` names were.
- **The 5 hours have a ring of their own on the Claude meter.** It sits inside the week and the busiest model, and the line below gives its share, the time it resets and how long that is. Each ring has its own colour (green for the week, soft orange for the model, green to blue for the 5 hours) and blends into yellow and red at its own limits. The straight meters use the same colours. After an account switch, a model's week from the other account is no longer shown.
- **Rings and their names on the meters light each other.** Point at a ring and its words under the gauge get a soft wash of its colour, and the other way round. The week's words are its time left.
- **Rules on Claude's limits and Fable, and by account.** A chevron on the Claude tab's limits and on Fable opens their rules, as on Appetite. A rule can ask which Claude account is signed in. The row keeps its own value and says under its name what a rule makes of it now. Rules wait for Apply, like the rest of the Usage tabs.
- **Settings has a Usage and rules page.** Every rule from Claude, Appetite and Pace is listed with its switch, a lamp when it decides now, and a jump to it. The Claude accounts this Mac has used are listed with a short name you can give each. The meter's inner rings (the busiest model and the 5 hours) can each be turned into a bar. General gains the app's log, and Apply sits at the foot of the Settings window.
- **The panel stays responsive while it works.** A slider (or a scroll or key step on one) shows its number as it moves and saves it once, a third of a second after the last step; before, every step ran pol.sh and redrew the panel, and a 30-step drag held the panel for over a second. A permission (a switch or a choice) is still saved the moment you pick it. A waiting number is saved when the panel closes, when you quit, when you change scope and when a timed override starts. A re-read that finds nothing new, and a refresh whose rows read the same, no longer redraw the panel. Any time the main thread is held for 50 ms or more, the app's log says how long and what it was doing ("main thread held 180 ms: tab switch: usage").
- **A Tailscale tab (Around).** Shows which of your devices can open what on this Mac, read live from Tailscale and the listening ports, with what decides each: csync's list or nothing. Let in and Take out change csync's device list, check the agent loaded it, put the old list back if it did not, and keep it for Undo. In log or off mode the tab says the list refuses no device, and a csync page that Tailscale Serve also publishes reads Any device.
- **Projects, first on Services.** Each project that owns a set of ports is one row, with its servers inside it.
- **Tests no longer put windows on your screen.** A test or snapshot run keeps its windows see-through, leaves popovers shut and never comes to the front.
- **A timed pace override cannot get stuck.** If its return time is refused, the usual value goes back at once and the row says why.
- **A note that cannot be saved says so.** It reads "Not saved, trying again", keeps your words, saves them once it can, and brings them back after a restart. Before, it read "Saved" and the words were lost when the note closed.
- In a note's list, Tab and Shift-Tab indent and outdent; anywhere else Tab still walks the note's parts. F2 renames the note, ⌘Y redoes, and a format button works without a click into the text first.
- **Find in a note.** ⌘F in its text opens a line above it with the number of matches. Return or ⌘G goes to the next, Shift goes back, and Esc returns to the text with the match selected.
- Several pictures can be pasted, dropped or picked at once. One over 20 MB is left out, and one over 5 MB is mentioned, because notes sync.
- ⌘Z takes back a version you restored from a note's history, and undo leaves the cursor where the change was.
- A narrow panel no longer cuts an open note off at both sides.
- Undo in the Tailscale tab lets in only the devices it named. If the list changed after it asked, nothing is undone.
- A timer or a pace override started right after a slider moves keeps the new number. Words that could not be saved wait for their own notes folder, even when you pick another one.
- Reading a note shows quotes, rules, nested lists and all six heading sizes; the Quote button's own lines used to show as plain text. Misspelled words are underlined while you write.
- A note shows "Edited" until its save lands, and the cursor stays on its words when another app changes the text around it.
- **Done by, daytime.** The weekly pace can have a separate number for the hours outside overnight. None leaves the day alone.
- Rows with a second line keep their height instead of running into the row below, and a slider shows half steps (3.5M, not 3M).
- Desk panels saved by a newer version are kept instead of emptying the whole list.
- **Every button is four words or fewer, and every tooltip eight.** `tests/ui_words.py` fails on a new one, including the row kit's `help:`.
- The app builds again with the macOS 27.2 command line tools, which leave out the part SwiftUI now needs; `scripts/sdk.sh` falls back to the macOS 26 SDK.

## 0.5.0 (2026-12-03)

- **Every control follows the control guide** (`docs/dev/controls.md`). Two-state choices are switches: a note's "Keep ringing until dismissed" and "Expire the note when it fires" were a menu item and a checkbox. This Mac or Phone is a two-segment picker on a timer and on a note's reminder. A choice of four or more, such as a reminder's repeat or a policy's snooze target, is a menu instead of crowded segments. Settings, Desk, Ring sound and Ring for are ordinary rows with keys, and the custom colours switch is one too. Every switch has its On or Off word beside it, on the Controls tab and Home as well. A tag's colour opens the same dot grid as a note's, and Later in the inbox opens the time picker.
- **An app icon**, in the Dock, the app switcher and Finder, drawn in `assets/icon.svg`.
- **The standard menu bar** while a Switchboard window is open: ⌘Q quits, ⌘W closes, ⌘H hides, ⌘M minimizes, alongside the editing keys the panel already had.
- **Session hub and transcript windows put Switchboard in the Dock and the app switchers** while they are open, and take it out when the last one closes. Settings › General › Switchboard › **Show in Dock and app switcher** turns that off.
- `AGENTS.md`, the setup guide for working on the repo.
- A sync with nothing new to save no longer reports a failure when the notes clone holds another tool's untracked file.
- **Notes follow the shared spec.** Reading and writing go through one reader that passes every fixture in the mnt-sync notes spec, including `remind_persist` and `device`, titles taken from a first line, and tags written as a list.
- **Capture from anywhere.** ⌥⇧N opens a new note with the cursor in it, ⌥⇧L the note you edited last, and Esc returns you to the app you came from. Both can be switched off in Settings, Desk.
- **An inbox.** A note or save that arrives from the phone or another device shows in an inbox above the Notes list with a macOS notification. Keep, Done and Later take it out. A note an agent wrote waits in its own lane. Nothing here wakes an agent.
- **A Saved tab.** Links, files and folders from `.saved/`, with add, tag, open, copy and remove. Older notes that carry a link or the `pin` tag move there once, in one commit.
- **Reminders ring.** A reminder for this Mac plays a sound with a Dismiss button until you dismiss it, even with the panel closed. `remind_persist` keeps it ringing; one you missed stays marked as missed. Dismissing clears a one-off or moves a repeating reminder on, and that edit syncs.
- **A better editor.** Option-Up and Option-Down move the lines you have selected, and Option-Shift with them copies the lines, as in VS Code. Reading a note draws tables, and a link into `attachments/` opens the file whatever it is called. Settings, Desk has a tag colours page: pick a colour for each tag, saved in the notes folder so the phone shows it too, and rename a tag everywhere.
- **Recently deleted reads git.** A note deleted on another device is listed too. Deleting a note removes an attachment only when no other note or save links to it, and restoring brings it back.
- **Now shows what waits on you from Notes**: reminders that rang with nobody there, the inbox, and notes from agents. Reminders.app gets no copy of a reminder while Switchboard is running and ringing it itself, so it no longer notifies twice.
- **Comments on notes**, shared with bfb: a Comment chip on an open note opens its threads, with reply, Done and a new comment on words from the note. They are kept beside the note by `bfb-docs`, as the owner. A closed row shows how many threads are open.
- Tags on a note row are small chips in their colour from the tag colours page, and in the inbox the keyboard works: I steps in, K keeps, D puts away, L brings it back tomorrow morning, Return opens.
- A reminder now rings the first time the app can however late it is, a repeating one rings at each of its times, and Reminders.app keeps a fallback item with its alarm two minutes after the due time that goes when you dismiss.
- New note ids use the spec's form, `YYYYMMDD-HHMMSS-xxxx`, and hidden files are never read as notes.
- **The note editor matches the extension's.** Strikethrough (⌘⇧X), heading levels (⌘⇧H), link (⌘K), quote (⌘⇧.), numbered list (⌘⇧7) and a table to fill in, each also on the formatting line, which now shows in the panel as well as in the Notes tab. Tab and Shift-Tab indent lines, Return carries a list on and ends it on an empty item, ⌘S saves, ⌥⌘↑ and ⌥⌘↓ step to the next or previous note, ⌘⇧⌫ deletes. A tag is refused with a reason when it is "pin", over 32 characters or a 13th. A title is one line of at most 200 characters. The link row has Open and Copy. When another app changes a note while you have unsaved words in it, the editor asks: load theirs or keep mine (leaving keeps theirs as a note of its own).
- **A reminder's time picker offers the shared timer templates** from `.reminders/templates`, the same list the phone and the Timers tab use.
- The formatting keys and buttons act on the text view they belong to, so they work whichever app is in front.
- A merge of more than 30 notes shows one line in the inbox with the count instead of nothing, and an agent's note in it still goes to the agents lane.
- Smaller fixes: Done on an arrival the list has not yet read; the one-time move of older pins runs off the main thread, leaves a pin with a reminder as a note and never shows as deleted notes; a tag rename is one commit; editing a note the phone rings keeps the phone's reminder handle; a chord another app holds is said so in Settings.

## 0.4.0 (2026-10-02)

- **A hover card you can move around**: rest the pointer on the menu-bar icon
  and the card opens on the page you last left it on. Scroll over the icon or
  the card's title bar to move through its pages (scrolling over a page's
  content leaves the page alone), click a pill, or press its number once the
  card has the keyboard. Pages: Now, Limits, Approvals, Bulbs, Pinned notes,
  and, switched on in Settings, Timers, Controls and Local models.
- **Now is a launcher**: six tab shortcuts above one row of badges, one per
  thing that needs you. A badge opens its tab with the search filled in, so the
  row it names is in view. The gear on Now opens the hover card's settings.
- **Hover settings**: order and hide the pages, choose what Now shows, and set
  how long the card stays after the pointer leaves (1 to 15 s).
- **Limits read the way you think of them**: Claude 5h, Claude 7d and Codex
  7d, each marked with its icon; per-model and reserve windows stay in Usage.
- **Warnings are not errors**: every problem is an error or a warning. Hook
  scripts with no event and gates switched off are warnings: orange, they
  never turn the icon red or pull the panel to their tab. Opening the panel
  while the dot is red or yellow lands on what raised it, once per new cause.
- **Typing behaves the same everywhere**: one field look; Enter does the
  field's main action and Escape only lets go of the keyboard, never closing
  or deleting anything. Opening Notes or Timers puts the cursor in the new
  item's field unless you are editing one. Search boxes say only "Search" and
  keep your search on Escape.
- **Notes**: a title over a body, either one optional but not both. Enter in a
  title moves the rest of the line to the top of the body. Copy buttons follow
  what the note has (the title, the text, the file's path). Eight tag colours,
  shown as colour only, picked as you write or later. Calmer rows, with copy
  buttons that appear on hover.
- **Timers**: Enter in the label opens Start; the same eight colours.
- **Scroll on a thing adjusts it**: over the space bar or the tab row it moves
  along that row; over a sound, brightness or delay slider it moves 5% (or a
  second) a notch.
- **Controls take two rows each**, and long device and network names, like
  repo, service and model names elsewhere, lose their middle only when they do
  not fit.
- **Local models**: choose how long a loaded model stays (15 minutes to until
  unloaded), unload all, reload the warm companion, and see the server's
  default eviction. Keeping a model now checks it actually loaded.
- **Faster opens**: list tabs are read once at launch and not re-read within
  20 s, so Plugins (0.6 s) and Hooks (0.3 s) no longer refill as the panel
  appears. Held pushes and asks show within seconds.
- **Selectable text**: an opened item's details can be selected and copied.
- **Runtime > Databases**: start, stop and inspect Homebrew services.
- Section headers are sentence case. Helpers survive a noisy network and a
  missing tool, and a late hub answer can no longer change a result already
  read. The Usage thresholds are no longer copied into claude-instances'
  preferences, which stopped reading them.
- For checking without a screen: `--snapshot-quick --page <page>` draws one
  hover page, `--time-tabs` times each list tab's read, and test runs log to
  their own folder. `--snapshot-hover` is gone with the old hover preview.

## 0.3.0 (2026-09-30)

- **Spaces instead of sixteen tabs**: the panel's top row is five spaces
  (Claude, Records, Desk, Mac, Around), each opening on the tab you last used
  in it, with its tabs and their icons underneath. Settings and Approvals
  moved to buttons in the header.
- **Settings**: tab and section rows carry their icons, a search narrows
  everything, and tabs drag into any order within their space.
- An older copy of the app, such as one started by a notification click, now
  quits instead of closing a newer one that is already running.
- A user guide covering every tab: `docs/user/guide.md`.
- **Review fixes**: typed times read "5 min", "2 hours" and "1d30m", and take
  "tomorrow" from the picker's own clock; a terminal-started dev server offers
  Kill; the git scan never takes the index lock; more token shapes are
  redacted; a due timer never fires twice and one missed while the app was
  closed stays quiet; notes load off the main thread; an ended session shows
  one row; Clear all and Forget ask first; list summaries wrap instead of
  ending in "…"; ⌘↩ saves an expanded note; a reminder reopens on its repeat.

- **The panel opens fast again**: the Hooks tab read took about 19 s of CPU on
  every open and now takes 0.2 s, and one open runs one snapshot, not two.
- **No false "did not turn on"**: a switch is judged by a reading taken after
  it was flipped, so a slow helper delays the answer instead of faking a
  failure.
- **Reminders work the first time**: allowing Reminders access now creates the
  reminder (it used to create nothing), keeps what you typed while the macOS
  dialog was up, and a denied or failed reminder says so.
- **Your own markdown files are safe**: a note file without frontmatter keeps
  its body when edited, reads its heading as the title, and a folder you chose
  no longer gets an `order.json`.
- **Timers ring until you look**: the chime repeats for up to 30 s and stops
  when the panel opens, and the Timers tab says when macOS has Switchboard's
  notifications off, with a button to their settings.
- **Permissions stick across rebuilds**: Bluetooth and Reminders were asked
  again after every build, because an ad-hoc signature is tied to one exact
  binary. Builds now sign with a requirement that names the bundle id.
- A timed flip on a switch whose section is hidden in Settings still goes off.

- **One time picker** for every snooze, timed flip, expiry, reminder and timer:
  preset chips, a field that reads "90m", "3h", "tomorrow 9am" or "fri 5pm",
  and a calendar.
- **Timers** tab: several labelled, coloured countdowns with a sound and a
  notification. **Queue** tab: gcc schedules, cron duties (dead ones first),
  the deploy queue and open proposals.
- Notes save as you type; the notes folder shows under the list and can be
  changed in Settings. The hover preview now appears (it never did), with
  timers, the next reminder, All clear, and a red or yellow icon dot.

- **Notes**: a compose bar (Enter saves, or save from the clipboard, or save
  and copy the path), one markdown file per note, copy path / content / title,
  tags, an expiry that dims a note into a collapsed Expired section, reminders
  in macOS Reminders once or on a repeat, and drag to reorder.
- **Settings**: show or hide any tab and any section; hidden ones are not read
  at all. Choose what the hover preview shows.
- **Hover preview**: rest the pointer on the menu bar icon for the Claude
  limits, what waits on you and problems; optional timers, services and a dot
  on the icon.
- **Claude MCP** (was Plugins & MCP): turn plugins and project MCP servers on
  and off; off ones are struck through. **Hooks** (was Rules & Hooks).
- **Approvals** replaced the Needs-you strip. An approved item waits in its own
  section and no longer counts in the badge.
- Bulbs reorder by drag. Search waits 250 ms after typing, and every text field
  takes ⌘A, ⌘X, ⌘C, ⌘V and ⌘Z.

- **Sixteen tabs**, grouped into the spaces above. The list tabs share one search, rows that open to their details, and paths
  that copy; a long section shows six rows and a Show all row.
- **Approvals**: shown while anything waits, with a yellow count of items a
  live session is waiting on. Pushes, policy asks, and what ended sessions
  left behind, each with Approve, Copy, Cancel and details. Cancel from the
  panel tells the waiting session, as typing it does.
- **Library** (was Skills): skills, parked skills with the command that
  installs one, feature and convention docs and global memories flagged when
  past their review date, personas, and every script by its header comment.
- **Rules & Hooks**: every rule, always-loaded or scoped, with the
  always-loaded size cap flagged; every hook with the events it runs on from
  settings.json or a hook-orchestrator tasks file, hooks with no event first;
  Gates and Permission prompts moved here from Machine.
- **Ledger**: mistakes by pattern, most recurring first, with the check that
  would have caught each; open and closed proposals. Rows copy their CLI line.
- **Runtime**: Services, Dev servers, Local models and Schedules, moved from
  Machine. **Plugins & MCP**: installed plugins and MCP servers, everywhere or
  per project, read-only, with keys and tokens never shown.
- **Machine** keeps Session, Drives and Repos; Context moved to Agents.
- **Failures say why**: a command that fails, hangs or cannot start is told
  apart from one with nothing to say, and a group whose source fails says so
  instead of vanishing. launchd, pm2 and permission errors read as sentences.
  The kanban switch, hub restart and Codex ask have time limits; a timed flip
  that did not land says so; an eject says whether the drive went; Controls
  and the transcript window say what went wrong instead of doing nothing.
- Row buttons keep their size beside long text, and titles, notes and the
  footer wrap instead of ending in an ellipsis.

- **Needs you: Approve, Copy, Cancel and details on every item**, pushes and
  policy asks alike. Approve writes the same single-use file the typed approve
  line writes, then wakes the waiting session with a claude-ipc request so it
  runs at once (an inform would wait for its next turn). An approved item says
  so until its session runs it. Each row opens to its repository or action,
  session, folder, time and lines. `--probe-approve` checks both kinds in a
  scratch folder.

- **Copy, don't launch**: Shell, the host menu's chat, info, logs and recipes,
  and Repos' Terminal now copy a ready command instead of opening Ghostty.
  csync commands carry `CSYNC_ACTOR=human` and csync's full path, so they work
  when pasted anywhere; opened from the panel, csync had refused them as an
  agent's.
- `scripts/build.sh` starts the build copy with a clean environment, as launchd
  does for the installed app, instead of passing on the caller's variables.

- **Faster panel**: a full refresh takes about 1.5 s instead of about 12. The
  probes run side by side, one refresh runs at a time (opening the panel used
  to start two), and the git scan answers from its last result while it
  rescans in the background.
- **Failures you can trust**: a probe that fails keeps its last reading
  instead of emptying its group; "Fix" on the csync console no longer reports
  success after a timeout; a damaged saved-devices or bulb-names file is left
  alone instead of being overwritten by the next add or rename; one malformed
  launchd plist no longer hides every scheduled job; Decision Pages, Board
  sync and snooze Lift no longer freeze the panel while they run.

- **Needs you** (now the Approvals tab): pushes held by the push gate and
  actions behind an "ask" policy, with the session they belong to. Copy puts
  the approve line on the clipboard to paste into that session; Cancel does
  what typing `cancel push` or `deny` does. Leftovers from ended sessions fold
  into one row with Clear all. The old "Push approvals" row in Guards moved
  here.

- **Remote**: each online host has a "…" menu: chat with its csync-assist in
  a terminal (or copy that command), Info, Logs and Recipes in a terminal,
  keep connected on or off, and copyable lines for run, push, pull, say and
  open. Screenshot says plainly when a host has no screen, and gives up after
  25 s on a machine that is asleep.
- **Dev servers**: a running server you did not start with pm2 can be
  stopped. One that launchd runs (claudebook) offers Disable, since a kill
  would only bring it back; others offer Kill. Both ask first.
- **Schedules**: Disable and Enable per job. Disabled jobs stay off across
  restarts; Enable loads a job again without running it now.
- Row names and notes wrap to a second line instead of ending in "…".

- **Remote tab** (when csync is installed): console health with Fix
  (`csync doctor --fix`), each host with Screenshot, Shell (a Ghostty window)
  and Teardown (asks first), Forget for expired invites and offline hosts, and
  Invite, which asks for a name in the row and copies the paste line.
- **Machine > Repos**: git repositories under ~/Code that need attention,
  folded into unpushed commits, uncommitted changes and worktrees to tidy,
  each with Finder, Terminal, Editor and Fetch, and Prune (asks first) where a
  worktree record is stale. Nothing commits, pushes or resets. Scanned in
  parallel and cached for two minutes.
- **Machine > Drives**: every external disk and mounted disk image with its
  format and free space, and Finder, Eject and Disk Utility. The group is
  absent when nothing is attached; the boot disk can never be ejected.
- **Controls tab**: sound output (pick a device, volume, mute), built-in
  display brightness, Wi-Fi on/off with the network name (after you allow
  Location, which macOS requires for it), and Bluetooth on/off with paired
  devices to connect or disconnect. Turning Wi-Fi or Bluetooth off asks first.
  `--probe-controls` checks the write paths headlessly.

- Every row button is an icon (play, stop, log, copy, trash, shield…), like
  the timer beside it, with its name in the tooltip. Copy turns into a green
  check for a moment.

## 0.2.0 (2026-09-29)

- **Machine > Dev servers**: the port ledger in the panel. Local services
  (running first, Start or Stop when pm2 runs them, a link when live), your
  pinned ports, and one-offs with Reap for the expired ones; Reap asks first
  and names any expired one that is still running. A link opens the port
  policy.
- **Machine > Local models**: what Ollama holds in memory, with size, time
  left and Unload; the warm companion (Load / Unload, same as `warm on/off`);
  memory pressure; a mem-guard switch; and running mlx jobs.
- Row buttons that fail say so in a sentence: "Couldn't stop Relay: …".
- **Home**: rename a bulb by clicking its name (Enter saves, Esc cancels). It
  works for a bulb that is not answering too. The old Rename… alert opened
  from inside the panel's menu and never saved a name.

- **Machine > Guards**: every gate is listed, not only the muted ones. Gates
  opens inside the panel to the ones that are off (muted, with Re-arm; snoozed
  through hook-snooze.sh, with its date and Lift), with the rest folded under
  "N on". Permission prompts opens to a switch per prompt. The old AppKit
  drop-down menus for both are gone.
- Rows that open a list or a menu are clickable across the whole row.
- **Machine > Schedules** opens inside the panel too: every launchd job is its
  own row with Start or Stop and Open (its log, or the plist when it keeps no
  log). Stopping an always-on agent asks first, since launchd will not bring
  it back until Start. Switchboard's own agent offers Open only. Two jobs that
  share a launchd label (pm2's user and root agents) now show as two rows.
- **Machine > Wake a device** opens in place: Wake and Forget per saved
  machine, and Add… at the end.
- **ipc Broker** and **Warden** have a Copy button for the command that opens
  them in a terminal (`claude-ipc -i`, `claude-warden open`). The warden one
  opens a fork, so the running warden is never touched.
- **Warden** also has a transcript icon: it opens the warden's current session
  in a window, rendered by the claude-instances session hub, which it starts
  when it is off.

- **Machine > Context**: switch the claude.ai connectors (Vercel, Linear,
  Figma, Slack…) and the browser tools (Playwright, Chrome DevTools) off for
  new Claude sessions, so their tool names and instructions stop loading.
  Takes effect from the next new session; running ones keep what they have.

- **Home**: pick any colour for a bulb (a hue strip, eight swatches, and a way
  back to white), and set how fast an animated scene moves.
- `--snapshot --expand` renders the colour strips open, for checking.
- **Every control and reading now shows pending and failure the same way**:
  changes show at once, a spinner appears only if a save takes longer than
  350 ms, a failed change snaps back with a plain-words line and Retry, and
  readings show their age (amber when old). See docs/dev/design-kit.md.
- **Home**: bulbs no longer vanish when a scan misses them. Discovery repeats
  its broadcast and asks every bulb seen before directly; one that still does
  not answer stays listed as not answering. Measured before: 3 of 8 scans
  found 3, 2 and 0 of 5 bulbs; after: 8 of 8 found all 5.
- **Usage**: opening the panel never starts Codex. Codex numbers come from the
  usage gate's cache with their age; "Ask Codex now" is the only path that
  asks Codex itself, and it says so when the gate is muted.

## 0.1.0 (2026-09-29)

First release as its own app. Switchboard used to run as a second icon inside
the claude-instances menu bar widget.

- **Agents**: every policy in the agent policy store with the control its type
  asks for, per-repo overrides, and a timed flip on any switch or choice.
- **Usage**: Claude and Codex usage bars with warn and danger zones, and the
  policy thresholds that act on them.
- **Machine**: muted guards, suppressed permission prompts and stale push
  approvals; services (kanban, session hub, ipc broker, decision pages,
  warden); launchd schedules with run now, plist and log; Keep Awake with the
  other processes holding the Mac awake; wake-on-LAN for saved devices.
- **Home**: WiZ bulbs found on the local network, with on/off, brightness,
  warmth, scenes and names.
- Tools from a Claude Code setup (`~/.claude`) are optional; their rows hide
  when the tool is missing.
- Settings, saved devices and bulb names carry over from claude-instances on
  first launch.
- Switchboard now finds muted guards read by cron gates and adapter scripts,
  not only those read by hooks.
- Headless checks: `--dump`, `--dump-policy`, `--snapshot`, `--probe-timers`.

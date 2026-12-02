# Controls: what exists and which to use

For a developer about to add a setting, a row or a button: which control do I
use? The app already has one for each kind of value. Use it. Do not draw a new one.

- Every `file:line` points at the definition or the clearest use. Lines drift, so search the symbol if one is off.
- Type, colour and pending/failure rules are in [design-kit.md](design-kit.md).
- The visual reference is [design-system.html](../design-system.html).

## Decision table

Pick by the shape of the value, top to bottom. Stop at the first match.

| The value is | Use | Why |
|---|---|---|
| On or off, allowed or blocked, enabled or not | Switch row (`Toggle` with `.switch`) | `PolicyItem.from` maps `bool` and an enum of exactly `["on","off"]` to it (Policy.swift:89, :93) |
| One of 2 or 3 named choices that are not on/off | Segmented picker | Enums of 3 or fewer become `.segmented` (Policy.swift:94) |
| One of 4 or more named choices | Menu picker (`.pickerStyle(.menu)`) | Larger enums become `.menu` (Policy.swift:94) |
| A bounded number | Slider with the value read out at the end | `number` becomes `.slider` (Policy.swift:95) |
| A time: until, snooze, expires, remind at | `WhenButton` | The one time picker (WhenPicker.swift:1-5, :268) |
| A fixed list of actions on one item | `Menu` behind an icon button | `RowButton.Kind.menu` (Policy.swift:280) |
| One action, now | Icon button on the row | Row buttons are icons by default (PolicyPanel.swift:949) |
| One action that needs a word | Row button with `words = true` | Opt-in for a row of bare glyphs (Policy.swift:288) |
| One action that needs a line of text first | `RowButton.Kind.ask` | Opens a text field inside the row (Policy.swift:278) |
| One action that is easy to regret | Row button with `confirm` | Asks with an `NSAlert` before it runs (PolicyPanel.swift:1055) |
| One colour from the shared eight | `ColorDot` | A dot that opens a grid (Inputs.swift:466) |
| A free-text line | `TextField` with `.plain` style and `.inputBox` | One field look (Inputs.swift:88) |
| A search over a list | `SearchField` | Debounced, with a clear button (PolicyPanel.swift:2197) |
| A list the owner orders by hand | `ReorderStack` | One drag-to-reorder (Reorder.swift:10) |
| Which tab or page to show | `SubTabStrip`, the space bar, or the hover pills | Drawn, because native segmented drops icons (PolicyPanel.swift:357) |
| A status, not a control | `StateBadge` | Pill with no action unless the row has one (PolicyPanel.swift:1186) |

The app has no `Stepper`, no `Form` and no `DisclosureGroup`. Do not add one.
A row that opens uses a chevron and `SystemRow.children` (PolicyPanel.swift:1138).

## How a setting reaches a control

You pick a policy control by declaring the right type in the registry, not in
view code. Two steps turn the type into a control:

1. The registry sends each setting as JSON. `PolicyItem.from` maps its `type` to a `Kind` (Policy.swift:83-101).
2. `PolicyRowView` draws that `Kind` (PolicyPanel.swift:1329-1390).

```
 registry type            Kind                      drawn as
 ─────────────────────    ──────────────────────    ───────────────────────
 bool                     toggle(allow, block)      switch, "Allowed/Blocked"
 enum ["on","off"]        toggle(on, off)           switch, "On/Off"
 enum, 2 or 3 options     segmented                 segmented picker
 enum, 4+ options         menu                      pop-up menu
 number (min,max,step)    slider                    slider + value readout
```

The on/off rule is exact:

- The check is `opts == ["on", "off"]`, in that order (Policy.swift:93).
- `["off","on"]` falls through to a two-segment picker (Policy.swift:94).
- Declare an on/off setting as `["on","off"]`.
- Declare it as a `bool` when it means allow and block.

A two-option enum that is not on/off, such as `["warn","block"]`, stays a
two-segment picker. That is intended, because the choices have names.

## Controls

### Switch row

- **Code:** `Toggle("", isOn:)` with `.toggleStyle(.switch)`, `.sbControlSize(.small)` and `.labelsHidden()`
- **Canonical use:** `PolicyRowView.control`, case `.toggle` (PolicyPanel.swift:1331-1345)
- **Looks like:** a native macOS switch at the right end of the row.
- **Caption:** a small word beside it. It reads "On" or "Off", or "Allowed" or "Blocked" for a permission. A block is tinted red (PolicyPanel.swift:1334-1338).
- **Suits:** any two-state value.
- **Keyboard:** Space flips it and Return does the same. `k.toggle` and `k.primary` are both set (PolicyPanel.swift:1238-1240).
- **Other callers:** any `SystemRow` with an on/off state and an action draws the same switch (PolicyPanel.swift:1156-1163).
- **Test:** `SystemRow.isSwitch` decides it (Policy.swift:263). Start at login is an example (Settings.swift:279).
- **Use it when** the value is two-state, even if you wrote the choices as words.
- **Why this matters:** a setting once shipped as a two-button picker when this control already existed.
- **Do not use it** for three or more states, or for a state with no real "off".

Switch variants, all the same control at a different size:

| Where | Size | Line |
|---|---|---|
| Panel rows | `.small` | PolicyPanel.swift:1343, :1159 |
| Controls tab Wi-Fi and Bluetooth | `.small`, with confirm before off | Controls.swift:348, :366 |
| Home bulb row | `.small` | Lights.swift:486 |
| Hover card Controls page | `.mini` | QuickPages.swift:839 |

A switch that cuts a connection asks before it turns off (Controls.swift:340,
:349). Follow that for anything that drops a network or a device.

### Segmented picker

- **Code:** `Picker("", selection:)` with `.pickerStyle(.segmented)` and `.labelsHidden()`
- **Canonical use:** `PolicyRowView.control`, case `.segmented` (PolicyPanel.swift:1346-1355)
- **Looks like:** a native segmented control, each segment `PT.segment` wide (PolicyPanel.swift:36, :1355).
- **Suits:** 2 or 3 named choices that fit in a row, like Ask, Allow, Block.
- **Keyboard:** ← and → step to the previous or next segment and stop at the ends (PolicyPanel.swift:1241-1245).
- **Other callers:**
  - `SystemRow.choices` draws one with no count guard (PolicyPanel.swift:1147-1155). Settings uses it for Size (Settings.swift:336-344).
  - `ScopedSearch` draws All, Everywhere, One project (PolicyPanel.swift:2179-2187).
  - `WhenPanel` draws the choice above the presets (WhenPicker.swift:165-170).
- **Use it when** the choices are words the owner should see side by side.
- **Do not use it** for on/off (use the switch) or for four or more choices (use the menu).

### Menu picker

- **Code:** `Picker` with `.pickerStyle(.menu)`, `.fixedSize()`
- **Canonical use:** `PolicyRowView.control`, case `.menu` (PolicyPanel.swift:1356-1365)
- **Looks like:** a native pop-up button showing the current choice.
- **Suits:** 4 or more named choices, or a long list such as sounds.
- **Keyboard:** same as segmented. ← and → step through the options (PolicyPanel.swift:1241).
- **Other callers:** Ring sound and Ring for in Settings (Settings.swift:240, :258). These are hand-built rows, see the inconsistency list.

### Slider

- **Code:** `Slider(value:in:onEditingChanged:)` with the value snapped by hand
- **Canonical use:** `PolicyRowView.control`, case `.slider` (PolicyPanel.swift:1366-1389)
- **Looks like:** a native slider `PT.slider` wide, then the value and unit in the mono font at the end (PolicyPanel.swift:37, :1385).
- **Suits:** a bounded number with a sensible step.
- **How it commits:** it shows a draft while you drag and sends one change when you let go (PolicyPanel.swift:1374-1377). It snaps by hand because `step:` draws a tick per step (PolicyPanel.swift:1368).
- **Keyboard:** ← and → move one notch. A notch is `max(step, (hi - lo) / 20)`, which is 5 on a percent range (PolicyPanel.swift:1246-1250).
- **Scroll:** scrolling over it steps it with `ScrollStepper.slider()`. Up raises the value (PolicyPanel.swift:1380-1384, ScrollSteps.swift:63).
- **Other callers:**

| Slider | What it sets | Size | Line |
|---|---|---|---|
| `ZoneSlider` | Warn and danger percent, 50 to 100 | `.small` | Usage.swift:391-424 |
| `lingerSlider` | Hover mouse-away delay, ends labelled "now" and "15 s" | `.small` | Settings.swift:433-454 |
| Controls `slider` | Volume and brightness, 0 to 1 | `.mini` | Controls.swift:449-463 |
| Bulb dimming and warmth | 10 to 100, 2200 to 6500 | `.mini` | Lights.swift:495, :506 |
| Bulb hue strip | Hue, on a colour gradient | `.mini` | Lights.swift:545-565 |
| Hover card `level` and bulb | Volume, brightness, dimming | `.mini` | QuickPages.swift:857, :1089 |

- **Size rule in the code:** a slider on its own labelled row is `.small`. A slider under another row, or on the hover card, is `.mini`.
- **Use it when** the number is bounded and the owner cares about roughly where it sits.
- **Do not use it** for an unbounded number or for a number the owner must type exactly.

### Time picker (`WhenButton` and `WhenPanel`)

- **Code:** `WhenButton` opens `WhenPanel` in a popover (WhenPicker.swift:268-291, :138-249)
- **Looks like:** your own small label (an icon, a chip, a button) that opens a 300pt popover. The popover has an optional segmented choice, a grid of preset chips, a typed field, a calendar toggle and extra link actions.
- **Suits:** every "until", "snooze", "expires", "remind at" and timer length. The design kit says to use it for all of these (design-kit.md:115).
- **Presets:** `WhenPreset.short` for switches and snoozes, `.long` for notes and reminders, `.timer` for timers (WhenPicker.swift:35-42). Pass the set that fits.
- **Typed field:** reads "90m", "3h", "tomorrow 9am", "fri 5pm" (WhenPicker.swift:201, :48).
- **Keyboard:** the field takes focus when the popover opens. Return picks the typed time. Escape lets go of the field and a second Escape closes the popover (WhenPicker.swift:206-208, :241). In the calendar, Return is the default action for Set (WhenPicker.swift:224).
- **Callers:** snooze menu on every policy row (PolicyPanel.swift:1398), timed flip on a switch (PolicyPanel.swift:1123), note expiry and reminder (NotesView.swift:1300, :1312), new timer (Timers.swift:411).
- **Do not build** a second date or time control. The calendar is already inside this one.

### Row buttons (`RowButton`)

A system row carries up to a few small buttons. One enum describes them (Policy.swift:273-296).

| Kind | Does | Line |
|---|---|---|
| `.copy(text)` | Copies, shows a check for 1.5 seconds | PolicyPanel.swift:1039-1045 |
| `.run(work)` | Runs off the main thread, shows a spinner, turns an error string into a failure line | PolicyPanel.swift:1054-1065, :1070 |
| `.ask(placeholder, work)` | Opens a text field inside the row, Return submits, Cancel closes | PolicyPanel.swift:830-841, :1046 |
| `.menu(items)` | A `Menu` behind an icon. An item with no action is a divider | PolicyPanel.swift:1000-1015 |

- **Looks like:** an icon button, 18 by 16 points, tertiary tint (PolicyPanel.swift:988-997). The icon comes from one table so a new button cannot render as text (PolicyPanel.swift:951-986). Add your label there.
- **`words = true`:** draws icon and word with `.sbControlSize(.small)` (PolicyPanel.swift:1025-1029). Use it only when two bare glyphs side by side would be unclear. Restart, Quit and Set remote do (Settings.swift:321, :332, :505).
- **`confirm`:** shows an `NSAlert` before a `.run` button runs (PolicyPanel.swift:1055-1062). Quit uses it (Settings.swift:331).
- **`doneTip`:** shows a check after an action that gives no other sign it worked (Policy.swift:295).
- **Keyboard:** Return on the row runs its first button, or its click action (PolicyPanel.swift:800).
- **Failure:** every `.run` and `.ask` failure becomes a red `RowFailure` line with Retry (PolicyPanel.swift:1078-1080, States.swift:34).

### Row click targets and state pills

`SystemRowView.control` decides what sits at the right of a row. It checks in
this order and draws the first that matches (PolicyPanel.swift:1137-1181):

1. A row with children: optional badge and a chevron that rotates. Click opens it.
2. A row with `buttonLabel` and `action`: one icon button.
3. A row with `choices`: a segmented picker.
4. A row where `isSwitch` is true: the switch.
5. A row with a `menu`: a pill with a down chevron that pops an `NSMenu` where you clicked.
6. A row with an `action` and no switch state: the pill is the button.
7. Otherwise a pill, or nothing when `showsBadge` is false.

`StateBadge` is the pill: filled and tinted when engaged, hollow when not.
States are `on`, `off`, `count(n)` and `ok` (PolicyPanel.swift:1186-1214).
Set `showsBadge = false` for a row that is only a thing to act on, so no pill
claims a state nobody measured (Policy.swift:249-250).

- **Keyboard on a system row** (PolicyPanel.swift:794-810):
  - Return runs the click action or the first button.
  - Space flips a switch.
  - → opens and ← closes a row with children.
  - ← and → step a `choices` row.
  - ⌘↩ and ⌫ press Approve and Deny, only once the row is open.

### Plain `Button`

Buttons outside rows follow a small set of styles.

| Style | Use | Line |
|---|---|---|
| `.borderless` with secondary tint and an SF Symbol | Icon actions in headers and rows, such as refresh, clear, fold | Lights.swift:354, Usage.swift:336 |
| `.link` | A text action that reads as a link: Retry, Default order, Show name | States.swift:49, Settings.swift:88 |
| `.borderedProminent` with a tint | The one main action on a hover page: New note, Stop the ring | QuickPages.swift:797, :760 |
| Default bordered with `.sbControlSize(.small)` | A secondary labelled action: All on, Add, Remove, Cancel | Lights.swift:351, NotePalette.swift:212 |
| `.plain` with a drawn background | A chip, pill or tab, never a bare label | NotesView.swift:1048, QuickPages.swift:511 |

Pick `.borderedProminent` for at most one button in a view.

### Chips and pills

| Piece | Looks like | Use | Line |
|---|---|---|---|
| `chip` in the note editor | Filled accent pill when set, dashed outline with a plus when unset | A value the owner can set later: expiry, reminder | NotesView.swift:1048-1057 |
| `ChipFlow` | Wrapping capsules, the last says "N more" | Inactive things on the hover card, one click each | QuickPages.swift:971 |
| Hover pills | Capsules with icon, the active one shows its word | Switching hover pages | QuickPages.swift:511-533 |
| `KeyPill` | Small crimson mono pill | Showing a key. It is a label, not a control | Actions.swift:261 |
| Preset chips in `WhenPanel` | Grey rounded grid cells | Time presets only | WhenPicker.swift:171-181 |

### Tab and page selectors (drawn segmented)

Native segmented controls drop icons, so tab selectors are drawn. Do not use
`Picker(.segmented)` to switch tabs.

| Piece | Use | Keyboard and scroll | Line |
|---|---|---|---|
| Space bar | Top-level spaces | Scroll over it steps spaces | PolicyPanel.swift:358-396 |
| `SubTabStrip` | Tabs in a space, and Settings sections. Unchosen pills drop to icons when tight | Ring shows when the keyboard is on it | SubTabs.swift:19-55 |
| Hover pills | Hover card pages | Number keys pick a page when no field has focus | QuickPages.swift:511 |
| Write and Read | The note editor mode | None of its own; Return writes, Esc reads | NotesView.swift:684-701 |

### Text input

| Piece | Use | Line |
|---|---|---|
| `TextField` with `.textFieldStyle(.plain)` and `.inputBox(focused:)` | Every one-line field. Soft fill, accent edge while focused | Inputs.swift:88-99 |
| `SearchField` | Search above a list. One word of placeholder, full scope in the tooltip, 250 ms debounce | PolicyPanel.swift:2197-2236 |
| `ScopedSearch` | Search plus an Everywhere or One project filter | PolicyPanel.swift:2170-2191 |
| `EditorText` | The multi-line note body. An `NSTextView` wrapper | Inputs.swift:258 |
| `.ask` row button | One line of text for a row action | PolicyPanel.swift:832 |

- **Keyboard rule:** Return does the field's main action. Escape only lets go of the keyboard, and never closes or deletes (design-system.html behaviour rules). Add `.onExitCommand { focused = false }` to match (PolicyPanel.swift:838).
- A menu bar app takes keystrokes only once it is active. Call `NSApp.activate(ignoringOtherApps: true)` before you focus a field (PolicyPanel.swift:1050).
- One AppKit exception: the add-device alert uses two `NSTextField`s inside an `NSAlert` (App.swift:1565).

### Colour

| Piece | Use | Line |
|---|---|---|
| `ColorDot` | A thing's one colour. A dot that opens `ColorGrid`, four wide. Arrows move, a digit picks, 0 is none, Escape closes | Inputs.swift:466-493, :496 |
| Tag swatch `Menu` | A tag's colour in Settings | TagColorsView.swift:128-141 |
| `ColorPicker` | Free colour for a note dot in Settings | NotePalette.swift:193, :208 |
| Bulb swatches and hue slider | Bulb colour, eight swatches and a hue strip | Lights.swift:543-581 |

For a note or timer colour, use `ColorDot`.

### Reorder

`ReorderStack` gives each row a grip and moves rows live while you drag (Reorder.swift:10-30).

- You supply `move`, called as the drag passes each row.
- You may supply `commit`, called once on drop, to save the order.

| Caller | Line |
|---|---|
| Settings tabs | Settings.swift:104 |
| Settings hover pages | Settings.swift:126 |
| Bulbs | Lights.swift:372 |
| Timers | Timers.swift:478 |
| Notes | NotesView.swift:225 |

### Containers

| Piece | Use | Line |
|---|---|---|
| `Card` (alias `SBCard`) | One rounded card of rows with hairline dividers | PolicyPanel.swift:740, :1442 |
| `GroupHeader` | Small-caps section label with an SF Symbol | PolicyPanel.swift:725 |
| `PendingMark`, `RowFailure`, `ReadingStatus` | Waiting, failed, and aged readings for any control | States.swift:11, :34, :67 |

## Rules every control follows

- **Move at once.** Show the value you asked for before the save returns. Policy rows read `shown`, the pending target, not the stored value (PolicyPanel.swift:1226-1228).
- **Block clicks while pending.** Use `.allowsHitTesting(pendingChange == nil)`, not greying out (PolicyPanel.swift:1277). The pending spinner takes the row's clock slot (PolicyPanel.swift:1273).
- **Fixed control column.** A policy row's control sits in a `PT.control` wide column so controls line up down the panel (PolicyPanel.swift:1269-1278, :35).
- **Sizes come from the scale.** Use `sbControlSize`, `si`, `sw` and `sc`, never a bare number (Scale.swift:70-79).
- **Scrolling over a slider steps it.** Wire `.scrollSteps(id, inContent: true, stepper: .slider())` on every slider. Up raises the value.
- **Keyboard comes from `RowKeyActions`.** A row sets only the actions it has, then attaches them with `.keyRow(id, actions)` (Keys.swift:417-431, :526).
- **Bulb rows use their own keys.** They go through `RowNav` and `KeyRouter.bulbs` (Keys.swift:564-589).

`RowKeyActions` fields:

| Field | Key | For |
|---|---|---|
| `primary` | Return | What a click does |
| `toggle` | Space | Flip a switch. Space falls back to `primary` when this is nil (Keys.swift:476-478) |
| `step` | ← and → | Step a slider or a choice |
| `isOpen`, `setOpen` | → and ← | Open or close a row with children |
| `confirm`, `deny` | ⌘↩ and ⌫ | Approve or deny a request |

Bulb row keys:

| Key | Does |
|---|---|
| Space | Flips the bulb |
| ← and → | Dim by 5 |
| ⇧← and ⇧→ | Change warmth by 200 |
| Return | Opens the colour strip |

## Checklist for a new setting

1. Is it a registry policy? Declare the type in the registry. Do not touch view code.
2. Two states? Declare `bool`, or an enum of exactly `["on","off"]`.
3. Not a policy but a Settings row? Build a `SystemRow` with an on/off `state` and an `action`, and give it a `key`. You get the switch, Space, pending and failure for free (Settings.swift:279-289 is a model).
4. A pick that is not on/off? 3 or fewer: `SystemRow.choices` (Settings.swift:336). More: see the inconsistency list, there is no row kind for a menu yet.
5. Run `--snapshot` in dark and light and look (design-kit.md:105).

## Inconsistencies found

Controls used against the rules above. Nothing was fixed.

1. **Checkbox for a two-state value.** `Toggle(...).toggleStyle(.checkbox)` for "Expire the note when it fires" (NotesView.swift:1032-1035). The rule is a switch.
2. **A boolean hidden in a menu.** "Keep ringing until dismissed" is a checkmark item inside the device menu (NotesView.swift:1358).
3. **Two named choices as a menu.** The device choice (This Mac or Phone) is a pill `Menu` in two places (Timers.swift:371-386, NotesView.swift:1352-1364). The table says 2 or 3 choices go in a segmented picker. The chip row may justify it, but it is a choice made by hand.
4. **Segmented with four choices.** The reminder repeat passes four choices to `WhenPanel`, which draws them segmented (NotesView.swift:1313, WhenPicker.swift:165-170). The rule caps segmented at 3.
5. **Snooze can exceed three segments.** The snooze menu passes every other option as a choice (PolicyPanel.swift:1395-1399). For a policy enum with four or more options this draws one segment per option.
6. **`SystemRow.choices` has no count guard.** It is always segmented, whatever the count (PolicyPanel.swift:1147-1155). Only Settings Size uses it today, with 3 (Settings.swift:339).
7. **No menu kind on `SystemRow`, so Settings hand-builds rows.** Ring sound and Ring for are plain `HStack` rows with `.menu` pickers (Settings.swift:235-265). They use `PT.rowV + 2` padding where `SystemRowView` uses `PT.rowV`, and they have no `.keyRow`, so Space and ← and → do nothing on them. They also show no pending or failure line.
8. **Hand-built switches skip `keyRow` and pending.** The custom colours switch (NotePalette.swift:230) and the hover card switches (QuickPages.swift:839) are bare `Toggle`s. Controls tab switches do use `keyRow` (Controls.swift:339, :361).
9. **The On/Off word appears only on policy rows.** `PolicyRowView` prints "On", "Off", "Allowed" or "Blocked" beside the switch (PolicyPanel.swift:1336). A `SystemRow` switch, the Controls tab and Lights print nothing (PolicyPanel.swift:1156, Controls.swift:348, Lights.swift:486). The state sits in the note text instead.
10. **`Later` does not use `WhenButton`.** The notes inbox offers three fixed times in a plain `Menu` (NotesInboxView.swift:94-98, :8-16). design-kit.md:115 says `WhenButton` is for any snooze or "until". This one has no typed time or calendar.
11. **Four ways to pick a colour, one unused.** `ColorDot`, the tag swatch `Menu`, the system `ColorPicker`, and the bulb swatches (see Colour above). `ColorBalls` is defined (Inputs.swift:575) and has no caller in `Sources/`.
12. **The `["on","off"]` check is order sensitive.** `["off","on"]` skips the switch and draws a two-segment picker (Policy.swift:93-94). A registry author who orders it the other way hits the exact bug this doc is meant to stop.
13. **Row button text.** The comment says every row button is an icon "so a new button can never come out as text" (PolicyPanel.swift:949-950). `words = true` is a deliberate opt-in (Policy.swift:288) and Settings uses it for four buttons (Settings.swift:321, :332, :505, :549), so the comment overstates the rule.

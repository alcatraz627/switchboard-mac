---
reader: developer
---

# Switchboard design system

Settings › Design system draws every token, primitive and composite listed here except the parts under Not on the page, from the real code in `Sources/DesignSystem.swift`.

Each sample on that page is the Kit part itself, so the page and this file describe the same set. Tokens live in code. This file names each one with its `file:line`.

```
scripts/build.sh
Switchboard --snapshot out.png --tab settings-window --settings-section design --window-height fit [--light]
Switchboard --snapshot-kit out.png [--light]
```

`--window-height` takes points or `fit`. `fit` draws the page tall and cuts the blank rows under the last part, so a picture is never cut short as a fixed number was.

## Tokens

### Colour

All from one value, `Look.signal` (`Sources/Look.swift:61`). Each token is a dark and light pair (`Tone`, `Look.swift:14`).

| Token | Where | Holds |
|---|---|---|
| `lines` | `Look.swift:62` | 5 space line colours: claude, records, desk, mac, around |
| `aspect` | `Look.swift:69` | clear, caution, stop, idle, changed |
| `cautionText`, `faint` | `Look.swift:72`, `:73` | amber words on a board; the faintest text |
| `cardFill`, `cardLine`, `cardHover`, `boardFill`, `rule`, `panelLine`, `panelTint` | `Look.swift:74` to `:84` | surfaces |
| `inkPlate`, `inkFlap`, `inkFlapText`, `keycapFill`, `keycapLine`, `keycapText` | `Look.swift:81` to `:87` | dark plates, flap tiles, key pills |
| `trackFill`, `trackRail`, `trackSleeper`, `rings` | `Look.swift:88` to `:94` | bars and gauges |
| `PaletteToken` | `Sources/Palette.swift:9` | 18 menu colours, light values only; outside the look |

### Type

| Token | Value | Where |
|---|---|---|
| `PT.title` | 14 semibold | `PolicyPanel.swift:20` |
| `PT.label` | 12.5 | `PolicyPanel.swift:21` |
| `PT.caption` | 11 | `PolicyPanel.swift:22` |
| `PT.section` | 11 semibold | `PolicyPanel.swift:23` |
| `PT.mono` | 11.5 medium, even digits | `PolicyPanel.swift:24` |
| `PT.plate` | 12 semibold, condensed | `Kit.swift:12` |
| `PT.figure(n)` | bold, condensed, even digits | `Kit.swift:14` |
| `BarFont` (menu) | 15, 13, 12, 11, 10 | `Sources/DesignKit.swift:14` |

Sizes also written by hand as `.sb(n)`: 9, 9.5, 10, 10.5, 11, 11.5, 12, 12.5, 13, 14, 15 (census in `DesignSystemPage.sizesInUse`).

### Metrics

Scaled by `sc` (control scale), so every value follows the size chosen in Settings.

| Token | Value | Where | Applies to |
|---|---|---|---|
| `PT.hit` | 24 | `PolicyPanel.swift:27` | height of every interactive Kit control |
| `PT.rowPad` | 6 | `PolicyPanel.swift:29` | row top and bottom. A row holding one control is `hit + 2 * rowPad` = 36 |
| `PT.gapXS` | 4 | `PolicyPanel.swift:31` | icon and word, small items on a line |
| `PT.gapS` | 8 | `PolicyPanel.swift:32` | between controls; row lead and trail (`KitCol`) |
| `PT.gap` | 12 | `PolicyPanel.swift:34` | between groups; card inset from the panel edge |
| `PT.gapL` | 16 | `PolicyPanel.swift:36` | between sections |
| `PT.band` | 22 | `PolicyPanel.swift:38` | a heading band: section plate, card head, summary line (text, never a control) |
| `PT.rowV`, `PT.rowH` | alias | `PolicyPanel.swift:40`, `:41` | `rowPad` and `gap` under their old names, for screens not yet moved |
| `PT.width` | 424 | `PolicyPanel.swift:43` | the panel |
| `PT.control` | 160 | `PolicyPanel.swift:49` | a choice's column |
| `PT.segment`, `PT.slider` | 52, 108 | `PolicyPanel.swift:50`, `:51` | a choice's least width; a slider |
| `KitCol` | mark 18, control 112, state 48, slot 34, gap 8, lead 8, trail 8, indent 26 | `Kit.swift:432` | row columns; `indent` is mark plus gap, so an opened row starts at the parent name's x |

`KitChoice` draws its track at `PT.hit` high: options are `hit - 2` inside a 1 point track inset (`KitForms.swift:68`).

### Radii

| Token | Value | Where |
|---|---|---|
| `look.radius.panel`, `card`, `control`, `chip`, `keycap` | 12, 8, 7, 11, 4 | `Look.swift:95` |

Radii also written by hand: 1, 1.25, 2, 3, 3.5, 4, 5, 6, 7, 8, 10 (`DesignSystemPage.radiiInUse`).

## Primitives

A primitive is one control or mark, with no row around it. States named are the ones the part takes; the page draws each one that can be drawn.

| Part | Where | States |
|---|---|---|
| `KitLamp` | `Kit.swift:79` | clear, caution, stop, idle, changed, held |
| `KitSignalHead` | `Kit.swift:1025` | clear, caution, stop |
| `KitToggle` (`RailSwitch`) | `Kit.swift:768`, `KitForms.swift:12` | on, off, disabled, locked (a lock on the knob); one per line colour |
| `KitChoice` | `KitForms.swift:101` | row form, disabled, narrow (icons only), editor form, menu form; selected and unselected |
| `KitSlider` | `Kit.swift:862` | default, ruler, disabled |
| `FormDial` | `KitForms.swift:200` | number, clock, span, empty |
| `FormDate` | `KitForms.swift:415` | default |
| `FormTitle` | `KitForms.swift:53` | empty, filled |
| `FormLine` | `KitForms.swift:32` | default |
| `FormDays` | `KitForms.swift:319` | all, some, reset day |
| `FormSpan` | `KitForms.swift:375` | range, wrapped, limit |
| `KitWeekBar` | `KitBar.swift:134` | clear, caution, stop |
| `KitFlap`, `KitFigure`, `KitRingMark` | `KitBar.swift:346`, `:333`, `:322` | figure sizes; ring hues |
| `KeyPill` | `Actions.swift:274` | default |
| `KitCopyLine` | `Kit.swift:667` | default; copied |
| `PendingMark` | `States.swift:11` | busy; not on the page |
| `RowFailure` | `States.swift:34` | failed, with Retry; dismiss target 24 by 24 |
| `KitRule`, `KitPressStyle` | `Kit.swift:291`, `:109` | line between rows; press dim |

## Composites

A composite is a row, card or group made of primitives.

| Part | Where | Forms |
|---|---|---|
| `KitRow` | `Kit.swift:450` | mark, name, detail beside or under, one control, state word, slot, below band, indent, copy line, struck, dimmed |
| `KitSettingRow` | `Kit.swift:729` | one line, two line (subtitle), changed dot, pending, failed, disabled |
| `KitSwitchRow` | `Kit.swift:785` | on, off, permission (Allowed, Blocked) |
| `KitBoardRow` | `Kit.swift:898` | lamp, small word, state word in an aspect colour |
| `KitCard` (`Card`) | `Kit.swift:298`, `PolicyPanel.swift:973` | plain, with head and count, board; shares one choice track width across its rows |
| `KitSection` (`GroupHeader`) | `Kit.swift:225`, `PolicyPanel.swift:967` | plate in flow |
| `KitPinnedPlate` | `BoardStack.swift:390` | a section heading held at the top of a list: the same drawing as `KitFoldHead` in the list, 8 below what stands over it |
| `KitFoldSection`, `KitFold` | `KitFold.swift:158`, `:15` | open, folded, folded with words; rows under a switch |
| `KitAside` | `KitDraft.swift:352` | closed, open |
| `KitFocal`, `KitSummaryLine` | `Kit.swift:1055`, `:1122` | focal strip; up to four bits |
| `KitMeter`, `KitGauge`, `KitMeterChip` | `KitMeter.swift:57`, `KitBar.swift:251`, `KitMeter.swift:23` | rings with chips |
| `KitLevelBar` | `KitLevelBar.swift:8` | on, off |
| `DraftBar`, `DraftRow` | `KitDraft.swift:239`, `:265` | changes not applied yet; not on the page |
| `HintLine` | `Kit.swift:1258` | keys for the focused row; not on the page |
| `RowNote` | `Kit.swift:377` | snoozed, everywhere, follows, default (retired by the timing slot, below); drawn under Retiring in the gallery |
| `KitReading` | `KitReading.swift:5` | an opened list row: one text in reading size, then facts in two columns; a row says which by `SystemRow.reading` |
| `KitGallery` | `Kit.swift:1159` | every row kind together; also `--snapshot-kit` |
| `KitCardTabs` | `KitCardTabs.swift:26` | `.go` (one ringed) and `.jump` (none ringed); a card with a lamp; an empty card with no action; subtitle of one or two parts |
| `KitScopeMenu`, `KitScopeLine`, `KitMenuRow` | `KitScopeMenu.swift:53`, `:264`, `:220` | `.target` (a click writes: Everywhere, projects) and `.filter` (narrows: All, Everywhere, projects); the open list is drawn by `--tab scopes` and `--tab scopes-filter`, the closed face on the page |
| `KitConfirm`, `KitConfirmView` | `KitConfirm.swift:9`, `:197` | destructive (the darker stop red in both modes, white verb), plain (line colour verb), notice (one button), form (text boxes); the sheet's content is drawn by `--snapshot-confirm --kind destructive\|plain\|long\|notice\|form`, the page shows two |

## Not on the page

`DraftBar`, `DraftRow`, `HintLine`, `PendingMark` and the pending form of `KitSettingRow` are in the tables above and are not drawn. `PendingMark` draws a `ProgressView`, blank in a snapshot; the others need a live store or key table.

## Rules

Weight order, heaviest first:

1. The row's value control.
2. The opened block's actions.
3. Presets and hints: plain text or one menu.

An opened block has one filled control at most. A card holds rows; an opened block gets a rule, not a second well. Anything opened under a row starts at the row name's x: `KitCol.indent` moves the child's mark column to it, and the mark sits on that column's left edge. The rail runs under the parent's mark. This holds for a parent that has a mark; a parent without one has its name at `KitCol.lead` and its children start there too.

Choices in one card draw alike. The widest row-form `KitChoice` reports the width its words need (`ChoiceNeed`), and the card hands the larger of that and `PT.control` back to every choice in it (`SharedChoiceWidth`, `KitForms.swift:87`). All show words, or none do. A choice drawn narrower than `PT.control` is the narrow form and sits out. A row with a wide control gives its name the room that is left, on up to two lines.

A picture fails when:

- Two controls on one line differ in height.
- A block's left edge misses the row name's x.
- A secondary control is filled, or larger than the value control.
- A container sits in a container inside a card.
- A gap is not 4, 8, 12 or 16.

The never list. The N numbers are the control spec's own, kept so a finding can cite them. Each is checked on a picture, or by the command shown.

| # | Never | Check | Now |
|---|---|---|---|
| N1 | A native macOS segmented control | `rg "pickerStyle\(\.segmented\)" Sources` | 0 hits |
| N2 | A choice option with no icon | picture; `--probe-options` | passes |
| N3 | Off and block share an icon | `--probe-options` | passes |
| N4 | "Default is", "Everywhere is", "Follows Everywhere" under a name | `rg "Default is\|Follows Everywhere" Sources` | open: `PolicyPanel.swift:1710`, `:1716`, `Kit.swift:408` |
| N5 | A clock anywhere but the slot | picture | open: the clock rides the second line (`PolicyPanel.swift:1723`) |
| N7 | A setting row whose slot is invisible until hover | picture at rest | open on every House rules row: `slot` draws at opacity 0 until hover (`Kit.swift:600`), and the column is always reserved |
| N13 | System blue on any part | `rg "accentColor" Sources` | open: 17 sites in 11 files |
| N17 | Choices in one card with ragged option edges | picture | passes: Usage › 5 hours and Other limits draw words in every choice |
| N18 | A target under 24 by 24 | frame of each part | Kit parts pass; screens open |
| N19 | A literal radius | `rg "cornerRadius: ?[0-9]" Sources` | open: 66 sites in 28 files |

Six more come from Apple's macOS guidelines and agree with rulings already made here.

| Never | Check | Now |
|---|---|---|
| Text under 10 pt, Apple's macOS floor | `rg -c "\.sb\((9\|9\.5)[,)]" Sources` | open: 10 sites in 7 files |
| State told by colour alone | a greyscale picture: every lamp, ring and toggle still reads by a word, glyph or shape | not checked yet |
| A hover response on a visual that does nothing on click | hover each meter, ring and lamp | not checked yet |
| Motion or translucency that ignores Reduce Motion and Reduce Transparency | `rg "accessibilityReduceMotion" Sources` | open: no part reads either setting |
| A confirm whose verb is Cancel, OK, Close or empty, or that has two buttons of one title | `KitConfirm.accepts(verb:)`; `--probe-board` fails on a refused verb; `rg "runModal\(\)" Sources` hits only the two open/save panels | holds at every confirm |
| Text under 4.5 to 1 contrast on its ground in either theme, or 3 to 1 at 18 pt or bold | measure the dark and light pictures | open: the slider thumb and copy line in light |

A confirm is for an uncommon action that cannot be undone. A common or undoable action gets none, and so does one whose loss is the point. The title says what will happen. A second line appears only when it adds a fact.

Which control a setting gets is decided by what it is, not by taste. The table is the control spec's W list (`20261218-switchboard-feedback/control-spec.md`, section 2):

| It is | Part |
|---|---|
| Two states, one of them off | `KitToggle` |
| 2 or 3 named options | `KitChoice` |
| 4 or more named options | `KitChoice`, menu form; never a native picker |
| A number with bounds | `KitSlider` in a row, `FormDial` in an editor |
| Changeable for a while, then back | `KitWhenSlot` at the row's right end |
| Has rules or a schedule | `KitWhenBlock` |
| Lists or writes per scope | `KitScopeMenu` |
| 2 to 6 sibling places at the top of a tab | `KitCardTabs` |
| Deletes, reaches another service or device, or widens access | `KitConfirm` |
| Only reports | `KitRow` with a state word |

N6, N8, N9 and N14 to N16 belong to the timing slot and card tabs (spec steps 5, 7). Those are not built. N10 and N11 hold: `--probe-board` fails when a click that writes offers All. N12 holds: a confirm sheet has Cancel on the left and a verb on the right, and the part refuses a verb named Cancel, OK or Close.

A confirm is `KitConfirm.ask(title, detail, verb:, destructive:) { action }`. It is a sheet on the panel's own window, so the panel stays open while it is up (`AnchoredPanel.belongsToPanel` counts the sheet as the panel's, and a click elsewhere or in another app leaves both). It answers later, so the action goes in the closure and runs once on the verb; Cancel, Escape and a closing panel run nothing. A second ask while one is up is dropped. With no window to hang from (the hover card, a menu item) it opens in a window of its own. Return confirms a plain verb; a destructive one (a delete) needs a click or ⌘Return. `KitConfirm.tell` is the one-button notice.

## Inconsistencies still open

| # | What | Evidence | Proposed standard |
|---|---|---|---|
| 1 | Two colour systems for one meaning | `Palette.swift` `warn.high` #CE4B43, `warn.mid` #C98A12, `success.high` #2E9E58 against the look's `stop`, `caution`, `clear` | The menu reads the look's aspects; `Palette.swift` keeps only model hues and metric tints |
| 2 | Palette has no dark values | the page names the block "Outside the look, light only" | A dark and light pair, as `Tone` |
| 3 | Parts fall back to the system accent outside a space | `Look.line` returns the accent for an unknown space (`Look.swift:59`) | Settings gets its own line, or reads `records` |
| 4 | Settings page icons use system colours | `SettingsPageInfo.all` (`SettingsWindow.swift:64`) | Tint each from the look |
| 5 | Eleven text sizes | 9 sizes used under 6 times each | Five roles, every `.sb(n)` mapped to one |
| 6 | Two text scales that do not meet | `PT.label` 12.5 against `BarFont.body` 12; `PT.title` 14 against `BarFont.title` 13 | One scale for panel and menu |
| 7 | Literal corner radii | 11 distinct values, 66 sites | Every radius reads a token; add `small` (3) if bars need it |
| 8 | Section headers change case | panel plates are capitals; Settings page names are sentence case | One case; capitals are the look's signature |
| 9 | Slider thumb nearly invisible in light | KitSlider rows, light | A `cardLine` ring on the thumb in light |
| 10 | Disabled toggles read as faint accent in light | KitToggle disabled, light; locked now differs by a lock on the knob | Disabled uses `idle` |
| 11 | Copy line text is faint | KitCopyLine, both themes | `label` size, `faint` only for the icon |
| 12 | Ring and aspect greens are near twins | `rings.week.to` dark equals `aspect.clear` dark | One token, or clearly different hues |
| 13 | `idle` changes hue between themes | #6D7888 dark, #8B8270 light | Confirm it is intended |
| 14 | An on toggle reads as off in records | records line is grey in both themes | On-state in `clear`, or a records line with more chroma |
| 15 | Control height set by hand outside the Kit | about 48 literal `height: sc(1x..3x)` in screens (Appetite, Keepwarm, PanelNav, BoardStack, PaceTab, WhenField, others) | Read `PT.hit` or `PT.band` |
| 16 | Two control columns | `KitCol.control` 112 for a row's control, `PT.control` 160 for a choice | One column width, or a named wide form |
| 18 | Native controls keep their own height | `Stepper` (`KitDraft.swift:296`), `Slider` (`KitDraft.swift:310`), `.borderedProminent` Apply (`KitDraft.swift:229`), `Menu` labels in `KitWhen.swift` | Wrap each in a Kit control at `PT.hit`; there is no Kit button part |
| 19 | Gaps off the 4, 8, 12, 16 set in Kit parts | 21 `spacing:` literals of 1, 2, 3, 5, 6, 7, 9, 10, 11 in `KitWhen`, `KitMeter`, `KitBar`, `KitDraft`, `Kit` | Read `PT.gapXS`, `gapS`, `gap` or `gapL` |
| 21 | Level bar sets its own height | 30, 36, 38 at its call sites (`QuickPages.swift:1352`, `Controls.swift:579`) | `PT.hit + 2 * PT.rowPad`, or a named form |
| 22 | Timing slot and opened block not built | spec steps 5, 7; `RowNote` remains; the Agents permission board (`PermissionBoard.swift:76`) takes its gaps, radius and heights from no token | Build per the control spec |
| 23 | Hover, busy and the menu face cannot be drawn in a snapshot | `KitChoiceOption` and `KitCopyLine` hold hover in `@State`; `PendingMark` draws a `ProgressView`, blank in a snapshot; `Menu` labels draw without their capsule, so the menu form on the page shows an icon and a word only | Drive hover through a preview flag; treat the rest as read in the app |
| 24 | A row is taller | a row with a control is 36, up from 26 to 28: House rules grew from 860 to 1000 px at 18 rows | Confirm the density, or lower `PT.rowPad` |

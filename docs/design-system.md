---
reader: owner
---

# Switchboard's design system, as built

Settings › Design system draws every token, scale and part from the real code.
This file lists what that page shows is inconsistent, with a proposed standard
for each, for the owner to rule on. Nothing below has been changed yet.

## What exists

| Layer | Where | What it holds |
|---|---|---|
| Look "Signal box" | `Sources/Look.swift` | 5 line colours, 5 aspects, 2 text, 7 surfaces, 3 ink, 3 keycap, 3 track, 4 rings, 5 radii; each a dark and light pair |
| Panel metrics and text roles | `Sources/PolicyPanel.swift` `PT` | title 14, label 12.5, mono 11.5, section 11, caption 11; gap, row padding, widths |
| Menu text roles | `Sources/DesignKit.swift` `BarFont` | 15, 13, 12, 11, 10 (AppKit) |
| Menu colours | `Sources/Palette.swift` | 18 colours, light values only, user-editable |
| Primitives | `Kit.swift`, `KitBar.swift`, `KitForms.swift`, `Actions.swift` | lamp, signal head, toggle, segment, slider, flap, ring mark, key pill, copy line, choice, dial, days, span |
| Composites | `Kit.swift`, `KitDraft.swift`, `KitLevelBar.swift` | rows, switch rows, cards, board, focal line, summary line, fold sections, aside, level bar |

## Inconsistencies

| # | What | Evidence | Proposed standard |
|---|---|---|---|
| 1 | Two colour systems for one meaning | `Palette.swift` severity (`warn.high` #CE4B43, `warn.mid` #C98A12, `success.high` #2E9E58) differs from the look's aspects (`stop`, `caution`, `clear`) in both themes | The menu reads the look's aspects; `Palette.swift` keeps only what the look lacks (model hues, metric tints), each with a dark value |
| 2 | Palette has no dark values | every `Palette.swift` swatch reads "no dark value" | Give each a dark and light pair, as `Tone` |
| 3 | Parts fall back to the system accent outside a space | Settings › Design system: toggle, choice, days and span draw macOS blue; in the panel they draw the space's line colour | Settings gets its own line (or reads "records"), never the system accent |
| 4 | Settings page icons use system colours | `.gray .green .blue .indigo .purple .orange .pink` in `SettingsPageInfo.all` | Tint each from the look (the line of the space it configures, `records` for app-wide pages) |
| 5 | Eleven text sizes | 9, 9.5, 10, 10.5, 11, 11.5, 12, 12.5, 13, 14, 15; 9 sizes are used under 6 times | Five roles (title, label, body, caption, micro), every `.sb(n)` mapped to one |
| 6 | Two text scales that do not meet | `PT.label` 12.5 vs `BarFont.body` 12; `PT.title` 14 vs `BarFont.title` 13 | One scale shared by panel and menu |
| 7 | Eleven literal corner radii | 1, 1.25, 2, 3, 3.5, 4, 5, 6, 7, 8, 10 written in views, against 5 tokens | Every radius reads a token; add a `small` (3) if bars need it |
| 8 | Section headers change case | panel sections are tracked capitals ("SWITCHES"); Settings and this page use sentence case; `PT.section` says sentence case | Pick one; the panel's capitals are the look's signature |
| 9 | Slider thumb nearly invisible in light | Settings › Design system, light: KitSlider and the Built-in display row | Give the thumb a `cardLine` ring in light |
| 10 | Disabled and locked toggles read as faint blue in light | Primitives row, light | Disabled uses `idle`, not a faded accent |
| 11 | Copy line text is faint | KitCopyLine reads as placeholder text in both themes | Draw it at `label` with `faint` only for the copy icon |
| 12 | Ring and aspect greens are near twins | `rings.week.to` dark = `aspect.clear` dark (#3FD890); light values differ (#2A9D61 vs #1B8C52) | Either the same token or clearly different hues |
| 14 | An "on" toggle reads as off in the records space | Settings sits in records, whose line (#A8B8CB / #5B6C7F) gives a grey on-state next to a grey off-state (Design system › Primitives) | A records toggle draws its on-state in `clear`, or records gets a line with more chroma |
| 13 | Idle changes hue between themes | `idle` is cool grey-blue in dark (#6D7888) and warm brown-grey in light (#8B8270) | Intended (warm paper light theme)? Confirm, or keep one hue |
| 15 | No control height exists | Controls are 16, 21, 23, 24 or 28 high (`KitForms.swift:77`, `:88`) | One height, below |

## Metrics (draft, for the owner's ruling)

| Token | Value | Applies to |
|---|---|---|
| `PT.hit` | 24 | Every control in the panel |
| `PT.rowPad` | 6 | Row padding, top and bottom. A row is 36 high |
| Gap | 4 or 8 | Between controls |
| Group gap | 12 | Between groups, and the card inset |
| Section gap | 16 | Between sections |
| Left edge | Row name's x | Anything opened under a row |
| Nesting | One level | A card holds rows. An opened block gets a rule, not a second well |

Weight order, heaviest first:

1. The row's value control.
2. The opened block's actions.
3. Presets and hints. These are plain text or one menu.

An opened block has one filled control at most.

A picture fails when:

- Two controls on one line differ in height.
- A block's left edge misses the row name's x.
- A secondary control is filled, or larger than the value control.
- A container sits in a container inside a card.
- A gap is not 4, 8, 12 or 16.

## Pictures

Dark and light, the whole page, are kept outside the repo (taken 18 Dec 2026).

## How to redraw it

```
scripts/build.sh
Switchboard --snapshot out.png --tab settings-window --settings-section design --window-height 4200 [--light]
```

The type and radius counts on the page are a census of `Sources/` taken on 18 Dec 2026
(`rg -o '\.sb\(\d+(\.\d+)?' Sources`, `rg -o 'cornerRadius: ?[0-9.]+' Sources`); rerun
them after a cleanup and update `DesignSystemPage.sizesInUse` and `radiiInUse`.

import SwiftUI

// ── Design system page ──────────────────────────────────────────────────────
// Every token, scale and part the app draws with, on one Settings page, drawn by
// the real code and built only from the Kit's own sections, cards and rows. It
// exists so an inconsistency shows on sight. Findings: docs/design-system.md.

struct DesignSystemPage: View {
    @Environment(\.look) private var look
    @State private var on = true
    @State private var off = false
    @State private var choice = "allow"
    @State private var level = 0.62
    @State private var answer = "more"
    @State private var dial = 70.0
    @State private var days: [String]? = ["mon", "tue", "wed", "thu", "fri"]

    /// The line of the space that holds Settings, so the parts here draw as they do in the panel.
    private var line: String { Visibility.spaces.first { $0.tabs.contains("settings") }?.id ?? "records" }

    var body: some View {
        VStack(alignment: .leading, spacing: PT.gap) {
            theme
            colours
            outside
            type
            shape
            primitives
            composites
        }
        .environment(\.lineSpace, line)
    }

    // ── Theme ──

    private var theme: some View {
        group("Theme", "Each look is one value in Look.swift; a second look is a second value, not a rewrite.") {
            KitRow(mark: .lamp(.clear), name: "Signal box", detail: "Spaces are railway lines, states are signal aspects",
                   state: KitState("In use"))
            ForEach(["Flight deck", "Hardware", "Exchange"], id: \.self) { name in
                KitRule()
                KitRow(mark: .lamp(.idle), name: name, state: KitState("Not built", dim: true)).dimmedName()
            }
        }
    }

    // ── Colours in the look ──

    private struct Token: Identifiable {
        let name: String
        let tone: Tone
        var id: String { name }
    }

    private var palette: [(String, String, [Token])] {
        [
            ("Lines", "tram", look.lines.keys.sorted().map { Token(name: $0, tone: look.lines[$0]!) }),
            ("Aspects", "light.beacon.max", [Token(name: "clear", tone: look.aspect.clear), Token(name: "caution", tone: look.aspect.caution),
                                             Token(name: "stop", tone: look.aspect.stop), Token(name: "idle", tone: look.aspect.idle),
                                             Token(name: "changed", tone: look.aspect.changed)]),
            ("Text", "textformat", [Token(name: "cautionText", tone: look.cautionText), Token(name: "faint", tone: look.faint)]),
            ("Surfaces", "square.stack", [Token(name: "cardFill", tone: look.cardFill), Token(name: "cardLine", tone: look.cardLine),
                                          Token(name: "cardHover", tone: look.cardHover), Token(name: "boardFill", tone: look.boardFill),
                                          Token(name: "rule", tone: look.rule), Token(name: "panelLine", tone: look.panelLine),
                                          Token(name: "panelTint", tone: look.panelTint), Token(name: "pinPlate", tone: look.pinPlate)]),
            ("Ink and keycaps", "keyboard", [Token(name: "inkPlate", tone: look.inkPlate), Token(name: "inkFlap", tone: look.inkFlap),
                                             Token(name: "inkFlapText", tone: look.inkFlapText), Token(name: "keycapFill", tone: look.keycapFill),
                                             Token(name: "keycapLine", tone: look.keycapLine), Token(name: "keycapText", tone: look.keycapText)]),
            ("Tracks and rings", "gauge.with.dots.needle.50percent",
             [Token(name: "trackFill", tone: look.trackFill), Token(name: "trackRail", tone: look.trackRail),
              Token(name: "trackSleeper", tone: look.trackSleeper), Token(name: "ring week", tone: look.rings.week.to),
              Token(name: "ring model", tone: look.rings.model.to), Token(name: "ring 5 hours", tone: look.rings.short.to),
              Token(name: "ring warn", tone: look.rings.warn)]),
        ]
    }

    private var colours: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Colours in the look")
            caption("Every token has a dark and a light value. Each chip shows both, on the panel's own dark and light grounds.")
            ForEach(palette, id: \.0) { title, icon, tokens in
                place(title, icon)
                Card {
                    ForEach(Array(tokens.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { KitRule() }
                        KitRow(name: t.name, detail: describe(t.tone.dark) + "  ·  " + describe(t.tone.light), control: {
                            HStack(spacing: sc(4)) { chip(t.tone.dark, dark: true); chip(t.tone.light, dark: false) }
                        })
                    }
                }
            }
        }
    }

    // ── Colours outside the look ──

    private var outside: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Colours outside the look")
            caption("Palette.swift colours the menu bar dropdown. It has light values only and its own reds, ambers and greens.")
            Card {
                ForEach(Array(PaletteToken.allCases.enumerated()), id: \.element) { i, t in
                    if i > 0 { KitRule() }
                    KitRow(name: t.rawValue, detail: describe(PaletteStore.shared.color(for: t)) + "  ·  no dark value", control: {
                        chip(PaletteStore.shared.color(for: t), dark: false)
                    })
                }
            }
            place("Settings page icons", "gearshape")
            Card {
                ForEach(Array(SettingsPageInfo.all.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { KitRule() }
                    KitRow(mark: .symbol(p.icon), name: p.title, detail: "system colour, not a look token", control: {
                        RoundedRectangle(cornerRadius: look.radius.keycap).fill(p.tint).frame(width: sc(30), height: sc(18))
                    })
                }
            }
        }
    }

    // ── Type ──

    /// Every text size views ask for directly, with how many places ask (count of `.sb(n` in Sources, 18 Dec 2026).
    static let sizesInUse: [(CGFloat, Int)] = [(9, 8), (9.5, 3), (10, 22), (10.5, 25), (11, 26), (11.5, 20), (12, 19),
                                               (12.5, 3), (13, 5), (14, 1), (15, 1)]

    private var type: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Type")
            caption("The panel's roles (PT), the menu's roles (BarFont), then every size a view asks for by number.")
            place("Panel roles", "rectangle.split.3x1")
            Card {
                sample("PT.title", "14 semibold", PT.title); KitRule()
                sample("PT.label", "12.5", PT.label); KitRule()
                sample("PT.mono", "11.5 medium, even digits", PT.mono); KitRule()
                sample("PT.section", "11 semibold", PT.section); KitRule()
                sample("PT.caption", "11", PT.caption)
            }
            place("Menu roles", "menubar.rectangle")
            Card {
                sample("BarFont.switchboardTitle", "15 semibold", Font(BarFont.switchboardTitle)); KitRule()
                sample("BarFont.title", "13 semibold", Font(BarFont.title)); KitRule()
                sample("BarFont.body", "12", Font(BarFont.body)); KitRule()
                sample("BarFont.caption", "11", Font(BarFont.caption)); KitRule()
                sample("BarFont.sectionLabel", "10 semibold", Font(BarFont.sectionLabel))
            }
            place("Sizes asked for by number", "number")
            Card {
                ForEach(Array(Self.sizesInUse.enumerated()), id: \.offset) { i, s in
                    if i > 0 { KitRule() }
                    sample(String(format: "%g pt", s.0), s.1 == 1 ? "1 place" : "\(s.1) places", .sb(s.0))
                }
            }
        }
    }

    private func sample(_ name: String, _ spec: String, _ font: Font) -> some View {
        KitRow(name: name, detail: spec, control: { Text("Week 62%").font(font).lineLimit(1) })
    }

    // ── Corners and spacing ──

    /// Corner radii written as numbers in views rather than read from the look (18 Dec 2026).
    static let radiiInUse: [CGFloat] = [1, 1.25, 2, 3, 3.5, 4, 5, 6, 7, 8, 10]

    private var shape: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Corners and spacing")
            caption("The look names five radii. Views also write eleven of their own, listed under them.")
            place("Radii in the look", "square.on.square")
            Card {
                corner("panel", look.radius.panel); KitRule()
                corner("card", look.radius.card); KitRule()
                corner("control", look.radius.control); KitRule()
                corner("chip", look.radius.chip); KitRule()
                corner("keycap", look.radius.keycap)
            }
            place("Radii written by hand", "pencil")
            Card {
                ForEach(Array(Self.radiiInUse.enumerated()), id: \.offset) { i, r in
                    if i > 0 { KitRule() }
                    corner(String(format: "%g", r), r, dim: true)
                }
            }
            place("Panel metrics", "ruler")
            Card {
                metric("PT.gap", "between groups", PT.gap); KitRule()
                metric("PT.rowH", "row side padding", PT.rowH); KitRule()
                metric("PT.rowV", "row top and bottom", PT.rowV); KitRule()
                metric("PT.segment", "a choice's least width", PT.segment); KitRule()
                metric("PT.slider", "a slider's width", PT.slider); KitRule()
                metric("PT.control", "the control column", PT.control); KitRule()
                metric("PT.width", "the panel", PT.width)
            }
        }
    }

    private func corner(_ name: String, _ r: CGFloat, dim: Bool = false) -> some View {
        KitRow(name: name, state: KitState(String(format: "%g", r), dim: dim), control: {
            RoundedRectangle(cornerRadius: r).fill(look.cardHover.color)
                .overlay(RoundedRectangle(cornerRadius: r).strokeBorder(look.line(line).color))
                .frame(width: sc(44), height: sc(22))
        })
    }

    private func metric(_ name: String, _ what: String, _ v: CGFloat) -> some View {
        // drawn at its true length, up to the control column's width
        KitRow(name: name, detail: what, state: KitState(String(format: "%g", v)), control: {
            HStack(spacing: 0) {
                Capsule().fill(look.line(line).color).frame(width: min(v, PT.control), height: sc(4))
                Spacer(minLength: 0)
            }
        })
    }

    // ── Primitives ──

    private var primitives: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Primitives")
            caption("The smallest parts, each in the states it can take, drawn in this space's line colour.")
            Card {
                part("KitLamp", "clear, caution, stop, idle, changed, held") {
                    HStack(spacing: sc(8)) {
                        ForEach([Aspect.clear, .caution, .stop, .idle, .changed], id: \.self) { KitLamp(aspect: $0) }
                        KitLamp(aspect: .caution, hold: true)
                    }
                }
                KitRule()
                part("KitSignalHead", "clear, caution, stop") {
                    HStack(spacing: sc(6)) { KitSignalHead(aspect: .clear); KitSignalHead(aspect: .caution); KitSignalHead(aspect: .stop) }
                }
                KitRule()
                part("KitToggle", "on, off, disabled, locked") {
                    HStack(spacing: sc(6)) { KitToggle(isOn: $on); KitToggle(isOn: $off); KitToggle(isOn: $on, disabled: true); KitToggle(isOn: $on, locked: true) }
                }
                KitRule()
                part("KitSegment", "three choices") {
                    KitSegment(options: [("prefer", "Prefer"), ("allow", "Allow"), ("block", "Block")], selection: $choice)
                }
                KitRule()
                part("KitSlider", "with its ruler") { KitSlider(value: $level, ruler: true) }
                KitRule()
                part("KitFlap", "a figure") { KitFlap(value: 42) }
                KitRule()
                part("KitRingMark", "week, model, 5 hours") {
                    HStack(spacing: sc(6)) { KitRingMark(hue: look.rings.week); KitRingMark(hue: look.rings.model); KitRingMark(hue: look.rings.short) }
                }
                KitRule()
                part("KeyPill", "keys") { HStack(spacing: sc(4)) { KeyPill(text: "⌘K"); KeyPill(text: "Esc"); KeyPill(text: "↵") } }
                KitRule()
                part("KitCopyLine", "a command to copy") { KitCopyLine(text: "svc need redis") }
                KitRule()
                part("FormChoice", "the rule editor's choice") {
                    FormChoice(title: "Answer", options: [("less", "Less", "minus"), ("usual", "Usual", "equal"), ("more", "More", "plus")], value: $answer)
                }
                KitRule()
                part("FormDial", "a number to step") { FormDial(key: "ds-dial", title: "Threshold", value: $dial, range: 0...100, unit: "%", integral: true) }
                KitRule()
                part("FormDays", "weekdays") { FormDays(days: $days, reset: nil, zone: .current) }
                KitRule()
                part("FormSpan", "a range to drag") {
                    FormSpan(start: 0, end: dial / 100, marker: 0.62, limit: dial / 100, select: { _, v in dial = (v * 100).rounded() })
                }
            }
        }
    }

    /// A primitive on its own row: its name and states above, the part itself below at full width.
    private func part<Content: View>(_ name: String, _ states: String, @ViewBuilder _ content: () -> Content) -> some View {
        KitRow(name: name, detail: states, below: AnyView(HStack { content(); Spacer(minLength: 0) }))
    }

    // ── Composites ──

    private var composites: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Composites")
            caption("Rows, cards, the board, focal lines and folds, as the panel draws them at its own width.")
            KitGallery().environment(\.lineSpace, line)
        }
    }

    // ── Page parts ──

    private func group<Content: View>(_ title: String, _ note: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: title)
            caption(note)
            Card { content() }
        }
    }

    /// A sub-heading inside a group, as the Usage and rules page names each tab's rules.
    private func place(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(title)
        }
        .font(PT.caption).foregroundStyle(.secondary).padding(.leading, 4).padding(.top, 2)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(PT.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    /// One value of a token on the panel's own ground for that theme, so a see-through colour shows as drawn.
    private func chip(_ c: NSColor, dark: Bool) -> some View {
        let ground = dark ? Look.signal.inkPlate.dark : (NSColor.fromHex("#F7F3E8") ?? .white)
        return ZStack { Color(nsColor: ground); Color(nsColor: c) }
            .frame(width: sc(30), height: sc(18))
            .clipShape(RoundedRectangle(cornerRadius: look.radius.keycap))
            .overlay(RoundedRectangle(cornerRadius: look.radius.keycap).strokeBorder(look.cardLine.color))
    }

    private func describe(_ c: NSColor) -> String {
        guard let s = c.usingColorSpace(.sRGB) else { return "system" }
        let hex = String(format: "#%02X%02X%02X", Int(s.redComponent * 255), Int(s.greenComponent * 255), Int(s.blueComponent * 255))
        return s.alphaComponent < 1 ? hex + String(format: " at %d%%", Int((s.alphaComponent * 100).rounded())) : hex
    }
}

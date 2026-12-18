import SwiftUI

// ── Design system page ──────────────────────────────────────────────────────
// Every token, primitive and composite the app draws with, on one Settings page. Each sample is the
// real part, built from the Kit's own cards and rows the way SettingsUsage.swift is, so a part that
// changes changes here. The same list, with where each one lives: docs/design-system.md.

struct DesignSystemPage: View {
    @Environment(\.look) private var look
    @State private var on = true
    @State private var off = false
    @State private var policy = "nudge"
    @State private var narrow = "block"
    @State private var answer = "usual"
    @State private var model = "sonnet"
    @State private var level = 0.62
    @State private var dial = 70.0
    @State private var clock = 540.0
    @State private var span = 1500.0
    @State private var days: [String]? = ["mon", "tue", "wed", "thu", "fri"]
    @State private var date = Date()
    @State private var title = ""
    @State private var filled = "Weekly review"
    @State private var cardTab = "Hooks"
    @State private var scopeTarget = KitScope.project(NSHomeDirectory() + "/Code/Claude/switchboard-mac")
    @State private var scopeFilter = KitScope.all

    /// Whether the window draws the tab row above its scroll, so the page leaves it out.
    var stripOutside = false
    @AppStorage(DesignTabs.key, store: AppDefaults.store) private var saved = DesignTabs.all[0].id

    /// The line of the space that holds Settings, so the parts here draw as they do in the panel.
    private var line: String { Visibility.spaces.first { $0.tabs.contains("settings") }?.id ?? "records" }

    var body: some View {
        // One tab at a time, parts first: a reader looking for a control never scrolls past tokens.
        VStack(alignment: .leading, spacing: PT.gapL) {
            if !stripOutside { DesignTabs.Strip() }
            switch DesignTabs.current(saved) {
            case "composites": composites
            case "theme": theme; colours
            case "type": type
            case "metrics": metrics
            default: primitives
            }
        }
        .environment(\.lineSpace, line)
    }

    // ── Page parts ──

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PT.gapS) {
            // the tab already names its one section, so only a second section on a tab gets a header
            if DesignTabs.all.first(where: { $0.id == DesignTabs.current(saved) })?.title != title { GroupHeader(name: title) }
            content()
        }
    }

    /// A sub-heading over one card, as the Usage and rules page names each tab's rules.
    private func block<Content: View>(_ title: String, _ icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PT.gapXS) {
            HStack(spacing: PT.gapXS) {
                Image(systemName: icon)
                Text(title)
            }
            .font(PT.caption).foregroundStyle(.secondary).padding(.leading, PT.gapXS)
            content()
        }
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
        return s.alphaComponent < 1 ? hex + String(format: " %d%%", Int((s.alphaComponent * 100).rounded())) : hex
    }

    // ── Theme ──

    private var theme: some View {
        section("Theme") {
            Card {
                KitRow(mark: .lamp(.clear), name: "Signal box", detail: "Railway lines, signal aspects", state: KitState("In use"))
                ForEach(["Flight deck", "Hardware", "Exchange"], id: \.self) { name in
                    KitRule()
                    KitRow(mark: .lamp(.idle), name: name, state: KitState("Not built", dim: true)).dimmedName()
                }
            }
        }
    }

    // ── Colour ──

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
                                          Token(name: "panelTint", tone: look.panelTint)]),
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

    /// One swatch in a colour grid: the dark and light values side by side, the token's name under them,
    /// and its hex values on hover.
    private func swatch(_ name: String, dark: NSColor?, light: NSColor) -> some View {
        VStack(spacing: PT.gapXS) {
            HStack(spacing: 2) {
                if let dark { chip(dark, dark: true) }
                chip(light, dark: false)
            }
            Text(name).font(PT.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity)
        .help(Text(dark.map { describe($0) + " · " } .map { $0 + describe(light) } ?? describe(light)))
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Card {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PT.gapS), count: 4), spacing: PT.gapS) {
                content()
            }
            .padding(PT.gapS)
        }
    }

    private var colours: some View {
        section("Colour") {
            ForEach(palette, id: \.0) { title, icon, tokens in
                block(title, icon) {
                    grid { ForEach(tokens) { t in swatch(t.name, dark: t.tone.dark, light: t.tone.light) } }
                }
            }
            block("Outside the look, light only", "paintpalette") {
                grid {
                    ForEach(PaletteToken.allCases, id: \.self) { t in
                        swatch(t.rawValue, dark: nil, light: PaletteStore.shared.color(for: t))
                    }
                }
            }
            block("Settings page icons, system colours", "gearshape") {
                grid {
                    ForEach(SettingsPageInfo.all, id: \.id) { p in
                        VStack(spacing: PT.gapXS) {
                            RoundedRectangle(cornerRadius: look.radius.keycap).fill(p.tint).frame(width: sc(30), height: sc(18))
                            Label(p.title, systemImage: p.icon).font(PT.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    // ── Type ──

    /// Every text size views ask for directly, with how many places ask (count of `.sb(n` in Sources, 18 Dec 2026).
    static let sizesInUse: [(CGFloat, Int)] = [(9, 8), (9.5, 3), (10, 22), (10.5, 25), (11, 26), (11.5, 20), (12, 19),
                                               (12.5, 3), (13, 5), (14, 1), (15, 1)]

    private var type: some View {
        section("Type") {
            block("Panel roles", "rectangle.split.3x1") {
                Card {
                    sample("PT.title", "14 semibold", PT.title); KitRule()
                    sample("PT.label", "12.5", PT.label); KitRule()
                    sample("PT.mono", "11.5 medium, even digits", PT.mono); KitRule()
                    sample("PT.section", "11 semibold", PT.section); KitRule()
                    sample("PT.caption", "11", PT.caption); KitRule()
                    sample("PT.plate", "12 semibold, condensed", PT.plate); KitRule()
                    sample("PT.figure", "bold, condensed, even digits", PT.figure(14))
                }
            }
            block("Menu roles", "menubar.rectangle") {
                Card {
                    sample("BarFont.switchboardTitle", "15 semibold", Font(BarFont.switchboardTitle)); KitRule()
                    sample("BarFont.title", "13 semibold", Font(BarFont.title)); KitRule()
                    sample("BarFont.body", "12", Font(BarFont.body)); KitRule()
                    sample("BarFont.caption", "11", Font(BarFont.caption)); KitRule()
                    sample("BarFont.sectionLabel", "10 semibold", Font(BarFont.sectionLabel))
                }
            }
            block("Sizes written by hand", "number") {
                Card {
                    ForEach(Array(Self.sizesInUse.enumerated()), id: \.offset) { i, s in
                        if i > 0 { KitRule() }
                        sample(String(format: "%g pt", s.0), s.1 == 1 ? "1 place" : "\(s.1) places", .sb(s.0))
                    }
                }
            }
        }
    }

    private func sample(_ name: String, _ spec: String, _ font: Font) -> some View {
        KitRow(name: name, detail: spec, control: { Text("Week 62%").font(font).lineLimit(1) })
    }

    // ── Metrics ──

    /// Corner radii written as numbers in views rather than read from the look (18 Dec 2026).
    static let radiiInUse: [CGFloat] = [1, 1.25, 2, 3, 3.5, 4, 5, 6, 7, 8, 10]

    private var metrics: some View {
        section("Metrics") {
            block("Heights", "arrow.up.and.down") {
                Card {
                    height("PT.hit", "every control", PT.hit); KitRule()
                    height("PT.rowPad", "row top and bottom", PT.rowPad); KitRule()
                    KitRow(name: "Row", detail: "hit and two row pads", state: KitState(String(format: "%g", PT.hit + 2 * PT.rowPad)), control: {
                        ZStack {
                            RoundedRectangle(cornerRadius: look.radius.keycap).strokeBorder(look.rule.color)
                            RoundedRectangle(cornerRadius: look.radius.keycap).fill(look.line(line).color.opacity(0.17)).frame(height: PT.hit)
                        }
                        .frame(width: sc(44), height: PT.hit + 2 * PT.rowPad)
                    }); KitRule()
                    height("PT.band", "plate, card head", PT.band)
                }
            }
            block("Gaps", "arrow.left.and.right") {
                Card {
                    gap("PT.gapXS", "icon and word", PT.gapXS); KitRule()
                    gap("PT.gapS", "between controls", PT.gapS); KitRule()
                    gap("PT.gap", "between groups", PT.gap); KitRule()
                    gap("PT.gapL", "between sections", PT.gapL)
                }
            }
            block("Widths", "ruler") {
                Card {
                    width("PT.width", "the panel", PT.width); KitRule()
                    width("PT.control", "choice column", PT.control); KitRule()
                    width("KitCol.control", "row control column", KitCol.control); KitRule()
                    width("PT.slider", "a slider", PT.slider); KitRule()
                    width("PT.segment", "a choice's least width", PT.segment); KitRule()
                    width("KitCol.state", "state word", KitCol.state); KitRule()
                    width("KitCol.slot", "slot", KitCol.slot); KitRule()
                    width("KitCol.mark", "mark", KitCol.mark); KitRule()
                    width("KitCol.lead", "row inset, both sides", KitCol.lead)
                }
            }
            block("Radii in the look", "square.on.square") {
                Card {
                    corner("panel", look.radius.panel); KitRule()
                    corner("card", look.radius.card); KitRule()
                    corner("control", look.radius.control); KitRule()
                    corner("chip", look.radius.chip); KitRule()
                    corner("keycap", look.radius.keycap)
                }
            }
            block("Radii written by hand", "pencil") {
                Card {
                    ForEach(Array(Self.radiiInUse.enumerated()), id: \.offset) { i, r in
                        if i > 0 { KitRule() }
                        corner(String(format: "%g", r), r, dim: true)
                    }
                }
            }
        }
    }

    private func height(_ name: String, _ what: String, _ v: CGFloat) -> some View {
        KitRow(name: name, detail: what, state: KitState(String(format: "%g", v)), control: {
            RoundedRectangle(cornerRadius: look.radius.keycap).fill(look.line(line).color.opacity(0.17))
                .overlay(RoundedRectangle(cornerRadius: look.radius.keycap).strokeBorder(look.line(line).color))
                .frame(width: sc(44), height: v)
        })
    }

    private func gap(_ name: String, _ what: String, _ v: CGFloat) -> some View {
        KitRow(name: name, detail: what, state: KitState(String(format: "%g", v)), control: {
            HStack(spacing: v) {
                RoundedRectangle(cornerRadius: look.radius.keycap).fill(look.line(line).color).frame(width: sc(10), height: sc(14))
                RoundedRectangle(cornerRadius: look.radius.keycap).fill(look.line(line).color).frame(width: sc(10), height: sc(14))
            }
        })
    }

    /// Drawn at its true length where it fits the choice column; the panel's own width is a number only.
    private func width(_ name: String, _ what: String, _ v: CGFloat) -> some View {
        KitRow(name: name, detail: what, state: KitState(String(format: "%g", v)), control: {
            // every bar starts at the column's left edge, so lengths compare by eye
            HStack(spacing: 0) {
                if v <= PT.control { Capsule().fill(look.line(line).color).frame(width: v, height: sc(4)) }
            }.frame(width: PT.control, alignment: .leading)
        })
        .controlWidth(PT.control)
    }

    private func corner(_ name: String, _ r: CGFloat, dim: Bool = false) -> some View {
        KitRow(name: name, state: KitState(String(format: "%g", r), dim: dim), control: {
            RoundedRectangle(cornerRadius: r).fill(look.cardHover.color)
                .overlay(RoundedRectangle(cornerRadius: r).strokeBorder(look.line(line).color))
                .frame(width: sc(44), height: sc(28))
        })
    }

    // ── Primitives ──

    private static let picks = [
        KitPickItem(icon: "gauge.with.dots.needle.33percent", title: "Usage", detail: "Claude week at 41%") {},
        KitPickItem(icon: "arrow.clockwise", title: "Before a reset", detail: "Claude week resets Tue 09:00") {},
        KitPickItem(icon: "clock", title: "Hours", detail: "08:00 to 20:00") {}]

    private var primitives: some View {
        section("Primitives") {
            Group {
                primitive("KitLamp") {
                    strip([("clear", AnyView(KitLamp(aspect: .clear))), ("caution", AnyView(KitLamp(aspect: .caution))),
                           ("stop", AnyView(KitLamp(aspect: .stop))), ("idle", AnyView(KitLamp(aspect: .idle))),
                           ("changed", AnyView(KitLamp(aspect: .changed))), ("held", AnyView(KitLamp(aspect: .caution, hold: true)))])
                }
                primitive("KitSignalHead") {
                    strip([("clear", AnyView(KitSignalHead(aspect: .clear))), ("caution", AnyView(KitSignalHead(aspect: .caution))),
                           ("stop", AnyView(KitSignalHead(aspect: .stop)))])
                }
                primitive("KitToggle") {
                    strip([("on", AnyView(KitToggle(isOn: $on))), ("off", AnyView(KitToggle(isOn: $off))),
                           ("disabled on", AnyView(KitToggle(isOn: $on, disabled: true))), ("disabled", AnyView(KitToggle(isOn: $off, disabled: true))),
                           ("locked", AnyView(KitToggle(isOn: $on, locked: true)))])
                    KitRule()
                    strip(Visibility.spaces.map { s in (s.id, AnyView(KitToggle(isOn: $on).environment(\.lineSpace, s.id))) })
                }
                primitive("KitChoice") {
                    held("Default") { KitChoice(title: "Rule", words: ["off", "nudge", "block"], value: $policy, width: PT.control) }; KitRule()
                    held("Disabled") { KitChoice(title: "Rule", words: ["off", "nudge", "block"], value: $policy, width: PT.control).disabled(true) }; KitRule()
                    held("Narrow") { KitChoice(title: "Rule", words: ["off", "nudge", "block"], value: $narrow, width: sw(96)) }; KitRule()
                    held("Editor") {
                        KitChoice(title: "Answer", options: [("less", "Less", "minus"), ("usual", "Usual", "equal"), ("more", "More", "plus")], value: $answer)
                    }; KitRule()
                    held("Menu") { KitChoice(title: "Model", words: ["haiku", "sonnet", "opus", "lean", "thorough"], value: $model, menu: true) }
                }
                primitive("KitSlider") {
                    held("Default") { KitSlider(value: $level).frame(width: PT.control) }; KitRule()
                    held("Ruler") { KitSlider(value: $level, ruler: true).frame(width: PT.control) }; KitRule()
                    held("Disabled") { KitSlider(value: $level).disabled(true).frame(width: PT.control) }
                }
                primitive("FormDial") {
                    held("Number") { FormDial(key: "ds-dial", title: "Threshold", value: $dial, range: 0...100, unit: "%", integral: true) }; KitRule()
                    held("Clock") { FormDial(key: "ds-clock", title: "Time", value: $clock, range: 0...1439, step: 30, clock: true) }; KitRule()
                    held("Span") { FormDial(key: "ds-span", title: "For", value: $span, range: 0...10080, step: 30, span: true) }; KitRule()
                    held("Empty") { FormDial(key: "ds-empty", title: "None", value: $dial, range: 0...100, empty: true) }
                }
                primitive("FormDate") {
                    held("Default") { FormDate(key: "ds-date", date: $date, zone: .current) }
                }
                primitive("KitMonth") {
                    below("Default") { KitMonth(date: $date, from: Date()).frame(maxWidth: .infinity) }
                }
                primitive("KitPick") {
                    held("Closed") { KitPick(key: "ds-pick", title: "Add a condition", items: { Self.picks }) { KitAddFace(words: "Condition", over: $0) } }; KitRule()
                    below("Open") { KitPickList(items: Self.picks) { _ in }.frame(maxWidth: .infinity) }
                }
                primitive("KitReading") {
                    KitReading(text: "Ran the old build and called it checked.",
                               facts: [("Check before", "Name the file that proves the claim before typing it."), ("Times", "4"), ("Recent", "2"),
                                       ("Never again", "Run the thing that changed, then say it works.")])
                }
                primitive("KitLetters") { KitLetters(id: "ds", sample: KitLetters.sample) }
                primitive("KitStatus") {
                    strip([("", AnyView(KitStatus(aspect: .caution, word: "Unused"))), ("", AnyView(KitStatus(aspect: .stop, word: "Failed"))),
                           ("", AnyView(KitStatus(aspect: .clear, word: "Warm")))])
                }
                primitive("KitIconButton") {
                    strip([("Move up", AnyView(KitIconButton(icon: "arrow.up", tip: "Move up") {})), ("Duplicate", AnyView(KitIconButton(icon: "plus.square.on.square", tip: "Duplicate") {})),
                           ("Remove", AnyView(KitIconButton(icon: "trash", tip: "Remove") {}))])
                }
                primitive("FormTitle") {
                    held("Empty") { FormTitle(prompt: "Name", value: $title) }; KitRule()
                    held("Filled") { FormTitle(prompt: "Name", value: $filled) }
                }
                primitive("FormLine") {
                    FormLine("bell", "Notify") { KitToggle(isOn: $on) }.padding(.horizontal, KitCol.lead).padding(.vertical, PT.gap)
                }
            }
            Group {
                primitive("FormDays") {
                    below("All days") { FormDays(days: .constant(nil), reset: nil, zone: .current) }; KitRule()
                    below("Some") { FormDays(days: $days, reset: nil, zone: .current) }; KitRule()
                    below("Reset day") { FormDays(days: .constant(nil), reset: Date(), zone: .current) }
                }
                primitive("FormSpan") {
                    below("Range") { FormSpan(start: 0.25, end: 0.6) }; KitRule()
                    below("Wrapped") { FormSpan(start: 0.8, end: 0.2) }; KitRule()
                    below("Limit") { FormSpan(start: 0, end: 0.7, marker: 0.62, limit: 0.7, select: { _, _ in }) }
                }
                primitive("KitWeekBar") {
                    below("Clear") { bar(30) }; KitRule()
                    below("Caution") { bar(80) }; KitRule()
                    below("Stop") { bar(95) }
                }
                primitive("KitFlap") {
                    strip([("", AnyView(KitFlap(value: 2))), ("", AnyView(KitFlap(value: 42))), ("", AnyView(KitFlap(value: 118)))])
                }
                primitive("KitFigure") {
                    strip([("", AnyView(KitFigure(pct: 34))), ("", AnyView(KitFigure(pct: 62, size: 40)))])
                }
                primitive("KitRingMark") {
                    strip([("week", AnyView(KitRingMark(hue: look.rings.week))), ("model", AnyView(KitRingMark(hue: look.rings.model))),
                           ("5 hours", AnyView(KitRingMark(hue: look.rings.short)))])
                }
                primitive("KeyPill") {
                    strip([("", AnyView(KeyPill(text: "⌘K"))), ("", AnyView(KeyPill(text: "Esc"))), ("", AnyView(KeyPill(text: "↵")))])
                }
                primitive("KitCopyLine") {
                    held("Default") { KitCopyLine(text: "svc need redis") }
                }
                primitive("RowFailure") {
                    RowFailure(message: "Could not save", retry: {}, dismiss: {}).padding(.top, PT.gapS)
                }
            }
        }
    }

    private func primitive<Content: View>(_ name: String, @ViewBuilder _ content: () -> Content) -> some View {
        KitCard(title: name) { content() }
    }

    /// Small samples side by side, a state word under each.
    private func strip(_ items: [(String, AnyView)]) -> some View {
        HStack(alignment: .top, spacing: PT.gap) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(spacing: PT.gapXS) {
                    item.1.frame(minHeight: PT.hit).fixedSize(horizontal: false, vertical: true)
                    if !item.0.isEmpty { Text(item.0).font(PT.caption).foregroundStyle(look.faint.color) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, KitCol.lead).padding(.vertical, PT.gap)
    }

    /// One state on its own row: the state's word as the name, the part in the control column.
    private func held<Content: View>(_ state: String, @ViewBuilder _ content: () -> Content) -> some View {
        KitRow(name: state, control: content).controlWidth(PT.control)
    }

    /// One state of a part too wide for the control column: the word, then the part at full width.
    private func below<Content: View>(_ state: String, @ViewBuilder _ content: () -> Content) -> some View {
        KitRow(name: state, below: AnyView(content().frame(maxWidth: .infinity, alignment: .leading)))
    }

    private func bar(_ pct: Int) -> some View {
        KitWeekBar(ring: KitRing(pct: pct, hue: look.rings.week, warn: 75, danger: 90,
                                 posts: [KitPost(pct: 75, aspect: .caution, name: "Warn"), KitPost(pct: 90, aspect: .stop, name: "Stop")]), size: .small)
    }

    // ── Composites ──

    private func meterPart(_ id: String, _ name: String, _ pct: Int, _ hue: Look.Hue) -> KitMeterPart {
        KitMeterPart(id: id, name: name, ring: KitRing(pct: pct, hue: hue, warn: 75, danger: 90),
                     reset: .init(words: "Thu 02:37", help: "Resets"))
    }

    private var composites: some View {
        section("Composites") {
            block("Setting row", "slider.horizontal.3") {
                Card {
                    settingRow("Default") ; KitRule()
                    settingRow("Subtitle", subtitle: "Under 20%"); KitRule()
                    settingRow("Changed", changed: true); KitRule()
                    settingRow("Failed", failure: KitFailure(message: "Could not save", retry: {}, dismiss: {})); KitRule()
                    settingRow("Disabled", disabled: true)
                }
            }
            block("Opened block", "rectangle.expand.vertical") {
                Card {
                    KitSwitchRow(mark: .symbol("moon"), name: "Stay awake", isOn: $on)
                    KitFold(on) {
                        KitRule()
                        KitRow(mark: .symbol("clock"), name: "Until", indent: true, control: {
                            FormDial(key: "ds-open-clock", title: "Time", value: $clock, range: 0...1439, step: 30, clock: true)
                        }).controlWidth(PT.control)
                        KitRule()
                        KitRow(mark: .symbol("arrow.uturn.forward"), name: "Then", indent: true, control: {
                            KitChoice(title: "Rule", words: ["off", "nudge", "block"], value: $policy, width: PT.control)
                        }).controlWidth(PT.control)
                    }
                }
                Card {
                    KitAside(icon: "info.circle", words: "Closed", lines: [.init(lamp: .clear, name: "One line")])
                    KitRule()
                    KitAside(icon: "info.circle", words: "Open", lines: [.init(lamp: .clear, name: "Clear"), .init(lamp: .caution, name: "Caution", detail: "2 asking")],
                             key: "ds-aside-open", startOpen: true)
                }
            }
            block("List row", "list.bullet") {
                Card {
                    KitRow(name: "Detail beside", detail: "mac-mini", state: KitState("Up")); KitRule()
                    KitRow(name: "Detail under", detail: "Force push, reset, clean", state: KitState("On")).noteUnderName(); KitRule()
                    KitRow(name: "Copy line", state: KitState("On")).copying("~/Code/Claude/switchboard-mac"); KitRule()
                    KitRow(mark: .lamp(.caution), name: "Lamp mark", state: KitState("2", aspect: .caution)); KitRule()
                    KitRow(mark: .symbol("moon"), name: "Dimmed", state: KitState("Off", dim: true)).dimmedName(); KitRule()
                    KitRow(mark: .symbol("moon"), name: "Struck", state: KitState("Off", dim: true)).struckThrough()
                }
            }
            block("Card", "square") {
                Card { KitRow(name: "One row", state: KitState("On")) }
                KitCard(title: "With a head", count: 2) {
                    KitRow(name: "First", state: KitState("On")); KitRule()
                    KitRow(name: "Second", state: KitState("Off", dim: true))
                }
            }
            block("Section plate", "rectangle.topthird.inset.filled") {
                KitSection(title: "In flow", icon: "square.stack")
                KitPinnedPlate(title: "Pinned", icon: "square.stack", count: 3, lamp: .caution)
                    .frame(maxWidth: .infinity).frame(height: PT.band).clipShape(Rectangle())
            }
            block("Card tabs", "rectangle.split.3x1") {
                KitCardTabs(mode: .go(selected: cardTab), tabs: [
                    KitCardTab(id: "MCP", title: "MCP", icon: Icons.tab["plugins"] ?? "square", parts: ["4 servers", "28 plugins"], action: { cardTab = "MCP" }),
                    KitCardTab(id: "Hooks", title: "Hooks", icon: Icons.tab["rules"] ?? "square", parts: ["62 hooks", "3 broken"], action: { cardTab = "Hooks" }),
                    KitCardTab(id: "Library", title: "Library", icon: Icons.tab["library"] ?? "square", parts: ["140 skills", "30 docs"], action: { cardTab = "Library" }),
                ])
                KitCardTabs(mode: .jump, tabs: [
                    KitCardTab(id: "Mistakes", title: "Mistakes", icon: Icons.section["Mistakes"] ?? "square", parts: ["12 items"], action: {}),
                    KitCardTab(id: "Proposals", title: "Proposals", icon: Icons.section["Proposals"] ?? "square", parts: [KitCardTab.count(0, "item", "items")]),
                    KitCardTab(id: "Checkpoints", title: "Checkpoints", icon: Icons.section["Checkpoints"] ?? "square", parts: ["20 items"], lamp: .caution, action: {}),
                ])
            }
            block("Scope menu", "scope") {
                let home = NSHomeDirectory() + "/Code/Claude/"
                let projects = ["switchboard-mac", "claude-ipc", "local-models"].map { home + $0 }
                // the line carries the panel's own side inset; the page already has one
                KitScopeLine(mode: .target, projects: projects, choice: $scopeTarget, summary: "3 of 17 overridden", id: "ds-target")
                    .padding(.horizontal, -PT.gap)
                KitScopeLine(mode: .filter, projects: projects, choice: $scopeFilter, id: "ds-filter")
                    .padding(.horizontal, -PT.gap)
            }
            block("Confirm", "questionmark.bubble") {
                KitConfirmView(session: KitConfirmSession(.init(title: "Delete \u{201C}Groceries\u{201D}?", detail: "The file and any reminder it set are removed.",
                                                                verb: "Delete", destructive: true), action: { _ in }))
                KitConfirmView(session: KitConfirmSession(.init(title: "Turn Wi-Fi off?", detail: "This can disconnect remote sessions and other network connections.",
                                                                verb: "Turn off"), action: { _ in }))
            }
            block("Meter", "gauge.with.dots.needle.50percent") {
                Card {
                    KitMeter(main: meterPart("week", "Week", 62, look.rings.week),
                             inner: [meterPart("model", "Model", 40, look.rings.model), meterPart("five", "5 hours", 85, look.rings.short)])
                }
            }
            block("Level bar", "lightbulb") {
                Card {
                    KitLevelBar(name: "On", icon: "lightbulb.fill", level: 60, on: true, key: "ds-level-on", toggle: {}, set: { _ in }); KitRule()
                    KitLevelBar(name: "Off", icon: "lightbulb", level: 60, on: false, word: "Off", key: "ds-level-off", toggle: {}, set: { _ in })
                }
            }
            block("Gallery", "square.grid.2x2") {
                KitGallery().environment(\.lineSpace, line)
            }
        }
    }

    private func settingRow(_ name: String, subtitle: String? = nil, changed: Bool = false,
                            failure: KitFailure? = nil, disabled: Bool = false) -> some View {
        KitSettingRow(name: name, subtitle: subtitle, value: policy, failure: failure, control: {
            KitChoice(title: name, words: ["off", "nudge", "block"], value: $policy, width: PT.control).disabled(disabled)
        })
        .controlWidth(PT.control).changedDot(changed ? "Changed" : nil).tuned { $0.dimmedName(disabled) }
    }
}

// ── The page's tabs ─────────────────────────────────────────────────────────

/// The design system's own tabs: the parts first, then the tokens they are drawn with.
enum DesignTabs {
    static let key = "switchboard.settings.design.tab"
    static let all: [SubTabItem] = [
        SubTabItem(id: "primitives", title: "Primitives", icon: "square.on.circle"),
        SubTabItem(id: "composites", title: "Composites", icon: "square.stack.3d.up"),
        SubTabItem(id: "theme", title: "Theme", icon: "paintpalette"),
        SubTabItem(id: "type", title: "Type", icon: "textformat.size"),
        SubTabItem(id: "metrics", title: "Metrics", icon: "ruler"),
    ]
    /// Set by a snapshot, so a picture never changes the tab the owner left open.
    static var override: String?

    static func current(_ saved: String) -> String {
        let id = override ?? saved
        return all.contains { $0.id == id } ? id : all[0].id
    }

    /// The tab row, the same strip the panel and Settings use for their own sub-tabs.
    struct Strip: View {
        @AppStorage(DesignTabs.key, store: AppDefaults.store) private var saved = DesignTabs.all[0].id

        var body: some View {
            SubTabStrip(items: DesignTabs.all, selected: DesignTabs.current(saved)) { id in
                DesignTabs.override = nil
                saved = id
            }
        }
    }
}

import SwiftUI

// ── Look: the app's visual language in one value ────────────────────────────
// Switchboard's look is "Signal box": each space is a railway line with its own
// colour, its tabs are stations, and every state is a signal aspect (clear,
// caution, stop). Every colour a redesigned view draws comes from here, so a
// later look (Flight deck, Hardware, Exchange) is a second `Look`, not a rewrite.
//
// Each token is a pair, resolved by the appearance it is drawn in, so a view
// writes `Color(nsColor: look.aspect.clear)` and gets the right one in dark and
// light. Spec: .claude/output/20261211-sb-round/SPEC.md, section 2.

/// A colour that has a dark and a light value and picks one when drawn.
struct Tone {
    let dark: NSColor
    let light: NSColor
    init(_ dark: NSColor, _ light: NSColor) { self.dark = dark; self.light = light }
    init(_ dark: String, _ light: String) {
        self.dark = NSColor.fromHex(dark) ?? .gray
        self.light = NSColor.fromHex(light) ?? .gray
    }
    /// The value for the appearance the view is drawn in.
    var ns: NSColor {
        let (d, l) = (dark, light)
        return NSColor(name: nil) { a in a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l }
    }
    var color: Color { Color(nsColor: ns) }
}

private func white(_ a: CGFloat) -> NSColor { NSColor(white: 1, alpha: a) }
private func black(_ a: CGFloat) -> NSColor { NSColor(white: 0, alpha: a) }
private func ink(_ a: CGFloat) -> NSColor { (NSColor.fromHex("#281E0A") ?? .black).withAlphaComponent(a) }

struct Look {
    struct Aspects { let clear, caution, stop, idle, changed: Tone }
    /// Each space's line colour, keyed by space id.
    let lines: [String: Tone]
    let aspect: Aspects
    /// Amber words on a board in light, darker than the lamp so they read (4.5:1).
    let cautionText: Tone
    /// The faintest text, raised from the mock toward 4.5:1.
    let faint: Tone
    let cardFill, cardLine, cardHover, boardFill, rule, panelLine: Tone
    /// A static tint over the panel's material in light; none in dark.
    let panelTint: Tone
    let inkPlate, inkFlap, inkFlapText: Tone
    let keycapFill, keycapLine, keycapText: Tone
    let trackFill, trackRail, trackSleeper: Tone
    let radius: (panel: CGFloat, card: CGFloat, control: CGFloat, chip: CGFloat, keycap: CGFloat)

    /// The line colour for a space, or the accent if the space is unknown.
    func line(_ space: String) -> Tone { lines[space] ?? Tone(.controlAccentColor, .controlAccentColor) }

    static let signal = Look(
        lines: [
            "claude": Tone("#E870CF", "#B0309A"),
            "records": Tone("#A8B8CB", "#5B6C7F"),
            "desk": Tone("#D6A872", "#8B5A2B"),
            "mac": Tone("#6EA8FF", "#2461C9"),
            "around": Tone("#40CFC6", "#0D8D88"),
        ],
        aspect: Aspects(clear: Tone("#3FD890", "#1B8C52"), caution: Tone("#F6B73C", "#B87408"),
                        stop: Tone("#FF6258", "#C33A30"), idle: Tone("#6D7888", "#8B8270"),
                        changed: Tone("#BFE1FF", "#1F6FB5")),
        cautionText: Tone("#F6B73C", "#955E06"),
        faint: Tone("#747F8E", "#7A7263"),
        cardFill: Tone(white(0.05), white(0.55)),
        cardLine: Tone(white(0.09), ink(0.20)),
        cardHover: Tone(white(0.075), (NSColor.fromHex("#A06E1E") ?? .brown).withAlphaComponent(0.10)),
        boardFill: Tone(black(0.30), ink(0.06)),
        rule: Tone(white(0.10), ink(0.22)),
        panelLine: Tone(white(0.13), ink(0.24)),
        panelTint: Tone(.clear, (NSColor.fromHex("#F7F3E8") ?? .white).withAlphaComponent(0.30)),
        inkPlate: Tone("#1B2736", "#1D1A14"),
        inkFlap: Tone("#05080D", "#1D1A14"),
        inkFlapText: Tone("#F3F6FB", "#FDFAF1"),
        keycapFill: Tone(white(0.09), .white),
        keycapLine: Tone(white(0.18), ink(0.30)),
        keycapText: Tone("#DFE5EE", "#2B261C"),
        trackFill: Tone(white(0.07), ink(0.08)),
        trackRail: Tone(white(0.22), ink(0.40)),
        trackSleeper: Tone(black(0.22), white(0.35)),
        radius: (panel: 12, card: 8, control: 7, chip: 11, keycap: 4))
}

private struct LookKey: EnvironmentKey { static let defaultValue = Look.signal }
extension EnvironmentValues {
    var look: Look {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}

// ── Names: one word per thing, wherever it appears ──────────────────────────
// Ids never change (they key saved state, Settings, --json and the phone); only
// the words shown change, and they change here.

enum Names {
    /// Panel tab titles by tab id.
    static let tabs: [String: String] = [
        "approvals": "Approvals", "agents": "Agents", "usage": "Usage", "system": "Machine",
        "home": "Lights", "controls": "Controls", "remote": "Remote", "runtime": "Runtime",
        "plugins": "Claude MCP", "timers": "Timers", "notes": "Notes", "saved": "Saved",
        "rules": "Hooks", "queue": "Queue", "ledger": "Ledger", "library": "Library", "settings": "Settings",
    ]
    /// A shorter title where a row of stations runs out of room; the full title otherwise.
    static let shortTabs: [String: String] = ["plugins": "MCP"]
    /// Hover card page titles by page id.
    static let pages: [String: String] = [
        "sessions": "Sessions", "home": "Now", "limits": "Limits", "approvals": "Approvals",
        "bulbs": "Lights", "notes": "Notes", "timers": "Timers", "controls": "Controls", "models": "Local models",
    ]
    static func tab(_ id: String) -> String { tabs[id] ?? id.capitalized }
    static func shortTab(_ id: String) -> String { shortTabs[id] ?? tab(id) }
    static func page(_ id: String) -> String { pages[id] ?? id.capitalized }
}

// ── Two type roles the look adds ─────────────────────────────────────────────
extension PT {
    /// A section's plate: condensed capitals, a little tracking.
    static var plate: Font { .sb(12, weight: .semibold).width(.condensed) }
    /// A figure that should read at a glance: condensed, bold, digits that do not jitter.
    static func figure(_ size: CGFloat) -> Font { .sb(size, weight: .bold).width(.condensed).monospacedDigit() }
}

/// Checks the look's promises: every space has a line, lamps stand out, text clears its floor,
/// and every tab and card page has one name.
func probeLook() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let look = Look.signal
    // the surfaces a lamp or a word sits on: the dark panel, and the light panel, card and board
    let darkPanel = NSColor.fromHex("#0F141D")!, lightPanel = NSColor.fromHex("#F7F3E8")!
    let lightCard = NSColor.fromHex("#FDFAF1")!, lightBoard = NSColor.fromHex("#F0EAD9")!
    let spaces = Visibility.spaces.map(\.id)
    check("every space has a line colour", spaces.allSatisfy { look.lines[$0] != nil },
          spaces.filter { look.lines[$0] == nil }.joined(separator: ","))
    let aspects = [("clear", look.aspect.clear), ("caution", look.aspect.caution), ("stop", look.aspect.stop)]
    let weakLamps = aspects.filter { contrastRatio($0.1.dark, darkPanel) < 3 || contrastRatio($0.1.light, lightPanel) < 3 }
    check("every signal lamp stands out at 3:1 in dark and light", weakLamps.isEmpty, weakLamps.map(\.0).joined(separator: ","))
    let faintDark = contrastRatio(look.faint.dark, darkPanel), faintLight = contrastRatio(look.faint.light, lightCard)
    check("the faintest text clears 4.5:1 in dark and light", faintDark >= 4.5 && faintLight >= 4.5,
          String(format: "%.2f, %.2f", faintDark, faintLight))
    let amber = contrastRatio(look.cautionText.light, lightBoard)
    check("amber words on a light board clear 4.5:1", amber >= 4.5, String(format: "%.2f", amber))
    let tabIds = Visibility.spaces.flatMap(\.tabs) + ["approvals"]
    check("every tab has a name", tabIds.allSatisfy { Names.tabs[$0] != nil }, tabIds.filter { Names.tabs[$0] == nil }.joined(separator: ","))
    check("every card page has a name", QuickPage.allCases.allSatisfy { Names.pages[$0.rawValue] != nil })
    check("Lights is called Lights in the panel and on the card", Names.tab("home") == "Lights" && Names.page("bulbs") == "Lights")
    return lines
}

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
    /// A gauge ring's own colour, running from one tone to another along its track.
    struct Hue { let from, to: Tone }
    /// Which limit a gauge ring stands for, by colour, and the yellow every ring turns past its warning.
    struct Rings { let week, model, short: Hue; let warn: Tone }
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
    let rings: Rings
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
        rings: Rings(week: Hue(from: Tone("#2FBF7C", "#1B8C52"), to: Tone("#3FD890", "#2A9D61")),
                     model: Hue(from: Tone("#EE9A70", "#DF8A58"), to: Tone("#F5AC86", "#EA9C6C")),
                     short: Hue(from: Tone("#2CC9A4", "#129276"), to: Tone("#3C9DEA", "#1F74C0")),
                     warn: Tone("#FFD633", "#E5AE00")),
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
        "approvals": "Approvals", "agents": "Permissions", "house": "House rules", "localmodels": "Local models", "reference": "Reference", "system": "Machine",
        "usage": "Claude", "codex": "Codex", "pace": "Pace", "keepwarm": "Keep-warm", "appetite": "Appetite",
        "home": "Lights", "controls": "Controls", "remote": "Remote", "tailscale": "Tailscale", "runtime": "Services", "schedules": "Schedules",
        "plugins": "MCP", "timers": "Timers", "notes": "Notes", "saved": "Saved",
        "rules": "Hooks", "queue": "Queue", "ledger": "Ledger", "library": "Library", "settings": "Settings",
    ]
    /// A shorter title where a row of stations runs out of room; the full title otherwise.
    static let shortTabs: [String: String] = [:]
    /// Hover card page titles by page id.
    static let pages: [String: String] = [
        "sessions": "Sessions", "home": "Now", "limits": "Limits", "approvals": "Approvals",
        "bulbs": "Lights", "notes": "Notes", "timers": "Timers", "controls": "Controls", "models": "Local models",
    ]
    /// Policy labels that come from the registry in ~/.claude and are too long for a row with a
    /// choice beside it, keyed by policy key. Both "away" rows share the short form.
    static let policyLabels: [String: String] = [
        "away.finish": "Away: own work",
        "away.halt_wakes": "Away: after the checkpoint",
        "gh.wait_foreground": "No foreground review wait",
    ]
    /// Row notes read from the machine that wrap to a second line beside a switch, by their full text.
    static let rowNotes: [String: String] = [
        "up to 3 sessions, bypass mode": "3 sessions, bypass",
    ]
    /// The icon each option word of a choice wears, and the aspect its icon takes when chosen
    /// (nil follows the line colour). Off and block never share an icon.
    static let optionIcons: [String: (icon: String, tone: Aspect?)] = [
        "off": ("minus.circle", .idle), "nudge": ("bell", .caution), "warn": ("exclamationmark.triangle", .caution),
        "block": ("hand.raised.fill", .stop), "enforce": ("lock.fill", .stop), "allow": ("checkmark.circle", .clear),
        "ask": ("questionmark.circle", .caution), "prefer": ("star", .clear), "on": ("checkmark.circle", .clear),
        "smart": ("wand.and.stars", nil), "always": ("infinity", nil), "never": ("nosign", .idle),
        "lean": ("hare", nil), "balanced": ("scalemass", nil), "thorough": ("tortoise", nil),
        "haiku": ("leaf", nil), "sonnet": ("text.quote", nil), "opus": ("music.note", nil),
        "less": ("minus", nil), "usual": ("equal", nil), "more": ("plus", nil),
        "encourage": ("hand.thumbsup", .clear), "luna": ("moon", nil), "sol": ("sun.max", nil), "astra": ("sparkles", nil),
        "low": ("gauge.with.dots.needle.0percent", nil), "medium": ("gauge.with.dots.needle.33percent", nil),
        "high": ("gauge.with.dots.needle.67percent", nil), "xhigh": ("gauge.with.dots.needle.100percent", nil),
        "max": ("flame", nil), "small": ("rectangle.compress.vertical", nil), "large": ("rectangle.expand.vertical", nil),
        "finish": ("flag.checkered", nil), "hold": ("pause.circle", .caution), "stop": ("stop.circle", .stop),
        "through": ("arrow.right.circle", nil), "overnight": ("moon.stars", nil),
    ]
    /// A setting's terse line under its name: what it does, in 26 characters or fewer.
    static let policySubtitles: [String: String] = [
        "gates.prose_smell": "Holds AI-sounding replies", "gh.commit_no_ai_signature": "No AI sign-off in commits",
        "gh.commit_index": "Keeps your staged files", "gh.commit_add_list": "Flags 4+ path adds",
        "gh.push_actions_budget": "Actions under 20% budget", "gh.commit_package_tarball": "No .tgz in commits",
        "gh.tidy_destructive_git": "Force push, reset, clean", "gh.tidy_worktree_place": "New worktrees in _wt/",
        "gh.pr_local_review": "Review before opening PR", "gh.pr_title_tags": "Adds the repo's tags",
        "gh.gh_attribution": "Your line on GitHub posts", "gh.gh_prose": "Plain, short GitHub text",
        "gh.pr_screenshots": "UI changes show a picture", "gh.pr_body_shape": "No verdict lines, no wraps",
        "gh.use_gcc_gh": "Names the gcc-gh verb", "gh.wait_foreground": "No turn held on reviews",
        "gh.merge_verdict": "Merges need CLEAR status", "gh.merge_who": "Agents merge listed repos",
    ]
    /// The mark a policy row wears wherever it is drawn. The two Codex review lanes each have one
    /// icon, so a quick and a premium review read apart at a glance on every tab.
    static let policyIcons: [String: String] = [
        "review.quick_model": "hare.fill", "review.quick_effort": "hare.fill",
        "review.premium_model": "crown.fill", "review.premium_effort": "crown.fill",
        "github.comment": "text.bubble", "github.write": "arrow.triangle.pull", "slack.post": "number", "linear.write": "checklist",
        "artifact.publish": "globe", "git.commit": "checkmark.seal", "git.push": "arrow.up", "git.push_main": "arrow.up.to.line",
        "deploy.vercel": "triangle.fill", "deploy.cloudflare": "cloud.fill", "deploy.render": "server.rack",
        "files.env_read": "key.fill", "files.system_write": "externaldrive.badge.exclamationmark",
        "model.fable": "sparkles", "model.codex": "chevron.left.forwardslash.chevron.right", "model.heavy_local": "memorychip",
    ]
    /// What a running thing is called, by record id ("<device>/<launchd label, port:N, pm2:name or name>").
    /// One table, because the same server is "Session Hub", "Sessions" and "claude-instances-hub" in the
    /// places that list it; a thing missing here is named by csync's title, then the registry's, then the port ledger's.
    static let runs: [String: String] = [
        "mac/port:5106": "Decision Pages", "mac/port:5400": "Session Hub", "mac/port:5127": "Frontdesk",
        "mac/port:5123": "Docs", "mac/port:3999": "Services page", "mac/port:5000": "Home",
        "mac/port:5119": "lm net", "mac/port:5118": "claude-see", "mac/port:5126": "Phone terminal",
        "mac/port:5122": "csync SSH", "mac/port:8790": "csync",
        "mac/com.alcatraz.frontdesk": "Frontdesk",
        "mac/com.alcatraz.claude-ipc": "ipc Broker", "mac/com.alcatraz.gcc-claude-rc": "Claude Remote",
        "mac/com.alcatraz.gcc-cron": "Scheduler", "mac/com.alcatraz.lm-net": "lm net",
        "mac/com.alcatraz.zrecover": "zrecover", "mac/com.alcatraz.svc-reap": "svc-reap",
        "mac/com.alcatraz.gcc-claude-see": "gcc-claude-see", "mac/com.alcatraz.gcc-codex-rc": "gcc-codex-rc",
        "mac/com.alcatraz.local-models-ollama": "Ollama", "mac/com.alcatraz627.no-autolaunch": "no-autolaunch",
        "mac/com.csync.agent": "csync agent", "mac/sh.csync.relay": "relay", "mac/com.PM2": "PM2",
        "mac/dev.i-dream.daemon": "i-dream daemon", "mac/dev.i-dream.bar": "i-dream bar",
        "mac/io.github.alcatraz627.ntfsutil": "ntfsutil", "mac/io.github.alcatraz627.switchboard": "Switchboard",
        "mac/sh.brew.postgresql@17": "postgres", "mac/homebrew.mxcl.nginx": "nginx",
        "mac/com.lwouis.alt-tab-macos": "alt-tab", "mac/dev.claude-startup": "claude-startup",
    ]
    static func run(_ id: String) -> String? { runs[id] }
    static func policy(_ key: String, _ label: String) -> String { policyLabels[key] ?? label }
    static func rowNote(_ note: String) -> String { rowNotes[note] ?? note }
    static func tab(_ id: String) -> String { tabs[id] ?? id.capitalized }
    static func shortTab(_ id: String) -> String { shortTabs[id] ?? tab(id) }
    static func page(_ id: String) -> String { pages[id] ?? id.capitalized }
}

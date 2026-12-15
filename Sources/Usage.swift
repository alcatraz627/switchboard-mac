// Usage.swift
// The Switchboard's Usage tab: how much of each Claude and Codex usage window
// is spent, when each resets, and the thresholds that act on those numbers.
//
// Claude's windows come from what Claude Code hands the statusline
// (~/.claude/widgets/.rate-limits-raw.json, every window it sends, falling
// back to .limits.json). Codex's come from the cache the Codex usage gate
// keeps; the panel never starts Codex unless the owner asks it to.

import AppKit
import Foundation
import SwiftUI

struct UsageWindow: Identifiable, Equatable {
    let id: String
    let label: String
    let pct: Int
    let resetsAt: Date?
}

struct CodexResetCredit: Equatable {
    let title: String
    let expiresAt: Date?
}

final class UsageStore: ObservableObject {
    @Published private(set) var claude: [UsageWindow] = []
    @Published private(set) var claudeAsOf: Date?
    @Published private(set) var codex: [UsageWindow] = []
    @Published private(set) var codexAsOf: Date?
    @Published private(set) var codexPlan: String?
    @Published private(set) var codexResets: [CodexResetCredit] = []

    /// Where a Claude bar turns amber and red.
    @Published var warnPct: Int = AppDefaults.store.integer(forKey: "rateLimitWarningThreshold") {
        didSet { saveZone("rateLimitWarningThreshold", warnPct) }
    }
    @Published var dangerPct: Int = AppDefaults.store.integer(forKey: "rateLimitDangerThreshold") {
        didSet { saveZone("rateLimitDangerThreshold", dangerPct) }
    }

    /// Where a Codex bar turns amber. Its red line is the policy's Codex seat
    /// stand-down, so only the warning needs a setting of its own.
    @Published var codexWarnPct: Int = AppDefaults.store.integer(forKey: "codexWarningThreshold") {
        didSet { saveZone("codexWarningThreshold", codexWarnPct) }
    }

    init() {
        AppDefaults.store.register(defaults: ["rateLimitWarningThreshold": 70, "rateLimitDangerThreshold": 90,
                                                  "codexWarningThreshold": 60])
        warnPct = AppDefaults.store.integer(forKey: "rateLimitWarningThreshold")
        dangerPct = AppDefaults.store.integer(forKey: "rateLimitDangerThreshold")
        codexWarnPct = AppDefaults.store.integer(forKey: "codexWarningThreshold")
    }

    /// SWITCHBOARD_WIDGETS_DIR points the reader at a scratch folder, so a picture can show a
    /// window the real statusline has not sent (a 5h bar) without touching the real files.
    static var widgetsDir = ProcessInfo.processInfo.environment["SWITCHBOARD_WIDGETS_DIR"]
        ?? NSString(string: "~/.claude/widgets").expandingTildeInPath
    static var codexGate = NSString(string: "~/.claude/adapters/codex/bin/codex-usage-gate.py").expandingTildeInPath
    private let queue = DispatchQueue(label: "usage.store", qos: .userInitiated)

    private func saveZone(_ key: String, _ v: Int) {
        guard AppDefaults.store.integer(forKey: key) != v else { return }
        AppDefaults.store.set(v, forKey: key)
    }

    /// Both are file reads and cheap. Opening the panel never starts Codex:
    /// its numbers come from the cache the usage gate keeps, and only the
    /// owner's "Ask Codex now" asks Codex itself.
    func reload() {
        loadClaude()
        loadCodexCache()
    }

    @Published private(set) var codexBusySince: Date?
    /// Why the last "Ask Codex now" did not produce a new reading.
    @Published private(set) var codexRefreshError: String?

    static var codexCache = NSString(string: "~/.claude/adapters/codex/state/limits.json").expandingTildeInPath
    static var codexMute = NSString(string: "~/.claude/.no-codex-usage-gate").expandingTildeInPath

    /// Set when a usage file exists but cannot be parsed, so it does not read as "no reading yet".
    private var claudeUnreadable = false
    private var codexUnreadable = false

    var claudeState: ReadingState {
        if let d = claudeAsOf, !claude.isEmpty { return .fresh(d) }
        if claudeUnreadable { return .failed("The Claude usage file exists but could not be read (it is not valid JSON).") }
        return .unavailable("No usage reading yet. It arrives with the next statusline render.")
    }

    var codexState: ReadingState {
        if let d = codexAsOf, !codex.isEmpty {
            if let e = codexRefreshError { return .stale(d, e) }
            return .fresh(d)
        }
        if let e = codexRefreshError { return .failed(e) }
        if codexUnreadable { return .failed("The Codex usage cache exists but could not be read (it is not valid JSON).") }
        if !FileManager.default.fileExists(atPath: Self.codexGate) {
            return .unavailable("Codex usage needs the Codex adapter in ~/.claude.")
        }
        if FileManager.default.fileExists(atPath: Self.codexMute) {
            return .unavailable("No reading yet. The Codex usage gate is muted, so nothing asks Codex.")
        }
        return .unavailable("No reading yet. One arrives when a Codex seat runs, or ask Codex now.")
    }

    // ── Claude ──

    func loadClaude() {
        let raw = Self.widgetsDir + "/.rate-limits-raw.json"
        let legacy = Self.widgetsDir + "/.limits.json"
        var windows: [UsageWindow] = []
        var asOf: Date?
        if let d = FileManager.default.contents(atPath: raw),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], !o.isEmpty {
            asOf = modified(raw)
            for (key, v) in o {
                guard let w = v as? [String: Any],
                      let pct = (w["used_percentage"] as? NSNumber)?.doubleValue else { continue }
                windows.append(UsageWindow(id: key, label: Self.claudeLabel(key), pct: Int(pct.rounded()),
                                           resetsAt: Self.epoch(w["resets_at"])))
            }
        } else if let d = FileManager.default.contents(atPath: legacy),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            asOf = modified(legacy)
            if let p = (o["5h"] as? [String: Any])?["pct"] as? NSNumber {
                windows.append(UsageWindow(id: "five_hour", label: "5 hours", pct: p.intValue, resetsAt: Self.epoch(o["resets_at"])))
            }
            if let p = (o["week"] as? [String: Any])?["pct"] as? NSNumber {
                windows.append(UsageWindow(id: "seven_day", label: "Week", pct: p.intValue, resetsAt: Self.epoch(o["resets_at_weekly"])))
            }
        }
        // set only when different: a published value set to what it already holds redraws the tab anyway
        let sorted = windows.sorted { Self.order($0.id) < Self.order($1.id) }
        if claude != sorted { claude = sorted }
        if claudeAsOf != asOf { claudeAsOf = asOf }
        let fm = FileManager.default
        claudeUnreadable = windows.isEmpty && (fm.fileExists(atPath: raw) || fm.fileExists(atPath: legacy))
            && [raw, legacy].allSatisfy { p in
                guard let d = fm.contents(atPath: p) else { return true }
                return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) == nil
            }
    }

    /// five_hour, seven_day, then any per-model window, by name.
    static func order(_ id: String) -> String {
        id == "five_hour" ? "0" : id == "seven_day" ? "1" : "2" + id
    }

    static func claudeLabel(_ key: String) -> String {
        switch key {
        case "five_hour": return "5 hours"
        case "seven_day": return "Week"
        default:
            // seven_day_opus → "Week · Opus": a per-model window, named by model.
            let model = key.replacingOccurrences(of: "seven_day_", with: "")
                .replacingOccurrences(of: "five_hour_", with: "")
                .replacingOccurrences(of: "_", with: " ").capitalized
            return (key.hasPrefix("five_hour") ? "5 hours · " : "Week · ") + model
        }
    }

    // ── Codex ──

    /// The usage gate's last good reading, as it left it on disk.
    func loadCodexCache() {
        guard let d = FileManager.default.contents(atPath: Self.codexCache) else { codexUnreadable = false; return }
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { codexUnreadable = true; return }
        codexUnreadable = false
        applyCodex(o, asOf: modified(Self.codexCache) ?? Date())
    }

    /// For --demo-states snapshots only.
    func demoRefreshFailure(_ why: String) { codexRefreshError = why }

    /// The one path that asks Codex itself (it starts a short-lived
    /// `codex app-server`), so it runs only when the owner clicks for it.
    func askCodexNow() {
        guard codexBusySince == nil else { return }
        if FileManager.default.fileExists(atPath: Self.codexMute) {
            codexRefreshError = "the Codex usage gate is muted (~/.claude/.no-codex-usage-gate)"
            return
        }
        codexBusySince = Date()
        codexRefreshError = nil
        queue.async { [weak self] in
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
            // Capped: a Codex that never answers used to leave the spinner running until restart.
            let r = Services.run("/usr/bin/env", ["python3", Self.codexGate, "--fresh"], timeout: 60, environment: env)
            let verdict = r.timedOut || !r.launched ? "UNKNOWN: " + (r.failure ?? "Codex did not answer") : r.out
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.codexBusySince = nil
                // The gate prints "PASS<TAB>UNKNOWN: <why>" when it could not read.
                if let u = verdict.range(of: "UNKNOWN: ") {
                    let why = verdict[u.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                    self.codexRefreshError = why.isEmpty ? "Codex did not answer" : String(why.prefix(140))
                    dwarn("codex usage refresh failed: \(why)")
                } else if let crash = r.failure, !(r.out.hasPrefix("PASS") || r.out.hasPrefix("GATED")) {
                    // A crash prints no verdict; the cached numbers would look freshly read.
                    self.codexRefreshError = String(crash.prefix(140))
                    dwarn("codex usage refresh failed: \(crash)")
                } else {
                    self.loadCodexCache()
                }
            }
        }
    }

    func applyCodex(_ o: [String: Any], asOf: Date = Date()) {
        if codexAsOf != asOf { codexAsOf = asOf }
        var windows: [UsageWindow] = []
        let byId = o["rateLimitsByLimitId"] as? [String: [String: Any]]
            ?? ["codex": (o["rateLimits"] as? [String: Any]) ?? [:]]
        for (id, lim) in byId {
            let name = id == "codex" ? "Codex" : ((lim["limitName"] as? String) ?? id)
            for slot in ["primary", "secondary"] {
                guard let w = lim[slot] as? [String: Any],
                      let pct = (w["usedPercent"] as? NSNumber)?.intValue else { continue }
                let mins = (w["windowDurationMins"] as? NSNumber)?.intValue ?? 0
                let span = mins == 10080 ? "Week" : mins == 300 ? "5 hours" : mins >= 60 ? "\(mins / 60)h" : "\(mins)m"
                windows.append(UsageWindow(id: "\(id).\(slot)", label: id == "codex" ? span : "\(span) · \(name)",
                                           pct: pct, resetsAt: Self.epoch(w["resetsAt"])))
            }
        }
        let sorted = windows.sorted { ($0.id.hasPrefix("codex") ? "0" : "1") + $0.id < ($1.id.hasPrefix("codex") ? "0" : "1") + $1.id }
        if codex != sorted { codex = sorted }
        let plan = (o["rateLimits"] as? [String: Any])?["planType"] as? String
        if codexPlan != plan { codexPlan = plan }
        let credits = ((o["rateLimitResetCredits"] as? [String: Any])?["credits"] as? [[String: Any]]) ?? []
        let resets = credits.filter { ($0["status"] as? String) == "available" }.map {
            CodexResetCredit(title: ($0["title"] as? String) ?? "Reset", expiresAt: Self.epoch($0["expiresAt"]))
        }
        if codexResets != resets { codexResets = resets }
    }

    // ── Helpers ──

    static func epoch(_ v: Any?) -> Date? {
        if let n = v as? NSNumber, n.doubleValue > 0 { return Date(timeIntervalSince1970: n.doubleValue) }
        if let s = v as? String, let d = Double(s), d > 0, d < 9_000_000_000 { return Date(timeIntervalSince1970: d) }
        return nil
    }

    private func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
    }

}

// ── The tab ─────────────────────────────────────────────────────────────────

extension Names {
    /// What each Usage row is called. The policy registry's labels describe the machinery
    /// ("Background stand-down"); beside a bar the reader wants the threshold's own name.
    static let usageRows: [String: String] = [
        "ops.usage_watch_7d": "Weekly window", "ops.usage_watch_5h": "5h window",
        "ops.usage_gate_pct": "Stand down at",
        "ops.usage5h_amber_pct": "Warn at", "ops.usage5h_red_pct": "Danger at", "ops.usage5h_brake_pct": "Stand down at",
        "model.fable": "Fable seats", "ops.fable_warn_pct": "Warn at", "ops.fable_strong_pct": "Strong warn at",
        "model.codex": "Codex seats", "ops.codex_gate_pct": "Stand down at",
        "review.quick_model": "Quick review", "review.quick_effort": "Astra effort",
        "review.premium_model": "Premium review", "review.premium_effort": "Effort",
        "ops.astra_warn_pct": "Astra warn at", "ops.astra_strong_pct": "Astra strong warn at",
        "ops.weekpace": "Weekly pace", "ops.weekpace_aim_pct": "Done by", "ops.weekpace_ramp_pct": "Slow down over",
        "ops.weekpace_daily_pct": "Rise per day", "ops.weekpace_from_hour": "Overnight from", "ops.weekpace_to_hour": "Overnight to",
        "ops.weekpace_day_aim_pct": "Done by, daytime",
        "keepwarm.friction_m": "Cold start costs", "keepwarm.due_min": "Ping every", "keepwarm.max_pings": "Most pings",
        "keepwarm.compact_margin_pct": "Checkpoint when within", "keepwarm.band_from_hour": "Hours from",
        "keepwarm.band_to_hour": "Hours to", "keepwarm.band_weight_pct": "Chance in those hours",
    ]
}

struct UsageTabView: View {
    @ObservedObject var usage: UsageStore
    @ObservedObject var policy: PolicyStore
    @Environment(\.look) private var look
    private var now: Date { policy.now }

    // Usage is where limits get decided, while the bars are in view (owner, 2026-12-11).
    // Each model family is one card: its bars, then its switch, then the thresholds that
    // switch governs, which fold away while it is off. Claude's weekly thresholds are the
    // bar's own posts and stay put.
    var body: some View {
        VStack(alignment: .leading, spacing: SBStyle.gap) {
            if !policy.hiddenSections.contains("usage::Claude") {
                section("Claude", link: ("Usage page", "https://claude.ai/settings/usage"), state: usage.claudeState,
                        asOf: usage.claudeAsOf, refresh: { usage.loadClaude() }, refreshLabel: "Read the numbers again",
                        lamp: lamp(usage.claude)) {
                    claudeCard
                }
            }
            if pol("keepwarm.friction_m") != nil {
                // How idle sessions are held: the day's picture, then the numbers behind it.
                KitFoldSection(title: "Keep-warm", icon: "flame") {
                    KitCard {
                        VStack(spacing: 0) {
                            KeepwarmBlock(knobs: keepwarmKnobs, now: now)
                            policyRow("keepwarm.friction_m", indent: true)
                            policyRow("keepwarm.due_min", indent: true)
                            policyRow("keepwarm.max_pings", indent: true)
                            policyRow("keepwarm.compact_margin_pct", indent: true)
                            // a stretch of the day treated differently: its hours, then how
                            policyRow("keepwarm.band_from_hour", indent: true)
                            policyRow("keepwarm.band_to_hour", indent: true)
                            policyRow("keepwarm.band_weight_pct", mark: .lamp(.caution), indent: true)
                        }
                    }
                }
            }
            if pol("model.fable") != nil {
                KitFoldSection(title: "Heavy models", icon: "cpu") {
                    KitCard {
                        VStack(spacing: 0) {
                            policyRow("model.fable", divider: false)
                            KitFold(isOn("model.fable")) {
                                policyRow("ops.fable_warn_pct", mark: .lamp(.caution), indent: true)
                                policyRow("ops.fable_strong_pct", mark: .lamp(.caution, hold: true), indent: true)
                            }
                        }
                        .foldMotion([isOn("model.fable")])
                    }
                }
            }
            if !policy.hiddenSections.contains("usage::Codex") {
                section("Codex", link: ("Usage page", "https://chatgpt.com/settings/usage?tab=overview"),
                        state: usage.codexState, asOf: usage.codexAsOf, busySince: usage.codexBusySince,
                        refresh: { usage.askCodexNow() }, refreshLabel: "Ask Codex now: starts Codex briefly to read fresh numbers",
                        lamp: lamp(usage.codex)) {
                    codexCard
                }
            }
            let rest = policy.items.filter { PolicyItem.isUsageLimit($0) && !Self.placed.contains($0.key) }
            if !rest.isEmpty {
                KitFoldSection(title: "Other limits", icon: "slider.horizontal.3", count: rest.count) {
                    KitCard {
                        VStack(spacing: 0) {
                            ForEach(Array(rest.enumerated()), id: \.element.id) { i, item in
                                policyRow(item.key, divider: i > 0)
                            }
                        }
                    }
                }
            }
        }
        .padding(SBStyle.gap)
    }

    // ── Claude ──

    /// The week first, then the weekly switch with the thresholds that are its bar's posts, then the
    /// 5h window with its own switch and rows, which fold away while that watch is off.
    private var claudeCard: some View {
        let fiveHour = usage.claude.filter { $0.id == "five_hour" }
        let others = usage.claude.filter { $0.id != "five_hour" }
        return VStack(spacing: 0) {
            ForEach(Array(others.enumerated()), id: \.element.id) { i, w in
                if i > 0 { KitRule() }
                windowBlock(w, size: w.id == "seven_day" ? .regular : .small)
            }
            policyRow("ops.usage_watch_7d", divider: !others.isEmpty)
            KitFold(isOn("ops.usage_watch_7d")) {
                KitRule()
                ZoneSlider(id: "claude-warn", label: "Warn at", value: $usage.warnPct, aspect: .caution)
                KitRule()
                ZoneSlider(id: "claude-danger", label: "Danger at", value: $usage.dangerPct, aspect: .stop)
                policyRow("ops.usage_gate_pct", mark: .lamp(.stop, hold: true), indent: true)
            }
            // The pace band: pressure on the weekly meter, drawn over a day so a value can be judged first.
            policyRow("ops.weekpace")
            KitFold(isOn("ops.weekpace")) {
                // only built while on: a folded block must not fetch a picture nobody sees
                if isOn("ops.weekpace") { PaceBlock(live: paceSettings, policy: policy, now: now) }
                // the usual values: the number, how early slowing starts, how it grows through the week
                policyRow("ops.weekpace_aim_pct", mark: .lamp(.caution), indent: true)
                policyRow("ops.weekpace_ramp_pct", mark: .lamp(.caution, hold: true), indent: true)
                policyRow("ops.weekpace_daily_pct", indent: true)
                // when it applies
                KitFold(pol("ops.weekpace")?.value == .text("overnight")) {
                    policyRow("ops.weekpace_from_hour", indent: true)
                    policyRow("ops.weekpace_to_hour", indent: true)
                    policyRow("ops.weekpace_day_aim_pct", mark: .lamp(.caution), indent: true)
                }
            }
            ForEach(fiveHour) { w in
                KitRule()
                windowBlock(w, size: .small)
            }
            policyRow("ops.usage_watch_5h")
            KitFold(isOn("ops.usage_watch_5h")) {
                policyRow("ops.usage5h_amber_pct", mark: .lamp(.caution), indent: true)
                policyRow("ops.usage5h_red_pct", mark: .lamp(.stop), indent: true)
                policyRow("ops.usage5h_brake_pct", mark: .lamp(.stop, hold: true), indent: true)
            }
        }
        .foldMotion([isOn("ops.usage_watch_7d"), isOn("ops.usage_watch_5h"), isOn("ops.weekpace"),
                     pol("ops.weekpace")?.value == .text("overnight")])
    }

    /// Keep-warm's settings as they stand, for its preview to draw.
    private var keepwarmKnobs: [String: Double] {
        var out: [String: Double] = [:]
        for item in policy.items where item.key.hasPrefix("keepwarm.") {
            if case .number(let d) = item.value { out[item.key] = d }
        }
        return out
    }

    /// The pace settings as they stand, for the preview to draw.
    private var paceSettings: PaceSettings {
        var mode = "off"
        if case .text(let m)? = pol("ops.weekpace")?.value { mode = m }
        return PaceSettings(mode: mode, aim: Double(policyNumber("ops.weekpace_aim_pct") ?? 70),
                            ramp: Double(policyNumber("ops.weekpace_ramp_pct") ?? 5),
                            daily: Double(policyNumber("ops.weekpace_daily_pct") ?? 0),
                            from: policyNumber("ops.weekpace_from_hour") ?? 22,
                            to: policyNumber("ops.weekpace_to_hour") ?? 8,
                            dayAim: Double(policyNumber("ops.weekpace_day_aim_pct") ?? 0))
    }

    // ── Codex ──

    private var codexCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(usage.codex.enumerated()), id: \.element.id) { i, w in
                if i > 0 { KitRule() }
                windowBlock(w, size: .small, credits: true)
            }
            policyRow("model.codex", divider: !usage.codex.isEmpty)
            KitFold(isOn("model.codex")) {
                KitRule()
                ZoneSlider(id: "codex-warn", label: "Warn at", value: $usage.codexWarnPct, aspect: .caution)
                policyRow("ops.codex_gate_pct", mark: .lamp(.stop, hold: true), indent: true)
                // The two review lanes: which model each runs, and how hard it thinks.
                policyRow("review.quick_model", mark: Names.policyMark("review.quick_model"))
                KitFold(quickIsAstra) {
                    policyRow("review.quick_effort", mark: Names.policyMark("review.quick_effort"), indent: true)
                }
                policyRow("review.premium_model", mark: Names.policyMark("review.premium_model"))
                policyRow("review.premium_effort", mark: Names.policyMark("review.premium_effort"), indent: true)
                // Astra's own lines on Codex's week, shown while either lane runs astra.
                KitFold(astraInUse) {
                    policyRow("ops.astra_warn_pct", mark: .lamp(.caution), indent: true)
                    policyRow("ops.astra_strong_pct", mark: .lamp(.caution, hold: true), indent: true)
                }
            }
        }
        .foldMotion([isOn("model.codex"), quickIsAstra, astraInUse])
    }

    private var quickIsAstra: Bool { pol("review.quick_model")?.value == .text("astra") }
    private var astraInUse: Bool { quickIsAstra || pol("review.premium_model")?.value == .text("astra") }

    // ── Bars ──

    /// One window's block: its bar, with the posts that belong to that window and the colour its own
    /// warn and danger lines give it.
    private func windowBlock(_ w: UsageWindow, size: KitBarSize, credits: Bool = false) -> some View {
        let t = thresholds(for: w)
        let aspect: Aspect = w.pct >= t.danger ? .stop : w.pct >= t.warn ? .caution : .clear
        return UsageWindowBlock(window: w, now: now, aspect: aspect, posts: t.posts, size: size,
                                resets: credits && (w.id.contains("seven") || w.label == "Week") ? usage.codexResets : [])
    }

    /// Where a window turns amber and red, and the posts that stand on its bar. Each window uses its own
    /// numbers: the 5h bar answers to the 5h sliders, never to the weekly ones.
    func thresholds(for w: UsageWindow) -> (warn: Int, danger: Int, posts: [KitPost]) {
        if w.id.hasPrefix("codex") || w.id.contains(".") {
            let warn = usage.codexWarnPct
            let gate = codexGate
            var posts = [KitPost(pct: warn, aspect: .caution, name: "Warn")]
            if w.id.hasPrefix("codex") { posts.append(KitPost(pct: gate, aspect: .stop, hold: true, name: "Seat stand-down")) }
            // posts stand only while their rows are shown; the bar keeps its colour either way
            return (warn, gate, isOn("model.codex") ? posts : [])
        }
        if w.id == "five_hour" {
            let warn = policyNumber("ops.usage5h_amber_pct") ?? 80
            let danger = policyNumber("ops.usage5h_red_pct") ?? 90
            let brake = policyNumber("ops.usage5h_brake_pct") ?? 96
            let posts = [KitPost(pct: warn, aspect: .caution, name: "Warn"),
                         KitPost(pct: danger, aspect: .stop, name: "Danger"),
                         KitPost(pct: brake, aspect: .stop, hold: true, name: "Stand down")]
            return (warn, danger, isOn("ops.usage_watch_5h") ? posts : [])
        }
        let warn = usage.warnPct, danger = usage.dangerPct
        var posts = [KitPost(pct: warn, aspect: .caution, name: "Warn"), KitPost(pct: danger, aspect: .stop, name: "Danger")]
        if w.id == "seven_day" { posts.append(KitPost(pct: standDown, aspect: .stop, hold: true, name: "Stand down")) }
        return (warn, danger, isOn("ops.usage_watch_7d") ? posts : [])
    }

    // ── Policy rows ──

    private func pol(_ key: String) -> PolicyItem? { policy.items.first { $0.key == key } }

    /// Whether a switch is on: a toggle at its on value, a choice at anything but block.
    private func isOn(_ key: String) -> Bool {
        guard let item = pol(key) else { return false }
        if case .toggle(let on, _) = item.kind { return item.value == .text(on) }
        return item.value != .text("off") && item.value != .text("block")
    }

    /// Keys this tab places inside a family card; any other usage limit falls to the last card.
    private static let placed: Set<String> = [
        "ops.usage_gate_pct", "ops.usage_watch_7d", "ops.usage_watch_5h", "ops.usage5h_amber_pct",
        "ops.usage5h_red_pct", "ops.usage5h_brake_pct", "model.fable", "ops.fable_warn_pct",
        "ops.fable_strong_pct", "model.codex", "ops.codex_gate_pct", "review.quick_model", "review.quick_effort",
        "review.premium_model", "review.premium_effort", "ops.astra_warn_pct", "ops.astra_strong_pct",
        "ops.weekpace", "ops.weekpace_aim_pct", "ops.weekpace_ramp_pct", "ops.weekpace_daily_pct",
        "ops.weekpace_from_hour", "ops.weekpace_to_hour", "ops.weekpace_day_aim_pct",
        "keepwarm.friction_m", "keepwarm.due_min", "keepwarm.max_pings", "keepwarm.compact_margin_pct",
        "keepwarm.band_from_hour", "keepwarm.band_to_hour", "keepwarm.band_weight_pct"]

    /// One policy row as the Agents tab draws it, under a rule, wearing this tab's name for it and
    /// the lamp and indent of the group it hangs from.
    @ViewBuilder private func policyRow(_ key: String, mark: KitMark = .none, indent: Bool = false,
                                        divider: Bool = true) -> some View {
        if let item = pol(key) {
            VStack(spacing: 0) {
                if divider { KitRule() }
                PolicyRowView(item: renamed(item), store: policy).kitRowDecor(mark: mark, indent: indent)
            }
        }
    }

    private func renamed(_ i: PolicyItem) -> PolicyItem {
        guard let label = Names.usageRows[i.key] else { return i }
        return PolicyItem(key: i.key, label: label, group: i.group, help: i.help, kind: i.kind, value: i.value,
                          defaultValue: i.defaultValue, source: i.source, globalValue: i.globalValue,
                          projectValue: i.projectValue, projectScoped: i.projectScoped, snooze: i.snooze)
    }

    private var standDown: Int { policyNumber("ops.usage_gate_pct") ?? 90 }
    private var codexGate: Int { policyNumber("ops.codex_gate_pct") ?? 75 }

    private func policyNumber(_ key: String) -> Int? {
        if case .number(let d)? = policy.items.first(where: { $0.key == key })?.value { return Int(d) }
        return nil
    }

    // ── A reading's section ──

    /// A reading's section: the plate with its age, refresh and link, its status line when there
    /// is trouble or nothing to show, then the card.
    private func section<C: View>(_ title: String, link: (String, String), state: ReadingState,
                                  asOf: Date? = nil, busySince: Date? = nil, refresh: (() -> Void)? = nil,
                                  refreshLabel: String = "Refresh", lamp: Aspect? = nil,
                                  @ViewBuilder _ content: @escaping () -> C) -> some View {
        KitFoldSection(title: title, lamp: lamp, trailing: {
            HStack(spacing: sc(6)) {
                // how old the reading is, on the plate's own line, just left of refresh
                if let d = asOf {
                    HStack(spacing: 3) {
                        Image(systemName: "stopwatch").font(.sbIcon(9))
                        Text(age(d)).monospacedDigit()
                    }
                    .font(SBStyle.caption)
                    .foregroundStyle(Date().timeIntervalSince(d) > 3600 ? look.word(.caution).color : Color.secondary)
                    .help("Read " + d.formatted(date: .abbreviated, time: .shortened))
                    .padding(.trailing, 4)
                }
                if let r = refresh {
                    if let since = busySince { PendingMark(since: since) }
                    else {
                        Button(action: r) { Image(systemName: "arrow.clockwise").font(.sbIcon(11)) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help(refreshLabel)
                            .keyRow("usage-refresh-" + title, RowKeyActions(primary: r))
                    }
                }
                Link(destination: URL(string: link.1)!) { Image(systemName: "arrow.up.right").font(.sbIcon(11)) }
                    .foregroundStyle(.secondary)
                    .help(link.0 + ": " + link.1)
                    .keyRow("usage-link-" + title, RowKeyActions(primary: { NSWorkspace.shared.open(URL(string: link.1)!) }))
            }
        }, content: {
            // a fresh reading's age already sits on the plate; only trouble gets its own line
            if case .fresh = state {} else { ReadingStatus(state: state, staleAfter: 3600).padding(.horizontal, 4) }
            KitCard { content() }
        })
    }

    /// The worst a window's bar says: stop past its danger line, caution past its warn line.
    private func lamp(_ windows: [UsageWindow]) -> Aspect? {
        var out: Aspect?
        for w in windows {
            let t = thresholds(for: w)
            if w.pct >= t.danger { return .stop }
            if w.pct >= t.warn { out = .caution }
        }
        return out
    }
}

/// One window: its label, a small badge for when it resets, the figure, and the bar.
struct UsageWindowBlock: View {
    let window: UsageWindow
    let now: Date
    let aspect: Aspect
    let posts: [KitPost]
    var size: KitBarSize = .regular
    /// Free full resets the provider reports for this window; nothing shows when there are none.
    var resets: [CodexResetCredit] = []
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(window.label).font(SBStyle.label)
                if let r = window.resetsAt, r > now {
                    badge(text: "resets in \(countdownText(to: r, now: now))", tint: nil)
                        .help("Resets " + r.formatted(date: .abbreviated, time: .shortened))
                }
                if !resets.isEmpty { creditBadge }
                Spacer(minLength: 4)
                KitFigure(pct: window.pct, size: size == .regular ? 22 : 16)
            }
            KitWeekBar(pct: window.pct, aspect: aspect, posts: posts, size: size)
        }
        .padding(.horizontal, sc(12)).padding(.top, sc(8)).padding(.bottom, 1)
    }

    private func badge(text: String, icon: String? = nil, tint: Color?) -> some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.sbIcon(9)) }
            Text(text)
        }
        .font(SBStyle.caption)
        .foregroundStyle(tint ?? Color.secondary)
        .padding(.horizontal, 6).padding(.vertical, 1)
        .background(Capsule().fill(tint.map { $0.opacity(0.14) } ?? look.trackFill.color))
    }

    private var creditBadge: some View {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        let first = resets.compactMap { $0.expiresAt }.min()
        return badge(text: "\(resets.count) reset\(resets.count == 1 ? "" : "s")",
                     icon: "arrow.counterclockwise.circle.fill", tint: look.aspect.changed.color)
            .help("\(resets.count) free full reset\(resets.count == 1 ? "" : "s") available"
                  + (first.map { ", first expires " + f.string(from: $0) } ?? ""))
    }
}

/// A 50 to 100 percent slider for one of the usage thresholds the bars carry as posts.
/// These are Switchboard's own settings and have no default, undo or timed change, so the
/// "Default is" line that policy rows can carry does not apply to them.
struct ZoneSlider: View {
    /// What the slider sets, unique on the page: two sliders may share a label but never an id.
    let id: String
    let label: String
    @Binding var value: Int
    let aspect: Aspect
    var hold = false
    @State private var draft: Double = 0
    @State private var dragging = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    var body: some View {
        // ←/→ move the threshold 5 points, the same step the wheel takes
        KitRow(key: "usage-" + id, keys: RowKeyActions(step: { by in value = min(100, max(50, value + by * 5)) }),
               mark: .lamp(aspect, hold: hold), name: label,
               state: KitState("\(dragging ? Int(draft) : value)%"), indent: true,
               control: {
                   Slider(value: Binding(get: { dragging ? draft : Double(value) },
                                         set: { draft = ($0 / 5).rounded() * 5 }),
                          in: 50...100,
                          onEditingChanged: { editing in
                              if editing { draft = Double(value); dragging = true }
                              else { dragging = false; value = Int(draft) }
                          })
                       .sbControlSize(.mini)
                       .tint(look.line(lineSpace).color)
                       // up raises the threshold, 5 points a notch, as every slider in the app turns
                       .scrollSteps("usage-threshold-" + id, inContent: true, stepper: .slider()) { by in
                           value = min(100, max(50, value - by * 5))
                       }
               })
    }
}

func relative(_ d: Date, now: Date) -> String { countdownText(to: now, now: d) + " ago" }

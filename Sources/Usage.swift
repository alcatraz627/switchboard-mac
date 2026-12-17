// Usage.swift
// The Switchboard's Usage tab: how much of each Claude and Codex usage window
// is spent, when each resets, and the thresholds that act on those numbers.
//
// Claude's windows come from what Claude Code hands the statusline
// (~/.claude/widgets/.rate-limits-raw.json, every window it sends, falling
// back to .limits.json). Codex's come from the cache the Codex usage gate
// keeps; the panel never starts Codex unless the owner asks it to. A single
// model's own week (Fable's) comes from the shared facts (Facts.swift).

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
    /// Weeks that belong to one model alone, for the thin ring inside the gauge.
    @Published private(set) var claudeModels: [UsageWindow] = []
    @Published private(set) var codexModels: [UsageWindow] = []
    /// When the week runs out on the owner's own slowest and quickest days.
    @Published private(set) var claudeOutlook: Fact?
    /// Output tokens per model on this Mac this week, and the dollars spent per point of the meter.
    @Published private(set) var claudeTokens: Fact?
    @Published private(set) var claudePoint: Fact?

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

    /// What the shared reader keeps beside the limits: a model's own week, tokens per model, and the outlook.
    private func loadFacts() {
        func weeks(_ provider: String) -> [UsageWindow] {
            Facts.under("\(provider).week").compactMap { f in
                guard let pct = f.pct else { return nil }
                let name = f.name.dropFirst("\(provider).week.".count).replacingOccurrences(of: "-", with: " ").capitalized
                return UsageWindow(id: f.name, label: name, pct: pct, resetsAt: f.resetsAt)
            }.sorted { $0.pct > $1.pct }
        }
        let c = weeks("claude"), x = weeks("codex")
        if claudeModels != c { claudeModels = c }
        if codexModels != x { codexModels = x }
        let o = Facts.read("claude.outlook"), t = Facts.read("claude.tokens"), p = Facts.read("claude.point")
        if claudeOutlook != o { claudeOutlook = o }
        if claudeTokens != t { claudeTokens = t }
        if claudePoint != p { claudePoint = p }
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
        defer { loadFacts() }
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
        defer { loadFacts() }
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
        "ops.usage_watch_7d": "Watch the week", "ops.usage_watch_5h": "Watch the 5 hours",
        "ops.usage_gate_pct": "Stand down at", "ops.usage5h_reset_resume": "Resume after a reset",
        "ops.usage5h_amber_pct": "Warn at", "ops.usage5h_red_pct": "Danger at", "ops.usage5h_brake_pct": "Stand down at",
        "model.fable": "Fable agents", "ops.fable_warn_pct": "Warn at", "ops.fable_strong_pct": "Ask first at",
        "model.codex": "Codex agents", "ops.codex_gate_pct": "Stand down at",
        "review.quick_model": "Quick review", "review.quick_effort": "Effort",
        "review.premium_model": "Premium review", "review.premium_effort": "Effort",
        "ops.astra_warn_pct": "Warn at", "ops.astra_strong_pct": "Ask first at",
    ]
}

/// The five tabs of the Usage space. Claude and Codex are drawn by one view, so they can never look like
/// two different products: a gauge, then one section per thing the owner can set.
struct UsageTabView: View {
    enum Part { case claude, codex, pace, keepwarm, appetite }
    /// Opens the first thing that opens on each tab, for a picture.
    static var startExpanded = false
    let part: Part
    @ObservedObject var usage: UsageStore
    @ObservedObject var policy: PolicyStore
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    private var now: Date { policy.now }

    var body: some View {
        switch part {
        case .pace: PaceTab(policy: policy, now: now)
        case .keepwarm: KeepwarmTab(policy: policy)
        case .appetite: AppetiteTab(policy: policy)
        case .claude:
            KitBoardPage {
                gauge(usage.claude, models: usage.claudeModels, state: usage.claudeState, asOf: usage.claudeAsOf, link: "https://claude.ai/settings/usage",
                      refresh: { usage.reload() }, refreshLabel: "Read the numbers again")
            } rows: {
                claudeSections
            }
        case .codex:
            KitBoardPage {
                gauge(usage.codex, models: usage.codexModels, state: usage.codexState, asOf: usage.codexAsOf, busySince: usage.codexBusySince,
                      link: "https://chatgpt.com/settings/usage?tab=overview",
                      refresh: { usage.askCodexNow() }, refreshLabel: "Ask Codex now: starts Codex briefly to read fresh numbers")
            } rows: {
                codexSections
            }
        }
    }

    // ── The gauge ──

    static func isWeek(_ w: UsageWindow) -> Bool { w.id == "seven_day" || (w.id.hasPrefix("codex.") && w.label == "Week") }
    static func isFive(_ w: UsageWindow) -> Bool { w.id == "five_hour" || (w.id.hasPrefix("codex.") && w.label == "5 hours") }
    private func aspect(_ w: UsageWindow) -> Aspect {
        let t = thresholds(for: w)
        return w.pct >= t.danger ? .stop : w.pct >= t.warn ? .caution : .clear
    }

    /// The week on a curved track with thinner ones inside it: the busiest model that has a week of its own,
    /// then the 5 hours. Any other window follows as a bar, so nothing the provider sends is dropped.
    private func gauge(_ windows: [UsageWindow], models: [UsageWindow], state: ReadingState, asOf: Date?, busySince: Date? = nil, link: String,
                       refresh: @escaping () -> Void, refreshLabel: String) -> some View {
        let week = windows.first(where: Self.isWeek), five = windows.first(where: Self.isFive)
        // after an account switch a model's week is still the other account's until it is read again, and it resets at another time
        let models = models.filter { m in
            guard part == .claude, let a = m.resetsAt, let b = week?.resetsAt else { return true }
            return abs(a.timeIntervalSince(b)) < 3600
        }
        let model = week == nil ? nil : models.first
        let others = windows.filter { !Self.isWeek($0) && !Self.isFive($0) } + models.dropFirst(week == nil ? 0 : 1)
        return KitCard(board: true) {
            VStack(spacing: 0) {
                if case .fresh = state {} else { ReadingStatus(state: state, staleAfter: 3600).padding(sc(10)) }
                if let main = week ?? five {
                    let short = week == nil ? nil : five
                    let inner = [model, short].compactMap { $0 }
                    KitGauge(outer: ring(main, posts: true), inner: inner.map { ring($0) }) {
                        Text(main.label.uppercased()).font(PT.plate).tracking(1.2).foregroundStyle(.secondary)
                    }
                    .padding(.top, sc(4))
                    HStack(spacing: sc(6)) {
                        resets(main)
                        ForEach(inner) { w in
                            Spacer(minLength: 0)
                            KitRingMark(hue: hue(w))
                            Text(w.label).font(PT.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                                .help(w.id == model?.id ? "The thin ring: \(w.label)'s own week" : "The innermost ring")
                            if ended(w), let r = w.resetsAt {
                                Text("reset " + Self.clock(r)).font(PT.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                            } else {
                                Text("\(w.pct)%").font(PT.figure(14)).contentTransition(.numericText()).lineLimit(1).fixedSize()
                                    .foregroundStyle(aspect(w) == .clear ? Color.primary : look.word(aspect(w)).color)
                                if w.id == short?.id { resets(w, clock: true) }
                            }
                        }
                    }
                    .padding(.horizontal, sc(12)).padding(.bottom, sc(8))
                }
                if part == .claude, let words = outlookWords {
                    KitRule()
                    words.font(PT.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, sc(12)).padding(.vertical, sc(8))
                        .help("From your slowest to your quickest days")
                }
                ForEach(others) { w in
                    KitRule()
                    UsageWindowBlock(window: w, now: now, ring: ring(w), size: .small)
                }
            }
        }
        .revealFlash(part == .codex ? "meter-codex" : "meter-usage")
        .id(part == .codex ? "meter-codex" : "meter-usage")
        .overlay(alignment: .topTrailing) {
            readingTools(asOf: asOf, busySince: busySince, link: link, refresh: refresh, refreshLabel: refreshLabel).padding(sc(8))
        }
        .overlay(alignment: .topLeading) {
            if part == .codex, !usage.codexResets.isEmpty { credits.padding(sc(8)) }
        }
    }

    /// "Runs out between Thu 14:50 and Sat 09:20", or that it lasts. The meter climbs in bursts, so this is
    /// a range from past days, and it says nothing until there are enough of them.
    private var outlookWords: Text? {
        guard let f = usage.claudeOutlook, f.isGood, let reset = f.resetsAt, reset > now,
              let early = (f.more["early"] as? NSNumber)?.doubleValue, let late = (f.more["late"] as? NSNumber)?.doubleValue else { return nil }
        return UsageWords.outlook(early: Date(timeIntervalSince1970: early), late: Date(timeIntervalSince1970: late), reset: reset)
    }

    /// The week, the 5 hours and a model's own week each keep one colour, on every meter and in the line under the gauge.
    private func hue(_ w: UsageWindow) -> Look.Hue { Self.isWeek(w) ? look.rings.week : Self.isFive(w) ? look.rings.short : look.rings.model }
    func ring(_ w: UsageWindow, posts: Bool = false) -> KitRing {
        let t = thresholds(for: w)
        return .init(pct: Self.isFive(w) && ended(w) ? 0 : w.pct, hue: hue(w), warn: t.warn, danger: t.danger, posts: posts ? t.posts : [])
    }
    private static func clock(_ d: Date) -> String { d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()) }
    /// Its reset has passed and nothing has been read since, so the last figure belongs to a window that is over.
    private func ended(_ w: UsageWindow) -> Bool { w.resetsAt.map { $0 <= now } ?? false }

    /// `clock` adds the time of day, for a window that ends today.
    @ViewBuilder private func resets(_ w: UsageWindow, clock: Bool = false) -> some View {
        if let r = w.resetsAt, r > now {
            let left = countdownText(to: r, now: now)
            Label(clock ? "\(Self.clock(r)), \(left)" : "in \(left)", systemImage: "arrow.counterclockwise")
                .font(PT.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                .help("\(w.label) resets " + r.formatted(date: .abbreviated, time: .shortened))
        }
    }

    /// Free full resets Codex reports, with the day the first runs out.
    private var credits: some View {
        let n = usage.codexResets.count, first = usage.codexResets.compactMap(\.expiresAt).min()
        return Label("\(n) reset\(n == 1 ? "" : "s")", systemImage: "gift").font(PT.caption).foregroundStyle(look.word(.changed).color)
            .help("\(n) free full reset\(n == 1 ? "" : "s")" + (first.map { ", first expires " + $0.formatted(.dateTime.day().month(.abbreviated)) } ?? ""))
    }

    /// How old the reading is, read again, and the provider's own page.
    private func readingTools(asOf: Date?, busySince: Date?, link: String, refresh: @escaping () -> Void, refreshLabel: String) -> some View {
        HStack(spacing: sc(7)) {
            if let d = asOf {
                Text(age(d)).font(PT.caption).monospacedDigit()
                    .foregroundStyle(Date().timeIntervalSince(d) > 3600 ? look.word(.caution).color : Color.secondary)
                    .help("Read " + d.formatted(date: .abbreviated, time: .shortened))
            }
            if let since = busySince { PendingMark(since: since) } else {
                Button(action: refresh) { Image(systemName: "arrow.clockwise").font(.sbIcon(11)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help(refreshLabel)
                    .keyRow("usage-refresh-\(part)", RowKeyActions(primary: refresh))
            }
            Link(destination: URL(string: link)!) { Image(systemName: "arrow.up.right").font(.sbIcon(11)) }
                .foregroundStyle(.secondary).help("Usage page: " + link)
                .keyRow("usage-link-\(part)", RowKeyActions(primary: { NSWorkspace.shared.open(URL(string: link)!) }))
        }
    }

    // ── Claude ──

    @ViewBuilder private var claudeSections: some View {
        KitFoldSection(title: "Week", icon: "calendar", words: isOn("ops.usage_watch_7d") ? "warn \(usage.warnPct), danger \(usage.dangerPct)" : "not watched") {
            KitCard {
                VStack(spacing: 0) {
                    policyRow("ops.usage_watch_7d", mark: .symbol("eye"), divider: false)
                    KitFold(isOn("ops.usage_watch_7d")) {
                        KitRule()
                        ZoneSlider(id: "claude-warn", label: "Warn at", value: $usage.warnPct, aspect: .caution)
                        KitRule()
                        ZoneSlider(id: "claude-danger", label: "Danger at", value: $usage.dangerPct, aspect: .stop)
                        policyRow("ops.usage_gate_pct", mark: .lamp(.stop, hold: true), indent: true)
                    }
                }
                .foldMotion([isOn("ops.usage_watch_7d")])
            }
        }
        // hidden on a plan without a 5-hour limit; with no reading at all it stays, since nobody knows yet
        if usage.claude.isEmpty || usage.claude.contains(where: Self.isFive) { KitFoldSection(title: "5 hours", icon: "clock", words: isOn("ops.usage_watch_5h") ? "warn \(policyNumber("ops.usage5h_amber_pct") ?? 80), danger \(policyNumber("ops.usage5h_red_pct") ?? 90)" : "not watched") {
            KitCard {
                VStack(spacing: 0) {
                    policyRow("ops.usage_watch_5h", mark: .symbol("eye"), divider: false)
                    KitFold(isOn("ops.usage_watch_5h")) {
                        policyRow("ops.usage5h_amber_pct", mark: .lamp(.caution), indent: true)
                        policyRow("ops.usage5h_red_pct", mark: .lamp(.stop), indent: true)
                        policyRow("ops.usage5h_brake_pct", mark: .lamp(.stop, hold: true), indent: true)
                    }
                    policyRow("ops.usage5h_reset_resume", mark: .symbol("arrow.uturn.forward"))
                }
                .foldMotion([isOn("ops.usage_watch_5h")])
            }
        } }
        if pol("model.fable") != nil {
            KitFoldSection(title: "Fable", icon: "cpu", words: isOn("model.fable") ? "warn \(policyNumber("ops.fable_warn_pct") ?? 80), ask \(policyNumber("ops.fable_strong_pct") ?? 90)" : "blocked") {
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
        byModel
        // a limit added to the registry later shows here until it is given a place
        let rest = policy.items.filter { $0.group == "Limits" && !PolicyItem.onUsageTabs.contains($0.key) }
        if !rest.isEmpty {
            KitFoldSection(title: "Other limits", icon: "slider.horizontal.3", count: rest.count) {
                KitCard {
                    VStack(spacing: 0) {
                        ForEach(Array(rest.enumerated()), id: \.element.id) { i, item in policyRow(item.key, divider: i > 0) }
                    }
                }
            }
        }
    }

    /// A share of something and not a limit, so it wears the tab's own colour and never reads as a warning.
    private func share(_ part: Double) -> KitRing {
        let line = look.line(lineSpace)
        return .init(pct: Int((100 * part).rounded()), hue: .init(from: line, to: line))
    }

    /// Where this Mac's share of the week went, and what a point of it was worth.
    @ViewBuilder private var byModel: some View {
        let rows = UsageWords.models(usage.claudeTokens)
        if !rows.isEmpty {
            KitFoldSection(title: "By model", icon: "chart.bar", words: "this Mac, this week") {
                KitCard {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.name) { i, r in
                            if i > 0 { KitRule() }
                            HStack(spacing: sc(10)) {
                                Text(r.name).font(PT.label).frame(width: sc(54), alignment: .leading)
                                KitWeekBar(ring: share(r.output / max(rows[0].output, 1)), size: .small)
                                Text(UsageWords.count(r.output)).font(PT.figure(14)).frame(width: sc(48), alignment: .trailing)
                            }
                            .padding(.horizontal, sc(12)).frame(minHeight: sc(30))
                            .help("\(UsageWords.count(r.output)) output tokens in \(r.replies.formatted()) replies" + (r.usd.map { ", $\(Int($0.rounded())) at list price" } ?? ""))
                        }
                        if let p = usage.claudePoint, p.isGood, let v = p.value {
                            KitRule()
                            KitRow(name: "1% of the week", detail: UsageWords.spread(p), state: KitState("≈ $\(Int(v.rounded()))", figure: true))
                                .help("List price. Other devices are not counted")
                        }
                    }
                }
            }
        }
    }

    // ── Codex ──

    @ViewBuilder private var codexSections: some View {
        if pol("model.codex") != nil {
            KitFoldSection(title: "Week", icon: "calendar", words: isOn("model.codex") ? "warn \(usage.codexWarnPct), stand down \(codexGate)" : "blocked") {
                KitCard {
                    VStack(spacing: 0) {
                        policyRow("model.codex", divider: false)
                        KitFold(isOn("model.codex")) {
                            KitRule()
                            ZoneSlider(id: "codex-warn", label: "Warn at", value: $usage.codexWarnPct, aspect: .caution)
                            policyRow("ops.codex_gate_pct", mark: .lamp(.stop, hold: true), indent: true)
                        }
                    }
                    .foldMotion([isOn("model.codex")])
                }
            }
        }
        // The two review lanes: which model each runs, and how hard it thinks.
        KitFoldSection(title: "Reviews", icon: "text.magnifyingglass", words: "\(said("review.quick_model")) quick, \(said("review.premium_model")) premium") {
            KitCard {
                VStack(spacing: 0) {
                    policyRow("review.quick_model", mark: Names.policyMark("review.quick_model"), divider: false)
                    KitFold(quickIsAstra) { policyRow("review.quick_effort", mark: Names.policyMark("review.quick_effort"), indent: true) }
                    policyRow("review.premium_model", mark: Names.policyMark("review.premium_model"))
                    policyRow("review.premium_effort", mark: Names.policyMark("review.premium_effort"), indent: true)
                }
                .foldMotion([quickIsAstra])
            }
        }
        // Astra's own lines on the week stand only while a lane runs it.
        if astraInUse {
            KitFoldSection(title: "Astra", icon: "cpu", words: "warn \(policyNumber("ops.astra_warn_pct") ?? 80), ask \(policyNumber("ops.astra_strong_pct") ?? 90)") {
                KitCard {
                    VStack(spacing: 0) {
                        policyRow("ops.astra_warn_pct", mark: .lamp(.caution), divider: false)
                        policyRow("ops.astra_strong_pct", mark: .lamp(.caution, hold: true))
                    }
                }
            }
            .transition(Motion.arrive)
        }
    }

    private func said(_ key: String) -> String { pol(key).map { PolicyWords.word($0.value) } ?? "" }
    private var quickIsAstra: Bool { pol("review.quick_model")?.value == .text("astra") }
    private var astraInUse: Bool { quickIsAstra || pol("review.premium_model")?.value == .text("astra") }

    // ── Thresholds ──

    /// Where a window turns amber and red, and the posts that stand on its bar. Each window uses its own
    /// numbers: the 5h bar answers to the 5h sliders, never to the weekly ones.
    func thresholds(for w: UsageWindow) -> (warn: Int, danger: Int, posts: [KitPost]) {
        if w.id == "claude.week.fable" {
            return (policyNumber("ops.fable_warn_pct") ?? 80, policyNumber("ops.fable_strong_pct") ?? 90, [])
        }
        if w.id.hasPrefix("claude.week.") { return (usage.warnPct, usage.dangerPct, []) }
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
}

/// One window: its label, a small badge for when it resets, the figure, and the bar.
struct UsageWindowBlock: View {
    let window: UsageWindow
    let now: Date
    let ring: KitRing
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
            KitWeekBar(ring: ring, size: size)
        }
        .padding(.horizontal, sc(12)).padding(.top, sc(8)).padding(.bottom, ring.posts.isEmpty ? sc(8) : 1)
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

// ── Words for the shared readings ────────────────────────────────────────────

enum UsageWords {
    struct Model { let name: String; let output: Double; let replies: Int; let usd: Double? }

    static func outlook(early: Date, late: Date, reset: Date) -> Text {
        func at(_ d: Date) -> Text {
            Text(d.formatted(.dateTime.weekday(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute())).fontWeight(.semibold).foregroundColor(.primary)
        }
        if early >= reset { return Text("On your usual days it ") + Text("lasts to the reset").fontWeight(.semibold).foregroundColor(.primary) }
        if late >= reset { return Text("On your busiest days it runs out ") + at(early) + Text(". On slower ones it lasts.") }
        return Text("On your usual days it runs out between ") + at(early) + Text(" and ") + at(late)
    }

    /// Each model's share, biggest first, under the short name people use ("Opus").
    static func models(_ fact: Fact?) -> [Model] {
        guard let fact, fact.isGood, let all = fact.more["models"] as? [String: [String: Any]] else { return [] }
        var out: [String: Model] = [:]
        for (id, m) in all {
            let name = id.split(separator: "-").dropFirst().first.map { String($0).capitalized } ?? id
            let old = out[name], usd = (m["usd"] as? NSNumber)?.doubleValue
            out[name] = Model(name: name, output: (old?.output ?? 0) + ((m["output"] as? NSNumber)?.doubleValue ?? 0),
                              replies: (old?.replies ?? 0) + ((m["replies"] as? NSNumber)?.intValue ?? 0),
                              usd: old == nil ? usd : old!.usd.flatMap { a in usd.map { a + $0 } })
        }
        return out.values.sorted { $0.output > $1.output }
    }

    static func count(_ n: Double) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", n / 1_000_000) : n >= 1_000 ? "\(Int((n / 1_000).rounded()))k" : "\(Int(n))"
    }

    static func spread(_ f: Fact) -> String {
        guard let l = (f.more["low"] as? NSNumber)?.doubleValue, let h = (f.more["high"] as? NSNumber)?.doubleValue else { return "of this Mac's tokens" }
        return "of this Mac's tokens, $\(Int(l.rounded())) to $\(Int(h.rounded()))"
    }
}

// Policy.swift
// The owner's policy switches, as the menu bar panel sees them: what agents may
// do as the owner (GitHub, Slack, commits, deploys, model seats) and a few
// tunable thresholds. Values live in ~/.claude/policy and are read and written
// only through pol.sh, so the panel and the hooks can never disagree.
//
// The panel runs pol.sh with the agent-shell markers stripped from its
// environment. pol.sh refuses writes from agent shells; this app is the
// owner's own surface, and every write here is a click.

import AppKit
import Combine
import Foundation
import SwiftUI

// ── Model: one policy as pol.sh json reports it ─────────────────────────────

enum PolicyValue: Equatable, Hashable {
    case text(String)
    case number(Double)

    init?(json: Any?) {
        if let s = json as? String { self = .text(s) }
        else if let n = json as? NSNumber { self = .number(n.doubleValue) }
        else { return nil }
    }

    /// The form pol.sh set takes on its command line.
    var cli: String {
        switch self {
        case .text(let s): return s
        case .number(let d): return d == d.rounded() ? String(Int(d)) : String(d)
        }
    }
}

struct PolicySnooze: Equatable {
    let scope: String          // "global" or "project"
    let until: Date
    let then: PolicyValue
    let expired: Bool
}

struct PolicyItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case toggle(on: String, off: String)  // bool (allow / block) or an on/off enum
        case segmented([String])              // enum of 3 or fewer
        case menu([String])                   // larger enum
        case slider(min: Double, max: Double, step: Double, unit: String)
        case hours                            // stretches of the day, each with a percent; drawn on the Pace tab
    }

    let key: String
    let label: String
    let group: String
    let help: String
    let kind: Kind
    let value: PolicyValue
    let defaultValue: PolicyValue
    let source: String                        // "project", "global" or "default"
    let globalValue: PolicyValue?
    let projectValue: PolicyValue?
    let projectScoped: Bool
    let snooze: PolicySnooze?

    var id: String { key }
    var isDefault: Bool { value == defaultValue }

    /// The same setting with another value in its control, for one whose value a rule is standing in for.
    func showing(_ v: PolicyValue) -> PolicyItem {
        PolicyItem(key: key, label: label, group: group, help: help, kind: kind, value: v, defaultValue: defaultValue, source: source,
                   globalValue: globalValue, projectValue: projectValue, projectScoped: projectScoped, snooze: snooze)
    }

    /// A setting that lives on a tab of the Usage space, beside the picture it acts on, and so not on Permissions.
    static func isUsageLimit(_ item: PolicyItem) -> Bool { item.group == "Limits" || onUsageTabs.contains(item.key) }

    /// The policies with a place of their own on a Usage tab. One in the same group that is missing here shows under Other limits.
    static let onUsageTabs: Set<String> = [
        "ops.usage_gate_pct", "ops.usage_watch_7d", "ops.usage_watch_5h", "ops.usage5h_amber_pct",
        "ops.usage5h_red_pct", "ops.usage5h_brake_pct", "ops.usage5h_reset_resume", "model.fable", "ops.fable_warn_pct",
        "ops.fable_strong_pct", "model.codex", "ops.codex_gate_pct", "review.quick_model", "review.quick_effort",
        "review.premium_model", "review.premium_effort", "ops.astra_warn_pct", "ops.astra_strong_pct",
        "ops.weekpace", "ops.weekpace_aim_pct", "ops.weekpace_ramp_pct", "ops.weekpace_daily_pct", "ops.weekpace_blocks",
        "ops.weekpace_from_hour", "ops.weekpace_to_hour", "ops.weekpace_day_aim_pct",
        "keepwarm.friction_m", "keepwarm.due_min", "keepwarm.max_pings", "keepwarm.compact_margin_pct",
        "keepwarm.band_from_hour", "keepwarm.band_to_hour", "keepwarm.band_weight_pct", "keepwarm.band_ease_h",
        "away.finish", "away.halt_wakes", "ops.subagent_model", "ops.workflow_size"]

    /// Every value this policy can take, for the snooze menu and pickers.
    var options: [PolicyValue] {
        switch kind {
        case .toggle(let on, let off): return [.text(on), .text(off)]
        case .segmented(let o), .menu(let o): return o.map { .text($0) }
        case .slider, .hours: return []
        }
    }

    /// The most named choices drawn side by side as a segmented picker anywhere in the app; more become a menu.
    /// Numbers where zero means the setting is not in use, not a target of zero.
    static let noneAtZero: Set<String> = ["ops.weekpace_daily_pct", "ops.weekpace_day_aim_pct"]

    /// A slider's number as its row says it: "28%", "3.5M", or "None".
    static func figure(_ n: Double, unit: String, key: String) -> String {
        if n == 0, noneAtZero.contains(key) { return "None" }
        let digits = n == n.rounded() ? String(Int(n)) : String(format: "%.1f", n)
        return unit == "$" ? unit + digits : digits + unit
    }

    static let maxSegments = 3

    static func from(_ d: [String: Any], now: Date) -> PolicyItem? {
        guard let key = d["key"] as? String, let type = d["type"] as? String,
              let value = PolicyValue(json: d["value"]),
              let def = PolicyValue(json: d["default"]) else { return nil }
        let kind: Kind
        switch type {
        case "bool": kind = .toggle(on: "allow", off: "block")
        case "enum":
            let opts = d["options"] as? [String] ?? []
            // An on/off choice is a switch like any other, not a two-button picker.
            // The check is on the set, so `["off","on"]` is the same switch as `["on","off"]`.
            if Set(opts) == ["on", "off"] { kind = .toggle(on: "on", off: "off") }
            else { kind = opts.count <= Self.maxSegments ? .segmented(opts) : .menu(opts) }
        case "number":
            kind = .slider(min: (d["min"] as? NSNumber)?.doubleValue ?? 0,
                           max: (d["max"] as? NSNumber)?.doubleValue ?? 100,
                           step: (d["step"] as? NSNumber)?.doubleValue ?? 1,
                           unit: d["unit"] as? String ?? "")
        case "hours": kind = .hours
        default: return nil
        }
        var snooze: PolicySnooze?
        if let s = d["snooze"] as? [String: Any],
           let until = (s["until"] as? NSNumber)?.doubleValue,
           let then = PolicyValue(json: s["then"]) {
            snooze = PolicySnooze(scope: s["scope"] as? String ?? "global",
                                  until: Date(timeIntervalSince1970: until),
                                  then: then,
                                  expired: s["expired"] as? Bool ?? false)
        }
        return PolicyItem(key: key,
                          label: d["label"] as? String ?? key,
                          group: d["group"] as? String ?? "Other",
                          help: d["help"] as? String ?? "",
                          kind: kind, value: value, defaultValue: def,
                          source: d["source"] as? String ?? "default",
                          globalValue: PolicyValue(json: d["global_value"]),
                          projectValue: PolicyValue(json: d["project_value"]),
                          projectScoped: d["project_scoped"] as? Bool ?? false,
                          snooze: snooze)
    }
}

/// Where a change lands: everywhere, or one repository's override.
enum PolicyScope: Hashable {
    case global
    case project(String)      // absolute repo root, as pol.sh keys it

    var cliArgs: [String] {
        switch self {
        case .global: return ["--global"]
        case .project(let root): return ["--project", root]
        }
    }

    var title: String {
        switch self {
        case .global: return "Everywhere"
        case .project(let root): return (root as NSString).lastPathComponent
        }
    }
}

// ── The bridge to pol.sh ────────────────────────────────────────────────────

enum PolicyCLI {
    /// Overridable so a probe can point the panel at a fixture store.
    static var script: String = NSString(string: "~/.claude/scripts/pol/pol.sh").expandingTildeInPath
    static var extraEnv: [String: String] = [:]

    /// Markers that make pol.sh treat the caller as an agent. The panel is the
    /// owner's surface, so its child process never carries them.
    static let agentMarkers = ["CLAUDECODE", "AI_AGENT", "CODEX_SANDBOX", "CODEX_THREAD_ID", "GCC_DISPATCH"]

    /// A probe turns this on to read back every pol.sh call the panel made.
    static var recording = false
    private static let sentLock = NSLock()
    private static var sentCalls: [[String]] = []
    static var sent: [[String]] { sentLock.lock(); defer { sentLock.unlock() }; return sentCalls }
    static func forgetSent() { sentLock.lock(); sentCalls = []; sentLock.unlock() }

    /// Runs pol.sh with a hard time cap. Returns stdout, stderr and the exit code.
    static func run(_ args: [String], timeout: TimeInterval = 5, input: Data? = nil) -> (out: String, err: String, code: Int32) {
        if recording { sentLock.lock(); sentCalls.append(args); sentLock.unlock() }
        let p = Process()
        let board = args.first == "when-board"
        p.executableURL = URL(fileURLWithPath: board ? "/usr/bin/python3" : "/bin/bash")
        p.arguments = board ? ["-B", AppPaths.lib("when_board.py"), (script as NSString).deletingLastPathComponent] + Array(args.dropFirst()) : [script] + args
        var env = ProcessInfo.processInfo.environment
        if !board && args.first != "pace-apply" { for k in agentMarkers { env.removeValue(forKey: k) } }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        for (k, v) in extraEnv { env[k] = v }
        p.environment = env
        let out = Pipe(), err = Pipe()
        let source = Pipe()
        if input != nil { p.standardInput = source }
        p.standardOutput = out
        p.standardError = err
        guard (try? p.run()) != nil else { return ("", "could not start pol.sh", 127) }

        if let input {
            DispatchQueue.global().async {
                try? source.fileHandleForWriting.write(contentsOf: input)
                try? source.fileHandleForWriting.close()
            }
        }
        // Drain both pipes off this thread so a large reply cannot deadlock.
        var o = Data(), e = Data()
        let group = DispatchGroup()
        group.enter(); DispatchQueue.global().async { o = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter(); DispatchQueue.global().async { e = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        if group.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            return ("", "pol.sh timed out", 124)
        }
        p.waitUntilExit()
        return (String(data: o, encoding: .utf8) ?? "", String(data: e, encoding: .utf8) ?? "", p.terminationStatus)
    }

    static func load(_ scope: PolicyScope) -> (items: [PolicyItem], projects: [String], error: String?) {
        var args = ["json"]
        if case .project(let root) = scope { args += ["--cwd", root] }
        let r = run(args)
        guard r.code == 0, let data = r.out.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["policies"] as? [[String: Any]] else {
            return ([], [], plainErrorText(r.err, fallback: "Could not read the policy store."))
        }
        let now = Date()
        return (list.compactMap { PolicyItem.from($0, now: now) },
                obj["projects"] as? [String] ?? [], nil)
    }

    static func root(of dir: String) -> String? {
        let r = run(["root", dir])
        let s = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

// ── System switches: the dropdown Switchboard's rows, shown in the panel ────
// Built by BarDelegate from the same rows and actions the dropdown uses, so the
// two surfaces can never disagree about a state or do different things.

struct SystemRow: Identifiable {
    enum State {
        case on(NSColor)
        case off
        case count(Int, NSColor)
        case ok
    }
    let label: String
    let state: State
    let note: String
    var enabled = true
    var tip = ""
    var link: String? = nil
    /// One click: flip or run it.
    var action: (() -> Void)? = nil
    /// A list of items to act on one by one, shown as a native menu.
    var menu: (() -> NSMenu)? = nil
    /// The label is a name (a repo, a service, a device), kept to one line with
    /// its middle cut when it does not fit; other labels wrap.
    var labelIsName = false
    /// A pick-one setting (the scan cadence): labels, current index, setter.
    var choices: [String]? = nil
    var selected: Int = -1
    var onChoose: ((Int) -> Void)? = nil
    /// A running "for a while" flip on this switch, if any.
    var timer: SystemTimer? = nil
    /// Switches that can take a timer; nil for rows where one makes no sense.
    var timerKey: String? = nil
    /// A stable identity when labels can repeat (two jobs with one name).
    var key: String? = nil
    /// Something is wrong with what the row shows; a folded section holding it keeps a warning lamp.
    var broken = false
    /// Only a dated scheduler failure can be recent on the first read.
    var failedAt: Date? = nil
    /// Rows that open inside the card when this row is clicked, in place of a
    /// native menu.
    var children: [SystemRow] = []
    /// A child's one action as a labelled button ("Re-arm", "Lift").
    var buttonLabel: String? = nil
    /// How many lines the note may wrap to; 0 means as many as it needs.
    var noteLines = 0
    /// Small labelled buttons beside the row's own control ("Start", "Open",
    /// "Copy"), each with its own waiting and failure state.
    var buttons: [RowButton] = []
    /// False for a row that is only a thing to act on (a saved device), where
    /// an on/off badge would claim a state nobody measured.
    var showsBadge = true
    /// Turned off (a disabled plugin, an expired note): the name is struck
    /// through and the row dimmed, but it stays listed so it can come back.
    var struck = false
    /// An SF Symbol before the name, matching the tab or section it stands for.
    var icon: String? = nil
    /// Opens on first show, as a search match does so the match is visible.
    var startsOpen = false
    /// Extra fields only the phone's --json reads (a meter's percent, a bulb's brightness).
    var phone: [String: Any] = [:]
    /// Presence is independent of membership on the csync list.
    enum Presence: String { case online, away, invited, expired, unknown, approval }
    var presence: Presence?
    /// The state word in place of the badge's "On", "Off" or count ("Listed", "Any device"); the badge's colour stays.
    var word: String? = nil
    /// A file or an address under the note, copied by a click on it.
    var copies: String? = nil
    /// A failure line the row opens with, for a picture of one before anything has failed.
    var failure: String? = nil
    /// How far along a thing that is arriving has come, 0 to 1, drawn as a track under the name.
    var progress: Double? = nil
    /// The track is for a thing that has stopped for now, so it draws in the held colour.
    var progressHeld = false
    /// Keeps the row's buttons drawn at rest: a thing the owner steers (a download, a warm model) is not found by hovering.
    var buttonsShown = false
    /// An opened row's own words: its text, drawn without a label, or a fact, drawn as a label beside its value.
    enum Reading: String { case text, fact }
    var reading: Reading? = nil
    /// A message between agents: opening the row reads what it says and what came back.
    var message: String? = nil

    var id: String { key ?? label }
    /// A plain on/off with a single action renders as a switch.
    var isSwitch: Bool {
        guard action != nil, menu == nil else { return false }
        switch state { case .on, .off: return true; default: return false }
    }
    var isOn: Bool { if case .on = state { return true }; return false }
}

/// One small button on a row. A copy button puts text on the clipboard and
/// says so for a moment; a run button does its work off the main thread and
/// reports what went wrong in plain words, or nil when it worked.
struct RowButton {
    enum Kind {
        case copy(String)
        case run(() -> String?)
        /// Asks for one line of text inside the row, then runs with it.
        case ask(placeholder: String, (String) -> String?)
        /// A short menu of further actions; an item with no action is a divider.
        case menu([(title: String, run: (() -> String?)?)])
    }
    let label: String
    let kind: Kind
    var help: String = ""
    /// An SF Symbol shown in place of the label.
    var icon: String? = nil
    /// Draw the label beside the icon: for a row whose buttons would otherwise be two bare glyphs side by side.
    var words = false
    /// What the button does, for its failure line: "Couldn't <doing>: why".
    var doing: String? = nil
    /// Asked before running, for an action that is easy to regret.
    var confirm: String? = nil
    /// For an action that gives no other sign it happened (a packet sent): the
    /// button shows a check mark with this tooltip for a moment after it succeeds.
    var doneTip: String? = nil
}

/// A switch flipped for a while: at `until` it returns to `restoreOn`, unless
/// the owner already put it there. Kept by the bar, so it survives restarts.
struct SystemTimer: Equatable {
    let until: Date
    let restoreOn: Bool
}

struct SystemGroup: Identifiable {
    let title: String
    let rows: [SystemRow]
    /// Set when the group's source could not be read: stale with the last good
    /// time, or failed when there was never a value. Nil when it read fine.
    var status: ReadingState? = nil
    var id: String { title }
}

extension SystemRow {
    /// Everything a row shows, as one string: two rows with the same text look the same on screen,
    /// so a re-read that produced the same text does not need the screen redrawn.
    var signature: String {
        var s = [label, note, tip, link ?? "", key ?? "", icon ?? "", word ?? "", failure ?? "", copies ?? "", buttonLabel ?? "",
                 enabled ? "e" : "", labelIsName ? "n" : "", broken ? "b" : "", struck ? "s" : "", startsOpen ? "o" : "",
                 showsBadge ? "" : "nb", "\(noteLines)", timerKey ?? "",
                 progress.map { "p\(Int($0 * 100))\(progressHeld ? "h" : "")" } ?? "", buttonsShown ? "bs" : "", reading?.rawValue ?? ""]
        switch state {
        case .on(let c): s.append("on\(c.hashValue)")
        case .off: s.append("off")
        case .count(let n, let c): s.append("n\(n).\(c.hashValue)")
        case .ok: s.append("ok")
        }
        if let t = timer { s.append("t\(Int(t.until.timeIntervalSince1970))\(t.restoreOn)") }
        // The Schedules clock can move while the row still says the same thing.
        if let failedAt { s.append("failed\(failedAt.timeIntervalSince1970)") }
        if let down = phone["down"] as? Bool { s.append("down\(down)") }
        if let presence {
            s.append(presence.rawValue)
            s.append(phone["os"] as? String ?? "")
            s.append(phone["linked"] as? Bool == true ? "linked" : "outside")
        }
        if let next = phone["next_run"] as? Int { s.append("next\(next)") }
        if let c = choices { s.append(c.joined(separator: "\u{1}") + "@\(selected)") }
        s.append(action == nil ? "" : "a")
        s.append(menu == nil ? "" : "m")
        s.append(buttons.map { b in
            [b.label, b.help, b.icon ?? "", b.words ? "w" : "", b.doing ?? "", b.confirm ?? "", b.doneTip ?? "", b.kind.signature].joined(separator: "|")
        }.joined(separator: "\u{2}"))
        s.append(children.map(\.signature).joined(separator: "\u{3}"))
        return s.joined(separator: "\u{0}")
    }
}

extension RowButton.Kind {
    /// What pressing the button would use, where that can be read: a row whose Copy now holds other text has changed.
    var signature: String {
        switch self {
        case .copy(let text): return "c" + text
        case .run: return "r"
        case .ask(let placeholder, _): return "a" + placeholder
        case .menu(let items): return "m" + items.map { $0.title + ($0.run == nil ? "-" : "") }.joined(separator: "\u{7}")
        }
    }
}

extension SystemGroup {
    var signature: String {
        title + "\u{4}" + String(describing: status) + "\u{4}" + rows.map(\.signature).joined(separator: "\u{5}")
    }

    static func signatureOfAll(_ groups: [SystemGroup]) -> String { groups.map(\.signature).joined(separator: "\u{6}") }
}

// ── The store the panel observes ────────────────────────────────────────────

/// What one slider row shows while its change waits out the pause before it is written.
/// Each row watches only its own, so a drag redraws that one row and nothing else.
final class StagedValue: ObservableObject {
    @Published fileprivate(set) var value: PolicyValue?
}

final class PolicyStore: ObservableObject {
    /// Changing the repository a row writes to first sends every change still waiting, to the repository it was made in.
    @Published var scope: PolicyScope = .global {
        willSet { if newValue != scope { flushHeld() } }
    }
    @Published private(set) var items: [PolicyItem] = []
    #if WHEN_FIXTURES
    func loadWhenItems(_ items:[PolicyItem]) { self.items = items }
    #endif
    @Published private(set) var projects: [String] = []
    @Published private(set) var error: String?
    /// A read of the store is running. The rows shown meanwhile may belong to another scope.
    @Published private(set) var loading = false
    /// The scope the rows on screen were read for, and when; nil before the first good read.
    @Published private(set) var loadedScope: PolicyScope?
    private(set) var loadedAt: Date?
    @Published private(set) var busyKey: String?
    @Published var now = Date()
    @Published var systemGroups: [SystemGroup] = []
    /// Whether the Machine snapshot has come back once; until then its tab says it is reading.
    @Published var systemReadOnce = false
    /// A Machine snapshot is being read right now (it can take up to a minute and a half).
    @Published var systemRefreshing = false
    /// The Remote tab's rows (csync hosts), built by the same snapshot.
    @Published var remoteGroups: [SystemGroup] = []
    /// The Tailscale tab's rows (who can open what), built by the same snapshot.
    @Published var tailscaleGroups: [SystemGroup] = []
    /// Each list tab's sections (Library, Hooks, Ledger…), by tab id.
    var catalogs: [String: [SystemGroup]] = [:]
    // Each page follows its own edition. A detached page catches up when it returns.
    private(set) var catalogVersions: [String: Int] = [:]
    let catalogChanges = PassthroughSubject<Set<String>, Never>()
    let catalogProgress = PassthroughSubject<String, Never>()
    private var changedLists = Set<String>()
    /// What each list tab's search field holds, by tab id.
    @Published var queries: [String: String] = [:]
    /// List tabs being re-read right now; they keep showing the last read.
    private(set) var catalogReading: Set<String> = []
    /// List sections the owner opened past their first few rows, as "tab::section".
    @Published var shownInFull: Set<String> = []
    /// Tabs and sections hidden in Settings; kept in step with Visibility's store.
    /// Tab ids in the owner's order; the tab bar and Settings both follow it.
    @Published var tabOrder: [String] = Visibility.tabOrder {
        didSet { AppDefaults.store.set(tabOrder, forKey: Visibility.orderKey) }
    }
    func moveTab(_ dragged: String, to target: String) {
        tabOrder = reordered(tabOrder, moving: dragged, to: target)
    }
    /// The hover card's pages in the owner's order (every page, shown or not), and the hidden ones.
    static let quickPageIDs = ["sessions", "home", "limits", "approvals", "bulbs", "notes", "timers", "controls", "models"]   // QuickPage.allCases, checked by --probe-quick
    /// Pages that start hidden, for the owner to switch on in Settings.
    static let quickPagesOffAtFirst: Set<String> = ["controls", "models"]
    static let quickOrderKey = "switchboard.quickPageOrder", quickHiddenKey = "switchboard.quickPagesHidden"
    @Published var quickPageOrder: [String] = PolicyStore.mergedOrder(saved: AppDefaults.store.stringArray(forKey: PolicyStore.quickOrderKey) ?? [],
                                                                       all: PolicyStore.quickPageIDs) {
        didSet { AppDefaults.store.set(quickPageOrder, forKey: Self.quickOrderKey) }
    }
    @Published var hiddenQuickPages: Set<String> = PolicyStore.timersShownOnce(PolicyStore.startingHidden(
        saved: AppDefaults.store.stringArray(forKey: PolicyStore.quickHiddenKey) ?? [],
        seen: AppDefaults.store.stringArray(forKey: PolicyStore.quickOrderKey) ?? [])) {
        didSet { AppDefaults.store.set(Array(hiddenQuickPages).sorted(), forKey: Self.quickHiddenKey) }
    }
    /// How long the hover card stays after the pointer leaves, in whole seconds from 1 to 15.
    /// Show what waits on the owner as a small card under every hover page.
    static let approvalsCardKey = "switchboard.approvalsUnderEveryPage"
    @Published var approvalsUnderEveryPage: Bool = AppDefaults.store.bool(forKey: PolicyStore.approvalsCardKey) {
        didSet { AppDefaults.store.set(approvalsUnderEveryPage, forKey: Self.approvalsCardKey) }
    }
    static let hoverLingerKey = "switchboard.hoverLinger"
    /// The mouse-away delays on offer: fine steps where a tenth matters, coarser
    /// above a second, and 0 for "the moment the pointer leaves" (owner, 2026-10-10).
    static let lingerSteps: [Double] = [0, 0.1, 0.25, 0.5, 0.8, 1.3, 2.4, 3.5, 4.9, 8, 15]
    static let defaultLinger = 2.4
    /// The nearest step to a value.
    static func clampedLinger(_ v: Double) -> Double {
        lingerSteps.min { abs($0 - v) < abs($1 - v) } ?? defaultLinger
    }
    /// The saved delay, or the default when none was ever chosen (0 is a real choice now).
    static var savedLinger: Double {
        AppDefaults.store.object(forKey: hoverLingerKey) == nil ? defaultLinger
            : clampedLinger(AppDefaults.store.double(forKey: hoverLingerKey))
    }
    @Published var hoverLinger: Double = PolicyStore.savedLinger {
        didSet { AppDefaults.store.set(hoverLinger, forKey: Self.hoverLingerKey) }
    }
    static let timersShownKey = "switchboard.timersPageShownOnce"
    /// Timers once started hidden and that default was saved as if chosen; the owner asked for timers on
    /// the card, so it is shown one time. Hiding it again after that is kept.
    static func timersShownOnce(_ hidden: Set<String>, defaults: UserDefaults = AppDefaults.store) -> Set<String> {
        guard !defaults.bool(forKey: timersShownKey) else { return hidden }
        defaults.set(true, forKey: timersShownKey)
        return hidden.subtracting(["timers"])
    }
    /// The saved hidden pages, plus any start-hidden page the saved order has never listed (new to this owner).
    static func startingHidden(saved: [String], seen: [String]) -> Set<String> {
        Set(saved).union(quickPagesOffAtFirst.filter { !seen.contains($0) })
    }
    /// The pages the hover card shows, in order; never empty, so the card always has a page.
    var shownQuickPages: [String] {
        let s = quickPageOrder.filter { !hiddenQuickPages.contains($0) }
        return s.isEmpty ? [quickPageOrder.first ?? "home"] : s
    }
    /// Pages that join a saved order at the front rather than the end.
    static let quickPagesNewFirst: Set<String> = ["sessions"]
    /// A saved order kept as it is, minus pages that no longer exist, plus new ones at the end
    /// (or the front, for a page the owner asked to lead).
    static func mergedOrder(saved: [String], all: [String]) -> [String] {
        let new = all.filter { !saved.contains($0) }
        return new.filter(quickPagesNewFirst.contains) + saved.filter(all.contains) + new.filter { !quickPagesNewFirst.contains($0) }
    }
    @Published var hiddenTabs: Set<String> = Visibility.hiddenTabs {
        didSet { AppDefaults.store.set(Array(hiddenTabs).sorted(), forKey: Visibility.tabsKey) }
    }
    @Published var hiddenSections: Set<String> = Visibility.hiddenSections {
        didSet { AppDefaults.store.set(Array(hiddenSections).sorted(), forKey: Visibility.sectionsKey) }
    }
    /// What the hover preview shows, chosen in Settings.
    @Published var hoverItems: Set<HoverItem> = HoverItem.chosen {
        didSet { AppDefaults.store.set(hoverItems.map(\.rawValue).sorted(), forKey: HoverItem.key) }
    }
    /// The Approvals tab's sections: pushes and asks waiting on the owner.
    @Published var needGroups: [SystemGroup] = []
    /// Items a live session is waiting on, for the tab's badge.
    @Published var needsWaiting = 0
    /// The worst problem level per tab, so its space and sub-tab can carry a mark.
    @Published var problemLevels: [String: ProblemLevel] = [:]

    /// Repositories the owner is working in right now, from the live sessions.
    var liveDirs: () -> [String] = { [] }
    /// Asks the bar to re-probe its services; results arrive via systemGroups.
    var requestSystemRefresh: () -> Void = {}
    /// Runs its argument once a snapshot requested now has reached the rows.
    var afterFreshSnapshot: (@escaping () -> Void) -> Void = { $0() }

    /// Hand over the rows a machine snapshot made. A list that reads the same as the one on screen is
    /// left alone, so a refresh that found nothing new redraws nothing.
    func setMachineRows(system: [SystemGroup], remote: [SystemGroup], tailscale: [SystemGroup]) {
        if SystemGroup.signatureOfAll(system) != SystemGroup.signatureOfAll(systemGroups) { systemGroups = system }
        if SystemGroup.signatureOfAll(remote) != SystemGroup.signatureOfAll(remoteGroups) { remoteGroups = remote }
        if SystemGroup.signatureOfAll(tailscale) != SystemGroup.signatureOfAll(tailscaleGroups) { tailscaleGroups = tailscale }
    }

    /// Whether the switch with this id is on in the rows the panel shows now.
    func systemRowIsOn(_ id: String) -> Bool? {
        func find(_ rows: [SystemRow]) -> SystemRow? {
            for r in rows { if r.id == id { return r }; if let c = find(r.children) { return c } }
            return nil
        }
        return find((systemGroups + remoteGroups + needGroups).flatMap(\.rows))?.isOn
    }

    /// Re-read one list tab off the main thread. The tab keeps its last
    /// sections until the new ones arrive, and one read runs at a time.
    func reloadCatalog(_ tab: String, _ read: @escaping () -> [SystemGroup]) {
        guard !catalogReading.contains(tab) else { return }
        // A list read moments ago is shown as it is; re-reading it on every open is what
        // made a tab visibly refill while the panel was opening.
        if catalogs[tab] != nil, let t = catalogReadAt[tab], Date().timeIntervalSince(t) < Self.catalogFresh { return }
        let previous = catalogs[tab]
        catalogReading.insert(tab)
        catalogProgress.send(tab)
        DispatchQueue.global(qos: .userInitiated).async {
            let t0 = Date()
            let groups = read()
            // Both snapshots are immutable here. Walking thousands of rows costs more than the handoff.
            let changed = previous.map(SystemGroup.signatureOfAll) != SystemGroup.signatureOfAll(groups)
            dlog("catalog \(tab) read in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            DispatchQueue.main.async {
                MainWatch.timed("list landed: \(tab)") {
                    self.landCatalog(tab, groups, changed: changed)
                }
            }
        }
    }

    // Readers see the new rows immediately. Pages already on screen share one notice per frame.
    func landCatalog(_ tab: String, _ groups: [SystemGroup], changed: Bool) {
        if changed || catalogs[tab] == nil {
            catalogs[tab] = groups
            catalogVersions[tab, default: 0] += 1
            if changedLists.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
                    guard let self else { return }
                    let tabs = self.changedLists
                    self.changedLists.removeAll()
                    self.catalogChanges.send(tabs)
                }
            }
            changedLists.insert(tab)
        }
        catalogReadAt[tab] = Date()
        catalogReading.remove(tab)
        catalogProgress.send(tab)
    }
    /// How long a list tab counts as fresh after it is read.
    static let catalogFresh: TimeInterval = 20
    private(set) var catalogReadAt: [String: Date] = [:]
    /// The refresh button asks for a real re-read, fresh or not.
    func expireCatalog(_ tab: String) { catalogReadAt[tab] = nil }
    /// Flip a system switch now and back at a time; cancel keeps the current
    /// state, endNow flips it back at once. The bar owns the timers.
    var startSystemTimer: (_ key: String, _ until: Date) -> Void = { _, _ in }
    var cancelSystemTimer: (_ key: String) -> Void = { _ in }
    var endSystemTimerNow: (_ key: String) -> Void = { _ in }
    private var liveRoots: [String] = []
    /// A directory's repo root never changes while the app runs, and each
    /// lookup is a process, so each directory is resolved once.
    private var rootCache: [String: String] = [:]
    private var rootMisses: Set<String> = []
    private let queue = DispatchQueue(label: "policy.store", qos: .userInitiated)

    /// Every scope the picker offers: everywhere, then each repo with an
    /// override or a live session, by name.
    var scopes: [PolicyScope] {
        let roots = Set(projects + liveRoots)
        return [.global] + roots.sorted { ($0 as NSString).lastPathComponent.lowercased() < ($1 as NSString).lastPathComponent.lowercased() }
            .map { .project($0) }
    }

    /// Policies shown for the current scope. A repo scope shows only the
    /// policies that take a per-repo override.
    var visibleItems: [PolicyItem] {
        if case .project = scope { return items.filter { $0.projectScoped } }
        return items
    }

    /// Every policy as it stands everywhere, whatever repository Permissions is looking at.
    var everywhere: [PolicyItem] {
        guard case .project = scope else { return items }
        return items.map { i in
            guard i.source == "project" || i.snooze?.scope == "project" else { return i }
            return PolicyItem(key: i.key, label: i.label, group: i.group, help: i.help, kind: i.kind, value: i.globalValue ?? i.defaultValue,
                              defaultValue: i.defaultValue, source: i.globalValue == nil ? "default" : "global", globalValue: i.globalValue,
                              projectValue: nil, projectScoped: i.projectScoped, snooze: i.snooze?.scope == "project" ? nil : i.snooze)
        }
    }

    var groups: [(name: String, items: [PolicyItem])] {
        var order: [String] = []
        var byGroup: [String: [PolicyItem]] = [:]
        for i in visibleItems {
            if byGroup[i.group] == nil { order.append(i.group) }
            byGroup[i.group, default: []].append(i)
        }
        return order.map { ($0, byGroup[$0]!) }
    }

    /// keepError holds on to a write's refusal message through the reload
    /// that follows it, so the owner sees why a change did not stick.
    func reload(keepError: Bool = false, completion: (() -> Void)? = nil) {
        // One read runs at a time. A request made while it runs waits for a second read that starts after the
        // request, so its completion still sees values newer than the call, and a burst of writes costs two reads.
        if reloadRunning {
            var next = reloadAgain ?? (keepError: false, waiters: [])
            next.keepError = next.keepError || keepError
            if let c = completion { next.waiters.append(c) }
            reloadAgain = next
            return
        }
        startReload(keepError: keepError, waiters: completion.map { [$0] } ?? [])
    }

    /// A read of the store is on its way; the drive and the tests wait on this, not on `loading`.
    var reloading: Bool { reloadRunning }
    private var reloadRunning = false
    private var reloadAgain: (keepError: Bool, waiters: [() -> Void])?

    private func startReload(keepError: Bool, waiters: [() -> Void]) {
        let scope = self.scope
        reloadRunning = true
        // "Reading" is drawn only where there is nothing else to show, so a re-read of rows already on screen is not a change
        if items.isEmpty || loadedScope != scope, !loading { loading = true }
        let unresolved = Set(liveDirs()).subtracting(rootCache.keys).subtracting(rootMisses)
        queue.async { [weak self] in
            // Values first, so the rows are current before the scope list is.
            let r = PolicyCLI.load(scope)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.reloadRunning = false
                self.applyLoaded(r, for: scope, keepError: keepError)
                waiters.forEach { $0() }
                if let n = self.reloadAgain {
                    self.reloadAgain = nil
                    self.startReload(keepError: n.keepError, waiters: n.waiters)
                }
            }
            guard !unresolved.isEmpty else { return }
            var found: [String: String] = [:], missed: [String] = []
            for d in unresolved {
                if let root = PolicyCLI.root(of: d) { found[d] = root } else { missed.append(d) }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.rootCache.merge(found) { a, _ in a }
                self.rootMisses.formUnion(missed)
                self.liveRoots = Array(Set(self.liveDirs().compactMap { self.rootCache[$0] }))
                self.objectWillChange.send()
            }
        }
    }

    /// Take a finished read of the store. A failed read keeps the rows already
    /// shown (they are only stale), unless they were read for another scope, which
    /// would show one repository's values under another's name.
    func applyLoaded(_ r: (items: [PolicyItem], projects: [String], error: String?), for scope: PolicyScope, keepError: Bool = false) {
        // Every assignment below is made only when it changes something: a published property that is set
        // to the value it already holds still redraws everything watching the store. What did change is
        // named for the stall log.
        var changed: [String] = []
        if loading { loading = false; changed.append("loading") }
        if r.error == nil {
            if items != r.items { items = r.items; changed.append("items") }
            if projects != r.projects { projects = r.projects; changed.append("projects") }
            if loadedScope != scope { loadedScope = scope; changed.append("scope") }
            loadedAt = Date()
        } else if loadedScope != scope, !items.isEmpty {
            items = []; changed.append("items cleared")
        }
        if !keepError || r.error != nil, error != r.error { error = r.error; changed.append("error") }
        // Countdowns read in whole minutes, so the clock moves the screen once a minute at most.
        let t = Date()
        if Int(t.timeIntervalSince1970 / 60) != Int(now.timeIntervalSince1970 / 60) { now = t; changed.append("clock") }
        readCount += 1
        MainWatch.mark(changed.isEmpty ? "policy rows landed, none changed" : "policy rows landed, changed: " + changed.joined(separator: " "))
    }

    /// How many reads have landed; a test waits for it to grow instead of for a clock that no longer moves each read.
    private(set) var readCount = 0

    /// Changes sent to pol.sh and not yet confirmed, by policy key. A value
    /// here is what the row shows until the store confirms or refuses it.
    @Published private(set) var pending: [String: PendingChange<PolicyValue?>] = [:]
    /// The last refusal per policy key, shown under that row until dismissed
    /// or until a later change to the same row succeeds.
    @Published var failures: [String: String] = [:]
    /// The last args per key, so Retry can resend exactly what failed.
    private var lastArgs: [String: [String]] = [:]

    /// A change made now, on this row, is the latest word on it: whatever was waiting out its pause is dropped.
    private func write(_ key: String, _ args: [String], showing value: PolicyValue? = nil) {
        dropHeld(key)
        send(key, args, showing: value)
    }

    /// A timer on a row builds on the value under it: a number still waiting is written first, and neither the
    /// timer nor that number is skipped as out of date.
    private func writeTimer(_ key: String, _ args: [String]) {
        release(key)
        send(key, args, showing: pending[key]?.target ?? nil, always: true)
    }

    /// Writes made on a key, counting from one: the queue skips a write a newer one has already replaced,
    /// so a change made while an earlier one is still running is the one that ends up stored.
    private var generation: [String: Int] = [:]
    private let generationLock = NSLock()
    /// Writes on a key that have been asked for and have not finished (a skipped one counts until it is passed).
    private var outstanding: [String: Int] = [:]

    private func send(_ key: String, _ args: [String], showing value: PolicyValue?, always: Bool = false) {
        busyKey = key
        pending[key] = PendingChange(target: value, since: pending[key]?.since ?? Date())
        lastArgs[key] = args
        outstanding[key, default: 0] += 1
        generationLock.lock()
        let mine = (generation[key] ?? 0) + (always ? 0 : 1)
        generation[key] = mine
        generationLock.unlock()
        queue.async { [weak self] in
            guard let self = self else { return }
            self.generationLock.lock()
            let stillLatest = always || self.generation[key] == mine
            self.generationLock.unlock()
            // A write a newer one has replaced is not sent; the newer one is behind it in this queue.
            let r = stillLatest ? PolicyCLI.run(args) : nil
            DispatchQueue.main.async { self.finished(key, r) }
        }
    }

    private func finished(_ key: String, _ r: (out: String, err: String, code: Int32)?) {
        outstanding[key, default: 1] -= 1
        // Only the last write on a key speaks for it; an earlier one it replaced has nothing left to say.
        guard outstanding[key] == 0 else { return }
        outstanding[key] = nil
        if outstanding.isEmpty { busyKey = nil }
        guard let r = r else { return }
        if r.code != 0 {
            failures[key] = plainErrorText(r.err, fallback: "Could not save this change.")
            dwarn("policy write failed: \(key): \(failures[key]!)")
        } else if failures[key] != nil {
            failures[key] = nil
        }
        // The row keeps showing the asked value until the reload lands, so a successful change never
        // flicks back for a frame; a failed one drops back to the stored value the same way.
        reload { [weak self] in
            guard let self = self, self.outstanding[key] == nil, self.held[key] == nil else { return }
            self.pending[key] = nil
        }
    }

    /// Send the change that failed on this row again.
    func retry(_ key: String) {
        guard let args = lastArgs[key] else { return }
        failures[key] = nil
        write(key, args, showing: pending[key]?.target ?? nil)
    }

    // ── Changes that wait out a pause ────────────────────────────────────────
    // A slider moves through many values on its way to the one the owner means, and writing each would
    // run pol.sh for every step and redraw the panel after each. A number is therefore shown at once and
    // written once, a moment after the last step. A permission (a switch, a choice) is never held:
    // it is written the moment it is chosen.

    /// How long a number waits after its last change before it is written.
    static var pause: TimeInterval = 0.35

    private struct Held {
        let args: [String]
        let value: PolicyValue
        let work: DispatchWorkItem
    }
    private var held: [String: Held] = [:]
    private var stages: [String: StagedValue] = [:]

    /// What a row watches to show its number while that number waits to be written.
    func stage(_ key: String) -> StagedValue {
        if let s = stages[key] { return s }
        let s = StagedValue()
        stages[key] = s
        return s
    }

    /// The number a row shows: the one waiting out its pause, else the one being written, else the stored one.
    func shown(_ item: PolicyItem) -> PolicyValue {
        stages[item.key]?.value ?? (pending[item.key]?.target ?? nil) ?? item.value
    }

    /// The number a timed override goes back to: the one the owner last chose, even when it is not stored yet.
    func usual(_ key: String) -> Double? {
        guard let i = items.first(where: { $0.key == key }), case .number(let v) = shown(i) else { return nil }
        return v
    }

    /// Whether this key has a number waiting out its pause.
    func isHeld(_ key: String) -> Bool { held[key] != nil }

    private func dropHeld(_ key: String) {
        held.removeValue(forKey: key)?.work.cancel()
        if stages[key]?.value != nil { stages[key]?.value = nil }
    }

    /// Writes this number now and stops waiting on it.
    private func release(_ key: String) {
        guard let h = held.removeValue(forKey: key) else { return }
        h.work.cancel()
        send(key, h.args, showing: h.value)
        stages[key]?.value = nil
    }

    /// Writes everything still waiting out its pause, now. The panel closing, a new scope and a timed override all call it.
    func flushHeld() {
        for key in Array(held.keys) { release(key) }
    }

    /// The same, for quitting: waits for the writes to finish, because nothing runs after the app has gone.
    func flushHeldForQuit() {
        let jobs = held.values.map(\.args)
        held.values.forEach { $0.work.cancel() }
        held = [:]
        stages.values.forEach { $0.value = nil }
        // behind every write already queued, so the order the owner made them in is kept
        queue.sync { for args in jobs { _ = PolicyCLI.run(args) } }
    }

    func set(_ item: PolicyItem, _ value: PolicyValue) {
        let key = item.key
        let busy = held[key] != nil || pending[key] != nil
        guard busy || value != item.value || (scopeIsProject && item.source != "project") else { return }
        let args = ["set", key, value.cli] + scope.cliArgs
        guard case .slider = item.kind else {
            write(key, args, showing: value)
            return
        }
        // back at the stored value with nothing in flight: there is nothing to write
        if value == item.value, pending[key] == nil, !(scopeIsProject && item.source != "project") {
            dropHeld(key)
            return
        }
        held[key]?.work.cancel()
        let work = DispatchWorkItem { [weak self] in self?.release(key) }
        held[key] = Held(args: args, value: value, work: work)
        stage(key).value = value
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause, execute: work)
    }

    func snooze(_ item: PolicyItem, seconds: Int, then: PolicyValue) {
        let dur = seconds % 86400 == 0 ? "\(seconds / 86400)d" : "\(seconds / 60)m"
        writeTimer(item.key, ["snooze", item.key, "--for", dur, "--then", then.cli] + scope.cliArgs)
    }

    func snoozeTonight(_ item: PolicyItem, then: PolicyValue) {
        writeTimer(item.key, ["snooze", item.key, "--until", "today", "--then", then.cli] + scope.cliArgs)
    }

    /// Cancels the snooze where it lives: a repo view can show one inherited
    /// from Everywhere, and cancelling at the repo would leave it running.
    func cancelSnooze(_ item: PolicyItem) {
        let args = item.snooze?.scope == "global" ? PolicyScope.global.cliArgs : scope.cliArgs
        writeTimer(item.key, ["unsnooze", item.key] + args)
    }

    /// Uses other values everywhere until a set time, after which each goes back to its usual one.
    /// A value whose return could not be timed is put back at once, so nothing temporary is left for good.
    func startTimed(_ changes: [(key: String, new: PolicyValue, usual: PolicyValue)], until: Date, failure row: String,
                    done: @escaping (Bool) -> Void = { _ in }) {
        let end = String(Int(until.timeIntervalSince1970))
        // a number still waiting out its pause is written first, so it cannot land after the override and undo it
        flushHeld()
        writeAll(row, done: done) {
            for c in changes {
                var r = PolicyCLI.run(["set", c.key, c.new.cli, "--global"])
                guard r.code == 0 else { return r.err }
                if c.new == c.usual { continue }   // nothing to go back to
                r = PolicyCLI.run(["snooze", c.key, "--until", end, "--then", c.usual.cli, "--global"])
                guard r.code == 0 else {
                    _ = PolicyCLI.run(["set", c.key, c.usual.cli, "--global"])
                    return r.err
                }
            }
            return nil
        }
    }

    /// Ends timed values early: each goes to what it was going to return to. Setting a value also drops its timer.
    func endTimed(_ items: [PolicyItem], failure row: String) {
        let back = items.compactMap { i in i.snooze.map { (i.key, $0.then.cli) } }
        flushHeld()
        writeAll(row) {
            for (key, value) in back {
                let r = PolicyCLI.run(["set", key, value, "--global"])
                guard r.code == 0 else { return r.err }
            }
            return nil
        }
    }

    /// Stores several values everywhere behind one button, stopping at the first refusal.
    func setAll(_ values: [String: PolicyValue], failure row: String, done: @escaping (Bool) -> Void) {
        flushHeld()
        writeAll(row, done: done) {
            for (key, value) in values.sorted(by: { $0.key < $1.key }) {
                let r = PolicyCLI.run(["set", key, value.cli, "--global"])
                guard r.code == 0 else { return r.err }
            }
            return nil
        }
    }

    /// Several writes behind one button: the first complaint shows under `row`, and the rows reload after.
    /// `done` is told once the new values are on screen, so what was being tried never flicks back.
    private func writeAll(_ row: String, done: @escaping (Bool) -> Void = { _ in }, _ work: @escaping () -> String?) {
        busyKey = row
        failures[row] = nil
        queue.async { [weak self] in
            let complaint = work()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busyKey = nil
                // only a complaint is written: one button may start several of these, and a later success must not hide it
                if let complaint { self.failures[row] = plainErrorText(complaint, fallback: "Could not save this change.") }
                self.reload { done(complaint == nil) }
            }
        }
    }

    /// Remove this scope's own value, so the policy falls back to the next level.
    func reset(_ item: PolicyItem) {
        write(item.key, ["clear", item.key] + scope.cliArgs)
    }

    var scopeIsProject: Bool { if case .project = scope { return true }; return false }

    /// Does this row hold its own value at the current scope (so reset applies)?
    func hasOwnValue(_ item: PolicyItem) -> Bool {
        scopeIsProject ? item.source == "project" : item.globalValue != nil
    }

    /// Fill the store synchronously, for the headless snapshot and dump.
    func applyForSnapshot(items: [PolicyItem], projects: [String], error: String?) {
        self.items = items
        self.projects = projects
        self.error = error
        self.loadedScope = scope
        self.now = Date()
    }
}

// ── Plain-text rendering, for the headless probe and the dump flag ──────────

func policyDump(_ store: PolicyStore) -> String {
    var lines: [String] = []
    lines.append("scope: \(store.scope.title)")
    if let e = store.error { lines.append("error: \(e)") }
    for g in store.groups {
        lines.append("[\(g.name)]")
        for i in g.items {
            let control: String
            switch i.kind {
            case .toggle: control = "switch"
            case .segmented(let o): control = "segmented(\(o.joined(separator: "|")))"
            case .menu(let o): control = "menu(\(o.joined(separator: "|")))"
            case .slider(let lo, let hi, let st, let u): control = "slider(\(Int(lo))-\(Int(hi)) step \(Int(st))\(u))"
            case .hours: control = "hours"
            }
            var s = "  \(i.label) = \(i.value.cli) [\(i.source)] \(control)"
            if let z = i.snooze, !z.expired { s += " snooze→\(z.then.cli)@\(Int(z.until.timeIntervalSince1970))" }
            lines.append(s)
        }
    }
    return lines.joined(separator: "\n")
}

/// How bad a problem is. An error is something broken that needs action; a
/// warning is something degraded or a loose end in the configuration.
enum ProblemLevel: Int, Comparable {
    case warn, error
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

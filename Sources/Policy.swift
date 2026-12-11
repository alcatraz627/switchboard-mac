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

    /// A setting about usage windows, shown on the Usage tab under the bars it acts on
    /// instead of in the Agents list: the percentage thresholds and the switches that
    /// say whether keep-warm and the usage warning watch the 5h and weekly windows.
    static func isUsageLimit(_ item: PolicyItem) -> Bool {
        item.group == "Limits" && (item.key.hasSuffix("_pct") || item.key.hasPrefix("ops.usage_watch_"))
    }

    /// Every value this policy can take, for the snooze menu and pickers.
    var options: [PolicyValue] {
        switch kind {
        case .toggle(let on, let off): return [.text(on), .text(off)]
        case .segmented(let o), .menu(let o): return o.map { .text($0) }
        case .slider: return []
        }
    }

    /// The most named choices drawn side by side as a segmented picker anywhere in the app; more become a menu.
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

    /// Runs pol.sh with a hard time cap. Returns stdout, stderr and the exit code.
    static func run(_ args: [String], timeout: TimeInterval = 5) -> (out: String, err: String, code: Int32) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script] + args
        var env = ProcessInfo.processInfo.environment
        for k in agentMarkers { env.removeValue(forKey: k) }
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        for (k, v) in extraEnv { env[k] = v }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        guard (try? p.run()) != nil else { return ("", "could not start pol.sh", 127) }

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

// ── The store the panel observes ────────────────────────────────────────────

final class PolicyStore: ObservableObject {
    @Published var scope: PolicyScope = .global
    @Published private(set) var items: [PolicyItem] = []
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
    /// Each list tab's sections (Library, Hooks, Ledger…), by tab id.
    @Published var catalogs: [String: [SystemGroup]] = [:]
    /// What each list tab's search field holds, by tab id.
    @Published var queries: [String: String] = [:]
    /// List tabs being re-read right now; they keep showing the last read.
    @Published var catalogReading: Set<String> = []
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
        catalogReading.insert(tab)
        DispatchQueue.global(qos: .userInitiated).async {
            let t0 = Date()
            let groups = read()
            dlog("catalog \(tab) read in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            DispatchQueue.main.async {
                self.catalogs[tab] = groups
                self.catalogReadAt[tab] = Date()
                self.catalogReading.remove(tab)
            }
        }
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
        let scope = self.scope
        loading = true
        let unresolved = Set(liveDirs()).subtracting(rootCache.keys).subtracting(rootMisses)
        queue.async { [weak self] in
            // Values first, so the rows are current before the scope list is.
            let r = PolicyCLI.load(scope)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.applyLoaded(r, for: scope, keepError: keepError)
                completion?()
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
        loading = false
        if r.error == nil {
            items = r.items
            projects = r.projects
            loadedScope = scope
            loadedAt = Date()
        } else if loadedScope != scope {
            items = []
        }
        if !keepError || r.error != nil { error = r.error }
        now = Date()
    }

    /// Changes sent to pol.sh and not yet confirmed, by policy key. A value
    /// here is what the row shows until the store confirms or refuses it.
    @Published private(set) var pending: [String: PendingChange<PolicyValue?>] = [:]
    /// The last refusal per policy key, shown under that row until dismissed
    /// or until a later change to the same row succeeds.
    @Published var failures: [String: String] = [:]
    /// The last args per key, so Retry can resend exactly what failed.
    private var lastArgs: [String: [String]] = [:]

    private func write(_ key: String, _ args: [String], showing value: PolicyValue? = nil) {
        busyKey = key
        pending[key] = PendingChange(target: value, since: Date())
        lastArgs[key] = args
        queue.async { [weak self] in
            let r = PolicyCLI.run(args)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busyKey = nil
                if r.code != 0 {
                    self.failures[key] = plainErrorText(r.err, fallback: "Could not save this change.")
                    dwarn("policy write failed: \(key): \(self.failures[key]!)")
                } else {
                    self.failures[key] = nil
                }
                // The row keeps showing the asked value until the reload lands,
                // so a successful change never flicks back for a frame.
                self.reload { self.pending[key] = nil }
            }
        }
    }

    /// Send the change that failed on this row again.
    func retry(_ key: String) {
        guard let args = lastArgs[key] else { return }
        failures[key] = nil
        write(key, args, showing: pending[key]?.target ?? nil)
    }

    func set(_ item: PolicyItem, _ value: PolicyValue) {
        guard value != item.value || (scopeIsProject && item.source != "project") else { return }
        write(item.key, ["set", item.key, value.cli] + scope.cliArgs, showing: value)
    }

    func snooze(_ item: PolicyItem, seconds: Int, then: PolicyValue) {
        let dur = seconds % 86400 == 0 ? "\(seconds / 86400)d" : "\(seconds / 60)m"
        write(item.key, ["snooze", item.key, "--for", dur, "--then", then.cli] + scope.cliArgs)
    }

    func snoozeTonight(_ item: PolicyItem, then: PolicyValue) {
        write(item.key, ["snooze", item.key, "--until", "today", "--then", then.cli] + scope.cliArgs)
    }

    /// Cancels the snooze where it lives: a repo view can show one inherited
    /// from Everywhere, and cancelling at the repo would leave it running.
    func cancelSnooze(_ item: PolicyItem) {
        let args = item.snooze?.scope == "global" ? PolicyScope.global.cliArgs : scope.cliArgs
        write(item.key, ["unsnooze", item.key] + args)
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

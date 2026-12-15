// SmoothDrive.swift
// Measures how long the panel keeps the main thread busy. It builds the real panel
// in a window nobody can see, fills it with the owner's real rows, then does what a
// person does (open it, visit every tab, drag a slider, press five switches) while a
// background refresh lands on top, and writes down every stretch where the main
// thread could not have answered a click. Writes go to a scratch policy store.

import AppKit
import Foundation
import SwiftUI

final class SmoothDrive {
    private let out: String
    private let run: Int
    private let label: String
    private var window: NSWindow!
    private var host: NSHostingController<AnyView>!
    private var store: PolicyStore!
    private var concerns: [SwitchboardConcern] = []
    private var results: [[String: Any]] = []
    private var current: Action?
    private let holdFloor: TimeInterval = 0.016

    private final class Action {
        let name: String
        var holds: [MainWatch.Hold] = []
        var bodyMs = 0.0
        var extra: [String: Any] = [:]
        init(_ name: String) { self.name = name }
    }

    init(out: String, run: Int, label: String) { self.out = out; self.run = run; self.label = label }

    private func fail(_ why: String) -> Never { print("FAIL \(why)"); exit(1) }

    /// Builds everything and reads the real rows. Runs at the top level, before the run loop starts,
    /// because it waits on work that only a free main queue can deliver.
    func prepare() {
        let env = ProcessInfo.processInfo.environment
        guard let state = env["SWITCHBOARD_STATE"], !state.isEmpty else { fail("the drive needs a scratch state folder") }
        guard env["SWITCHBOARD_LOG_DIR"].map({ !$0.isEmpty }) == true else { fail("the drive needs a scratch log folder") }
        guard let pol = env["SMOOTH_POL_ROOT"], !pol.isEmpty,
              URL(fileURLWithPath: pol).standardizedFileURL.path != URL(fileURLWithPath: NSHomeDirectory() + "/.claude/policy").standardizedFileURL.path
        else { fail("the drive needs a scratch policy folder that is not the owner's") }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        // the scratch store starts as a read-only copy of the owner's registry and values, fresh each run
        let fm = FileManager.default, real = NSHomeDirectory() + "/.claude/policy"
        try? fm.createDirectory(atPath: pol, withIntermediateDirectories: true)
        for f in ["registry.json", "policy.json"] {
            try? fm.removeItem(atPath: pol + "/" + f)
            do { try fm.copyItem(atPath: real + "/" + f, toPath: pol + "/" + f) } catch { fail("could not copy \(f) into the scratch policy folder: \(error)") }
        }
        PolicyCLI.extraEnv = ["POL_ROOT": pol]
        PolicyCLI.recording = true
        MainWatch.onHold = { [weak self] h in self?.current?.holds.append(h) }
        MainWatch.start(threshold: holdFloor)

        // the same stores the panel is given, filled the way a long-running copy has them
        store = PolicyStore()
        delegate.driveStore = store
        store.requestSystemRefresh = {}
        store.liveDirs = { [] }
        let usage = UsageStore(), lights = LightsStore(), controls = ControlsStore()
        NotesStore.remindersOff = true
        NotesStore.shared.load(); NotesFixture.seed(NotesStore.shared)
        SavedStore.shared.load(); NotesFixture.seedSaved(SavedStore.shared)
        TimerStore.key = "switchboard.timers.countdowns.smooth"
        AppDefaults.store.removeObject(forKey: TimerStore.key)
        TimerStore.shared.add(label: "Tea", color: "green", fireAt: Date().addingTimeInterval(245))
        TimerStore.shared.add(label: "Stand-up", color: "purple", fireAt: Date().addingTimeInterval(1800))
        lights.loadForSnapshot()
        controls.load(devices: false)
        usage.reload()
        concerns = SwitchboardConcerns.all(policy: store, usage: usage, lights: lights, controls: controls)
        // a tab that would reach the network or ask macOS for permission is read as a snapshot reads it
        for i in concerns.indices where ["home", "controls"].contains(concerns[i].id) { concerns[i].refresh = {} }

        store.reload()
        for (tab, read) in catalogReaders { store.reloadCatalog(tab, read) }
        store.setNeeds(NeedsYou.items()) {}
        // the real probes, once: this is the machine's own data, read only
        _ = delegate.panelSystemGroupsFresh()
        delegate.refreshPanel()
        pump(until: { !self.store.reloading && self.store.catalogReading.isEmpty }, max: 60)
        pump(until: { false }, max: 0.5)

        let root = ScaledRoot { PolicyPanel(concerns: concerns, store: store) }.panelSurface()
        host = NSHostingController(rootView: AnyView(root))
        host.sizingOptions = [.preferredContentSize]
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: PT.width, height: PT.maxHeight + 170),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = host
        window.setContentSize(NSSize(width: PT.width, height: PT.maxHeight + 170))
        Front.show(window)
        host.view.layoutSubtreeIfNeeded()
        pump(until: { false }, max: 1.0)

        guard Front.seen.isEmpty else { fail("a window is on screen: \(Front.seen.map(\.className))") }
        let rows = (store.systemGroups + store.remoteGroups + store.tailscaleGroups + store.needGroups).reduce(0) { $0 + $1.rows.count }
            + store.catalogs.values.flatMap { $0 }.reduce(0) { $0 + $1.rows.count } + store.items.count
        print("data: \(store.items.count) policy rows, \(rows) rows in all, tabs \(shownTabs.map(\.id).joined(separator: ","))")
        if let e = store.error { print("policy store error: \(e)") }
    }

    /// Starts the steps once the app's run loop is going.
    func begin() {
        // SMOOTH_SAMPLE=<seconds> has the system's sampler record what the main thread runs, to read what the unnamed time is
        if let secs = ProcessInfo.processInfo.environment["SMOOTH_SAMPLE"], let file = ProcessInfo.processInfo.environment["SMOOTH_SAMPLE_FILE"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            p.arguments = [String(getpid()), secs, "-file", file]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
        plan()
        next(0)
    }

    /// A run with no background refresh lands on the actions, to tell what an action costs by itself.
    private let withRefresh = ProcessInfo.processInfo.environment["SMOOTH_NO_REFRESH"] == nil

    // ── what a person does ──

    private var shownTabs: [SwitchboardConcern] {
        concerns.filter { $0.isShown() && !store.hiddenTabs.contains($0.id) && $0.id != "settings" }
    }

    private var steps: [(String, () -> Void, TimeInterval)] = []
    private func add(_ name: String, settle: TimeInterval = 0.8, _ body: @escaping () -> Void) { steps.append((name, body, settle)) }

    private func openTab(_ id: String) {
        guard let c = concerns.first(where: { $0.id == id }) else { return }
        MainWatch.mark("tab switch: \(c.id)")
        AppDefaults.store.set(c.id, forKey: PolicyPanel.tabKey)
        Visibility.rememberTab(c.id)
        MainWatch.timed("refresh: \(c.id)") { c.refresh() }
    }

    private func plan() {
        // the slider sits on the Claude tab and is written as it moves; the switches are Permissions' own
        let slider = store.items.first { $0.key == "ops.fable_warn_pct" }
        let switches = store.items.filter { if case .toggle = $0.kind { return !PolicyItem.isUsageLimit($0) }; return false }.prefix(5).map { $0 }
        guard let slider, switches.count == 5 else { fail("the scratch store has no slider or fewer than five switches") }

        // SMOOTH_LOOP=usage,plugins opens only those tabs, twelve times over, so a sample of the run is a sample of them
        if let only = ProcessInfo.processInfo.environment["SMOOTH_LOOP"]?.split(separator: ",").map(String.init) {
            for _ in 0..<12 { for t in only { add("tab: \(t)", settle: 0.5) { [self] in openTab(t) } } }
            return
        }
        steps.append(("(setup) agents tab", { [self] in
            AppDefaults.store.set("agents", forKey: PolicyPanel.tabKey); window.orderOut(nil)
        }, 0.6))
        add("open the panel", settle: 1.5) { [self] in
            Front.show(window)
            store.reload()
            for c in concerns where !store.hiddenTabs.contains(c.id) { c.refresh() }
        }
        for c in shownTabs {
            add("tab: \(c.id)", settle: 1.5) { [self] in
                store.expireCatalog(c.id)
                openTab(c.id)
            }
        }
        // a swipe along each space's row of tabs and back, then one across the spaces, the way the wheel sends it
        for s in Visibility.spaces {
            let n = shownTabs.filter { s.tabs.contains($0.id) }.count
            guard n > 1, let first = shownTabs.first(where: { s.tabs.contains($0.id) }) else { continue }
            steps.append(("(setup) \(first.id) tab", { [self] in openTab(first.id) }, 1.2))
            add("scroll the tabs: \(s.id)", settle: 1.5) { [self] in
                swipe("panel.tabs", Array(repeating: 1, count: n - 1) + Array(repeating: -1, count: n - 2))
            }
        }
        steps.append(("(setup) agents tab", { [self] in openTab("agents") }, 1.2))
        add("scroll the spaces", settle: 1.5) { [self] in
            let n = Visibility.spaces.count
            swipe("panel.spaces", Array(repeating: 1, count: n - 1) + Array(repeating: -1, count: n - 2))
        }
        steps.append(("(setup) usage tab", { [self] in openTab("usage") }, 0.8))
        add("slider: 30 steps", settle: 1.0) { [self] in
            guard case .slider(let lo, let hi, _, _) = slider.kind else { return }
            current?.extra["slider"] = slider.key
            let first = lo + (hi - lo) * 0.2, step = (hi - lo) * 0.6 / 30
            var last = first
            for i in 0..<30 {
                let value = (first + step * Double(i + 1)).rounded()
                last = value
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.012) { [self] in
                    let live = store.items.first { $0.key == slider.key } ?? slider
                    store.set(live, .number(value))
                }
            }
            current?.extra["last_value"] = last
        }
        steps.append(("(setup) agents tab", { [self] in openTab("agents") }, 0.8))
        add("five switches, quickly", settle: 1.0) { [self] in
            for (i, s) in switches.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.06) { [self] in
                    let live = store.items.first { $0.key == s.key } ?? s
                    if case .toggle(let on, let off) = live.kind { store.set(live, .text(live.value == .text(on) ? off : on)) }
                }
            }
        }
        steps.append(("(setup) machine tab", { [self] in openTab("system") }, 1.5))
        add("a refresh lands: machine tab", settle: 0.8) {}
        steps.append(("(setup) runtime tab", { [self] in openTab("runtime") }, 1.5))
        add("a refresh lands: runtime tab", settle: 0.8) {}
        steps.append(("(setup) agents tab", { [self] in openTab("agents") }, 0.8))
        add("a refresh lands: agents tab", settle: 0.8) {}
    }

    /// Steps a row of tabs through the panel's own scroll path, one step every 50 ms.
    private func swipe(_ place: String, _ by: [Int]) {
        for (i, step) in by.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) {
                NotificationCenter.default.post(name: ScrollTargets.stepped, object: ScrollTargets.space + "|" + place, userInfo: ["step": step])
            }
        }
    }

    // ── machinery ──

    private func next(_ i: Int) {
        guard i < steps.count else { finish(); return }
        let (name, body, settle) = steps[i]
        let measured = !name.hasPrefix("(setup)")
        let a = Action(name)
        if measured {
            current = a
            PolicyCLI.forgetSent()
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        body()
        a.bodyMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        // the background refresh that lands while the person is mid-action: the timer's re-read and a machine snapshot's rows
        if measured, withRefresh {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [self] in
                MainWatch.mark("background refresh")
                store.reload()
                delegate.refreshPanel()
            }
        }
        let began = Date()
        func quiet() -> Bool {
            store.pending.isEmpty && store.busyKey == nil && !store.reloading && store.catalogReading.isEmpty
        }
        func wait() {
            let elapsed = Date().timeIntervalSince(began)
            if elapsed < settle || (!quiet() && elapsed < 12) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { wait() }
                return
            }
            // one more beat so the last redraw is inside the window
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                if measured { close(a, settledAfter: elapsed) }
                next(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { wait() }
    }

    private func close(_ a: Action, settledAfter: TimeInterval) {
        current = nil
        let holds = a.holds
        let longest = holds.map(\.ms).max() ?? 0
        let total = holds.reduce(0) { $0 + $1.ms }
        let writes = PolicyCLI.sent.filter { ["set", "snooze", "unsnooze", "clear"].contains($0.first ?? "") }
        var row: [String: Any] = [
            "action": a.name, "longest_ms": longest.rounded(), "total_ms": total.rounded(), "holds": holds.count,
            "holds_over_50": holds.filter { $0.ms > 50 }.count,
            "body_ms": a.bodyMs.rounded(), "settled_s": (settledAfter * 10).rounded() / 10,
            "pol_writes": writes.map { $0.joined(separator: " ") },
            "detail": holds.sorted { $0.ms > $1.ms }.prefix(8).map { ["ms": $0.ms.rounded(), "what": $0.marks] as [String: Any] },
        ]
        for (k, v) in a.extra { row[k] = v }
        if a.name.hasPrefix("slider") { row["stored_after"] = stored(a.extra["slider"] as? String) }
        results.append(row)
        print(String(format: "%-34@ longest %4.0f ms  held %5.0f ms in %2d  over 50: %d  writes: %d", a.name as NSString, longest, total, holds.count,
                     holds.filter { $0.ms > 50 }.count, writes.count))
        if run == 1, a.name.hasPrefix("tab: ") || a.name == "open the panel" { picture(a.name) }
    }

    private func stored(_ key: String?) -> Any {
        guard let key else { return NSNull() }
        return PolicyCLI.run(["get", key]).out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func picture(_ name: String) {
        guard let v = window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        let file = name.replacingOccurrences(of: ": ", with: "-").replacingOccurrences(of: " ", with: "-")
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/drive-\(label)-\(file).png"))
    }

    private func finish() {
        let doc: [String: Any] = ["label": label, "run": run, "floor_ms": holdFloor * 1000, "actions": results]
        if let d = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: URL(fileURLWithPath: "\(out)/\(label)-run\(run).json"))
        }
        exit(0)
    }

    /// Lets the run loop go on while something happens elsewhere.
    private func pump(until done: () -> Bool, max: TimeInterval) {
        let end = Date().addingTimeInterval(max)
        while !done() && Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }
}

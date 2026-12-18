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
    /// Both drives mount the same live tab tree. Each supplies its own readers.
    static func panel(_ concerns: [SwitchboardConcern], store: PolicyStore, heights: TabHeights = TabHeights()) -> some View {
        ScaledRoot { PolicyPanel(concerns: concerns, store: store, heights: heights) }.panelSurface()
    }

    private let out: String
    private let run: Int
    private let label: String
    private var window: NSWindow!
    private var host: NSHostingController<AnyView>!
    private var store: PolicyStore!
    private var concerns: [SwitchboardConcern] = []
    private let heights: TabHeights = {
        let env = ProcessInfo.processInfo.environment
        if env["SMOOTH_FIXTURE"] != nil, let ms = env["SMOOTH_FALLBACK_MS"].flatMap(Double.init), (0...400).contains(ms) {
            return TabHeights(fallbackDelay: ms / 1000)
        }
        return TabHeights()
    }()
    private let fixture = ProcessInfo.processInfo.environment["SMOOTH_FIXTURE"] != nil
    private let loopTabs = ProcessInfo.processInfo.environment["SMOOTH_LOOP"]?.split(separator: ",").map(String.init)
    private var results: [[String: Any]] = []
    private var current: Action?
    private var commitObserver: CFRunLoopObserver?
    private var resizeObserver: NSObjectProtocol?
    private let holdFloor: TimeInterval = 0.016

    /// How much this thread has worked so far: instructions, and milliseconds on a processor. Unlike a
    /// stopwatch, neither counts the time other programs took, so two builds compare fairly on a busy Mac.
    private enum Work {
        private typealias Read = @convention(c) (UInt32, UnsafeMutableRawPointer, Int) -> Int32
        private static let read: Read? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "thread_selfcounts").map { unsafeBitCast($0, to: Read.self) }
        static func now() -> (millions: Double, ms: Double) {
            var counts: [UInt64] = [0, 0]
            let known = counts.withUnsafeMutableBytes { read?(1, $0.baseAddress!, $0.count) } == 0
            return (known ? Double(counts[0]) / 1e6 : 0, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6)
        }
    }

    private final class Action {
        let name: String
        let before = Work.now()
        var workShown: Double?
        var holds: [MainWatch.Hold] = []
        var bodyMs = 0.0
        var extra: [String: Any] = [:]
        let start = ProcessInfo.processInfo.systemUptime
        let tab: String?
        var shownAt: Double?
        var sizes: [Double] = []
        var frames: [Double] = []
        init(_ name: String) {
            self.name = name
            tab = name.hasPrefix("tab: ") ? String(name.dropFirst(5)) : nil
        }
    }

    init(out: String, run: Int, label: String) { self.out = out; self.run = run; self.label = label }

    private func fail(_ why: String) -> Never { print("FAIL \(why)"); exit(1) }

    /// Builds everything and reads the real rows. Runs at the top level, before the run loop starts,
    /// because it waits on work that only a free main queue can deliver.
    func prepare() {
        let env = ProcessInfo.processInfo.environment
        guard let state = env["SWITCHBOARD_STATE"], !state.isEmpty else { fail("the drive needs a scratch state folder") }
        guard env["SWITCHBOARD_LOG_DIR"].map({ !$0.isEmpty }) == true else { fail("the drive needs a scratch log folder") }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        MainWatch.onHold = { [weak self] h in self?.current?.holds.append(h) }
        MainWatch.start(threshold: holdFloor)

        if fixture {
            prepareFixture()
            mount()
            return
        }
        guard let pol = env["SMOOTH_POL_ROOT"], !pol.isEmpty,
              URL(fileURLWithPath: pol).standardizedFileURL.path != URL(fileURLWithPath: NSHomeDirectory() + "/.claude/policy").standardizedFileURL.path
        else { fail("the drive needs a scratch policy folder that is not the owner's") }
        // the scratch store starts as a read-only copy of the owner's registry and values, fresh each run
        let fm = FileManager.default, real = NSHomeDirectory() + "/.claude/policy"
        try? fm.createDirectory(atPath: pol, withIntermediateDirectories: true)
        for f in ["registry.json", "policy.json"] {
            try? fm.removeItem(atPath: pol + "/" + f)
            do { try fm.copyItem(atPath: real + "/" + f, toPath: pol + "/" + f) } catch { fail("could not copy \(f) into the scratch policy folder: \(error)") }
        }
        PolicyCLI.extraEnv = ["POL_ROOT": pol]
        PolicyCLI.recording = true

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

        mount()
    }

    private func mount() {
        let root = Self.panel(concerns, store: store, heights: heights)
        host = NSHostingController(rootView: AnyView(root))
        host.sizingOptions = [.preferredContentSize]
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: PT.width, height: PT.maxHeight + 170),
                          styleMask: [.titled], backing: .buffered, defer: false)
        if fixture || CommandLine.arguments.contains("--light") || CommandLine.arguments.contains("--dark") { window.appearance = NSAppearance(named: CommandLine.arguments.contains("--light") ? .aqua : .darkAqua) }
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

    private func prepareFixture() {
        // Fixture mode performs no discovery, and all concern refreshes retain the fixture data.
        PolicyCLI.script = "/dev/null"
        store = PolicyStore()
        store.applyForSnapshot(items: [], projects: [], error: nil)
        if let hidden = ProcessInfo.processInfo.environment["SMOOTH_HIDE_TABS"] {
            store.hiddenTabs = Set(hidden.split(separator: ",").map(String.init))
        }
        let lights = LightsStore()
        let defaults = ["system": 28, "home": 7, "tailscale": 9, "timers": 4, "runtime": 48, "schedules": 68, "ledger": 258]
        let fixtureTabs = Set(defaults.keys).union(["notes", "saved"])
        guard let loopTabs, !loopTabs.isEmpty, Set(loopTabs).isSubset(of: fixtureTabs) else {
            fail("SMOOTH_FIXTURE needs SMOOTH_LOOP using fixture tabs: \(fixtureTabs.sorted().joined(separator: ","))")
        }
        let supplied = ProcessInfo.processInfo.environment["SMOOTH_FIXTURE"] ?? ""
        let counts: [String: Int]
        if supplied.isEmpty || supplied == "1" {
            counts = defaults
        } else {
            guard let data = supplied.data(using: .utf8),
                  let parsed = try? JSONDecoder().decode([String: Int].self, from: data),
                  parsed.values.allSatisfy({ (0...2_000).contains($0) }),
                  Set(parsed.keys).isSubset(of: defaults.keys) else { fail("invalid SMOOTH_FIXTURE counts") }
            counts = defaults.merging(parsed) { _, supplied in supplied }
        }
        let now = Date()
        func groups(_ tab: String, _ titles: [String]) -> [SystemGroup] {
            let count = counts[tab, default: 0]
            return titles.enumerated().compactMap { section, title -> SystemGroup? in
                let range = (count * section / titles.count)..<(count * (section + 1) / titles.count)
                guard !range.isEmpty else { return nil }
                let rows = range.map { i -> SystemRow in
                    let active = i % 4 != 0
                    let note = tab == "schedules" ? "daily · fixture job \(i)" : "Fixture detail · recorded entry \(i + 1)"
                    var row = SystemRow(label: "\(title) item \(i + 1)", state: active ? .on(menuGreen) : .off,
                                        note: note, tip: "Details about \(title.lowercased())",
                                        labelIsName: true, key: "\(tab)-\(section)-\(i)")
                    switch tab {
                    case "runtime":
                        row.buttons = [RowButton(label: "Copy", kind: .copy("fixture \(i)"))]
                        row.phone = ["running": active, "always_on": title == "Background"]
                    case "schedules":
                        row.phone = ["next_run": Int(now.timeIntervalSince1970) + 600 + i * 450]
                        row.buttons = [RowButton(label: "Copy", kind: .copy("fixture \(i)"))]
                    case "ledger":
                        row.showsBadge = false
                        row.children = [SystemRow(label: "Detail", state: .ok, note: "Recorded fixture detail for entry \(i)")]
                    case "tailscale":
                        row.buttons = [RowButton(label: "Copy", kind: .copy("192.0.2.\(i % 250 + 1)"))]
                    default:
                        if i % 3 == 0 { row.action = {}; row.timerKey = row.id }
                    }
                    return row
                }
                return SystemGroup(title: title, rows: rows)
            }
        }
        store.systemGroups = groups("system", ["Session", "Drives", "Repos"])
            + groups("runtime", ["Pages", "Background", "Projects", "Databases", "Models"])
        store.tailscaleGroups = groups("tailscale", ["Access", "Devices", "This Mac"])
        store.systemReadOnce = true
        store.catalogs["schedules"] = groups("schedules", ["Every few minutes", "Hourly", "Daily", "Weekly", "At login"])
        store.catalogs["ledger"] = groups("ledger", ["Hot patterns", "All mistakes", "Proposals", "Checkpoints"])
        for id in ["plugins", "rules", "queue", "library"] { store.catalogs[id] = [] }
        lights.loadForDrive((0..<counts["home", default: 0]).map { i in
            ["ip": "192.0.2.\(i % 250 + 1)", "mac": "fixture-\(i)", "name": "Room \(i + 1)",
             "reachable": true, "on": i % 2 == 0, "dimming": 65, "temp": 3200]
        })
        TimerStore.key = "switchboard.timers.countdowns.smooth"
        AppDefaults.store.removeObject(forKey: TimerStore.key)
        for i in 0..<counts["timers", default: 0] {
            TimerStore.shared.add(label: "Fixture timer \(i + 1)", color: "green", fireAt: now.addingTimeInterval(Double(3_600 + i * 300)))
        }
        NotesStore.remindersOff = true
        if loopTabs.contains("notes") {
            NotesStore.shared.load()
            if NotesStore.shared.notes.isEmpty { NotesFixture.seed(NotesStore.shared) }
        }
        if loopTabs.contains("saved") {
            SavedStore.shared.load()
            NotesFixture.seedSaved(SavedStore.shared)
        }
        concerns = SwitchboardConcerns.all(policy: store, usage: UsageStore(), lights: lights,
                                          controls: ControlsStore(), includeUninstalled: true)
        for i in concerns.indices { concerns[i].refresh = {} }
        AppDefaults.store.set("agents", forKey: PolicyPanel.tabKey)
        print("fixture rows: \(counts.sorted { $0.key < $1.key })")
    }

    /// Starts the steps once the app's run loop is going.
    func begin() {
        // Observe after AppKit's layout/display pass, even on turns below MainWatch's hold floor.
        commitObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 3_000_002) { [weak self] _, _ in
            self?.sampleStage()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), commitObserver, .commonModes)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { [weak self] _ in
            guard let self, let action = self.current, action.tab != nil else { return }
            let height = self.window.frame.height
            if action.frames.last != height { action.frames.append(height) }
        }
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

    /// SMOOTH_SCROLL="<tab>:<y>,<y>" opens the tab, scrolls its list to each offset, writes a picture and
    /// prints the plates standing at the top, so the pinning of section headings can be read from a still.
    private func scrollPlan(_ spec: String) {
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, concerns.contains(where: { $0.id == parts[0] }) else { fail("the scroll plan needs a shown tab and offsets") }
        let tab = parts[0]
        // the tab is opened, left for each SMOOTH_VIA tab and opened again, so the list is reached the way a person returns to it
        if ProcessInfo.processInfo.environment["SMOOTH_VIA"] != nil {
            steps.append(("(setup) \(tab) tab first", { [self] in openTab(tab) }, 2.0))
        }
        // SMOOTH_UNFOLD=1 opens every section of the tab for the picture, in memory only
        if ProcessInfo.processInfo.environment["SMOOTH_UNFOLD"] != nil {
            for g in store.catalogs[tab] ?? [] { FoldMemory.shared.preview(FoldMemory.key(tab, g.title), folded: false) }
        }
        for via in (ProcessInfo.processInfo.environment["SMOOTH_VIA"] ?? "").split(separator: ",").map(String.init) {
            steps.append(("(setup) \(via) tab", { [self] in openTab(via) }, 2.0))
        }
        steps.append(("(setup) \(tab) tab", { [self] in openTab(tab) }, 2.5))
        for y in parts[1].split(separator: ",").compactMap({ Double($0) }) {
            steps.append(("(setup) scroll \(tab) to \(Int(y))", { [self] in
                guard let scroll = Self.listScroll(in: host.view) else { print("scroll \(tab) \(Int(y)): no list scroll view"); return }
                let clip = scroll.contentView
                let doc = scroll.documentView?.frame.height ?? 0
                clip.scroll(to: NSPoint(x: 0, y: max(0, min(CGFloat(y), doc - clip.bounds.height))))
                scroll.reflectScrolledClipView(clip)
            }, 0.8))
            steps.append(("(setup) picture \(tab) \(Int(y))", { [self] in
                let name = "scroll-\(label)-\(tab)-\(Int(y))"
                let scroll = Self.listScroll(in: host.view)
                let plates = scroll?.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden } ?? []
                var markers: [String] = []
                func find(_ v: NSView) { if let m = v as? BoardAttachment.Marker { markers.append(m.stack?.state ?? "no stack") }; v.subviews.forEach(find) }
                find(host.view)
                print("\(name): stacks \(markers)")
                print("\(name): list \(Int(scroll?.documentView?.frame.height ?? 0)) tall, top \(Int(scroll?.contentView.bounds.minY ?? -1)), \(plates.count) plate(s) pinned: \(plates.map { $0.toolTip ?? "?" }.joined(separator: " | "))")
                picture(name)
            }, 0.3))
        }
    }

    /// The tallest scroll view under a view: the list a tab scrolls.
    static func listScroll(in view: NSView) -> NSScrollView? {
        var best: NSScrollView?
        func walk(_ v: NSView) {
            if let s = v as? NSScrollView, !s.isHidden, let d = s.documentView, d.frame.height > s.contentView.bounds.height,
               d.frame.height > (best?.documentView?.frame.height ?? 0) { best = s }
            v.subviews.forEach(walk)
        }
        walk(view)
        return best
    }

    private func plan() {
        if let spec = ProcessInfo.processInfo.environment["SMOOTH_SCROLL"] { scrollPlan(spec); return }
        // SMOOTH_ROWS=appetite:lean-fable,lean-opus opens the tab, then opens and closes each row three times over
        if let spec = ProcessInfo.processInfo.environment["SMOOTH_ROWS"] {
            let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, concerns.contains(where: { $0.id == parts[0] }) else { fail("SMOOTH_ROWS needs a shown tab and rows") }
            steps.append(("(setup) \(parts[0]) tab", { [self] in openTab(parts[0]) }, 3.0))
            for _ in 0..<3 {
                for key in parts[1].split(separator: ",").map(String.init) {
                    for verb in ["open", "close"] {
                        add("\(verb) \(key)", settle: 0.6) { [self] in
                            guard let row = KeyRows.forSpace(ScrollTargets.space).rows[key]?.actions.primary else { fail("no row \(key) on \(parts[0])") }
                            row()
                        }
                    }
                }
            }
            return
        }
        // SMOOTH_LOOP=usage,plugins opens only those tabs, twelve times over, so a sample of the run is a sample of them
        if let only = loopTabs {
            let repeats = ProcessInfo.processInfo.environment["SMOOTH_REPEAT"].flatMap(Int.init) ?? 12
            let settle: TimeInterval = fixture && ProcessInfo.processInfo.environment["SMOOTH_FALLBACK_MS"] != nil ? 1.5 : 0.5
            guard repeats > 0, only.allSatisfy({ id in concerns.contains { $0.id == id } }) else { fail("invalid SMOOTH_LOOP or SMOOTH_REPEAT") }
            for _ in 0..<repeats { for t in only { add("tab: \(t)", settle: settle) { [self] in openTab(t) } } }
            return
        }
        // the slider sits on the Claude tab and is written as it moves; the switches are Permissions' own
        let slider = store.items.first { $0.key == "ops.fable_warn_pct" }
        let switches = store.items.filter { if case .toggle = $0.kind { return !PolicyItem.isUsageLimit($0) }; return false }.prefix(5).map { $0 }
        guard let slider, switches.count == 5 else { fail("the scratch store has no slider or fewer than five switches") }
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
            if a.tab != nil {
                a.sizes = [host.preferredContentSize.height]
                a.frames = [window.frame.height]
            }
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        body()
        a.bodyMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        // the background refresh that lands while the person is mid-action: the timer's re-read and a machine snapshot's rows
        if measured, withRefresh, !fixture {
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

    private func sampleStage() {
        guard let a = current, let tab = a.tab else { return }
        if heights.visible == tab, a.shownAt == nil {
            a.shownAt = (ProcessInfo.processInfo.systemUptime - a.start) * 1000
            a.workShown = Work.now().millions - a.before.millions
        }
        let height = host.preferredContentSize.height
        if a.sizes.last != height { a.sizes.append(height) }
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
        let work = Work.now()
        row["work_m"] = (work.millions - a.before.millions).rounded()
        row["cpu_ms"] = (work.ms - a.before.ms).rounded()
        if let w = a.workShown { row["work_shown_m"] = w.rounded() }
        for (k, v) in a.extra { row[k] = v }
        if let shown = a.shownAt { row["shown_ms"] = shown }
        if !a.sizes.isEmpty { row["preferred_heights"] = a.sizes }
        if !a.frames.isEmpty { row["window_heights"] = a.frames }
        if a.name.hasPrefix("slider") { row["stored_after"] = stored(a.extra["slider"] as? String) }
        results.append(row)
        print(String(format: "%-34@ longest %4.0f ms  held %5.0f ms in %2d  over 50: %d  writes: %d", a.name as NSString, longest, total, holds.count,
                     holds.filter { $0.ms > 50 }.count, writes.count))
        if run == 1, ProcessInfo.processInfo.environment["SMOOTH_NO_PICTURES"] == nil,
           a.name.hasPrefix("tab: ") || a.name == "open the panel" { picture(a.name) }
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
        guard Front.seen.isEmpty else { fail("a window became visible during the drive") }
        if let commitObserver { CFRunLoopRemoveObserver(CFRunLoopGetMain(), commitObserver, .commonModes) }
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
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

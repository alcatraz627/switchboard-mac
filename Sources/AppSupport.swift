// AppSupport.swift
// Where Switchboard finds things: its own helpers and state, the log, the
// Claude sessions running right now, and the optional tools it can drive when
// they are installed. Nothing here assumes a particular machine.

import AppKit
import Foundation

// ── The app's own files ─────────────────────────────────────────────────────

enum AppPaths {
    static let home = NSHomeDirectory()

    /// The Python helpers ship inside the bundle (Contents/Resources/lib).
    /// $SWITCHBOARD_LIB overrides it, which is how tests run a helper from the
    /// source tree without building an app.
    static var libDir: String {
        if let env = ProcessInfo.processInfo.environment["SWITCHBOARD_LIB"], !env.isEmpty { return env }
        if let res = Bundle.main.resourcePath, FileManager.default.fileExists(atPath: res + "/lib") {
            return res + "/lib"
        }
        // A bare binary next to the source tree (swiftc during development).
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        return exe.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/lib").path
    }

    static func lib(_ script: String) -> String { libDir + "/" + script }

    /// Saved devices and names. Same rule as Resources/lib/state.py.
    static var stateDir: String {
        let d = ProcessInfo.processInfo.environment["SWITCHBOARD_STATE"]
            ?? home + "/Library/Application Support/Switchboard"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }

    /// Test runs point SWITCHBOARD_LOG_DIR at a scratch folder, so their lines stay out of the owner's log.
    static let logDir = ProcessInfo.processInfo.environment["SWITCHBOARD_LOG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        ?? home + "/Library/Logs/Switchboard"
    static let debugLog = logDir + "/switchboard.log"
    static let debugLogPrev = logDir + "/switchboard.log.1"
}

// ── App settings ────────────────────────────────────────────────────────────

/// The one place the app reads and writes its settings. A scratch run (SWITCHBOARD_STATE set) gets its
/// own domain named after that folder, so a probe, snapshot or drive can never touch the owner's real settings.
enum AppDefaults {
    static let store: UserDefaults = {
        guard let state = ProcessInfo.processInfo.environment["SWITCHBOARD_STATE"], !state.isEmpty else { return .standard }
        var h: UInt64 = 5381
        for b in state.utf8 { h = (h &* 33) &+ UInt64(b) }
        return UserDefaults(suiteName: "switchboard.scratch.\(String(h, radix: 16))") ?? .standard
    }()
}

// ── Logging ──────────────────────────────────────────────────────────────────
// One line per event, size-rotated at 1 MB with one backup kept.

enum LogLevel: String { case info = "INFO", warn = "WARN", error = "ERROR" }

private let logRotateBytes: UInt64 = 1_000_000
private let pidStr = String(ProcessInfo.processInfo.processIdentifier)

private func writeLog(_ level: LogLevel, _ msg: String) {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: AppPaths.logDir, withIntermediateDirectories: true)
    if let size = (try? fm.attributesOfItem(atPath: AppPaths.debugLog))?[.size] as? UInt64, size > logRotateBytes {
        try? fm.removeItem(atPath: AppPaths.debugLogPrev)
        try? fm.moveItem(atPath: AppPaths.debugLog, toPath: AppPaths.debugLogPrev)
    }
    let line = "\(ISO8601DateFormatter().string(from: Date())) [\(pidStr)] [\(level.rawValue)] \(msg)\n"
    guard let data = line.data(using: .utf8) else { return }
    if let fh = FileHandle(forWritingAtPath: AppPaths.debugLog) {
        fh.seekToEndOfFile(); fh.write(data); fh.closeFile()
    } else {
        try? data.write(to: URL(fileURLWithPath: AppPaths.debugLog))
    }
}

func dlog (_ msg: String) { writeLog(.info,  msg) }
func dwarn(_ msg: String) { writeLog(.warn,  msg) }
func derr (_ msg: String) { writeLog(.error, msg) }

func fmtErr(_ error: Error) -> String {
    let ns = error as NSError
    return "\(ns.domain) #\(ns.code): \(ns.localizedDescription)"
}

// ── Main-thread stalls ──────────────────────────────────────────────────────

/// A small always-on record of the moments the panel could not answer a click: every time the main
/// thread stays busy past a threshold, one log line says how long and what it was doing.
///
/// It watches the main run loop, not a clock: one pass from waking up to going back to sleep is one
/// stretch in which no click, scroll or redraw could be served. Code that knows it is about to do
/// something heavy names it with `mark` or `timed`, so the line says "refreshPanel 80 ms" and not
/// just "held 140 ms"; whatever is left over was drawing.
enum MainWatch {
    struct Hold {
        let ms: Double
        /// What was named during the stretch, with its own time where it was measured.
        let marks: [String]
        let at: Date
    }

    /// The log line is written for holds at or above this many seconds.
    static var threshold: TimeInterval = 0.05
    /// Every hold of at least `threshold`, as it ends. A drive sets this to read them.
    static var onHold: ((Hold) -> Void)?

    private static var woke: CFAbsoluteTime = 0
    private static var labels: [String] = []
    private static var millis: [String: Double] = [:]
    private static var installed = false

    /// Say what the main thread is doing now, for the stretch it is part of.
    static func mark(_ what: String, ms: Double? = nil) {
        guard Thread.isMainThread else { return }
        if millis[what] == nil, labels.count < 10 { labels.append(what) }
        millis[what, default: 0] += ms ?? 0
    }

    /// Run `body` and name it, with how long it took on its own.
    @discardableResult
    static func timed<T>(_ what: String, _ body: () -> T) -> T {
        guard Thread.isMainThread else { return body() }
        let t0 = CFAbsoluteTimeGetCurrent()
        let r = body()
        mark(what, ms: (CFAbsoluteTimeGetCurrent() - t0) * 1000)
        return r
    }

    static func start(threshold t: TimeInterval = 0.05) {
        threshold = t
        guard !installed else { return }
        installed = true
        let loop = CFRunLoopGetMain()
        let wake = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, _ in
            woke = CFAbsoluteTimeGetCurrent()
            labels.removeAll(keepingCapacity: true)
            millis.removeAll(keepingCapacity: true)
        }
        // after Core Animation's own commit (order 2000000), so the redraw is inside the stretch
        let sleep = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 3_000_000) { _, _ in
            guard woke > 0 else { return }
            let ms = (CFAbsoluteTimeGetCurrent() - woke) * 1000
            woke = 0
            guard ms >= threshold * 1000 else { return }
            let marks = labels.map { l in millis[l, default: 0] >= 1 ? "\(l) \(Int(millis[l]!.rounded())) ms" : l }
            let hold = Hold(ms: ms, marks: marks, at: Date())
            dwarn("main thread held \(Int(ms.rounded())) ms" + (marks.isEmpty ? "" : ": " + marks.joined(separator: ", ")))
            onHold?(hold)
        }
        CFRunLoopAddObserver(loop, wake, .commonModes)
        CFRunLoopAddObserver(loop, sleep, .commonModes)
    }
}

// ── Changes waiting to be confirmed (drawn by States.swift) ─────────────────

enum Pending {
    /// Most saves finish well inside this, so a fast change never flickers.
    static let showAfter: TimeInterval = 0.35
    /// A change still unconfirmed after this is reported as failed.
    static let giveUpAfter: TimeInterval = 8
}

/// A change the owner asked for that has not been confirmed yet.
struct PendingChange<Value: Equatable>: Equatable {
    let target: Value
    let since: Date
}

// ── Claude sessions running right now ───────────────────────────────────────

/// Claude Code writes one small file per running session to ~/.claude/sessions
/// (<pid>.json with its session id and working directory). A file whose process
/// is gone is a leftover, so liveness is the pid, not the file.
enum LiveSessions {
    struct Session { let pid: Int32; let id: String; let cwd: String }

    static func all() -> [Session] {
        let dir = SwitchboardPaths.gccRoot + "/sessions"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        return files.filter { $0.hasSuffix(".json") }.compactMap { f in
            guard let d = FileManager.default.contents(atPath: dir + "/" + f),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let pid = (o["pid"] as? NSNumber)?.int32Value,
                  let id = o["sessionId"] as? String,
                  kill(pid, 0) == 0 || errno == EPERM
            else { return nil }
            return Session(pid: pid, id: id, cwd: o["cwd"] as? String ?? "")
        }
    }

    static func ids() -> Set<String> { Set(all().map { $0.id }) }
    static func dirs() -> [String] { all().map { $0.cwd }.filter { !$0.isEmpty } }
}

// ── Optional tools this app can drive when they are installed ───────────────

/// Each feature that leans on something outside this repo asks here first and
/// hides its row when the answer is no, so a fresh Mac shows a shorter panel
/// rather than broken switches.
enum Integrations {
    private static func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }

    /// Claude Code's own config: settings.json and the live session files.
    static var claudeCode: Bool { exists(SwitchboardPaths.settingsJSON) }
    /// The agent policy store and its CLI (the Agents tab).
    static var policyStore: Bool { exists(PolicyCLI.script) }
    /// Hook scripts that honour mute sentinels (the Guards group).
    static var guardHooks: Bool { exists(SwitchboardPaths.hooksDir) }
    static var kanbanServer: String { SwitchboardPaths.gccRoot + "/scripts/kanban/server.ts" }
    static var kanban: Bool { exists(kanbanServer) }
    /// The phone-facing session hub, which lives in this repo's hub/ folder.
    /// Its old home in ~/.claude/widgets is still tried, for checkouts made before the move.
    static var hubScript: String? {
        let candidates = [AppPaths.home + "/Code/Claude/switchboard-mac/hub/lib/hub.sh",
                          SwitchboardPaths.gccRoot + "/widgets/claude-instances/lib/hub.sh",
                          AppPaths.home + "/Code/Claude/claude-instances/lib/hub.sh"]
        return candidates.first(where: exists)
    }
    /// The scanner beside the hub, which lists the open Claude sessions for the Sessions card.
    static var scanScript: String? {
        hubScript.map { ($0 as NSString).deletingLastPathComponent + "/scan.sh" }.flatMap { exists($0) ? $0 : nil }
    }
    /// Starts the session hub when it is off and waits for it to answer; nil once it is up,
    /// else why not. Call it off the main thread: a cold start takes a few seconds.
    static func startHubIfDown() -> String? {
        if Services.probeHTTP("http://127.0.0.1:5400/healthz") { return nil }
        guard let hub = hubScript else { return "the session hub is not installed" }
        _ = Services.shell("/bin/bash", [hub, "restart"], timeout: 15)
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.4)
            if Services.probeHTTP("http://127.0.0.1:5400/healthz") { return nil }
        }
        return "the session hub did not start"
    }
    static var usageGate: String { SwitchboardPaths.gccRoot + "/scripts/cron/usage-gate.sh" }
    static var ipcBroker: Bool {
        !Services.shell("/bin/zsh", ["-lc", "command -v claude-ipc"]).isEmpty
    }
    /// csync, the owner's tool for driving other machines; the Remote tab shows only with it.
    static var csync: Bool { csyncPath != nil }
    /// Full path, since csync is often not on the PATH a pasted command gets.
    static var csyncPath: String? {
        [AppPaths.home + "/Code/Claude/csync/bin/csync", AppPaths.home + "/.local/bin/csync"].first(where: exists)
    }
}

// ── Preferences carried over from the claude-instances bar ──────────────────

/// Switchboard used to run inside the claude-instances bar and kept its
/// settings in that app's preferences. Copy them across once.
enum PreferenceMigration {
    static let doneKey = "migratedFromClaudeInstances"
    static let keys = ["keepAwakeEnabled", "policyPanel.tab", "codexWarningThreshold",
                       "rateLimitWarningThreshold", "rateLimitDangerThreshold",
                       "switchboard.timers", "ui.fontScale", "appearance.mode", "time.use24h"]

    static func run() {
        let mine = AppDefaults.store
        guard !mine.bool(forKey: doneKey), let old = UserDefaults(suiteName: "claude-instances-bar") else { return }
        var copied: [String] = []
        for k in keys where mine.object(forKey: k) == nil {
            if let v = old.object(forKey: k) { mine.set(v, forKey: k); copied.append(k) }
        }
        mine.set(true, forKey: doneKey)
        if !copied.isEmpty { dlog("migrated preferences from claude-instances: \(copied.joined(separator: ", "))") }
    }
}

/// Every symbol that stands for a place in the panel, kept in one map so a
/// tab, its space, its row in Settings and a section header never disagree.
enum Icons {
    /// Tabs, by id. The space bar, the row of tabs under it and Settings all read this.
    static let tab: [String: String] = [
        "agents": "person.badge.shield.checkmark",
        "house": "ruler",
        "localmodels": "memorychip",
        "usage": "sparkles",
        "codex": "terminal",
        "pace": "chart.line.uptrend.xyaxis",
        "keepwarm": "flame",
        "appetite": "fork.knife",
        "reference": "text.book.closed",
        "plugins": "puzzlepiece.extension",
        "rules": "checklist",
        "library": "books.vertical",
        "ledger": "list.bullet.clipboard",
        "queue": "tray.full",
        "notes": "note.text",
        "saved": "bookmark",
        "timers": "timer",
        "system": "desktopcomputer",
        "runtime": "bolt.horizontal",
        "schedules": "calendar.badge.clock",
        "controls": "slider.horizontal.3",
        "home": "house",
        "remote": "network.badge.shield.half.filled",
        "tailscale": "circle.grid.3x3",
        "settings": "gearshape",
        "approvals": "hand.raised",
    ]

    /// Spaces, by id; none reuses a symbol of a tab inside it.
    static let space: [String: String] = [
        "claude": "gauge.with.dots.needle.67percent",
        "records": "person.2",
        "desk": "cup.and.saucer",
        "mac": "laptopcomputer",
        "around": "macbook.and.iphone",
    ]

    /// Section headers, by title, wherever the section appears.
    static let section: [String: String] = [
        "Acting as you": "person.wave.2",
        "Code": "chevron.left.forwardslash.chevron.right",
        "Deploy": "icloud.and.arrow.up",
        "Models": "cpu", "On this Mac": "memorychip",
        "Machine": "desktopcomputer",
        "Limits": "gauge.with.dots.needle.33percent",
        "Context": "text.badge.minus",
        "Claude": "sparkle",
        "Codex": "terminal",
        "What acts on these numbers": "slider.horizontal.3",
        "Plugins": "puzzlepiece.extension",
        "MCP servers": "server.rack",
        "Project plugins": "puzzlepiece",
        "Project MCP servers": "folder.badge.gearshape",
        "Guards": "shield.lefthalf.filled",
        "Gates": "checkmark.shield", "Git and PRs": "arrow.triangle.pull",
        "Rules": "checklist",
        "Hook scripts": "link",
        "Skills": "wand.and.stars",
        "Parked skills": "shippingbox",
        "Knowledge": "book.closed",
        "Personas": "theatermasks",
        "Scripts": "terminal",
        "Mistakes": "exclamationmark.bubble",
        "Checkpoints": "bookmark",
        "Proposals": "lightbulb",
        "Frontdesk": "tray.and.arrow.down",
        "Between agents": "bubble.left.and.bubble.right",
        "Scheduled": "clock",
        "Cron duties": "repeat",
        "Deploy queue": "icloud.and.arrow.up",
        "Session": "cup.and.saucer",
        "Drives": "externaldrive",
        "Repos": "arrow.triangle.branch",
        "Services": "server.rack",
        "Databases": "cylinder.split.1x2",
        "Dev servers": "network",
        "Local models": "cpu",
        "Schedules": "calendar.badge.clock",
        "Projects and ports": "folder", "Data and models": "cylinder.split.1x2", "Through the day": "clock",
        "Monthly and once": "calendar.badge.plus", "Login and sessions": "power",
        "Projects": "folder", "Pages": "macwindow", "Background": "gearshape.2", "One-offs": "hourglass",
        "Failing": "exclamationmark.triangle", "Every few minutes": "arrow.clockwise", "Hourly": "clock",
        "Daily": "sunrise", "Weekly": "calendar", "Monthly": "calendar.badge.plus", "Once": "bell",
        "At login": "power", "Session duties": "repeat",
        "Sound": "speaker.wave.2",
        "Display": "sun.max",
        "Wi-Fi": "wifi",
        "Bluetooth": "dot.radiowaves.left.and.right",
        "Radios": "antenna.radiowaves.left.and.right",
        "Lights": "lightbulb.led",
        "Console": "server.rack",
        "Hosts": "laptopcomputer.and.iphone",
        "Checks": "checkmark.shield", "Devices": "ipad.and.iphone", "This Mac": "macbook",
        "Open to the internet": "globe",
        "Feed": "arrow.triangle.2.circlepath",
        "Pushes": "arrow.up.circle",
        "Policy asks": "questionmark.bubble",
        "Approved, waiting to run": "checkmark.circle",
        "Ended sessions": "moon.zzz",
        "Tabs": "square.grid.2x2",
        "Hover preview": "cursorarrow.rays",
        "Notes folder": "folder",
    ]
}

/// Moves `dragged` to `target`'s place in an id order.
func reordered(_ order: [String], moving dragged: String, to target: String) -> [String] {
    guard let from = order.firstIndex(of: dragged), let to = order.firstIndex(of: target), from != to else { return order }
    var o = order
    o.remove(at: from)
    o.insert(dragged, at: to)
    return o
}

/// Which tabs and sections the owner has hidden in Settings. A hidden one is
/// not drawn and not read: its helper never runs, so hiding saves the work.
enum Visibility {
    static let tabsKey = "switchboard.hiddenTabs"
    static let sectionsKey = "switchboard.hiddenSections"
    static let orderKey = "switchboard.tabOrder"

    /// Related tabs sit together: what is being used up and how it is paced, what agents may do and
    /// what they keep, your desk, this Mac, your other devices, then Settings.
    static let defaultTabOrder = ["usage", "codex", "pace", "keepwarm", "appetite",
                                  "agents", "plugins", "rules", "library", "house", "localmodels", "ledger", "queue", "approvals",
                                  "notes", "saved", "timers",
                                  "system", "runtime", "schedules", "controls",
                                  "home", "remote", "tailscale",
                                  "settings"]

    /// The spaces along the top of the panel, each holding related tabs.
    /// Settings opens from the header.
    static let spaces: [(id: String, title: String, icon: String, tabs: [String])] = [
        ("claude", "Usage", ["usage", "codex", "pace", "keepwarm", "appetite"]),
        ("records", "Agents", ["agents", "plugins", "rules", "library", "house", "localmodels", "ledger", "queue", "approvals"]),
        ("desk", "Desk", ["notes", "saved", "timers"]),
        ("mac", "Mac", ["system", "runtime", "schedules", "controls"]),
        ("around", "Devices", ["home", "remote", "tailscale"]),
    ].map { ($0.0, $0.1, Icons.space[$0.0] ?? "square", $0.2) }
    static func space(of tab: String) -> String? { spaces.first { $0.tabs.contains(tab) }?.id }

    /// Three tabs to look things up in share one station, Reference; a shelf at the top of each turns
    /// to the others. They stay tabs of their own everywhere else: links, hiding, search, the desk and the phone.
    static let shelf = ["plugins", "rules", "library"]
    static let shelfKey = "switchboard.shelf"
    /// The station a tab stands at in the row of tabs.
    static func station(of tab: String) -> String { shelf.contains(tab) ? "reference" : tab }
    /// The row of stations for some tabs: the shelf's tabs become one, at the first of them, standing for the one last open.
    static func stations(_ tabs: [String], current: String) -> [String] {
        let on = tabs.filter(shelf.contains)
        guard let first = on.first else { return tabs }
        let last = AppDefaults.store.string(forKey: shelfKey) ?? ""
        let shown = on.contains(current) ? current : on.contains(last) ? last : first
        return tabs.compactMap { $0 == first ? shown : shelf.contains($0) ? nil : $0 }
    }

    /// The tab each space opens on: the one last used in it.
    static let spaceTabKey = "switchboard.spaceTab"
    static func lastTab(in space: String) -> String? {
        (AppDefaults.store.dictionary(forKey: spaceTabKey) as? [String: String])?[space]
    }
    /// The pages opened lately, latest first, each once.
    static let recentKey = "switchboard.recentTabs"
    static var recentTabs: [String] { AppDefaults.store.stringArray(forKey: recentKey) ?? [] }
    static func recent(_ tabs: [String], adding tab: String) -> [String] { Array(([tab] + tabs.filter { $0 != tab }).prefix(12)) }
    static func rememberTab(_ tab: String) {
        AppDefaults.store.set(recent(recentTabs, adding: tab), forKey: recentKey)
        if shelf.contains(tab) { AppDefaults.store.set(tab, forKey: shelfKey) }
        guard let s = space(of: tab) else { return }
        var d = (AppDefaults.store.dictionary(forKey: spaceTabKey) as? [String: String]) ?? [:]
        d[s] = tab
        AppDefaults.store.set(d, forKey: spaceTabKey)
    }

    /// The owner's saved order, with any tab it does not know yet placed after
    /// the tab it follows by default.
    static var tabOrder: [String] {
        var order = AppDefaults.store.stringArray(forKey: orderKey) ?? []
        guard !order.isEmpty else { return defaultTabOrder }
        order = order.filter(defaultTabOrder.contains)
        for (i, id) in defaultTabOrder.enumerated() where !order.contains(id) {
            let after = defaultTabOrder[..<i].last { order.contains($0) }
            order.insert(id, at: after.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        // Older saved orders put Approvals outside the stations.
        order.removeAll { $0 == "approvals" }
        let end = order.lastIndex { space(of: $0) == "records" }
        order.insert("approvals", at: end.map { $0 + 1 } ?? order.count)
        return order
    }

    static var hiddenTabs: Set<String> { Set(AppDefaults.store.stringArray(forKey: tabsKey) ?? []) }
    /// Context moved from Permissions to Reference, and stays hidden there if it was hidden.
    static var hiddenSections: Set<String> {
        Set((AppDefaults.store.stringArray(forKey: sectionsKey) ?? []).map { $0 == "agents::Context" ? "plugins::Context" : $0 })
    }

    static func tabHidden(_ tab: String) -> Bool { hiddenTabs.contains(tab) }
    /// A section of a hidden tab counts as hidden too.
    static func sectionHidden(_ tab: String, _ section: String) -> Bool {
        tabHidden(tab) || hiddenSections.contains(tab + "::" + section)
    }

    /// Section titles hidden on one tab, for a reader to skip.
    static func hiddenTitles(_ tab: String) -> Set<String> {
        Set(hiddenSections.filter { $0.hasPrefix(tab + "::") }.map { String($0.dropFirst(tab.count + 2)) })
    }

    /// Every section a tab can show, for the Settings tab. Tabs not listed
    /// have one body and are shown or hidden whole.
    static let sections: [String: [String]] = [
        "rules": ["Guards", "Rules", "Hook scripts"],
        "ledger": ["Mistakes", "Proposals", "Checkpoints"],
        "queue": ["Frontdesk", "Between agents", "Deploy queue"],
        "library": ["Skills", "Parked skills", "Knowledge", "Personas", "Scripts"],
        "runtime": ["Projects", "Pages", "Background", "Databases", "Dev servers", "One-offs", "Models"],
        "schedules": ["Failing", "Every few minutes", "Hourly", "Daily", "Weekly", "Monthly", "Once", "At login", "Session duties"],
        "plugins": ["Plugins", "MCP servers", "Project plugins", "Project MCP servers", "Context"],
        "system": ["Session", "Drives", "Repos"],
        "controls": ["Sound", "Display", "Wi-Fi", "Bluetooth"],
    ]

    /// Where each Machine group lives, so a probe can ask whether its section is shown. "Schedules" is
    /// not a section: it is the name a failed read of the launchd list is filed under.
    static let fixedGroupTab: [String: String] = [
        "Guards": "rules", "Context": "plugins",
        "Pages": "runtime", "Background": "runtime", "Databases": "runtime", "Dev servers": "runtime",
        "One-offs": "runtime", "Models": "runtime", "Projects": "runtime",
        "Schedules": "schedules",
        "Session": "system", "Drives": "system", "Repos": "system",
    ]

    /// A section per other device ("On rpi") joins Services as the device is seen, so it never draws on Machine.
    private static var deviceTabs: [String: String] = [:]
    private static let deviceLock = NSLock()
    static func registerDeviceSection(_ title: String) {
        deviceLock.lock(); deviceTabs[title] = "runtime"; deviceLock.unlock()
    }
    static var groupTab: [String: String] {
        deviceLock.lock(); defer { deviceLock.unlock() }
        return fixedGroupTab.merging(deviceTabs) { a, _ in a }
    }

    /// The hide keys as round 2 left them: Services split into Pages and Background, Local models became
    /// Models, Runtime's Schedules and Queue's Scheduled and Cron duties moved to the Schedules tab.
    /// Pure, so a probe can check it; `migrateRound2` applies it once.
    static func migrated(sections: [String], tabs: [String]) -> (sections: [String], tabs: [String]) {
        let cadence = ["Failing", "Every few minutes", "Hourly", "Daily", "Weekly", "Monthly", "Once", "At login"]
        var out: [String] = [], hiddenTabs = tabs
        for key in sections {
            switch key {
            case "runtime::Services": out += ["runtime::Pages", "runtime::Background"]
            case "runtime::Local models": out.append("runtime::Models")
            case "runtime::Schedules": if !hiddenTabs.contains("schedules") { hiddenTabs.append("schedules") }
            case "queue::Scheduled": out += cadence.map { "schedules::" + $0 }
            case "queue::Cron duties": out.append("schedules::Session duties")
            default: out.append(key)
            }
        }
        var seen = Set<String>()
        return (out.filter { seen.insert($0).inserted }, hiddenTabs)
    }

    static let round2Key = "switchboard.hideKeysRound2"
    static func migrateRound2(_ d: UserDefaults = AppDefaults.store) {
        guard !d.bool(forKey: round2Key) else { return }
        let m = migrated(sections: d.stringArray(forKey: sectionsKey) ?? [], tabs: d.stringArray(forKey: tabsKey) ?? [])
        if d.object(forKey: sectionsKey) != nil { d.set(m.sections, forKey: sectionsKey) }
        if d.object(forKey: tabsKey) != nil || !m.tabs.isEmpty { d.set(m.tabs, forKey: tabsKey) }
        d.set(true, forKey: round2Key)
    }

    /// Usage was one tab with a Claude and a Codex section. Hiding a section now hides its tab, and hiding the tab
    /// hides what it held; Appetite is new and shows. Pure, as above.
    static func splitUsage(sections: [String], tabs: [String]) -> (sections: [String], tabs: [String]) {
        var out = tabs
        func hide(_ t: String) { if !out.contains(t) { out.append(t) } }
        if tabs.contains("usage") { ["codex", "pace", "keepwarm"].forEach(hide) }
        if sections.contains("usage::Claude") { hide("usage") }
        if sections.contains("usage::Codex") { hide("codex") }
        return (sections.filter { !$0.hasPrefix("usage::") }, out)
    }

    static let round3Key = "switchboard.hideKeysRound3"
    static func migrateRound3(_ d: UserDefaults = AppDefaults.store) {
        guard !d.bool(forKey: round3Key) else { return }
        let old = (sections: d.stringArray(forKey: sectionsKey) ?? [], tabs: d.stringArray(forKey: tabsKey) ?? [])
        let m = splitUsage(sections: old.sections, tabs: old.tabs)
        if m.sections != old.sections { d.set(m.sections, forKey: sectionsKey) }
        if m.tabs != old.tabs { d.set(m.tabs, forKey: tabsKey) }
        d.set(true, forKey: round3Key)
    }

    static func groupHidden(_ title: String) -> Bool { sectionHidden(groupTab[title] ?? "system", title) }
}

/// What the hover preview on the menu bar icon can carry. The owner picks in
/// Settings; the defaults keep it to the three that change what you do next.
enum HoverItem: String, CaseIterable {
    // Claude limits have their own hover page; a saved "limits" is dropped on read
    case approvals, problems, timers, services, iconDot

    var title: String {
        switch self {
        case .approvals: return "Waiting on you"
        case .problems: return "Problems"
        case .timers: return "Running timers"
        case .services: return "Services down"
        case .iconDot: return "Dot on the icon"
        }
    }

    var detail: String {
        switch self {
        case .approvals: return "Pushes and asks waiting"
        case .problems: return "Failed reads and jobs"
        case .timers: return "Timers, timed flips, next reminder"
        case .services: return "Services that are down"
        case .iconDot: return "Yellow: waiting · red: broken"
        }
    }

    static let key = "switchboard.hoverItems"
    static let defaults: Set<HoverItem> = [.approvals, .problems, .timers]

    static var chosen: Set<HoverItem> {
        guard let raw = AppDefaults.store.stringArray(forKey: key) else { return defaults }
        return Set(raw.compactMap(HoverItem.init(rawValue:)))
    }
}

/// Installs the app's menu bar. A menu bar app shows it only while one of its
/// windows is open, but macOS routes ⌘Q, ⌘W, ⌘H and the editing keys (⌘A, ⌘X,
/// ⌘C, ⌘V, ⌘Z) through it at all times, so every field in the panel gets them.
/// The menu itself is ClaudeMacKit's AppMenu, vendored in Vendor/ClaudeMacKit.
enum EditMenu {
    @MainActor
    static func install() {
        AppMenu.install(appName: "Switchboard")
    }
}

/// What a reading from outside the app is: waiting for its first value, a
/// value with its age, a value that could not be refreshed, no value because
/// reading failed, or nothing to read because the source is absent.
/// Drawn by `ReadingStatus` in States.swift.
enum ReadingState: Equatable {
    case loading
    case fresh(Date)
    case stale(Date, String)
    case failed(String)
    case unavailable(String)

    var isFailure: Bool { if case .failed = self { return true }; return false }
    var canRetry: Bool { if case .unavailable = self { return false }; if case .loading = self { return false }; return true }
}

// ── Error words ──────────────────────────────────────────────────────────────

/// A tool's error in words a person reads: colour codes and table borders
/// gone, known launchctl, pm2 and permission failures said plainly, a Python
/// "SomeError:" prefix dropped, and otherwise the first line that says something.
func plainErrorText(_ raw: String, fallback: String = "it failed without saying why") -> String {
    let text = raw.replacingOccurrences(of: #"\u{1B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
    let known: [(String, String)] = [
        (#"(?i)bootstrap failed: 5|input/output error"#, "launchd would not load it; it may be loaded already, or its plist is broken"),
        (#"(?i)bootstrap failed: 37|already (loaded|bootstrapped)"#, "it is loaded already"),
        (#"(?i)could not find service|no such process|service is disabled"#, "launchd has no running job by that name right now"),
        (#"(?i)operation not permitted|permission denied|EPERM"#, "macOS did not allow it (permission denied)"),
        (#"(?i)\[PM2\]\[ERROR\] Process or Namespace (\S+) not found"#, "pm2 has no process named $1"),
        (#"(?i)command not found: (\S+)"#, "$1 is not installed or not on the PATH"),
        (#"(?i)(\S+): command not found"#, "$1 is not installed or not on the PATH"),
    ]
    for (pattern, plain) in known {
        // Rewrite only the matched text, so a capture ($1) carries the name through.
        if let r = text.range(of: pattern, options: .regularExpression) {
            return String(text[r]).replacingOccurrences(of: pattern, with: plain, options: .regularExpression)
        }
    }
    // A Python traceback ends with the line that says what broke.
    if let t = text.range(of: "Traceback (most recent call last)") {
        let last = text[t.lowerBound...].components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        if let l = last, !l.hasPrefix("Traceback") { return plainErrorText(l, fallback: fallback) }
    }
    let boxChars = CharacterSet(charactersIn: "│┌┐└┘├┤┬┴┼─═║╔╗╚╝")
    // A table (pm2 prints one) carries no reason, so its lines are skipped whole.
    let line = text.components(separatedBy: "\n")
        .filter { $0.rangeOfCharacter(from: boxChars) == nil }
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .first { !$0.isEmpty && !$0.hasPrefix("[PM2] ") && $0.rangeOfCharacter(from: .letters) != nil }
    guard var l = line else { return fallback }
    // A Python exception line reads "RuntimeError: launchctl list failed"; the sentence is what follows.
    l = l.replacingOccurrences(of: #"^[A-Za-z_.]*(Error|Exception): "#, with: "", options: .regularExpression)
    return l.count > 160 ? String(l.prefix(157)) + "…" : l
}

/// The Machine group each helper script fills, so a message can name the
/// group a person sees instead of the script behind it.
enum HelperNames {
    static let section: [String: String] = [
        "jobs.py": "Schedules", "drives.py": "Drives", "devservers.py": "Dev servers", "dbservices.py": "Databases",
        "models.py": "Models", "gitscan.py": "Repos", "wol.py": "Session",
    ]
    /// The group for a helper, "Hosts" for the remote one, else the name as given.
    static func title(_ name: String) -> String {
        name == "remote.py" ? "Hosts" : name == "access.py" ? "Tailscale" : section[name] ?? name
    }
}

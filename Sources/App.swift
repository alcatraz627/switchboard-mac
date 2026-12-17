// App.swift
// The Switchboard app: one menu bar icon whose panel holds this Mac's switches.
// This file owns the Machine tab's rows (guards, services, schedules, keep
// awake, wake-on-LAN) and the timers that flip a switch back later; the other
// tabs own their own state (see SwitchboardConcerns in PolicyPanel.swift).

import AppKit
import Foundation
import IOKit.pwr_mgt

final class SwitchboardApp: NSObject, NSApplicationDelegate {
    private var policyController: PolicyStatusController?
    /// The store a timing drive reads the rows into, in place of the menu bar panel's own (which a drive never builds).
    var driveStore: PolicyStore?
    private var panelStore: PolicyStore? { policyController?.store ?? driveStore }
    private var systemTimerTick: Timer?
    private var sbSnapshot = SBSnapshot()

    /// Keep Awake holds a power assertion so the SYSTEM stays awake while the
    /// display still sleeps and locks. Saved, so it survives a restart.
    private let keepAwakeKey = "keepAwakeEnabled"
    private(set) var keepAwakeOn = false
    private var keepAwakeAssertionID: IOPMAssertionID = 0

    private var kanbanUp: Bool?
    private var kanbanBusy = false
    /// Timed flips that did not land, by switch, shown on the switch's row
    /// until the switch is flipped or timed again.
    var timerFailures: [String: String] = [:]
    /// Why the last kanban start or stop failed, shown on its row until the next try.
    private var kanbanError: String?

    // ── Lifecycle ────────────────────────────────────────────────────────────

    func applicationDidFinishLaunching(_ note: Notification) {
        dlog("─── switchboard starting (pid \(getpid()), lib \(AppPaths.libDir)) ───")
        // every time the main thread is held for 50 ms or more is written to the log with what it was doing
        MainWatch.start()
        PreferenceMigration.run()
        Visibility.migrateRound2()
        Visibility.migrateRound3()
        EditMenu.install()
        killOtherInstances()
        // The hover card's "next reminder" needs the notes before the panel is ever opened.
        NotesStore.shared.loadInBackground()
        restoreAwake()

        policyController = PolicyStatusController(
            liveDirs: { LiveSessions.dirs() },
            requestSystemRefresh: { [weak self] in self?.refreshSnapshot() })
        // a button on a Services or Schedules row reads both tabs again
        WhatRuns.refresh = { [weak self] in
            self?.refreshSnapshot()
            Catalog.reload("schedules")
        }
        policyController?.appTimedFlips = { [weak self] in self?.timedFlips() ?? [] }
        policyController?.appServicesDown = { [weak self] in self?.servicesDown() ?? [] }
        if let store = policyController?.store {
            // refreshPanel hands over the new rows a tick later, so answer after it.
            store.afterFreshSnapshot = { [weak self] done in
                self?.refreshSnapshot { DispatchQueue.main.async(execute: done) }
            }
            store.startSystemTimer = { [weak self] k, until in self?.startSystemTimer(k, until: until) }
            store.cancelSystemTimer = { [weak self] k in self?.cancelSystemTimer(k) }
            store.endSystemTimerNow = { [weak self] k in self?.endSystemTimerNow(k) }
        }
        // a notes sync that fails (or mends) reaches the menu-bar dot at once, not at the next machine snapshot
        NotificationCenter.default.addObserver(forName: NotesSync.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.policyController?.updateDot(problems: self.problems())
        }
        systemTimerTick = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.fireDueSystemTimers()
        }
        // A held push or ask lands whenever a session hits a gate, not when the
        // panel happens to refresh; read the holds every few seconds so the dot,
        // the hover card and the Approvals tab show it within moments.
        needsTick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.watchNeeds() }
        needsTick?.tolerance = 1
        // Probe once shortly after launch so the Machine tab has rows before
        // the first open instead of loading while the owner watches.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.refreshSnapshot() }
        if CommandLine.arguments.contains("--open") {
            // After the launch snapshot, so an open is measured on its own.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.policyController?.show() }
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        // quitting with a number still waiting out its pause writes it first
        policyController?.store.flushHeldForQuit()
        dlog("terminating")
    }

    private var needsTick: Timer?
    private var needsSignature = ""

    /// Re-read what waits on the owner off the main thread; hand it over only
    /// when the set changed (a new hold, an approval, a session ending).
    private func watchNeeds() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let items = NeedsYou.items()
            let sig = NeedsYou.signature(items)
            DispatchQueue.main.async {
                guard let self, sig != self.needsSignature else { return }
                self.needsSignature = sig
                self.sbSnapshot.needs = items
                self.policyController?.store.setNeeds(items) { [weak self] in self?.refreshSnapshot() }
            }
        }
    }

    /// Only one Switchboard at a time: a second icon would fight the first
    /// over the same timers and power assertion. A headless run (--dump,
    /// --snapshot…) shows no icon and exits on its own, so it is left alone.
    private func killOtherInstances() {
        let name = ProcessInfo.processInfo.processName
        let out = Services.shell("/usr/bin/pgrep", ["-x", name])
        let others = out.split(separator: "\n").compactMap { Int32($0) }.filter { pid in
            guard pid != getpid() else { return false }
            let args = Services.shell("/bin/ps", ["-o", "args=", "-p", String(pid)])
            return !args.contains(" --")
        }
        // macOS may start the installed copy on its own (a notification click
        // goes to whichever app owns the bundle id). An older copy must not
        // stop a newer one, so it leaves instead; exit 0 keeps launchd from
        // starting it again.
        let mine = Self.version(ofExecutable: Bundle.main.executablePath ?? "")
        if let newer = others.first(where: { Self.isNewer(Self.version(ofExecutable: Self.executablePath($0)), than: mine) }) {
            dlog("dedupe: a newer copy runs as pid \(newer) (this is \(mine)); leaving it running and quitting")
            exit(0)
        }
        others.forEach { kill($0, SIGTERM) }
        if !others.isEmpty {
            dlog("dedupe: stopped \(others.count) older instance(s)")
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    static func executablePath(_ pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    /// The short version in the Info.plist beside an app's executable, or "0".
    static func version(ofExecutable path: String) -> String {
        let plist = ((path as NSString).deletingLastPathComponent as NSString)
            .deletingLastPathComponent + "/Info.plist"
        let d = NSDictionary(contentsOfFile: plist)
        return d?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    // ── Keep Awake ───────────────────────────────────────────────────────────

    /// The screen stays lit and does not lock by itself. Its own switch, so either can run for a while without the other.
    private static let keepScreenKey = "switchboard.keepScreenOn"
    private(set) var keepScreenOn = false
    private var keepScreenAssertionID: IOPMAssertionID = 0

    /// Both switches come back as they were. The screen used to be an option of Keep Awake, so whoever had that on keeps it.
    private func restoreAwake() {
        let d = AppDefaults.store, old = "switchboard.keepAwakeScreen"
        if d.bool(forKey: old) { d.set(d.bool(forKey: keepAwakeKey), forKey: Self.keepScreenKey) }
        d.removeObject(forKey: old)
        if d.bool(forKey: keepAwakeKey) { setKeepAwake(true) }
        if d.bool(forKey: Self.keepScreenKey) { setKeepScreen(true) }
    }

    func setKeepScreen(_ on: Bool) {
        if keepScreenAssertionID != 0 { IOPMAssertionRelease(keepScreenAssertionID); keepScreenAssertionID = 0 }
        keepScreenOn = on && IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Switchboard: Keep Screen On" as CFString, &keepScreenAssertionID) == kIOReturnSuccess
        dlog(keepScreenOn ? "keep-screen ON" : on ? "keep-screen assertion FAILED" : "keep-screen OFF")
        AppDefaults.store.set(keepScreenOn, forKey: Self.keepScreenKey)
    }

    func setKeepAwake(_ on: Bool) {
        if on {
            if keepAwakeAssertionID != 0 { IOPMAssertionRelease(keepAwakeAssertionID); keepAwakeAssertionID = 0 }
            var id = IOPMAssertionID(0)
            let rc = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Switchboard: Keep Awake" as CFString, &id)
            keepAwakeOn = rc == kIOReturnSuccess
            if keepAwakeOn { keepAwakeAssertionID = id }
            dlog(keepAwakeOn ? "keep-awake ON (assertion \(id))" : "keep-awake assertion FAILED rc=\(rc)")
        } else {
            if keepAwakeAssertionID != 0 {
                IOPMAssertionRelease(keepAwakeAssertionID)
                keepAwakeAssertionID = 0
            }
            keepAwakeOn = false
            dlog("keep-awake OFF")
        }
        AppDefaults.store.set(keepAwakeOn, forKey: keepAwakeKey)
    }

    // ── Rows ─────────────────────────────────────────────────────────────────
    // A click may restore a protection, never remove one; suppressing a
    // permission prompt is the single exception and it asks first.

    enum SBBadge {
        case on(NSColor), off, count(Int, NSColor), ok
        var text: String {
            switch self {
            case .on: return "on"
            case .off: return "off"
            case .count(let n, _): return "\(n)"
            case .ok: return "ok"
            }
        }
        /// nil renders the hollow form, which is what "nothing engaged" looks like.
        var tint: NSColor? {
            switch self {
            case .on(let c), .count(_, let c): return c
            case .off, .ok: return nil
            }
        }
    }

    struct SBRow {
        let label: String
        let badge: SBBadge
        let note: String
        var enabled: Bool = true
        var onClick: (() -> Void)? = nil
        var submenu: (() -> NSMenu)? = nil
        var tip: String = ""
        var link: String? = nil
        var children: [SystemRow] = []
        var buttons: [RowButton] = []
    }

    /// Everything the rows render, read off the main thread in one pass.
    struct SBSnapshot {
        var muted: [MutedGuard] = []
        var gates: [GateState] = []
        var approvals: [PushApproval] = []
        var prompts: [SettingsFlag: Bool] = [:]
        var boardSync = false
        var hubReachable: Bool? = nil
        /// The advertised (phone) address can be dead while localhost serves.
        var hubLocal: Bool? = nil
        var hubHost: String? = nil
        var brokerUp: Bool? = nil
        var decisionPages: String? = nil
        var claudeRc: String? = nil
        /// Whether each pm2 service comes back after a restart, read from pm2's saved list;
        /// nil when that list could not be read.
        var atLogin: [String: Bool]? = nil
        /// pm2's own login agent, without which nothing in its list comes back.
        var pm2Agent = false
        var wardenRunning: Bool? = nil
        var wardenGated = false
        var wardenGatePct = 90
        var awakeHolders: [String] = []
        var connectorsOn: Bool? = nil
        var browserToolsOn: Bool? = nil
        var jobs: [[String: Any]] = []
        /// This Mac's csync apps, each with whether its port answers.
        var csyncApps: [[String: Any]] = []
        /// gcc-schedule's registry, so an adopted daemon keeps its Copy line in Services.
        var registry: [String: [String: Any]] = [:]
        var wolTargets: [[String: Any]] = []
        var devServers: [[String: Any]] = []
        var portProjects: [[String: Any]] = []
        var dbServices: [[String: Any]] = []
        var models: [String: Any] = [:]
        var remote: [String: Any] = [:]
        /// `access.py list`: devices, ports and who can open each (the Tailscale tab).
        var access: [String: Any] = [:]
        var git: [String: Any] = [:]
        var drives: [[String: Any]] = []
        var needs: [NeedItem] = []
        /// Helpers whose last run failed, by script name, with the reason in
        /// words. Their group still shows its previous value, marked stale.
        var probeFailures: [String: String] = [:]
        /// When each helper last answered, to date a stale value.
        var probeReadAt: [String: Date] = [:]
        /// Set when the dev server list came back but pm2 did not answer.
        var pm2Error: String? = nil
    }

    /// The Machine group each helper script fills.
    static let helperSection = HelperNames.section

    /// Whether every section a helper fills is hidden, so its read can be skipped. The launchd list feeds Services' Pages,
    /// Background, Databases and Models and the whole Schedules tab.
    static func readHidden(_ helper: String) -> Bool {
        if helper == "jobs.py" {
            return ["Pages", "Background", "Databases", "Models"].allSatisfy(Visibility.groupHidden)
        }
        guard let section = helperSection[helper] else { return false }
        return Visibility.groupHidden(section)
    }

    /// How a helper-backed group should read: nil when its last probe worked.
    func probeStatus(_ name: String) -> ReadingState? {
        guard let why = sbSnapshot.probeFailures[name] else { return nil }
        return sbSnapshot.probeReadAt[name].map { .stale($0, why) } ?? .failed(why)
    }

    /// Refresh the slow half off the main thread. The panel shows whatever
    /// the last snapshot held and never waits on a probe. One refresh runs at a
    /// time: a request while one is running queues a single rerun, since
    /// opening the panel asks from several tabs at once.
    func refreshSnapshot(completion: (() -> Void)? = nil) {
        // Row actions call this from background queues; the running flag lives on main.
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.refreshSnapshot(completion: completion) }
            return
        }
        // A waiter asked for values read after its request, so one arriving
        // mid-run waits for the rerun rather than the run already reading.
        guard !snapshotRunning else {
            if let c = completion { rerunWaiters.append(c) }
            snapshotAgain = true
            return
        }
        if let c = completion { snapshotWaiters.append(c) }
        // Requests in the same main-queue turn (a panel open asks from four
        // tabs) join the one snapshot that is about to start.
        guard !snapshotQueued else { return }
        snapshotQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.snapshotQueued = false
            self?.runSnapshot()
        }
    }

    private func runSnapshot() {
        snapshotRunning = true
        panelStore?.systemRefreshing = true
        snapshotRunsStarted += 1
        dlog("snapshot started")
        let previous = sbSnapshot
        // A pending timed flip needs its switch read even where it is hidden.
        let timersPending = !systemTimers.isEmpty
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var s = SBSnapshot()
            // Helper results land in `p` on worker threads, under the lock; `s` is
            // written only by this thread. They meet after every probe has finished.
            var p = SBSnapshot()
            // The helpers are separate processes, so they run side by side; a
            // snapshot takes as long as its slowest probe, not all of them.
            let group = DispatchGroup()
            let lock = NSLock()
            func probe(_ name: String, _ args: [String], timeout: TimeInterval, _ apply: @escaping (Any) -> Void) {
                // A section hidden in Settings is never read, so it costs nothing.
                if Self.readHidden(name) { return }
                if name == "remote.py", Visibility.tabHidden("remote") { return }
                if name == "access.py", Visibility.tabHidden("tailscale") { return }
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    defer { group.leave() }
                    let r = Services.run("/usr/bin/env", ["python3", AppPaths.lib(name)] + args, timeout: timeout)
                    // A probe that failed keeps its last value instead of emptying its group.
                    // A helper that caught its own crash answers {"ok": false, "error": ...}.
                    let parsed = try? JSONSerialization.jsonObject(with: Data(r.out.utf8))
                    let refusal = (parsed as? [String: Any]).flatMap { $0["ok"] as? Bool == false ? ($0["error"] as? String ?? "gave no answer") : nil }
                    guard let v = parsed, refusal == nil else {
                        let why = refusal.map { "\(HelperNames.title(name)): " + plainErrorText($0) } ?? r.failure ?? "\(HelperNames.title(name)) gave no answer"
                        dwarn("probe failed, keeping the last value: \(why)")
                        lock.lock(); p.probeFailures[name] = why; lock.unlock()
                        return
                    }
                    lock.lock(); apply(v); p.probeReadAt[name] = Date(); lock.unlock()
                }
            }
            p.jobs = previous.jobs; p.wolTargets = previous.wolTargets; p.drives = previous.drives
            p.devServers = previous.devServers; p.portProjects = previous.portProjects; p.dbServices = previous.dbServices; p.models = previous.models; p.git = previous.git; p.remote = previous.remote; p.access = previous.access
            p.probeReadAt = previous.probeReadAt
            probe("jobs.py", ["list"], timeout: 8) { if let v = $0 as? [[String: Any]] { p.jobs = v } }
            probe("wol.py", ["list"], timeout: 8) { if let v = $0 as? [[String: Any]] { p.wolTargets = v } }
            probe("drives.py", ["list"], timeout: 30) { if let v = $0 as? [[String: Any]] { p.drives = v } }
            probe("dbservices.py", ["list"], timeout: 20) {
                if let d = $0 as? [String: Any], let v = d["services"] as? [[String: Any]] { p.dbServices = v }
            }
            probe("devservers.py", ["list"], timeout: 50) {
                guard let d = $0 as? [String: Any], let v = d["servers"] as? [[String: Any]] else { return }
                p.devServers = v
                p.portProjects = d["projects"] as? [[String: Any]] ?? []
                p.pm2Error = d["pm2_error"] as? String
            }
            probe("models.py", ["list"], timeout: 25) { if let v = $0 as? [String: Any] { p.models = v } }
            probe("gitscan.py", ["list"], timeout: 90) { if let v = $0 as? [String: Any] { p.git = v } }
            if Integrations.csync {
                probe("remote.py", ["list"], timeout: 70) { if let v = $0 as? [String: Any] { p.remote = v } }
                probe("access.py", ["list"], timeout: 40) { if let v = $0 as? [String: Any] { p.access = v } }
            }
            if Integrations.guardHooks && (timersPending || !Visibility.groupHidden("Guards")) {
                s.muted = Guards.muted()
                s.gates = Guards.all()
            }
            s.approvals = PushApprovals.armed(liveSessionIDs: LiveSessions.ids())
            s.needs = NeedsYou.items()
            if Integrations.claudeCode {
                for f in SettingsFlag.allCases { s.prompts[f] = Settings.bool(f) }
                s.connectorsOn = ContextSwitches.connectorsOn()
                s.browserToolsOn = ContextSwitches.browserToolsOn()
            }
            // Services are several network and login-shell probes; hidden, none run.
            let servicesShown = timersPending || !(Visibility.groupHidden("Pages") && Visibility.groupHidden("Background"))
            // This Mac's csync apps are the Pages section; the registry is a small file that names adopted daemons.
            if !Visibility.groupHidden("Pages") { s.csyncApps = WhatRuns.readLocalApps() }
            s.registry = WhatRuns.readRegistry()
            if servicesShown, Integrations.hubScript != nil {
                s.hubHost = Services.hubAdvertisedHost()
                s.hubLocal = Services.probeHTTP("http://127.0.0.1:5400/healthz")
                s.hubReachable = s.hubHost.map { Services.probeHTTP("http://\($0):5400/healthz") } ?? s.hubLocal
            }
            if servicesShown, Integrations.ipcBroker {
                s.brokerUp = Services.shell("/bin/zsh", ["-lc", "claude-ipc daemon status 2>/dev/null"]).contains("up")
            }
            if servicesShown {
                s.decisionPages = Services.pm2Status("decision-pages")
                s.claudeRc = Services.pm2Status("claude-rc")
                let r = Services.run("/usr/bin/env", ["python3", AppPaths.lib("pm2login.py"), "get"] + Self.pm2LoginNames, timeout: 8)
                if let d = r.out.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   o["ok"] as? Bool == true {
                    s.atLogin = o["services"] as? [String: Bool]
                    s.pm2Agent = o["agent"] as? Bool ?? false
                }
                s.wardenRunning = Warden.installed() ? Warden.running() : nil
            }
            if s.wardenRunning == true {
                s.wardenGated = Warden.gated()
                if let n = Int(PolicyCLI.run(["get", "ops.usage_gate_pct"]).out
                    .trimmingCharacters(in: .whitespacesAndNewlines)) { s.wardenGatePct = n }
            }
            let kanban = servicesShown && Integrations.kanban ? Services.probeHTTP("http://127.0.0.1:5106/?view=waiting") : nil
            s.awakeHolders = Self.sleepHolders()
            group.wait()
            s.jobs = p.jobs; s.wolTargets = p.wolTargets; s.drives = p.drives
            s.devServers = p.devServers; s.portProjects = p.portProjects; s.dbServices = p.dbServices; s.pm2Error = p.pm2Error; s.models = p.models; s.git = p.git; s.remote = p.remote; s.access = p.access
            s.probeReadAt = p.probeReadAt; s.probeFailures = p.probeFailures
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.sbSnapshot = s
                if self.snapshotsDone == 0 {
                    // Read every list tab once at launch, in the background: Hooks so the problem
                    // count is complete, the rest so even a first open shows a filled list.
                    for (tab, read) in catalogReaders where !Visibility.tabHidden(tab) {
                        self.panelStore?.reloadCatalog(tab, read)
                    }
                }
                self.snapshotsDone += 1; self.panelStore?.systemReadOnce = true
                self.panelStore?.systemRefreshing = false
                if !self.kanbanBusy { self.kanbanUp = kanban }
                self.refreshPanel(); self.policyController?.updateDot(problems: self.problems())
                let waiters = self.snapshotWaiters
                self.snapshotWaiters = self.rerunWaiters
                self.rerunWaiters = []
                waiters.forEach { $0() }
                self.snapshotRunning = false
                if self.snapshotAgain {
                    self.snapshotAgain = false
                    self.refreshSnapshot()
                }
            }
        }
    }
    private var snapshotRunning = false
    private var snapshotQueued = false
    private var snapshotAgain = false
    private var snapshotWaiters: [() -> Void] = []
    private var rerunWaiters: [() -> Void] = []
    private var snapshotRunsStarted = 0
    private(set) var snapshotsDone = 0

    /// Other processes holding the Mac awake: pmset's per-process list, minus
    /// macOS's own daemons and this app. A caffeinate is named by the process
    /// it runs for, so "node" rather than "caffeinate".
    static func sleepHolders() -> [String] {
        var holders: [String] = []
        let me = ProcessInfo.processInfo.processName
        let lines = Services.shell("/usr/bin/pmset", ["-g", "assertions"]).split(separator: "\n").map(String.init)
        for (i, line) in lines.enumerated() {
            guard line.contains("PreventUserIdleSystemSleep") || line.contains("PreventSystemSleep"),
                  let open = line.range(of: "("), let close = line.range(of: ")", range: open.upperBound..<line.endIndex)
            else { continue }
            var name = String(line[open.upperBound..<close.lowerBound])
            if name == me || (name.hasSuffix("d") && name == name.lowercased()
                && !name.contains("-") && name.count > 4) { continue }
            if name == "caffeinate", i + 1 < lines.count, let behalf = lines[i + 1].range(of: "on behalf of '") {
                name = (String(lines[i + 1][behalf.upperBound...].prefix { $0 != "'" }) as NSString).lastPathComponent
            } else if name == "caffeinate" {
                name = "claude"   // Claude Code's rolling caffeinate carries no "on behalf of"
            }
            if !holders.contains(name) { holders.append(name) }
        }
        return holders
    }

    private func guardRows() -> [SBRow] {
        guard Integrations.guardHooks || Integrations.claudeCode else { return [] }
        let s = sbSnapshot
        let f = DateFormatter(); f.dateFormat = "d MMM"
        var rows: [SBRow] = []

        // Every gate, opened inside the card: off ones first with the one
        // action that restores them, then the ones that are on.
        if Integrations.guardHooks && !s.gates.isEmpty {
            let offCount = s.gates.filter { if case .on = $0.kind { return false }; return true }.count
            // The gates that are on fold into one row of their own: 60-odd
            // green rows would bury the few that need attention.
            var onRows: [SystemRow] = []
            var children: [SystemRow] = s.gates.compactMap { g in
                switch g.kind {
                case .on:
                    var r = SystemRow(label: g.name, state: .on(menuGreen), note: "on", tip: "This gate is armed.")
                    r.key = "gate-on-" + g.name
                    onRows.append(r)
                    return nil
                case .muted(let m):
                    var r = SystemRow(label: g.name, state: .off,
                                      note: m.mutedAt.map { "muted since \(f.string(from: $0))" } ?? "muted",
                                      tip: "Switched off by ~/.claude/\(m.sentinel). Re-arm deletes that file; muting again stays a deliberate act in a shell.")
                    r.key = "gate-muted-" + g.name
                    r.buttons = [RowButton(label: "Re-arm", kind: .run({ [weak self] in
                        let ok = Guards.rearm(m)
                        self?.refreshSnapshot()
                        return ok ? nil : "~/.claude/\(m.sentinel) could not be removed"
                    }), help: "Re-arm: delete ~/.claude/\(m.sentinel)", doing: "re-arm it")]
                    return r
                case .snoozed(let z):
                    var r = SystemRow(label: g.name, state: .off,
                                      note: "snoozed" + (z.until.map { " until \(f.string(from: $0))" } ?? "")
                                          + (z.scope == "global" ? "" : " · \(z.scope)"),
                                      tip: z.reason.isEmpty ? "Snoozed through hook-snooze.sh." : z.reason)
                    r.key = "gate-snoozed-" + z.id
                    r.buttons = [RowButton(label: "Lift", kind: .run({ [weak self] in
                        let ok = HookSnoozes.lift(z)
                        self?.refreshSnapshot()
                        return ok ? nil : "the snooze is still in force after hook-snooze.sh lift"
                    }), help: "Lift the snooze now", doing: "lift it")]
                    return r
                }
            }
            if !onRows.isEmpty {
                var on = SystemRow(label: "\(onRows.count) on", state: .count(onRows.count, menuGreen),
                                   note: "armed and working", tip: "Every gate that is armed. Click to list them.")
                on.key = "gates-on"
                on.children = onRows
                children.append(on)
            }
            rows.append(SBRow(label: "Gates", badge: offCount == 0 ? .ok : .count(offCount, menuYellow),
                              note: offCount == 0 ? "all \(s.gates.count) on" : "\(offCount) off · \(s.gates.count - offCount) on",
                              tip: "Every hook gate: on, muted by a file, or snoozed with an expiry. Click to open.",
                              children: children))
        }

        // The prompt, not the skip: "on" always means the safer state.
        if Integrations.claudeCode {
            let flags = SettingsFlag.allCases.filter { $0.isSuppressor }
            let suppressed = flags.filter { s.prompts[$0] ?? false }
            let children: [SystemRow] = flags.map { flag in
                let off = s.prompts[flag] ?? false
                return SystemRow(label: flag.label, state: off ? .off : .on(menuGreen),
                                 note: off ? "suppressed" : "asks first",
                                 tip: off ? "Turn on to bring this confirmation back."
                                          : "This prompt is active. Turning it off asks for confirmation first.",
                                 action: { [weak self] in self?.togglePrompt(flag, suppressed: off) })
            }
            rows.append(SBRow(label: "Permission prompts",
                              badge: suppressed.isEmpty ? .ok : .count(suppressed.count, menuYellow),
                              note: suppressed.isEmpty ? "all ask first" : "\(suppressed.count) suppressed in settings.json",
                              tip: "Claude Code's confirmation prompts. Click to open.",
                              children: children))
        }
        return rows
    }


    /// The pm2 services whose return after a restart the panel can switch.
    static let pm2LoginNames = ["kanban", "session-hub"]

    /// The "Start at login" switch under a pm2 service row: what pm2 will really bring
    /// back after a restart, read from its saved list, changed for this service alone.
    private func atLoginRow(_ pm2Name: String, title: String) -> SystemRow {
        let s = sbSnapshot
        let on = s.atLogin?[pm2Name] ?? false
        let note = s.atLogin == nil ? "pm2's saved list could not be read"
            : !s.pm2Agent ? "pm2 itself is not set to start at login" : on ? "comes back after a restart" : "stays off after a restart"
        var r = SystemRow(label: "Start at login", state: on ? .on(menuGreen) : .off, note: note,
                          enabled: s.atLogin != nil && s.pm2Agent,
                          tip: "Whether \(title) starts again by itself after this Mac restarts. Changes only its own entry in pm2's saved list.",
                          action: { [weak self] in
                              DispatchQueue.global(qos: .userInitiated).async {
                                  let err = Self.helperError(Services.run("/usr/bin/env", ["python3", AppPaths.lib("pm2login.py"), "set", pm2Name, on ? "off" : "on"], timeout: 20))
                                  self?.reportFlip("\(title) at login", err)
                                  DispatchQueue.main.async { self?.refreshSnapshot() }
                              }
                          })
        r.icon = "power"
        r.key = "atlogin-" + pm2Name
        return r
    }

    private func serviceRows() -> [SBRow] {
        let s = sbSnapshot
        var rows: [SBRow] = []

        if Integrations.kanban {
            // The kanban board was retired on 2026-12-11; the same pm2 app now serves decision pages only.
            let note = kanbanBusy ? "Working" : kanbanError.map { "couldn't switch: \($0)" }
                ?? (kanbanUp == nil ? "Checking" : kanbanUp! ? "serving :5106" : "not running")
            rows.append(SBRow(label: "Decision Pages", badge: kanbanUp == true ? .on(menuGreen) : .off, note: note,
                              enabled: !kanbanBusy, onClick: { [weak self] in self?.toggleKanban() },
                              tip: "The decision-page server on port 5106: every page and its Submit.",
                              link: "file://\(NSHomeDirectory())/.claude/scripts/statusline/decisions.html",
                              children: [atLoginRow("kanban", title: "decision pages")]))
        }

        if let hub = Integrations.hubScript {
            // Reachability, not just liveness: a listener on a tailnet address
            // that no longer resolves is up and unreachable at once.
            let ok = s.hubReachable == true
            let note = s.hubReachable == nil ? "Checking" : ok ? "serving :5400"
                : s.hubHost != nil ? "up, \(s.hubHost!) unreachable" : "not running"
            rows.append(SBRow(label: "Session Hub", badge: ok ? .on(menuGreen) : .off, note: note,
                              onClick: { [weak self, host = s.hubHost] in
                                  DispatchQueue.global(qos: .utility).async {
                                      // Decide from the hub as it is now, not as the row last drew it.
                                      let up = host.map { Services.probeHTTP("http://\($0):5400/healthz") }
                                          ?? Services.probeHTTP("http://127.0.0.1:5400/healthz")
                                      // A restart waits for the port; the 4 s default killed it midway.
                                      let r = Services.run("/bin/bash", [hub, up ? "stop" : "restart"], timeout: 15)
                                      self?.reportFlip("Session Hub", r.ok ? nil : (r.failure ?? plainErrorText(r.err, fallback: "the session hub did not \(up ? "stop" : "restart")")))
                                      DispatchQueue.main.async { self?.refreshSnapshot() }
                                  }
                              },
                              tip: "The session hub on port 5400: every Claude session's transcript, readable from your phone. Restart it after Tailscale reconnects.",
                              link: s.hubLocal == true ? "http://localhost:5400" : nil,
                              children: [atLoginRow("session-hub", title: "the session hub")]))
        }

        if let up = s.brokerUp {
            rows.append(SBRow(label: "ipc Broker", badge: up ? .on(menuGreen) : .off, note: up ? "up" : "down",
                              enabled: false, tip: "The cross-session message broker. Read-only here: it runs under launchd.",
                              buttons: [RowButton(label: "Copy", kind: .copy("claude-ipc -i"),
                                                  help: "Copy the broker's interactive view command")]))
        }

        // Claude Remote starts through launchd (gcc-claude-rc), the way `lm rc start` and the phone start it:
        // a lease of 8 hours, then it ends itself. A pm2 app of the same name is shown once as a second owner.
        if let job = s.jobs.first(where: { ($0["label"] as? String) == Self.claudeRcLabel }) {
            let viaLaunchd = job["running"] as? Bool ?? false
            // A copy already running under pm2 counts as on, so the switch never starts a second one.
            let viaPm2 = s.claudeRc == "online"
            let on = viaLaunchd || viaPm2
            let script = AppPaths.lib("jobs.py")
            rows.append(SBRow(label: "Claude Remote", badge: on ? .on(menuGreen) : .off,
                              note: viaLaunchd ? "up to 3 sessions, bypass mode"
                                  : viaPm2 ? "running under pm2" : "starts for an 8 hour lease",
                              onClick: { [weak self] in
                                  // launchd and pm2 run through helper processes: seconds, so never on main.
                                  DispatchQueue.global(qos: .userInitiated).async {
                                      let err: String?
                                      if viaLaunchd || !on {
                                          err = Self.helperError(Services.run("/usr/bin/env", ["python3", script, on ? "stop" : "start", Self.claudeRcLabel], timeout: 15))
                                      } else {
                                          err = Services.pm2("stop", "claude-rc")
                                      }
                                      self?.reportFlip("Claude Remote", err)
                                      self?.refreshSnapshot()
                                  }
                              },
                              tip: "Remote Control for claude.ai/code and the Claude app, started through launchd (gcc-claude-rc) as lm rc start and the phone start it. Up to 3 sessions in ~/Code; it ends itself after its 8 hour lease."))
        }

        if let wr = s.wardenRunning {
            rows.append(SBRow(label: "Warden",
                              badge: !wr ? .off : (s.wardenGated ? .on(menuYellow) : .on(menuGreen)),
                              note: !wr ? "paused by you, deltas held"
                                  : (s.wardenGated ? "standing down, usage >\(s.wardenGatePct)% (auto-resumes)" : "beats live"),
                              onClick: { [weak self] in
                                  // a file write, but a disk that stalls must never stall the panel
                                  Self.offMain {
                                      Warden.set(running: !wr)
                                      self?.reportFlip("Warden", Warden.running() == !wr ? nil : "The warden's pause file could not be changed.")
                                      self?.refreshSnapshot()
                                  }
                              },
                              tip: "The session warden. Click toggles YOUR pause. The yellow standing-down state is the usage gate; it clears itself when a window reopens.",
                              buttons: [
                                  RowButton(label: "Transcript", kind: .run({ [weak self] in
                                      guard let sid = Warden.currentSession() else {
                                          return "the warden has no current session yet"
                                      }
                                      // The hub renders the page; start it when it is off, as its own
                                      // Services switch would, rather than sending you there.
                                      let wasDown = !Services.probeHTTP("http://127.0.0.1:5400/healthz")
                                      if let err = Integrations.startHubIfDown() { self?.refreshSnapshot(); return err }
                                      if wasDown { self?.refreshSnapshot() }
                                      DispatchQueue.main.async { TranscriptWindow.show(sessionID: sid, title: "Warden transcript") }
                                      return nil
                                  }), help: "The warden's session; starts the hub if off",
                                            icon: "text.bubble", doing: "open the warden's transcript"),
                                  RowButton(label: "Copy", kind: .copy("claude-warden open"),
                                            help: "Copy a command that opens a separate fork"),
                              ]))
        }
        return rows
    }

    private func sessionRows() -> [SBRow] {
        let rows = [SBRow(label: "Keep Awake", badge: keepAwakeOn ? .on(menuTeal) : .off,
                          note: keepAwakeOn ? "sleep blocked"
                              : (sbSnapshot.awakeHolders.isEmpty ? "system may sleep"
                                 : "also held awake by " + sbSnapshot.awakeHolders.joined(separator: ", ")),
                          onClick: { [weak self] in
                              guard let self = self else { return }
                              self.setKeepAwake(!self.keepAwakeOn)
                              self.refreshPanel()
                          },
                          tip: "Prevent idle system sleep so remote sessions stay connected on battery. The display still sleeps and locks normally."),
                    SBRow(label: "Keep Screen On", badge: keepScreenOn ? .on(menuTeal) : .off,
                          note: keepScreenOn ? "no sleep, no lock" : "screen may sleep",
                          onClick: { [weak self] in
                              guard let self = self else { return }
                              self.setKeepScreen(!self.keepScreenOn)
                              self.refreshPanel()
                          },
                          tip: "Keep the screen lit and unlocked while nobody touches the Mac. Anyone nearby can use it.")]
        // The "Board sync" switch went with the kanban board (retired 2026-12-11): it synced todos to it.
        return rows
    }

    /// What every new Claude session loads. Changes apply from the next new
    /// session; a running one keeps what it started with.
    private func contextRows() -> [SBRow] {
        var rows: [SBRow] = []
        if let on = sbSnapshot.connectorsOn {
            rows.append(SBRow(label: "claude.ai connectors", badge: on ? .on(menuGreen) : .off,
                              note: on ? "load in new sessions" : "off from the next new session",
                              onClick: { [weak self] in
                                  Self.offMain {
                                      let ok = ContextSwitches.setConnectors(on: !on)
                                      self?.reportFlip("claude.ai connectors", ok ? nil : Settings.lastError)
                                      self?.refreshSnapshot()
                                  }
                              },
                              tip: "Vercel, Linear, Figma, Slack and the other claude.ai connectors. Off keeps their tool names and instructions out of every new session. Sets disableClaudeAiConnectors in ~/.claude/settings.json."))
        }
        if let on = sbSnapshot.browserToolsOn {
            rows.append(SBRow(label: "Browser tools", badge: on ? .on(menuGreen) : .off,
                              note: on ? "Playwright, Chrome DevTools" : "off from the next new session",
                              onClick: { [weak self] in
                                  Self.offMain {
                                      let ok = ContextSwitches.setBrowserTools(on: !on)
                                      self?.reportFlip("Browser tools", ok ? nil : Settings.lastError)
                                      self?.refreshSnapshot()
                                  }
                              },
                              tip: "The Playwright and Chrome DevTools plugins, whose browser MCP servers load into every new session. Turning them off also hides their skills."))
        }
        return rows
    }

    // ── Permission prompts ───────────────────────────────────────────────────

    private func togglePrompt(_ flag: SettingsFlag, suppressed: Bool) {
        if suppressed {
            if !Settings.write(key: flag.rawValue, value: false) { warnSettingsRefused() }
            refreshSnapshot()
            return
        }
        let a = NSAlert()
        a.messageText = "Suppress the \(flag.label.lowercased())?"
        a.informativeText = "This removes a confirmation step for every session on this machine, not just this one."
        a.alertStyle = .warning
        a.addButton(withTitle: "Suppress")
        a.addButton(withTitle: "Cancel")
        Front.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if !Settings.write(key: flag.rawValue, value: true) { warnSettingsRefused() }
        refreshSnapshot()
    }

    private func warnSettingsRefused() {
        let a = NSAlert()
        a.messageText = "That setting was not changed"
        a.informativeText = Settings.lastError ?? "Claude's settings.json could not be written."
        a.alertStyle = .informational
        Front.activate()
        a.runModal()
    }

    /// Runs a small file change off the main thread in the running app. A headless `--act` presses the
    /// row and exits as soon as it returns, so there the work is done in place.
    static func offMain(_ work: @escaping () -> Void) {
        if CommandLine.arguments.contains("--act") { work() } else { DispatchQueue.global(qos: .userInitiated).async(execute: work) }
    }

    /// A switch click that failed puts its reason on the row (and in the Problems
    /// list) until the next flip, so "did not turn on" never arrives without a cause.
    func reportFlip(_ label: String, _ error: String?) {
        guard let error = error else { return }
        dwarn("\(label): \(error)")
        DispatchQueue.main.async { [weak self] in
            self?.timerFailures[label] = error
            self?.refreshPanel()
        }
    }

    // ── The Machine tab ──────────────────────────────────────────────────────

    /// Hand the panel a fresh set of rows. Hops a tick because a row can
    /// trigger this from inside its own click handler.
    func refreshPanel() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            guard let store = self.panelStore else { return }
            // each list is published only when it reads differently from the one on screen
            let system = MainWatch.timed("rows: machine") { self.panelSystemGroups() }
            let remote = MainWatch.timed("rows: remote") { self.panelRemoteGroups() }
            let tailscale = MainWatch.timed("rows: tailscale") { self.panelTailscaleGroups() }
            MainWatch.timed("rows: compare") { store.setMachineRows(system: system, remote: remote, tailscale: tailscale) }
            MainWatch.timed("rows: needs") { store.setNeeds(self.sbSnapshot.needs) { [weak self] in self?.refreshSnapshot() } }
        }
    }

    func panelSystemGroups() -> [SystemGroup] {
        allSystemGroups().filter { !Visibility.groupHidden($0.title) }
    }

    /// Every Machine group, hidden ones too: the timer engine still owns their switches.
    private func allSystemGroups() -> [SystemGroup] {
        var out: [SystemGroup] = []
        for (title, rows) in [("Guards", guardRows()), ("Context", contextRows())] where !rows.isEmpty {
            out.append(SystemGroup(title: title, rows: rows.map(systemRow(from:))))
        }
        out += servicesGroups()
        // A helper-backed group shows while it has rows or while its helper is
        // failing, so a broken read never looks like "nothing there".
        for (title, helper, rows) in [("Repos", "gitscan.py", gitRows()), ("Drives", "drives.py", driveRows())] {
            let st = probeStatus(helper)
            if !rows.isEmpty || st != nil { out.append(SystemGroup(title: title, rows: rows, status: st)) }
        }
        out.append(SystemGroup(title: "Session", rows: sessionRows().map(systemRow(from:)) + [wakeOnLANRow()], status: probeStatus("wol.py")))
        return out
    }

    /// What runs on this Mac and the devices around it, joined into one record each and grouped by what the owner does with it.
    /// Clock jobs go to the Schedules tab; everything else is a section here.
    private func servicesGroups() -> [SystemGroup] {
        var records = WhatRuns.merge(serviceEntries())
        // --demo-down draws the stopped state from a fixture, so a picture never needs a real service stopped
        if CommandLine.arguments.contains("--demo-down") { records = WhatRuns.demoDown(records) }
        var extras = WhatRuns.ServicesExtras()
        let dev = devServerEntries()
        extras.oneOffs = dev.oneOffs
        extras.projects = dev.projects
        extras.modelExtras = modelEntries().extras
        for (title, helper) in [("Background", "jobs.py"), ("Databases", "dbservices.py"), ("Dev servers", "devservers.py"), ("Models", "models.py")] {
            var st = probeStatus(helper)
            if st == nil, helper == "devservers.py", let why = sbSnapshot.pm2Error {
                st = .stale(Date(), why + ", so pm2 states are unknown")
            }
            if let st { extras.statuses[title] = st }
        }
        return WhatRuns.servicesGroups(records, extras: extras)
    }

    /// The Machine tab as text, for checking the rows without a screen.
    func dumpSwitchboard() -> String {
        let groups = panelSystemGroupsFresh() + panelRemoteGroups().map { SystemGroup(title: "Remote · " + $0.title, rows: $0.rows) }
        var out = ["SWITCHBOARD DUMP"]
        for g in groups {
            out.append("\n\(g.title.uppercased())")
            switch g.status {
            case .stale(let d, let why)?: out.append("  status: stale, last read \(age(d)): \(why)")
            case .failed(let why)?: out.append("  status: failed: \(why)")
            default: break
            }
            for r in g.rows {
                let badge: String
                switch r.state {
                case .on: badge = "[on]"
                case .off: badge = "(off)"
                case .count(let n, _): badge = "[\(n)]"
                case .ok: badge = "(ok)"
                }
                let affordance = r.menu != nil ? "submenu" : (r.action != nil ? "click" : "readonly")
                out.append(String(format: "  %-20@ %-6@ %-28@ %@%@%@", r.label as NSString, badge as NSString,
                                  r.note as NSString, affordance as NSString, (r.enabled ? "" : " disabled") as NSString,
                                  r.buttons.map { "  [\($0.label)]" }.joined() as NSString))
                if let link = r.link { out.append("      link: \(link)") }
                for c in r.children {
                    let cb: String
                    switch c.state {
                    case .on: cb = "[on]"; case .off: cb = "(off)"
                    case .count(let n, _): cb = "[\(n)]"; case .ok: cb = "(ok)"
                    }
                    out.append(String(format: "      · %-26@ %-6@ %@%@", c.label as NSString, cb as NSString,
                                      c.note as NSString,
                                      ((c.buttonLabel.map { "  [\($0)]" } ?? "") + c.buttons.map { "  [\($0.label)]" }.joined()) as NSString))
                }
            }
        }
        out.append("\nsnapshot: muted=\(sbSnapshot.muted.count) approvals=\(sbSnapshot.approvals.count) "
                   + "jobs=\(sbSnapshot.jobs.count) wol=\(sbSnapshot.wolTargets.count) lib=\(AppPaths.libDir)")
        return out.joined(separator: "\n")
    }

    /// Fresh rows for a headless run: same probe the panel uses, waited on by
    /// pumping the runloop the probe completes on.
    func panelSystemGroupsFresh() -> [SystemGroup] {
        var done = false
        refreshSnapshot { done = true }
        let deadline = Date().addingTimeInterval(20)
        while !done && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return panelSystemGroups()
    }

    // ── What runs: the adapters ──────────────────────────────────────────────
    // Each registry hands its entries to `WhatRuns.merge`; the rows below keep the buttons, confirms and
    // child rows the Runtime tab has always had, and the merge makes one record of a thing several list.

    /// launchd's name for Claude Remote: what `lm rc start` and the phone start, with its 8 hour lease.
    static let claudeRcLabel = "com.alcatraz.gcc-claude-rc"

    /// A Machine row from the dropdown's row shape. Timers and failures stay keyed by the row's own label, so a
    /// renamed row still finds its timed flip.
    private func systemRow(from r: SBRow) -> SystemRow {
        let state: SystemRow.State
        switch r.badge {
        case .on(let c): state = .on(c)
        case .off: state = .off
        case .count(let n, let c): state = .count(n, c)
        case .ok: state = .ok
        }
        let failed = timerFailures[r.label]
        // A manual flip clears a timer failure: the owner has taken it from here.
        let onClick: (() -> Void)? = r.onClick.map { act in { [weak self] in self?.timerFailures[r.label] = nil; act() } }
        var row = SystemRow(label: r.label, state: state, note: failed.map { "⚠︎ " + $0 } ?? r.note, enabled: r.enabled,
                            tip: r.tip, link: r.link, action: onClick, menu: r.submenu)
        row.children = r.children
        row.buttons = r.buttons
        if row.isSwitch && r.enabled {
            row.timerKey = r.label
            row.timer = systemTimers[r.label]
        }
        return row
    }

    /// Every record Services draws, before the join: the service rows, launchd, Homebrew, the port ledger, the models, csync's apps.
    private func serviceEntries() -> [RunningRecord] {
        let s = sbSnapshot
        var out: [RunningRecord] = []
        for sb in serviceRows() {
            let row = systemRow(from: sb)
            switch sb.label {
            case "Decision Pages":
                out.append(RunningRecord(name: sb.label, kind: .page, lifetime: .alwaysOn, state: kanbanUp.map { $0 ? .running : .stopped } ?? .unknown,
                                     owner: .serviceRow, row: row, pm2: "decision-pages", ports: [5106]))
            case "Session Hub":
                out.append(RunningRecord(name: sb.label, kind: .page, lifetime: .alwaysOn, state: s.hubReachable.map { $0 ? .running : .stopped } ?? .unknown,
                                     owner: .serviceRow, row: row, ports: [5400]))
            case "ipc Broker":
                out.append(RunningRecord(name: sb.label, kind: .daemon, lifetime: .alwaysOn, state: s.brokerUp.map { $0 ? .running : .stopped } ?? .unknown,
                                     owner: .serviceRow, row: row, launchd: "com.alcatraz.claude-ipc"))
            case "Claude Remote":
                let on = (s.jobs.first { ($0["label"] as? String) == Self.claudeRcLabel }?["running"] as? Bool ?? false)
                    || s.claudeRc == "online"
                out.append(RunningRecord(name: sb.label, kind: .daemon, lifetime: .onDemand, state: on ? .running : .stopped,
                                     owner: .serviceRow, row: row, launchd: Self.claudeRcLabel))
            case "Warden":
                out.append(RunningRecord(name: sb.label, kind: .daemon, lifetime: .alwaysOn, state: s.wardenRunning == true ? .running : .disabled,
                                     owner: .serviceRow, row: row))
            default:
                break
            }
        }
        // The pm2 app of the same name is a second owner of Claude Remote, shown once and never started from the row.
        if let cr = s.claudeRc {
            var info = SystemRow(label: "claude-rc (pm2)", state: cr == "online" ? .on(menuYellow) : .off,
                                 note: cr == "online" ? "also running as a pm2 app, started outside this row" : "a pm2 app, \(cr)",
                                 tip: "The row above starts Claude Remote through launchd (gcc-claude-rc). While this pm2 copy runs, the row reads on, and turning it off stops this copy and its sessions.")
            info.key = "claude-rc-pm2"
            info.showsBadge = false
            info.noteLines = 0
            var rec = RunningRecord(name: "claude-rc", kind: .daemon, lifetime: .onDemand, state: .unknown, owner: .pm2, row: info, pm2: "claude-rc")
            rec.asChild = true
            out.append(rec)
        }
        let launchd = s.jobs.map(WhatRuns.launchdEntry)
        out += launchd
        let byLabel = Dictionary(launchd.compactMap { e in e.launchd.map { ($0, e) } }, uniquingKeysWith: { a, _ in a })
        for (name, r) in s.registry where r["kind"] as? String == "custom" || r["fire_at"] as? String == "custom-schedule" {
            if let e = WhatRuns.registryEntry(name: name, r, jobsByLabel: byLabel) { out.append(e) }
        }
        out += databaseEntries()
        out += devServerEntries().records
        out += modelEntries().records
        out += s.csyncApps.compactMap { WhatRuns.appEntry($0) }
        for h in (s.remote["hosts"] as? [[String: Any]] ?? []) where h["status"] as? String == "online" {
            let name = h["name"] as? String ?? "?"
            out += (h["apps"] as? [[String: Any]] ?? []).compactMap { WhatRuns.appEntry($0, device: name) }
        }
        return out
    }

    /// mongod, redis, nginx and the like: up or down, their ports, data and log, a connection string to copy. Stop and Restart ask first.
    private func databaseEntries() -> [RunningRecord] {
        let script = AppPaths.lib("dbservices.py")
        return sbSnapshot.dbServices.map { s in
            let label = s["label"] as? String ?? "?", name = s["name"] as? String ?? label
            let on = s["running"] as? Bool ?? false
            let loaded = s["loaded"] as? Bool ?? false
            let ports = (s["ports"] as? [Int] ?? [])
            let portWords = ports.map { ":\($0)" }.joined(separator: " ")
            let act: (String) -> () -> String? = { [weak self] verb in {
                let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script, verb, label], timeout: 25))
                self?.refreshSnapshot()
                return err
            } }
            var r = SystemRow(label: name, state: on ? .on(menuGreen) : .off,
                              note: on ? [portWords, (s["pid"] as? Int).map { "pid \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }
                                      .joined(separator: " · ")
                                   : loaded ? "loaded, not running" : "stopped",
                              tip: "Runs from \(abbreviateHome(s["plist"] as? String ?? "")) under launchd")
            r.key = "db-" + label; r.labelIsName = true
            if on {
                r.buttons = [
                    RowButton(label: "Stop", kind: .run(act("stop")), help: "Stop \(name); off until Start or next login",
                              doing: "stop \(name)",
                              confirm: "Stop \(name)? Apps connected to it lose their connection. Start it again from here."),
                    RowButton(label: "Restart", kind: .run(act("restart")), help: "Restart \(name)", icon: "arrow.clockwise",
                              doing: "restart \(name)",
                              confirm: "Restart \(name)? Open connections drop while it comes back."),
                ]
            } else {
                r.buttons = [RowButton(label: "Start", kind: .run(act("start")), help: "Start \(name)", doing: "start \(name)")]
            }
            if let d = s["svc"] as? [String: Any] { Self.onDemand(&r, name: name, on: on, d) { [weak self] in self?.refreshSnapshot() } }
            if let c = s["connect"] as? String {
                r.buttons.append(RowButton(label: "Copy", kind: .copy(c), help: "Copy \(c)"))
            }
            if let log = s["log"] as? String {
                r.buttons.append(RowButton(label: "Open", kind: .run({ Self.openPath(log, missing: "its log is not there yet") }),
                                           help: "Open its log"))
            }
            let facts: [(String, String?)] = [("Ports", portWords.isEmpty ? nil : portWords), ("Data", s["data"] as? String),
                                              ("Log", s["log"] as? String), ("launchd label", label)]
            r.children = facts.compactMap { k, v in
                guard let v = v else { return nil }
                var c = SystemRow(label: k, state: .off, note: v, tip: v)
                c.key = r.key! + "-" + k
                c.showsBadge = false
                c.noteLines = 0
                c.buttons = [RowButton(label: "Copy", kind: .copy(v), help: "Copy \(v)")]
                return c
            }
            return RunningRecord(name: name, kind: .database, lifetime: on || loaded ? .alwaysOn : .onDemand,
                             state: on ? .running : loaded ? .stopped : .notLoaded, owner: .brew, row: r, launchd: label, ports: ports)
        }
    }

    /// A database svc starts when an agent needs it: how long it has sat unused against its limit, or the hold keeping
    /// it up, and Start, Stop and Hold through svc, so a start here counts as a start there.
    static func onDemand(_ r: inout SystemRow, name: String, on: Bool, _ d: [String: Any], refresh: @escaping () -> Void) {
        let svc = NSHomeDirectory() + "/.claude/scripts/dev-servers/svc.sh"
        func run(_ args: [String]) -> () -> String? { {
            let err = Self.helperError(Services.run("/bin/bash", [svc] + args, timeout: 60))
            refresh()
            return err
        } }
        let limit = (d["limit_h"] as? Double).map { String(format: "%gh", $0) } ?? "12h"
        var facts: [String] = []
        if let h = d["hold"] as? [String: Any], let until = h["until"] as? Double {
            facts.append("held until " + whenTime(Date(timeIntervalSince1970: until)) + ((h["why"] as? String).map { ": " + $0 } ?? ""))
        } else if on, let used = d["unused_h"] as? Double {
            facts.append((d["connections"] as? Int ?? 0) > 0 ? "in use" : String(format: "unused %.1fh of %@", used, limit))
        } else if !on {
            facts.append("starts when an agent needs it")
        }
        r = r.with(note: ([r.note == "stopped" ? "" : r.note] + facts).filter { !$0.isEmpty }.joined(separator: " · "))
        r.buttons = on
            ? [RowButton(label: "Stop", kind: .run(run(["down", name])), help: "Stop \(name); the data stays", doing: "stop \(name)",
                         confirm: "Stop \(name)? Apps connected to it lose their connection."),
               RowButton(label: "Hold", kind: .ask(placeholder: "2d migration test", { line in
                   let words = line.split(separator: " ", maxSplits: 1).map(String.init)
                   guard words.count == 2 else { return "a length and a reason, such as 2d migration test" }
                   return run(["hold", name, words[0], words[1]])()
               }), help: "Keep it up past \(limit) unused", icon: "pin")]
            : [RowButton(label: "Start", kind: .run(run(["need", name])), help: "Start \(name)", doing: "start \(name)")]
        if d["hold"] is [String: Any] {
            r.buttons.append(RowButton(label: "Release", kind: .run(run(["release", name])), help: "End the hold", icon: "pin.slash"))
        }
    }

    /// The port ledger: your pinned ports (tier 1), local services (tier 2) and one-off demos (tier 3).
    /// See features/dev-servers.md. A one-off is a record only while it runs; the rest are the summary row's count.
    /// A project's own ports come back as one row per project and are left out of the other two.
    private func devServerEntries() -> (records: [RunningRecord], oneOffs: SystemRow?, projects: [SystemRow]) {
        let owned = sbSnapshot.portProjects
        func ports(_ p: [String: Any]) -> [[String: Any]] { p["ports"] as? [[String: Any]] ?? [] }
        let theirs = Set(owned.flatMap(ports).compactMap { $0["port"] as? Int })
        let ledger = sbSnapshot.devServers
        let all = ledger.filter { !theirs.contains($0["port"] as? Int ?? 0) }
        guard !ledger.isEmpty || !owned.isEmpty else { return ([], nil, []) }
        let script = AppPaths.lib("devservers.py")
        let known = Set(sbSnapshot.jobs.compactMap { $0["label"] as? String })
        func live(_ s: [String: Any]) -> Bool { s["live"] as? Bool ?? false }
        let act: (String, String) -> () -> String? = { [weak self] verb, name in {
            let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script, verb, name], timeout: 20))
            self?.refreshSnapshot()
            return err
        } }
        func serverRow(_ s: [String: Any]) -> SystemRow {
            let port = s["port"] as? Int ?? 0, name = s["name"] as? String ?? "?"
            let pm2 = s["pm2"] as? String, on = live(s)
            let how = pm2 == "online" ? "pm2" : on ? (pm2 == nil ? "running" : "running outside pm2")
                : pm2 != nil ? "pm2, \(pm2!)" : "not running"
            var r = SystemRow(label: name, state: on ? .on(menuGreen) : .off, note: ":\(port) · \(how)",
                              tip: (s["note"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Claimed in the port ledger",
                              link: on ? "http://localhost:\(port)" : nil)
            r.key = "dev-\(port)"; r.labelIsName = true
            let owner = s["launchd"] as? String
            if pm2 == "online" {
                r.buttons = [RowButton(label: "Stop", kind: .run(act("stop", name)), help: "pm2 stop \(name)")]
            } else if pm2 != nil && !on {
                r.buttons = [RowButton(label: "Start", kind: .run(act("start", name)), help: "pm2 start \(name)")]
            } else if on, let owner = owner {
                // Killing a launchd job's server only makes launchd start it again. jobs.py never lists an
                // Apple job, so a Disable on one could only fail; it is left off.
                if known.contains(owner) {
                    r.buttons = [RowButton(label: "Disable", kind: .run({
                        let err = Self.helperError(Services.run("/usr/bin/env", ["python3", AppPaths.lib("jobs.py"), "disable", owner], timeout: 20))
                        WhatRuns.refresh()
                        return err
                    }), help: "Stop and keep off; launchd name \(owner)", doing: "disable \(owner)",
                       confirm: "Stop \(name) and keep it off? launchd runs it as \(owner), so it would come back after a kill. Enable it again under Services.")]
                }
            } else if on {
                r.buttons = [RowButton(label: "Kill", kind: .run(act("kill", "\(port)")),
                                       help: "Stop the process listening on :\(port)", doing: "stop \(name)",
                                       confirm: "Stop \(name) on :\(port)? Nothing restarts it.")]
            }
            return r
        }
        let projects = owned.map { p -> SystemRow in
            let base = p["base"] as? Int ?? 0, mine = ports(p)
            let up = mine.filter { $0["running"] as? Bool ?? false }
            var r = SystemRow(label: p["project"] as? String ?? "?", state: up.isEmpty ? .off : .count(up.count, menuGreen),
                              note: ":\(base)\u{2013}\(base + 9) \u{00B7} " + (up.isEmpty ? "nothing running" : up.compactMap { $0["name"] as? String }.joined(separator: ", ")),
                              tip: p["path"] as? String ?? "")
            r.key = "project-\(base)"; r.labelIsName = true
            r.phone["running"] = !up.isEmpty
            r.children = mine.map { m in
                var s = ledger.first { $0["port"] as? Int == m["port"] as? Int } ?? [:]
                s["port"] = m["port"]; s["name"] = s["pm2"] is String ? s["name"] : m["name"]; s["live"] = m["running"]
                return serverRow(s)
            }
            return r
        }
        var records: [RunningRecord] = []
        for s in all where (s["tier"] as? Int) != 3 {
            let port = s["port"] as? Int ?? 0, tier = s["tier"] as? Int ?? 2
            let pm2 = s["pm2"] as? String
            let home = WhatRuns.homePorts.contains(port)
            let name = s["name"] as? String ?? "?"
            records.append(RunningRecord(name: name, kind: home ? .page : .devServer, lifetime: home ? .alwaysOn : .onDemand,
                                     state: live(s) ? .running : .stopped, owner: .portLedger, row: serverRow(s),
                                     pm2: pm2 == nil ? nil : name, ports: [port], tier: tier))
        }

        let oneOffs = all.filter { ($0["tier"] as? Int) == 3 }
        var summary: SystemRow? = nil
        if !oneOffs.isEmpty {
            let up = oneOffs.filter(live)
            let expired = oneOffs.filter { $0["expired"] as? Bool ?? false }
            let expiredLive = expired.filter(live).compactMap { s -> String? in
                guard let n = s["name"] as? String, let p = s["port"] as? Int else { return nil }
                return "\(n) (:\(p))"
            }
            var r = SystemRow(label: "One-offs", state: up.isEmpty ? .off : .count(up.count, expiredLive.isEmpty ? menuGreen : menuYellow),
                              note: "\(up.count) running · \(expired.count) expired"
                                  + (expiredLive.isEmpty ? "" : ", \(expiredLive.count) still running"),
                              tip: "Tier 3: demos and previews on 62xx with a time limit. Reap stops the expired ones and records how to revive each.")
            r.key = "dev-oneoffs"
            r.children = up.map(serverRow)
            if !expired.isEmpty {
                r.buttons = [RowButton(label: "Reap", kind: .run({ [weak self] in
                    let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script, "reap"], timeout: 40))
                    self?.refreshSnapshot()
                    return err
                }), help: "Stop expired one-offs; ports.sh revive brings one back",
                   confirm: "Reap \(expired.count) expired one-offs?"
                       + (expiredLive.isEmpty ? "" : " This stops \(expiredLive.joined(separator: ", ")), which is still running.")
                       + " Each can be revived with ports.sh revive.")]
            }
            summary = r
        }
        return (records, summary, projects)
    }

    // ── Models: the lm suite ─────────────────────────────────────────────────

    /// What the local models hold in memory, and the watchdog that protects the rest of the Mac from them.
    /// Ollama is a record (it joins its launchd job); the rest are facts about the models, listed after it.
    private func modelEntries() -> (records: [RunningRecord], extras: [SystemRow]) {
        let m = sbSnapshot.models
        guard m["suite"] as? Bool == true else { return ([], []) }
        let script = AppPaths.lib("models.py")
        let run: ([String]) -> () -> String? = { [weak self] args in {
            let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script] + args, timeout: 130))
            self?.refreshSnapshot()
            return err
        } }
        var extras: [SystemRow] = []

        let up = m["ollama"] as? Bool ?? false
        let resident = m["resident"] as? [[String: Any]] ?? []
        let gb = resident.reduce(0.0) { $0 + ($1["gb"] as? Double ?? 0) }
        var ollama = SystemRow(label: "Ollama", state: !up ? .off : resident.isEmpty ? .ok : .count(resident.count, menuTeal),
                               note: !up ? "not running" : resident.isEmpty ? "no models loaded"
                                   : "\(resident.count) loaded · \(String(format: "%.1f", gb)) GB",
                               tip: "Models Ollama holds in memory, and how long each stays. Click to open.")
        ollama.key = "models-ollama"
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        ollama.children = resident.map { r in
            let name = r["name"] as? String ?? "?"
            let until = (r["until"] as? String).flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            // Ollama reports a pinned-forever model as expiring in the year 2318.
            let stay = until.map { $0.timeIntervalSinceNow > 86400 * 365 ? "stays loaded" : "unloads in \(countdownText(to: $0, now: Date()))" } ?? ""
            var c = SystemRow(label: name, state: .on(menuTeal),
                              note: "\(r["gb"] as? Double ?? 0) GB" + (stay.isEmpty ? "" : " · \(stay)") + " · click to change",
                              tip: "Resident in Ollama. Click to choose how long it stays loaded.")
            c.key = "model-" + name; c.labelIsName = true
            c.buttons = [RowButton(label: "Unload", kind: .run(run(["unload", name])), help: "Free its memory now")]
            // how long it stays: the same leases `warm on <model> <time>` gives
            c.menu = {
                let menu = NSMenu()
                menu.addItem(withTitle: "Keep \(name) loaded for", action: nil, keyEquivalent: "").isEnabled = false
                for (title, ttl) in [("15 minutes", "15m"), ("1 hour", "1h"), ("4 hours", "4h"), ("Until I unload it", "forever")] {
                    menu.addItem(ClosureMenuItem(title) { DispatchQueue.global(qos: .userInitiated).async { _ = run(["keep", name, ttl])() } })
                }
                menu.addItem(.separator())
                menu.addItem(ClosureMenuItem("Unload now") { DispatchQueue.global(qos: .userInitiated).async { _ = run(["unload", name])() } })
                return menu
            }
            return c
        }
        if resident.count > 1 {
            var all = SystemRow(label: "Every loaded model", state: .off, note: "\(resident.count) loaded",
                                tip: "Same as warm off all: back to nothing loaded.")
            all.key = "models-all"
            all.showsBadge = false
            all.buttons = [RowButton(label: "Unload all", kind: .run(run(["unload-all"])), help: "warm off all")]
            ollama.children.append(all)
        }
        if up, let warm = m["warm_model"] as? String {
            let on = m["warm"] as? Bool ?? false
            // A button, not a switch: loading takes longer than a switch waits
            // for confirmation, and the button waits for the real answer.
            var w = SystemRow(label: "Warm companion", state: on ? .on(menuGreen) : .off,
                              note: on ? "\(warm) loaded" : "\(warm), loads on first use",
                              tip: "lm's small default model, kept loaded so local calls answer at once. Same as warm on / warm off.")
            w.key = "models-warm"
            w.buttons = [RowButton(label: on ? "Unload" : "Load", kind: .run(run(["warm", on ? "off" : "on"])),
                                   help: on ? "warm off" : "warm on: load it and keep it loaded")]
            if on { w.buttons.append(RowButton(label: "Reload", kind: .run(run(["warm", "restart"])), help: "warm restart: unload, then load again")) }
            ollama.children.append(w)
        }
        // The server's own defaults, fixed where it starts; shown so the owner knows what happens untouched.
        if up, let pol = m["policy"] as? [String: String], !pol.isEmpty {
            let idle = pol["keep_alive"].map { $0 == "0" ? "idle models unload at once" : "idle models stay \($0)" }
            let most = pol["max_loaded"].map { "at most \($0) loaded at a time" }
            var p = SystemRow(label: "Default eviction", state: .off, note: [idle, most].compactMap { $0 }.joined(separator: " · "),
                              tip: "Set in ~/Code/local-models/bin/lm-serve (OLLAMA_KEEP_ALIVE, OLLAMA_MAX_LOADED_MODELS); a restart of the server applies a change.")
            p.key = "models-policy"
            p.showsBadge = false
            ollama.children.append(p)
        }
        let record = RunningRecord(name: "Ollama", kind: .model, lifetime: .onDemand, state: up ? .running : .stopped, owner: .lm,
                               row: ollama, keys: ["x:ollama"])

        let pressure = m["pressure"] as? String ?? "unknown"
        var p = SystemRow(label: "Memory pressure",
                          state: pressure == "normal" ? .ok : .on(pressure == "warn" ? menuYellow : menuRed),
                          note: pressure, tip: "macOS's own memory pressure level. At critical it starts killing apps.")
        p.key = "models-pressure"
        extras.append(p)

        let guardOn = m["guard"] as? Bool ?? false
        var g = SystemRow(label: "mem-guard", state: guardOn ? .on(menuGreen) : .off,
                          note: guardOn ? "watching" : "off",
                          tip: "Stops the largest model before macOS runs out of memory and kills other apps. Runs up to 2 hours per start.",
                          action: {
                              DispatchQueue.global(qos: .userInitiated).async { _ = run(["guard", guardOn ? "off" : "on"])() }
                          })
        g.key = "models-guard"
        extras.append(g)

        let mlx = m["mlx"] as? [[String: Any]] ?? []
        if !mlx.isEmpty {
            var j = SystemRow(label: "mlx jobs", state: .count(mlx.count, menuTeal),
                              note: mlx.compactMap { $0["what"] as? String }.joined(separator: ", "),
                              tip: "Image and vision jobs running outside Ollama (see, imagine).")
            j.key = "models-mlx"
            extras.append(j)
        }
        return ([record], extras)
    }

    // ── Drives: external disks and disk images ───────────────────────────────

    /// One row per attached drive, with its format and free space. The group
    /// is absent when nothing is attached.
    private func driveRows() -> [SystemRow] {
        let script = AppPaths.lib("drives.py")
        return sbSnapshot.drives.map { d in
            let name = d["name"] as? String ?? "?", mount = d["mount"] as? String ?? ""
            let disk = d["disk"] as? String ?? ""
            let total = d["total_gb"] as? Double ?? 0, free = d["free_gb"] as? Double ?? 0
            let kind = (d["image"] as? Bool ?? false) ? "disk image" : (d["protocol"] as? String ?? "external")
            var r = SystemRow(label: name, state: .on(menuTeal),
                              // Free space means nothing on a read-only volume (an installer image).
                              note: "\(kind) · \(d["format"] as? String ?? "?") · "
                                  + ((d["writable"] as? Bool ?? true)
                                     ? String(format: "%.1f of %.1f GB free", free, total)
                                     : String(format: "%.1f GB · read-only", total)),
                              tip: "\(mount) · \(disk)")
            r.key = "drive-" + mount; r.labelIsName = true
            r.showsBadge = false
            r.buttons = [RowButton(label: "Finder", kind: .run({ Self.openPath(mount, missing: "this drive is no longer mounted") }),
                                   help: "Open in Finder")]
            if d["ejectable"] as? Bool ?? true {
                r.buttons.append(RowButton(label: "Eject", kind: .run({ [weak self] in
                    let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script, "eject", disk], timeout: 70))
                    self?.refreshSnapshot()
                    return err
                }), help: "Eject \(disk) and every volume on it", doing: "eject \(name)"))
            }
            r.buttons.append(RowButton(label: "Disk Utility", kind: .run({
                DispatchQueue.main.async {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app"))
                }
                return nil
            }), help: "Open Disk Utility, for formatting and repair"))
            return r
        }
    }

    // ── Code: git repositories under ~/Code ──────────────────────────────────

    /// Repositories that need attention, folded by what needs doing: commits
    /// not pushed, changes not committed, and detached or prunable checkouts.
    private func gitRows() -> [SystemRow] {
        let g = sbSnapshot.git
        guard let repos = g["repos"] as? [[String: Any]] else { return [] }
        let script = AppPaths.lib("gitscan.py")
        let editor = ["/Applications/Zed.app", "/Applications/Visual Studio Code.app", "/Applications/Cursor.app"]
            .first { FileManager.default.fileExists(atPath: $0) }
        func repoRow(_ r: [String: Any]) -> SystemRow {
            let path = r["path"] as? String ?? ""
            let ahead = r["ahead"] as? Int ?? 0, behind = r["behind"] as? Int ?? 0, dirty = r["dirty"] as? Int ?? 0
            let prunable = r["prunable"] as? Int ?? 0, stashes = r["stashes"] as? Int ?? 0
            let bits: [String?] = [
                (r["detached"] as? Bool ?? false) ? "detached" : r["branch"] as? String,
                ahead > 0 ? "\(ahead) unpushed" : nil,
                behind > 0 ? "\(behind) behind" : nil,
                dirty > 0 ? "\(dirty) changed" : nil,
                stashes > 0 ? "\(stashes) stashed" : nil,
                prunable > 0 ? "\(prunable) prunable worktree\(prunable == 1 ? "" : "s")" : nil,
                r["error"] as? String,
            ]
            var row = SystemRow(label: r["name"] as? String ?? path, state: .off,
                                note: bits.compactMap { $0 }.joined(separator: " · "), tip: path)
            row.key = "repo-" + path; row.labelIsName = true
            row.showsBadge = false
            row.buttons = [
                RowButton(label: "Finder", kind: .run({ Self.openPath(path, missing: "this folder is gone") }),
                          help: "Open in Finder"),
                RowButton(label: "Terminal", kind: .copy("cd '\(path.replacingOccurrences(of: "'", with: "'\\''"))'"),
                          help: "Copy a cd to this repository"),
            ]
            if let editor = editor {
                row.buttons.append(RowButton(label: "Editor", kind: .run({
                    // open reports a missing app on stderr with a non-zero exit, never on stdout.
                    Services.run("/usr/bin/open", ["-a", editor, path]).failure
                }), help: "Open in \((editor as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: ""))"))
            }
            row.buttons.append(RowButton(label: "Fetch", kind: .run({ [weak self] in
                let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script, "fetch", path], timeout: 70))
                self?.refreshSnapshot()
                return err
            }), help: "git fetch; your files stay as they are", doing: "fetch"))
            if prunable > 0 {
                row.buttons.append(RowButton(label: "Prune", kind: .run({ [weak self] in
                    let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script, "prune", path], timeout: 70))
                    self?.refreshSnapshot()
                    return err
                }), help: "git worktree prune: forget worktrees with no folder", doing: "prune worktrees",
                   confirm: "Prune \(prunable) worktree record\(prunable == 1 ? "" : "s") in \(row.label)? Only records whose folders no longer exist are removed."))
            }
            return row
        }
        func bucket(_ label: String, _ items: [[String: Any]], tint: NSColor, tip: String) -> SystemRow? {
            guard !items.isEmpty else { return nil }
            var b = SystemRow(label: label, state: .count(items.count, tint),
                              note: items.prefix(3).compactMap { ($0["name"] as? String).map { ($0 as NSString).lastPathComponent } }
                                  .joined(separator: ", ") + (items.count > 3 ? " +\(items.count - 3)" : ""),
                              tip: tip)
            b.key = "git-" + label
            b.children = items.map(repoRow)
            return b
        }
        // A repo git could not read is its own kind of attention, not a worktree to tidy.
        let unreadable = repos.filter { $0["error"] != nil }
        let read = repos.filter { $0["error"] == nil }
        let unpushed = read.filter { ($0["ahead"] as? Int ?? 0) > 0 }
        let changed = read.filter { ($0["ahead"] as? Int ?? 0) == 0 && ($0["dirty"] as? Int ?? 0) > 0 }
        let other = read.filter { ($0["ahead"] as? Int ?? 0) == 0 && ($0["dirty"] as? Int ?? 0) == 0 }
        var rows = [
            bucket("Could not read", unreadable, tint: .systemRed, tip: "git status failed here; open one for the reason."),
            bucket("Unpushed commits", unpushed, tint: menuYellow, tip: "Commits on a branch that its own remote branch does not have yet."),
            bucket("Uncommitted changes", changed, tint: menuTeal, tip: "Files changed and not committed."),
            bucket("Worktrees to tidy", other, tint: menuTeal, tip: "Detached checkouts and worktree records whose folders are gone."),
        ].compactMap { $0 }
        let clean = g["clean"] as? Int ?? 0
        let scanned = (g["scanned_at"] as? Double).map { age(Date(timeIntervalSince1970: $0)) } ?? "not yet"
        var summary = SystemRow(label: "\(clean) clean", state: .ok, note: "~/Code, 3 levels deep · scanned \(scanned)",
                                tip: "Repositories with nothing to commit, push or tidy.")
        summary.key = "git-clean"
        summary.showsBadge = false
        rows.append(summary)
        return rows
    }

    /// A csync command to paste in a terminal: full path, since csync is often
    /// not on the PATH, and marked as the owner's, since csync refuses writes
    /// it takes for an agent's.
    static func csyncLine(_ verb: String, _ host: String) -> String {
        let bin = Integrations.csyncPath.map { $0.contains(" ") ? "'\($0)'" : $0 } ?? "csync"
        return "CSYNC_ACTOR=human \(bin) \(verb) \(host)"
    }

    /// The "…" menu on an online host: chat with its agent, read-only verbs in
    /// a terminal, keep-connected, and copyable lines for verbs that need more.
    private func hostMenu(_ name: String, script: String,
                          act: @escaping ([String]) -> () -> String?) -> [(title: String, run: (() -> String?)?)] {
        func copy(_ text: String) -> () -> String? {
            { DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }; return nil }
        }
        let chatCommand: () -> String? = {
            let out = Services.shell("/usr/bin/env", ["python3", script, "chatcmd", name])
            guard let d = out.data(using: .utf8),
                  let cmd = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["command"] as? String
            else { return "could not build the chat command" }
            return copy(cmd)()
        }
        return [
            ("Copy: chat with csync-assist", chatCommand),
            ("", nil),
            ("Copy: info", copy(Self.csyncLine("info", name))),
            ("Copy: logs", copy(Self.csyncLine("logs", name))),
            ("Copy: recipes", copy(Self.csyncLine("recipes", name))),
            ("", nil),
            ("Keep connected across reboots", act(["persist", name, "on"])),
            ("Stop keeping connected", act(["persist", name, "off"])),
            ("", nil),
            ("Copy: run a command", copy(Self.csyncLine("run", name) + " -- ")),
            ("Copy: send a file", copy(Self.csyncLine("push", name) + " ")),
            ("Copy: fetch a file", copy(Self.csyncLine("pull", name) + " ")),
            ("Copy: show a message on it", copy(Self.csyncLine("say", name) + " \"\"")),
            ("Copy: open an app on it", copy(Self.csyncLine("open", name) + " ")),
        ]
    }

    // ── Remote: machines driven through csync ────────────────────────────────

    /// The Remote tab: csync's console health, then each host with the actions
    /// its state allows, then a row to invite a new one.
    func panelRemoteGroups() -> [SystemGroup] {
        let m = sbSnapshot.remote
        let readStatus = probeStatus("remote.py")
        guard m["installed"] as? Bool == true else {
            return readStatus.map { [SystemGroup(title: "Console", rows: [], status: $0)] } ?? []
        }
        let script = AppPaths.lib("remote.py")
        let act: ([String]) -> () -> String? = { [weak self] args in {
            let err = Self.helperError(Services.run("/usr/bin/env", ["python3", script] + args, timeout: 130))
            self?.refreshSnapshot()
            return err
        } }
        var groups: [SystemGroup] = []

        let checks = m["checks"] as? [[String: Any]] ?? []
        if !checks.isEmpty {
            let failing = checks.filter { !($0["ok"] as? Bool ?? false) }
            var health = SystemRow(label: "Console health",
                                   state: failing.isEmpty ? .ok : .count(failing.count, menuRed),
                                   note: failing.isEmpty ? "relay, Tailscale and Funnel all good"
                                       : failing.compactMap { $0["check"] as? String }.joined(separator: ", ") + " failing",
                                   tip: "csync doctor: what this Mac needs to reach the other machines. Click to open.")
            health.key = "remote-health"
            // Failing checks first; they are the only ones worth reading.
            health.children = (failing + checks.filter { $0["ok"] as? Bool ?? false }).map { c in
                let ok = c["ok"] as? Bool ?? false
                var r = SystemRow(label: c["check"] as? String ?? "?", state: ok ? .ok : .off,
                                  note: (ok ? "" : "failing · ") + (c["detail"] as? String ?? ""),
                                  tip: (c["fix"] as? String).map { "Fix: \($0)" } ?? "")
                r.key = "check-" + r.label
                return r
            }
            if !failing.isEmpty {
                health.buttons = [RowButton(label: "Fix", kind: .run(act(["fix"])),
                                            help: "csync doctor --fix", doing: "fix the console")]
            }
            groups.append(SystemGroup(title: "Console", rows: [health]))
        }

        let hosts = m["hosts"] as? [[String: Any]] ?? []
        var rows: [SystemRow] = hosts.map { h in
            let name = h["name"] as? String ?? "?", status = h["status"] as? String ?? "?"
            let os = (h["os"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let seen = (h["last_seen"] as? Double).map { age(Date(timeIntervalSince1970: $0)) }
            let expires = (h["expires"] as? Double).map { countdownText(to: Date(timeIntervalSince1970: $0), now: Date()) }
            let note: String
            switch status {
            case "online": note = [os, "online"].compactMap { $0 }.joined(separator: " · ")
            case "invited": note = "invited, waiting for the paste" + (expires.map { " · expires in \($0)" } ?? "")
            case "expired": note = "invite expired"
            default: note = [os, "offline" + (seen.map { ", last seen \($0)" } ?? "")].compactMap { $0 }.joined(separator: " · ")
            }
            var r = SystemRow(label: name, state: status == "online" ? .on(menuGreen) : .off, note: note,
                              tip: [h["user"] as? String, (h["route"] as? String).map { "route \($0)" }].compactMap { $0 }.joined(separator: " · "))
            r.key = "host-" + name; r.labelIsName = true
            switch status {
            case "online": r.presence = .online
            case "offline": r.presence = .away
            case "invited": r.presence = .invited
            case "expired": r.presence = .expired
            default: r.presence = .unknown
            }
            r.phone = ["device": true, "os": (os ?? "").split(separator: " ").first.map(String.init) ?? "", "online": status == "online", "linked": status == "online" || status == "offline"]
            for (k, icon, v) in [("User", "person", h["user"] as? String), ("Reached by", "point.topleft.down.to.point.bottomright.curvepath", h["route"] as? String),
                                 ("System", "cpu", os), ("Last here", "clock", seen)] {
                guard let v, !v.isEmpty else { continue }
                var c = SystemRow(label: k, state: .off, note: v)
                c.key = "host-\(name)-\(k)"; c.showsBadge = false; c.icon = icon
                r.children.append(c)
            }
            if status == "online" {
                r.buttons = [
                    RowButton(label: "Screenshot", kind: .run(act(["shot", name])),
                              help: "Take a screenshot of \(name) and open it", doing: "screenshot \(name)"),
                    RowButton(label: "Shell", kind: .copy(Self.csyncLine("sh", name)),
                              help: "Copy the shell command for \(name)"),
                    RowButton(label: "More", kind: .menu(hostMenu(name, script: script, act: act)),
                              help: "Its agent's chat, and other csync commands"),
                    RowButton(label: "Teardown", kind: .run(act(["teardown", name])),
                              help: "End the session and clean csync off \(name)", doing: "tear down \(name)",
                              confirm: "Tear down \(name)? It ends the session and removes csync from that machine. Reconnecting needs a new invite."),
                ]
            } else {
                r.buttons = [RowButton(label: "Forget", kind: .run(act(["forget", name])),
                                       help: status == "invited" ? "Cancel the invite" : "Drop it from the list",
                                       doing: "forget \(name)",
                                       confirm: status == "invited" ? "Cancel the invite for \(name)?" : nil)]
            }
            return r
        }
        var invite = SystemRow(label: "Invite a machine", state: .off, note: "copies the line to paste on it",
                               tip: "csync invite: mints the one line to paste on the other machine's terminal.")
        invite.key = "host-invite"
        invite.showsBadge = false
        invite.buttons = [RowButton(label: "Invite", kind: .ask(placeholder: "A name for it, like studio-mac") { [weak self] name in
            let r = Services.run("/usr/bin/env", ["python3", script, "invite", name], timeout: 70)
            if let err = Self.helperError(r) { return err }
            guard let d = r.out.data(using: .utf8),
                  let paste = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["paste"] as? String
            else { return "csync gave no line to paste" }
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(paste, forType: .string)
            }
            self?.refreshSnapshot()
            return nil
        }, help: "Name it; the paste line is copied", doing: "invite that machine")]
        rows.append(invite)
        groups.append(SystemGroup(title: "Hosts", rows: rows))
        if let st = readStatus { groups[0].status = st }
        return groups
    }

    /// The Tailscale tab: which device can open what on this Mac, and the csync device list behind it.
    func panelTailscaleGroups() -> [SystemGroup] {
        AccessTab.groups(sbSnapshot.access, status: probeStatus("access.py"),
                         demoFailure: CommandLine.arguments.contains("--demo-states"),
                         rules: { [weak self] args in
            // the key stays in the Keychain: `with-token`, where there is one, hands it to this one command
            let err = Self.helperError(Services.run("/bin/zsh", ["-c", "if whence with-token >/dev/null; then with-token TAILSCALE_CLIENT_ID TAILSCALE_CLIENT_SECRET -- \"$@\"; else \"$@\"; fi",
                                                                 "tailrules", "/usr/bin/env", "python3", AppPaths.lib("tailrules.py")] + args, timeout: 90))
            self?.refreshSnapshot()
            return err
        }) { [weak self] args in
            let err = Self.helperError(Services.run("/usr/bin/env", ["python3", AppPaths.lib("access.py")] + args, timeout: 90))
            self?.refreshSnapshot()
            return err
        }
    }

    /// Open a file or folder, or say in words why there is nothing to open.
    static func openPath(_ path: String, missing: String) -> String? {
        guard FileManager.default.fileExists(atPath: path) else { return missing }
        DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        return nil
    }

    /// What a lib helper's `{"ok": …, "error": …}` answer means for a button:
    /// nil when it worked, otherwise the reason in the helper's words.
    /// What went wrong with a helper call, in words, or nil when it answered ok.
    /// The helper's own error wins; otherwise the run's failure (could not
    /// start, timed out, crashed) says why there was no answer.
    static func helperError(_ r: ShellResult) -> String? {
        guard let d = r.out.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            if let why = r.failure { return why }
            let raw = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? "\(HelperNames.title(r.name)) gave no answer" : plainError(raw)
        }
        return (obj["ok"] as? Bool ?? false) ? nil : plainError(obj["error"] as? String ?? "\(HelperNames.title(r.name)) refused")
    }

    /// A tool's error in words a person reads (see `plainErrorText`).
    static func plainError(_ raw: String) -> String { plainErrorText(raw) }

    // ── Wake-on-LAN ──────────────────────────────────────────────────────────

    private func wakeOnLANRow() -> SystemRow {
        let targets = sbSnapshot.wolTargets
        let wol = AppPaths.lib("wol.py")
        var row = SystemRow(
            label: "Wake a device",
            state: targets.isEmpty ? .off : .count(targets.count, menuTeal),
            note: targets.isEmpty ? (probeStatus("wol.py") == nil ? "no saved devices" : "could not be read") : targets.compactMap { $0["name"] as? String }.joined(separator: ", "),
            tip: "Send a wake-on-LAN packet to a saved machine on the home network. Click to open.")
        row.key = "wake-a-device"
        row.children = targets.map { t in
            let name = t["name"] as? String ?? "?", mac = t["mac"] as? String ?? ""
            let bcast = t["broadcast"] as? String ?? "255.255.255.255"
            var r = SystemRow(label: name, state: .off, note: mac, tip: "Broadcast to \(bcast)")
            r.key = "wol-" + mac; r.labelIsName = true
            r.showsBadge = false
            r.buttons = [
                RowButton(label: "Wake", kind: .run({
                    let err = Self.helperError(Services.run("/usr/bin/env", ["python3", wol, "wake", mac, bcast]))
                    dlog("wol: \(name) \(err ?? "sent")")
                    return err
                }), help: "Send the magic packet; waking takes seconds", doneTip: "Sent"),
                RowButton(label: "Forget", kind: .run({ [weak self] in
                    let err = Self.helperError(Services.run("/usr/bin/env", ["python3", wol, "remove", mac]))
                    self?.refreshSnapshot()
                    return err
                }), help: "Remove it from the saved devices",
                   confirm: "Forget this device (\(mac))? Waking it again means adding it back by hand."),
            ]
            return r
        }
        var add = SystemRow(label: "Add a device", state: .off, note: "name and MAC address",
                            tip: "Save a machine to wake. It must have wake-on-LAN turned on.")
        add.key = "wol-add"
        add.showsBadge = false
        add.buttons = [RowButton(label: "Add…", kind: .run({ [weak self] in
            DispatchQueue.main.async { self?.addWakeTarget(wol) }
            return nil
        }))]
        row.children.append(add)
        return row
    }

    private func addWakeTarget(_ wol: String) {
        let a = NSAlert()
        a.messageText = "Add a device to wake"
        a.informativeText = "Its MAC address, for example 3c:22:fb:12:34:56. The machine must have wake-on-LAN turned on."
        let name = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        name.placeholderString = "Name (e.g. Desktop PC)"
        let mac = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        mac.placeholderString = "MAC address"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        box.addSubview(name); box.addSubview(mac)
        a.accessoryView = box
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        Front.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let (n, m) = (name.stringValue, mac.stringValue)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // A timeout or crash is a failure too, not a quiet save.
            let err = Self.helperError(Services.run("/usr/bin/env", ["python3", wol, "add", n, m], timeout: 8))
            DispatchQueue.main.async {
                if let err = err {
                    let e = NSAlert(); e.messageText = "\(n.isEmpty ? "The device" : n) was not saved"; e.informativeText = err
                    Front.activate()
                    e.runModal()
                }
                self?.refreshSnapshot()
            }
        }
    }

    // ── Timed flips ──────────────────────────────────────────────────────────
    // "Keep Awake for 2 hours": flip now, flip back at a time. At the due time
    // the switch is re-probed and flipped only if it is not already where it
    // should be, so a manual change in between is never undone twice.

    /// Overridden by the timer probe, so a test never touches live timers.
    var systemTimersKey = "switchboard.timers"

    var systemTimers: [String: SystemTimer] {
        get {
            let raw = AppDefaults.store.dictionary(forKey: systemTimersKey) as? [String: [String: Any]] ?? [:]
            return raw.compactMapValues { d in
                guard let t = d["until"] as? Double, let on = d["restoreOn"] as? Bool else { return nil }
                return SystemTimer(until: Date(timeIntervalSince1970: t), restoreOn: on)
            }
        }
        set {
            let raw = newValue.mapValues { ["until": $0.until.timeIntervalSince1970, "restoreOn": $0.restoreOn] as [String: Any] }
            AppDefaults.store.set(raw, forKey: systemTimersKey)
        }
    }

    private func systemRow(_ key: String) -> SystemRow? {
        allSystemGroups().flatMap { $0.rows }.first { $0.timerKey == key }
    }

    func startSystemTimer(_ key: String, until: Date) {
        guard let row = systemRow(key), until > Date() else { return }
        // Re-timing keeps the original restore state.
        let restore = systemTimers[key]?.restoreOn ?? row.isOn
        if row.isOn == restore { row.action?() }
        timerFailures[key] = nil
        systemTimers[key] = SystemTimer(until: until, restoreOn: restore)
        dlog("timer: \(key) until \(until), then \(restore ? "on" : "off")")
        refreshPanel()
    }

    func cancelSystemTimer(_ key: String) {
        systemTimers[key] = nil
        refreshPanel()
    }

    func endSystemTimerNow(_ key: String) {
        guard let t = systemTimers[key] else { return }
        systemTimers[key] = nil
        if let row = systemRow(key), row.isOn != t.restoreOn { row.action?() }
        refreshSnapshot()
    }

    /// Timers already being handled; a tick during a slow snapshot must not flip them twice.
    private var firingDue: Set<String> = []

    private func fireDueSystemTimers() {
        let due = systemTimers.filter { $0.value.until <= Date() && !firingDue.contains($0.key) }
        guard !due.isEmpty else { return }
        firingDue.formUnion(due.keys)
        refreshSnapshot { [weak self] in
            guard let self = self else { return }
            defer { self.firingDue.subtract(due.keys) }
            for (key, t) in due {
                self.systemTimers[key] = nil
                if let row = self.systemRow(key), row.isOn != t.restoreOn {
                    dlog("timer: \(key) due, turning \(t.restoreOn ? "on" : "off")")
                    row.action?()
                    self.verifyTimedFlip(key, wantOn: t.restoreOn)
                } else {
                    dlog("timer: \(key) due, already \(t.restoreOn ? "on" : "off")")
                }
            }
            self.refreshSnapshot()
        }
    }

    /// Some switches take seconds (pm2, a login shell), so the check waits
    /// before reading the switch back; a flip that did not land says so on its row.
    private func verifyTimedFlip(_ key: String, wantOn: Bool, after: TimeInterval? = nil) {
        // The hub restart waits up to 15 s for its port; checking sooner would call it failed early.
        let wait = after ?? (key == "Session Hub" ? 20 : 10)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.refreshSnapshot {
                guard let self = self, let row = self.systemRow(key) else { return }
                if row.isOn == wantOn {
                    self.timerFailures[key] = nil
                } else {
                    let want = wantOn ? "on" : "off"
                    // The switch's own reason, when it gave one, says more than the timer's.
                    self.timerFailures[key] = self.timerFailures[key]
                        ?? "the timer could not turn it \(want); it is still \(wantOn ? "off" : "on")"
                    dwarn("timer: \(key) did not turn \(want)")
                }
                self.refreshPanel()
            }
        }
    }

    /// Headless check of the timer engine on the real Keep Awake switch, with
    /// the power assertion read back from pmset. Leaves Keep Awake as it was.
    func probeSystemTimers() -> String {
        systemTimersKey = "switchboard.timers.probe"
        systemTimers = [:]
        var lines: [String] = [], fails = 0
        func check(_ name: String, _ ok: Bool) { lines.append("  \(ok ? "ok  " : "FAIL") \(name)"); if !ok { fails += 1 } }
        func pump(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
        func asserted() -> Bool {
            Services.shell("/usr/bin/pmset", ["-g", "assertions"])
                .split(separator: "\n").contains { $0.contains("pid \(getpid())(") && $0.contains("PreventUserIdleSystemSleep") }
        }
        func fire() {
            fireDueSystemTimers()
            let deadline = Date().addingTimeInterval(25)
            while systemTimers.values.contains(where: { $0.until <= Date() }) && Date() < deadline { pump(0.1) }
            pump(0.5)
        }
        let before = keepAwakeOn
        if keepAwakeOn { setKeepAwake(false) }
        let key = "Keep Awake"

        startSystemTimer(key, until: Date().addingTimeInterval(2)); pump(0.3)
        check("on-for-a-while turns Keep Awake on", keepAwakeOn)
        check("the power assertion is really held", asserted())
        check("timer recorded to restore off", systemTimers[key]?.restoreOn == false)
        pump(2.2); fire()
        check("at the due time it turns back off", !keepAwakeOn)
        check("the power assertion is released", !asserted())
        check("the timer is gone", systemTimers[key] == nil)

        startSystemTimer(key, until: Date().addingTimeInterval(2)); pump(0.3)
        setKeepAwake(false)
        pump(2.2); fire()
        check("a manual change in between is not flipped again", !keepAwakeOn)

        startSystemTimer(key, until: Date().addingTimeInterval(60)); pump(0.3)
        cancelSystemTimer(key); pump(0.3)
        check("cancel keeps the current state (on)", keepAwakeOn)
        check("cancel removes the timer", systemTimers[key] == nil)
        setKeepAwake(false)

        startSystemTimer(key, until: Date().addingTimeInterval(60)); pump(0.3)
        endSystemTimerNow(key); pump(0.3)
        check("end now flips it back at once", !keepAwakeOn)

        startSystemTimer(key, until: Date().addingTimeInterval(60)); pump(0.3)
        startSystemTimer(key, until: Date().addingTimeInterval(120)); pump(0.3)
        check("re-timing keeps it on and keeps the original restore state",
              keepAwakeOn && systemTimers[key]?.restoreOn == false)
        endSystemTimerNow(key); pump(0.3)

        if before != keepAwakeOn { setKeepAwake(before) }

        // two switches: a timer on one leaves the other alone
        let lit = keepScreenOn, awake = keepAwakeOn
        setKeepScreen(false)
        startSystemTimer("Keep Screen On", until: Date().addingTimeInterval(60)); pump(0.3)
        check("the screen has its own timer", keepScreenOn && systemTimers["Keep Screen On"]?.restoreOn == false)
        check("and Keep Awake is left as it was", keepAwakeOn == awake && systemTimers[key] == nil)
        endSystemTimerNow("Keep Screen On"); pump(0.3)
        check("ending it lets the screen sleep again", !keepScreenOn && keepAwakeOn == awake)
        if lit { setKeepScreen(true) }

        systemTimers = [:]
        lines.append("timer-probe: \(fails == 0 ? "all passed" : "\(fails) failed")")
        return lines.joined(separator: "\n")
    }

    // ── Kanban board server (pm2 "kanban", :5106) ───────────────────────────
    // This switch IS the on/off surface: no launchd, off after reboot by design.

    private func toggleKanban() {
        guard !kanbanBusy else { return }
        let stopping = kanbanUp == true
        kanbanBusy = true
        refreshPanel()
        dlog("kanban: \(stopping ? "stop" : "start")")
        // zsh -lc so pm2 resolves from the login PATH (GUI apps don't get it).
        let cmd = stopping ? "pm2 stop kanban"
            : "pm2 start kanban 2>/dev/null || pm2 start bun --name kanban -- \"\(Integrations.kanbanServer)\" --port 5106"
        kanbanError = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = Services.run("/bin/zsh", ["-lc", cmd], timeout: 20)
            // pm2 prints its table either way; the exit status and the timeout are what count.
            let why = r.timedOut || !r.launched ? r.failure
                : (r.ok ? nil : plainErrorText(r.err, fallback: "pm2 could not \(stopping ? "stop" : "start") it"))
            if let why = why { derr("kanban toggle failed: \(why)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self?.kanbanError = why
                self?.kanbanBusy = false
                self?.refreshSnapshot()
            }
        }
    }
}

// ── Problems and how bad they are ───────────────────────────────────────────

/// One thing wrong, in a sentence, with the tab that shows it and the search
/// that finds its row there.
struct Problem: Equatable {
    let text: String
    let tab: String
    let level: ProblemLevel
    var query: String? = nil

    /// Hook loose ends are warnings, never errors: a script no event runs, or
    /// a hook naming a file that is gone. Claude keeps working either way.
    static func hooks(unwired: Int, missing: Int) -> [Problem] {
        var out: [Problem] = []
        if missing > 0 {
            out.append(Problem(text: missing == 1 ? "1 hook names a missing file" : "\(missing) hooks name missing files",
                               tab: "rules", level: .warn, query: "missing file"))
        }
        if unwired > 0 {
            out.append(Problem(text: unwired == 1 ? "1 hook script has no event" : "\(unwired) hook scripts have no event",
                               tab: "rules", level: .warn, query: "not wired"))
        }
        return out
    }

    /// The worst level per tab, for the marks beside tab and space names.
    static func levels(_ ps: [Problem]) -> [String: ProblemLevel] {
        ps.reduce(into: [:]) { m, p in m[p.tab] = max(m[p.tab] ?? .warn, p.level) }
    }
}

// ── What the hover's Now page needs from the app ────────────────────────────

extension SwitchboardApp {
    /// Switches set to flip back on a timer (Keep Awake off in 20m), soonest first, in words.
    func timedFlips() -> [String] {
        systemTimers.sorted(by: { $0.value.until < $1.value.until }).map { key, t in
            "\(key) \(t.restoreOn ? "on" : "off") in \(countdownText(to: t.until, now: Date()))"
        }
    }

    /// The services that are down right now, by name.
    func servicesDown() -> [String] {
        let s = sbSnapshot
        var down: [String] = []
        if kanbanUp == false { down.append("kanban") }
        if s.hubReachable == false { down.append("session hub") }
        if s.brokerUp == false { down.append("ipc broker") }
        return down
    }

    /// Everything wrong right now, each with the tab that shows it, so opening
    /// the panel from a red icon can go straight there. Errors come first.
    func problems() -> [Problem] {
        let s = sbSnapshot
        var out: [Problem] = []
        if !s.probeFailures.isEmpty {
            let names = s.probeFailures.keys.sorted()
            let first = names[0] == "remote.py" ? "remote" : names[0] == "access.py" ? "tailscale" : Self.helperSection[names[0]].flatMap { Visibility.groupTab[$0] } ?? "system"
            out.append(Problem(text: "\(names.count == 1 ? "1 source" : "\(names.count) sources") could not be read: "
                               + names.map { HelperNames.title($0) }.joined(separator: ", "), tab: first, level: .error))
        }
        for j in s.jobs where j["failing"] as? Bool == true {
            let name = WhatRuns.jobName(j)
            // a clock job is filed under Schedules; a daemon or an on-demand job under Services
            var clock = false
            if case .clock = WhatRuns.lifetime(ofSchedule: j["schedule"] as? String ?? "") { clock = true }
            if (j["schedule"] as? String) == "at login" { clock = true }
            out.append(Problem(text: "\(name) failed on its last run",
                               tab: clock ? "schedules" : "runtime", level: .error, query: name))
        }
        if !timerFailures.isEmpty {
            // A timed switch can sit in any Machine group; find the one holding its row.
            let groups = allSystemGroups()
            for (label, why) in timerFailures.sorted(by: { $0.key < $1.key }) {
                let title = groups.first { $0.rows.contains { $0.label == label || $0.timerKey == label } }?.title
                out.append(Problem(text: "\(label): \(why)", tab: title.flatMap { Visibility.groupTab[$0] } ?? "system", level: .error))
            }
        }
        // notes that stopped reaching GitHub: a warning for the first few minutes (a dropped connection mends itself), an error after
        if let why = NotesSync.shared.problem {
            let recent = NotesSync.shared.lastSync.map { Date().timeIntervalSince($0) < 600 } ?? false
            out.append(Problem(text: "Notes: " + why, tab: "notes", level: recent ? .warn : .error))
        }
        let off = s.gates.filter { if case .on = $0.kind { return false }; return true }.count
        if off > 0 { out.append(Problem(text: off == 1 ? "1 gate is off" : "\(off) gates are off", tab: "rules", level: .warn, query: "gates")) }
        // Hook warnings come from a separate read. The Now page adds them when it builds its badges.
        return out
    }
}

// ── Headless probe: hidden sections are not read ────────────────────────────

extension SwitchboardApp {
    /// Hides Repos and Dev servers for this process only, takes a fresh
    /// snapshot, and checks both groups are gone and their helpers never ran.
    /// Runs real snapshots: requests made together share one, and a caller
    /// waiting on one that was already reading gets the next, fresher one.
    func probeSnapshot() -> String {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool) { lines.append("\(ok ? "ok  " : "FAIL") \(name)") }
        func pumpUntil(_ cond: () -> Bool) {
            let deadline = Date().addingTimeInterval(120)
            while !cond() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        let idle = { !self.snapshotRunning && !self.snapshotQueued && !self.snapshotAgain }

        let before = snapshotRunsStarted
        (1...4).forEach { _ in refreshSnapshot() }
        pumpUntil(idle)
        check("four requests in one turn start one snapshot (started \(snapshotRunsStarted - before))",
              snapshotRunsStarted - before == 1)

        refreshSnapshot()
        pumpUntil { self.snapshotRunning }
        let askedDuring = snapshotRunsStarted
        var servedAfter = -1
        refreshSnapshot { servedAfter = self.snapshotRunsStarted }
        pumpUntil { servedAfter >= 0 && idle() }
        check("a wait asked mid-run is answered by a snapshot started after it (run \(askedDuring) -> \(servedAfter))",
              servedAfter > askedDuring)

        let store = PolicyStore()
        var sw = SystemRow(label: "Probe switch", state: .on(.systemGreen), note: "", action: {})
        sw.key = "probe-sw"
        store.systemGroups = [SystemGroup(title: "G", rows: [SystemRow(label: "Parent", state: .ok, note: "", children: [sw])])]
        check("a switch nested in a row is found in the store", store.systemRowIsOn("probe-sw") == true)
        check("an unknown switch reads as unknown", store.systemRowIsOn("nope") == nil)
        lines.append(lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed")
        return lines.joined(separator: "\n")
    }

    func probeVisibility() -> String {
        let d = AppDefaults.store
        let before = d.stringArray(forKey: Visibility.sectionsKey)
        defer { d.set(before, forKey: Visibility.sectionsKey) }
        d.set(["system::Repos", "runtime::Dev servers", "runtime::Databases"], forKey: Visibility.sectionsKey)
        let titles = panelSystemGroupsFresh().map(\.title)
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool) { lines.append("\(ok ? "ok  " : "FAIL") \(name)") }
        check("a hidden group is not drawn", !titles.contains("Repos") && !titles.contains("Dev servers") && !titles.contains("Databases"))
        check("a hidden group's helper never ran",
              sbSnapshot.probeReadAt["gitscan.py"] == nil && sbSnapshot.probeReadAt["devservers.py"] == nil
              && sbSnapshot.probeReadAt["dbservices.py"] == nil)
        check("a shown group still reads", sbSnapshot.probeReadAt["jobs.py"] != nil && titles.contains("Background"))
        let hiddenCatalog = Visibility.hiddenTitles("runtime")
        check("the hidden titles are known per tab", hiddenCatalog == ["Dev servers", "Databases"])

        // Tab order: a drag moves a tab to the target's place and is saved; a
        // saved order from before a tab existed places it after its default neighbour.
        let savedOrder = d.stringArray(forKey: Visibility.orderKey)
        defer { d.set(savedOrder, forKey: Visibility.orderKey) }
        d.removeObject(forKey: Visibility.orderKey)
        let orderStore = PolicyStore()
        check("with nothing saved the tabs use the default order", orderStore.tabOrder == Visibility.defaultTabOrder)
        orderStore.moveTab("timers", to: "usage")
        check("a drag puts the tab in the target's place", orderStore.tabOrder.prefix(2) == ["timers", "usage"])
        check("and the new order is saved", Visibility.tabOrder == orderStore.tabOrder)
        d.set(["remote", "agents", "usage"], forKey: Visibility.orderKey)
        let merged = Visibility.tabOrder
        check("a saved order keeps its own sequence", merged.firstIndex(of: "remote")! < merged.firstIndex(of: "agents")!)
        check("a tab it never saw lands after its default neighbour",
              merged.count == Visibility.defaultTabOrder.count && merged.firstIndex(of: "codex") == merged.firstIndex(of: "usage")! + 1)

        // Icons: one map covers every tab, space and section, and a space never borrows a tab's symbol.
        check("every tab has an icon", Visibility.defaultTabOrder.allSatisfy { Icons.tab[$0] != nil })
        check("every space has its own icon", Visibility.spaces.allSatisfy { s in
            Icons.space[s.id] != nil && !s.tabs.contains { Icons.tab[$0] == Icons.space[s.id] } })
        let sectionTitles = Set(Visibility.sections.values.flatMap { $0 })
            // a section per other device ("On rpi") wears the one device icon, set where the section is shaped
            .union(Visibility.groupTab.keys.filter { !$0.hasPrefix("On ") })
            .union(["Pushes", "Policy asks", "Approved, waiting to run", "Ended sessions",
                    "Console", "Hosts", "Lights", "What acts on these numbers", "Tabs", "Hover preview", "Notes folder"])
        let bare = sectionTitles.filter { Icons.section[$0] == nil }.sorted()
        check("every section has an icon" + (bare.isEmpty ? "" : " (missing: \(bare.joined(separator: ", ")))"), bare.isEmpty)

        // Spaces: every tab but Settings sits in exactly one, in the default order.
        let spaced = Visibility.spaces.flatMap(\.tabs)
        check("every tab sits in exactly one space", Set(spaced).count == spaced.count
              && Set(spaced) == Set(Visibility.defaultTabOrder).subtracting(["settings"]))
        check("the default order walks the spaces in turn", spaced == Visibility.defaultTabOrder.filter(spaced.contains))
        let spaceTabs = d.dictionary(forKey: Visibility.spaceTabKey)
        defer { d.set(spaceTabs, forKey: Visibility.spaceTabKey) }
        Visibility.rememberTab("queue")
        check("a space reopens on the tab last used in it", Visibility.lastTab(in: "records") == "queue")

        // Opening from a red or yellow icon lands on what raised it, once per new cause.
        let jobFail = [Problem(text: "nightly failed (exit 1)", tab: "runtime", level: .error)]
        let first = PolicyStatusController.attention(problems: jobFail, hidden: [], waiting: 1, waitingKeys: ["a"], last: "")
        check("a red icon opens the problem's tab, ahead of a waiting approval", first.tab == "runtime")
        let again = PolicyStatusController.attention(problems: jobFail, hidden: [], waiting: 1, waitingKeys: ["a"], last: first.signature)
        check("the same problem does not pull the panel there on every open", again.tab == nil)
        let more = jobFail + [Problem(text: "sync failed (exit 2)", tab: "runtime", level: .error)]
        check("a new problem jumps again",
              PolicyStatusController.attention(problems: more, hidden: [], waiting: 0, waitingKeys: [], last: first.signature).tab == "runtime")

        // Severity: hook loose ends and gates are warnings; warnings never pull the panel or turn the icon red.
        let hooks = Problem.hooks(unwired: 8, missing: 1)
        check("hook scripts with no event, or a missing file, are warnings", hooks.count == 2 && hooks.allSatisfy { $0.level == .warn })
        check("a warning alone does not pull the panel to its tab",
              PolicyStatusController.attention(problems: hooks, hidden: [], waiting: 0, waitingKeys: [], last: "").tab == nil)
        check("a warning does not stand in front of a waiting approval",
              PolicyStatusController.attention(problems: hooks, hidden: [], waiting: 1, waitingKeys: ["a"], last: "").tab == "approvals")
        let mixed = Problem.levels(hooks + jobFail + [Problem(text: "1 gate is off", tab: "rules", level: .warn)])
        check("a tab's mark takes its worst problem", mixed == ["rules": .warn, "runtime": .error])
        // A list read moments ago is not read again on open; the refresh button and a row change re-read it.
        let fresh = PolicyStore()
        var reads = 0
        let reader: () -> [SystemGroup] = { reads += 1; return [] }
        func pump(until done: () -> Bool) {
            let end = Date().addingTimeInterval(3)
            while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        }
        fresh.reloadCatalog("probe", reader)
        pump { fresh.catalogs["probe"] != nil }
        fresh.reloadCatalog("probe", reader)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))   // time for a read that should not happen
        check("a list read moments ago is not read again", reads == 1)
        fresh.expireCatalog("probe")
        fresh.reloadCatalog("probe", reader)
        pump { reads == 2 }
        check("a refresh re-reads it however fresh it was", reads == 2)

        let badge = StatusBadge(problem: hooks[1], index: 0)
        check("a badge opens the problem's tab searched to its rows",
              badge.kind == .warn && badge.tab == "rules" && badge.query == "not wired")
        check("a problem on a hidden tab falls through to the next cause",
              PolicyStatusController.attention(problems: jobFail, hidden: ["runtime"], waiting: 2, waitingKeys: ["a", "b"], last: "").tab == "approvals")
        let yellow = PolicyStatusController.attention(problems: [], hidden: [], waiting: 1, waitingKeys: ["a"], last: "")
        check("a yellow icon opens Approvals", yellow.tab == "approvals")
        check("a new approval jumps again",
              PolicyStatusController.attention(problems: [], hidden: [], waiting: 2, waitingKeys: ["a", "b"], last: yellow.signature).tab == "approvals")
        check("nothing asking leaves the owner's tab alone",
              PolicyStatusController.attention(problems: [], hidden: [], waiting: 0, waitingKeys: [], last: yellow.signature).tab == nil)
        check("a failed read of the job list is filed under Schedules", Visibility.groupTab["Schedules"] == "schedules"
              && Self.helperSection["jobs.py"] == "Schedules")

        // A timer far off on Keep Awake while its section and Services are hidden.
        let timersKey = systemTimersKey
        systemTimersKey = "switchboard.timers.probe-visibility"
        defer { systemTimers = [:]; systemTimersKey = timersKey }
        systemTimers = ["Keep Awake": SystemTimer(until: Date().addingTimeInterval(86400), restoreOn: keepAwakeOn)]
        d.set(["system::Session", "runtime::Pages", "runtime::Background"], forKey: Visibility.sectionsKey)
        let shown = panelSystemGroupsFresh().map(\.title)
        check("a hidden section is not drawn while a timer waits on it", !shown.contains("Session"))
        check("the timer still finds its switch in a hidden section", systemRow("Keep Awake") != nil)
        if Integrations.ipcBroker {
            check("hidden Services are read while a timer is pending", sbSnapshot.brokerUp != nil)
        }
        lines.append(lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed")
        return lines.joined(separator: "\n")
    }
}

// ── Headless probe: the command runner ──────────────────────────────────────

/// Runs the four ways a command can end (clean, error, timeout, never started)
/// plus two pipe floods, and checks each is told apart. Touches nothing.
func probeShell() -> String {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let clean = Services.run("/usr/bin/true", [])
    check("a clean run with no output is ok, not a failure", clean.ok && clean.failure == nil && clean.out.isEmpty)

    let bad = Services.run("/bin/sh", ["-c", "echo partial; echo 'disk is full' >&2; exit 3"])
    check("an error exit is a failure with the program's own words",
          !bad.ok && bad.status == 3 && bad.failure == "sh: disk is full", bad.failure ?? "nil")

    let quiet = Services.run("/bin/sh", ["-c", "exit 4"])
    check("an error exit with nothing on stderr still reads as a sentence, with no exit code",
          quiet.failure == "sh stopped without saying why", quiet.failure ?? "nil")

    // Turning a launchd job off must survive a login, and turning it on must undo that first.
    let offSteps = QueueCatalog.launchSteps("com.x.job", plist: "/p.plist", on: false)
    check("turning a job off disables it before unloading it", offSteps.map { $0[0] } == ["disable", "bootout"], "\(offSteps)")
    let onSteps = QueueCatalog.launchSteps("com.x.job", plist: "/p.plist", on: true)
    check("turning a job on enables it before loading it", onSteps.map { $0[0] } == ["enable", "bootstrap"], "\(onSteps)")

    // A helper crash reaches the owner as the group's name and the sentence, never a script name or a traceback line.
    let crash = Services.run("/bin/sh", ["-c", "echo 'RuntimeError: launchctl list failed: no answer' >&2; exit 1"])
    var named = crash; named.name = "jobs.py"
    check("a helper failure names its group and drops the exception class",
          named.failure == "Schedules: launchctl list failed: no answer", named.failure ?? "nil")
    var timedOut = ShellResult(name: "wol.py", timeout: 8); timedOut.timedOut = true
    check("a timed-out helper is named by its group", timedOut.failure == "Session took longer than 8 s and was stopped", timedOut.failure ?? "nil")
    let refusedOK = Services.run("/bin/sh", ["-c", "echo '{\"ok\": false, \"error\": \"ValueError: bad ip\"}'"])
    check("a helper's own refusal loses its exception class too", SwitchboardApp.helperError(refusedOK) == "bad ip", SwitchboardApp.helperError(refusedOK) ?? "nil")

    let t0 = Date()
    let slow = Services.run("/bin/sleep", ["5"], timeout: 0.5)
    check("a hung command is stopped at its cap and says so",
          slow.timedOut && Date().timeIntervalSince(t0) < 2.5 && (slow.failure ?? "").contains("took longer"), slow.failure ?? "nil")

    let missing = Services.run("/nonexistent/tool", [])
    check("a program that is not there is 'could not be started'",
          !missing.launched && missing.failure == "tool could not be started", missing.failure ?? "nil")

    let big = Services.run("/bin/sh", ["-c", "head -c 200000 /dev/zero | tr '\\0' x"], timeout: 5)
    check("200 KB of output arrives whole", big.ok && big.out.count == 200000, "\(big.out.count)")

    let errFlood = Services.run("/bin/sh", ["-c", "head -c 200000 /dev/zero | tr '\\0' e >&2; echo done"], timeout: 5)
    check("200 KB on stderr does not wedge the call", errFlood.ok && errFlood.out == "done\n", errFlood.failure ?? errFlood.out)

    check("the helper name is the script, not python3",
          ShellResult.displayName("/usr/bin/env", ["python3", "/x/lib/gitscan.py", "list"]) == "gitscan.py")
    check("helperError reports the run's failure when there is no JSON",
          SwitchboardApp.helperError(bad) == "sh: disk is full")
    let good = Services.run("/bin/sh", ["-c", "echo '{\"ok\": true}'"])
    check("helperError is nil for an ok answer", SwitchboardApp.helperError(good) == nil)
    let refused = Services.run("/bin/sh", ["-c", "echo '{\"ok\": false, \"error\": \"no such job\"}'"])
    check("helperError keeps the helper's own error", SwitchboardApp.helperError(refused) == "no such job")
    check("the old output-only call still returns the output", Services.shell("/bin/echo", ["hi"]) == "hi\n")

    // Tool errors reach the owner in words.
    let plain: [(String, String)] = [
        ("Bootstrap failed: 5: Input/output error", "launchd would not load it; it may be loaded already, or its plist is broken"),
        ("\u{1B}[31m[PM2][ERROR] Process or Namespace kanban not found\u{1B}[39m", "pm2 has no process named kanban"),
        ("kill: 123: Operation not permitted", "macOS did not allow it (permission denied)"),
        ("zsh:1: command not found: pm2", "pm2 is not installed or not on the PATH"),
        ("pm2: command not found", "pm2 is not installed or not on the PATH"),
        ("[PM2] Applying action\n┌────┬──────┐\n│ id │ name │\n", "it failed without saying why"),
        ("Traceback (most recent call last):\n  File \"x.py\", line 3, in <module>\nOSError: [Errno 28] No space left on device", "[Errno 28] No space left on device"),
        ("", "it failed without saying why"),
    ]
    for (raw, want) in plain {
        let got = SwitchboardApp.plainError(raw)
        check("plain words for: \(raw.prefix(30).replacingOccurrences(of: "\n", with: " "))", got == want, got)
    }

    lines.append(lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed")
    return lines.joined(separator: "\n")
}


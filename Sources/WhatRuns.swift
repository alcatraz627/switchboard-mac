// WhatRuns.swift
// One record for anything that runs, however many registries list it. A server can be a
// csync app, a launchd job, a pm2 app and a claimed port at once; the record joins them, so
// the Services tab lists it once and the Schedules tab lists only what runs on a clock.
// The tabs' rows are built from the records here; the adapters that read each registry
// live in App.swift (machine state) and CatalogReaders.swift (the Schedules reader).

import AppKit
import Foundation

/// One thing that runs, or can run, on one of the owner's devices.
struct RunningRecord: Identifiable {
    enum Kind { case page, daemon, database, devServer, oneOff, model, job }
    enum Lifetime: Equatable { case alwaysOn, atLogin, onDemand, temporary(expires: Date?), clock(String) }
    enum State: Equatable { case running, stopped, failing(exit: Int), asleep, notLoaded, disabled, unknown }
    enum Registry { case serviceRow, launchd, pm2, portLedger, brew, csyncApps, gccSchedule, cronDuty, lm }

    /// "<device>/<identity>": the launchd label, else "port:N", else "pm2:name", else "name:x".
    var id: String
    var name: String
    var kind: Kind
    var lifetime: Lifetime
    /// "this Mac", or a csync host name.
    var device: String = WhatRuns.here
    /// Several for one thing: ":5000", ":5080", ":5443".
    var addresses: [String] = []
    var state: State
    /// Every registry that lists it.
    var owners: [Registry]
    /// Clock jobs only: when it last ran and whether it ended well.
    var lastRun: (Date, ok: Bool)? = nil
    /// The merged row; before the merge, the row one registry drew.
    var row: SystemRow

    // What another registry can match it by.
    var launchd: String? = nil
    var pm2: String? = nil
    var ports: [Int] = []
    /// Other names a join can use, "x:ollama" for a thing no key reveals.
    var keys: [String] = []
    /// A port ledger tier (1 yours, 2 services, 3 one-offs).
    var tier: Int? = nil
    /// Draws as a line under the merged row instead of a row of its own (a second owner, shown once).
    var asChild = false
    /// The next time a clock job runs, when its schedule says.
    var next: Date? = nil

    init(id: String = "", name: String, kind: Kind, lifetime: Lifetime, device: String = WhatRuns.here, state: State,
         owner: Registry, row: SystemRow, launchd: String? = nil, pm2: String? = nil, ports: [Int] = [], keys: [String] = [],
         tier: Int? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.lifetime = lifetime; self.device = device
        self.state = state; self.owners = [owner]; self.row = row
        self.launchd = launchd; self.pm2 = pm2; self.ports = ports; self.keys = keys; self.tier = tier
    }

    var isRunning: Bool { state == .running }
    var isClock: Bool { if case .clock = lifetime { return true }; if lifetime == .atLogin { return true }; return false }
}

extension SystemRow {
    /// The same row with another name, state or note.
    func with(label: String? = nil, state: State? = nil, note: String? = nil) -> SystemRow {
        var r = SystemRow(label: label ?? self.label, state: state ?? self.state, note: note ?? self.note)
        r.enabled = enabled; r.tip = tip; r.link = link; r.action = action; r.menu = menu; r.labelIsName = labelIsName
        r.choices = choices; r.selected = selected; r.onChoose = onChoose; r.timer = timer; r.timerKey = timerKey
        r.key = key; r.broken = broken; r.failedAt = failedAt; r.children = children; r.buttonLabel = buttonLabel; r.noteLines = noteLines
        r.buttons = buttons; r.showsBadge = showsBadge; r.struck = struck; r.icon = icon; r.startsOpen = startsOpen
        r.phone = phone; r.copies = copies
        return r
    }
}

enum WhatRuns {
    static let here = "this Mac"

    /// Called after a button changed something, so both tabs read again. The app sets it; headless runs leave it a no-op.
    static var refresh: () -> Void = {}

    // ── Tables ──────────────────────────────────────────────────────────────

    /// Joins no key reveals, as pairs of tokens: "l:" a launchd label, "p:" a port, "n:" a pm2 name, "x:" a name of its own.
    static let sameAs: [(String, String)] = [
        ("l:com.alcatraz.gcc-claude-rc", "n:claude-rc"),
        ("l:com.alcatraz.lm-net", "p:5119"),
        ("l:com.alcatraz.frontdesk", "n:frontdesk"),
        ("l:com.alcatraz.local-models-ollama", "x:ollama"),
        ("p:5000", "p:5080"), ("p:5080", "p:5443"),
    ]

    /// Which owner's Start and Stop a row uses when two registries can start the thing. One click must never start it twice.
    static let starter: [String: RunningRecord.Registry] = [
        "mac/com.alcatraz.gcc-claude-rc": .serviceRow,
    ]

    /// What a registry gets wrong: nginx is a web server, not a database; the scheduler fires every minute but is a daemon.
    static let kindOverride: [String: RunningRecord.Kind] = [
        "mac/homebrew.mxcl.nginx": .daemon,
    ]
    static let lifetimeOverride: [String: RunningRecord.Lifetime] = [
        "mac/com.alcatraz.gcc-cron": .alwaysOn,
    ]

    /// The ports that make up Home: the csync router's page, its plain-http redirect and its tailnet HTTPS.
    static let homePorts: Set<Int> = [5000, 5080, 5443]
    static let pageOrder = ["Decision Pages", "Session Hub", "Frontdesk", "Docs", "Services page", "Home"]

    static let rowOrder: [RunningRecord.Registry] = [.serviceRow, .lm, .brew, .launchd, .portLedger, .gccSchedule, .pm2, .csyncApps, .cronDuty]
    static let nameOrder: [RunningRecord.Registry] = [.csyncApps, .serviceRow, .gccSchedule, .launchd, .brew, .lm, .pm2, .portLedger, .cronDuty]
    static let lifetimeOrder: [RunningRecord.Registry] = [.serviceRow, .launchd, .gccSchedule, .brew, .lm, .pm2, .csyncApps, .portLedger, .cronDuty]
    private static let kindRank: [RunningRecord.Kind] = [.page, .database, .model, .daemon, .devServer, .oneOff, .job]
    private static let stateRank: [RunningRecord.State] = [.running, .stopped, .asleep, .notLoaded, .disabled, .unknown]

    static func slug(_ device: String) -> String { device == here ? "mac" : device }

    // ── The join ────────────────────────────────────────────────────────────

    private static func tokens(_ r: RunningRecord) -> [String] {
        var t: [String] = []
        if let l = r.launchd { t.append("l:" + l) }
        t += r.ports.map { "p:\($0)" }
        if let n = r.pm2 { t.append("n:" + n) }
        return t + r.keys
    }

    /// Joins entries from every registry into records: two entries on one device are one record when they share a
    /// launchd label, a port, a pm2 name, or an explicit pair in `sameAs`. The record keeps every owner's buttons,
    /// one start and stop to a record.
    static func merge(_ entries: [RunningRecord]) -> [RunningRecord] {
        var parent = Array(0..<entries.count)
        func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        func unite(_ a: Int, _ b: Int) { let (x, y) = (find(a), find(b)); if x != y { parent[max(x, y)] = min(x, y) } }
        var seen: [String: Int] = [:]
        for (i, e) in entries.enumerated() {
            for t in tokens(e) {
                let key = e.device + "|" + t
                if let j = seen[key] { unite(i, j) } else { seen[key] = i }
            }
        }
        for (a, b) in sameAs {
            for d in Set(entries.map(\.device)) {
                if let i = seen[d + "|" + a], let j = seen[d + "|" + b] { unite(i, j) }
            }
        }
        var clusters: [Int: [RunningRecord]] = [:]
        var order: [Int] = []
        for (i, e) in entries.enumerated() {
            let root = find(i)
            if clusters[root] == nil { order.append(root) }
            clusters[root, default: []].append(e)
        }
        return order.compactMap { clusters[$0].map(build) }
    }

    private static func rank(_ order: [RunningRecord.Registry], _ r: RunningRecord.Registry?) -> Int {
        r.flatMap { order.firstIndex(of: $0) } ?? order.count
    }

    private static func sorted(_ cluster: [RunningRecord], by order: [RunningRecord.Registry]) -> [RunningRecord] {
        cluster.enumerated().sorted { a, b in
            let (ra, rb) = (rank(order, a.element.owners.first), rank(order, b.element.owners.first))
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    private static func build(_ cluster: [RunningRecord]) -> RunningRecord {
        let device = cluster[0].device
        let launchd = cluster.compactMap(\.launchd).first
        let ports = Array(Set(cluster.flatMap(\.ports))).sorted()
        let pm2 = cluster.compactMap(\.pm2).first
        let identity = launchd ?? ports.first.map { "port:\($0)" } ?? pm2.map { "pm2:\($0)" } ?? "name:\(cluster[0].name)"
        let id = slug(device) + "/" + identity
        let byName = sorted(cluster, by: nameOrder)
        let byRow = sorted(cluster, by: rowOrder)
        let byLife = sorted(cluster, by: lifetimeOrder)
        let kind = kindOf(cluster, id: id)
        let lifetime = lifetimeOverride[id] ?? byLife[0].lifetime
        var state = cluster.map(\.state).first { $0 == .running }
            ?? cluster.map(\.state).first { if case .failing = $0 { return true }; return false }
            ?? stateRank.first { s in cluster.contains { $0.state == s } } ?? .unknown
        // The scheduler runs for a second a minute: loaded and healthy is up, not stopped.
        if lifetimeOverride[id] == .alwaysOn, state == .stopped, cluster.contains(where: { if case .clock = $0.lifetime { return true }; return false }) {
            state = .running
        }
        var name = Names.run(id) ?? byName[0].name
        if homePorts.isSuperset(of: ports), !ports.isEmpty, Names.run(id) == nil { name = "Home" }
        let owners = cluster.reduce(into: [RunningRecord.Registry]()) { acc, e in e.owners.forEach { if !acc.contains($0) { acc.append($0) } } }
        let addresses = ports.map { ":\($0)" }
        var rec = RunningRecord(id: id, name: name, kind: kind, lifetime: lifetime, device: device, state: state, owner: owners[0],
                            row: byRow[0].row, launchd: launchd, pm2: pm2, ports: ports, keys: cluster.flatMap(\.keys),
                            tier: cluster.compactMap(\.tier).min())
        rec.owners = owners
        rec.addresses = addresses
        rec.lastRun = cluster.compactMap(\.lastRun).max { $0.0 < $1.0 }
        rec.next = cluster.compactMap(\.next).min()
        rec.row = mergedRow(byRow, record: rec)
        return rec
    }

    private static func kindOf(_ cluster: [RunningRecord], id: String) -> RunningRecord.Kind {
        if let k = kindOverride[id] { return k }
        let ranks = cluster.map { kindRank.firstIndex(of: $0.kind) ?? kindRank.count }
        return kindRank[min(ranks.min() ?? 0, kindRank.count - 1)]
    }

    /// The verbs that start or stop a thing. A record keeps them from one owner only.
    private static let startStop: Set<String> = ["Start", "Stop", "Kill"]

    private static func mergedRow(_ ordered: [RunningRecord], record r: RunningRecord) -> SystemRow {
        let entries = ordered.filter { !$0.asChild }
        let base = (entries.first ?? ordered[0]).row
        let switchOwner = entries.first { $0.row.isSwitch && $0.row.enabled }?.owners.first
        let buttonOwner = entries.first { $0.row.buttons.contains { startStop.contains($0.label) } }?.owners.first
        let owner = starter[r.id] ?? switchOwner ?? buttonOwner

        var buttons: [RowButton] = []
        var seen = Set<String>()
        for e in entries {
            for b in e.row.buttons {
                if startStop.contains(b.label), e.owners.first != owner { continue }
                let key = b.label + (b.label == "Copy" || b.label == "Open" ? "|" + b.help : "")
                if seen.insert(key).inserted { buttons.append(b) }
            }
        }
        var children = base.children
        var labels = Set(children.map(\.label))
        for e in ordered {
            for c in e.row.children where labels.insert(c.label).inserted { children.append(c) }
            if e.asChild, labels.insert(e.row.label).inserted { children.append(e.row) }
        }
        let starterRow = entries.first { $0.owners.first == owner }?.row
        var note = base.note
        if r.addresses.count > 1, !r.addresses.allSatisfy({ note.contains($0) }) {
            note = r.addresses.joined(separator: " \u{00B7} ") + " \u{00B7} " + (r.isRunning ? "running" : "not running")
        }
        let state: SystemRow.State
        switch r.state {
        case .running:
            if case .off = base.state { state = .on(menuGreen) } else { state = base.state }
        case .failing(let e): state = .count(max(e, 1), menuRed)
        default:
            if case .count = base.state, r.kind == .model { state = base.state } else { state = .off }
        }
        var row = base.with(label: r.name, state: state, note: note)
        row.buttons = buttons
        row.children = children
        row.link = entries.compactMap { $0.row.link }.first
        row.action = (starterRow ?? base).action ?? base.action
        row.menu = base.menu
        row.timerKey = entries.compactMap { $0.row.timerKey }.first
        row.timer = entries.compactMap { $0.row.timer }.first
        row.key = base.key ?? "run-" + r.id
        // the registry names the script; launchd may only name the shell that starts it
        let files = ordered.compactMap { $0.row.copies }
        row.copies = files.first { $0.hasSuffix(".sh") || $0.hasSuffix(".py") } ?? files.first
        row.labelIsName = true
        row.phone["run_id"] = r.id
        return row
    }

    // ── Where a record is listed ────────────────────────────────────────────

    enum Placement: Equatable { case services(String), schedules(String), nowhere }

    static func placement(_ r: RunningRecord) -> Placement {
        if r.device != here { return .services("On \(r.device)") }
        switch r.lifetime {
        case .clock(let words): return .schedules(cadenceSection(words))
        case .atLogin: return .schedules("At login")
        default: break
        }
        switch r.kind {
        case .page: return .services("Pages")
        case .database: return .services("Databases")
        case .devServer: return .services("Dev servers")
        case .oneOff: return .services("One-offs")
        case .model: return .services("Models")
        case .daemon, .job: return .services("Background")
        }
    }

    /// Down means it should be running and is not: a stopped or failing always-on record. Not loaded, disabled and paused are choices.
    static func isDown(_ r: RunningRecord) -> Bool {
        guard r.lifetime == .alwaysOn else { return false }
        if case .failing = r.state { return true }
        return r.state == .stopped
    }

    // ── Schedules in words ──────────────────────────────────────────────────

    /// A launchd job's schedule as `jobs.py` words it ("every 5m", "04:00", "Sun 10:30", "day 1 04:10", ":17 hourly").
    static func cadenceSection(_ words: String) -> String {
        let w = words.trimmingCharacters(in: .whitespaces)
        if w.hasPrefix("every ") {
            let unit = w.last
            return unit == "h" ? "Hourly" : "Every few minutes"
        }
        let first = w.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? w
        if first.hasPrefix("at ") { return first == "at login" ? "At login" : "Once" }
        if first.hasSuffix("hourly") { return "Hourly" }
        if first.hasPrefix("day ") { return "Monthly" }
        if let f = first.first, f.isLetter { return "Weekly" }
        return "Daily"
    }

    /// A registry's `fire_at` ("daily@03:15", "weekly@sun@10:00", "monthly@day1@04:10", "hourly@17") as `jobs.py` words it.
    static func clockWords(fireAt: String) -> String? {
        let p = fireAt.split(separator: "@").map(String.init)
        guard p.count >= 2 else { return nil }
        switch p[0] {
        case "hourly": return ":\(p[1]) hourly"
        case "daily": return p[1]
        case "weekly" where p.count == 3: return p[1].prefix(1).uppercased() + p[1].dropFirst() + " " + p[2]
        case "monthly" where p.count == 3: return "day " + p[1].replacingOccurrences(of: "day", with: "") + " " + p[2]
        default: return nil
        }
    }

    /// How the owner reads a schedule: "daily 04:00", "Sun 10:30", "hourly at :17", "monthly, day 1 04:10", "every 5m".
    static func display(_ words: String) -> String {
        switch cadenceSection(words) {
        case "Daily": return "daily " + words
        case "Once", "At login": return words
        case "Hourly": return words.hasSuffix("hourly") ? "hourly at " + words.replacingOccurrences(of: " hourly", with: "") : words
        case "Monthly": return "monthly, " + words
        default: return words
        }
    }

    /// The first time after `now` that a calendar schedule in `jobs.py` words runs; nil for an interval or a form it does not know.
    static func nextRun(_ words: String, after now: Date, calendar: Calendar = .current) -> Date? {
        let first = words.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? words
        var c = DateComponents()
        func hm(_ s: String) -> Bool {
            let p = s.split(separator: ":").map(String.init)
            guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return false }
            c.hour = h; c.minute = m; c.second = 0
            return true
        }
        if first.hasSuffix(" hourly") {
            guard let m = Int(first.dropFirst().replacingOccurrences(of: " hourly", with: "")) else { return nil }
            c.minute = m; c.second = 0
        } else if first.hasPrefix("day ") {
            let p = first.split(separator: " ").map(String.init)
            guard p.count == 3, let d = Int(p[1]), hm(p[2]) else { return nil }
            c.day = d
        } else if let f = first.first, f.isLetter {
            let p = first.split(separator: " ").map(String.init)
            let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            guard p.count == 2, let i = days.firstIndex(of: p[0].lowercased()), hm(p[1]) else { return nil }
            c.weekday = i + 1
        } else if !first.hasPrefix("every ") {
            guard hm(first) else { return nil }
        } else {
            return nil
        }
        return calendar.nextDate(after: now, matching: c, matchingPolicy: .nextTime)
    }

    /// Sort key inside a cadence section: the minute, the time of day, the weekday then time, the day then time.
    static func sortKey(_ words: String) -> String {
        let first = words.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? words
        if first.hasPrefix("every ") {
            let n = Int(first.dropFirst(6).dropLast()) ?? 0
            return String(format: "%06d", n * (first.hasSuffix("h") ? 60 : 1))
        }
        if first.hasSuffix(" hourly") { return first }
        if first.hasPrefix("day ") {
            let p = first.split(separator: " ").map(String.init)
            return String(format: "%02d", Int(p.count > 1 ? p[1] : "0") ?? 0) + (p.count > 2 ? p[2] : "")
        }
        if let f = first.first, f.isLetter {
            let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
            let p = first.split(separator: " ").map(String.init)
            let d = days.firstIndex(of: p[0].lowercased()) ?? 7
            return "\(d)" + (p.count > 1 ? p[1] : "")
        }
        return first
    }

    // ── launchd, as a record ────────────────────────────────────────────────

    static func lifetime(ofSchedule s: String) -> RunningRecord.Lifetime {
        switch s {
        case "always running": return .alwaysOn
        case "at login": return .atLogin
        case "on demand", "on file change", "": return .onDemand
        default: return .clock(s)
        }
    }

    /// The name a job is listed under: the table's, else the registry's, else its plist's own.
    static func jobName(_ j: [String: Any]) -> String {
        let label = j["label"] as? String ?? ""
        return Names.run(slug(here) + "/" + label) ?? (j["name"] as? String ?? label)
    }

    /// One launchd job from `jobs.py list`, with the buttons it has had since the Runtime tab: Start or Stop, Disable
    /// or Enable, and Open (its log, or the plist in Finder when it keeps none).
    static func launchdEntry(_ j: [String: Any]) -> RunningRecord {
        let script = AppPaths.lib("jobs.py")
        let label = j["label"] as? String ?? ""
        let schedule = j["schedule"] as? String ?? ""
        let running = j["running"] as? Bool ?? false
        let loaded = j["loaded"] as? Bool ?? false
        let exit = (j["last_exit"] as? NSNumber)?.intValue
        let failing = j["failing"] as? Bool ?? false
        let disabled = j["disabled"] as? Bool ?? false
        let life = lifetime(ofSchedule: schedule)
        let always = life == .alwaysOn
        let state: RunningRecord.State = running ? .running : disabled ? .disabled : failing ? .failing(exit: exit ?? 1)
            : !loaded ? .notLoaded : .stopped
        let last = failing ? "last run failed" : exit == 0 ? "last run ok" : "idle"
        let status = disabled ? "disabled" : running ? (always ? "running" : "running now") : !loaded ? "not loaded" : failing ? "last run failed"
            : always ? "stopped" : life == .onDemand ? "on demand" : last
        let isSelf = label == "io.github.alcatraz627.switchboard"
        var note = (always || life == .onDemand) ? status : "\(display(schedule)) \u{00B7} \(status)"
        if isSelf { note += " \u{00B7} this app" }
        let name = jobName(j)
        let rowState: SystemRow.State = running ? .on(menuGreen) : failing ? .count(exit ?? 1, menuRed) : .off
        var r = SystemRow(label: name, state: rowState, note: note,
                          tip: label + ((j["program"] as? String).map { " \u{00B7} runs \($0)" } ?? ""))
        // Two plists can carry one Label (pm2's user and root agents are both com.PM2).
        r.key = j["plist"] as? String ?? label
        r.labelIsName = true
        r.phone["schedule"] = schedule
        r.copies = file(inCommand: j["program"] as? String ?? "")
        let act: (String) -> () -> String? = { verb in {
            let err = SwitchboardApp.helperError(Services.run("/usr/bin/env", ["python3", script, verb, label], timeout: 15))
            WhatRuns.refresh()
            return err
        } }
        if isSelf {
            // Open only: Stop would quit the panel mid-click, Start would launch a second copy.
        } else if running {
            r.buttons.append(RowButton(label: "Stop", kind: .run(act("stop")),
                                       help: always ? "Unload it, so launchd stops restarting it. Start loads it again."
                                                    : "Stop this run. The next one still happens.",
                                       confirm: always ? "Stop \(name)? launchd will not restart it until you press Start." : nil))
        } else {
            r.buttons.append(RowButton(label: "Start", kind: .run(act("start")),
                                       help: loaded ? "Run it now" : "Load it into launchd and run it"))
        }
        if !isSelf {
            if disabled {
                r.buttons = [RowButton(label: "Enable", kind: .run(act("enable")), help: "Run at login and on its schedule")]
            } else {
                r.buttons.append(RowButton(label: "Disable", kind: .run(act("disable")),
                                           help: "Off until you enable it, restarts included",
                                           confirm: "Disable \(name)? It stops now and stays off after restarts until you press Enable."))
            }
        }
        let log = j["log"] as? String, plist = j["plist"] as? String
        if log != nil || plist != nil {
            r.buttons.append(RowButton(label: "Open", kind: .run({
                if let log = log { return SwitchboardApp.openPath(log, missing: "its log is not there yet") }
                guard let plist = plist, FileManager.default.fileExists(atPath: plist) else { return "its plist is gone" }
                DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: plist)]) }
                return nil
            }), help: log != nil ? "Open its log" : "Show its plist in Finder (it keeps no log)"))
        }
        let kind: RunningRecord.Kind = label.hasPrefix("sh.brew.") ? .database : life == .alwaysOn || life == .onDemand ? .daemon : .job
        var rec = RunningRecord(name: name, kind: kind, lifetime: life, state: state, owner: .launchd, row: r, launchd: label)
        if case .clock(let words) = life { rec.next = nextRun(words, after: Date()) }
        return rec
    }

    // ── gcc-schedule's registry, as a record ────────────────────────────────

    /// One entry of `~/.claude/scheduled/registry.json`. An adopted launchd job keeps the job's own record and adds its Copy;
    /// a timed one runs on the shared scheduler, so its schedule comes from `fire_at`.
    /// The file a command line is about: the script it runs, or else the last program it names that is the owner's own.
    static func file(inCommand command: String) -> String? {
        let words = command.replacingOccurrences(of: "$HOME", with: "~").split(whereSeparator: { " \"';".contains($0) }).map(String.init)
        let paths = words.filter { ($0.hasPrefix("~/") || $0.hasPrefix("/")) && !$0.contains(":") }
        if let script = paths.first(where: { p in [".sh", ".py", ".ts", ".js", ".mjs"].contains { p.hasSuffix($0) } }) { return script }
        return paths.first { p in !["/bin/", "/usr/", "/opt/", "/sbin/", "/dev/"].contains { p.hasPrefix($0) } }
    }

    static func registryEntry(name: String, _ r: [String: Any], jobsByLabel: [String: RunningRecord]) -> RunningRecord? {
        let label = r["label"] as? String
        let kindWord = r["kind"] as? String ?? ""
        let fire = r["fire_at"] as? String ?? ""
        let about = r["description"] as? String ?? ""
        let cmd = "bash ~/.claude/scripts/schedule/schedule.sh show \(name)"
        var life: RunningRecord.Lifetime = .alwaysOn
        var words: String? = nil
        if kindWord == "custom" || fire == "custom-schedule" {
            if let l = label, let job = jobsByLabel[l] { life = job.lifetime }
        } else if let w = clockWords(fireAt: fire) {
            life = .clock(w); words = w
        } else {
            life = .clock("at " + fire); words = "at " + fire
        }
        var row = SystemRow(label: name, state: .off, note: words.map(display) ?? "", tip: about.isEmpty ? name : about)
        row.key = "schedule-" + name
        row.labelIsName = true
        row.buttons = [RowButton(label: "Copy", kind: .copy(cmd), help: "Copy: \(cmd)")]
        func detail(_ k: String, _ v: String) -> SystemRow {
            var c = SystemRow(label: k, state: .off, note: v, tip: v)
            c.key = "schedule-\(name)-\(k)"
            c.showsBadge = false; c.noteLines = 0
            return c
        }
        if let w = words { row.children.append(detail("When", display(w))) }
        if !about.isEmpty, !about.hasPrefix("(adopted") { row.children.append(detail("About", about)) }
        if let c = r["command"] as? String, !c.isEmpty { row.children.append(detail("Runs", c)) }
        if let l = label { row.children.append(detail("launchd label", l)) }
        row.copies = file(inCommand: r["command"] as? String ?? "")
        var rec = RunningRecord(name: name, kind: words == nil ? .daemon : .job, lifetime: life, state: .unknown, owner: .gccSchedule,
                            row: row, launchd: label)
        if let w = words { rec.next = nextRun(w, after: Date()) }
        return rec
    }

    // ── Reads ───────────────────────────────────────────────────────────────

    static var registryPath: String { SwitchboardPaths.gccRoot + "/scheduled/registry.json" }
    static var historyPath: String { SwitchboardPaths.gccRoot + "/scheduled/history.jsonl" }

    static func readRegistry() -> [String: [String: Any]] {
        guard let d = FileManager.default.contents(atPath: registryPath),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o.compactMapValues { $0 as? [String: Any] }
    }

    /// The last run line of each job, read from the tail of the history file (the whole file is a quarter of a megabyte and growing).
    static func readHistory(tailBytes: Int = 600_000) -> [String: (date: Date, ok: Bool, exit: Int?)] {
        guard let h = FileHandle(forReadingAtPath: historyPath) else { return [:] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        try? h.seek(toOffset: start)
        guard let data = try? h.readToEnd(), let text = String(data: data, encoding: .utf8) else { return [:] }
        let iso = ISO8601DateFormatter()
        var out: [String: (date: Date, ok: Bool, exit: Int?)] = [:]
        for line in text.split(separator: "\n") {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  o["ev"] as? String == "run", let name = o["name"] as? String,
                  let ts = (o["ts"] as? String).flatMap(iso.date(from:)) else { continue }
            let outcome = o["outcome"] as? String ?? ""
            // only a run that says it passed reads as ok; a missed or unknown run is not claimed as a pass
            guard outcome != "unknown", outcome != "missed" else { continue }
            out[name] = (ts, outcome != "failed", (o["exit"] as? String).flatMap(Int.init) ?? (o["exit"] as? Int))
        }
        return out
    }

    /// This Mac's csync apps (`~/.config/csync/apps/*.json`), each with whether its port answers: a 300 ms connect, as csync does.
    /// An app that sleeps is never probed, since a probe would wake it.
    static func readLocalApps(dir: String = NSHomeDirectory() + "/.config/csync/apps", probe: (Int) -> Bool = { tcpOpen(port: $0) }) -> [[String: Any]] {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        return files.compactMap { f in
            guard let d = FileManager.default.contents(atPath: dir + "/" + f),
                  let a = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  a["builtin"] as? String != "switchboard" else { return nil }
            var port = a["webPort"] as? Int ?? a["port"] as? Int ?? 0
            if let pf = a["portFile"] as? String,
               let n = (try? String(contentsOfFile: (pf as NSString).expandingTildeInPath, encoding: .utf8))
                .flatMap({ Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) { port = n }
            guard port > 0 else { return nil }
            let state = a["sleeps"] as? Bool == true ? "sleep" : probe(port) ? "up" : "down"
            return ["name": a["name"] as? String ?? f, "title": a["title"] as? String ?? (a["name"] as? String ?? f),
                    "about": a["about"] as? String ?? "", "port": port, "web": a["web"] as? Bool ?? false, "state": state]
        }
    }

    /// Whether something accepts a connection on a local port within `timeout` seconds.
    static func tcpOpen(port: Int, timeout: TimeInterval = 0.3) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(truncatingIfNeeded: port)).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if rc == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&p, 1, Int32(timeout * 1000)) > 0 else { return false }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        return err == 0
    }

    /// A csync app as a record: a page the owner opens, up when its port answers.
    static func appEntry(_ a: [String: Any], device: String = here, host: String? = nil) -> RunningRecord? {
        guard a["web"] as? Bool != false else { return nil }
        let title = a["title"] as? String ?? a["name"] as? String ?? "?"
        let port = a["port"] as? Int ?? 0
        let st = a["state"] as? String ?? "down"
        let state: RunningRecord.State = st == "up" ? .running : st == "sleep" ? .asleep : .stopped
        let url = (a["url"] as? String) ?? (port > 0 && device == here ? "http://localhost:\(port)" : nil)
        let note = state == .running ? (port > 0 ? "serving :\(port)" : "up") : state == .asleep ? "asleep, wakes when opened" : "not answering"
        var row = SystemRow(label: title, state: state == .running ? .on(menuGreen) : .off, note: note,
                            tip: a["about"] as? String ?? title, link: state == .running || state == .asleep ? url : nil)
        row.key = "app-\(slug(device))-\(a["name"] as? String ?? title)"
        row.labelIsName = true
        return RunningRecord(name: title, kind: .page, lifetime: .alwaysOn, device: device, state: state, owner: .csyncApps, row: row,
                         ports: device == here && port > 0 ? [port] : [], keys: device == here ? [] : ["x:\(a["name"] as? String ?? title)"])
    }

    // ── The Services tab's groups ───────────────────────────────────────────

    /// A fixture for pictures: Decision Pages and the relay read as stopped. Nothing is stopped.
    static func demoDown(_ rs: [RunningRecord]) -> [RunningRecord] {
        rs.map { r in
            guard ["Decision Pages", "relay"].contains(r.name) else { return r }
            var r = r
            r.state = .stopped
            r.row = r.row.with(state: .off, note: "stopped")
            return r
        }
    }

    /// What the adapters hand over besides records: the aggregated rows that are not one thing each.
    struct ServicesExtras {
        /// One row per project that owns a set of ports, with those ports inside it.
        var projects: [SystemRow] = []
        /// The One-offs summary row: running ones as children, Reap on its buttons.
        var oneOffs: SystemRow? = nil
        /// Memory pressure, mem-guard and the mlx jobs: facts about the models, not services.
        var modelExtras: [SystemRow] = []
        /// A section whose helper could not be read, by title.
        var statuses: [String: ReadingState] = [:]
    }

    static func servicesGroups(_ records: [RunningRecord], extras: ServicesExtras = ServicesExtras()) -> [SystemGroup] {
        var by: [String: [RunningRecord]] = [:]
        for r in records { if case .services(let s) = placement(r) { by[s, default: []].append(r) } }
        func rows(_ title: String) -> [SystemRow] {
            let rs = by[title] ?? []
            func flagged(_ r: RunningRecord) -> SystemRow {
                var row = r.row
                row.phone["always_on"] = r.lifetime == .alwaysOn
                row.phone["down"] = isDown(r)
                row.phone["running"] = r.isRunning
                if isDown(r), !row.note.hasPrefix("\u{26A0}\u{FE0E}") { row = row.with(note: "\u{26A0}\u{FE0E} " + row.note) }
                return row
            }
            switch title {
            case "Pages":
                return rs.sorted { (pageOrder.firstIndex(of: $0.name) ?? 99, $0.name) < (pageOrder.firstIndex(of: $1.name) ?? 99, $1.name) }.map(flagged)
            case "Background":
                // a down one first, then running, then the ones left off on purpose
                func rankOf(_ r: RunningRecord) -> Int { isDown(r) ? 0 : r.isRunning ? 1 : 2 }
                return rs.sorted { (rankOf($0), $0.name.lowercased()) < (rankOf($1), $1.name.lowercased()) }.map(flagged)
            case "Databases":
                return rs.sorted { $0.name < $1.name }.map(flagged)
            case "Dev servers":
                return devServerRows(rs)
            case "Projects":
                return extras.projects
            case "One-offs":
                return extras.oneOffs.map { [$0] } ?? []
            case "Models":
                return rs.map(flagged) + extras.modelExtras
            default:
                return rs.sorted { $0.name.lowercased() < $1.name.lowercased() }.map(flagged)
            }
        }
        var out: [SystemGroup] = []
        for title in ["Projects", "Pages", "Background", "Databases", "Dev servers", "One-offs", "Models"] {
            let r = rows(title)
            let st = extras.statuses[title]
            if !r.isEmpty || st != nil { out.append(SystemGroup(title: title, rows: r, status: st)) }
        }
        for title in by.keys.filter({ $0.hasPrefix("On ") }).sorted() {
            Visibility.registerDeviceSection(title)
            out.append(SystemGroup(title: title, rows: rows(title)))
        }
        return out
    }

    /// Running servers one row each; the idle claims fold into one row, and your own pinned ports into another.
    private static func devServerRows(_ rs: [RunningRecord]) -> [SystemRow] {
        let running = rs.filter { $0.isRunning && $0.tier != 1 }.sorted { $0.name < $1.name }
        let idle = rs.filter { !$0.isRunning && $0.tier == 2 }.sorted { ($0.ports.first ?? 0) < ($1.ports.first ?? 0) }
        let yours = rs.filter { $0.tier == 1 }.sorted { ($0.ports.first ?? 0) < ($1.ports.first ?? 0) }
        var rows = running.map { r -> SystemRow in
            var row = r.row; row.phone["running"] = true; return row
        }
        if !idle.isEmpty {
            var r = SystemRow(label: "\(idle.count) idle claims", state: .off, note: "ports claimed, nothing running",
                              tip: "Tier 2 servers with a port in the ledger and nothing listening. Open one to start it.")
            r.key = "dev-idle"
            r.children = idle.map(\.row)
            r.showsBadge = false
            rows.append(r)
        }
        if !yours.isEmpty {
            let up = yours.filter(\.isRunning)
            var r = SystemRow(label: "Your ports", state: up.isEmpty ? .off : .count(up.count, menuGreen),
                              note: yours.flatMap(\.ports).map(String.init).joined(separator: ", ") + " \u{00B7} \(up.count) in use",
                              tip: "Tier 1: your own ports. Agents never take them. Read-only here.")
            r.key = "dev-pins"
            r.children = yours.map(\.row)
            rows.append(r)
        }
        return rows
    }

    // ── The Schedules tab's groups ──────────────────────────────────────────

    /// Failing, then each cadence, then what logs in, then the session duties as the Queue built them.
    static let scheduleSections = ["Failing", "Every few minutes", "Hourly", "Daily", "Weekly", "Monthly", "Once", "At login", "Session duties"]

    static func scheduleGroups(_ records: [RunningRecord], duties: [SystemRow] = [], dutyStatus: ReadingState? = nil,
                               hidden: Set<String> = [], now: Date = Date()) -> [SystemGroup] {
        var failing: [SystemRow] = []
        var by: [String: [(String, SystemRow)]] = [:]
        for r in records {
            guard case .schedules(let section) = placement(r), !hidden.contains(section) || isFailingClock(r) && !hidden.contains("Failing") else { continue }
            let row = scheduleRow(r, now: now)
            if isFailingClock(r), !hidden.contains("Failing") { failing.append(row) } else if !hidden.contains(section) {
                var words = ""
                if case .clock(let w) = r.lifetime { words = w }
                by[section, default: []].append((sortKey(words) + "|" + r.name, row))
            }
        }
        var out: [SystemGroup] = []
        if !failing.isEmpty { out.append(SystemGroup(title: "Failing", rows: failing.sorted { $0.label < $1.label })) }
        for s in scheduleSections.dropFirst().dropLast() {
            guard let rows = by[s], !rows.isEmpty else { continue }
            out.append(SystemGroup(title: s, rows: rows.sorted { $0.0 < $1.0 }.map(\.1)))
        }
        if !hidden.contains("Session duties"), !duties.isEmpty || dutyStatus != nil {
            out.append(SystemGroup(title: "Session duties", rows: duties, status: duties.isEmpty ? dutyStatus : nil))
        }
        return out
    }

    static func isFailingClock(_ r: RunningRecord) -> Bool {
        if let l = r.lastRun { return !l.ok }
        if case .failing = r.state { return true }
        return false
    }

    /// One clock job: its name, when it runs in words, how its last run ended and how long ago.
    static func scheduleRow(_ r: RunningRecord, now: Date) -> SystemRow {
        var words = ""
        if case .clock(let w) = r.lifetime { words = display(w) } else if r.lifetime == .atLogin { words = "at login" }
        var last: String
        if let l = r.lastRun {
            last = (l.ok ? "ok " : "failed ") + age(l.0, now: now)
        } else if case .failing = r.state { last = "last run failed" }
        else if r.state == .disabled { last = "off" }
        else if r.state == .notLoaded { last = "not loaded" }
        else if r.owners.contains(.launchd) { last = "last run ok" }
        else { last = "no run recorded" }
        var state: SystemRow.State = .ok
        var broke = false
        if isFailingClock(r) {
            var code = 1
            if case .failing(let e) = r.state { code = e }
            state = .count(max(code, 1), menuRed); broke = true
        } else if r.state == .disabled { state = .off }
        var row = r.row.with(label: r.name, state: state, note: words + " \u{00B7} " + last)
        if r.lastRun == nil, !r.owners.contains(.launchd), !broke { row.showsBadge = false }
        row.struck = r.state == .disabled
        row.broken = broke
        if let n = r.next { row.phone["next_run"] = Int(n.timeIntervalSince1970) }
        if broke, let run = r.lastRun, !run.ok { row.failedAt = run.0 }
        row.phone["failing"] = broke
        row.phone["schedule"] = words
        if let l = r.lastRun {
            var c = SystemRow(label: "Last run", state: .off, note: (l.ok ? "ok, " : "failed, ") + age(l.0, now: now), tip: "From the scheduler's history")
            c.key = (row.key ?? r.id) + "-last"; c.showsBadge = false; c.noteLines = 0
            row.children.insert(c, at: min(1, row.children.count))
        }
        return row
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

/// Joins the real duplicates of today's lists into records and checks each lands once, in the right tab. Every entry is built
/// the way an adapter builds it (a launchd job through `launchdEntry`, the others by hand), and nothing is started or read.
func probeWhatRuns() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    func entry(_ name: String, _ kind: RunningRecord.Kind, _ life: RunningRecord.Lifetime = .alwaysOn, state: RunningRecord.State = .running,
               owner: RunningRecord.Registry, launchd: String? = nil, pm2: String? = nil, ports: [Int] = [], keys: [String] = [],
               buttons: [String] = [], switchRow: Bool = false, device: String = WhatRuns.here) -> RunningRecord {
        var row = SystemRow(label: name, state: .on(menuGreen), note: "")
        row.buttons = buttons.map { RowButton(label: $0, kind: .run({ nil })) }
        if switchRow { row.action = {} }
        return RunningRecord(name: name, kind: kind, lifetime: life, device: device, state: state, owner: owner, row: row,
                         launchd: launchd, pm2: pm2, ports: ports, keys: keys)
    }
    func job(_ label: String, _ schedule: String, running: Bool = false, failing: Bool = false) -> RunningRecord {
        WhatRuns.launchdEntry(["label": label, "name": label.split(separator: ".").last.map(String.init) ?? label, "schedule": schedule,
                               "loaded": true, "running": running, "last_exit": failing ? 1 : 0, "failing": failing, "disabled": false])
    }
    func one(_ rs: [RunningRecord], _ id: String) -> RunningRecord? { rs.first { $0.id == id } }

    // the duplicates of spec 5.7
    let dp = [entry("Decision Pages", .page, owner: .serviceRow, pm2: "decision-pages", ports: [5106], switchRow: true),
              entry("kanban", .devServer, .onDemand, owner: .portLedger, pm2: "kanban", ports: [5106], buttons: ["Stop"]),
              entry("Decision pages", .page, owner: .csyncApps, ports: [5106])]
    let hub = [entry("Session Hub", .page, owner: .serviceRow, ports: [5400], switchRow: true),
               entry("claude-instances-hub", .devServer, .onDemand, owner: .portLedger, ports: [5400], buttons: ["Kill"]),
               entry("Sessions", .page, owner: .csyncApps, ports: [5400])]
    let ipc = [entry("ipc Broker", .daemon, owner: .serviceRow, launchd: "com.alcatraz.claude-ipc"),
               job("com.alcatraz.claude-ipc", "always running", running: true),
               entry("claude-ipc", .daemon, owner: .gccSchedule, launchd: "com.alcatraz.claude-ipc")]
    let fd = [entry("frontdesk", .devServer, .onDemand, owner: .portLedger, pm2: "frontdesk", ports: [5127], buttons: ["Stop"]),
              entry("Frontdesk", .page, owner: .csyncApps, ports: [5127]),
              entry("frontdesk", .daemon, owner: .gccSchedule, launchd: "com.alcatraz.frontdesk")]
    let home = [5000, 5080, 5443].map { entry("csync-router-\($0)", .page, .alwaysOn, state: $0 == 5443 ? .stopped : .running, owner: .portLedger, ports: [$0]) }
    let docs = [entry("bfb-phone", .devServer, .onDemand, owner: .portLedger, pm2: "bfb-phone", ports: [5123], buttons: ["Disable"]),
                entry("Docs", .page, owner: .csyncApps, ports: [5123]),
                job("com.csync.agent", "always running", running: true)]
    let lmnet = [entry("lm-net", .devServer, .onDemand, owner: .portLedger, ports: [5119], buttons: ["Disable"]),
                 job("com.alcatraz.lm-net", "always running", running: true),
                 entry("lm-net", .daemon, owner: .gccSchedule, launchd: "com.alcatraz.lm-net")]
    let ollama = [entry("Ollama", .model, .onDemand, state: .stopped, owner: .lm, keys: ["x:ollama"]),
                  job("com.alcatraz.local-models-ollama", "on demand")]
    let remote = [entry("Claude Remote", .daemon, .onDemand, state: .stopped, owner: .serviceRow, launchd: "com.alcatraz.gcc-claude-rc", switchRow: true),
                  job("com.alcatraz.gcc-claude-rc", "on demand"),
                  { var e = entry("claude-rc", .daemon, .onDemand, state: .unknown, owner: .pm2, pm2: "claude-rc"); e.asChild = true; return e }()]
    let all = dp + hub + ipc + fd + home + docs + lmnet + ollama + remote
    let rs = WhatRuns.merge(all)

    check("Decision pages, the dev server and csync's app are one record", one(rs, "mac/port:5106")?.owners.count == 3,
          "\(rs.filter { $0.ports.contains(5106) }.count) records")
    check("the session hub is one record", rs.filter { $0.ports.contains(5400) }.count == 1)
    check("the ipc broker, its launchd job and its registry entry are one record", one(rs, "mac/com.alcatraz.claude-ipc")?.owners.count == 3)
    check("Frontdesk's port, pm2 app and registry entry are one record", one(rs, "mac/com.alcatraz.frontdesk")?.owners.count == 3,
          rs.filter { $0.ports.contains(5127) }.map(\.id).joined(separator: ","))
    check("Home is one record with three addresses", rs.filter { $0.ports.contains(5000) }.count == 1
          && one(rs, "mac/port:5000")?.addresses == [":5000", ":5080", ":5443"] && one(rs, "mac/port:5000")?.name == "Home")
    check("Docs is not joined to the csync agent that serves it", one(rs, "mac/port:5123")?.owners.contains(.launchd) == false
          && one(rs, "mac/com.csync.agent") != nil)
    check("lm net's port, launchd job and registry entry are one record", rs.filter { $0.name == "lm net" }.count == 1
          && one(rs, "mac/com.alcatraz.lm-net")?.owners.count == 3)
    check("Ollama joins its on-demand launchd job", one(rs, "mac/com.alcatraz.local-models-ollama")?.owners.contains(.lm) == true
          && one(rs, "mac/com.alcatraz.local-models-ollama").map { WhatRuns.placement($0) } == .services("Models"))
    check("Claude Remote's launchd job and pm2 app are one record, and the pm2 app shows as a line under it",
          one(rs, "mac/com.alcatraz.gcc-claude-rc")?.owners.contains(.pm2) == true
          && one(rs, "mac/com.alcatraz.gcc-claude-rc")?.row.children.contains { $0.label == "claude-rc" } == true)
    let cr = one(rs, "mac/com.alcatraz.gcc-claude-rc")
    check("Claude Remote's row is started from one place: the switch, and no second Start or Stop beside it",
          cr?.row.action != nil && cr?.row.buttons.contains { ["Start", "Stop"].contains($0.label) } == false)
    check("the tab's names come from one table", one(rs, "mac/port:5106")?.name == "Decision Pages" && one(rs, "mac/port:5400")?.name == "Session Hub")

    // one start to a record
    let two = WhatRuns.merge([entry("x", .devServer, owner: .portLedger, ports: [9], buttons: ["Start", "Open"]),
                              entry("x", .devServer, owner: .pm2, ports: [9], buttons: ["Start", "Stop"])])
    check("a record two owners can start keeps one Start", two.first?.row.buttons.filter { $0.label == "Start" }.count == 1
          && two.first?.row.buttons.filter { $0.label == "Stop" }.count == 0, two.first?.row.buttons.map(\.label).joined(separator: ",") ?? "")
    check("the switch's own Start wins over a ledger button", one(rs, "mac/port:5106")?.row.buttons.contains { $0.label == "Stop" } == false
          && one(rs, "mac/port:5106")?.row.action != nil)

    // where each lands
    let pg = job("sh.brew.postgresql@17", "always running", running: true)
    check("postgres lands as a database", pg.kind == .database && WhatRuns.placement(WhatRuns.merge([pg])[0]) == .services("Databases"))
    let nginx = WhatRuns.merge([entry("nginx", .database, .onDemand, state: .notLoaded, owner: .brew, launchd: "homebrew.mxcl.nginx")])
    check("nginx is Background, a web server and no database", nginx.first.map { WhatRuns.placement($0) } == .services("Background"))
    let kinds: [(String, String, Bool)] = [("a.always", "always running", false), ("a.demand", "on demand", false), ("a.login", "at login", true),
                                           ("a.five", "every 5m", true), ("a.daily", "04:00", true), ("a.week", "Sun 10:30", true),
                                           ("a.month", "day 1 04:10", true), ("a.hour", ":17 hourly", true)]
    let placed = WhatRuns.merge(kinds.map { job($0.0, $0.1) })
    func inSchedules(_ r: RunningRecord) -> Bool { if case .schedules = WhatRuns.placement(r) { return true }; return false }
    check("nothing always-on or on-demand lands in Schedules", placed.filter { r in kinds.contains { $0.0 == r.launchd && !$0.2 } }.allSatisfy { !inSchedules($0) })
    check("no clock job lands in Services", placed.filter { r in kinds.contains { $0.0 == r.launchd && $0.2 } }.allSatisfy(inSchedules))
    let sections = Dictionary(uniqueKeysWithValues: placed.compactMap { r -> (String, String)? in
        if case .schedules(let s) = WhatRuns.placement(r), let l = r.launchd { return (l, s) }; return nil })
    check("every cadence lands in its section", sections == ["a.login": "At login", "a.five": "Every few minutes", "a.daily": "Daily",
                                                              "a.week": "Weekly", "a.month": "Monthly", "a.hour": "Hourly"], "\(sections)")
    check("the scheduler is a daemon in Services though it fires every minute",
          WhatRuns.merge([job("com.alcatraz.gcc-cron", "every 1m")]).first.map { WhatRuns.placement($0) } == .services("Background"))
    check("another device's apps get a section of their own",
          WhatRuns.placement(entry("Docs", .page, owner: .csyncApps, device: "rpi")) == .services("On rpi"))

    // schedules in words
    check("a registry time reads as launchd words", WhatRuns.clockWords(fireAt: "daily@03:15") == "03:15"
          && WhatRuns.clockWords(fireAt: "weekly@sun@10:00") == "Sun 10:00"
          && WhatRuns.clockWords(fireAt: "monthly@day1@04:10") == "day 1 04:10" && WhatRuns.clockWords(fireAt: "hourly@17") == ":17 hourly")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 2, minute: 0))!
    func at(_ words: String) -> String? { WhatRuns.nextRun(words, after: base, calendar: cal).map { c in
        let p = cal.dateComponents([.month, .day, .hour, .minute], from: c); return "\(p.month!)-\(p.day!) \(p.hour!):\(p.minute!)" } }
    check("the next run of a daily, weekly, monthly and hourly job", at("03:15") == "12-12 3:15" && at("Sun 10:00") == "12-13 10:0"
          && at("day 1 04:10") == "1-1 4:10" && at(":17 hourly") == "12-12 2:17" && at("every 5m") == nil, "\(at("03:15") ?? "nil") \(at("Sun 10:00") ?? "nil") \(at("day 1 04:10") ?? "nil")")

    // the Schedules tab's sections
    var failed = job("com.alcatraz.nightly", "04:00", failing: true)
    failed.lastRun = (Date().addingTimeInterval(-3600), ok: false)
    let okJob = job("com.alcatraz.weekly", "Sun 10:30")
    let recs = WhatRuns.merge([failed, okJob])
    let groups = WhatRuns.scheduleGroups(recs)
    check("a failing job's own row is under Failing and nowhere else",
          groups.first?.title == "Failing" && groups.flatMap(\.rows).filter { $0.label == "nightly" }.count == 1, groups.map(\.title).joined(separator: ","))
    check("hiding Failing puts it back in its cadence", WhatRuns.scheduleGroups(recs, hidden: ["Failing"]).map(\.title) == ["Daily", "Weekly"])
    check("a hidden cadence is not listed", WhatRuns.scheduleGroups(recs, hidden: ["Weekly"]).map(\.title) == ["Failing"])

    // what the two tabs lead with
    let down = SystemGroup(title: "Background", rows: [
        { var r = SystemRow(label: "kanban", state: .off, note: ""); r.phone = ["always_on": true, "down": true, "running": false]; return r }(),
        { var r = SystemRow(label: "relay", state: .on(menuGreen), note: ""); r.phone = ["always_on": true, "down": false, "running": true]; return r }()])
    check("Services names who is down and counts who runs", ShapeMac.alwaysOn([down]) == ShapeMac.AlwaysOn(running: 1, down: ["kanban"])
          && ShapeMac.alwaysOn([SystemGroup(title: "Pages", rows: [])]) == nil)
    let tile = ShapeMac.runtimeTiles([down]).first
    check("a down record lights its card, which counts what is up", tile?.lamp == .stop && tile?.parts == ["1 of 2 up"], tile?.parts.first ?? "none")
    let joined = ShapeMac.join([SystemGroup(title: "Databases", rows: down.rows), SystemGroup(title: "Pages", rows: []), SystemGroup(title: "Models", rows: down.rows)], tab: "runtime")
    check("small sections join, and every row is kept", joined.map(\.title) == ["Data and models", "Pages"] && joined[0].rows.count == 4)
    check("a job's file is the script it runs, not the shell or the place it writes to",
          WhatRuns.file(inCommand: "PATH=/opt/homebrew/bin:/bin bash ~/.claude/scripts/a.sh >> ~/.claude/logs/a.log") == "~/.claude/scripts/a.sh"
          && WhatRuns.file(inCommand: "$HOME/.local/bin/i-dream reader run") == "~/.local/bin/i-dream" && WhatRuns.file(inCommand: "/bin/bash") == nil)

    // the hide keys, as they migrate
    let m = Visibility.migrated(sections: ["runtime::Services", "runtime::Local models", "runtime::Schedules", "queue::Scheduled",
                                           "queue::Cron duties", "system::Repos"], tabs: [])
    check("Services splits, Local models renames, Runtime's Schedules hides the tab",
          m.sections.contains("runtime::Pages") && m.sections.contains("runtime::Background") && m.sections.contains("runtime::Models")
          && !m.sections.contains("runtime::Services") && m.tabs == ["schedules"])
    let u = Visibility.splitUsage(sections: ["usage::Codex", "system::Repos"], tabs: ["home"])
    check("a hidden Codex section hides its tab, and a hidden Usage hides what it held", u.tabs == ["home", "codex"] && u.sections == ["system::Repos"]
          && Visibility.splitUsage(sections: [], tabs: ["usage"]).tabs == ["usage", "codex", "pace", "keepwarm"])
    check("Queue's Scheduled hides every cadence and Cron duties hides Session duties",
          m.sections.contains("schedules::Daily") && m.sections.contains("schedules::At login")
          && m.sections.contains("schedules::Session duties") && m.sections.contains("system::Repos") && !m.sections.contains("queue::Scheduled"))

    // csync's apps
    let dir = NSTemporaryDirectory() + "sb-apps-probe-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dir) }
    func write(_ name: String, _ json: String) { FileManager.default.createFile(atPath: dir + "/" + name + ".json", contents: Data(json.utf8)) }
    write("a", #"{"name":"a","title":"Alpha","port":41001,"web":true}"#)
    write("b", #"{"name":"b","title":"Beta","port":41002,"web":true,"sleeps":true}"#)
    write("c", #"{"name":"c","title":"Gamma","builtin":"switchboard"}"#)
    var probed: [Int] = []
    let apps = WhatRuns.readLocalApps(dir: dir, probe: { probed.append($0); return $0 == 41001 })
    check("csync's apps are read and each port is probed", apps.map { $0["title"] as? String ?? "" } == ["Alpha", "Beta"] && apps.first?["state"] as? String == "up")
    check("a sleeping app is never probed, so it is never woken", !probed.contains(41002) && apps.last?["state"] as? String == "sleep", "\(probed)")
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    var sa = sockaddr_in(); sa.sin_family = sa_family_t(AF_INET); sa.sin_addr.s_addr = inet_addr("127.0.0.1"); sa.sin_port = 0
    _ = withUnsafePointer(to: &sa) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    listen(listener, 1)
    var bound = sockaddr_in(); var blen = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &bound) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &blen) } }
    let livePort = Int(UInt16(bigEndian: bound.sin_port))
    check("a 300 ms connect tells a listening port from a closed one", WhatRuns.tcpOpen(port: livePort) && !WhatRuns.tcpOpen(port: 1))
    close(listener)
    return lines
}

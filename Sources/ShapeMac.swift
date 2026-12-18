// ShapeMac.swift
// How the Mac's two "what runs" tabs are laid out. Services leads with whether everything that
// should always be running is, and Schedules with what runs next. Both read the rows their
// reader already built, so a tab's shape never reads anything of its own.

import SwiftUI

enum ShapeMac {
    static func runtime(store: PolicyStore) -> TabShape {
        let groups = store.systemGroups.filter { SystemTabView.groupHome[$0.title] == "runtime" }
        return TabShape(
            focal: alwaysOn(groups).map { f in { AnyView(VStack(spacing: sc(8)) { ServicesFocal(facts: f); KitCardTabs(mode: .jump, tabs: runtimeTiles(groups)) }) } },
            plan: { join($0, tab: "runtime").map(runtimeSection) })
    }

    static func schedules(store: PolicyStore) -> TabShape {
        let groups = (store.catalogs["schedules"] ?? []).filter { !store.hiddenSections.contains("schedules::" + $0.title) }
        let services = store.systemGroups.filter { SystemTabView.groupHome[$0.title] == "runtime" }
        return TabShape(
            focal: nextRuns(groups, now: store.now).map { f in
                { AnyView(VStack(spacing: 0) { KitDayClock(jobs: clockJobs(groups, store: store), now: store.now); SchedulesFocal(facts: f) }) }
            },
            summary: { scheduleSummary(groups, services: services) },
            plan: { join($0, tab: "schedules").map(scheduleSection) })
    }

    // ── Sections joined so no one kind outweighs the rest ───────────────────

    /// The reader's groups that share a section, by tab. Settings still hides each by its own name.
    private static let homes: [String: [String: String]] = [
        "runtime": ["Projects": "Projects and ports", "Dev servers": "Projects and ports", "One-offs": "Projects and ports",
                    "Databases": "Data and models", "Models": "Data and models"],
        "schedules": ["Every few minutes": "Through the day", "Hourly": "Through the day", "Monthly": "Monthly and once", "Once": "Monthly and once",
                      "At login": "Login and sessions", "Session duties": "Login and sessions"],
    ]
    static func home(_ tab: String, _ title: String) -> String { homes[tab]?[title] ?? title }

    static func join(_ groups: [SystemGroup], tab: String) -> [SystemGroup] {
        var order: [String] = [], rows: [String: [SystemRow]] = [:], status: [String: ReadingState] = [:]
        for g in groups {
            let t = home(tab, g.title)
            if rows[t] == nil { order.append(t) }
            rows[t, default: []] += g.rows
            if status[t] == nil { status[t] = g.status }
        }
        return order.map { SystemGroup(title: $0, rows: rows[$0] ?? [], status: status[$0]) }
    }

    /// Opens a section for this visit and lands on its first row.
    static func go(_ tab: String, _ title: String, _ rows: [SystemRow]) -> () -> Void {
        {
            withAnimation(Motion.slow) { FoldMemory.shared.reveal(FoldMemory.key(tab, title)) }
            if let k = rows.first.map({ $0.key ?? $0.label }) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Reveal.shared.show(k) } }
        }
    }

    static func runtimeTiles(_ groups: [SystemGroup]) -> [KitCardTab] {
        let short = ["Projects and ports": "Ports", "Data and models": "Data"]
        return join(groups, tab: "runtime").filter { !$0.rows.isEmpty }.map { g in
            // a project's own ports count as its parts; a row that only sums others up counts for nothing
            let parts = g.rows.flatMap { r in r.phone["running"] == nil && !r.children.isEmpty && g.title == "Projects and ports" ? r.children : [r] }
            let rows = parts.filter { r in
                switch r.state { case .on, .off: return r.phone["running"] != nil || (r.showsBadge && !r.isSwitch); case .count, .ok: return r.phone["running"] != nil }
            }
            let up = rows.filter { $0.phone["running"] as? Bool ?? $0.isOn }.count
            let down = rows.filter { $0.phone["down"] as? Bool == true }.count
            let title = short[g.title] ?? (g.title.hasPrefix("On ") ? String(g.title.dropFirst(3)) : g.title)
            return KitCardTab(id: g.title, title: title, icon: Icons.section[g.title] ?? "network",
                              parts: rows.isEmpty ? [] : ["\(up) of \(rows.count) up"], lamp: down > 0 ? .stop : nil,
                              help: "\(g.title): \(up) of \(rows.count) up", action: go("runtime", g.title, g.rows))
        }
    }

    /// Every job with a time of its own, for the clock. A click on one opens its section and lands on its row.
    static func clockJobs(_ groups: [SystemGroup], store: PolicyStore? = nil) -> [KitDayClock.Job] {
        groups.flatMap { g in g.rows.compactMap { r -> KitDayClock.Job? in
            guard let t = r.phone["next_run"] as? Int else { return nil }
            // a failing job sits in a section of its own, so its words say how often it runs
            let cadence = r.note.components(separatedBy: " · ").first ?? ""
            return KitDayClock.Job(name: r.label, cadence: cadence, at: Date(timeIntervalSince1970: TimeInterval(t)),
                                   outer: cadence.hasPrefix("daily") || cadence.hasPrefix("hourly"), hourly: cadence.hasPrefix("hourly"), failing: r.broken, row: r.id,
                                   open: {
                                       let title = home("schedules", g.title)
                                       if let store {
                                           if !Catalog.filter([g], store.queries["schedules"] ?? "").flatMap(\.rows).contains(where: { $0.id == r.id }) {
                                               store.queries["schedules"] = ""
                                           }
                                           store.shownInFull.insert(FoldMemory.key("schedules", title))
                                       }
                                       go("schedules", title, [r])()
                                   })
        } }
    }

    // ── Services ────────────────────────────────────────────────────────────

    struct AlwaysOn: Equatable {
        var running: Int
        var down: [String]
    }

    /// How many always-on things run, and which are down. Nil when nothing always-on has been read.
    static func alwaysOn(_ groups: [SystemGroup]) -> AlwaysOn? {
        let rows = groups.flatMap(\.rows).filter { $0.phone["always_on"] as? Bool == true }
        guard !rows.isEmpty else { return nil }
        return AlwaysOn(running: rows.filter { $0.phone["running"] as? Bool == true }.count,
                        down: rows.filter { $0.phone["down"] as? Bool == true }.map(\.label))
    }

    static func runtimeSection(_ g: SystemGroup) -> ShapedSection {
        var s = ShapedSection(g)
        s.icon = Icons.section[g.title] ?? (g.title.hasPrefix("On ") ? "network" : nil)
        let down = g.rows.filter { $0.phone["down"] as? Bool == true }.count
        let up = g.rows.filter { $0.phone["running"] as? Bool == true }.count
        switch g.title {
        case "Background": s.words = down > 0 ? "\(down) down" : "all up"
        case "Projects and ports": s.words = "\(up) up"
        case "Data and models":
            s.words = "\(up) up"
            // macOS's own memory pressure is the one model fact worth a lamp on a folded plate
            if let p = g.rows.first(where: { $0.label == "Memory pressure" }), p.note != "normal", p.note != "unknown" {
                s.lamp = p.note == "warn" ? .caution : .stop
            }
        default:
            if g.title.hasPrefix("On ") {
                let on = g.rows.filter { $0.isOn }.count
                s.words = "\(on) of \(g.rows.count) up"
            }
        }
        return s
    }

    // ── Schedules ───────────────────────────────────────────────────────────

    struct Next: Equatable {
        var within24h: Int
        var failing: Int
        var name: String
        var at: Date
    }

    /// The runs due in the next 24 hours and the soonest one; nil when no timed job is known.
    static func nextRuns(_ groups: [SystemGroup], now: Date) -> Next? {
        // a time already past is a run that happened or was missed, not the next one
        let timed = groups.flatMap { g in g.rows.compactMap { r -> (String, Date)? in
            (r.phone["next_run"] as? Int).map { (r.label, Date(timeIntervalSince1970: TimeInterval($0))) }
        } }.filter { $0.1 > now }
        guard let soonest = timed.min(by: { $0.1 < $1.1 }) else { return nil }
        let failing = groups.first { $0.title == "Failing" }?.rows.count ?? 0
        return Next(within24h: timed.filter { $0.1.timeIntervalSince(now) < 86_400 }.count, failing: failing,
                    name: soonest.0, at: soonest.1)
    }

    /// "03:00" today, "Sun 10:00" another day.
    static func clock(_ d: Date, now: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }

    static func scheduleSummary(_ groups: [SystemGroup], services: [SystemGroup]) -> [KitSummaryBit] {
        let clockRows = groups.filter { !["At login", "Session duties", "Schedules"].contains($0.title) }.flatMap(\.rows)
        guard !groups.isEmpty else { return [] }
        var bits = [KitSummaryBit("\(clockRows.count) on the clock")]
        let failing = groups.first { $0.title == "Failing" }?.rows.count ?? 0
        bits.append(failing > 0 ? KitSummaryBit("\(failing) failing", lamp: .stop) : KitSummaryBit("none failing", lamp: .clear))
        if let sched = services.flatMap(\.rows).first(where: { $0.label == "Scheduler" }) {
            let every = (sched.phone["schedule"] as? String).map { ", " + $0 } ?? ""
            bits.append(KitSummaryBit("runs on Scheduler" + every, lamp: sched.phone["down"] as? Bool == true ? .stop : nil))
        }
        let duties = groups.first { $0.title == "Session duties" }?.rows.filter { !$0.label.hasSuffix(" ended") }.count ?? 0
        if duties > 0 { bits.append(KitSummaryBit("\(duties) session dut\(duties == 1 ? "y" : "ies")")) }
        return bits
    }

    static func scheduleSection(_ g: SystemGroup) -> ShapedSection {
        var s = ShapedSection(g)
        s.icon = Icons.section[g.title]
        return s
    }
}

/// The Services lead: a signal head for always-on health, how many run, and who is down. Port policy is its link.
struct ServicesFocal: View {
    let facts: ShapeMac.AlwaysOn
    @Environment(\.look) private var look

    var body: some View {
        KitFocal(mark: .head(facts.down.isEmpty ? .clear : .stop), figure: .flap(facts.running), word: "ALWAYS ON", caption: {
            Text(facts.down.isEmpty ? "all running" : "down: " + facts.down.joined(separator: ", "))
                .font(PT.caption).foregroundStyle(facts.down.isEmpty ? Color.secondary : look.word(.stop).color).lineLimit(1)
        }, trailing: {
            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: SwitchboardPaths.gccRoot + "/features/dev-servers.md"))
            } label: {
                HStack(spacing: sc(3)) {
                    Text("Port policy")
                    Image(systemName: "arrow.up.right").font(.sbIcon(9, weight: .semibold))
                }.font(PT.caption).foregroundStyle(.secondary).contentShape(Rectangle())
            }
            .buttonStyle(KitPressStyle())
            .help("features/dev-servers.md: tiers and how ports are claimed")
        })
    }
}

/// The Schedules lead: whether anything's last run failed, how many runs are due today, and which comes next.
struct SchedulesFocal: View {
    let facts: ShapeMac.Next

    var body: some View {
        let now = Date()
        KitFocal(mark: PT.maxHeight < sc(477) ? .lamp(facts.failing > 0 ? .stop : .clear) : .head(facts.failing > 0 ? .stop : .clear), figure: .flap(facts.within24h), word: "DUE IN 24H", caption: {
            Text("\(facts.name) \u{00B7} \(ShapeMac.clock(facts.at, now: now)), in \(countdownText(to: facts.at, now: now))")
                .font(PT.caption).foregroundStyle(.secondary).lineLimit(1)
        })
    }
}

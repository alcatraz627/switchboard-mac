// ShapeMac.swift
// How the Mac's two "what runs" tabs are laid out. Services leads with whether everything that
// should always be running is, and Schedules with what runs next. Both read the rows their
// reader already built, so a tab's shape never reads anything of its own.

import SwiftUI

enum ShapeMac {
    static func runtime(store: PolicyStore) -> TabShape {
        let groups = store.systemGroups.filter { SystemTabView.groupHome[$0.title] == "runtime" }
        return TabShape(
            focal: alwaysOn(groups).map { f in { AnyView(ServicesFocal(facts: f)) } },
            summary: { runtimeSummary(groups) },
            plan: { $0.map(runtimeSection) })
    }

    static func schedules(store: PolicyStore) -> TabShape {
        let groups = store.catalogs["schedules"] ?? []
        let services = store.systemGroups.filter { SystemTabView.groupHome[$0.title] == "runtime" }
        return TabShape(
            focal: nextRuns(groups, now: store.now).map { f in { AnyView(SchedulesFocal(facts: f)) } },
            summary: { scheduleSummary(groups, services: services) },
            plan: { $0.map(scheduleSection) })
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

    static func runtimeSummary(_ groups: [SystemGroup]) -> [KitSummaryBit] {
        var bits: [KitSummaryBit] = []
        if let a = alwaysOn(groups) {
            bits.append(KitSummaryBit("\(a.running) always on"))
            if !a.down.isEmpty { bits.append(KitSummaryBit("\(a.down.count) down", lamp: .stop)) }
        }
        let inProjects = groups.first { $0.title == "Projects" }?.rows.flatMap { $0.children }.filter(\.isOn).count ?? 0
        let dev = inProjects + (groups.first { $0.title == "Dev servers" }?.rows.filter { $0.phone["running"] as? Bool == true }.count ?? 0)
        if dev > 0 { bits.append(KitSummaryBit("\(dev) dev server\(dev == 1 ? "" : "s") up")) }
        if let o = groups.first(where: { $0.title == "One-offs" })?.rows.first, case .count(let n, _) = o.state, n > 0 {
            bits.append(KitSummaryBit("\(n) one-off\(n == 1 ? "" : "s")"))
        }
        for g in groups where g.title.hasPrefix("On ") {
            bits.append(KitSummaryBit("\(g.title.dropFirst(3)) online", lamp: .clear))
        }
        return bits
    }

    static func runtimeSection(_ g: SystemGroup) -> ShapedSection {
        var s = ShapedSection(g)
        s.icon = Icons.section[g.title] ?? (g.title.hasPrefix("On ") ? "network" : nil)
        let down = g.rows.filter { $0.phone["down"] as? Bool == true }.count
        let up = g.rows.filter { $0.phone["running"] as? Bool == true }.count
        switch g.title {
        case "Background": s.words = down > 0 ? "\(down) down" : "all up"
        case "Databases", "Dev servers", "Projects": s.words = "\(up) up"
        case "One-offs": s.words = g.rows.first?.note
        case "Models":
            s.words = g.rows.first.map { "Ollama " + $0.note }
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
        switch g.title {
        case "At login": s.words = g.rows.prefix(3).map(\.label).joined(separator: ", ")
        case "Session duties":
            let live = g.rows.filter { !$0.label.hasSuffix(" ended") }.count
            s.words = live == 0 ? "none live" : "\(live) live"
        default: break
        }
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
        KitFocal(mark: .head(facts.failing > 0 ? .stop : .clear), figure: .flap(facts.within24h), word: "DUE IN 24H", caption: {
            Text("\(facts.name) \u{00B7} \(ShapeMac.clock(facts.at, now: now)), in \(countdownText(to: facts.at, now: now))")
                .font(PT.caption).foregroundStyle(.secondary).lineLimit(1)
        })
    }
}

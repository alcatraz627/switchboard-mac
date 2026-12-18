import SwiftUI

// Legacy import and regression fixtures. All displayed bands come from the hook evaluator.
/// A stretch of the day with a number of its own. It may run past midnight; equal ends are the whole day.
/// The number can hold still, rise through the stretch, or keep a distance above an even week.
struct PaceSpan: Hashable {
    enum Shape: Hashable { case flat, rises, week }

    var from: Int, to: Int, aim: Int
    var end: Int?, week: Int?, ease: Int?
    /// Every night when nil, "wd" for nights that begin Monday to Friday, or the one day it begins on.
    var when: String?

    var shape: Shape { week != nil ? .week : end != nil ? .rises : .flat }
    /// A block for one night lies over weeknights, and weeknights over every night.
    var rank: Int { when == nil ? 2 : when == "wd" ? 1 : 0 }
    var once: Bool { rank == 0 }

    func covers(_ hour: Int) -> Bool { from == to ? true : from < to ? (from <= hour && hour < to) : (hour >= from || hour < to) }
    var hours: Int { from == to ? 24 : (to - from + 24) % 24 }
    var title: String { from == to ? "All day" : "\(Self.clock(from)) to \(Self.clock(to))" }
    var figure: String {
        switch shape {
        case .flat: return "\(aim)%"
        case .rises: return "\(aim) to \(end!)%"
        case .week: return "Week +\(week!)%"
        }
    }
    static func clock(_ h: Int) -> String { String(format: "%02d:00", ((h % 24) + 24) % 24) }

    private static let days: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func day(_ d: Date) -> String { days.string(from: d) }

    private func falls(on day: Date) -> Bool {
        when == nil || (when == "wd" ? (2...6).contains(Calendar.current.component(.weekday, from: day)) : when == Self.day(day))
    }
    private func stretch(on day: Date) -> DateInterval? {
        guard falls(on: day), let s = Calendar.current.date(bySettingHour: from, minute: 0, second: 0, of: day) else { return nil }
        return DateInterval(start: s, duration: Double(hours) * 3600)
    }
    /// The stretch a moment falls in, or nil when the block does not cover it.
    func around(_ at: Date) -> DateInterval? {
        let cal = Calendar.current, h = cal.component(.hour, from: at)
        guard covers(h), let day = cal.date(byAdding: .day, value: from > h ? -1 : 0, to: cal.startOfDay(for: at)) else { return nil }
        return stretch(on: day)
    }
    /// The stretch running now, or the next one; nil once a one-night block is over.
    func next(_ now: Date) -> DateInterval? {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        if once, let d = when.flatMap(Self.days.date(from:)) { return stretch(on: d).flatMap { $0.end > now ? $0 : nil } }
        return (-1...7).lazy.compactMap { cal.date(byAdding: .day, value: $0, to: today) }.compactMap { stretch(on: $0) }.first { $0.end > now }
    }

    /// Policy keeps the blocks as one line, "22-8:56,9-14:50>70/4@wd", or the word none; weekpace.py holds the
    /// grammar. Their order is kept, so a block stays the same one while its hours change under a drag.
    static func parse(_ s: String) -> [PaceSpan] {
        let form = #/(\d{1,2})-(\d{1,2}):(?:(\d{1,3})(?:>(\d{1,3}))?|w(\d{1,2}))(?:\/(\d{1,2}))?(?:@(wd|\d{4}-\d\d-\d\d))?/#
        return s.split(separator: ",").compactMap { part in
            guard let m = part.trimmingCharacters(in: .whitespaces).wholeMatch(of: form)?.output, let from = Int(m.1), let to = Int(m.2), from < 24, to < 24 else { return nil }
            let aim = m.3.flatMap { Int($0) }, end = m.4.flatMap { Int($0) }, week = m.5.flatMap { Int($0) }
            guard week != nil || (1...100).contains(aim ?? 0), (end ?? 0) <= 100 else { return nil }
            return PaceSpan(from: from, to: to, aim: aim ?? 0, end: end, week: week, ease: m.6.flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }, when: m.7.map(String.init))
        }
    }
    var text: String {
        "\(from)-\(to):" + (week.map { "w\($0)" } ?? "\(aim)" + (end.map { ">\($0)" } ?? "")) + (ease.map { "/\($0)" } ?? "") + (when.map { "@\($0)" } ?? "")
    }
    static func format(_ spans: [PaceSpan]) -> String { spans.isEmpty ? "none" : spans.map(\.text).joined(separator: ",") }

    /// Whether two blocks that repeat alike want the same hour. A one-night block may lie over a nightly one.
    private func clashes(_ o: PaceSpan) -> Bool {
        guard rank == o.rank else { return false }
        guard once else { return (0..<24).contains { covers($0) && o.covers($0) } }
        guard let a = when.flatMap(Self.days.date(from:)).flatMap(stretch), let b = o.when.flatMap(Self.days.date(from:)).flatMap(o.stretch) else { return false }
        return a.start < b.end && b.start < a.end
    }
    static func fit(_ spans: [PaceSpan]) -> Bool {
        !spans.indices.contains { i in spans[(i + 1)...].contains { $0.clashes(spans[i]) } }
    }

    /// A block for the longest free stretch, at most five hours long; nil when the day is full.
    static func free(in spans: [PaceSpan], aim: Int) -> PaceSpan? {
        let open = (0..<24).map { h in !spans.contains { $0.covers(h) } }
        var best: (from: Int, length: Int) = (9, 0)
        for start in 0..<24 where open[start] && !open[(start + 23) % 24] {
            let n = (0..<24).prefix { open[(start + $0) % 24] }.count
            if n > best.length { best = (start, n) }
        }
        if spans.isEmpty { best = (22, 24) }
        guard best.length > 0 else { return nil }
        return PaceSpan(from: best.from, to: (best.from + min(best.length, spans.isEmpty ? 10 : 5)) % 24, aim: aim)
    }
    /// What Add gives: the longest free stretch every night, or on a full day three hours once, laid over the rest.
    static func fresh(in spans: [PaceSpan], aim: Int, now: Date) -> PaceSpan? {
        if let b = free(in: spans, aim: aim) { return b }
        return (1...24).lazy.map { once(from: now.addingTimeInterval(Double($0) * 3600), hours: 3, aim: aim) }.first { fit(spans + [$0]) }
    }
    static func once(from: Date, hours: Int, aim: Int) -> PaceSpan {
        let h = Calendar.current.component(.hour, from: from)
        return PaceSpan(from: h, to: (h + hours) % 24, aim: aim, when: day(from))
    }
}

/// The settings that shape the band.
struct PaceSettings: Hashable {
    var mode: String, aim: Double, ramp: Double, daily: Double, blocks: [PaceSpan]

    struct Band: Equatable { let start, aim, limit: Double; let active: Bool }

    /// The block that speaks for a moment: the one for fewest nights.
    func owner(_ at: Date) -> Int? {
        blocks.indices.filter { blocks[$0].around(at) != nil }.min { blocks[$0].rank < blocks[$1].rank }
    }

    /// Where an even week would stand.
    static func even(_ at: Date, reset: Date) -> Double { 100 * (1 - reset.timeIntervalSince(at) / (7 * 86400)) }

    /// The marks at one moment: where slowing starts, the number to be done by, and the hard line. A block stands on
    /// its own; the daily rise holds down only the hours between blocks.
    func band(at: Date, reset: Date) -> Band {
        let i = owner(at)
        return band(at: at, reset: reset, block: i, stretch: i.flatMap { blocks[$0].around(at) })
    }
    /// The same for a moment read as part of one stretch, so the last minute of a block still belongs to it.
    func band(at: Date, reset: Date, block: Int?, stretch: DateInterval?) -> Band {
        func tenth(_ d: Double) -> Double { (d * 10).rounded(.toNearestOrEven) / 10 }
        var a = aim, r = max(ramp, 1)
        if let block, let stretch {
            let b = blocks[block]
            r = Double(b.ease ?? Int(r))
            switch b.shape {
            case .flat: a = Double(b.aim)
            case .rises: a = Double(b.aim) + Double(b.end! - b.aim) * min(1, max(0, at.timeIntervalSince(stretch.start) / stretch.duration))
            case .week: a = min(100, Self.even(at, reset: reset) + Double(b.week!))
            }
        } else if daily > 0 {
            a = min(a, daily * Double(min(7, max(1, Int(floor(7 - reset.timeIntervalSince(at) / 86400)) + 1))))
        }
        a = tenth(a)
        return Band(start: tenth(max(a - r, 0)), aim: a, limit: tenth(a + max(2, r / 3)), active: mode == "always" || (mode == "overnight" && block != nil))
    }

    /// The settings as policy holds them, with what is being tried laid over when asked. A pace set before blocks
    /// existed has two hours and up to two numbers; those read as the blocks they amount to.
    static func read(_ items: [PolicyItem], trying: [String: PolicyValue] = [:]) -> PaceSettings {
        func value(_ k: String) -> PolicyValue? { trying["ops.weekpace" + k] ?? items.first { $0.key == "ops.weekpace" + k }?.value }
        func number(_ k: String, _ fallback: Double) -> Double { if case .number(let d)? = value(k) { return d }; return fallback }
        func text(_ k: String) -> String { if case .text(let s)? = value(k) { return s }; return "" }
        var blocks = PaceSpan.parse(text("_blocks"))
        let aim = number("_aim_pct", 70)
        if blocks.isEmpty, trying["ops.weekpace_blocks"] == nil {
            let from = Int(number("_from_hour", 22)), to = Int(number("_to_hour", 8)), day = Int(number("_day_aim_pct", 0))
            blocks = [PaceSpan(from: from, to: to, aim: Int(aim))]
            if day > 0, from != to { blocks.append(PaceSpan(from: to, to: from, aim: day)) }
        }
        return PaceSettings(mode: text("").isEmpty ? "off" : text(""), aim: aim, ramp: number("_ramp_pct", 5), daily: number("_daily_pct", 0), blocks: blocks)
    }
}

func probePace() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool) { lines.append("\(ok ? "ok  " : "FAIL") \(name)") }
    let two = PaceSpan.parse("22-8:56,9-14:64")
    check("blocks read back as they were stored", PaceSpan.format(two) == "22-8:56,9-14:64" && PaceSpan.parse("none").isEmpty && PaceSpan.format([]) == "none")
    let rich = "22-8:50>70/4@wd,9-14:w10,18-22:60@2026-12-16"
    check("a block keeps its shape, easing and nights", PaceSpan.format(PaceSpan.parse(rich)) == rich)
    check("a part that does not read is left out", PaceSpan.format(PaceSpan.parse("22-8:50>200,9-12:40,x")) == "9-12:40")
    // Wednesday 16 December 2026; the week ends on the Monday after at midnight
    func at(_ day: Int, _ hour: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
    let ends = at(21, 0)
    func s(_ blocks: String, mode: String = "overnight", daily: Double = 0) -> PaceSettings { PaceSettings(mode: mode, aim: 90, ramp: 5, daily: daily, blocks: PaceSpan.parse(blocks)) }
    func aim(_ p: PaceSettings, _ day: Int, _ hour: Int) -> Double? { let b = p.band(at: at(day, hour), reset: ends); return b.active ? b.aim : nil }
    let plain = s("22-8:56,9-14:64", daily: 10)
    check("a block runs past midnight, stops on its hour, and the daily rise leaves it alone",
          [23, 3, 10, 8, 14].map { aim(plain, 16, $0) } == [56, 56, 64, nil, nil])
    check("the daily rise holds the hours between blocks", aim(s("22-8:56", mode: "always", daily: 10), 16, 12) == 30)
    check("a rise climbs through the night", [aim(s("22-8:50>70"), 16, 22), aim(s("22-8:50>70"), 17, 3)] == [50, 60])
    check("a block can follow the week", aim(s("9-14:w10"), 17, 12) == 60)
    check("weeknights go by the evening they begin", aim(s("22-8:56@wd"), 19, 3) == 56 && aim(s("22-8:56@wd"), 20, 3) == nil)
    let over = s("22-8:56,22-2:40@2026-12-16")
    check("a block for one night lies over the nightly one", [aim(over, 16, 23), aim(over, 17, 3), aim(over, 17, 23)] == [40, 56, 56] && PaceSpan.fit(over.blocks))
    check("a block for one night is over after it", over.blocks[1].next(at(17, 1)) != nil && over.blocks[1].next(at(17, 2)) == nil)
    check("a block's own easing moves its line", s("9-14:60/12").band(at: at(16, 10), reset: ends) == PaceSettings.Band(start: 48, aim: 60, limit: 64, active: true))
    check("two blocks never share an hour", PaceSpan.fit(two) && !PaceSpan.fit(two + [PaceSpan(from: 7, to: 10, aim: 5)]))
    check("the hard line is the one agents are told", PaceSettings(mode: "always", aim: 70, ramp: 7, daily: 0, blocks: []).band(at: at(16, 0), reset: ends).limit == 72.3)
    var plan = PacePlan(), named = PaceRule(name: "14:00 to 23:00")
    named.when.hours = ["14:00", "23:00"]
    plan.rules = [named]
    func renamed(_ change: (inout PaceRule) -> Void) -> String? { var next = plan; change(&next.rules![0]); return plan.edited(next).rules?[0].name }
    check("a rule called by its hours follows them, and a name the owner gave stays",
          [renamed { $0.when.hours = ["15:00", "23:00"] }, renamed { $0.ownName = "Deep work"; $0.when.hours = ["15:00", "23:00"] }, renamed { $0.ownName = "" }]
              == ["15:00 to 23:00", "Deep work", "14:00 to 23:00"] && named.ownName.isEmpty)
    let full = [PaceSpan(from: 0, to: 0, aim: 50)], laid = PaceSpan.fresh(in: full, aim: 50, now: at(16, 12))
    check("on a full day a new block is for once, over the rest", laid == PaceSpan(from: 13, to: 16, aim: 50, when: "2026-12-16"))
    let new = PaceSpan.free(in: two, aim: 50)
    check("a new block goes into the longest free stretch", new == PaceSpan(from: 14, to: 19, aim: 50) && PaceSpan.fit(two + [new!]))
    let point = { (t: Double) in PaceSample(at: t, aim: 50, start: 45, limit: 60, pct: nil, saved: nil, projected: false) }
    let week = PaceOutput(points: stride(from: 0.0, through: 700, by: 10).map(point), current: PaceReading(at: 150, start: 45, aim: 50, active: true, name: "", zone: "ok", mode: "always", trace: [], warnings: []),
                          reset: 700, now: 150, lo: 0, hi: 700, assumed: false, errors: [])
    let cut = PaceStore.cut(week, 100, 200)
    check("a day is cut from the week already drawn, and one outside it is not", cut?.points.count == 11 && cut?.lo == 100 && cut?.hi == 200 && PaceStore.cut(week, 650, 750) == nil)
    let store = PaceStore()
    store.replay = PaceStream(reset: 700, rows: [[0, 1]])
    check("replaying a week leaves the main chart's own question alone", store.request().rows == nil && store.request().replay == nil && store.request().reset == nil)
    store.keep(week)
    let kept = store.known != nil
    store.bank.schedules["new"]?.name = "Other"
    check("the week already drawn is used until the schedule changes", kept && store.known == nil)
    check("a full day takes no more", PaceSpan.free(in: [PaceSpan(from: 0, to: 0, aim: 50)], aim: 50) == nil)
    return lines
}

import SwiftUI

// ── Pace: the week's pressure, hour by hour ─────────────────────────────────
// The owner draws blocks on the day: in these hours, agents should be done by this
// much of the week. The picture shows the next day of hours with what the meter read
// and where the burn rate is taking it, so a block can be judged before it is applied.
//
// The meter's history and the day of the weekly window come from
// ~/.claude/scripts/usage/weekpace.py. The band itself is a few lines of arithmetic,
// repeated here so the picture moves the instant a handle does; weekpace.py `band()`
// is the copy the agents' hooks run, and the two must stay the same.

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

/// One hour of the meter: what it read, or where the burn rate puts it.
struct PaceHour: Decodable, Equatable {
    let offset: Int
    let at: Double
    let clock: String
    let hod: Int
    let day: Int
    let pct: Double?
    let projected: Bool
}

struct PaceMeter: Decodable, Equatable {
    let meter: Int?
    let burn: Double?
    let reset: Double?
    let hours: [PaceHour]

    /// When the weekly window ends.
    var ends: Date { Date(timeIntervalSince1970: reset ?? Date().timeIntervalSince1970 + 7 * 86400) }

    fileprivate static func run() -> PaceMeter? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        // every setting is handed over so the script reads no policy; only the meter rows are used
        p.arguments = [NSHomeDirectory() + "/.claude/scripts/usage/weekpace.py", "preview", "--json", "--hours", "\(PaceChart.ahead)",
                       "--set", "mode=always,aim=50,ramp=5,daily=0,from=0,to=0"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return try? JSONDecoder().decode(PaceMeter.self, from: data)
    }
}

/// Holds the meter's readings and refreshes them off the main thread once a minute.
final class PaceStore: ObservableObject {
    static let shared = PaceStore()
    @Published private(set) var value: PaceMeter?
    private(set) var at = Date.distantPast
    private var busy = false

    func refresh(now: Date) {
        if busy || now.timeIntervalSince(at) < 60 { return }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            let v = PaceMeter.run()
            DispatchQueue.main.async { self.value = v ?? self.value; self.at = now; self.busy = false }
        }
    }

    /// A snapshot draws once and gets no later turn, so it reads the meter where it stands.
    var current: PaceMeter? {
        if CommandLine.arguments.contains("--snapshot"), value == nil { value = PaceMeter.run(); at = Date() }
        return value
    }
}

private extension Tone {
    func plain(_ scheme: ColorScheme) -> Color { Color(nsColor: scheme == .dark ? dark : light) }
}

// ── The picture ─────────────────────────────────────────────────────────────

/// A day and a half of hours, so a night is one piece. The blocks stand on it as platforms; a handle at each end
/// moves their hours, the number moves up and down, and the meter runs over them, solid where it was read.
struct PaceChart: View {
    static let back = 6, ahead = 30

    enum Grip: Hashable { case number, end, ease }

    let meter: PaceMeter
    let at: Date
    let settings: PaceSettings
    /// The saved settings, drawn faint while others are being tried.
    let saved: PaceSettings?
    @Binding var picked: Int
    @Binding var selected: Int?
    /// Moves one end of a block to a moment.
    let move: (_ block: Int, _ start: Bool, _ to: Date) -> Void
    /// Moves a block's number, the number it rises to, or where its slowing starts.
    let lift: (_ block: Int, _ grip: Grip, _ to: Int) -> Void
    /// A stretch drawn across free hours.
    let add: (_ from: Date, _ hours: Int) -> Void
    /// The top of the scale stays put while a number is being dragged, or it would run from the pointer.
    @State private var heldTop: Double?
    @State private var drawn: (from: Int, to: Int)?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.colorScheme) private var scheme

    private var columns: Int { Self.back + Self.ahead }
    private var minute: Double { Double(Calendar.current.component(.minute, from: at)) / 60 }
    private var base: Date { Calendar.current.dateInterval(of: .hour, for: at)?.start ?? at }
    /// The moment a column begins.
    private func time(_ column: Int) -> Date { base.addingTimeInterval(Double(column - Self.back) * 3600) }
    private func column(_ d: Date) -> Int { Int((d.timeIntervalSince(base) / 3600).rounded()) + Self.back }
    private func hour(_ column: Int) -> Int { Calendar.current.component(.hour, from: time(column)) }

    /// One hour of the picture: whose it is, and the marks where it begins and ends.
    private struct Slot { let block: Int?, stretch: DateInterval?, left: PaceSettings.Band, right: PaceSettings.Band }
    private func slots(_ s: PaceSettings) -> [Slot] {
        (0..<columns).map { c in
            let i = s.owner(time(c)), w = i.flatMap { s.blocks[$0].around(time(c)) }
            return Slot(block: i, stretch: w, left: s.band(at: time(c), reset: meter.ends, block: i, stretch: w),
                        right: s.band(at: time(c + 1), reset: meter.ends, block: i, stretch: w))
        }
    }

    /// Hours in a row that belong together. `main` is the stretch that can be held: the one running, or the next.
    private struct Run { let block: Int?, from: Int, to: Int, main: Bool; var key: String { "\(block ?? -1)-\(main)-\(main ? 0 : from)" } }
    private func runs(_ slots: [Slot]) -> [Run] {
        var out: [Run] = [], a = 0
        while a < slots.count {
            let s = slots[a]
            var b = a + 1
            while b < slots.count, slots[b].block == s.block, slots[b].stretch == s.stretch, s.block != nil || slots[b].left == s.left { b += 1 }
            if s.left.active { out.append(Run(block: s.block, from: a, to: b, main: s.block.map { settings.blocks[$0].next(at) == s.stretch } ?? false)) }
            a = b
        }
        // a stretch split by another block over it is held by its longest part
        return out.enumerated().map { i, r in
            let best = !r.main || !out.enumerated().contains { $0.offset != i && $0.element.main && $0.element.block == r.block
                && ($0.element.to - $0.element.from, -$0.offset) > (r.to - r.from, -i) }
            return Run(block: r.block, from: r.from, to: r.to, main: r.main && best)
        }
    }

    /// The top of the scale: a little above the highest thing drawn, on a round number.
    private func top(_ slots: [Slot]) -> Double {
        if let heldTop { return heldTop }
        let high = max(slots.filter(\.left.active).map { max($0.left.limit, $0.right.limit) }.max() ?? 20, meter.hours.compactMap(\.pct).max() ?? 0)
        return min(105, max(20, (high * 1.12 / 10).rounded(.up) * 10))
    }

    private let height: CGFloat = 148

    var body: some View {
        let slots = slots(settings), was = saved.map { self.slots($0) }, top = top(slots), runs = settings.mode == "off" ? [] : runs(slots)
        return GeometryReader { g in
            let col = g.size.width / CGFloat(columns)
            ZStack(alignment: .topLeading) {
                Morph([top] + slots.flatMap { [$0.left.start, $0.left.aim, $0.left.limit, $0.right.start, $0.right.aim, $0.right.limit, $0.left.active ? 1 : 0] }) { ctx, size, now in
                    draw(&ctx, size, now, slots, was)
                }
                .contentShape(Rectangle())
                .onContinuousHover { if case .active(let p) = $0 { pick(p.x / col) } }
                .onTapGesture { p in
                    pick(p.x / col)
                    withAnimation(Motion.fast) { selected = slots[picked].block }
                }
                .gesture(DragGesture(minimumDistance: 6).onChanged { d in
                    let a = min(columns - 1, max(0, Int(d.startLocation.x / col))), b = min(columns - 1, max(0, Int(d.location.x / col)))
                    guard settings.mode != "off", slots[a].block == nil else { return }
                    // it runs on until the next block
                    var end = a
                    while end != b, slots[end + (b > a ? 1 : -1)].block == nil, abs(end - a) < 22 { end += b > a ? 1 : -1 }
                    drawn = (min(a, end), max(a, end) + 1)
                }.onEnded { _ in
                    if let d = drawn { add(time(d.from), d.to - d.from) }
                    drawn = nil
                })
                if let d = drawn {
                    RoundedRectangle(cornerRadius: 3).fill(look.line(lineSpace).color.opacity(0.3))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(look.line(lineSpace).color, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .frame(width: CGFloat(d.to - d.from) * col, height: sc(height)).offset(x: CGFloat(d.from) * col).allowsHitTesting(false)
                }
                ForEach(runs.filter(\.main), id: \.key) { r in ends(r, slots, col) }
                ForEach(runs.filter { $0.to - $0.from > 1 || $0.main }, id: \.key) { r in numbers(r, slots, top, col) }
            }
            .coordinateSpace(name: "pace")
        }
        .frame(height: sc(height))
        .overlay(alignment: .topLeading) { scale(top) }
        .overlay(alignment: .bottom) { clock(runs, slots).offset(y: sc(16)) }
        .padding(.bottom, sc(18))
        .padding(.horizontal, sc(12)).padding(.top, sc(8))
        .animation(Motion.fast, value: settings)
    }

    private func pick(_ c: CGFloat) {
        let at = min(columns - 1, max(0, Int(c)))
        if picked != at { picked = at }
    }
    private func y(_ v: Double, _ top: Double) -> CGFloat { sc(height) * (1 - CGFloat(min(max(v, 0), top) / top)) }

    private static func rules(_ top: Double) -> [Double] { stride(from: 20.0, to: top - 6, by: 20).map { $0 } }
    private func scale(_ top: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.rules(top), id: \.self) { v in
                Text("\(Int(v))").font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color).offset(x: 3, y: y(v, top) - sc(11))
            }
        }
        .allowsHitTesting(false)
    }

    /// Every sixth hour of the clock under its own column; the block in hand shows its own two hours instead.
    private func clock(_ runs: [Run], _ slots: [Slot]) -> some View {
        let held = runs.first { $0.main && $0.block == selected }.flatMap { r in slots[r.from].stretch }
        let own = held.map { [column($0.start), column($0.end)] }?.filter { (0...columns).contains($0) } ?? []
        return GeometryReader { g in
            let col = g.size.width / CGFloat(columns)
            ForEach((0..<columns).filter { c in hour(c) % 6 == 0 && !own.contains { abs($0 - c) < 4 } }, id: \.self) { c in
                Text(hour(c) == 0 ? time(c).formatted(.dateTime.weekday(.abbreviated)) : String(format: "%02d", hour(c))).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
                    .position(x: CGFloat(c) * col, y: sc(7))
            }
            ForEach(own, id: \.self) { c in
                flap(PaceSpan.clock(hour(c)), on: false).position(x: min(g.size.width - sc(18), max(sc(18), CGFloat(c) * col)), y: sc(8))
            }
        }
        .frame(height: sc(14)).allowsHitTesting(false)
    }

    // ── What can be held: the two ends, the number on top, and where slowing starts ──

    private func flap(_ words: String, on: Bool) -> some View {
        Text(words).font(PT.figure(12)).foregroundStyle(look.inkFlapText.color)
            .padding(.horizontal, sc(5)).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(look.inkFlap.color))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? look.line(lineSpace).color : Color.white.opacity(0.18)))
            .fixedSize()
    }

    @ViewBuilder private func ends(_ r: Run, _ slots: [Slot], _ col: CGFloat) -> some View {
        if let i = r.block, let w = slots[r.from].stretch, settings.blocks[i].from != settings.blocks[i].to {
            let a = column(w.start), b = column(w.end)
            ForEach([true, false], id: \.self) { start in
                let c = start ? a : b
                if (0...columns).contains(c) {
                    handle(i, start).position(x: CGFloat(c) * col + sc(start ? 5 : -5), y: sc(height) - sc(22))
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("pace")).onChanged { d in
                            // an end stops an hour short of the other, and a running block keeps running
                            let at = Int((d.location.x / col).rounded())
                            let to = start ? min(b - 1, max(b - 23, 0, at)) : max(a + 1, Self.back + 1, min(a + 23, columns, at))
                            if selected != i { selected = i }
                            if to != c { move(i, start, time(to)) }
                        })
                }
            }
        }
    }

    private func handle(_ i: Int, _ start: Bool) -> some View {
        Capsule().fill(i == selected ? look.line(lineSpace).color : look.inkFlapText.color)
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.45), lineWidth: 1))
            .frame(width: sc(7), height: sc(24))
            .padding(.horizontal, sc(5)).padding(.vertical, sc(6)).contentShape(Rectangle())
            .help("Drag to change when it \(start ? "starts" : "ends")")
            .accessibilityLabel("\(start ? "Start" : "End") of \(settings.blocks[i].title)")
    }

    @ViewBuilder private func numbers(_ r: Run, _ slots: [Slot], _ top: Double, _ col: CGFloat) -> some View {
        let on = r.block != nil && r.block == selected, b = r.block.map { settings.blocks[$0] }
        let a = slots[r.from].left, z = slots[r.to - 1].right, middle = (a.aim + z.aim) / 2
        let x = { (f: Double) in CGFloat(Double(r.from) + Double(r.to - r.from) * f) * col }
        let spot = { (v: Double) in max(sc(9), y(v, top) - sc(11)) }
        if let b, let i = r.block, r.main, b.shape == .rises, r.to - r.from > 5 {
            flap("\(b.aim)%", on: on).modifier(Held(top: top, height: sc(height), held: $heldTop) { selected = i; lift(i, .number, Int($0.rounded())) })
                .position(x: x(0) + sc(17), y: spot(a.aim))
            flap("\(b.end!)%", on: on).modifier(Held(top: top, height: sc(height), held: $heldTop) { selected = i; lift(i, .end, Int($0.rounded())) })
                .position(x: x(1) - sc(17), y: spot(z.aim))
        } else if let b, let i = r.block, r.main {
            flap(b.shape == .rises ? b.figure : "\(Int(middle.rounded()))%", on: on)
                .modifier(Held(top: top, height: sc(height), held: $heldTop) { v in
                    selected = i
                    lift(i, .number, Int((b.shape == .flat ? v : b.shape == .week ? Double(b.week!) + v - middle : Double(b.aim) + v - middle).rounded()))
                })
                .position(x: x(0.5), y: spot(middle))
        } else {
            flap("\(Int(middle.rounded()))%", on: on).opacity(r.block == nil ? 1 : 0.75).position(x: x(0.5), y: spot(middle)).allowsHitTesting(false)
        }
        if on, r.main, let i = r.block {
            let s = a.start + (z.start - a.start) * 0.8, m = a.aim + (z.aim - a.aim) * 0.8
            KitLamp(aspect: .caution).padding(sc(6)).contentShape(Rectangle())
                .help("Drag to change where slowing starts")
                .modifier(Held(top: top, height: sc(height), lift: 0, held: $heldTop) { lift(i, .ease, Int((m - $0).rounded())) })
                .position(x: x(0.8), y: y(s, top))
        }
    }

    /// Something on the picture that moves up and down the scale.
    private struct Held: ViewModifier {
        let top: Double, height: CGFloat
        /// How far above its number the thing is drawn.
        var lift: CGFloat = sc(11)
        @Binding var held: Double?
        let to: (Double) -> Void
        func body(content: Content) -> some View {
            content.highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("pace")).onChanged { d in
                if held == nil { held = top }
                to(top * Double(1 - (d.location.y + lift) / height))
            }.onEnded { _ in withAnimation(Motion.fast) { held = nil } })
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ now: [Double], _ slots: [Slot], _ was: [Slot]?) {
        let top = max(now[0], 1)
        let caution = look.tone(.caution).plain(scheme), stop = look.tone(.stop).plain(scheme)
        let ink = look.tone(.clear).plain(scheme), rail = look.trackRail.plain(scheme), line = look.line(lineSpace).plain(scheme)
        let col = size.width / CGFloat(columns)
        func yy(_ v: Double) -> CGFloat { size.height * (1 - CGFloat(min(max(v, 0), top) / top)) }
        let bed = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4)
        ctx.fill(bed, with: .color(look.trackFill.plain(scheme)))
        var inner = ctx
        inner.clip(to: bed)
        for v in Self.rules(top) { inner.fill(Path(CGRect(x: 0, y: yy(v), width: size.width, height: 1)), with: .color(rail.opacity(0.25))) }

        var aims = Path(), limits = Path(), idle = Path(), before = Path()
        for c in 0..<columns {
            let left = CGFloat(c) * col, right = left + col, k = 1 + c * 7, on = now[k + 6]
            func strip(_ a: Double, _ b: Double, _ d: Double, _ e: Double) -> Path {
                Path { p in p.addLines([CGPoint(x: left, y: yy(a)), CGPoint(x: right, y: yy(b)), CGPoint(x: right, y: yy(e)), CGPoint(x: left, y: yy(d))]); p.closeSubpath() }
            }
            func edge(_ path: inout Path, _ a: Double, _ b: Double) { path.move(to: CGPoint(x: left, y: yy(a))); path.addLine(to: CGPoint(x: right, y: yy(b))) }
            if on > 0.01 {
                let held = slots[c].block != nil && slots[c].block == selected
                inner.fill(strip(now[k], now[k + 3], 0, 0), with: .color(line.opacity((held ? 0.30 : 0.16) * on)))
                inner.fill(strip(now[k + 1], now[k + 4], now[k], now[k + 3]), with: .color(caution.opacity(0.42 * on)))
                inner.fill(strip(now[k + 2], now[k + 5], now[k + 1], now[k + 4]), with: .color(stop.opacity(0.20 * on)))
                edge(&aims, now[k + 1], now[k + 4]); edge(&limits, now[k + 2], now[k + 5])
            } else {
                idle.move(to: CGPoint(x: left + 2, y: size.height - 3)); idle.addLine(to: CGPoint(x: right - 2, y: size.height - 3))
            }
            if let s = was?[c], s.left.active, s.left != slots[c].left || s.right != slots[c].right { edge(&before, s.left.aim, s.right.aim) }
            // a sleeper an hour
            inner.fill(Path(CGRect(x: left, y: 0, width: 1, height: size.height)), with: .color(look.trackSleeper.plain(scheme)))
            if c > 0, hour(c) == 0 {
                inner.stroke(Path { $0.move(to: CGPoint(x: left, y: 0)); $0.addLine(to: CGPoint(x: left, y: size.height)) }, with: .color(rail), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            }
        }
        ctx.stroke(idle, with: .color(rail.opacity(0.6)), lineWidth: 1)
        ctx.stroke(limits, with: .color(stop), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        ctx.stroke(aims, with: .color(caution), lineWidth: 2)
        ctx.stroke(before, with: .color(look.aspect.changed.plain(scheme)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3.5), with: .color(rail), lineWidth: 1)

        // an even week, the line a block that follows the week keeps its distance from
        if meter.reset != nil {
            let a = PaceSettings.even(time(0), reset: meter.ends), b = PaceSettings.even(time(columns), reset: meter.ends)
            inner.stroke(Path { $0.move(to: CGPoint(x: 0, y: yy(a))); $0.addLine(to: CGPoint(x: size.width, y: yy(b))) },
                         with: .color(look.faint.plain(scheme)), style: StrokeStyle(lineWidth: 1, dash: [1, 4]))
        }

        // the picked hour
        inner.fill(Path(CGRect(x: CGFloat(picked) * col, y: 0, width: col, height: size.height)), with: .color(Color.primary.opacity(0.08)))

        func x(_ offset: Int) -> CGFloat { (CGFloat(Self.back + offset) + CGFloat(minute)) * col }
        var read = Path(), ahead = Path()
        for h in meter.hours {
            guard let p = h.pct else { continue }
            let pt = CGPoint(x: x(h.offset), y: yy(p))
            if h.offset <= 0 { if read.isEmpty { read.move(to: pt) } else { read.addLine(to: pt) } }
            if h.offset >= 0 { if ahead.isEmpty { ahead.move(to: pt) } else { ahead.addLine(to: pt) } }
        }
        inner.stroke(read, with: .color(ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        inner.stroke(ahead, with: .color(ink.opacity(0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))

        // now: a rule, and the train standing on the line
        ctx.fill(Path(CGRect(x: x(0) - 0.5, y: 0, width: 1, height: size.height)), with: .color(Color.primary.opacity(0.7)))
        if let p = meter.hours.first(where: { $0.offset == 0 })?.pct {
            let dot = CGRect(x: x(0) - 4.5, y: yy(p) - 4.5, width: 9, height: 9)
            ctx.fill(Path(ellipseIn: dot), with: .color(ink))
            ctx.stroke(Path(ellipseIn: dot), with: .color(Color.primary), lineWidth: 1.5)
        }
    }
}

// ── The tab ─────────────────────────────────────────────────────────────────

/// Pace: the picture, the hour under the pointer, the blocks as rows, and how the slowing works.
/// Everything here is tried first; the bar at the panel's foot applies it, for good or until a set time.
struct PaceTab: View {
    @ObservedObject var policy: PolicyStore
    let now: Date
    @ObservedObject private var drafts = Drafts.shared
    @ObservedObject private var store = PaceStore.shared
    @State private var picked = PaceChart.back
    @State private var selected: Int? = UsageTabView.startExpanded ? -1 : nil
    @Environment(\.look) private var look

    static let blocksKey = "ops.weekpace_blocks"

    private var saved: PaceSettings { PaceSettings.read(policy.everywhere) }
    private var shown: PaceSettings { PaceSettings.read(policy.everywhere, trying: drafts.values) }
    private var changed: Bool { drafts.changed.contains("pace") }
    private func item(_ k: String) -> PolicyItem? { policy.everywhere.first { $0.key == "ops.weekpace" + k } }

    private func put(_ blocks: [PaceSpan]) {
        let stored = item("_blocks")?.value
        // the same blocks as saved are no change, however they were stored. While the number for the other hours is
        // being tried they are written out, since a pace from before blocks takes its one block from that number.
        let same = Set(blocks) == Set(saved.blocks) && drafts.values["ops.weekpace_aim_pct"] == nil
        drafts.set(Self.blocksKey, same ? stored ?? .text("none") : .text(PaceSpan.format(blocks)), stored: stored)
    }

    /// Changes one block, unless that would put it on top of another or leave it no hours.
    private func edit(_ index: Int, _ change: (inout PaceSpan) -> Void) {
        var all = shown.blocks
        guard all.indices.contains(index) else { return }
        change(&all[index])
        guard PaceSpan.fit(all) || !PaceSpan.fit(shown.blocks), all[index].from != all[index].to || shown.blocks[index].from == shown.blocks[index].to else { return }
        put(all)
    }

    var body: some View {
        let s = shown
        VStack(alignment: .leading, spacing: PT.gap) {
            KitCard(board: true) {
                VStack(spacing: 0) {
                    HStack(spacing: sc(8)) {
                        if let mode = item("") {
                            KitSegment(options: [("off", "Off"), ("overnight", "In blocks"), ("always", "Always")],
                                       selection: Binding(get: { s.mode }, set: { drafts.set(mode.key, .text($0), stored: mode.value) }), natural: true)
                                .help("Always covers the hours between blocks too")
                        }
                        Spacer(minLength: 0)
                        if let burn = store.current?.burn {
                            Text("\(Self.fmt(burn)) an hour").font(PT.caption).monospacedDigit().foregroundStyle(.secondary)
                                .help("Weekly points all agents use, averaged over 2h")
                        }
                    }
                    .padding(.horizontal, sc(12)).padding(.top, sc(9))
                    if let m = store.current, !m.hours.isEmpty {
                        PaceChart(meter: m, at: store.at, settings: s, saved: changed ? saved : nil, picked: $picked, selected: $selected,
                                  move: moveEnd, lift: lift, add: { from, hours in insert(.once(from: from, hours: hours, aim: s.blocks.last.map(Self.number) ?? Int(s.aim))) })
                        KitRule()
                        saying(m, s).font(PT.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, sc(12)).padding(.vertical, sc(7))
                    } else {
                        ReadingStatus(state: .loading).padding(sc(12))
                    }
                }
            }
            if let m = store.current, !m.hours.isEmpty { reading(m, s) }
            if s.mode != "off" { blocks(s) }
            KitFoldSection(title: "Slowing down", icon: "tortoise",
                           words: "over \(Self.fmt(s.ramp)) points" + (s.daily > 0 ? ", \(Self.fmt(s.daily)) a day" : "")) {
                KitCard {
                    VStack(spacing: 0) {
                        if let i = item("_ramp_pct") { DraftRow(item: i, name: "Slow down over", mark: .lamp(.caution)) }
                        if let i = item("_daily_pct") { KitRule(); DraftRow(item: i, name: "Rise per day", mark: .symbol("stairs")) }
                    }
                }
            }
            // A first edit must not push any of the sliders away from the pointer.
            running
        }
        .padding(PT.gap)
        .onAppear { store.refresh(now: Date()) }
        .onChange(of: Int(now.timeIntervalSince1970) / 60) { _, _ in store.refresh(now: Date()) }
    }

    // ── Blocks ──

    private static func number(_ b: PaceSpan) -> Int { b.shape == .week ? 50 : b.end ?? b.aim }

    private func insert(_ b: PaceSpan?) {
        let all = shown.blocks
        guard let b, PaceSpan.fit(all + [b]) else { return }
        withAnimation(Motion.slow) { put(all + [b]); selected = all.count }
    }

    /// One end of a block, carried to a moment. A block for one night takes its date from where it starts.
    private func moveEnd(_ i: Int, _ start: Bool, _ to: Date) {
        let h = Calendar.current.component(.hour, from: to)
        edit(i) { b in
            if start { b.from = h; if b.once { b.when = PaceSpan.day(to) } } else { b.to = h }
        }
    }

    private func lift(_ i: Int, _ grip: PaceChart.Grip, _ to: Int) {
        func pct(_ v: Int) -> Int { min(100, max(2, v)) }
        edit(i) { b in
            switch grip {
            case .ease: b.ease = min(30, max(1, to))
            case .end: b.end = pct(to)
            case .number:
                if b.shape == .week { b.week = min(40, max(0, to)); return }
                // a rise held by its middle moves whole
                if let e = b.end, !wide(b) { b.end = pct(e + to - b.aim) }
                b.aim = pct(to)
            }
        }
    }
    /// Whether the picture has room to hold the two numbers of a rise apart.
    private func wide(_ b: PaceSpan) -> Bool { b.hours > 5 }

    /// Where things stand, in a line: the block running now, or the next one.
    private func saying(_ m: PaceMeter, _ s: PaceSettings) -> Text {
        func strong(_ w: String) -> Text { Text(w).fontWeight(.semibold).foregroundStyle(Color.primary) }
        if s.mode == "off" { return strong("Off") }
        let at = Date(), b = s.band(at: at, reset: m.ends)
        if b.active {
            let until = s.owner(at).flatMap { s.blocks[$0].around(at) }?.end
            return strong("Done by \(Int(b.aim.rounded()))% now") + Text(until.map { ", until \(PaceSpan.clock(Calendar.current.component(.hour, from: $0)))" } ?? "")
        }
        guard let n = s.blocks.compactMap({ $0.next(at)?.start }).filter({ $0 > at }).min() else { return strong("No limit") }
        let day = Calendar.current.isDateInToday(n) ? "" : n.formatted(.dateTime.weekday(.abbreviated)) + " "
        return strong("No limit now") + Text(", next \(day)\(PaceSpan.clock(Calendar.current.component(.hour, from: n))) by \(Int(s.band(at: n, reset: m.ends).aim.rounded()))%")
    }

    private func blocks(_ s: PaceSettings) -> some View {
        KitFoldSection(title: "Blocks", icon: "calendar.day.timeline.left", count: s.blocks.count, trailing: {
            Button { insert(.fresh(in: s.blocks, aim: s.blocks.last.map(Self.number) ?? Int(s.aim), now: Date())) }
                label: { Label("Add", systemImage: "plus").font(PT.caption) }
                .buttonStyle(.borderless)
                .help("Or drag across free hours above")
        }) {
            KitCard {
                VStack(spacing: 0) {
                    ForEach(Array(s.blocks.enumerated()), id: \.offset) { i, b in
                        if i > 0 { KitRule() }
                        blockRow(i, b, s)
                    }
                    if s.mode == "always", (0..<24).contains(where: { h in !s.blocks.contains { $0.covers(h) } }) { KitRule(); otherHours(s) }
                }
                .foldMotion([selected != nil, s.mode == "always"] + s.blocks.indices.map { $0 == selected })
            }
        }
    }

    /// How often a block comes round, in the words of its row.
    static func repeats(_ b: PaceSpan, now: Date) -> String {
        guard b.once else { return b.when == nil ? "Every night" : "Weeknights" }
        guard let n = b.next(now) else { return "Over" }
        let cal = Calendar.current
        return (cal.isDateInToday(n.start) ? "Today" : cal.isDateInTomorrow(n.start) ? "Tomorrow" : cal.isDateInYesterday(n.start) ? "Since yesterday" : n.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) + " only"
    }

    private func blockRow(_ i: Int, _ b: PaceSpan, _ s: PaceSettings) -> some View {
        let open = selected == i || (selected == -1 && i == 0)
        let toggle = { withAnimation(Motion.slow) { selected = open ? nil : i } }
        return VStack(spacing: 0) {
            Button(action: toggle) {
                KitRow(key: "pace-block-\(i)", keys: RowKeyActions(primary: toggle, isOpen: { open }, setOpen: { _ in toggle() }),
                       mark: .symbol(b.once ? "1.circle" : "repeat"), name: b.title,
                       detail: "\(Self.repeats(b, now: now)), eases over \(b.ease ?? Int(s.ramp))%", detailLines: 2,
                       state: KitState(b.figure, figure: true))
                    .changedDot(saved.blocks.contains(b) ? nil : "Not applied yet")
                    .trailing(Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)))
            }
            .buttonStyle(KitPressStyle())
            KitFold(open) {
                KitRule()
                step("From", PaceSpan.clock(b.from), i) { by in edit(i) { $0.from = ($0.from + by + 24) % 24 } }
                KitRule()
                step("Until", PaceSpan.clock(b.to), i) { by in edit(i) { $0.to = ($0.to + by + 24) % 24 } }
                KitRule()
                choice("Number", [(PaceSpan.Shape.flat, "Flat"), (.rises, "Rises"), (.week, "Follows week")], b.shape) { reshape(i, $0, s) }
                KitRule()
                switch b.shape {
                case .flat: dial("pace-aim-\(i)", "Done by", b.aim) { v in edit(i) { $0.aim = v } }
                case .rises:
                    dial("pace-aim-\(i)", "Starts at", b.aim) { v in edit(i) { $0.aim = v } }
                    KitRule()
                    dial("pace-end-\(i)", "Ends at", b.end!) { v in edit(i) { $0.end = v } }
                case .week: dial("pace-week-\(i)", "Above an even week", b.week!, 0...40) { v in edit(i) { $0.week = v } }
                }
                KitRule()
                dial("pace-ease-\(i)", "Eases off over", b.ease ?? Int(s.ramp), 1...30) { v in edit(i) { $0.ease = v } }
                KitRule()
                choice("Repeats", kinds(i, b, s), b.rank) { r in edit(i) { $0.when = Self.when(r, $0, now: now) } }
                    .help("Only the repeats free in these hours")
                KitRule()
                KitRow(name: "", indent: true, control: {
                    Button { remove(i, s) } label: { Label("Remove", systemImage: "trash").font(PT.caption) }
                        .buttonStyle(.borderless)
                        .help(s.blocks.count > 1 ? "Remove this block" : "The last one turns pace off")
                })
            }
        }
    }

    /// Takes a block away. With none left there is nothing to keep to, so pace goes off with the last one.
    private func remove(_ i: Int, _ s: PaceSettings) {
        withAnimation(Motion.slow) {
            selected = nil
            if s.blocks.count > 1 { put(s.blocks.enumerated().filter { $0.offset != i }.map(\.element)) }
            else if let mode = item("") { drafts.set(mode.key, .text("off"), stored: mode.value) }
        }
    }

    /// Another shape for the number, starting from where the block stands.
    private func reshape(_ i: Int, _ to: PaceSpan.Shape, _ s: PaceSettings) {
        guard let ends = store.current?.ends else { return }
        let b = s.blocks[i], from = b.next(now)?.start ?? now
        let even = PaceSettings.even(from, reset: ends), here = b.week.map { min(100, Int(even) + $0) } ?? b.aim
        edit(i) { n in
            n.end = to == .rises ? min(100, here + 10) : nil
            n.week = to == .week ? min(40, max(0, here - Int(even))) : nil
            n.aim = to == .week ? 0 : min(100, max(2, here))
        }
    }

    private static func when(_ rank: Int, _ b: PaceSpan, now: Date) -> String? {
        if rank == 2 { return nil }
        if rank == 1 { return "wd" }
        var every = b; every.when = nil
        return PaceSpan.day(every.next(now)?.start ?? now)
    }
    private func kinds(_ i: Int, _ b: PaceSpan, _ s: PaceSettings) -> [(id: Int, label: String)] {
        [(0, "Once"), (2, "Every night"), (1, "Weeknights")].filter { r, _ in
            if r == b.rank { return true }
            var all = s.blocks
            all[i].when = Self.when(r, b, now: now)
            return PaceSpan.fit(all)
        }
    }

    private func choice<ID: Hashable>(_ name: String, _ options: [(id: ID, label: String)], _ on: ID, _ to: @escaping (ID) -> Void) -> some View {
        KitRow(name: name, indent: true, control: {
            KitSegment(options: options, selection: Binding(get: { on }, set: { v in withAnimation(Motion.slow) { to(v) } }))
        }).controlWidth(sc(248))
    }

    /// A percentage on a slider, by drag, scroll or arrow keys.
    private func dial(_ key: String, _ name: String, _ v: Int, _ range: ClosedRange<Int> = 2...100, _ to: @escaping (Int) -> Void) -> some View {
        func put(_ n: Int) { to(min(range.upperBound, max(range.lowerBound, n))) }
        return KitRow(key: key, keys: RowKeyActions(step: { put(v + $0) }), name: name, state: KitState("\(v)%"), indent: true, control: {
            Slider(value: Binding(get: { Double(v) }, set: { put(Int($0.rounded())) }), in: Double(range.lowerBound)...Double(range.upperBound))
                .sbControlSize(.mini).tint(look.line("claude").color)
                .scrollSteps(key, inContent: true, stepper: .slider()) { put(v - $0 * (range.upperBound > 50 ? 5 : 1)) }
        })
    }

    private func step(_ name: String, _ value: String, _ i: Int, _ move: @escaping (Int) -> Void) -> some View {
        KitRow(key: "pace-\(name)-\(i)", keys: RowKeyActions(step: move), name: name, state: KitState(value), indent: true, control: {
            Stepper(name, onIncrement: { move(1) }, onDecrement: { move(-1) }).labelsHidden().sbControlSize(.small)
                .scrollSteps("pace-\(name)-\(i)", inContent: true, stepper: .slider()) { move(-$0) }
        })
    }

    /// The number Always uses in the hours no block covers.
    private func otherHours(_ s: PaceSettings) -> some View {
        func to(_ v: Double) {
            guard let i = item("_aim_pct") else { return }
            let blocks = s.blocks
            drafts.set(i.key, .number(min(100, max(2, v.rounded()))), stored: i.value)
            put(blocks)
        }
        return KitRow(key: "pace-other", keys: RowKeyActions(step: { to(s.aim + Double($0)) }), mark: .symbol("ellipsis.circle"), name: "Other hours",
                      state: KitState("\(Self.fmt(s.aim))%"), control: {
                          Slider(value: Binding(get: { s.aim }, set: to), in: 2...100)
                              .sbControlSize(.mini).tint(look.line("claude").color)
                              .scrollSteps("pace-other", inContent: true, stepper: .slider()) { to(s.aim - Double($0) * 5) }
                      })
            .changedDot(drafts.values["ops.weekpace_aim_pct"] == nil ? nil : "Not applied yet")
    }

    // ── For good, or until a set time ──

    private var held: [PolicyItem] {
        policy.everywhere.filter { Drafts.isPace($0.key) && ($0.snooze.map { !$0.expired } ?? false) }
    }

    @ViewBuilder private var running: some View {
        let on = held
        if changed || !on.isEmpty {
            KitCard {
                KitRow(key: "pace-until", keys: RowKeyActions(), mark: .symbol("hourglass"), name: on.isEmpty ? "Use these" : "Override",
                       state: KitState(on.first?.snooze.map { "ends in " + countdownText(to: $0.until, now: now) }
                                       ?? drafts.paceUntil.map { "until " + $0.formatted(date: .omitted, time: .shortened) } ?? "for good",
                                       aspect: .changed),
                       failure: policy.failures[Self.overrideRow].map { f in KitFailure(message: f, dismiss: { policy.failures[Self.overrideRow] = nil }) },
                       control: {
                           if !on.isEmpty {
                               Button("End now") { policy.endTimed(on, failure: Self.overrideRow) }.buttonStyle(.borderless).font(PT.caption)
                           } else {
                               WhenButton(title: "Use these values until", presets: WhenPreset.long,
                                          extra: drafts.paceUntil == nil ? [] : [("For good", { drafts.paceUntil = nil })],
                                          onPick: { d, _ in drafts.paceUntil = d }) {
                                   Text("Until\u{2026}").font(PT.caption)
                               }
                               .help("The saved values return at the set time")
                           }
                       })
            }
            .transition(Motion.arrive)
        }
    }
    static let overrideRow = "usage-pace-override"

    // ── The hour under the pointer ──

    private func reading(_ m: PaceMeter, _ s: PaceSettings) -> some View {
        let offset = picked - PaceChart.back
        let h = m.hours.first { $0.offset == offset } ?? m.hours[0]
        let at = Date(timeIntervalSince1970: h.at), b = s.band(at: at, reset: m.ends), z = Self.zone(h, b, s)
        let meter = h.pct.map { Self.fmt($0) + "%" } ?? "no reading"
        return KitAside(icon: "clock", words: "\(offset == 0 ? "Now" : PaceSpan.clock(h.hod))   \(meter)   \(z.word)", lines: [
            .init(lamp: z.lamp, name: h.projected ? "Headed for \(meter)" : "Read \(meter)", detail: h.projected ? "at today's rate" : nil),
        ] + (b.active ? [
            .init(lamp: .caution, name: "Slows from \(Self.fmt(b.start))%"),
            .init(lamp: .caution, name: "Done by \(Self.fmt(b.aim))%", detail: s.daily > 0 && s.owner(at) == nil ? "day \(h.day) of the week" : nil),
            .init(lamp: .stop, name: "Stops at \(Self.fmt(b.limit))%", detail: "at the next safe point"),
        ] : []), key: "pace-hour")
    }

    static func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }

    /// The hour's state as one word, the way a lamp would say it.
    static func zone(_ h: PaceHour, _ b: PaceSettings.Band, _ s: PaceSettings) -> (word: String, lamp: Aspect) {
        if s.mode == "off" { return ("Off", .idle) }
        if !b.active { return ("No limit", .idle) }
        guard let p = h.pct else { return ("", .idle) }
        if p >= b.limit { return ("Past the line", .stop) }
        if p >= b.aim { return ("Past done-by", .caution) }
        if p >= b.start { return ("Slowing", .caution) }
        return ("Clear", .clear)
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

/// Blocks without a panel: how they are stored, what each hour gets, and where a new one goes.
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
    let full = [PaceSpan(from: 0, to: 0, aim: 50)], laid = PaceSpan.fresh(in: full, aim: 50, now: at(16, 12))
    check("on a full day a new block is for once, over the rest", laid == PaceSpan(from: 13, to: 16, aim: 50, when: "2026-12-16"))
    let new = PaceSpan.free(in: two, aim: 50)
    check("a new block goes into the longest free stretch", new == PaceSpan(from: 14, to: 19, aim: 50) && PaceSpan.fit(two + [new!]))
    check("a full day takes no more", PaceSpan.free(in: [PaceSpan(from: 0, to: 0, aim: 50)], aim: 50) == nil)
    return lines
}

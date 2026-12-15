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
struct PaceSpan: Hashable {
    var from: Int, to: Int, aim: Int

    func covers(_ hour: Int) -> Bool { from == to ? true : from < to ? (from <= hour && hour < to) : (hour >= from || hour < to) }
    var hours: Int { from == to ? 24 : (to - from + 24) % 24 }
    var title: String { from == to ? "All day" : "\(Self.clock(from)) to \(Self.clock(to))" }
    static func clock(_ h: Int) -> String { String(format: "%02d:00", ((h % 24) + 24) % 24) }

    /// Policy keeps the blocks as one line, "22-8:56,9-14:64", or the word none. Their order is kept, so a block
    /// stays the same one while its hours change under a drag.
    static func parse(_ s: String) -> [PaceSpan] {
        s.split(separator: ",").compactMap { part in
            let n = part.split(whereSeparator: { "-:".contains($0) }).compactMap { Int($0) }
            guard n.count == 3, (0..<24).contains(n[0]), (0..<24).contains(n[1]), (1...100).contains(n[2]) else { return nil }
            return PaceSpan(from: n[0], to: n[1], aim: n[2])
        }
    }
    static func format(_ spans: [PaceSpan]) -> String {
        spans.isEmpty ? "none" : spans.map { "\($0.from)-\($0.to):\($0.aim)" }.joined(separator: ",")
    }
    /// Whether no hour belongs to two blocks.
    static func fit(_ spans: [PaceSpan]) -> Bool { (0..<24).allSatisfy { h in spans.filter { $0.covers(h) }.count < 2 } }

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
}

/// The settings that shape the band.
struct PaceSettings: Hashable {
    var mode: String, aim: Double, ramp: Double, daily: Double, blocks: [PaceSpan]

    struct Band: Equatable { let start, aim, limit: Double; let active: Bool }

    /// The marks for one hour: where slowing starts, the number to be done by, and the hard line.
    func band(day: Int, hourOfDay: Int) -> Band {
        let own = blocks.first { $0.covers(hourOfDay) }
        let top = own.map { Double($0.aim) } ?? aim
        let a = daily > 0 ? min(top, daily * Double(day)) : top
        let r = max(ramp, 1)
        return Band(start: max(a - r, 0), aim: a, limit: ((a + max(2, r / 3)) * 10).rounded(.toNearestOrEven) / 10, active: mode == "always" || (mode == "overnight" && own != nil))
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
    let clock: String
    let hod: Int
    let day: Int
    let pct: Double?
    let projected: Bool
}

struct PaceMeter: Decodable, Equatable {
    let meter: Int?
    let burn: Double?
    let hours: [PaceHour]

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

/// A day of hours, from a few back to most of a day ahead, so every hour of the clock is there once. The blocks
/// stand on it as platforms with a handle at each end; the meter runs over them, solid where it was read.
struct PaceChart: View {
    static let back = 6, ahead = 18

    let meter: PaceMeter
    let at: Date
    let settings: PaceSettings
    /// The saved settings, drawn faint while others are being tried.
    let saved: PaceSettings?
    @Binding var picked: Int
    @Binding var selected: Int?
    /// Moves one end of a block to another hour of the clock.
    let move: (_ block: Int, _ start: Bool, _ hour: Int) -> Void
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.colorScheme) private var scheme

    private var columns: Int { Self.back + Self.ahead }
    private var minute: Double { Double(Calendar.current.component(.minute, from: at)) / 60 }
    private var nowHour: Int { meter.hours.first { $0.offset == 0 }?.hod ?? Calendar.current.component(.hour, from: at) }

    /// The hour of the clock a column stands for.
    private func hour(_ column: Int) -> Int { ((nowHour + column - Self.back) % 24 + 24) % 24 }
    private func day(_ column: Int) -> Int { meter.hours.first { $0.offset == column - Self.back }?.day ?? 1 }
    private func band(_ column: Int, _ s: PaceSettings) -> PaceSettings.Band { s.band(day: day(column), hourOfDay: hour(column)) }

    /// The top of the scale: a little above the highest thing drawn, on a round number.
    private var top: Double {
        let marks = (0..<columns).map { band($0, settings) }.filter(\.active).map(\.limit)
        let high = max(marks.max() ?? 20, meter.hours.compactMap(\.pct).max() ?? 0)
        return min(105, max(20, (high * 1.12 / 10).rounded(.up) * 10))
    }

    private let height: CGFloat = 128

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, col = w / CGFloat(columns)
            ZStack(alignment: .topLeading) {
                Morph(levels) { ctx, size, now in draw(&ctx, size, now) }
                    .contentShape(Rectangle())
                    .onContinuousHover { if case .active(let p) = $0 { pick(p.x / col) } }
                    .onTapGesture { p in
                        pick(p.x / col)
                        withAnimation(Motion.fast) { selected = settings.blocks.firstIndex { $0.covers(hour(picked)) } }
                    }
                ForEach(handles, id: \.key) { h in
                    // set inside its own block, so two blocks that meet keep a handle each
                    handle(h).position(x: CGFloat(h.column) * col + sc(h.start ? 5 : -5), y: sc(height) - sc(22))
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("pace")).onChanged { d in
                            let c = min(columns, max(0, Int((d.location.x / col).rounded())))
                            if hour(c) != (h.start ? h.block.from : h.block.to) { move(h.index, h.start, hour(c)) }
                        })
                }
                ForEach(labels, id: \.key) { l in
                    Text("\(Int(l.aim.rounded()))%").font(PT.figure(12)).foregroundStyle(look.inkFlapText.color)
                        .padding(.horizontal, sc(5)).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(look.inkFlap.color))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(l.on ? look.line(lineSpace).color : Color.white.opacity(0.18)))
                        .position(x: CGFloat(l.middle) * col, y: max(sc(9), y(l.aim, sc(height)) - sc(11)))
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "pace")
        }
        .frame(height: sc(height))
        .overlay(alignment: .topLeading) { scale("\(Int(top))%") }
        .overlay(alignment: .bottom) { clock.offset(y: sc(14)) }
        .padding(.bottom, sc(16))
        .padding(.horizontal, sc(12)).padding(.top, sc(8))
        .animation(Motion.fast, value: settings)
    }

    private func pick(_ c: CGFloat) {
        let at = min(columns - 1, max(0, Int(c)))
        if picked != at { picked = at }
    }
    private func scale(_ s: String) -> some View {
        Text(s).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color).padding(.leading, 3)
    }
    private func y(_ v: Double, _ h: CGFloat) -> CGFloat { h * (1 - CGFloat(min(max(v, 0), top) / top)) }

    /// Every third hour of the clock, under its own column.
    private var clock: some View {
        GeometryReader { g in
            ForEach((0..<columns).filter { hour($0) % 3 == 0 }, id: \.self) { c in
                Text(String(format: "%02d", hour(c))).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
                    .position(x: CGFloat(c) * g.size.width / CGFloat(columns), y: sc(6))
            }
        }
        .frame(height: sc(12))
    }

    // ── Blocks: their runs on the picture, the handles at their ends, the number on top ──

    private struct Handle { let index: Int, block: PaceSpan, start: Bool, column: Int; var key: String { "\(index)-\(start)" } }
    private var handles: [Handle] {
        guard settings.mode != "off" else { return [] }
        return settings.blocks.enumerated().filter { $0.element.from != $0.element.to }.flatMap { i, b in
            (0...columns).compactMap { c -> Handle? in
                if c < columns, hour(c) == b.from { return Handle(index: i, block: b, start: true, column: c) }
                if c > 0, hour(c) == b.to { return Handle(index: i, block: b, start: false, column: c) }
                return nil
            }
        }
    }

    private struct Label { let key: String, aim: Double, middle: Double, on: Bool }
    private var labels: [Label] {
        var out: [Label] = []
        var start = 0
        while start < columns {
            let b = settings.blocks.first { $0.covers(hour(start)) }, aim = band(start, settings)
            var end = start
            while end < columns, settings.blocks.first(where: { $0.covers(hour(end)) }) == b, band(end, settings) == aim { end += 1 }
            if aim.active, end - start > 1 {
                out.append(Label(key: "\(start)", aim: aim.aim, middle: Double(start + end) / 2, on: b != nil && settings.blocks.firstIndex(of: b!) == selected))
            }
            start = end
        }
        return out
    }

    private func handle(_ h: Handle) -> some View {
        let on = h.index == selected
        return Capsule().fill(on ? look.line(lineSpace).color : look.inkFlapText.color)
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.45), lineWidth: 1))
            .frame(width: sc(7), height: sc(24))
            .padding(.horizontal, sc(5)).padding(.vertical, sc(6)).contentShape(Rectangle())
            .help("Drag to change when it \(h.start ? "starts" : "ends")")
            .accessibilityLabel("\(h.start ? "Start" : "End") of \(h.block.title)")
    }

    /// What slides when a block or a number changes: the top of the scale, then each hour's three marks and whether it counts.
    private var levels: [Double] {
        [top] + (0..<columns).flatMap { c -> [Double] in let b = band(c, settings); return [b.start, b.aim, b.limit, b.active ? 1 : 0] }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ now: [Double]) {
        let top = max(now[0], 1)
        let caution = look.tone(.caution).plain(scheme), stop = look.tone(.stop).plain(scheme)
        let ink = look.tone(.clear).plain(scheme), rail = look.trackRail.plain(scheme), line = look.line(lineSpace).plain(scheme)
        let col = size.width / CGFloat(columns)
        func yy(_ v: Double) -> CGFloat { size.height * (1 - CGFloat(min(max(v, 0), top) / top)) }
        let bed = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4)
        ctx.fill(bed, with: .color(look.trackFill.plain(scheme)))
        var inner = ctx
        inner.clip(to: bed)

        var aims = Path(), limits = Path(), idle = Path(), before = Path()
        for c in 0..<columns {
            let left = CGFloat(c) * col, on = now[4 + c * 4]
            let b = (start: now[1 + c * 4], aim: now[2 + c * 4], limit: now[3 + c * 4])
            if on > 0.01 {
                inner.fill(Path(CGRect(x: left, y: yy(b.start), width: col, height: size.height - yy(b.start))), with: .color(line.opacity(0.16 * on)))
                inner.fill(Path(CGRect(x: left, y: yy(b.aim), width: col, height: yy(b.start) - yy(b.aim))), with: .color(caution.opacity(0.42 * on)))
                inner.fill(Path(CGRect(x: left, y: yy(b.limit), width: col, height: yy(b.aim) - yy(b.limit))), with: .color(stop.opacity(0.20 * on)))
                aims.move(to: CGPoint(x: left, y: yy(b.aim))); aims.addLine(to: CGPoint(x: left + col, y: yy(b.aim)))
                limits.move(to: CGPoint(x: left, y: yy(b.limit))); limits.addLine(to: CGPoint(x: left + col, y: yy(b.limit)))
            } else {
                idle.move(to: CGPoint(x: left + 2, y: size.height - 3)); idle.addLine(to: CGPoint(x: left + col - 2, y: size.height - 3))
            }
            if let s = saved.map({ band(c, $0) }), s.active, s != band(c, settings) {
                before.move(to: CGPoint(x: left, y: yy(s.aim))); before.addLine(to: CGPoint(x: left + col, y: yy(s.aim)))
            }
            // a sleeper an hour
            inner.fill(Path(CGRect(x: left, y: 0, width: 1, height: size.height)), with: .color(look.trackSleeper.plain(scheme)))
        }
        ctx.stroke(idle, with: .color(rail.opacity(0.6)), lineWidth: 1)
        ctx.stroke(limits, with: .color(stop), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        ctx.stroke(aims, with: .color(caution), lineWidth: 2)
        ctx.stroke(before, with: .color(look.aspect.changed.plain(scheme)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3.5), with: .color(rail), lineWidth: 1)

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
        guard PaceSpan.fit(all), all[index].from != all[index].to || shown.blocks[index].from == shown.blocks[index].to else { return }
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
                                  move: { index, start, hour in edit(index) { if start { $0.from = hour } else { $0.to = hour } } })
                    } else {
                        ReadingStatus(state: .loading).padding(sc(12))
                    }
                }
            }
            if let m = store.current, !m.hours.isEmpty { reading(m, s) }
            running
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
        }
        .padding(PT.gap)
        .onAppear { store.refresh(now: Date()) }
        .onChange(of: Int(now.timeIntervalSince1970) / 60) { _, _ in store.refresh(now: Date()) }
    }

    // ── Blocks ──

    private func blocks(_ s: PaceSettings) -> some View {
        KitFoldSection(title: "Blocks", icon: "calendar.day.timeline.left", count: s.blocks.count, trailing: {
            Button {
                guard let b = PaceSpan.free(in: s.blocks, aim: s.blocks.last?.aim ?? Int(s.aim)) else { return }
                withAnimation(Motion.slow) { put(s.blocks + [b]); selected = s.blocks.count }
            } label: { Label("Add", systemImage: "plus").font(PT.caption) }
                .buttonStyle(.borderless)
                .disabled(PaceSpan.free(in: s.blocks, aim: 50) == nil)
                .help("A block in the longest free stretch")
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

    private func blockRow(_ i: Int, _ b: PaceSpan, _ s: PaceSettings) -> some View {
        let open = selected == i || (selected == -1 && i == 0)
        let today = s.daily > 0 ? store.current?.hours.first { $0.offset == 0 }.map { s.daily * Double($0.day) } : nil
        let capped = today.map { $0 < Double(b.aim) } ?? false
        let toggle = { withAnimation(Motion.slow) { selected = open ? nil : i } }
        return VStack(spacing: 0) {
            Button(action: toggle) {
                KitRow(key: "pace-block-\(i)", keys: RowKeyActions(primary: toggle, isOpen: { open }, setOpen: { _ in toggle() }),
                       mark: .symbol("clock"), name: b.title,
                       detail: capped ? "\(Self.fmt(today!))% today, as the week rises" : nil, detailLines: 2,
                       state: KitState("\(b.aim)%", figure: true))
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
                KitRow(key: "pace-aim-\(i)", keys: RowKeyActions(step: { by in edit(i) { $0.aim = min(100, max(2, $0.aim + by)) } }),
                       name: "Done by", state: KitState("\(b.aim)%"), indent: true, control: {
                           Slider(value: Binding(get: { Double(b.aim) }, set: { v in edit(i) { $0.aim = Int(v.rounded()) } }), in: 2...100)
                               .sbControlSize(.mini).tint(look.line("claude").color)
                               .scrollSteps("pace-aim-\(i)", inContent: true, stepper: .slider()) { by in edit(i) { $0.aim = min(100, max(2, $0.aim - by * 5)) } }
                       })
                if s.blocks.count > 1 {
                    KitRule()
                    HStack {
                        Spacer()
                        Button("Remove block") { withAnimation(Motion.slow) { selected = nil; put(s.blocks.enumerated().filter { $0.offset != i }.map(\.element)) } }
                            .buttonStyle(.borderless).font(PT.caption)
                    }
                    .padding(.horizontal, sc(12)).frame(height: sc(26))
                }
            }
        }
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
        let b = s.band(day: h.day, hourOfDay: h.hod), z = Self.zone(h, b, s)
        let meter = h.pct.map { Self.fmt($0) + "%" } ?? "no reading"
        return KitAside(icon: "clock", words: "\(offset == 0 ? "Now" : PaceSpan.clock(h.hod))   \(meter)   \(z.word)", lines: [
            .init(lamp: z.lamp, name: h.projected ? "Headed for \(meter)" : "Read \(meter)", detail: h.projected ? "at today's rate" : nil),
        ] + (b.active ? [
            .init(lamp: .caution, name: "Slows from \(Self.fmt(b.start))%"),
            .init(lamp: .caution, name: "Done by \(Self.fmt(b.aim))%", detail: s.daily > 0 ? "day \(h.day) of the week" : nil),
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
    let s = PaceSettings(mode: "overnight", aim: 90, ramp: 5, daily: 0, blocks: two)
    check("a block runs past midnight and stops on its hour",
          [23, 3, 10].map { s.band(day: 7, hourOfDay: $0).aim } == [56, 56, 64] && !s.band(day: 7, hourOfDay: 8).active && !s.band(day: 7, hourOfDay: 14).active)
    check("two blocks never share an hour", PaceSpan.fit(two) && !PaceSpan.fit(two + [PaceSpan(from: 7, to: 10, aim: 5)]))
    check("the hard line is the one agents are told", PaceSettings(mode: "always", aim: 70, ramp: 7, daily: 0, blocks: []).band(day: 1, hourOfDay: 0).limit == 72.3)
    let new = PaceSpan.free(in: two, aim: 50)
    check("a new block goes into the longest free stretch", new == PaceSpan(from: 14, to: 19, aim: 50) && PaceSpan.fit(two + [new!]))
    check("a full day takes no more", PaceSpan.free(in: [PaceSpan(from: 0, to: 0, aim: 50)], aim: 50) == nil)
    return lines
}

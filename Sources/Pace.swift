import SwiftUI

// ── Pace: the weekly pressure band, drawn over a day ─────────────────────────
// The owner sets where agents should end up on the weekly meter (Done by) and how
// many points before it they start slowing (Slow down over). This draws that band
// for twelve hours either side of now, with what the meter read and where the burn
// rate is taking it, so a value can be judged before it is lived with.
//
// The meter's history and the day of the weekly window come from
// ~/.claude/scripts/usage/weekpace.py. The band itself is three lines of arithmetic,
// repeated here so the picture moves the instant a slider does; weekpace.py `band()`
// is the copy the agents' hooks run, and the two must stay the same.

/// The settings that shape the band.
struct PaceSettings: Hashable {
    var mode: String, aim: Double, ramp: Double, daily: Double, from: Int, to: Int
    /// Done by for the hours outside overnight; 0 for none.
    var dayAim: Double = 0

    struct Band { let start, aim, limit: Double; let active: Bool }

    /// The marks for one hour: where slowing starts, the number to be done by, and the hard line.
    func band(day: Int, hourOfDay: Int) -> Band {
        let inHours = from == to ? true : from < to ? (from <= hourOfDay && hourOfDay < to) : (hourOfDay >= from || hourOfDay < to)
        let byDay = !inHours && dayAim > 0
        let top = byDay ? dayAim : aim
        let a = daily > 0 ? min(top, daily * Double(day)) : top
        let r = max(ramp, 1)
        return Band(start: max(a - r, 0), aim: a, limit: a + max(2, r / 3), active: mode == "always" || (mode == "overnight" && (inHours || byDay)))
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
        p.arguments = [NSHomeDirectory() + "/.claude/scripts/usage/weekpace.py", "preview", "--json",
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

/// Holds the meter's last day of readings and refreshes it off the main thread once a minute.
final class PaceStore: ObservableObject {
    static let shared = PaceStore()
    @Published private(set) var value: PaceMeter?
    private var at = Date.distantPast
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
        if CommandLine.arguments.contains("--snapshot"), value == nil { value = PaceMeter.run() }
        return value
    }
}

private extension Tone {
    func plain(_ scheme: ColorScheme) -> Color { Color(nsColor: scheme == .dark ? dark : light) }
}

/// The band over 24 hours. Move the pointer across it, or drag, to pick an hour.
struct PaceChart: View {
    let meter: PaceMeter
    let settings: PaceSettings
    @Binding var picked: Int
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    private var span: Int { max(meter.hours.map { abs($0.offset) }.max() ?? 12, 1) }

    /// The top of the scale: a little above the highest thing drawn, on a round number.
    private var top: Double {
        let marks = meter.hours.map { settings.band(day: $0.day, hourOfDay: $0.hod).limit }
        let line = marks.max() ?? 10
        // the band is the subject: a steep projection may run off the top rather than flatten it
        let high = max(line, min(meter.hours.compactMap { $0.pct }.max() ?? 0, line * 2.2))
        return min(100, max(10, (high * 1.15 / 5).rounded(.up) * 5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { g in
                Canvas { ctx, size in draw(&ctx, size) }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { pick(p.x, g.size.width) }
                    }
                    .gesture(DragGesture(minimumDistance: 0).onChanged { pick($0.location.x, g.size.width) })
            }
            .frame(height: sc(104))
            .overlay(alignment: .topLeading) { scale("\(Int(top))%") }
            .overlay(alignment: .bottomLeading) { scale("0") }
            .help("Solid is measured; dashed follows the burn rate.")
            HStack {
                Text("\(span)h ago")
                Spacer()
                Text("now")
                Spacer()
                Text("in \(span)h")
            }
            .font(.sb(9)).foregroundStyle(look.faint.color)
        }
        .padding(.horizontal, sc(12)).padding(.top, sc(6))
    }

    private func pick(_ x: CGFloat, _ width: CGFloat) {
        guard width > 0 else { return }
        let h = Int((Double(x / width) * Double(span * 2) - Double(span)).rounded())
        picked = min(span, max(-span, h))
    }

    private func scale(_ s: String) -> some View {
        Text(s).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color).padding(.leading, 3)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let caution = look.tone(.caution).plain(scheme), stop = look.tone(.stop).plain(scheme)
        let ink = look.tone(.clear).plain(scheme), rail = look.trackRail.plain(scheme)
        let col = size.width / CGFloat(span * 2)
        func x(_ h: Double) -> CGFloat { size.width * CGFloat(h + Double(span)) / CGFloat(span * 2) }
        func y(_ v: Double) -> CGFloat { size.height * (1 - CGFloat(min(max(v, 0), top) / top)) }

        ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(look.trackFill.plain(scheme)))
        var aimLine = Path(), hardLine = Path(), idleLine = Path()
        for h in meter.hours {
            let b = settings.band(day: h.day, hourOfDay: h.hod)
            let left = max(x(Double(h.offset)) - col / 2, 0), right = min(x(Double(h.offset)) + col / 2, size.width)
            if b.active {
                ctx.fill(Path(CGRect(x: left, y: y(b.aim), width: right - left, height: y(b.start) - y(b.aim))),
                         with: .color(caution.opacity(0.30)))
                ctx.fill(Path(CGRect(x: left, y: y(b.limit), width: right - left, height: y(b.aim) - y(b.limit))),
                         with: .color(stop.opacity(0.22)))
                aimLine.move(to: CGPoint(x: left, y: y(b.aim)))
                aimLine.addLine(to: CGPoint(x: right, y: y(b.aim)))
                hardLine.move(to: CGPoint(x: left, y: y(b.limit)))
                hardLine.addLine(to: CGPoint(x: right, y: y(b.limit)))
            } else if settings.mode != "off" {
                // hours the pace sleeps through: where the number would be, drawn faint
                idleLine.move(to: CGPoint(x: left, y: y(b.aim)))
                idleLine.addLine(to: CGPoint(x: right, y: y(b.aim)))
            }
        }
        ctx.stroke(idleLine, with: .color(rail), style: StrokeStyle(lineWidth: 1, dash: [1, 3]))
        ctx.stroke(aimLine, with: .color(caution), lineWidth: 1.5)
        ctx.stroke(hardLine, with: .color(stop), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))

        // now, as a rule down the middle
        ctx.fill(Path(CGRect(x: x(0) - 0.5, y: 0, width: 1, height: size.height)), with: .color(rail))

        var read = Path(), ahead = Path()
        var readOpen = false, aheadOpen = false
        for h in meter.hours {
            guard let p = h.pct else { continue }
            let pt = CGPoint(x: x(Double(h.offset)), y: y(p))
            if h.offset <= 0 {
                if readOpen { read.addLine(to: pt) } else { read.move(to: pt); readOpen = true }
            }
            if h.offset >= 0 {
                if aheadOpen { ahead.addLine(to: pt) } else { ahead.move(to: pt); aheadOpen = true }
            }
        }
        ctx.stroke(read, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        ctx.stroke(ahead, with: .color(ink.opacity(0.75)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 3]))

        // the picked hour: a rule, a dot on the meter, and ticks where its marks sit
        if let h = meter.hours.first(where: { $0.offset == picked }) {
            let px = x(Double(h.offset))
            ctx.fill(Path(CGRect(x: px - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(Color.primary.opacity(0.55)))
            if let p = h.pct {
                let dot = CGRect(x: px - 4, y: y(p) - 4, width: 8, height: 8)
                ctx.fill(Path(ellipseIn: dot), with: .color(ink))
                ctx.stroke(Path(ellipseIn: dot), with: .color(Color.primary), lineWidth: 1)
            }
        }
    }
}

/// The pace band's own block inside the Claude card: what applies today, the picture,
/// the picked hour's numbers, the formula, and a timed override with values of its own.
struct PaceBlock: View {
    let live: PaceSettings
    @ObservedObject var policy: PolicyStore
    let now: Date
    @State private var picked = PaceBlock.startAt
    @State private var draft: PaceSettings?
    @State private var until: Date
    @ObservedObject private var store = PaceStore.shared

    init(live: PaceSettings, policy: PolicyStore, now: Date) {
        self.live = live
        self.policy = policy
        self.now = now
        // a snapshot cannot press Set, so `--pace-draft` opens the override with a draft ten points up
        var d: PaceSettings?
        if CommandLine.arguments.contains("--pace-draft") { d = live; d?.aim = min(100, live.aim + 10) }
        _draft = State(initialValue: d)
        _until = State(initialValue: now.addingTimeInterval(6 * 3600))
    }
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    static let row = "usage-pace-override"
    static let keys = ["ops.weekpace_aim_pct", "ops.weekpace_ramp_pct", "ops.weekpace_daily_pct"]

    /// Where the preview starts. A snapshot cannot move the pointer, so `--pace-at <hours>` sets it for the picture.
    private static var startAt: Int {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--pace-at"), i + 1 < a.count, let h = Int(a[i + 1]) else { return 0 }
        return min(12, max(-12, h))
    }

    private var shown: PaceSettings { draft ?? live }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let m = store.current, !m.hours.isEmpty {
                let nowHour = m.hours.first { $0.offset == 0 } ?? m.hours[m.hours.count / 2]
                let hour = m.hours.first { $0.offset == picked } ?? nowHour
                today(nowHour, m)
                PaceChart(meter: m, settings: shown, picked: $picked)
                readout(hour)
                VStack(alignment: .leading, spacing: 1) {
                    Text("pressure = (meter − start) ÷ slow-down   ·   start = done-by − slow-down")
                    Text("hard line = done-by + max(2, slow-down ÷ 3)")
                    if shown.daily > 0 { Text("done-by today = min(done-by, \(fmt(shown.daily)) × day of the week's window)") }
                }
                .font(.sb(9)).foregroundStyle(look.faint.color).lineLimit(1)
                .padding(.horizontal, sc(12)).padding(.top, sc(4)).padding(.bottom, sc(4))
                .help("0% where slowing starts, 100% at Done by.")
            }
            KitRule()
            overrideRow
            if draft != nil { draftRows }
        }
        .onAppear { store.refresh(now: now) }
        .onChange(of: Int(now.timeIntervalSince1970) / 60) { _, _ in store.refresh(now: now) }
    }

    // ── What applies today ──

    private func today(_ h: PaceHour, _ m: PaceMeter) -> some View {
        let b = shown.band(day: h.day, hourOfDay: h.hod)
        return HStack(spacing: sc(8)) {
            Text(draft == nil ? "Today" : "Draft").font(SBStyle.caption.weight(.semibold))
                .foregroundStyle(draft == nil ? Color.secondary : look.aspect.changed.color)
            chip("slow from \(fmt(b.start))%", .caution, "Agents start slowing here today.")
            chip("done by \(fmt(b.aim))%", .caution, shown.daily > 0
                 ? "Today's number: day \(h.day) of the weekly window at \(fmt(shown.daily)) a day, never above Done by."
                 : "The number agents aim to finish by.")
            chip("line \(fmt(b.limit))%", .stop, "Past this, agents are told to stop at the next safe point.")
            Spacer(minLength: 0)
            if let burn = m.burn {
                Text("\(fmt(burn))/h").font(SBStyle.caption).monospacedDigit().foregroundStyle(.secondary)
                    .help("Weekly points used hourly, averaged over two hours.")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, sc(12)).padding(.top, sc(6))
    }

    private func chip(_ s: String, _ aspect: Aspect, _ tip: String) -> some View {
        Text(s).font(SBStyle.caption).monospacedDigit().fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(look.word(aspect).color.opacity(0.16)))
            .help(tip)
    }

    // ── The picked hour ──

    private func readout(_ h: PaceHour) -> some View {
        let b = shown.band(day: h.day, hourOfDay: h.hod)
        return HStack(spacing: sc(8)) {
            figure(h.clock, "clock")
            figure(h.pct.map { fmt($0) + "%" } ?? "–", h.projected ? "chart.line.uptrend.xyaxis" : "gauge.medium")
                .help(h.projected ? "Where the meter is headed at the current burn rate." : "What the meter read.")
            if picked != 0 { figure("done by \(fmt(b.aim))%", "flag") }
            Spacer(minLength: 0)
            Text(word(h, b)).font(SBStyle.caption.weight(.semibold)).foregroundStyle(tint(h, b)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, sc(12)).padding(.top, sc(6))
    }

    private func figure(_ s: String, _ icon: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.sbIcon(9))
            Text(s).monospacedDigit()
        }
        .font(SBStyle.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }

    private func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }

    private func zone(_ h: PaceHour, _ b: PaceSettings.Band) -> String {
        if shown.mode == "off" { return "off" }
        if !b.active { return "quiet" }
        guard let p = h.pct else { return "unknown" }
        return p >= b.limit ? "stop" : p >= b.aim ? "over" : p >= b.start ? "slow" : "ok"
    }

    /// The hour's state as one word, the way a lamp would say it.
    private func word(_ h: PaceHour, _ b: PaceSettings.Band) -> String {
        switch zone(h, b) {
        case "slow": return "Slowing \(Int((((h.pct ?? 0) - b.start) / max(b.aim - b.start, 1) * 100).rounded()))%"
        case "over": return "Past done-by"
        case "stop": return "Past line"
        case "quiet": return "Off hours"
        case "off": return "Off"
        case "unknown": return "No reading"
        default: return "Clear"
        }
    }

    private func tint(_ h: PaceHour, _ b: PaceSettings.Band) -> Color {
        switch zone(h, b) {
        case "slow", "over": return look.word(.caution).color
        case "stop": return look.word(.stop).color
        default: return .secondary
        }
    }

    // ── A timed override: other values until a set time, then back ──

    private var held: [PolicyItem] {
        policy.items.filter { Self.keys.contains($0.key) && ($0.snooze.map { !$0.expired } ?? false) }
    }

    @ViewBuilder private var overrideRow: some View {
        let running = held
        KitRow(key: Self.row, keys: RowKeyActions(), mark: .none, name: "Override",
               state: KitState(running.first?.snooze.map { "ends in " + countdownText(to: $0.until, now: now) }
                               ?? (draft != nil ? "until " + until.formatted(date: .omitted, time: .shortened) : "None")),
               failure: policy.failures[Self.row].map { KitFailure(message: $0, dismiss: { policy.failures[Self.row] = nil }) },
               indent: true,
               control: {
                   HStack(spacing: sc(8)) {
                       if !running.isEmpty {
                           Button("End now") { policy.endTimed(running, failure: Self.row) }
                               .buttonStyle(.borderless).font(SBStyle.caption)
                               .help("Put the usual values back now.")
                       } else if draft != nil {
                           Button("Start") { start() }.buttonStyle(.borderless).font(SBStyle.caption)
                               .help("Use these until the set time, then revert.")
                           Button("Cancel") { draft = nil }.buttonStyle(.borderless).font(SBStyle.caption)
                       } else {
                           WhenButton(title: "Use other values until", presets: WhenPreset.long,
                                      onPick: { d, _ in until = d; draft = live }) {
                               Text("Set…").font(SBStyle.caption)
                           }
                           .help("Pick an end time, then set other values.")
                       }
                   }
               })
            .help("The usual values return at the set time.")
    }

    private var draftRows: some View {
        VStack(spacing: 0) {
            draftSlider("Until then: done by", \.aim, 2...100, unit: "%")
            draftSlider("Until then: slow over", \.ramp, 1...30, unit: "%")
            draftSlider("Until then: rise per day", \.daily, 0...30, unit: "%")
        }
    }

    private func draftSlider(_ name: String, _ path: WritableKeyPath<PaceSettings, Double>, _ range: ClosedRange<Double>,
                             unit: String) -> some View {
        let value = Binding<Double>(get: { draft?[keyPath: path] ?? 0 },
                                    set: { v in draft?[keyPath: path] = v.rounded() })
        return KitRow(key: "usage-pace-draft-" + name, keys: RowKeyActions(step: { by in
                          value.wrappedValue = min(range.upperBound, max(range.lowerBound, value.wrappedValue + Double(by)))
                      }),
                      mark: .lamp(.caution, hold: true), name: name, state: KitState("\(fmt(value.wrappedValue))\(unit)"), indent: true,
                      control: {
                          Slider(value: value, in: range)
                              .sbControlSize(.mini)
                              .tint(look.aspect.changed.color)
                              .scrollSteps("usage-pace-draft-" + name, inContent: true, stepper: .slider()) { by in
                                  value.wrappedValue = min(range.upperBound, max(range.lowerBound, value.wrappedValue - Double(by)))
                              }
                      })
    }

    private func start() {
        guard let d = draft else { return }
        draft = nil
        // what each goes back to is read now: a slider moved a moment ago may not be stored yet
        let pairs = [("ops.weekpace_aim_pct", d.aim, live.aim), ("ops.weekpace_ramp_pct", d.ramp, live.ramp),
                     ("ops.weekpace_daily_pct", d.daily, live.daily)]
            .map { ($0.0, $0.1, policy.usual($0.0) ?? $0.2) }.filter { $0.1 != $0.2 }
        guard !pairs.isEmpty else { return }
        policy.startTimed(pairs.map { (key: $0.0, new: .number($0.1), usual: .number($0.2)) }, until: until, failure: Self.row)
    }
}

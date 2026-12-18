import SwiftUI

// ── Keep-warm: how an idle session is held, drawn over a day ────────────────
// Keep-warm pings an idle session to keep its cache alive while the chance of the
// owner coming back is worth the session's size. This draws that chance for every
// hour of the day at a few lengths of absence, marks where it is enough to warm a
// session of a chosen size, and walks one session left idle now, wake by wake.
//
// The numbers come from ~/.claude/scripts/keepwarm/keepwarm.py preview, which runs
// the same decision code the wakes run, so the picture and the behaviour agree.

struct KeepwarmHour: Decodable, Equatable {
    let hour: Int
    let band: Bool
    /// How much of the weight counts in this hour. Missing from an engine that only knows whole hours.
    var share: Double?
    let chance: [String: Double]
    let warm: [String: Bool]
}

struct KeepwarmWake: Decodable, Equatable, Identifiable {
    let wake: Int
    let at_min: Int
    let clock: String
    let chance: Double
    let action: String
    let why: String
    var id: Int { wake }
}

struct KeepwarmPreview: Decodable, Equatable {
    let formula: String
    let needed: Double
    let compact_line: Double
    let on: Bool
    let away: [Int]
    let now_hour: Double
    let hours: [KeepwarmHour]
    let walk: [KeepwarmWake]

    /// The settings and the session size to draw, as keepwarm.py takes them.
    struct Trial: Hashable {
        var knobs: [String: Double]
        var ctx: Int
        var arg: String { knobs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") }
    }

    fileprivate static func run(_ t: Trial) -> KeepwarmPreview? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [NSHomeDirectory() + "/.claude/scripts/keepwarm/keepwarm.py", "preview", "--json",
                       "--ctx", String(t.ctx), "--set", t.arg]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return try? JSONDecoder().decode(KeepwarmPreview.self, from: data)
    }
}

/// Holds the last picture and fetches a new one off the main thread, so the panel never waits on the script.
final class KeepwarmStore: ObservableObject {
    static let shared = KeepwarmStore()
    @Published private(set) var value: KeepwarmPreview?
    private var trial: KeepwarmPreview.Trial?
    private var at = Date.distantPast
    private var busy = false
    private var queued: KeepwarmPreview.Trial?

    func want(_ t: KeepwarmPreview.Trial, now: Date) {
        // asked first: while another picture is being made, the one on screen is about to be replaced by it
        if busy { queued = t; return }
        if trial == t && now.timeIntervalSince(at) < 300 { return }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            let v = KeepwarmPreview.run(t)
            DispatchQueue.main.async {
                self.value = v; self.trial = t; self.at = now; self.busy = false
                let next = self.queued
                self.queued = nil
                if let next, next != t { self.want(next, now: Date()) }
            }
        }
    }

    /// A snapshot draws once and gets no later turn, so it reads the picture where it stands.
    func now(_ t: KeepwarmPreview.Trial) -> KeepwarmPreview? {
        if CommandLine.arguments.contains("--snapshot"), value == nil { return KeepwarmPreview.run(t) }
        return value
    }
}

private extension Tone {
    func flat(_ scheme: ColorScheme) -> Color { Color(nsColor: scheme == .dark ? dark : light) }
}

/// The day as a grid: an hour per column, a length of absence per row. A cell is as
/// strong as the chance of return, green where that warms the session and red where it does not.
struct KeepwarmGrid: View {
    let preview: KeepwarmPreview
    /// The cell under the pointer, as (hour, row), so the block can read it out.
    @Binding var over: KeepwarmCell?
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    /// The strip over the cells that the owner's hours are drawn in.
    private static var strip: CGFloat { sc(9) }

    static func label(_ minutes: Int) -> String { minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h" }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(preview.away, id: \.self) { a in
                        Text(Self.label(a)).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
                            .frame(height: sc(14))
                    }
                }.padding(.top, Self.strip)
                GeometryReader { g in
                    Canvas { ctx, size in draw(&ctx, size) }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let p) = phase, g.size.width > 0, g.size.height > 0 {
                                over = KeepwarmCell(hour: min(23, max(0, Int(p.x / g.size.width * 24))),
                                                    row: min(preview.away.count - 1, max(0, Int((p.y - Self.strip) / sc(14)))))
                            } else { over = nil }
                        }
                }
                .frame(height: sc(14) * CGFloat(preview.away.count) + Self.strip)
                .help("Green: worth a ping. Stronger: likelier you're back.")
            }
            HStack {
                Text("away").fixedSize()
                Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("23")
            }
            .font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
        }
        .padding(.horizontal, sc(12)).padding(.top, sc(8))
    }

    private func draw(_ whole: inout GraphicsContext, _ full: CGSize) {
        var ctx = whole
        ctx.translateBy(x: 0, y: Self.strip)
        let size = CGSize(width: full.width, height: full.height - Self.strip)
        let warm = look.tone(.clear).flat(scheme), cold = look.tone(.stop).flat(scheme)
        let band = look.tone(.caution).flat(scheme)
        let w = size.width / 24, h = size.height / CGFloat(max(preview.away.count, 1))
        let eased = preview.hours.contains { (0.001..<0.999).contains($0.share ?? 0) }
        for col in preview.hours {
            let x = CGFloat(col.hour) * w
            for (r, a) in preview.away.enumerated() {
                let c = col.chance[String(a)] ?? 0
                let cell = CGRect(x: x + 0.5, y: CGFloat(r) * h + 0.5, width: w - 1, height: h - 1)
                let on = col.warm[String(a)] ?? false
                ctx.fill(Path(roundedRect: cell, cornerRadius: 2),
                         with: .color((on ? warm : cold).opacity(on ? 0.18 + 0.82 * c : 0.14 + 0.5 * c)))
            }
            // the owner's weighted band, as a bar along the top of its hours
            if col.band, !eased { whole.fill(Path(CGRect(x: x, y: 1, width: w, height: Self.strip - 3)), with: .color(band.opacity(0.85))) }
        }
        // a soft edge climbs and falls across the hours beside the band
        if eased {
            let base = Self.strip - 2, tall = base - 1
            let top = Path { p in
                p.move(to: CGPoint(x: 0, y: base))
                p.addLine(to: CGPoint(x: 0, y: base - tall * ((preview.hours.last?.share ?? 0) + (preview.hours.first?.share ?? 0)) / 2))
                for col in preview.hours { p.addLine(to: CGPoint(x: (CGFloat(col.hour) + 0.5) * w, y: base - tall * (col.share ?? 0))) }
                p.addLine(to: CGPoint(x: size.width, y: base - tall * ((preview.hours.last?.share ?? 0) + (preview.hours.first?.share ?? 0)) / 2))
                p.addLine(to: CGPoint(x: size.width, y: base))
                p.closeSubpath()
            }
            whole.fill(top, with: .color(band.opacity(0.85)))
        }
        // now, as a frame round its hour
        let nx = CGFloat(Int(preview.now_hour) % 24) * w
        ctx.stroke(Path(CGRect(x: nx + 0.5, y: 0.5, width: w - 1, height: size.height - 1)),
                   with: .color(Color.primary.opacity(0.8)), lineWidth: 1)
        // the cell under the pointer
        if let o = over {
            ctx.stroke(Path(roundedRect: CGRect(x: CGFloat(o.hour) * w, y: CGFloat(o.row) * h, width: w, height: h), cornerRadius: 2),
                       with: .color(Color.primary), lineWidth: 1.5)
        }
    }
}

struct KeepwarmCell: Equatable {
    let hour: Int
    let row: Int
}

// ── The lanes: each session being held, as a line of pings ──────────────────

/// One idle session: how long it has been left, the pings still ahead of it, and what ends the run.
/// Minutes count from its last real work.
struct KeepwarmLane: Decodable, Equatable, Identifiable {
    let session: String
    let cwd: String
    let ctx: Double
    let away_min: Double
    let pinged: Int
    var pings: [Double]
    var end_min: Double
    var end: String
    let why: String
    /// What the owner set for this absence: "until" a time, "off" for let go, or nothing.
    let keep: String?
    let keep_min: Double?
    var id: String { session }

    /// Minutes from now to where the run ends.
    var left: Double { end_min - away_min }
    /// The same session with its end moved, for drawing while the end is being dragged.
    func ending(in left: Double, due: Double) -> KeepwarmLane {
        var l = self
        l.end_min = away_min + left
        l.end = "dump"
        // due minutes after its last turn, which the next ping already tells
        let first = pings.first ?? (end == "cold" ? away_min + due : end_min)
        l.pings = Array(stride(from: first, to: max(first, l.end_min), by: max(due, 1)))
        return l
    }
}

struct KeepwarmLanes: Decodable, Equatable {
    let on: Bool
    let due_min: Double
    let sessions: [KeepwarmLane]

    fileprivate static func run(_ knobs: [String: Double]) -> KeepwarmLanes? {
        let set = knobs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        let r = Services.run("/usr/bin/python3", [NSHomeDirectory() + "/.claude/scripts/keepwarm/keepwarm.py", "lanes", "--json"]
                             + (set.isEmpty ? [] : ["--set", set]), timeout: 10)
        return try? JSONDecoder().decode(KeepwarmLanes.self, from: Data(r.out.utf8))
    }
}

/// Holds the lanes and re-reads them off the main thread: at once for a setting being tried, once a minute otherwise.
final class KeepwarmLanesStore: ObservableObject {
    static let shared = KeepwarmLanesStore()
    @Published private(set) var value: KeepwarmLanes?
    private var knobs: [String: Double]?
    private var at = Date.distantPast
    private var busy = false
    private var queued: [String: Double]?

    static let switchFile = NSHomeDirectory() + "/.claude/.keepwarm-on"

    func want(_ k: [String: Double], now: Date, again: Bool = false) {
        if busy { queued = k; return }
        if !again, knobs == k, now.timeIntervalSince(at) < 55 { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let v = KeepwarmLanes.run(k)
            DispatchQueue.main.async {
                if let v, v != self.value { self.value = v }
                self.knobs = k; self.at = now; self.busy = false
                let next = self.queued
                self.queued = nil
                if let next, next != k { self.want(next, now: Date()) }
            }
        }
    }

    /// The switch every session's keep-warm reads: the file is there, or it is not.
    func turn(_ on: Bool, knobs: [String: Double]) {
        if on { FileManager.default.createFile(atPath: Self.switchFile, contents: nil) }
        else { try? FileManager.default.removeItem(atPath: Self.switchFile) }
        want(knobs, now: Date(), again: true)
    }

    /// Why the last change to a session did not take.
    @Published var failure: String?

    /// The owner's word on some sessions, for this absence: warm for some minutes, let go (0), or nil for as usual.
    func keep(_ ids: [String], _ minutes: Double?, knobs: [String: Double], then: @escaping () -> Void = {}) {
        let how = minutes.map { $0 > 0 ? ["--for", "\(Int($0))"] : ["--off"] } ?? ["--auto"]
        DispatchQueue.global(qos: .userInitiated).async {
            let bad = ids.map { Services.run("/usr/bin/python3", [NSHomeDirectory() + "/.claude/scripts/keepwarm/keepwarm.py", "keep", $0] + how, timeout: 10) }
                .first { $0.status != 0 }
            let v = KeepwarmLanes.run(knobs)
            DispatchQueue.main.async {
                self.failure = bad.map { $0.out.isEmpty ? "Not saved" : $0.out.trimmingCharacters(in: .whitespacesAndNewlines) }
                withAnimation(Motion.slow) { if let v { self.value = v }; then() }
            }
        }
    }

    func current(_ k: [String: Double]) -> KeepwarmLanes? {
        if CommandLine.arguments.contains("--snapshot"), value == nil { value = KeepwarmLanes.run(k) }
        return value
    }
}

/// One session's line: track laid from when it was left, a station at each ping to come, the buffer
/// stop where the run ends, and now as a rule down every lane.
private struct KeepwarmTrack: View {
    let lane: KeepwarmLane
    let due: Double
    /// The minutes either side of now the board shows.
    let before: Double, after: Double
    @State private var over: Double?
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    /// The stop nearest a minute on this line, in words, or nil when none is close.
    static func stop(_ lane: KeepwarmLane, near m: Double, reach: Double) -> (at: Double, word: String)? {
        let all = lane.pings.filter { $0 < lane.end_min - 1 }.map { ($0, "Ping") }
            + [(0, "Left"), (lane.end_min, lane.end == "cold" ? "Goes cold" : "Ends")]
        return all.min { abs($0.0 - m) < abs($1.0 - m) }.flatMap { abs($0.0 - m) <= reach ? ($0.0, $0.1) : nil }
    }

    var body: some View {
        GeometryReader { g in
            let per = (before + after) / max(1, g.size.width)
            ZStack(alignment: .topLeading) {
                track
                if let m = over ?? PicturePoint.share.map({ $0 * (before + after) + lane.away_min - before }), let s = Self.stop(lane, near: m, reach: per * 10) {
                    let x = (s.at - lane.away_min + before) / per
                    let clock = Date().addingTimeInterval((s.at - lane.away_min) * 60).formatted(date: .omitted, time: .shortened)
                    Text("\(s.word) \(clock)").font(PT.caption.monospacedDigit()).lineLimit(1).fixedSize()
                        .padding(.horizontal, 5).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                        .frame(width: sc(120), alignment: x > g.size.width / 2 ? .trailing : .leading)
                        .position(x: x > g.size.width / 2 ? x - sc(68) : x + sc(68), y: g.size.height / 2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { p in
                var m: Double?
                if case .active(let l) = p { m = Double(l.x) * per + lane.away_min - before }
                if over != m { over = m }
            }
        }
        .frame(height: sc(20))
    }

    private var track: some View {
        // the pings past the end sit on it, so a run that grows or shrinks slides its stations out or in
        let most = max(12, lane.pings.count)
        let pings = lane.pings + Array(repeating: lane.end_min, count: most - lane.pings.count)
        return Morph([before, after, lane.away_min, lane.end_min] + pings) { ctx, size, now in
            let before = now[0], after = now[1], away = now[2], end_min = now[3]
            let rail = look.trackRail.flat(scheme), warm = look.tone(.clear).flat(scheme), end = look.tone(.caution).flat(scheme)
            let mid = size.height / 2
            func x(_ m: Double) -> CGFloat { CGFloat((m - away + before) / (before + after)) * size.width }
            let start = max(0, x(0)), stop = min(size.width, x(end_min)), here = x(away)
            // the bed runs the whole width, faint where this session has no train
            for r in [-3.0, 3.0] {
                ctx.fill(Path(CGRect(x: 0, y: mid + r, width: size.width, height: 1)), with: .color(rail.opacity(0.28)))
                ctx.fill(Path(CGRect(x: start, y: mid + r, width: max(0, stop - start), height: 1)), with: .color(rail))
            }
            var s = start
            while s < stop {
                ctx.fill(Path(CGRect(x: s, y: mid - 4.5, width: 1.5, height: 10)), with: .color(look.trackSleeper.flat(scheme)))
                s += 8
            }
            ctx.fill(Path(CGRect(x: start, y: mid - 1.5, width: max(0, here - start), height: 4)), with: .color(Color.secondary.opacity(0.55)))
            ctx.fill(Path(CGRect(x: here, y: mid - 1.5, width: max(0, stop - here), height: 4)), with: .color(warm.opacity(0.65)))
            func station(_ m: Double, _ c: Color, _ filled: Bool) {
                guard (0...size.width).contains(x(m)) else { return }
                let dot = Path(ellipseIn: CGRect(x: x(m) - 4.5, y: mid - 4, width: 9, height: 9))
                ctx.fill(dot, with: .color(filled ? c : look.boardFill.flat(scheme)))
                ctx.stroke(dot, with: .color(c), lineWidth: 2)
            }
            for k in 0..<lane.pinged { station((lane.pings.first ?? lane.end_min) - Double(lane.pinged - k) * due, .secondary, true) }
            for p in now.dropFirst(4) where p < end_min - 1 { station(p, warm, false) }
            if x(end_min) <= size.width {
                let c = lane.end == "cold" ? Color.secondary : end
                ctx.fill(Path(CGRect(x: x(end_min) - 1.5, y: mid - 7, width: 3, height: 15)), with: .color(c))
                ctx.fill(Path(CGRect(x: x(end_min) - 6, y: mid - 1.5, width: 6, height: 4)), with: .color(c))
            }
            ctx.fill(Path(CGRect(x: here - 0.5, y: 0, width: 1, height: size.height)), with: .color(Color.primary.opacity(0.75)))
        }
        .frame(height: sc(20))
        .animation(Motion.slow, value: [before, after, lane.end_min] + lane.pings)
    }
}

/// The board of lanes under the on switch: who is being held, when each is pinged, and where it ends.
struct KeepwarmBoard: View {
    let knobs: [String: Double]
    let now: Date
    @ObservedObject private var store = KeepwarmLanesStore.shared
    @ObservedObject private var sessions = SessionsStore.shared
    @State private var open: String? = UsageTabView.startExpanded ? "" : nil
    @State private var all = false
    /// The end in hand: whose, how many minutes from now, and whether it is still being dragged.
    @State private var pull: (id: String, left: Double, held: Bool)?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    static let few = 5
    static let spans: [Double] = [60, 180, 360, 720]

    private func name(_ l: KeepwarmLane) -> String {
        sessions.sessions.first { $0.id == l.session }?.title ?? (l.cwd as NSString).lastPathComponent
    }
    private func clock(_ l: KeepwarmLane, _ m: Double) -> String {
        now.addingTimeInterval((m - l.away_min) * 60).formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        let v = store.current(knobs)
        let lanes = v?.sessions ?? []
        let shown = all ? lanes : Array(lanes.prefix(Self.few))
        KitCard(board: true) {
            VStack(spacing: 0) {
                if let v {
                    KitSwitchRow(key: "keepwarm-on", keys: RowKeyActions(toggle: { store.turn(!v.on, knobs: knobs) }),
                                 mark: .symbol("flame"), name: "Keep sessions warm",
                                 isOn: Binding(get: { v.on }, set: { store.turn($0, knobs: knobs) }))
                } else {
                    KitRow(mark: .symbol("flame"), name: "Keep sessions warm", control: { ReadingStatus(state: .loading) })
                }
                if v != nil && lanes.isEmpty {
                    KitRule()
                    Text("No idle sessions").font(PT.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, sc(14))
                } else if let v {
                    let before = min(150, max(30, lanes.map(\.away_min).max() ?? 30))
                    // room past the last end, so there is somewhere to drag it
                    let after = min(780, max(360, (lanes.map(\.left).max() ?? 90) * 1.3))
                    ForEach(shown) { l in
                        KitRule()
                        lane(l, v.due_min, before, after)
                    }
                    if lanes.count > Self.few {
                        KitRule()
                        Button(all ? "Show fewer" : "Show all \(lanes.count)") { withAnimation(Motion.slow) { all.toggle() } }
                            .buttonStyle(.borderless).font(PT.caption).frame(height: sc(26))
                    }
                    KitRule()
                    hours(before, after)
                    KitRule()
                    KitRow(name: "All for", failure: store.failure.map { f in KitFailure(message: f, dismiss: { store.failure = nil }) }, control: {
                        KitChoice(title: "Keep all warm for", options: [(0, "Usual", "equal"), (60, "1h", "clock"), (180, "3h", "clock"), (360, "6h", "clock"), (720, "12h", "clock")], value: Binding(
                            get: { span(lanes) }, set: { m in store.keep(lanes.map(\.session), m == 0 ? nil : m, knobs: knobs) }), width: sc(248))
                    }).controlWidth(sc(248))
                }
            }
            .opacity(v?.on == false && !lanes.isEmpty ? 0.6 : 1)
        }
        .onAppear { store.want(knobs, now: Date()); sessions.refreshIfOlder(than: 30) }
        .onChange(of: knobs) { _, k in store.want(k, now: Date()) }
        .onChange(of: Int(now.timeIntervalSince1970) / 60) { _, _ in store.want(knobs, now: Date()); sessions.refreshIfOlder(than: 60) }
    }

    /// The choice every session is on, or none of them when they differ.
    private func span(_ lanes: [KeepwarmLane]) -> Double {
        if lanes.allSatisfy({ $0.keep == nil }) { return 0 }
        return Self.spans.first { m in lanes.allSatisfy { l in l.keep_min.map { $0 <= m && $0 > m - 15 } ?? false } } ?? -1
    }

    /// The end of a run, to drag along the line; it says its time while it moves.
    private func stop(_ l: KeepwarmLane, _ due: Double, _ before: Double, _ after: Double) -> some View {
        GeometryReader { g in
            let x = CGFloat((l.left + before) / (before + after)) * g.size.width
            let held = pull.map { $0.id == l.id && $0.held } ?? false
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: sc(26), height: g.size.height).contentShape(Rectangle())
                    .help("Drag to set how long it stays warm")
                    .accessibilityLabel("End of \(name(l))")
                    .position(x: min(g.size.width, x), y: g.size.height / 2)
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("lane-" + l.id)).onChanged { d in
                        let m = Double(d.location.x / g.size.width) * (before + after) - before
                        pull = (l.id, min(720, max(5, (m / 5).rounded() * 5)), true)
                    }.onEnded { _ in
                        guard let p = pull, p.id == l.id else { return }
                        pull = (p.id, p.left, false)
                        store.keep([l.id], p.left, knobs: knobs) { if pull?.held == false { pull = nil } }
                    })
                if held {
                    Text(clock(l, l.end_min)).font(PT.figure(12)).foregroundStyle(look.inkFlapText.color)
                        .padding(.horizontal, sc(5)).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(look.inkFlap.color))
                        .fixedSize().position(x: min(g.size.width - sc(18), max(sc(18), x)), y: -sc(8)).allowsHitTesting(false)
                }
            }
        }
        .coordinateSpace(name: "lane-" + l.id)
    }

    private func lane(_ l: KeepwarmLane, _ due: Double, _ before: Double, _ after: Double) -> some View {
        let on = open == l.id || (open == "" && l.id == store.value?.sessions.first?.id), off = l.keep == "off"
        let toggle = { withAnimation(Motion.slow) { open = on ? nil : l.id } }
        let l = pull.flatMap { $0.id == l.id ? l.ending(in: $0.left, due: due) : nil } ?? l
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: sc(7)) {
                Button(action: toggle) {
                    HStack(spacing: sc(7)) {
                        Text(name(l)).font(PT.label).lineLimit(1).truncationMode(.middle)
                        Text("\(Int(l.ctx / 1000))k").font(PT.figure(12)).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text(off ? "let go" : l.pings.first.map { "ping \(clock(l, $0))" } ?? "no more pings").font(PT.caption).monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold)).foregroundStyle(look.faint.color)
                            .rotationEffect(.degrees(on ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(KitPressStyle())
                Button { store.keep([l.id], off ? nil : 0, knobs: knobs) } label: {
                    Image(systemName: off ? "flame" : "flame.fill").font(.sbIcon(12)).foregroundStyle(off ? look.faint.color : look.line(lineSpace).color)
                        .frame(width: sc(20), height: sc(18)).contentShape(Rectangle())
                }
                .buttonStyle(KitPressStyle())
                .help(off ? "Keep it warm again" : "Let it go cold")
                .accessibilityLabel(off ? "Keep \(name(l)) warm" : "Let \(name(l)) go cold")
            }
            .padding(.horizontal, sc(12)).padding(.top, sc(6)).padding(.bottom, sc(3))
            KeepwarmTrack(lane: l, due: due, before: before, after: after)
                .contentShape(Rectangle()).onTapGesture(perform: toggle)
                .overlay { if !off { stop(l, due, before, after) } }
                .padding(.horizontal, sc(12)).padding(.bottom, sc(6))
                .keyRow("keepwarm-" + l.id, RowKeyActions(primary: toggle, toggle: { store.keep([l.id], off ? nil : 0, knobs: knobs) },
                                                          isOpen: { on }, setOpen: { _ in toggle() }), name: name(l))
            KitFold(on) {
                KitRow(key: "keepwarm-next-" + l.id, mark: .lamp(.clear), name: "Pings left", state: KitState("\(l.pings.count)"), indent: true)
                KitRow(key: "keepwarm-end-" + l.id, mark: .lamp(l.end == "cold" ? .idle : .caution),
                       name: l.end == "cold" ? "Goes cold" : "Checkpoint, then cold",
                       detail: l.why.isEmpty ? nil : l.why, detailLines: 3, state: KitState(clock(l, l.end_min)), indent: true)
                if l.keep == "until" {
                    KitRow(key: "keepwarm-keep-" + l.id, mark: .symbol("hand.draw"), name: "Set by you", indent: true, control: {
                        Button("Back to usual") { store.keep([l.id], nil, knobs: knobs) }.buttonStyle(.borderless).font(PT.caption)
                    })
                }
            }
        }
    }

    /// The clock under the lanes, on round hours, with now standing under its rule.
    private func hours(_ before: Double, _ after: Double) -> some View {
        GeometryReader { g in
            let start = now.addingTimeInterval(-before * 60), end = now.addingTimeInterval(after * 60)
            let step: Double = before + after > 420 ? 7200 : 3600
            let first = (start.timeIntervalSince1970 / step).rounded(.up) * step
            // half-hour time zones put the round hours off the even marks
            let shift = Double(TimeZone.current.secondsFromGMT() % 3600)
            ForEach(Array(stride(from: first - shift, through: end.timeIntervalSince1970, by: step)), id: \.self) { t in
                let x = CGFloat((t - start.timeIntervalSince1970) / ((before + after) * 60)) * g.size.width
                if x > sc(10), x < g.size.width - sc(10) {
                    Text(String(format: "%02d", Calendar.current.component(.hour, from: Date(timeIntervalSince1970: t))))
                        .font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color).position(x: x, y: g.size.height / 2)
                }
            }
        }
        .frame(height: sc(18)).padding(.horizontal, sc(12))
    }
}

/// The chance you return, hour by hour, and where it is enough to warm a session of a chosen size.
struct KeepwarmChance: View {
    let knobs: [String: Double]
    let now: Date
    @State private var ctxK = 300
    @State private var over: KeepwarmCell?
    @ObservedObject private var store = KeepwarmStore.shared
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    private var trial: KeepwarmPreview.Trial { .init(knobs: knobs, ctx: ctxK * 1000) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let v = store.now(trial) {
                KeepwarmGrid(preview: v, over: $over)
                reading(v)
                KitRule()
            }
            KitRow(key: "usage-keepwarm-ctx", keys: RowKeyActions(step: { by in ctxK = min(1000, max(50, ctxK + by * 50)) }),
                   mark: .symbol("eye"), name: "Show for a session of", state: KitState("\(ctxK)k"),
                   control: {
                       KitStepped(title: "session size", value: Double(ctxK), range: 50...1000, turn: { ctxK = min(1000, max(50, ctxK + $0 * 50)) }) { Slider(value: Binding(get: { Double(ctxK) }, set: { ctxK = Int(($0 / 50).rounded() * 50) }), in: 50...1000)
                           .sbControlSize(.mini)
                           .tint(look.line(lineSpace).color)
                           .scrollSteps("usage-keepwarm-ctx", inContent: true, stepper: .slider()) { by in
                               ctxK = min(1000, max(50, ctxK - by * 50))
                           } }
                   })
                .controlWidth(KitCol.stepped).trailing(RuledRow.blank)
        }
        .onAppear { store.want(trial, now: now) }
        .onChange(of: trial) { _, t in store.want(t, now: Date()) }
        .onChange(of: Int(now.timeIntervalSince1970) / 300) { _, _ in store.want(trial, now: now) }
    }

    /// The cell under the pointer, or what this size of session needs.
    private func reading(_ v: KeepwarmPreview) -> some View {
        let col = over.flatMap { o in o.row < v.away.count ? v.hours.first { $0.hour == o.hour } : nil }
        return Group {
            if let o = over, let col {
                let a = v.away[o.row], on = col.warm[String(a)] ?? false
                KitAside(icon: "clock", words: String(format: "%02d:00, %@ away", o.hour, KeepwarmGrid.label(a)), lines: [], key: "keepwarm-chance",
                         figure: AnyView(ChanceMark(chance: col.chance[String(a)] ?? 0, needed: v.needed, said: on ? "Pinged" : "Left cold")))
            } else {
                KitAside(icon: "flame", words: "Pinged above", lines: [
                    .init(lamp: .clear, name: "Green is pinged", detail: "stronger means likelier back"),
                    .init(lamp: .stop, name: "Red is left to go cold"),
                    .init(lamp: .caution, name: "Checkpoint past \(Int(v.compact_line / 1000))k", detail: "from the second ping"),
                    .init(name: "Chance \u{00D7} cost of a cold start", detail: "has to beat the session's size"),
                ], key: "keepwarm-chance", figure: AnyView(ChanceMark(chance: nil, needed: v.needed)))
            }
        }
        .padding(.horizontal, sc(3)).padding(.vertical, sc(2))
    }
}

/// A chance of return against the line it has to pass: green past it, red short of it.
private struct ChanceMark: View {
    let chance: Double?
    let needed: Double
    var said: String?
    @Environment(\.look) private var look

    var body: some View {
        let on = (chance ?? 1) > needed
        HStack(spacing: PT.gapXS) {
            Canvas { c, s in
                let most = max(needed * 2, (chance ?? 0) * 1.15, 0.0001), line = s.width * needed / most, y = s.height / 2
                c.fill(Path(CGRect(x: 0, y: y - 3, width: line, height: 6)), with: .color(look.tone(.stop).color.opacity(0.3)))
                c.fill(Path(CGRect(x: line, y: y - 3, width: s.width - line, height: 6)), with: .color(look.tone(.clear).color.opacity(0.4)))
                c.fill(Path(CGRect(x: line - 0.75, y: 0, width: 1.5, height: s.height)), with: .color(.primary))
                if let chance {
                    let r = CGRect(x: s.width * chance / most - 3.5, y: y - 3.5, width: 7, height: 7)
                    c.fill(Path(ellipseIn: r), with: .color(look.tone(on ? .clear : .stop).color))
                }
            }
            .frame(width: sc(72), height: sc(12))
            Text(String(format: "%.1f%%", (chance ?? needed) * 100)).font(PT.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
            if let said { Text(said).font(PT.caption).foregroundStyle(look.word(on ? .clear : .stop).color) }
        }
    }
}

/// What a ping, a checkpoint and a cold start have cost here, per model: the middle, and the range most fell in.
struct KeepwarmCosts: View {
    struct Cost: Identifiable { let kind: String, model: String, mid: Double, low: Double, high: Double, n: Int; var id: String { kind + model } }
    let costs: [Cost]
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    private static let kinds = [("keepwarm.ping", "Ping"), ("keepwarm.checkpoint", "Checkpoint"), ("keepwarm.cold", "Cold start")]

    /// The costs move over days, so the files are opened at most once a minute however often the tab is drawn.
    private static var kept: (at: Date, costs: [Cost])?
    static func current() -> [Cost] {
        if let kept, Date().timeIntervalSince(kept.at) < 60 { return kept.costs }
        let c = read()
        kept = (Date(), c)
        return c
    }
    private static func read() -> [Cost] {
        kinds.flatMap { key, kind -> [Cost] in
            let f = Facts.read(key)
            guard f.isGood, let models = f.more["models"] as? [String: [String: Any]] else { return [] }
            return models.compactMap { m, v -> Cost? in
                func d(_ k: String) -> Double? { (v[k] as? NSNumber)?.doubleValue }
                guard let mid = d("mid"), let low = d("low"), let high = d("high"), let n = d("n") else { return nil }
                return Cost(kind: kind, model: m.split(separator: "-").dropFirst().first.map { String($0).capitalized } ?? m, mid: mid, low: low, high: high, n: Int(n))
            }.sorted { $0.n > $1.n }
        }
    }
    /// How many pings one cold start is worth, on the model seen most.
    static func worth(_ costs: [Cost]) -> String? {
        guard let cold = costs.first(where: { $0.kind == "Cold start" }), let ping = costs.first(where: { $0.kind == "Ping" && $0.model == cold.model }), ping.mid > 0 else { return nil }
        return "1 cold start \u{2248} \(Int((cold.mid / ping.mid).rounded())) pings"
    }
    static func money(_ d: Double) -> String { d < 1 ? "\(Int((d * 100).rounded()))\u{00A2}" : String(format: "$%.2f", d) }

    /// One cent to ten dollars, each step ten times the last, so a ping and a cold start fit one line.
    private static func place(_ d: Double) -> CGFloat { CGFloat(min(1, max(0, (log10(max(d, 0.01)) + 2) / 3))) }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(costs) { c in
                HStack(spacing: sc(10)) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(c.kind).font(PT.label)
                        Text(c.model).font(PT.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: sc(82), alignment: .leading)
                    Canvas { ctx, size in
                        let mid = size.height / 2
                        for k in 0...3 { ctx.fill(Path(CGRect(x: CGFloat(k) / 3 * (size.width - 1), y: 0, width: 1, height: size.height)), with: .color(look.trackRail.flat(scheme).opacity(0.5))) }
                        ctx.fill(Path(CGRect(x: 0, y: mid, width: size.width, height: 1)), with: .color(look.trackRail.flat(scheme).opacity(0.5)))
                        let tone = look.tone(c.kind == "Cold start" ? .caution : .clear).flat(scheme), a = Self.place(c.low) * size.width, b = Self.place(c.high) * size.width
                        ctx.fill(Path(roundedRect: CGRect(x: a, y: mid - 4, width: max(3, b - a), height: 9), cornerRadius: 3), with: .color(tone.opacity(0.4)))
                        ctx.fill(Path(CGRect(x: Self.place(c.mid) * size.width - 1, y: mid - 7, width: 3, height: 15)), with: .color(tone))
                    }
                    Text(Self.money(c.mid)).font(PT.figure(14)).frame(width: sc(48), alignment: .trailing)
                }
                .padding(.horizontal, sc(12)).frame(height: sc(36))
                .help("Mostly \(Self.money(c.low)) to \(Self.money(c.high)), \(c.n) seen")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(c.kind), \(c.model), \(Self.money(c.mid)), mostly \(Self.money(c.low)) to \(Self.money(c.high))")
                KitRule()
            }
            HStack(spacing: 0) {
                ForEach(["1\u{00A2}", "10\u{00A2}", "$1", "$10"], id: \.self) { w in
                    Text(w).font(.sb(9)).foregroundStyle(look.faint.color)
                    if w != "$10" { Spacer(minLength: 0) }
                }
            }
            .padding(.leading, sc(104)).padding(.trailing, sc(70)).frame(height: sc(18))
        }
    }
}

/// Keep-warm: the lanes, then what moves them. Every change is tried on the lanes first.
struct KeepwarmTab: View {
    @ObservedObject var policy: PolicyStore
    @ObservedObject private var drafts = Drafts.shared
    private var costs: [KeepwarmCosts.Cost] { KeepwarmCosts.current() }
    private var now: Date { policy.now }

    private func item(_ k: String) -> PolicyItem? { policy.everywhere.first { $0.key == k } }
    private var knobs: [String: Double] {
        var out: [String: Double] = [:]
        for i in policy.everywhere where i.key.hasPrefix("keepwarm.") {
            if case .number(let d) = drafts.values[i.key] ?? i.value { out[i.key] = d }
        }
        return out
    }
    private func said(_ k: String) -> String {
        guard let i = item(k) else { return "" }
        if k.hasSuffix("_hour"), case .number(let n) = drafts.values[k] ?? i.value { return PaceSpan.clock(Int(n)) }
        if case .slider(_, _, _, let u) = i.kind, case .number(let n) = drafts.values[k] ?? i.value { return PolicyItem.figure(n, unit: u, key: k) }
        return PolicyWords.word(drafts.values[k] ?? i.value)
    }

    var body: some View {
        KitBoardPage {
            KeepwarmBoard(knobs: knobs, now: now)
        } rows: {
            KitFoldSection(title: "Pings", icon: "dot.radiowaves.left.and.right", words: "\(said("keepwarm.due_min")) \u{00D7} \(said("keepwarm.max_pings"))") {
                rows([("keepwarm.due_min", "Every", .symbol("clock")), ("keepwarm.max_pings", "At most", .symbol("number")),
                      ("keepwarm.friction_m", "Cold start costs", .symbol("snowflake")),
                      ("keepwarm.compact_margin_pct", "Checkpoint this close to full", .symbol("gauge.high"))])
            }
            if !costs.isEmpty {
                KitFoldSection(title: "Costs", icon: "dollarsign.circle", words: KeepwarmCosts.worth(costs) ?? "last 14 days") {
                    KitCard { KeepwarmCosts(costs: costs) }
                }
            }
            KitFoldSection(title: "Chance you return", icon: "figure.walk.arrival", words: "\(said("keepwarm.band_weight_pct")) from \(said("keepwarm.band_from_hour")) to \(said("keepwarm.band_to_hour"))",
                           gist: .hours(from: Int(knobs["keepwarm.band_from_hour"] ?? 0), to: Int(knobs["keepwarm.band_to_hour"] ?? 0), ease: knobs["keepwarm.band_ease_h"] ?? 0, said: said("keepwarm.band_weight_pct"))) {
                KitCard { KeepwarmChance(knobs: knobs, now: now) }
                rows([("keepwarm.band_weight_pct", "Chance in these hours", .lamp(.caution)), ("keepwarm.band_from_hour", "From", .symbol("arrow.right.to.line")),
                      ("keepwarm.band_to_hour", "Until", .symbol("arrow.left.to.line")), ("keepwarm.band_ease_h", "Soft edges", .symbol("point.bottomleft.forward.to.point.topright.scurvepath"))])
            }
            KitFoldSection(title: "When you leave", icon: "door.left.hand.open", words: said("away.finish").lowercased()) {
                rows([("away.finish", "Own work", .symbol("hammer")), ("away.halt_wakes", "Wakes afterwards", .symbol("bell.slash"))])
            }
        }
    }

    private func rows(_ keys: [(key: String, name: String, mark: KitMark)]) -> some View {
        let found = keys.compactMap { k in item(k.key).map { (item: $0, name: k.name, mark: k.mark) } }
        return KitCard {
            VStack(spacing: 0) {
                ForEach(Array(found.enumerated()), id: \.element.item.key) { i, f in
                    if i > 0 { KitRule() }
                    RuledRow(item: f.item, policy: policy, mark: f.mark, draft: f.name)
                }
            }
        }
    }
}

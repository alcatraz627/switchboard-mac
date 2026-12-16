// KitTiles.swift
// The small pictures a list tab leads with: tiles that count each kind of thing, a track split by
// state, a line of devices, and the next day of runs. Each follows the rows its tab already read.

import SwiftUI

/// One kind of thing on a tab: its icon, how many, and how much of it is up.
struct KitTile: Identifiable {
    let title: String
    let icon: String
    /// The big number; nil draws the name alone.
    var figure: String?
    /// The share that is up, drawn as a filled track; nil draws none.
    var share: Double?
    var lamp: Aspect?
    var on = false
    var help = ""
    var action: (() -> Void)?
    var id: String { title }
}

/// Tiles of equal width, so no kind of thing outweighs another however many rows it has.
struct KitTiles: View {
    let tiles: [KitTile]

    var body: some View {
        // three tiles or more to a row, and never one alone on the last
        let per = tiles.count > 5 ? (tiles.count + 1) / 2 : max(tiles.count, 1)
        VStack(spacing: sc(6)) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: per)), id: \.self) { i in
                HStack(spacing: sc(6)) { ForEach(tiles[i..<min(i + per, tiles.count)]) { Tile(tile: $0) } }
            }
        }
    }

    private struct Tile: View {
        let tile: KitTile
        @State private var hover = false
        @Environment(\.look) private var look
        @Environment(\.lineSpace) private var lineSpace

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: look.radius.card), c = look.line(lineSpace).color
            Button { tile.action?() } label: {
                VStack(spacing: sc(4)) {
                    HStack(spacing: sc(4)) {
                        Image(systemName: tile.icon).font(.sbIcon(11)).foregroundStyle(c)
                        if let f = tile.figure { Text(f).font(PT.figure(tile.share == nil ? 17 : 15)).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText()) }
                        if let l = tile.lamp { KitLamp(aspect: l) }
                    }
                    if let s = tile.share {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(look.trackRail.color.opacity(0.35))
                                Capsule().fill(tile.lamp == .stop ? look.aspect.stop.color : look.aspect.clear.color).frame(width: g.size.width * CGFloat(min(1, max(0, s))))
                            }
                        }
                        .frame(height: 3).padding(.horizontal, sc(9))
                    }
                    Text(tile.title).font(.sb(10.5, weight: tile.on ? .semibold : .regular)).foregroundStyle(tile.on ? .primary : .secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                .padding(.vertical, sc(7)).padding(.horizontal, sc(4)).frame(maxWidth: .infinity)
                .background(shape.fill((hover && tile.action != nil ? look.cardHover : look.boardFill).color))
                .overlay(shape.strokeBorder(tile.on ? c : look.cardLine.color, lineWidth: tile.on ? 1.5 : 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(KitPressStyle())
            .allowsHitTesting(tile.action != nil)
            .onHover { hover = $0 }
            .help(tile.help)
            .keyRow("tile-" + tile.title, RowKeyActions(primary: tile.action), name: tile.title)
            .animation(Motion.fast, value: hover).animation(Motion.slow, value: tile.share)
        }
    }
}

/// A track split into stretches, each as long as its share of the whole, with the counts under it.
struct KitSplit: View {
    struct Part: Identifiable { let name: String, count: Int, aspect: Aspect; var id: String { name } }
    let parts: [Part]
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let total = max(1, parts.reduce(0) { $0 + $1.count })
        KitCard(board: true) {
            VStack(spacing: sc(7)) {
                GeometryReader { g in
                    HStack(spacing: 2) {
                        ForEach(parts.filter { $0.count > 0 }) { p in
                            Rectangle().fill(look.tone(p.aspect).color.opacity(0.75))
                                .frame(width: max(4, (g.size.width - 4) * CGFloat(p.count) / CGFloat(total)))
                        }
                    }
                    .overlay {
                        Canvas { ctx, size in
                            for x in stride(from: CGFloat(6), to: size.width, by: 8) {
                                ctx.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(.black.opacity(scheme == .dark ? 0.28 : 0.16)))
                            }
                            for y in [CGFloat(3), size.height - 4] { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.white.opacity(0.35))) }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                .frame(height: sc(14))
                HStack(spacing: sc(16)) {
                    ForEach(parts) { p in
                        HStack(spacing: sc(5)) {
                            KitLamp(aspect: p.aspect)
                            Text("\(p.count)").font(PT.figure(16)).contentTransition(.numericText())
                            Text(p.name).font(PT.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(sc(11))
        }
        .animation(Motion.slow, value: parts.map(\.count))
    }
}

/// This Mac and what it is joined to: a station per device, lit while it is online, with solid track
/// to the ones let in and a gap before the ones that are not.
struct KitDeviceLine: View {
    struct Device: Identifiable {
        let id: String, name: String, icon: String
        let online: Bool, linked: Bool
        var help = ""
        var action: (() -> Void)?
    }
    let devices: [Device]
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    static func icon(os: String) -> String {
        switch os.lowercased() {
        case let o where o.hasPrefix("mac"): return "laptopcomputer"
        case "ios": return "iphone"
        case "android": return "candybarphone"
        case "windows": return "pc"
        default: return "server.rack"
        }
    }

    var body: some View {
        let c = look.line(lineSpace).color
        KitCard(board: true) {
            HStack(alignment: .top, spacing: 0) {
                station("This Mac", "macbook", c, online: true, linked: true, help: "", action: nil, first: true)
                ForEach(devices.prefix(6)) { d in
                    station(d.name, d.icon, c, online: d.online, linked: d.linked, help: d.help, action: d.action, first: false)
                }
            }
            .padding(.vertical, sc(10)).padding(.horizontal, sc(6))
        }
    }

    private func station(_ name: String, _ icon: String, _ c: Color, online: Bool, linked: Bool, help: String,
                         action: (() -> Void)?, first: Bool) -> some View {
        let last = !first && (devices.prefix(6).last?.name == name)
        return Button { action?() } label: {
            VStack(spacing: sc(5)) {
                ZStack {
                    // the line from the station before, then on to the next
                    HStack(spacing: sc(30)) {
                        track(c, linked).opacity(first ? 0 : 1)
                        track(c, true).opacity(last || devices.isEmpty ? 0 : 1)
                    }
                    Circle().fill(online && linked ? c.opacity(0.22) : .clear).frame(width: si(28), height: si(28))
                    Circle().strokeBorder(linked ? c : look.faint.color.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: linked ? [] : [3, 3]))
                        .frame(width: si(28), height: si(28))
                    Image(systemName: icon).font(.sbIcon(12)).foregroundStyle(online ? AnyShapeStyle(.primary) : AnyShapeStyle(look.faint.color))
                }
                .overlay(alignment: .center) {
                    KitLamp(aspect: online ? .clear : .idle).offset(x: sc(11), y: -sc(11))
                }
                .frame(height: sc(30))
                Text(name).font(.sb(10)).foregroundStyle(online ? .primary : .secondary)
                    // a name of one word shrinks to fit; one of several takes a second line
                    .lineLimit(name.contains(where: { " -".contains($0) }) ? 2 : 1).minimumScaleFactor(0.7).multilineTextAlignment(.center).padding(.horizontal, 1)
                    .frame(height: sc(26), alignment: .top)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle()).allowsHitTesting(action != nil).help(help)
    }

    private func track(_ c: Color, _ solid: Bool) -> some View {
        Capsule().fill(solid ? c.opacity(0.6) : look.faint.color.opacity(0.25)).frame(height: 2).frame(maxWidth: .infinity)
    }
}

/// The day as a clock with midnight on top: daily jobs on the outer ring, weekly, monthly and one-off ones on the
/// inner, and the hourly ones as ticks. A dot is faint when its job does not run in the next 24 hours.
struct KitDayClock: View {
    struct Job: Equatable {
        let name: String, cadence: String, at: Date
        let outer: Bool, hourly: Bool, failing: Bool
        var open: () -> Void = {}
        static func == (a: Job, b: Job) -> Bool {
            a.name == b.name && a.cadence == b.cadence && a.at == b.at && a.outer == b.outer && a.hourly == b.hourly && a.failing == b.failing
        }
    }
    let jobs: [Job]
    let now: Date
    @State private var over: Int?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.colorScheme) private var scheme

    private static let outer = 112.0, inner = 70.0, step = 11.0, side = 304.0

    /// The time of day as a share of the way round, 0 at midnight.
    static func turn(_ d: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60) / 24
    }
    /// How far out each dot stands, so jobs a few minutes apart stay separate: up to three deep on either ring.
    static func places(_ jobs: [Job]) -> [(turn: Double, radius: Double)] {
        var out = jobs.map { (turn: turn($0.at), radius: $0.outer ? outer : inner) }
        for ring in [true, false] {
            let on = jobs.indices.filter { jobs[$0].outer == ring && !jobs[$0].hourly }.sorted { out[$0].turn < out[$1].turn }
            let base = ring ? outer : inner
            var last: [Double] = []
            for i in on {
                var row = 0
                while row < last.count, (out[i].turn - last[row]) * 2 * .pi * base < step { row += 1 }
                row = min(row, 2)
                if row < last.count { last[row] = out[i].turn } else { last.append(out[i].turn) }
                out[i].radius = base + Double(row) * step
            }
        }
        return out
    }
    private func tone(_ t: Tone) -> Color { Color(nsColor: scheme == .dark ? t.dark : t.light) }
    private static func point(_ turn: Double, _ r: Double, _ mid: CGPoint, _ k: CGFloat) -> CGPoint {
        let a = turn * 2 * .pi
        return CGPoint(x: mid.x + CGFloat(r * sin(a)) * k, y: mid.y - CGFloat(r * cos(a)) * k)
    }
    private func soon(_ j: Job) -> Bool { j.at > now && j.at.timeIntervalSince(now) < 86_400 }
    private var next: Job? { jobs.filter { $0.at > now }.min { $0.at < $1.at } }

    var body: some View {
        let side = min(sc(Self.side), max(90, PT.maxHeight - sc(272) - (sw(128) - 128)))
        let places = Self.places(jobs), k = side / Self.side
        let compact = side < sc(205)
        Group {
            VStack(spacing: 0) {
                GeometryReader { g in
                    let mid = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
                    ZStack {
                        Canvas { ctx, _ in draw(&ctx, mid, k, places) }
                            .contentShape(Rectangle())
                            .onContinuousHover { p in
                                var hit: Int?
                                if case .active(let l) = p { hit = nearest(l, mid, k, places) }
                                if over != hit { over = hit }
                            }
                            .onTapGesture { l in if let i = nearest(l, mid, k, places) { jobs[i].open() } }
                        ForEach(0..<8, id: \.self) { h in
                            Text(String(format: "%02d", h * 3)).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
                                .position(Self.point(Double(h) / 8, 144, mid, k))
                        }
                        .allowsHitTesting(false)
                        if compact {
                            if let j = over.flatMap({ jobs.indices.contains($0) ? jobs[$0] : nil }) ?? next {
                                Text(ShapeMac.clock(j.at, now: now)).font(PT.caption).lineLimit(1)
                                    .position(mid).allowsHitTesting(false)
                            }
                        } else { middle.position(mid).allowsHitTesting(false) }
                    }
                }
                .frame(height: side)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(jobs.filter { soon($0) && !$0.hourly }.count) jobs in the next 24 hours")
                .help("Daily outside, weekly inside, faint after 24h")
                if !compact { HStack(spacing: sc(12)) {
                    Text("Outer: daily"); Text("Inner: weekly or less"); Text("Faint: after 24h")
                }
                .font(PT.caption).foregroundStyle(.secondary).frame(height: sc(20)) }
            }
        }
    }

    private func nearest(_ l: CGPoint, _ mid: CGPoint, _ k: CGFloat, _ places: [(turn: Double, radius: Double)]) -> Int? {
        func far(_ i: Int) -> CGFloat { let p = Self.point(places[i].turn, places[i].radius, mid, k); return hypot(p.x - l.x, p.y - l.y) }
        return jobs.indices.filter { !jobs[$0].hourly }.min { far($0) < far($1) }.flatMap { far($0) < 12 * k ? $0 : nil }
    }

    /// The job under the pointer, or the next one.
    private var middle: some View {
        let j = over.flatMap { jobs.indices.contains($0) ? jobs[$0] : nil } ?? next
        return VStack(spacing: 1) {
            if let j {
                Text(over == nil ? "next" : j.cadence).foregroundStyle(.secondary)
                Text(j.at.formatted(date: .omitted, time: .shortened)).font(PT.figure(20)).foregroundStyle(j.failing ? look.word(.stop).color : Color.primary)
                Text(j.name).foregroundStyle(.secondary)
            }
        }
        .font(.sb(10)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center).frame(width: sc(84))
    }

    private func draw(_ ctx: inout GraphicsContext, _ mid: CGPoint, _ k: CGFloat, _ places: [(turn: Double, radius: Double)]) {
        let c = tone(look.line(lineSpace)), bed = tone(look.boardFill), stop = tone(look.aspect.stop)
        func at(_ turn: Double, _ r: Double) -> CGPoint { Self.point(turn, r, mid, k) }
        func spoke(_ turn: Double, _ a: Double, _ b: Double) -> Path { Path { $0.move(to: at(turn, a)); $0.addLine(to: at(turn, b)) } }
        for r in [Self.outer, Self.inner] {
            for f in [-3.0, 3.0] {
                let q = CGFloat(r + f) * k
                ctx.stroke(Path(ellipseIn: CGRect(x: mid.x - q, y: mid.y - q, width: q * 2, height: q * 2)), with: .color(tone(look.trackRail)), lineWidth: 1)
            }
            let n = Int(2 * .pi * r / 8)
            for i in 0..<n { ctx.stroke(spoke(Double(i) / Double(n), r - 5, r + 5), with: .color(tone(look.trackSleeper)), lineWidth: 1.5) }
        }
        // an hourly job is a tick at its minute of every hour, inside the outer ring
        for j in jobs where j.hourly {
            let minute = Self.turn(j.at) * 24
            for h in 0..<24 { ctx.stroke(spoke((Double(h) + minute - minute.rounded(.down)) / 24, Self.outer - 12, Self.outer - 6), with: .color(c.opacity(0.45)), lineWidth: 1.5) }
        }
        ctx.stroke(spoke(Self.turn(now), Self.inner - 8, Self.outer + 30), with: .color(Color.primary.opacity(0.75)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        for (i, j) in jobs.enumerated() where !j.hourly {
            let p = at(places[i].turn, places[i].radius), r: CGFloat = (over == i ? 5.5 : 4) * k, dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            let on = soon(j) || over == i
            // the ring's rails must not show through an empty dot
            ctx.fill(dot, with: .color(Color(nsColor: .windowBackgroundColor)))
            ctx.fill(dot, with: .color(j.failing ? stop.opacity(on ? 1 : 0.5) : over == i ? c : bed))
            ctx.stroke(dot, with: .color((j.failing ? stop : c).opacity(on ? 1 : 0.4)), lineWidth: 2)
        }
    }
}

func probeDayClock() -> [String] {
    func line(_ name: String, _ ok: Bool) -> String { "\(ok ? "ok  " : "FAIL") \(name)" }
    func job(_ h: Int, _ m: Int, outer: Bool = true) -> KitDayClock.Job {
        .init(name: "\(h)", cadence: "", at: Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())!, outer: outer, hourly: false, failing: false)
    }
    // a busy early morning, as the real one is
    let night = KitDayClock.places([job(3, 0), job(3, 15), job(3, 45), job(4, 0), job(4, 15), job(4, 30), job(5, 0)])
    func gap(_ a: (turn: Double, radius: Double), _ b: (turn: Double, radius: Double)) -> Double {
        (a.radius * a.radius + b.radius * b.radius - 2 * a.radius * b.radius * cos((a.turn - b.turn) * 2 * .pi)).squareRoot()
    }
    let closest = night.indices.flatMap { i in night.indices.filter { $0 > i }.map { gap(night[i], night[$0]) } }.min() ?? 0
    let p = KitDayClock.places([job(0, 0), job(6, 0), job(3, 0), job(3, 15), job(3, 30), job(3, 0, outer: false)])
    return [
        line("midnight is at the top of the clock and 06:00 a quarter round", p[0].turn == 0 && p[1].turn == 0.25),
        line("jobs minutes apart stand clear of each other", closest >= 10),
        line("and the two rings never push each other", p[5].radius < p[2].radius && p[1].radius == p[2].radius),
    ]
}

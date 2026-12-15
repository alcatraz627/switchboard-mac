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

/// The next 24 hours of runs: a station for each, a small tick for the ones that come round every hour.
struct KitDayTrack: View {
    struct Run: Equatable { let name: String, at: Date, hourly: Bool, failing: Bool }
    let runs: [Run]
    let now: Date
    @State private var over: Int?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.colorScheme) private var scheme

    private func tone(_ t: Tone) -> Color { Color(nsColor: scheme == .dark ? t.dark : t.light) }
    private func x(_ d: Date, _ w: CGFloat) -> CGFloat { CGFloat(d.timeIntervalSince(now) / 86400) * w }

    var body: some View {
        KitCard(board: true) {
            VStack(spacing: sc(2)) {
                GeometryReader { g in
                    Canvas { ctx, size in draw(&ctx, size) }
                        .contentShape(Rectangle())
                        .onContinuousHover { p in
                            var hit: Int?
                            if case .active(let l) = p {
                                hit = runs.indices.filter { !runs[$0].hourly }.min { abs(x(runs[$0].at, g.size.width) - l.x) < abs(x(runs[$1].at, g.size.width) - l.x) }
                                if let h = hit, abs(x(runs[h].at, g.size.width) - l.x) > 12 { hit = nil }
                            }
                            if over != hit { over = hit }
                        }
                }
                .frame(height: sc(50))
                ZStack {
                    GeometryReader { g in
                        ForEach(hours, id: \.self) { h in
                            Text(String(format: "%02d", Calendar.current.component(.hour, from: h))).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
                                .position(x: x(h, g.size.width), y: sc(7))
                        }
                    }
                    .opacity(over == nil ? 1 : 0)
                    if let o = over, runs.indices.contains(o) {
                        Text("\(runs[o].at.formatted(date: .omitted, time: .shortened))  \(runs[o].name)").font(PT.caption).monospacedDigit()
                            .foregroundStyle(runs[o].failing ? look.word(.stop).color : Color.secondary).lineLimit(1)
                    }
                }
                .frame(height: sc(14))
            }
            .padding(.horizontal, sc(12)).padding(.vertical, sc(8))
        }
    }

    /// Every third hour of the clock inside the day drawn, clear of both ends.
    private var hours: [Date] {
        let cal = Calendar.current
        guard let next = cal.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) else { return [] }
        return (0..<24).compactMap { cal.date(byAdding: .hour, value: $0, to: next) }
            .filter { cal.component(.hour, from: $0) % 3 == 0 && (1200...85200).contains($0.timeIntervalSince(now)) }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let c = tone(look.line(lineSpace)), base = size.height - 7
        for s in stride(from: CGFloat(3), to: size.width, by: 8) {
            ctx.fill(Path(CGRect(x: s, y: base - 4, width: 1.5, height: 10)), with: .color(tone(look.trackSleeper)))
        }
        for y in [base - 2.5, base + 3.5] { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(tone(look.trackRail))) }
        for r in runs where r.hourly {
            ctx.fill(Path(CGRect(x: x(r.at, size.width) - 0.75, y: base - 7, width: 1.5, height: 7)), with: .color(c.opacity(0.45)))
        }
        // runs close together stand one above the other
        var last: [CGFloat] = []
        for (i, r) in runs.enumerated() where !r.hourly {
            let px = x(r.at, size.width)
            var row = 0
            while row < last.count, px - last[row] < 11 { row += 1 }
            if row < 3 { if row < last.count { last[row] = px } else { last.append(px) } }
            let y = base - 12 - CGFloat(min(row, 2)) * 10, big: CGFloat = over == i ? 10 : 8
            let dot = Path(ellipseIn: CGRect(x: px - big / 2, y: y - big / 2, width: big, height: big))
            ctx.fill(Path(CGRect(x: px - 0.5, y: y, width: 1, height: base - y)), with: .color(Color.secondary.opacity(0.5)))
            ctx.fill(dot, with: .color(r.failing ? tone(look.aspect.stop) : over == i ? c : tone(look.boardFill)))
            ctx.stroke(dot, with: .color(r.failing ? tone(look.aspect.stop) : c), lineWidth: 2)
        }
    }
}

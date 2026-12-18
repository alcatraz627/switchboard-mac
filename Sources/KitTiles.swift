// KitTiles.swift
// The small pictures a list tab leads with: a track split by state, a line of devices, and the
// next day of runs. Each follows the rows its tab already read.

import SwiftUI
import Combine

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

/// Only display data crosses between the two pages. A click always uses the current page's row key.
struct WebNode: Identifiable {
    let id: String, name: String, icon: String, help: String
    let linked: Bool, presence: SystemRow.Presence
    var bulb: Bulb?

    init(_ b: Bulb) {
        id = b.id
        name = b.title
        icon = "lightbulb"
        help = "\(name) · Ordered by name, not distance"
        linked = true
        presence = b.reachable ? .online : .unknown
        bulb = b
    }

    init(_ row: SystemRow) {
        id = row.id
        name = row.label
        icon = Self.icon(os: row.phone["os"] as? String ?? "")
        linked = row.phone["linked"] as? Bool ?? (row.word == "Listed")
        presence = row.presence ?? .unknown
        help = ([name, row.word ?? "", row.note, row.tip]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func icon(os: String) -> String {
        switch os.lowercased() {
        case let o where o.hasPrefix("mac"): return "laptopcomputer"
        case "ios": return "iphone"
        case "android": return "candybarphone"
        case "windows": return "pc"
        case "": return "desktopcomputer"
        default: return "server.rack"
        }
    }

    static func devices(_ groups: [SystemGroup]) -> [WebNode] {
        groups.flatMap(\.rows).flatMap { $0.key == "tail-unused" ? $0.children : [$0] }
            .filter { $0.presence != nil && $0.presence != .approval }.map(WebNode.init)
    }
}

/// Where everything on the round picture of this Mac sits, in points at Small. The Mac is in the middle, the
/// bulbs on a small ring around it, and the other devices further out. Lights and the device tabs draw the same
/// picture; the part that is not their subject is a ring of faint dots.
///
/// Each ring is split at twelve and six in name order, with a gap between name families, and names are packed
/// down each side. A name starts beyond every lens on its line, the faint ring included.
struct WebLayout {
    struct Place: Identifiable {
        let node: WebNode
        let point: CGPoint
        let size: CGFloat
        var label = CGRect.zero
        var id: String { node.id }
        var hit: CGRect { CGRect(x: point.x-size/2, y: point.y-size/2, width: size, height: size) }
    }

    let height: CGFloat
    let inner: CGFloat
    /// The faint ring's radius, and nil when there is nothing to put on it.
    let faint: CGFloat?
    /// How much taller than round the outer ring is, when many names need the height.
    let stretch: CGFloat
    var center: CGPoint { CGPoint(x: 200, y: height/2) }
    private(set) var places = [Place]()

    /// "Desk lamp 2" and "Desk strip" are one family: the first word, without its digits.
    static func family(_ name: String) -> String {
        String(name.lowercased().drop { !$0.isLetter }.prefix { $0.isLetter })
    }

    /// The angle of each node down one side, from twelve to six, with half a place between families.
    /// Names that share nothing are spaced evenly.
    static func angles(_ side: [WebNode], families: [String: Int]) -> (at: [CGFloat], step: CGFloat) {
        var slot: CGFloat = 0, slots = [CGFloat]()
        for (i, n) in side.enumerated() {
            if i > 0 {
                let a = family(side[i-1].name), b = family(n.name)
                slot += a != b && max(families[a] ?? 1, families[b] ?? 1) > 1 ? 1.5 : 1
            }
            slots.append(slot)
        }
        let step = .pi / (slot + 1)
        return (slots.map { ($0 + 0.5) * step }, step)
    }

    /// A small push in or out that belongs to the node, so it is the same on every launch and scan.
    static func offset(_ id: String, _ most: Int) -> CGFloat {
        CGFloat(id.utf8.reduce(7) { ($0*31 + Int($1)) % 9973 } % (2*most + 1) - most)
    }

    init(_ nodes: [WebNode], faintCount: Int = 0) {
        let bulbs = nodes.first?.bulb != nil
        let sorted = nodes.sorted { a, b in
            a.name == b.name ? a.id < b.id : a.name < b.name
        }
        let close = sorted.filter(\.linked), far = sorted.filter { !$0.linked }
        let ring: CGFloat = bulbs ? (nodes.count <= 6 ? 62 : nodes.count <= 8 ? 74 : 102)
            : min(84, 61 + CGFloat(max(0, close.count-6))*2)
        let outer: CGFloat = nodes.count <= 10 ? ring + 42 : 116
        inner = ring
        faint = faintCount == 0 ? nil : bulbs ? ring + 28 : 38
        let reach: CGFloat = bulbs ? ring + (faint == nil ? 26 : 34) : far.isEmpty ? ring + 20 : outer + 18
        height = nodes.isEmpty ? 84 : max(reach*2, CGFloat((nodes.count+2)/2)*21+18)
        stretch = max(0, height/2 - reach)
        let origin = center
        let families = Dictionary(sorted.map { (Self.family($0.name), 1) }, uniquingKeysWith: +)
        for (nodes, rx, lens) in [(close, ring, bulbs ? 36 : 28), (far, outer, 22)] as [([WebNode], CGFloat, CGFloat)] where !nodes.isEmpty {
            let ry = bulbs ? rx : rx + stretch * (nodes[0].linked ? 0.72 : 1)
            let half = (nodes.count+1)/2
            let sides = [(CGFloat(1), Array(nodes[..<half])), (CGFloat(-1), Array(nodes[half...].reversed()))].filter { !$0.1.isEmpty }
            let spread = sides.map { Self.angles($0.1, families: families) }
            let most = bulbs ? 4 : outer-ring < 42 ? 2 : 3
            let size = min(lens, 2 * (rx-CGFloat(most)) * sin((spread.map(\.step).min() ?? .pi)/2) * 0.67)
            for ((side, row), angles) in zip(sides, spread) {
                for (node, a) in zip(row, angles.at) {
                    let offset = Self.offset(node.id, most)
                    let p = CGPoint(x: origin.x + side * (rx+offset) * sin(a), y: origin.y - (ry+offset) * cos(a))
                    places.append(Place(node: node, point: p, size: size))
                }
            }
        }
        for right in [false,true] {
            let indices = places.indices.filter { (places[$0].point.x > origin.x) == right }
                .sorted { places[$0].point.y < places[$1].point.y }
            var next: CGFloat = 11
            for (rank, i) in indices.enumerated() {
                let p = places[i]
                let last = height-11-CGFloat(indices.count-rank-1)*21
                let y = min(last, max(next, p.point.y))
                next = y+21
                var edge = max(32, abs(p.point.x-origin.x)+p.size/2)
                for j in indices where abs(places[j].point.y-y) < places[j].size/2+10 {
                    edge = max(edge, abs(places[j].point.x-origin.x)+places[j].size/2)
                }
                if bulbs, let faint, abs(y-origin.y) < faint { edge = max(edge, sqrt(faint*faint - (y-origin.y)*(y-origin.y)) + 4) }
                edge += 6
                places[i].label = CGRect(x: right ? origin.x+edge : 2, y: y-9, width: 198-edge, height: 18)
            }
        }
    }
}

/// Where a picture is drawn as if the pointer rested on it: `--snapshot … --point <row id>` for a ring or the clock,
/// `--point-at <0 to 1>` for a share of the way along a chart.
enum PicturePoint {
    private static func word(_ flag: String) -> String? {
        let a = CommandLine.arguments
        return a.firstIndex(of: flag).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil }
    }
    static let row = word("--point")
    static let share = word("--point-at").flatMap(Double.init)
}

/// The row a picture and its list both light: pointing at one shows the other.
private struct PointedRowKey: EnvironmentKey { static let defaultValue = Binding<String?>.constant(nil) }
extension EnvironmentValues {
    var pointedRow: Binding<String?> {
        get { self[PointedRowKey.self] }
        set { self[PointedRowKey.self] = newValue }
    }
}

struct DeviceWeb: View {
    let tab: String, nodes: [WebNode]
    var lights: LightsStore?
    var store: PolicyStore?
    var approval = false
    /// How many of the other kind to show as faint dots: devices around the bulbs, or bulbs around the Mac. Each
    /// picture leaves its count for the other, since only one of them is read at a time.
    private var faintCount: Int { AppDefaults.store.integer(forKey: Self.countKey(bulbs: lights == nil)) }
    private static func countKey(bulbs: Bool) -> String { "switchboard.ring." + (bulbs ? "bulbs" : "devices") }
    private func leaveCount() {
        let key = Self.countKey(bulbs: lights != nil)
        // A picture drawn by a check holds stand-ins, so it leaves nothing.
        if !Front.quiet, !nodes.isEmpty, AppDefaults.store.integer(forKey: key) != nodes.count { AppDefaults.store.set(nodes.count, forKey: key) }
    }
    @Environment(\.pointedRow) private var pointed
    @Environment(\.arrival) private var arrival
    @Environment(\.look) private var look
    @State private var previous: WebLayout?
    @State private var last = [WebNode]()
    @State private var progress: Double = 1

    var body: some View {
        let layout = WebLayout(nodes, faintCount: faintCount)
        let ids = nodes.map(\.id)
        let selected = pointed.wrappedValue
        GeometryReader { g in
            let scale = min(g.size.width / 400, g.size.height / layout.height)
            ZStack(alignment: .topLeading) {
                if lights != nil || layout.places.contains(where: { $0.node.linked }) {
                    track(layout, scale: scale)
                        .position(x: 200*scale, y: layout.center.y*scale)
                }
                Morph([progress]) { ctx, _, values in
                    ctx.scaleBy(x: scale, y: scale)
                    draw(&ctx, layout, selected, values.first ?? 1)
                }
                ForEach(layout.places) { place in
                    target(place)
                        .frame(width: place.size*scale, height: place.size*scale)
                        .position(x: place.point.x*scale, y: place.point.y*scale)
                        .transition(Motion.reduced ? .identity : .opacity.combined(with: .scale(scale: 0.6)))
                }
                if approval {
                    Button { go("tail-state", section: "Checks") } label: {
                        Color.clear.frame(width: 52*scale, height: 52*scale).contentShape(Rectangle())
                    }.buttonStyle(.plain).footerTip("This Mac needs approval")
                        .accessibilityLabel("This Mac needs approval")
                        .position(x: 200*scale, y: layout.center.y*scale)
                }
            }
            .frame(width: 400*scale, height: layout.height*scale)
            .position(x: g.size.width/2, y: g.size.height/2)
            .animation(Motion.slow, value: ids)
        }
        .frame(height: sw(layout.height))
        .onAppear { last = nodes; leaveCount() }
        // A device or bulb that joins grows in, one that goes fades out, and the rest slide over once.
        .onChange(of: ids) { _, _ in
            let before = last
            last = nodes
            leaveCount()
            if !before.isEmpty { morph(from: WebLayout(before, faintCount: faintCount)) }
        }
        .onReceive(arrival?.webArrival ?? PassthroughSubject<String, Never>()) { from in
            pointed.wrappedValue = nil
            guard let store, !Motion.reduced, from != tab, ["remote","tailscale"].contains(from) else { return }
            let other = WebNode.devices(from == "remote" ? store.remoteGroups : store.tailscaleGroups)
            guard !other.isEmpty else { return }
            morph(from: WebLayout(other, faintCount: faintCount))
        }
    }

    private func morph(from old: WebLayout) {
        guard !Motion.reduced else { return }
        previous = old
        progress = 0
        DispatchQueue.main.async { withAnimation(Motion.slow) { progress = 1 } }
    }

    private func go(_ id: String, section: String) {
        FoldMemory.shared.reveal(FoldMemory.key(tab, section))
        arrival?.finish()
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.fastTime) { Reveal.shared.show(id) }
    }

    /// The track sits behind the animated drawing. Its soft edge is a stack of static strokes.
    private func track(_ layout: WebLayout, scale: CGFloat) -> some View {
        let line = look.line("around").color
        let radius = layout.inner
        let ry = radius + (lights != nil ? 0 : layout.stretch*0.72)
        return ZStack {
            if lights != nil {
                Ellipse().stroke(line.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [2,4]))
            } else {
                Ellipse().stroke(line.opacity(0.04), lineWidth: 22*scale)
                Ellipse().stroke(line.opacity(0.07), lineWidth: 12*scale)
                Ellipse().stroke(line.opacity(0.12), lineWidth: 6*scale)
                Ellipse().stroke(line.opacity(0.56), lineWidth: scale)
            }
        }.frame(width: 2*radius*scale, height: 2*ry*scale)
    }

    @ViewBuilder private func target(_ place: WebLayout.Place) -> some View {
        let node = place.node
        if let b = node.bulb, let lights {
            BulbLevel(bulb: b, lights: lights, name: b.title, key: "web-" + b.mac, map: true)
                .frame(width: sc(36), height: sc(36))
                .scaleEffect(min(1, place.size/36))
                .allowsHitTesting(b.reachable && !lights.busy.contains(b.mac))
        } else {
            Button { go(node.id, section: tab == "remote" ? "Hosts" : "Devices") } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(node.help).accessibilityLabel(node.help)
            .onHover { inside in
                if inside { pointed.wrappedValue = node.id }
                else if pointed.wrappedValue == node.id { pointed.wrappedValue = nil }
            }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ layout: WebLayout, _ selected: String?, _ progress: Double) {
        let line = look.line("around").color
        let origin = layout.center
        let lamps = lights != nil
        let old = progress < 1 ? previous : nil
        let t = old == nil ? 1 : CGFloat(progress)
        func circle(_ p: CGPoint, _ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: p.x-radius, y: p.y-radius, width: radius*2, height: radius*2))
        }
        func link(_ a: CGPoint, _ b: CGPoint, _ color: Color, width: CGFloat = 1, dashed: Bool = false) {
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, dash: dashed ? [3,4] : []))
        }
        func symbol(_ icon: String, _ point: CGPoint, _ size: CGFloat, _ color: Color) {
            ctx.draw(Text(Image(systemName: icon)).font(.system(size: size, weight: .medium)).foregroundColor(color), at: point)
        }

        func label(_ p: WebLayout.Place, _ alpha: Double) {
            guard alpha > 0 else { return }
            let right = p.point.x > origin.x, rect = p.label
            let end = CGPoint(x: right ? rect.minX : rect.maxX, y: rect.midY)
            let hot = p.id == selected
            if abs(end.x-p.point.x) > p.size/2+10 || abs(end.y-p.point.y) > 5 {
                let start = CGPoint(x: p.point.x + (right ? 1 : -1) * p.size/2, y: p.point.y)
                link(start, end, line.opacity((hot ? 0.9 : 0.35)*alpha), width: 0.75)
            }
            let font = NSFont.systemFont(ofSize: 11, weight: .medium)
            var name = p.node.name.replacingOccurrences(of: "\n", with: " ")
            if (name as NSString).size(withAttributes: [.font:font]).width > rect.width-2 {
                name = String(name.prefix(16))
                while !name.isEmpty && ((name+"…") as NSString).size(withAttributes: [.font:font]).width > rect.width-2 {
                    name.removeLast()
                }
                name += "…"
            }
            let ink: Color = hot ? line : p.node.linked && p.node.presence == .online ? .primary : .secondary
            var clipped = ctx
            clipped.clip(to: Path(rect))
            clipped.draw(Text(name).font(.system(size: 11, weight: .medium)).foregroundColor(ink.opacity(alpha)),
                         at: end, anchor: right ? .leading : .trailing)
        }

        if let r = layout.faint {
            ctx.stroke(circle(origin, r), with: .color(look.faint.color.opacity(0.35)), style: StrokeStyle(lineWidth: 0.75, dash: [2,4]))
            for i in 0..<min(faintCount, 24) {
                let a = (Double(i)+0.5) * 2 * .pi / Double(min(faintCount, 24))
                let p = CGPoint(x: origin.x + r*sin(a), y: origin.y - r*cos(a))
                ctx.fill(circle(p, 3.5), with: .color(Color(nsColor:.windowBackgroundColor)))
                ctx.fill(circle(p, 2.5), with: .color(look.faint.color.opacity(0.6)))
            }
        }
        // The two pictures can differ in height, so the old one is drawn around the same centre.
        let lift = old.map { origin.y - $0.center.y } ?? 0
        var marks = [(WebLayout.Place, CGPoint, Double)]()
        if let old {
            // The feeds have different IDs. Never associate two ambiguous names or reuse an action.
            let from = Dictionary(grouping: old.places, by: { $0.node.name.lowercased() })
            let to = Dictionary(grouping: layout.places, by: { $0.node.name.lowercased() })
            for p in old.places {
                let k = p.node.name.lowercased()
                if from[k]?.count != 1 || to[k]?.count != 1 { marks.append((p,CGPoint(x: p.point.x, y: p.point.y+lift),1-progress)) }
                label(p, max(0,1-progress*4))
            }
            for p in layout.places {
                let k = p.node.name.lowercased()
                if let a = from[k], a.count == 1, to[k]?.count == 1 {
                    let q = CGPoint(x: a[0].point.x, y: a[0].point.y+lift)
                    marks.append((p,CGPoint(x: q.x+(p.point.x-q.x)*t, y: q.y+(p.point.y-q.y)*t),1))
                } else { marks.append((p,p.point,progress)) }
            }
        } else { marks = layout.places.map { ($0,$0.point,1) } }
        for p in layout.places { label(p, max(0,progress*4-3)) }
        if !lamps {
            for (p,q,a) in marks {
                let hot = selected == p.id
                link(origin, q, line.opacity(a * (hot ? 1 : p.node.linked ? 0.58 : 0.42)), width: hot ? 2 : 1, dashed: !p.node.linked && !hot)
            }
            for (p,q,a) in marks {
                let n = p.node, hot = selected == p.id
                let r = p.size/2-1
                let color = hot || n.linked ? line : look.aspect.idle.color
                ctx.fill(circle(q,r), with: .color(Color(nsColor:.windowBackgroundColor).opacity(a)))
                ctx.fill(circle(q,r), with: .color(color.opacity((hot ? 0.33 : n.linked ? 0.14 : 0.05)*a)))
                ctx.stroke(circle(q,r), with: .color(color.opacity(a)), lineWidth: hot ? 2.5 : 1)
                symbol(n.icon,q,r*0.92,Color.primary.opacity(a * (hot || n.linked ? 0.92 : 0.57)))
                let dot = CGPoint(x:q.x+r*0.76, y:q.y-r*0.76)
                ctx.fill(circle(dot,5), with: .color(Color(nsColor:.windowBackgroundColor).opacity(a)))
                switch n.presence {
                case .online: ctx.fill(circle(dot,3.8), with: .color(look.aspect.clear.color.opacity(a)))
                case .away: ctx.stroke(circle(dot,3.2), with: .color(look.aspect.idle.color.opacity(a)), lineWidth: 1.6)
                case .unknown: symbol("questionmark.circle.fill",dot,9,.secondary.opacity(a))
                case .expired: symbol("exclamationmark.circle.fill",dot,9,look.aspect.caution.color.opacity(a))
                case .invited, .approval: symbol("hourglass.circle.fill",dot,10,look.aspect.caution.color.opacity(a))
                }
            }
        }
        ctx.fill(circle(origin,25), with: .color(Color(nsColor:.windowBackgroundColor)))
        ctx.fill(circle(origin,25), with: .color(line.opacity(0.12)))
        ctx.stroke(circle(origin,25), with: .color(line.opacity(0.8)), lineWidth: 1.5)
        symbol("laptopcomputer", CGPoint(x:200,y:origin.y-5), 20, .primary)
        ctx.draw(Text("This Mac").font(.system(size:9,weight:.medium)), at: CGPoint(x:200,y:origin.y+10))
        if approval { symbol("person.crop.circle.badge.clock", CGPoint(x:226,y:origin.y-20), 18, look.word(.caution).color) }
    }
}

struct BulbLens: View {
    let bulb: Bulb, level: Double, lit: Bool
    @Environment(\.look) private var look
    var body: some View {
        let c = BulbLine.color(bulb)
        ZStack {
            if lit {
                Circle().fill(RadialGradient(colors: [c.opacity(0.35+level/160),c.opacity(0)],
                                             center: .center, startRadius: 8, endRadius: 26))
                    .frame(width: sc(52), height: sc(52))
            }
            Circle().fill(Color(nsColor: .windowBackgroundColor))
                .overlay(Circle().fill(lit ? c.opacity(0.42+level/180) : look.boardFill.color))
                .overlay(Circle().strokeBorder(look.faint.color.opacity(0.7),
                        style: StrokeStyle(lineWidth: 1, dash: bulb.reachable ? [] : [3,3])))
                .frame(width: sc(32), height: sc(32))
            if lit {
                Text("\(Int(level))%").font(.sb(10, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.78).frame(width: sc(30))
                    .foregroundStyle(ink)
            } else {
                Image(systemName: bulb.reachable ? "lightbulb" : "wifi.slash").font(.sbIcon(13)).foregroundStyle(.secondary)
            }
        }
        .frame(width: sc(36), height: sc(36))
    }

    private var ink: Color {
        if let c = bulb.rgb, 299*c.r+587*c.g+114*c.b < 125000 { return .white }
        return .black
    }
}

/// The day as a clock with midnight on top: daily jobs on the outer ring, weekly, monthly and one-off ones on the
/// inner, and the hourly ones as ticks. A dot is faint when its job does not run in the next 24 hours.
struct KitDayClock: View {
    struct Job: Equatable {
        let name: String, cadence: String, at: Date
        let outer: Bool, hourly: Bool, failing: Bool
        /// The list row this job is, so the two light together.
        var row = ""
        var open: () -> Void = {}
        static func == (a: Job, b: Job) -> Bool {
            a.name == b.name && a.cadence == b.cadence && a.at == b.at && a.outer == b.outer && a.hourly == b.hourly && a.failing == b.failing
        }
    }
    let jobs: [Job]
    let now: Date
    @State private var spot: Int?
    @Environment(\.pointedRow) private var pointed
    /// The job under the pointer, here or in the list below.
    private var over: Int? { spot ?? pointed.wrappedValue.flatMap { id in jobs.firstIndex { !$0.row.isEmpty && $0.row == id } } }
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
                                if spot != hit {
                                    let was = spot.flatMap { jobs.indices.contains($0) ? jobs[$0].row : nil }
                                    spot = hit
                                    if let hit { pointed.wrappedValue = jobs[hit].row }
                                    else if pointed.wrappedValue == was { pointed.wrappedValue = nil }
                                }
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
                .font(PT.caption).foregroundStyle(.secondary).frame(height: PT.band) }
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

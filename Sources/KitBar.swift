import SwiftUI

// ── KitBar: how full a limit is, and where it acts ───────────────────────────
// A pressure gauge: coloured liquid rising in a glass tube, held in a black steel cage, with a
// signal post standing at every threshold that acts on it and the big plain number beside it.
// The straight meter and the curved one are painted by the same `Tube`, so they cannot drift
// apart. Colours come from `Look`; the liquid is the only moving part.

/// One threshold on a bar: where it is, what its lamp says, and what it is called.
struct KitPost: Identifiable {
    let pct: Int
    let aspect: Aspect
    /// A held-back threshold (a stand-down) draws a ring instead of a lit lamp.
    var hold = false
    let name: String
    var id: String { name + "\(pct)" }
}

enum KitBarSize {
    case regular, small, strip
    var track: CGFloat {
        switch self {
        case .regular: return 14
        case .small: return 10
        case .strip: return 8
        }
    }
}

private extension Tone {
    /// The value for a scheme, resolved now: a `Canvas` draws outside the view tree's
    /// appearance, so it is handed plain colours.
    func resolved(_ scheme: ColorScheme) -> Color { Color(nsColor: scheme == .dark ? dark : light) }
}

/// One meter: how full, in which colour, and where the liquid turns yellow and then red.
/// Without limits it keeps its own colour to the end.
struct KitRing { var pct: Int; var hue: Look.Hue; var warn: Int?; var danger: Int?; var posts: [KitPost] = [] }

/// The materials of a meter, the same for a straight tube and a bent one. Distances run across the tube
/// from 0 (the bottom, or the inside of a bend) to 1.
private struct Tube {
    let width: CGFloat
    let glass, steel, edge: Color
    /// The liquid's colours in strands side by side, each turning a little before or after its neighbour,
    /// so two zones run into each other like a weave and never meet in a line. Locations are percentages.
    let strands: [[(Double, Color)]]

    init(_ ring: KitRing, width: CGFloat, look: Look, scheme: ColorScheme) {
        self.width = width
        glass = look.tube.glass.resolved(scheme); steel = look.tube.steel.resolved(scheme); edge = look.tube.edge.resolved(scheme)
        let own = ring.hue.from.resolved(scheme), far = ring.hue.to.resolved(scheme)
        guard let w = ring.warn, let d = ring.danger else { strands = [[(0, own), (100, far)]]; return }
        let warn = Double(min(max(w, 1), 100)), danger = max(Double(min(d, 100)), warn)
        let yellow = look.rings.warn.resolved(scheme), red = look.tone(.stop).resolved(scheme)
        // by way of where the liquid began: blue straight to yellow would pass through grey
        let lime = own.mix(with: yellow, by: 0.5), ember = yellow.mix(with: red, by: 0.5)
        let reach = min(5, max(danger - warn, 4) / 3)
        strands = (0..<(width > 12 ? 6 : 4)).map { i in
            let shift = i.isMultiple(of: 2) ? -reach * 0.55 : reach * 0.55
            var last = 0.0
            return [(0, own), (warn - 2.2 * reach, far), (warn - 0.8 * reach, lime), (warn + 0.6 * reach, yellow),
                    (danger - 1.2 * reach, yellow), (danger - 0.2 * reach, ember), (danger + 0.8 * reach, red)].enumerated().map { n, m in
                last = n == 0 ? 0 : max(last, m.0 + shift)
                return (last, m.1)
            }
        }
    }

    /// Each strand's colours along a gradient in which `full` percent is the whole length.
    func gradient(_ strand: Int, full: Double) -> Gradient {
        var stops = strands[strand].map { Gradient.Stop(color: $0.1, location: min($0.0 / full, 1)) }
        // a bend is half of the turn its gradient covers; the unseen half returns to the start, so the foot has no seam
        if full > 100, let first = strands[strand].first, let last = strands[strand].last {
            stops += [.init(color: last.1, location: 0.75), .init(color: first.1, location: 0.75), .init(color: first.1, location: 1)]
        }
        return Gradient(stops: stops)
    }

    /// The roundness of the glass: dark where it turns away, one soft highlight where the light falls.
    static let round = Gradient(stops: [.init(color: .black.opacity(0.46), location: 0), .init(color: .black.opacity(0.10), location: 0.24),
                                        .init(color: .clear, location: 0.48), .init(color: .white.opacity(0.20), location: 0.64),
                                        .init(color: .white.opacity(0.42), location: 0.72), .init(color: .white.opacity(0.10), location: 0.80),
                                        .init(color: .black.opacity(0.10), location: 0.88), .init(color: .black.opacity(0.40), location: 1)])
    var big: Bool { width > 12 }
    /// The bars of the cage: how thick, and about how far apart.
    var bar: CGFloat { big ? 2.4 : 1.8 }
    var gap: CGFloat { big ? 15 : 12 }
    var rail: CGFloat { big ? 2.2 : 1.6 }
}

/// A straight tube. A `Canvas` redraws only with its final value, so this wrapper hands the
/// in-between percentages to it: that is what lets the liquid slide instead of snap.
private struct StraightTube: View, Animatable {
    var pct: Double
    let tube: Tube

    var animatableData: Double {
        get { pct }
        set { pct = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let h = size.height, shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3)
            var inside = ctx
            inside.clip(to: shape)
            inside.fill(shape, with: .color(tube.glass))
            let p = min(max(pct, 0), 100)
            let end = p > 0 ? max(3, size.width * p / 100) : 0
            if end > 0 {
                let n = tube.strands.count, lane = h / CGFloat(n)
                for i in 0..<n {
                    inside.fill(Path(CGRect(x: 0, y: CGFloat(i) * lane, width: end, height: lane + 0.5)),
                                with: .linearGradient(tube.gradient(i, full: 100), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
                }
                inside.fill(Path(CGRect(x: end - 2, y: 0, width: 2, height: h)), with: .color(.white.opacity(0.8)))
            }
            inside.fill(shape, with: .linearGradient(Tube.round, startPoint: CGPoint(x: 0, y: h), endPoint: .zero))
            let n = max(3, Int(size.width / tube.gap))
            for i in 1..<n {
                let x = size.width * CGFloat(i) / CGFloat(n)
                inside.fill(Path(CGRect(x: x - tube.bar / 2, y: 0, width: tube.bar, height: h)), with: .color(tube.steel))
                inside.fill(Path(CGRect(x: x - tube.bar / 2, y: 0, width: 0.6, height: h)), with: .color(tube.edge))
            }
            ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: tube.rail / 2, dy: tube.rail / 2), cornerRadius: 3),
                       with: .color(tube.steel), lineWidth: tube.rail)
            ctx.fill(Path(CGRect(x: 3, y: 0, width: size.width - 6, height: 0.6)), with: .color(tube.edge))
        }
        .frame(height: tube.width)
    }
}

/// A straight meter: a tube that fills to the ring's reading, with a signal post at each of its thresholds.
struct KitWeekBar: View {
    let ring: KitRing
    var size: KitBarSize = .regular
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    private var posts: [KitPost] { ring.posts }
    private var lamp: CGFloat { si(9) }
    // a bar with no posts needs no room for masts and numbers
    private var top: CGFloat { posts.isEmpty ? 0 : sc(12) }
    private var bottom: CGFloat { posts.isEmpty ? 0 : sc(12) }
    private var track: CGFloat { sc(size.track) }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                StraightTube(pct: Double(min(max(ring.pct, 0), 100)), tube: Tube(ring, width: track, look: look, scheme: scheme))
                    .offset(y: top)
                    .animation(Motion.slow, value: ring.pct)
                ForEach(posts) { post in
                    let x = g.size.width * CGFloat(min(max(post.pct, 0), 100)) / 100
                    postView(post).frame(width: sc(26)).offset(x: x - sc(13))
                }
            }
        }
        .frame(height: top + track + bottom)
    }

    /// The lamp on its mast, and the number under the track.
    private func postView(_ post: KitPost) -> some View {
        ZStack(alignment: .top) {
            Rectangle().fill(Color.secondary).frame(width: 1, height: top + 3 - lamp).offset(y: lamp)
            KitLamp(aspect: post.aspect, hold: post.hold)
            Text("\(post.pct)").font(.sb(10, weight: .semibold)).monospacedDigit()
                .foregroundStyle(look.faint.color).offset(y: top + track + 1)
        }
        .frame(height: top + track + bottom, alignment: .top)
        .contentShape(Rectangle())
        .help("\(post.name) at \(post.pct)%")
    }
}

// ── KitGauge: the same tube, bent into an arc ───────────────────────────────

/// A bent tube and how far along it the liquid has come. The colour belongs to the place on the tube and not
/// to the reading, so what is filled already keeps its colour as the rest turns yellow and red.
private struct BentTube: View, Animatable {
    var pct: Double
    let radius: CGFloat
    let tube: Tube

    var animatableData: Double {
        get { pct }
        set { pct = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height), w = tube.width, low = radius - w / 2, high = radius + w / 2
            func arc(_ r: CGFloat, _ to: Double = 1) -> Path {
                Path { $0.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(180 + 180 * to), clockwise: false) }
            }
            /// A straight piece across the tube, `shift` points further along it.
            func across(_ a: Double, _ shift: CGFloat = 0) -> Path {
                let b = a + Double(shift / radius)
                return Path { $0.move(to: CGPoint(x: c.x - low * cos(b), y: c.y - low * sin(b)))
                              $0.addLine(to: CGPoint(x: c.x - high * cos(b), y: c.y - high * sin(b))) }
            }
            ctx.stroke(arc(radius), with: .color(tube.glass), style: StrokeStyle(lineWidth: w))
            let p = min(max(pct, 0), 100) / 100
            if p > 0 {
                let n = tube.strands.count, lane = w / CGFloat(n)
                for i in 0..<n {
                    ctx.stroke(arc(low + (CGFloat(i) + 0.5) * lane, p), with: .conicGradient(tube.gradient(i, full: 200), center: c, angle: .degrees(180)),
                               style: StrokeStyle(lineWidth: lane + 0.5))
                }
                ctx.stroke(across(.pi * p, -1), with: .color(.white.opacity(0.8)), lineWidth: 2)
            }
            ctx.stroke(arc(radius), with: .radialGradient(Tube.round, center: c, startRadius: low, endRadius: high), style: StrokeStyle(lineWidth: w))
            let n = max(6, Int(.pi * radius / tube.gap))
            for i in 1..<n {
                let a = Double.pi * Double(i) / Double(n)
                ctx.stroke(across(a), with: .color(tube.steel), lineWidth: tube.bar)
                ctx.stroke(across(a, -tube.bar / 2), with: .color(tube.edge), lineWidth: 0.6)
            }
            for r in [low, high] { ctx.stroke(arc(r), with: .color(tube.steel), lineWidth: tube.rail) }
            ctx.stroke(arc(high + tube.rail / 2 - 0.3), with: .color(tube.edge), lineWidth: 0.6)
            // the collars that hold the glass at each end
            for x in [c.x - radius, c.x + radius] {
                let collar = CGRect(x: x - w / 2 - 2, y: c.y - 4, width: w + 4, height: 4)
                ctx.fill(Path(roundedRect: collar, cornerRadius: 1), with: .color(tube.steel))
                ctx.fill(Path(CGRect(x: collar.minX + 1, y: collar.minY, width: collar.width - 2, height: 0.6)), with: .color(tube.edge))
            }
        }
    }
}

/// How full a model family is: the week on the outer track, thinner tracks inside it for the limits that stand
/// beside the week, a signal post at each of the week's thresholds, and the week's figure in the middle.
/// Claude and Codex both draw this one view.
struct KitGauge<Caption: View>: View {
    let outer: KitRing
    /// From the outside in. There is room for two.
    var inner: [KitRing]
    let caption: Caption
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    init(outer: KitRing, inner: [KitRing] = [], @ViewBuilder caption: () -> Caption) {
        self.outer = outer; self.inner = inner; self.caption = caption()
    }

    private var radius: CGFloat { sc(104) }
    private var width: CGFloat { sc(17) }
    /// Room outside the track for the posts and their numbers.
    private var room: CGFloat { sc(30) }

    var body: some View {
        let h = radius + width / 2 + room
        ZStack(alignment: .bottom) {
            arc(outer, radius, width)
            ForEach(Array(inner.prefix(2).enumerated()), id: \.offset) { i, t in
                arc(t, radius - width - sc(9) - CGFloat(i) * sc(14), sc(9))
            }
            ForEach(posts) { post($0, h) }
            VStack(spacing: 0) {
                KitFigure(pct: outer.pct, size: 40)
                caption
            }
            .padding(.bottom, -sc(4))
        }
        .frame(width: 2 * (radius + width / 2 + room), height: h)
        .padding(.bottom, sc(10))
        .frame(maxWidth: .infinity)
    }

    private func arc(_ t: KitRing, _ r: CGFloat, _ w: CGFloat) -> some View {
        BentTube(pct: Double(t.pct), radius: r, tube: Tube(t, width: w, look: look, scheme: scheme))
            .animation(Motion.slow, value: t.pct)
    }

    /// Two posts closer than a lamp's width would cover each other, so one at the same number stands alone.
    private var posts: [KitPost] {
        outer.posts.reduce(into: []) { out, p in if !out.contains(where: { $0.pct == p.pct }) { out.append(p) } }
    }

    /// A mast standing out from the track, its lamp at the end and its number beyond.
    private func post(_ p: KitPost, _ h: CGFloat) -> some View {
        let a = Double.pi * Double(min(max(p.pct, 0), 100)) / 100
        let cx = radius + width / 2 + room
        func at(_ r: CGFloat) -> CGPoint { CGPoint(x: cx - r * cos(a), y: h - r * sin(a)) }
        let lamp = at(radius + width / 2 + sc(9)), word = at(radius + width / 2 + sc(22))
        return ZStack {
            Path { $0.move(to: at(radius + width / 2 - 3)); $0.addLine(to: lamp) }.stroke(Color.secondary, lineWidth: 1)
            KitLamp(aspect: p.aspect, hold: p.hold).position(lamp).help("\(p.name) at \(p.pct)%")
            Text("\(p.pct)").font(.sb(10, weight: .semibold)).monospacedDigit().foregroundStyle(look.faint.color).position(word)
        }
        .animation(Motion.fast, value: p.pct)
    }
}

/// Names a gauge ring in a legend by the ring's own colour.
struct KitRingMark: View {
    let hue: Look.Hue

    var body: some View {
        Circle().fill(LinearGradient(colors: [hue.from.color, hue.to.color], startPoint: .leading, endPoint: .trailing))
            .frame(width: si(9), height: si(9))
    }
}

/// The number a bar stands for, large and narrow so it reads at a glance.
/// It counts up and down when the reading changes.
struct KitFigure: View {
    let pct: Int
    var size: CGFloat = 22

    var body: some View {
        Text("\(pct)%").font(PT.figure(size))
            .contentTransition(.numericText())
            .animation(Motion.fast, value: pct)
    }
}

/// A count on split-flap tiles: one dark tile per digit with a hairline across the middle,
/// the way a station board shows how many are waiting.
struct KitFlap: View {
    let value: Int
    var size: CGFloat = 26
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(String(max(0, value)).enumerated()), id: \.offset) { _, digit in
                Text(String(digit)).font(PT.figure(size)).foregroundStyle(look.inkFlapText.color)
                    .frame(width: sc(size * 0.82), height: sc(size * 1.2))
                    .background(RoundedRectangle(cornerRadius: 4).fill(look.inkFlap.color))
                    .overlay { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1) }
            }
        }
        .contentTransition(.numericText())
        .animation(Motion.fast, value: value)
    }
}

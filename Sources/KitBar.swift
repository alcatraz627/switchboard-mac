import SwiftUI

// ── KitBar: how full a limit is, and where it acts ───────────────────────────
// A length of railway track that fills as a window is used up, with a signal post
// standing at every threshold that acts on it, and the big plain number beside it.
// Colours come from `Look`; the fill is the only moving part.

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

/// One meter: how full, in which colour, and where it turns yellow and then red.
/// Without limits it keeps its own colour to the end.
struct KitRing {
    var pct: Int; var hue: Look.Hue; var warn: Int?; var danger: Int?; var posts: [KitPost] = []

    var aspect: Aspect { pct >= danger ?? .max ? .stop : pct >= warn ?? .max ? .caution : .clear }
}

/// The colour of a meter's fill at each place along it. It belongs to the place and not to the reading, so what
/// is filled already keeps its colour as the rest turns yellow and red.
private struct Liquid {
    let own, far, mid, yellow, red: Color
    let warn, danger: Double?

    init(_ ring: KitRing, look: Look, scheme: ColorScheme) {
        own = ring.hue.from.resolved(scheme); far = ring.hue.to.resolved(scheme)
        yellow = look.rings.warn.resolved(scheme); red = look.tone(.stop).resolved(scheme)
        // blue straight to yellow would pass through grey, so the blend goes by way of where the fill began
        mid = own.mix(with: yellow, by: 0.5, in: .perceptual)
        warn = ring.warn.map { Double(min(max($0, 1), 100)) }
        danger = ring.danger.map { Double(min(max($0, ring.warn ?? 0), 100)) }
    }

    /// How far between two places, starting and arriving gently.
    private func ease(_ at: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max((at - a) / max(b - a, 0.1), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private func colour(at pct: Double) -> Color {
        guard let warn, let danger else { return own.mix(with: far, by: pct / 100, in: .perceptual) }
        let start = max(warn - 18, 0), base = own.mix(with: far, by: min(pct / max(start, 1), 1), in: .perceptual)
        let turn = ease(pct, start, warn + 3)
        let warm = turn < 0.5 ? base.mix(with: mid, by: turn * 2, in: .perceptual) : mid.mix(with: yellow, by: turn * 2 - 1, in: .perceptual)
        return warm.mix(with: red, by: ease(pct, max(danger - 9, warn), danger + 5), in: .perceptual)
    }

    /// The fill up to `pct`, faint at its foot and full at its head, so the rails and sleepers show through it.
    /// `turn` is the share of the gradient's whole length the fill covers.
    func gradient(to pct: Double, turn: Double = 1) -> Gradient {
        let n = 28
        var stops = (0...n).map { i in
            let f = Double(i) / Double(n)
            return Gradient.Stop(color: colour(at: pct * f).opacity(0.45 + 0.55 * f), location: f * turn)
        }
        // past the head of an arc the gradient comes round to the foot again, where a stray colour would show as a seam
        if turn < 1, let first = stops.first, let last = stops.last {
            stops += [.init(color: last.color, location: turn + (1 - turn) / 2), .init(color: first.color, location: turn + (1 - turn) / 2)]
        }
        return Gradient(stops: stops)
    }
}

/// The track and its fill. A `Canvas` redraws only with its final value, so this wrapper
/// hands the in-between percentages to it: that is what lets the fill slide instead of snap.
private struct WeekFill: View, Animatable {
    var pct: Double
    let height: CGFloat
    let liquid: Liquid
    let track: Color
    let rail: Color
    let sleeper: Color

    var animatableData: Double {
        get { pct }
        set { pct = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4)
            ctx.fill(shape, with: .color(track))
            var inner = ctx
            inner.clip(to: shape)

            let p = min(max(pct, 0), 100)
            if p > 0 {
                let w = max(3, size.width * p / 100)
                inner.fill(Path(CGRect(x: 0, y: 0, width: w, height: size.height)),
                           with: .linearGradient(liquid.gradient(to: p), startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
                // the head of the fill, so the eye lands where the bar has reached
                inner.fill(Path(CGRect(x: w - 2.5, y: 0, width: 2.5, height: size.height)), with: .color(.white.opacity(0.85)))
            }
            for f in [0.27, 0.73] {
                inner.fill(Path(CGRect(x: 0, y: size.height * f, width: size.width, height: 1)), with: .color(rail))
            }
            var x: CGFloat = 7
            while x < size.width {
                inner.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(sleeper))
                x += 8
            }
            ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3.5),
                       with: .color(rail), lineWidth: 1)
        }
        .frame(height: height)
    }
}

/// A week-long track that fills to the ring's reading, with a signal post at each of its thresholds.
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
                WeekFill(pct: Double(min(max(ring.pct, 0), 100)), height: track,
                         liquid: Liquid(ring, look: look, scheme: scheme), track: look.trackFill.resolved(scheme),
                         rail: look.trackRail.resolved(scheme), sleeper: look.trackSleeper.resolved(scheme))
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

// ── KitGauge: the same track, bent into an arc ──────────────────────────────

/// One length of curved track and how far along it the fill has come.
private struct ArcTrack: View, Animatable {
    var pct: Double
    let radius: CGFloat
    let width: CGFloat
    let liquid: Liquid
    let track: Color, rail: Color, sleeper: Color

    var animatableData: Double {
        get { pct }
        set { pct = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height)
            func arc(_ r: CGFloat, _ to: Double) -> Path {
                Path { $0.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(180 + 180 * to), clockwise: false) }
            }
            ctx.stroke(arc(radius, 1), with: .color(track), style: StrokeStyle(lineWidth: width))
            let p = min(max(pct, 0), 100) / 100
            if p > 0 {
                ctx.stroke(arc(radius, p), with: .conicGradient(liquid.gradient(to: p * 100, turn: p / 2), center: c, angle: .degrees(180)), style: StrokeStyle(lineWidth: width))
            }
            // the sleepers, about eight points apart as on the straight track
            let n = max(8, Int(.pi * radius / 8))
            for i in 1..<n {
                let a = Double.pi * Double(i) / Double(n)
                ctx.stroke(Path { $0.move(to: CGPoint(x: c.x - (radius - width / 2) * cos(a), y: c.y - (radius - width / 2) * sin(a)))
                                  $0.addLine(to: CGPoint(x: c.x - (radius + width / 2) * cos(a), y: c.y - (radius + width / 2) * sin(a))) },
                           with: .color(sleeper), lineWidth: 1)
            }
            for f in [-0.5, -0.23, 0.23, 0.5] { ctx.stroke(arc(radius + width * f, 1), with: .color(rail), lineWidth: 1) }
            if p > 0 {
                let a = Double.pi * p
                ctx.stroke(Path { $0.move(to: CGPoint(x: c.x - (radius - width / 2) * cos(a), y: c.y - (radius - width / 2) * sin(a)))
                                  $0.addLine(to: CGPoint(x: c.x - (radius + width / 2) * cos(a), y: c.y - (radius + width / 2) * sin(a))) },
                           with: .color(.white.opacity(0.85)), lineWidth: 2.5)
            }
        }
    }
}

/// Where the rings of a gauge lie, counted from the outside: what draws them and what finds the one under the
/// pointer read the same numbers.
enum KitGaugeShape {
    static func radius(_ i: Int) -> CGFloat { i == 0 ? sc(104) : radius(0) - width(0) - sc(9) - CGFloat(i - 1) * sc(14) }
    static func width(_ i: Int) -> CGFloat { i == 0 ? sc(17) : sc(9) }
    /// Room outside the track for the posts and their numbers.
    static var room: CGFloat { sc(30) }

    /// The ring at a point in the gauge, with a little reach to each side so a thin one is easy to hit.
    static func ring(at p: CGPoint, of count: Int) -> Int? {
        let side = radius(0) + width(0) / 2 + room
        let r = hypot(p.x - side, p.y - side)
        func off(_ i: Int) -> CGFloat { abs(r - radius(i)) - width(i) / 2 }
        return (0..<count).min { off($0) < off($1) }.flatMap { off($0) <= sc(4) ? $0 : nil }
    }

    /// The line a ring runs along.
    struct Band: Shape {
        let ring: Int
        func path(in r: CGRect) -> Path {
            Path { $0.addArc(center: CGPoint(x: r.midX, y: r.maxY), radius: KitGaugeShape.radius(ring), startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false) }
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
    /// The ring to light softly, counted from the outside, and who to tell when the pointer moves onto another.
    var lit: Int?
    var over: (Int?) -> Void
    let caption: Caption
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    init(outer: KitRing, inner: [KitRing] = [], lit: Int? = nil, over: @escaping (Int?) -> Void = { _ in }, @ViewBuilder caption: () -> Caption) {
        self.outer = outer; self.inner = inner; self.lit = lit; self.over = over; self.caption = caption()
    }

    private var radius: CGFloat { KitGaugeShape.radius(0) }
    private var width: CGFloat { KitGaugeShape.width(0) }
    private var room: CGFloat { KitGaugeShape.room }

    var body: some View {
        let h = radius + width / 2 + room
        ZStack(alignment: .bottom) {
            let rings = [outer] + inner.prefix(2)
            ForEach(Array(rings.enumerated()), id: \.offset) { i, t in
                KitGaugeShape.Band(ring: i).stroke(t.hue.to.color.opacity(KitMeter.wash), lineWidth: KitGaugeShape.width(i) + sc(8))
                    .opacity(lit == i ? 1 : 0)
            }
            ForEach(Array(rings.enumerated()), id: \.offset) { i, t in arc(t, KitGaugeShape.radius(i), KitGaugeShape.width(i)) }
            ForEach(posts) { post($0, h) }
            VStack(spacing: 0) {
                KitFigure(pct: outer.pct, size: 40)
                caption
            }
            .padding(.bottom, -sc(4))
        }
        .frame(width: 2 * (radius + width / 2 + room), height: h)
        .contentShape(Rectangle())
        .onContinuousHover { p in
            if case .active(let at) = p { over(KitGaugeShape.ring(at: at, of: 1 + min(inner.count, 2))) } else { over(nil) }
        }
        .padding(.bottom, sc(10))
        .frame(maxWidth: .infinity)
    }

    private func arc(_ t: KitRing, _ r: CGFloat, _ w: CGFloat) -> some View {
        ArcTrack(pct: Double(t.pct), radius: r, width: w, liquid: Liquid(t, look: look, scheme: scheme), track: look.trackFill.resolved(scheme),
                 rail: look.trackRail.resolved(scheme), sleeper: look.trackSleeper.resolved(scheme))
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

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

/// The track and its fill. A `Canvas` redraws only with its final value, so this wrapper
/// hands the in-between percentages to it: that is what lets the fill slide instead of snap.
private struct WeekFill: View, Animatable {
    var pct: Double
    let height: CGFloat
    let fill: Color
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
                           with: .linearGradient(Gradient(colors: [fill.opacity(0.45), fill]),
                                                 startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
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

/// A week-long track that fills to `pct`, in the colour of `aspect`, with a signal post at each threshold.
struct KitWeekBar: View {
    let pct: Int
    var aspect: Aspect = .clear
    var posts: [KitPost] = []
    var size: KitBarSize = .regular
    /// A share of something rather than a limit: drawn in the tab's own colour, so it never reads as a warning.
    var lineColour = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.colorScheme) private var scheme

    private var lamp: CGFloat { si(9) }
    // a bar with no posts needs no room for masts and numbers
    private var top: CGFloat { posts.isEmpty ? 0 : sc(12) }
    private var bottom: CGFloat { posts.isEmpty ? 0 : sc(12) }
    private var track: CGFloat { sc(size.track) }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                WeekFill(pct: Double(min(max(pct, 0), 100)), height: track,
                         fill: lineColour ? look.line(lineSpace).color : look.tone(aspect).resolved(scheme), track: look.trackFill.resolved(scheme),
                         rail: look.trackRail.resolved(scheme), sleeper: look.trackSleeper.resolved(scheme))
                    .offset(y: top)
                    .animation(Motion.slow, value: pct)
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

/// One length of curved track and how far along it the fill has come. The fill's colour belongs to the place on
/// the track and not to the reading, so what is filled already keeps its colour as the rest turns yellow and red.
private struct ArcTrack: View, Animatable {
    var pct: Double
    let radius: CGFloat
    let width: CGFloat
    let colours: Gradient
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
                ctx.stroke(arc(radius, p), with: .conicGradient(colours, center: c, angle: .degrees(180)), style: StrokeStyle(lineWidth: width))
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

/// One ring of a gauge: how full, in which colour, and where it turns yellow and then red.
struct KitRing { var pct: Int; var hue: Look.Hue; var warn: Int; var danger: Int; var posts: [KitPost] = [] }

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
        ArcTrack(pct: Double(t.pct), radius: r, width: w, colours: colours(t), track: look.trackFill.resolved(scheme),
                 rail: look.trackRail.resolved(scheme), sleeper: look.trackSleeper.resolved(scheme))
            .animation(Motion.slow, value: t.pct)
    }

    /// The track's own colour up to its warning, then yellow, then red, each eased in over a few points.
    /// The arc is half of the full turn a conic gradient covers, so a point on it is half a hundredth.
    private func colours(_ t: KitRing) -> Gradient {
        let warn = Double(min(max(t.warn, 1), 100)), danger = Double(min(max(t.danger, t.warn), 100))
        let own = t.hue.from.resolved(scheme), far = t.hue.to.resolved(scheme)
        let yellow = look.rings.warn.resolved(scheme), red = look.tone(.stop).resolved(scheme)
        let ease = min(8, max(danger - warn, 2) / 2), near = max(warn - 8, 0)
        // by way of where the track began: blue straight to yellow would pass through grey
        let between = own.mix(with: yellow, by: 0.5)
        let marks: [(Double, Color)] = [(0, own), (near, far), ((near + warn + 1) / 2, between), (warn + 1, yellow), (max(danger - ease, warn + 1), yellow), (danger + 2, red),
                                        (150, red), (150, own), (200, own)]
        return Gradient(stops: marks.map { .init(color: $0.1, location: $0.0 / 200) })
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

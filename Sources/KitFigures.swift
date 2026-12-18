import SwiftUI

// Numbers drawn instead of written out: the minus and plus round a bounded value, two limits on one line, a span of
// hours, a spread with its middle, and the stretch in which a week runs out.

// ── Minus and plus ──────────────────────────────────────────────────────────

/// The minus or the plus of a bounded number. Held down it keeps going, and at the end of the range it rests.
struct KitStepSign: View {
    let delta: Int
    let title: String
    let stop: Bool
    var lit = false
    var width: CGFloat = 18
    let turn: (Int) -> Void
    @State private var over = false

    var body: some View {
        Button { turn(delta) } label: {
            Image(systemName: delta < 0 ? "minus" : "plus").font(.sbIcon(10, weight: .semibold))
                .frame(width: sc(width), height: PT.hit).contentShape(Rectangle())
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled).disabled(stop)
        .opacity(stop ? 0.22 : over || lit ? 1 : 0.6).onHover { over = $0 }
        .accessibilityLabel((delta < 0 ? "Decrease " : "Increase ") + title)
    }
}

/// A slider, or any control of a bounded number, between its minus and its plus, so one step is a click and not an aim.
struct KitStepped<Control: View>: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    /// A row's slider has one width down the whole page; one that stands alone takes the room it is given.
    var width: CGFloat? = KitCol.stepped
    let turn: (Int) -> Void
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: sc(1)) {
            KitStepSign(delta: -1, title: title, stop: value <= range.lowerBound, turn: turn)
            control()
            KitStepSign(delta: 1, title: title, stop: value >= range.upperBound, turn: turn)
        }.frame(width: width)
    }
}

// ── A folded section's numbers ──────────────────────────────────────────────

/// What a folded section says in a drawing: its limits on a line from 0 to 100, or its hours on a day.
enum KitGist: Equatable {
    struct Limit: Equatable { let at: Double; let aspect: Aspect }
    case limits([Limit])
    case hours(from: Int, to: Int, ease: Double, said: String)
}

struct KitGistView: View {
    let gist: KitGist
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    private func flat(_ t: Tone) -> Color { Color(nsColor: scheme == .dark ? t.dark : t.light) }

    var body: some View {
        HStack(spacing: PT.gapXS) {
            Canvas { c, s in
                let rail = flat(look.trackRail), mid = s.height / 2
                c.fill(Path(CGRect(x: 0, y: mid - 1, width: s.width, height: 2)), with: .color(rail.opacity(0.7)))
                switch gist {
                case .limits(let all):
                    for l in all {
                        c.fill(Path(CGRect(x: min(s.width - 2, s.width * l.at / 100 - 1), y: 0, width: 2, height: s.height)), with: .color(flat(look.tone(l.aspect))))
                    }
                case .hours(let from, let to, let ease, _):
                    c.fill(KitGistView.band(from: from, to: to, ease: ease, in: CGRect(origin: .zero, size: s)), with: .color(flat(look.tone(.caution)).opacity(0.75)))
                }
            }
            .frame(width: sc(52), height: sc(9))
            switch gist {
            case .limits(let all): ForEach(all.indices, id: \.self) { Text("\(Int(all[$0].at))").foregroundStyle(look.word(all[$0].aspect).color) }
            case .hours(_, _, _, let said): Text(said)
            }
        }
        .monospacedDigit()
    }

    /// How much of a span of hours counts at each moment of the day, as a shape: whole inside, sloping off on both sides.
    static func band(from: Int, to: Int, ease: Double, in r: CGRect) -> Path {
        func share(_ h: Double) -> Double {
            let f = Double(from), t = Double(to)
            let inside = from == to || (from < to ? h >= f && h < t : h >= f || h < t)
            if inside { return 1 }
            guard ease > 0 else { return 0 }
            func gap(_ d: Double) -> Double { (d.truncatingRemainder(dividingBy: 24) + 24).truncatingRemainder(dividingBy: 24) }
            return max(0, 1 - min(gap(f - h), gap(h - t)) / ease)
        }
        return Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            for i in 0...240 {
                let h = Double(i) / 10
                p.addLine(to: CGPoint(x: r.minX + r.width * h / 24, y: r.maxY - r.height * share(min(23.999, h))))
            }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

// ── A spread ────────────────────────────────────────────────────────────────

/// The range a figure mostly falls in, its ends written small and its middle marked.
struct KitSpread: View {
    let low, mid, high: Double
    let said: (Double) -> String
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line

    var body: some View {
        let ink = look.line(line).color
        HStack(spacing: PT.gapXS) {
            Text(said(low))
            Canvas { c, s in
                let y = s.height / 2, most = max(high, 0.0001)
                func x(_ v: Double) -> CGFloat { s.width * min(1, max(0, v / most)) }
                c.fill(Path(CGRect(x: 0, y: y - 1, width: s.width, height: 2)), with: .color(look.trackRail.color.opacity(0.6)))
                c.fill(Path(roundedRect: CGRect(x: x(low), y: y - 4, width: max(3, x(high) - x(low)), height: 8), cornerRadius: 3), with: .color(ink.opacity(0.38)))
                c.fill(Path(CGRect(x: min(s.width - 2, max(0, x(mid) - 1)), y: y - 7, width: 2, height: 14)), with: .color(ink))
            }
            .frame(width: sc(84), height: sc(16))
            Text(said(high))
        }
        .font(PT.caption).monospacedDigit().foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore).accessibilityLabel("Mostly \(said(low)) to \(said(high))")
    }
}

// ── When a week runs out ────────────────────────────────────────────────────

/// From now to the reset: clear while there is certainly some left, amber across the days it usually runs out, red after.
struct KitRunOut: View {
    let now, early, late, reset: Date
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    private var lasts: Bool { early >= reset }
    private var may: Bool { !lasts && late >= reset }
    private func flat(_ a: Aspect) -> Color { Color(nsColor: scheme == .dark ? look.tone(a).dark : look.tone(a).light) }

    var body: some View {
        HStack(alignment: .top, spacing: PT.gapS) {
            Text(lasts ? "Lasts" : may ? "May run out" : "Runs out").font(PT.caption).foregroundStyle(.secondary).fixedSize()
            Canvas { c, s in
                let span = max(1, reset.timeIntervalSince(now)), h = sc(10)
                func x(_ d: Date) -> CGFloat { s.width * min(1, max(0, d.timeIntervalSince(now) / span)) }
                let a = x(early), b = x(late), bar = CGRect(x: 0, y: 2, width: s.width, height: h)
                c.drawLayer { l in
                    l.clip(to: Path(roundedRect: bar, cornerRadius: 3))
                    l.fill(Path(CGRect(x: 0, y: bar.minY, width: a, height: h)), with: .color(flat(.clear).opacity(0.5)))
                    l.fill(Path(CGRect(x: a, y: bar.minY, width: b - a, height: h)),
                           with: .linearGradient(Gradient(colors: [flat(.caution).opacity(0.55), flat(may ? .caution : .stop).opacity(may ? 0.3 : 0.75)]),
                                                 startPoint: CGPoint(x: a, y: 0), endPoint: CGPoint(x: max(a + 1, b), y: 0)))
                    l.fill(Path(CGRect(x: b, y: bar.minY, width: s.width - b, height: h)), with: .color(flat(.stop).opacity(0.28)))
                }
                let y = bar.maxY + sc(8)
                func word(_ t: String, strong: Bool) -> GraphicsContext.ResolvedText {
                    c.resolve(Text(t).font(.sb(10.5, weight: strong ? .semibold : .regular)).monospacedDigit().foregroundColor(strong ? .primary : .secondary))
                }
                var free = s.width
                func put(_ t: GraphicsContext.ResolvedText, _ at: CGFloat, from: CGFloat) -> CGFloat? {
                    let w = t.measure(in: s).width, left = min(free - w, max(from, at - w / 2))
                    guard left >= from else { return nil }
                    c.draw(t, at: CGPoint(x: left, y: y), anchor: .leading)
                    return left + w + sc(8)
                }
                func tick(_ at: CGFloat) { c.fill(Path(CGRect(x: min(s.width - 1.5, at), y: 0, width: 1.5, height: h + 4)), with: .color(.primary)) }
                let end = word(whenTime(reset), strong: lasts)
                if lasts { c.draw(end, at: CGPoint(x: s.width, y: y), anchor: .trailing); return }
                tick(a)
                if may { _ = put(word(whenTime(early), strong: true), a, from: 0); return }
                tick(b)
                // two ends too close for a label each share one
                let first = word(whenTime(early), strong: true), second = word(whenTime(late), strong: true)
                let w1 = first.measure(in: s).width, w2 = second.measure(in: s).width
                var edge: CGFloat
                if b - a < (w1 + w2) / 2 + sc(10) { edge = put(word(whenTime(early) + " – " + whenTime(late), strong: true), (a + b) / 2, from: 0) ?? 0 }
                else { edge = put(first, a, from: 0) ?? 0; edge = put(second, b, from: edge) ?? edge }
                let w = end.measure(in: s).width
                if s.width - w > edge { c.draw(end, at: CGPoint(x: s.width, y: y), anchor: .trailing) }
                free = 0
            }
            .frame(height: sc(28)).frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(UsageWords.outlook(early: early, late: late, reset: reset))
    }
}

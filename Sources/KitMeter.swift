import SwiftUI

// ── KitMeter: a gauge and the line that names its rings ──────────────────────
// The parts, smallest first: `KitRingMark` and the arc in KitBar, `KitMeterChip` for one ring's words,
// `KitGauge` for the rings, and `KitMeter` for both together. A meter for another model needs only its
// `KitMeterPart`s; `UsageMeter` is the finished card the Claude and Codex tabs show.

/// One limit on a meter: the ring it draws and what its chip says.
struct KitMeterPart: Identifiable {
    struct Reset { let words: String; let help: String }
    let id: String
    let name: String
    let ring: KitRing
    var help = ""
    /// When it starts again, beside the figure.
    var reset: Reset?
    /// Its window is over and nothing has been read since, so these words stand in for the figure.
    var over: String?
}

/// The words of one ring: its mark, its name, its figure and when it starts again. The main ring's name and
/// figure are already in the middle of the gauge, so its chip holds only the reset.
struct KitMeterChip: View {
    let part: KitMeterPart
    var main = false
    var lit = false
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: sc(6)) {
            if !main {
                KitRingMark(hue: part.ring.hue)
                Text(part.name).font(PT.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize().help(part.help)
                if let over = part.over {
                    Text(over).font(PT.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                } else {
                    let a = part.ring.aspect
                    Text("\(part.ring.pct)%").font(PT.figure(14)).contentTransition(.numericText()).lineLimit(1).fixedSize()
                        .foregroundStyle(a == .clear ? Color.primary : look.word(a).color)
                }
            }
            if let r = part.reset {
                Label(r.words, systemImage: "arrow.counterclockwise")
                    .font(PT.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize().help(r.help)
            }
        }
        // the wash reaches past the words without taking room from them, so lighting a chip moves nothing
        .background {
            RoundedRectangle(cornerRadius: 5).fill(part.ring.hue.to.color.opacity(KitMeter.wash))
                .padding(.horizontal, -sc(5)).padding(.vertical, -sc(3)).opacity(lit ? 1 : 0)
        }
        .contentShape(Rectangle().inset(by: -sc(3)))
    }
}

/// A gauge with a chip for each ring under it. Pointing at a ring or at its chip softly lights both.
struct KitMeter: View {
    /// How strongly the colour of a ring washes the ground behind it and behind its chip.
    static let wash = 0.2
    /// The part to show as pointed at, for a picture.
    static var startLit: String?

    let main: KitMeterPart
    /// From the outside in. There is room for two.
    var inner: [KitMeterPart] = []
    @State private var ring: String?
    @State private var chip: String?

    private var parts: [KitMeterPart] { [main] + inner.prefix(2) }
    private var lit: String? { chip ?? ring ?? Self.startLit }

    var body: some View {
        VStack(spacing: 0) {
            KitGauge(outer: main.ring, inner: parts.dropFirst().map(\.ring), lit: parts.firstIndex { $0.id == lit },
                     over: { i in ring = i.map { parts[$0].id } }) {
                Text(main.name.uppercased()).font(PT.plate).tracking(1.2).foregroundStyle(.secondary)
            }
            .padding(.top, sc(4))
            HStack(spacing: sc(6)) {
                if main.reset != nil { link(main) }
                ForEach(parts.dropFirst()) { p in
                    Spacer(minLength: 0)
                    link(p)
                }
            }
            .padding(.horizontal, sc(12)).padding(.bottom, sc(8))
        }
        .animation(Motion.fast, value: lit)
    }

    private func link(_ p: KitMeterPart) -> some View {
        KitMeterChip(part: p, main: p.id == main.id, lit: lit == p.id)
            .onHover { over in if over { chip = p.id } else if chip == p.id { chip = nil } }
    }
}

/// Which ring the pointer is on, without a mouse: SwiftUI takes no stand-in pointer moves.
func probeMeter() -> [String] {
    let side = KitGaugeShape.radius(0) + KitGaugeShape.width(0) / 2 + KitGaugeShape.room
    func ring(_ r: CGFloat, of n: Int = 3) -> Int? { KitGaugeShape.ring(at: CGPoint(x: side, y: side - r), of: n) }
    let r = (0..<3).map(KitGaugeShape.radius)
    func line(_ name: String, _ ok: Bool) -> String { "\(ok ? "ok  " : "FAIL") \(name)" }
    return [line("the pointer finds each ring of the meter", r.map { ring($0) } == [0, 1, 2]),
            line("and none in the middle, at the posts' numbers or where no ring is drawn", ring(sc(20)) == nil && ring(side) == nil && ring(r[2], of: 1) == nil)]
}

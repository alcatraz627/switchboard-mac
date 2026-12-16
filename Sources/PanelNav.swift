import SwiftUI

// ── LineNav: where you are in the panel, drawn as a railway map ────────────
// The five spaces are lines: a roundel and a name over a bar in the line's colour.
// The current space's tabs are stations along that line. There is one way to move
// (pick a roundel, pick a station), and the place you are in is marked without
// being the loudest thing on the panel. Tabs always keep their words: when the
// row runs out of room the words shorten, and only after that do the tabs you are
// not on fall back to their icons.

/// One tab as the nav draws it.
struct NavTab: Identifiable {
    let id: String
    let title: String
    let icon: String
    var help = ""
    /// Waiting-on-you count, drawn after the word.
    var badge: Int?
    /// Something wrong on the tab, drawn as a dot after the word when there is no badge.
    var problem: ProblemLevel?
}

/// One space (a line) and the tabs that sit on it.
struct NavSpace: Identifiable {
    let id: String
    let title: String
    var help = ""
    var tabs: [NavTab]
    var badge: Int { tabs.compactMap(\.badge).reduce(0, +) }
    var problem: ProblemLevel? { tabs.compactMap(\.problem).max() }
}

struct LineNav: View {
    let spaces: [NavSpace]
    /// The current space, or nil on a tab that sits outside the spaces (Settings, Approvals).
    let space: String?
    let tab: String
    /// The space button the keyboard is on, if any.
    var ringedSpace: String?
    /// Whether the keyboard is on the row of stations.
    var ringedTabs = false
    var stationRow: Bool?
    let pickSpace: (String) -> Void
    let pickTab: (String) -> Void
    var scrollSpaces: (Int) -> Void = { _ in }
    var scrollTabs: (Int) -> Void = { _ in }

    private var tabs: [NavTab] { spaces.first { $0.id == space }?.tabs ?? [] }
    private var station: String { Visibility.station(of: tab) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(spaces) { s in
                    SpaceButton(space: s, on: s.id == space, ringed: ringedSpace == s.id) { pickSpace(s.id) }
                }
            }
            // scrolling over the spaces moves between them, each opening on its last-used tab
            .scrollSteps("panel.spaces") { scrollSpaces($0) }
            if stationRow != false, tabs.count > 1, let space {
                StationLine(tabs: tabs, current: station, space: space, ringed: ringedTabs, pick: pickTab)
                    // scrolling over the tab row moves along it, without changing space
                    .scrollSteps("panel.tabs") { scrollTabs($0) }
            } else if stationRow == true {
                Color.clear.frame(height: sc(31)).accessibilityHidden(true)
            }
        }
        .animation(Motion.fast, value: space)
        .animation(Motion.fast, value: station)
    }
}

// ── Spaces: a roundel over a line ───────────────────────────────────────────

private struct SpaceButton: View {
    let space: NavSpace
    let on: Bool
    let ringed: Bool
    let pick: () -> Void
    @Environment(\.look) private var look
    @State private var hover = false

    var body: some View {
        let c = look.line(space.id).color
        Button(action: pick) {
            VStack(spacing: 0) {
                HStack(spacing: sc(5)) {
                    roundel(c)
                    Text(space.title).font(.sb(12.5, weight: on ? .semibold : .regular)).lineLimit(1)
                }
                .padding(.trailing, space.badge > 0 || space.problem != nil ? sc(6) : 0)
                .frame(maxWidth: .infinity).frame(height: sc(27))
                ZStack(alignment: .bottom) {
                    Color.clear.frame(height: 3)
                    Capsule().fill(c.opacity(on ? 1 : 0.38)).frame(height: on ? 3 : 2)
                }
                .padding(.horizontal, 3)
            }
            .foregroundStyle(on || hover ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle())
        .keyRing(ringed, radius: 5, tint: c)
        .onHover { hover = $0 }
        .help(space.help.isEmpty ? space.tabs.map(\.title).joined(separator: ", ") : space.help)
    }

    /// A ring that fills when the space is the current one, with the space's waiting count or problem on its top right.
    private func roundel(_ c: Color) -> some View {
        Circle().strokeBorder(c.opacity(on ? 1 : 0.55), lineWidth: 2)
            .background(Circle().fill(on ? c : .clear))
            .frame(width: si(9), height: si(9))
            .overlay(alignment: .topTrailing) {
                if space.badge > 0 {
                    TabBadge(count: space.badge).scaleEffect(0.72).offset(x: sc(8), y: -sc(7))
                } else if let l = space.problem {
                    ProblemMark(level: l).offset(x: sc(5), y: -sc(4))
                }
            }
    }
}

// ── Tabs: stations along the current line ───────────────────────────────────

private struct StationLine: View {
    let tabs: [NavTab]
    let current: String
    let space: String
    let ringed: Bool
    let pick: (String) -> Void
    @Environment(\.look) private var look

    /// How much of each station's name is drawn, widest first.
    private enum Rung { case full, short, currentOnly }

    var body: some View {
        // The first rung that fits: every full title, then every short title, then only
        // the current station keeps its word and the rest draw their tab icon.
        ViewThatFits(in: .horizontal) { row(.full); row(.short); row(.currentOnly) }
            .frame(height: sc(31))
    }

    private func row(_ rung: Rung) -> some View {
        let c = look.line(space).color
        return HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { i, t in
                Station(tab: t, on: t.id == current, rung: rung, line: c, ringed: ringed && t.id == current) { pick(t.id) }
                if i < tabs.count - 1 {
                    Capsule().fill(c.opacity(0.6))
                        .frame(minWidth: sc(8), idealWidth: sc(8), maxWidth: .infinity, minHeight: 2, maxHeight: 2)
                        .padding(.horizontal, sc(4))
                }
            }
            // the end of the line
            Capsule().fill(c.opacity(0.7)).frame(width: 2, height: sc(12)).padding(.leading, sc(4))
        }
        .padding(.horizontal, 2)
    }

    private struct Station: View {
        let tab: NavTab
        let on: Bool
        let rung: Rung
        let line: Color
        let ringed: Bool
        let pick: () -> Void
        @State private var hover = false

        private var word: String? {
            switch rung {
            case .full: return tab.title
            case .short: return Names.shortTab(tab.id)
            case .currentOnly: return on ? Names.shortTab(tab.id) : nil
            }
        }

        var body: some View {
            Button(action: pick) {
                HStack(spacing: sc(5)) {
                    mark
                    if let word {
                        Text(word).font(.sb(12.5, weight: on ? .semibold : .regular)).lineLimit(1)
                    }
                    if let n = tab.badge { TabBadge(count: n) }
                    else if let l = tab.problem { ProblemMark(level: l) }
                }
                .fixedSize()
                .foregroundStyle(on || hover ? Color.primary : Color.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(KitPressStyle(radius: 7))
            .keyRing(ringed, radius: 7, tint: line)
            .onHover { hover = $0 }
            .help(tab.help.isEmpty ? tab.title : tab.help)
        }

        /// A station: a ring on the line, filled with a soft halo when it is the current one.
        /// With no word beside it, the tab's icon sits in the ring so it can still be named.
        @ViewBuilder private var mark: some View {
            if word == nil {
                Circle().strokeBorder(line, lineWidth: 2).frame(width: si(19), height: si(19))
                    .overlay(Image(systemName: tab.icon).font(.sbIcon(9)).foregroundStyle(line))
            } else {
                Circle().strokeBorder(line, lineWidth: 2)
                    .background(Circle().fill(on ? line : .clear))
                    .background(Circle().fill(line.opacity(on ? 0.28 : 0)).frame(width: si(17), height: si(17)))
                    .frame(width: si(11), height: si(11))
            }
        }
    }
}

// ── The header tile ─────────────────────────────────────────────────────────

/// The app's mark: five bars, one per line, the current space's line standing tall.
/// The tall one slides along as the space changes, because the index it draws from animates.
struct TileBars: View, Animatable {
    /// Which space is current, as a position along the five bars; -1 when none is.
    var index: Double
    var animatableData: Double {
        get { index }
        set { index = newValue }
    }
    @Environment(\.look) private var look

    var body: some View {
        let ids = Visibility.spaces.map(\.id)
        let side = sc(28)
        let shape = RoundedRectangle(cornerRadius: look.radius.control)
        Canvas { ctx, size in
            let k = size.width / 28
            for (i, id) in ids.enumerated() {
                // 1 on the current bar, 0 two bars away, blending between while it moves
                let t = max(0, 1 - abs(index - Double(i)))
                let h = (11 + 6 * t) * k
                let y = (10 - 5 * t) * k
                let rect = CGRect(x: (4.4 + Double(i) * 4.1) * k, y: y, width: 2.5 * k, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.25 * k),
                         with: .color(look.line(id).color.opacity(0.55 + 0.45 * t)))
            }
        }
        .frame(width: side, height: side)
        .background(shape.fill(look.inkPlate.color))
        .overlay(shape.strokeBorder(Color.white.opacity(0.10)))
        .accessibilityHidden(true)
    }
}

// ── The need-you chip ───────────────────────────────────────────────────────

/// The header's count of what waits on you: a caution lamp and the number. It rings once, in two
/// beats, each time the count goes up while the panel is open, and never when the panel opens.
struct NeedChip: View {
    let count: Int
    let on: Bool
    var ringed = false
    let open: () -> Void
    @Environment(\.look) private var look
    @State private var seen = 0
    @State private var lit = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.radius.control)
        Button(action: open) {
            HStack(spacing: sc(7)) {
                KitLamp(aspect: .caution).modifier(AttentionRing(lit: lit, circle: true, tint: look.aspect.caution.color))
                Text("\(count)").font(.sb(12, weight: .semibold).monospacedDigit()).foregroundStyle(.primary)
            }
            .padding(.leading, sc(8)).padding(.trailing, sc(9))
            .frame(height: sc(26))
            .background(shape.fill(on ? look.cardHover.color : look.cardFill.color))
            .overlay(shape.strokeBorder(on ? AnyShapeStyle(Color.primary.opacity(0.35)) : AnyShapeStyle(look.cardLine.color)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .keyRing(ringed, radius: look.radius.control)
        .onAppear { seen = count }
        .onChange(of: count) { n in
            if n > seen { Motion.pulse { lit = $0 } }
            seen = n
        }
        .help("\(count) waiting on you")
    }
}

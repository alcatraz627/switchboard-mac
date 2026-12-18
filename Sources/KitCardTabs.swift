// KitCardTabs.swift
// The row of cards a tab leads with: each an icon left of a name, with what is there under it.
// One part for both jobs, going to a sibling tab and jumping to a section of this one.

import SwiftUI

/// One place a card leads to: its icon, its name and, under the name, what is there.
struct KitCardTab: Identifiable {
    let id: String
    let title: String
    let icon: String
    /// What is there, most telling first: "4 servers", then "28 plugins". The card draws as many as fit one line.
    var parts: [String] = []
    /// A lamp after the name, for a place that wants a look.
    var lamp: Aspect?
    var help = ""
    /// Nil is an empty card: it draws, and nothing answers a click or a key.
    var action: (() -> Void)?

    /// "4 servers", "1 server", "No servers".
    static func count(_ n: Int, _ one: String, _ many: String) -> String {
        n == 0 ? "No \(many)" : n == 1 ? "1 \(one)" : "\(n) \(many)"
    }
}

struct KitCardTabs: View {
    /// `.go` turns to a sibling tab or filter and rings the one in force; `.jump` scrolls to a section of
    /// this tab, opening it if folded, and rings none.
    enum Mode { case go(selected: String?), jump }

    let mode: Mode
    let tabs: [KitCardTab]

    /// Cards to a row: two or three, four as two and two, six as three and three, never one alone on the last row.
    static func columns(_ n: Int) -> Int {
        n <= 3 ? max(n, 1) : n == 4 ? 2 : n <= 6 ? 3 : (n + 1) / 2
    }

    /// The card ← or → reaches from this one; none past either end.
    static func neighbour(of key: String, in keys: [String], by: Int) -> String? {
        guard let at = keys.firstIndex(of: key), keys.indices.contains(at + by) else { return nil }
        return keys[at + by]
    }

    private var selected: String? { if case .go(let s) = mode { return s }; return nil }

    var body: some View {
        let per = Self.columns(tabs.count)
        // cards that take a key, in reading order, for ← and →
        let keys = tabs.filter { $0.action != nil || $0.id == selected }.map { "card-tab-" + $0.id }
        VStack(spacing: sc(6)) {
            ForEach(Array(stride(from: 0, to: tabs.count, by: per)), id: \.self) { i in
                let row = tabs[i..<min(i + per, tabs.count)]
                HStack(spacing: sc(6)) {
                    ForEach(row) { Card(tab: $0, on: $0.id == selected, keys: keys) }
                    // a short last row keeps the width of the others
                    ForEach(0..<(per - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).frame(height: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private struct Card: View {
        let tab: KitCardTab
        let on: Bool
        let keys: [String]
        @State private var hover = false
        @Environment(\.look) private var look
        @Environment(\.lineSpace) private var lineSpace
        @Environment(\.panelSpace) private var space

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: look.radius.card), c = look.line(lineSpace).color
            let live = tab.action != nil
            let key = "card-tab-" + tab.id
            Button { tab.action?() } label: {
                HStack(spacing: sc(7)) {
                    Image(systemName: tab.icon).font(.sbIcon(14)).foregroundStyle(c).frame(width: si(18))
                    VStack(alignment: .leading, spacing: sc(1)) {
                        HStack(spacing: PT.gapXS) {
                            Text(tab.title).font(PT.label.weight(on ? .semibold : .medium)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.85)
                            if let l = tab.lamp { KitLamp(aspect: l) }
                        }
                        subtitle
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, sc(10)).padding(.vertical, sc(8))
                .frame(maxWidth: .infinity, minHeight: sc(44), maxHeight: .infinity, alignment: .leading)
                .background(shape.fill(on ? c.opacity(0.10) : (hover && live ? look.cardHover : look.boardFill).color))
                .overlay(shape.strokeBorder(on ? c : look.cardLine.color, lineWidth: on ? 1.5 : 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(KitPressStyle())
            .allowsHitTesting(live)
            .onHover { hover = $0 }
            .help(tab.help)
            .accessibilityAddTraits(on ? .isSelected : [])
            .keyRow(key, live || on ? RowKeyActions(primary: tab.action, step: { by in
                if let to = KitCardTabs.neighbour(of: key, in: keys, by: by) { KeyRows.forSpace(space).focused = to }
            }) : RowKeyActions(), name: tab.title)
            .animation(Motion.fast, value: hover)
        }

        /// One line, never wrapped or cut: the second part goes when the first alone is what fits.
        @ViewBuilder private var subtitle: some View {
            let line = { (s: String) in
                Text(s).font(PT.caption).foregroundStyle(look.faint.color).lineLimit(1).fixedSize()
            }
            if tab.parts.count > 1 {
                ViewThatFits(in: .horizontal) { line(tab.parts.prefix(2).joined(separator: ", ")); line(tab.parts[0]) }
            } else if let s = tab.parts.first {
                line(s)
            }
        }
    }
}

func probeCardTabs() -> [String] {
    var out: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") { out.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")") }
    check("a count is singular at one and says No at none",
          KitCardTab.count(1, "server", "servers") == "1 server" && KitCardTab.count(0, "server", "servers") == "No servers"
          && KitCardTab.count(4, "server", "servers") == "4 servers")
    let cols = (1...8).map { KitCardTabs.columns($0) }
    check("two or three to a row, four as 2+2, six as 3+3, never one alone", cols == [1, 2, 3, 2, 3, 3, 4, 4], "\(cols)")

    let ks = ["a", "b", "c"]
    check("→ reaches the next card, ← the one before, and neither goes past an end",
          KitCardTabs.neighbour(of: "a", in: ks, by: 1) == "b" && KitCardTabs.neighbour(of: "c", in: ks, by: -1) == "b"
          && KitCardTabs.neighbour(of: "c", in: ks, by: 1) == nil && KitCardTabs.neighbour(of: "a", in: ks, by: -1) == nil)

    // every subtitle the tabs lead with must fit one line in the narrowest card, at Small and at Large
    let before = UIScale.override
    defer { UIScale.override = before }
    let names = ["Ports", "Data", "Pages", "Background", "Models", "Hooks", "Library", "MCP", "Checkpoints", "Deploy queue", "Between agents", "Frontdesk",
                 "Unpushed", "Worktrees", "Links", "Folders"]
    let firsts = ["4 servers", "62 hooks", "140 skills", "No servers", "1 server", "128 items", "140 repos", "12 up, 3 down", "9 of 12 up"]
    for z in [UISize.sm, .lg] {
        UIScale.override = z
        let strip = sw(424) - 2 * PT.gap
        let card = (strip - 2 * sc(6)) / 3
        let room = card - 2 * sc(10) - si(18) - sc(7)
        func width(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
            (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size * UIScale.text, weight: weight)]).width
        }
        // a name may shrink to 0.85 of its size before it would be cut
        let long = names.filter { width($0, 12.5, .semibold) * 0.85 > room }
        let wide = firsts.filter { width($0, 11, .regular) > room }
        check("every card name fits its card at \(z.title)", long.isEmpty, "\(long) in \(Int(room))")
        check("the first part of every subtitle fits at \(z.title)", wide.isEmpty, "\(wide) in \(Int(room))")
    }
    return out
}

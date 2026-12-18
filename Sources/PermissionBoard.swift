// PermissionBoard.swift
// What agents may do, as three columns a rule can be moved between: Allowed, Ask first, Blocked.
// A click on a card opens its full row under the board, with the undo, the timed change and any refusal.

import AppKit
import SwiftUI

struct PermissionBoard: View {
    /// The permissions as agents read them now, rules included.
    let read: [PolicyItem]
    @ObservedObject var store: PolicyStore
    @ObservedObject private var rules = SettingRules.shared
    /// The same with the owner's own answers, which are what moving a card changes.
    private var items: [PolicyItem] { store.scopeIsProject ? read : read.map(rules.plain) }
    @State private var open: String? = UsageTabView.startExpanded ? "" : nil
    /// The card in hand: which, and how far it has been carried.
    @State private var carried: (key: String, by: CGSize, over: String?)?
    @State private var asking = false
    @State private var copied = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    static let columns: [(way: String, title: String, aspect: Aspect)] = [("allow", "Allowed", .clear), ("ask", "Ask first", .caution), ("block", "Blocked", .stop)]

    /// A rule whose only answers are the three columns. Git and PRs is a list of house rules and stays rows.
    static func holds(_ i: PolicyItem) -> Bool {
        let ways = Set(i.options.map(\.cli))
        return i.group != "Git and PRs" && ways.count > 1 && ways.contains("allow") && ways.isSubset(of: columns.map(\.way))
    }
    /// The rules this scope shows on the board. What a Usage tab sets is left to that tab, unless one repository overrides it.
    static func rules(_ store: PolicyStore) -> [PolicyItem] {
        store.visibleItems.filter { holds($0) && (store.scopeIsProject || !PolicyItem.isUsageLimit($0)) }
    }
    /// The column a card dropped `x` along a board this wide lands in; nil when the rule does not offer it.
    static func column(at x: CGFloat, width: CGFloat, for i: PolicyItem) -> String? {
        let way = columns[min(columns.count - 1, max(0, Int(x / max(width, 1) * CGFloat(columns.count))))].way
        return i.options.contains(.text(way)) ? way : nil
    }
    /// The next answer a rule offers to one side, skipping a column it does not have.
    static func step(_ from: String, _ by: Int, for i: PolicyItem) -> String? {
        let offered = columns.map(\.way).filter { i.options.contains(.text($0)) }
        guard let at = offered.firstIndex(of: from), offered.indices.contains(at + by) else { return nil }
        return offered[at + by]
    }
    static func text(_ items: [PolicyItem]) -> String {
        columns.compactMap { c in
            let names = items.filter { $0.value.cli == c.way }.map { Names.policy($0.key, $0.label) }
            return names.isEmpty ? nil : "\(c.title): " + names.joined(separator: ", ")
        }.joined(separator: "\n")
    }

    private func way(_ i: PolicyItem) -> String { ((store.pending[i.key]?.target ?? nil) ?? i.value).cli }
    private func put(_ i: PolicyItem, _ way: String) { withAnimation(Motion.slow) { store.set(i, .text(way)) } }
    /// Rules with a value of their own here that a reset gives up. One on a timer returns by itself.
    private var moved: [PolicyItem] { items.filter { store.hasOwnValue($0) && (store.scopeIsProject || !$0.isDefault) && ($0.snooze.map(\.expired) ?? true) } }

    var body: some View {
        let opened = items.first { $0.key == open } ?? (open == "" ? items.first { !$0.isDefault } ?? items.first : nil)
        KitFoldSection(title: "Rules", icon: "hand.raised", count: items.count, lamp: moved.isEmpty ? nil : .changed) {
            KitCard(board: true) {
                VStack(spacing: 0) {
                    GeometryReader { g in
                        ZStack(alignment: .topLeading) { lanes(g.size.width) }.coordinateSpace(name: "permissions")
                    }
                    .frame(height: tallest)
                    if let opened {
                        KitRule()
                        RuledRow(item: opened, policy: store, mark: Names.policyMark(opened.key))
                    }
                    KitRule()
                    foot
                }
                .foldMotion([opened != nil, asking])
            }
        }
        // a jump to one of these opens its row, which is what it lands on
        .onReceive(Reveal.shared.$key) { key in
            if let i = items.first(where: { "pol-" + $0.key == key }) { open = i.key }
        }
    }

    // ── The columns ──

    private static var card: CGFloat { sc(50) }
    private static var gap: CGFloat { sc(5) }
    private static var head: CGFloat { sc(28) }
    private func cards(_ way: String) -> [PolicyItem] { items.filter { self.way($0) == way } }
    private var tallest: CGFloat {
        Self.head + CGFloat(max(1, Self.columns.map { cards($0.way).count }.max() ?? 1)) * (Self.card + Self.gap) + Self.gap
    }

    /// Every card is placed by hand in one layer, so a card that changes column slides there instead of vanishing and
    /// coming back, and the one being carried is drawn over both columns.
    @ViewBuilder private func lanes(_ width: CGFloat) -> some View {
        let col = width / CGFloat(Self.columns.count)
        ForEach(Array(Self.columns.enumerated()), id: \.element.way) { n, c in
            let target = carried.map { $0.over == c.way } ?? false
            ZStack(alignment: .topLeading) {
                Rectangle().fill(look.tone(c.aspect).color.opacity(target ? 0.22 : 0.07))
                HStack(spacing: sc(5)) {
                    KitLamp(aspect: c.aspect)
                    Text(c.title).font(PT.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("\(cards(c.way).count)").font(PT.figure(13))
                }
                .padding(.horizontal, sc(8)).frame(height: Self.head)
                if n > 0 { Rectangle().fill(look.rule.color).frame(width: 1) }
            }
            .frame(width: col, height: tallest).offset(x: CGFloat(n) * col)
        }
        ForEach(items) { i in
            let w = way(i), n = Self.columns.firstIndex { $0.way == w } ?? 0, row = cards(w).firstIndex { $0.key == i.key } ?? 0
            let held = carried?.key == i.key
            card(i, w, held, width)
                .frame(width: col - Self.gap * 2, height: Self.card)
                .offset(x: CGFloat(n) * col + Self.gap + (held ? carried!.by.width : 0),
                        y: Self.head + CGFloat(row) * (Self.card + Self.gap) + (held ? carried!.by.height : 0))
                .zIndex(held ? 1 : 0)
                .animation(held ? nil : Motion.slow, value: "\(n) \(row)")
        }
    }

    private func card(_ i: PolicyItem, _ way: String, _ held: Bool, _ width: CGFloat) -> some View {
        let on = open == i.key, name = Names.policy(i.key, i.label)
        let toggle = { withAnimation(Motion.slow) { open = on ? nil : i.key } }
        let keys = RowKeyActions(primary: toggle, step: { by in if let w = Self.step(way, by, for: i) { put(i, w) } })
        let timed = i.snooze.map { !$0.expired } ?? false
        return HStack(spacing: sc(4)) {
            if case .symbol(let icon) = Names.policyMark(i.key) {
                Image(systemName: icon).font(.sbIcon(11)).foregroundStyle(look.tone(Self.columns.first { $0.way == way }?.aspect ?? .idle).color).frame(width: si(13))
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: sc(4)) {
                    Text(name).font(PT.caption.weight(.medium)).foregroundStyle(Color.primary).lineLimit(2).lineSpacing(-1).minimumScaleFactor(0.85)
                    if store.failures[i.key] != nil { KitLamp(aspect: .stop) }
                    else if store.scopeIsProject ? i.source == "project" : !i.isDefault { Circle().fill(look.aspect.changed.color).frame(width: si(5), height: si(5)) }
                }
                HStack(spacing: sc(3)) {
                    Text(i.group).font(.sb(9.5)).foregroundStyle(.secondary).lineLimit(1)
                    if !store.scopeIsProject, rules.settings[i.key]?.rules.isEmpty == false {
                        // lit while a rule makes agents read something other than this column
                        Image(systemName: "arrow.triangle.branch").font(.sbIcon(8))
                            .foregroundStyle(read.contains { $0.key == i.key && $0.value != i.value } ? look.aspect.changed.color : Color.secondary)
                    }
                    if timed { Image(systemName: "clock.fill").font(.sbIcon(8)).foregroundStyle(look.aspect.changed.color) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sc(5)).frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 5).fill(look.cardFill.color))
        // solid while it passes over the others
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .windowBackgroundColor)).opacity(held ? 1 : 0))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on || held ? look.line(lineSpace).color : look.cardLine.color, lineWidth: on || held ? 1.5 : 1))
        .shadow(color: .black.opacity(held ? 0.35 : 0), radius: held ? 6 : 0, y: held ? 3 : 0)
        .opacity(store.pending[i.key] == nil ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("permissions")).onChanged { d in
            guard store.pending[i.key] == nil else { return }
            carried = (i.key, d.translation, Self.column(at: d.location.x, width: width, for: i))
        }.onEnded { _ in
            let to = carried?.over
            withAnimation(Motion.slow) { carried = nil }
            if let to, to != way { put(i, to) }
        })
        .help(i.help)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(i.group)").accessibilityValue(Self.columns.first { $0.way == way }?.title ?? way)
        .accessibilityAdjustableAction { d in if let w = Self.step(way, d == .increment ? 1 : -1, for: i) { put(i, w) } }
        // its full row answers for it while that is open
        .modifier(KeyedWhen(on: !on, key: "pol-" + i.key, actions: keys, name: name))
    }

    private struct KeyedWhen: ViewModifier {
        let on: Bool, key: String, actions: RowKeyActions, name: String
        func body(content: Content) -> some View { if on { content.keyRow(key, actions, name: name) } else { content } }
    }

    // ── Copy and reset ──

    private var foot: some View {
        let n = moved.count
        return HStack(spacing: sc(10)) {
            Text(n == 0 ? "All at default" : store.scopeIsProject ? "\(n) set here" : "\(n) not at default").font(PT.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if asking {
                Button("Keep") { asking = false }.buttonStyle(.borderless).font(PT.caption)
                Button("Reset \(n)") { asking = false; for i in moved { store.reset(i) } }
                    .buttonStyle(.borderless).font(PT.caption.weight(.semibold)).foregroundStyle(look.word(.stop).color)
            } else {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.text(items), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").font(PT.caption) }
                    .buttonStyle(.borderless).help("Copy the three lists as text")
                Button { asking = true } label: { Label("Reset", systemImage: "arrow.uturn.backward").font(PT.caption) }
                    .buttonStyle(.borderless).disabled(n == 0)
                    .help(store.scopeIsProject ? "Follow Everywhere again" : "Put changed rules back to default")
            }
        }
        .padding(.horizontal, sc(12)).frame(height: sc(30))
    }
}

/// Which rules the board takes and where a card may land, checked without a pointer.
func probePermissions() -> [String] {
    func line(_ name: String, _ ok: Bool) -> String { "\(ok ? "ok  " : "FAIL") \(name)" }
    func rule(_ key: String, _ group: String, _ ways: [String], _ now: String = "allow") -> PolicyItem {
        PolicyItem(key: key, label: key, group: group, help: "", kind: ways.count == 2 ? .toggle(on: ways[0], off: ways[1]) : .segmented(ways), value: .text(now),
                   defaultValue: .text("allow"), source: "default", globalValue: nil, projectValue: nil, projectScoped: true, snooze: nil)
    }
    let three = rule("x.push", "Code", ["allow", "ask", "block"], "ask"), two = rule("x.commit", "Code", ["allow", "block"])
    func ruled(_ i: PolicyItem, unit: String = "") -> RuledSetting {
        RuledSetting(target: i.key, label: i.label, group: i.group, unit: unit, options: i.options.map(\.cli), rules: [], preview: [])
    }
    let anywhere = [three, two, rule("gh.x", "Git and PRs", ["off", "nudge", "block"]), rule("gates.x", "Gates", ["off", "warn"]),
                    rule("model.heavy_local", "Models", ["allow", "warn"]), rule("new.x", "A group to come", ["on", "off"])]
    // a jump to a permission opens its row under the board, which is what it lands on
    let board = NSHostingView(rootView: PermissionBoard(read: [three, two], store: PolicyStore()).frame(width: 400).fixedSize(horizontal: false, vertical: true))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = board
    func height() -> CGFloat { RunLoop.main.run(until: Date().addingTimeInterval(0.4)); board.layoutSubtreeIfNeeded(); return board.fittingSize.height }
    let shut = height()
    Reveal.shared.show("pol-x.commit")
    let opened = height()
    return [
        line("a jump to a permission opens its row", opened > shut + 20),
        line("a listed rule leads to the tab and section its setting is drawn in", anywhere.allSatisfy { i in
            let place = SettingRules.place(ruled(i))
            return place.tab == PolicyPart.of(i).rawValue && place.section == (PolicyPart.of(i) == .permissions && PermissionBoard.holds(i) ? "Rules" : i.group)
        }),
        line("a rule's value reads with its setting's unit, and Blocked only for a permission",
             SettingRules.word("55", "x.min", ruled(two, unit: "m")) == "55m" && SettingRules.word("block", "x.push", ruled(three)) == "Blocked"
                 && SettingRules.word("block", "gh.x", ruled(anywhere[2])) == "Block"),
        line("the board takes the rules its columns can answer", PermissionBoard.holds(three) && PermissionBoard.holds(two)),
        line("Git rules and the writing check are House rules, heavy local models have their own tab, the rest stays",
             PolicyPart.of(rule("gh.x", "Git and PRs", ["off", "nudge", "block"])) == .house && PolicyPart.of(rule("gates.x", "Gates", ["off", "warn"])) == .house
                 && PolicyPart.of(rule("model.heavy_local", "Models", ["allow", "warn"])) == .models
                 && PolicyPart.of(rule("review.x", "Models", ["sol"])) == .permissions && PolicyPart.of(rule("new.x", "A group to come", ["on"])) == .permissions),
        line("and leaves the rest as rows", !PermissionBoard.holds(rule("x.heavy", "Models", ["allow", "warn"])) && !PermissionBoard.holds(rule("x.pr", "Git and PRs", ["allow", "ask", "block"]))),
        line("a card lands in the column under it", ["allow", "ask", "block", "block"] == [10, 150, 290, 900].map { PermissionBoard.column(at: $0, width: 300, for: three) }),
        line("a column a rule does not offer takes no drop", PermissionBoard.column(at: 150, width: 300, for: two) == nil),
        line("the arrow keys skip that column and stop at the ends", PermissionBoard.step("allow", 1, for: two) == "block" && PermissionBoard.step("block", 1, for: two) == nil),
        line("Copy lists each column by name", PermissionBoard.text([three, two]).components(separatedBy: "\n").map { String($0.prefix(9)) } == ["Allowed: ", "Ask first"]),
    ]
}

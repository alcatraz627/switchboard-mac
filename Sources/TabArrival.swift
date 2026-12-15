// TabArrival.swift
// Keeps moving between tabs quick. Two parts: the row of tabs follows a scroll or a
// key at once while the tab's content waits until the movement rests (`TabAim`), and
// a tab's rows come in a screenful first and the rest a few at a time (`Arrival`), so
// no tab ever holds the app while it is drawn.

import SwiftUI

// ── Which tab is being moved to ─────────────────────────────────────────────

/// The tab the person is heading for. The bars at the top draw it at once; the content
/// follows when they stop, so tabs passed on the way are never built.
final class TabAim: ObservableObject {
    static let shared = TabAim()

    /// How long a movement must rest before its tab opens. A click needs only long enough for the bars to draw first.
    static let click: TimeInterval = 0.02
    static let key: TimeInterval = 0.07
    static let scroll: TimeInterval = 0.13

    /// The tab being headed for, or nil when the open tab is the chosen one.
    @Published private(set) var tab: String?
    private var landing: DispatchWorkItem?
    private var land: (() -> Void)?

    /// Head for `tab`, and run `open` once nothing newer has been asked for in `rest` seconds.
    func go(_ tab: String, rest: TimeInterval, open: @escaping () -> Void) {
        landing?.cancel()
        if self.tab != tab { self.tab = tab }
        land = open
        let w = DispatchWorkItem { [weak self] in self?.settle() }
        landing = w
        DispatchQueue.main.asyncAfter(deadline: .now() + rest, execute: w)
    }

    /// Open the tab being headed for now.
    func settle() {
        landing?.cancel(); landing = nil
        let open = land
        land = nil
        open?()
        if tab != nil { tab = nil }
    }

    /// Reads a tab's data again once it is on screen, so the read never slows the opening. Skipped when the tab has been left by then.
    static func afterLanding(on tab: String, _ read: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if AppDefaults.store.string(forKey: PolicyPanel.tabKey) == tab { read() }
        }
    }

    /// Forget the tab being headed for, because something else chose one.
    func drop() {
        landing?.cancel(); landing = nil; land = nil
        if tab != nil { tab = nil }
    }
}

// ── Rows that come in a few at a time ───────────────────────────────────────

/// One tab's queue of rows. The first screenful is drawn at once; what is further down follows in
/// order, one group a frame, with room between for clicks and scrolls.
final class Arrival: ObservableObject {
    /// One group of rows waiting to be drawn.
    final class Turn: ObservableObject {
        @Published fileprivate(set) var here: Bool
        fileprivate init(here: Bool) { self.here = here }
    }

    /// How many rows are drawn with the tab itself.
    static let screenful = 10
    /// How many rows of a long list come in together.
    static let group = 6
    static let frame: TimeInterval = 0.016

    /// True while rows are still to come.
    var busy: Bool { !waiting.isEmpty }
    /// Goes up each time the last waiting rows have been drawn.
    @Published private(set) var settled = 0
    private var queued = false
    private var waiting: [(turn: Turn, inside: ObjectIdentifier?, rows: Int)] = []
    private var spent = 0
    private var ticking = false

    /// A place in the queue for `rows` rows. A group inside another comes straight after it, so rows arrive top to bottom.
    func turn(rows: Int, inside: Turn? = nil) -> Turn {
        let first = spent == 0
        spent += rows
        let t = Turn(here: waiting.isEmpty && (first || spent <= Self.screenful))
        if !t.here {
            let parent = inside.map(ObjectIdentifier.init)
            // after the earlier groups of the same parent, ahead of everything that came after the parent
            let at = parent == nil ? waiting.count : waiting.firstIndex { $0.inside != parent } ?? waiting.count
            waiting.insert((t, parent, rows), at: at)
            queued = true
        }
        tick()
        return t
    }

    /// Everything at once: a jump to a row needs the row to be there.
    func finish() {
        let all = waiting
        waiting = []
        all.forEach { $0.turn.here = true }
    }

    private func tick() {
        guard !ticking else { return }
        ticking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.frame) { [weak self] in
            guard let self else { return }
            self.ticking = false
            if self.waiting.isEmpty {
                self.spent = 0
                if self.queued { self.queued = false; self.settled += 1 }
                return
            }
            // small groups come in together, up to one full group a frame
            var room = Self.group
            repeat {
                let next = self.waiting.removeFirst()
                next.turn.here = true
                room -= next.rows
            } while room > 0 && (self.waiting.first.map { $0.rows <= room } ?? false)
            self.tick()
        }
    }
}

private struct ArrivalKey: EnvironmentKey { static let defaultValue: Arrival? = nil }
private struct ArrivalTurnKey: EnvironmentKey { static let defaultValue: Arrival.Turn? = nil }
extension EnvironmentValues {
    /// The open tab's queue; nil in a picture or a card, where everything is drawn at once.
    var arrival: Arrival? {
        get { self[ArrivalKey.self] }
        set { self[ArrivalKey.self] = newValue }
    }
    fileprivate var arrivalTurn: Arrival.Turn? {
        get { self[ArrivalTurnKey.self] }
        set { self[ArrivalTurnKey.self] = newValue }
    }
}

/// Draws its content when its turn comes.
struct InTurn<Content: View>: View {
    let rows: Int
    @ViewBuilder let content: () -> Content
    @Environment(\.arrival) private var arrival
    @Environment(\.arrivalTurn) private var parent

    var body: some View {
        if let arrival { Waiting(arrival: arrival, rows: rows, parent: parent, content: content) } else { content() }
    }

    private struct Waiting: View {
        @StateObject private var turn: Arrival.Turn
        let content: () -> Content
        init(arrival: Arrival, rows: Int, parent: Arrival.Turn?, content: @escaping () -> Content) {
            _turn = StateObject(wrappedValue: arrival.turn(rows: rows, inside: parent))
            self.content = content
        }
        var body: some View {
            if turn.here { content().environment(\.arrivalTurn, turn) }
        }
    }
}

/// What a tab leads with. It takes the whole first screenful, so it is drawn at once and the rows under it follow.
struct LeadsTab<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { InTurn(rows: Arrival.screenful, content: content) }
}

/// The rows of one card with a rule between them. A long list comes in a group at a time.
struct KitRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        group(0)
        // the first group comes with its section
        ForEach(Array(stride(from: Arrival.group, to: items.count, by: Arrival.group)), id: \.self) { start in
            InTurn(rows: min(Arrival.group, items.count - start)) { VStack(spacing: 0) { group(start) } }
        }
    }

    private func group(_ start: Int) -> some View {
        ForEach(Array(items[start..<min(start + Arrival.group, items.count)].enumerated()), id: \.element.id) { i, item in
            if start + i > 0 { KitRule() }
            row(item)
        }
    }
}

// ── Tabs that stay once drawn ───────────────────────────────────────────────

/// How tall each tab's content is. The panel takes a tab's last height the moment it opens, so it
/// changes size once instead of growing with the rows.
final class TabHeights: ObservableObject {
    static let shared = TabHeights()
    @Published private var known: [String: CGFloat] = [:]
    private var last: CGFloat = 0

    func of(_ tab: String) -> CGFloat { known[tab] ?? last }

    func set(_ tab: String, _ h: CGFloat) {
        last = h
        if known[tab] != h { known[tab] = h }
    }
}

/// The scrolling area under the tabs. Each tab is drawn once and then kept: leaving it takes it out of the
/// window whole, and coming back puts it in again as it was left, scroll position included. Building a tab and
/// taking one apart were most of what made changing tabs slow. Only the last few are kept, because a kept tab
/// still follows its data: with all of them kept, every refresh cost three times as much.
struct TabStage: NSViewRepresentable {
    let tab: String
    let content: AnyView

    func makeNSView(context: Context) -> StageView { StageView() }
    func updateNSView(_ v: StageView, context: Context) { v.show(tab, content) }

    final class StageView: NSView {
        private var kept: [String: NSHostingView<KeptTab>] = [:]
        private(set) var open: String?
        private var recent: [String] = []
        private static let most = 4
        override var isFlipped: Bool { true }

        func show(_ tab: String, _ content: AnyView) {
            guard tab != open else { return }
            if let open { kept[open]?.removeFromSuperview() }
            let first = open == nil
            open = tab
            let host = kept[tab] ?? {
                let h = NSHostingView(rootView: KeptTab(tab: tab, content: content))
                h.sizingOptions = []   // the panel sizes the stage; the tab only fills it
                h.autoresizingMask = [.width, .height]
                kept[tab] = h
                return h
            }()
            host.frame = bounds
            addSubview(host)
            recent.removeAll { $0 == tab }
            recent.append(tab)
            while recent.count > Self.most { kept[recent.removeFirst()] = nil }
            guard !first, !Motion.reduced else { return }
            // the fade is drawn by the window server, so it costs the app nothing
            host.wantsLayer = true
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0
            a.toValue = 1
            a.duration = Motion.fastTime
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            host.layer?.add(a, forKey: "arrive")
        }
    }
}

/// One kept tab: its scrolling area, its queue of rows, and what brings a row into view.
struct KeptTab: View {
    let tab: String
    let content: AnyView
    @StateObject private var arrival = Arrival()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                content.background(HeightReport(tab: tab, arrival: arrival))
            }
            // a link that lands on a row brings it into view, then the row flashes
            .onReceive(Reveal.shared.$key) { k in
                guard let k, isOpen else { return }
                arrival.finish()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(Motion.slow) { proxy.scrollTo(k, anchor: .center) }
                }
            }
            // the row the keyboard moved to stays in view, scrolled no further than needed
            .onReceive(FocusScroll.shared.$key) { k in
                guard let k, isOpen else { return }
                DispatchQueue.main.async { withAnimation(Motion.fast) { proxy.scrollTo(k) } }
            }
        }
        .environment(\.arrival, arrival)
        // every row, switch, section icon and key ring wears its space's line colour
        .environment(\.lineSpace, Visibility.space(of: tab) ?? "")
        .coordinateSpace(name: ScrollTargets.space)
    }

    private var isOpen: Bool { AppDefaults.store.string(forKey: PolicyPanel.tabKey) ?? "agents" == tab }

    private struct HeightReport: View {
        let tab: String
        @ObservedObject var arrival: Arrival

        var body: some View {
            GeometryReader { g in
                let h = g.size.height, done = !arrival.busy
                Color.clear
                    .onAppear { if done { report(h) } }
                    // the height handed over, not `h`: this closure may still hold the one from before the change
                    .onChange(of: [h, CGFloat(arrival.settled)]) { _, now in if !arrival.busy { report(now[0]) } }
            }
        }

        private func report(_ h: CGFloat) { TabHeights.shared.set(tab, h) }
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

/// Checks the two promises without a panel: tabs passed over never open, and rows come in top to bottom.
func probeArrival() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    func wait(_ s: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

    let aim = TabAim()
    var opened: [String] = []
    for t in ["a", "b", "c"] { aim.go(t, rest: 0.05) { opened.append(t) } }
    check("the bars follow a movement at once", aim.tab == "c" && opened.isEmpty)
    wait(0.15)
    check("only the tab a movement rests on opens", opened == ["c"] && aim.tab == nil, opened.joined(separator: ","))
    aim.go("d", rest: 0.05) { opened.append("d") }
    aim.drop()
    wait(0.1)
    check("a tab chosen another way replaces the one headed for", opened == ["c"] && aim.tab == nil)

    let arrival = Arrival()
    let first = arrival.turn(rows: 10), more = arrival.turn(rows: 10, inside: first), next = arrival.turn(rows: 10)
    let last = arrival.turn(rows: 10, inside: first)
    check("the first rows are drawn at once and the rest wait", first.here && !more.here && !next.here && !last.here)
    var order: [String] = []
    let watch = [("more", more), ("next", next), ("last", last)].map { n, t in t.$here.sink { if $0 { order.append(n) } } }
    withExtendedLifetime(watch) { wait(0.2) }
    check("rows arrive top to bottom, a section's own rows before the next section's", order == ["more", "last", "next"], order.joined(separator: ","))
    let lead = Arrival()
    _ = lead.turn(rows: Arrival.screenful)
    let small = (0..<5).map { _ in lead.turn(rows: 2) }
    check("rows wait behind what the tab leads with", small.allSatisfy { !$0.here })
    var together: [Int] = []
    let seen = small[0].$here.sink { if $0 { DispatchQueue.main.async { together.append(small.filter(\.here).count) } } }
    withExtendedLifetime(seen) { wait(0.2) }
    check("small groups come in together, one full group a frame", together == [3] && small.allSatisfy(\.here), "\(together)")
    check("the queue ends", !arrival.busy && arrival.turn(rows: 40).here)
    let late = arrival.turn(rows: 10)
    arrival.finish()
    check("a jump to a row brings everything in", late.here)
    return lines
}

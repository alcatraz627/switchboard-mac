// TabArrival.swift
// Keeps moving between tabs quick. Two parts: the row of tabs follows a scroll or a
// key at once while the tab's content waits until the movement rests (`TabAim`), and
// a tab's rows come in a screenful first and the rest a few at a time (`Arrival`), so
// no tab ever holds the app while it is drawn.

import Combine
import SwiftUI

private func afterPanelCommit(_ work: @escaping () -> Void) {
    // AppKit can still be committing the panel after the page's layout returns.
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue,
                                                      false, 3_000_001) { _, _ in
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001, execute: work)
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
}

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
    // A kept host is still alive outside the window. Only its own return should wake it.
    let resumed = PassthroughSubject<Void, Never>()
    let webArrival = PassthroughSubject<String, Never>()
    var active = true {
        didSet {
            if active && !oldValue {
                resumed.send()
                if queued { tick() }
            }
        }
    }
    var preparing = false
    var tab = ""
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

    /// The last group can add children during layout. Wait for the empty turn after it.
    var busy: Bool { queued }
    /// Announces when the last waiting rows have been drawn.
    let settled = PassthroughSubject<Void, Never>()
    weak var heights: TabHeights?
    let plates = BoardStack()
    var pictureHeight: CGFloat = 0 { didSet { reportSize() } }
    var listHeight: CGFloat? { didSet { reportSize() } }
    private func reportSize() {
        guard let listHeight else { return }
        measuredHeight = listHeight + pictureHeight
        heights?.report(tab, listHeight + pictureHeight, busy: busy)
    }
    fileprivate var measuredHeight: CGFloat?
    private var queued = false
    private var waiting: [(turn: Turn, inside: ObjectIdentifier?, rows: Int)] = []
    private var spent = 0
    private var ticking = false
    private var nextGroupAfter = DispatchTime.now()

    func didLayout() {
        // A timer set while building the first row can be overdue by the end of layout.
        // Leave the main queue free once before starting the next group.
        if preparing && ticking { nextGroupAfter = .now() + 0.001 }
    }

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
        let draw = { [weak self] in
            guard let self else { return }
            self.ticking = false
            guard self.active else { self.spent = 0; return }
            if self.waiting.isEmpty {
                self.spent = 0
                if self.queued { self.queued = false; self.settled.send() }
                return
            }
            MainWatch.mark("draw rows: \(self.tab)")
            // A fixed picture already fills part of this viewport. Keep the
            // remaining batch small when the new list and the picture meet.
            var room = self.preparing && self.pictureHeight == 0 ? 2 * Self.group : Self.group
            repeat {
                let next = self.waiting.removeFirst()
                next.turn.here = true
                room -= next.rows
            } while room > 0 && (self.waiting.first.map { $0.rows <= room } ?? false)
            self.tick()
        }
        if preparing {
            afterPanelCommit(draw)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.frame, execute: draw)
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

/// Keep the previous page and its size together until the new rows have been measured.
final class TabHeights: ObservableObject {
    private var known: [String: CGFloat] = [:]
    private var viewport: (tab: String, height: CGFloat)?
    let objectWillChange = ObservableObjectPublisher()
    private(set) var visible: String?
    private(set) var preparing: String?
    private var fallback: DispatchWorkItem?
    private var showWithoutHeight = false
    private let fallbackDelay: TimeInterval
    weak var currentQueue: Arrival?
    let reopened = PassthroughSubject<Void, Never>()
    var presented = true {
        didSet {
            currentQueue?.active = presented
            if presented && !oldValue { reopened.send() }
        }
    }
    private var keys: [() -> Void] = []

    init(fallbackDelay: TimeInterval = 0.4) {
        self.fallbackDelay = fallbackDelay
    }

    func prepare(_ tab: String) {
        guard preparing != tab else { return }
        cancelPreparation()
        preparing = tab
        // A slow page can appear in the old viewport while its exact size is still pending.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.preparing == tab, self.known[tab] == nil else { return }
            self.objectWillChange.send()
            self.showWithoutHeight = true
        }
        fallback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + fallbackDelay, execute: work)
    }

    func cancelPreparation() {
        fallback?.cancel()
        fallback = nil
        preparing = nil
        showWithoutHeight = false
        keys.removeAll()
    }

    func afterPreparation(_ key: @escaping () -> Void) { keys.append(key) }
    func dropKeys() { keys.removeAll() }

    func didShow(_ tab: String) {
        visible = tab
        if let height = known[tab] { viewport = (tab, height) }
        let waiting = keys
        cancelPreparation()
        // Let the old rows unregister before a key can act on the new page.
        if !waiting.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard self?.visible == tab, self?.preparing == nil else { return }
                waiting.forEach { $0() }
            }
        }
    }

    func page(for tab: String) -> String {
        known[tab] == nil ? viewport?.tab ?? visible ?? tab : tab
    }

    func height(for tab: String) -> CGFloat { known[tab] ?? viewport?.height ?? 0 }

    func canShow(_ tab: String) -> Bool {
        visible == nil || known[tab] != nil || (preparing == tab && showWithoutHeight)
    }

    // A long list can fill in below the fold once the viewport has its final height.
    // Smaller groups wait for the complete page, including the last controls on Appetite.
    func report(_ tab: String, _ height: CGFloat, busy: Bool) {
        if busy {
            guard preparing == tab, ["notes", "saved", "runtime", "system", "schedules", "ledger"].contains(tab),
                  height >= PT.maxHeight else { return }
        }
        set(tab, height)
    }

    // Eviction happens during layout and never changes the page on screen.
    func discard(_ tab: String) { known[tab] = nil }

    func set(_ tab: String, _ h: CGFloat) {
        guard known[tab] != h else { return }
        let resizeVisible = visible == tab && preparing == nil
        if preparing == tab || visible == nil ||
            (resizeVisible && (viewport?.tab != tab || min(height(for: tab), PT.maxHeight) != min(h, PT.maxHeight))) {
            objectWillChange.send()
        }
        known[tab] = h
        if resizeVisible { viewport = (tab, h) }
    }
}

/// The scrolling area under the tabs. Each tab is drawn once and then kept: leaving it takes it out of the
/// window whole, and coming back puts it in again as it was left, scroll position included. Building a tab and
/// taking one apart were most of what made changing tabs slow. Only the last few are kept, because a kept tab
/// still follows its data: with all of them kept, every refresh cost three times as much.
struct TabStage: NSViewRepresentable {
    let tab: String
    let content: AnyView
    @ObservedObject var heights: TabHeights

    func makeNSView(context: Context) -> StageView { StageView() }
    func updateNSView(_ v: StageView, context: Context) { v.show(tab, content, heights) }

    final class StageView: NSView {
        private final class PageHost: NSHostingView<KeptTab> {
            override func layout() {
                MainWatch.timed("layout: \(rootView.tab)") { super.layout() }
            }
        }
        private var kept: [String: PageHost] = [:]
        private(set) var open: String?
        private weak var heights: TabHeights?
        private var recent: [String] = []
        private static let most = 4
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            heights?.preparing == nil ? super.hitTest(point) : nil
        }

        func show(_ tab: String, _ content: AnyView, _ heights: TabHeights) {
            self.heights = heights
            if let preparing = heights.preparing, preparing != tab {
                kept[preparing]?.rootView.arrival.plates.attach(nil)
                kept[preparing]?.removeFromSuperview()
                kept[preparing] = nil
                heights.discard(preparing)
                heights.cancelPreparation()
            }
            guard tab != open else { return }
            let ready = heights.canShow(tab)
            if kept[tab] == nil, kept.count >= Self.most, let old = recent.first {
                recent.removeFirst()
                kept[old]?.rootView.arrival.plates.attach(nil)
                MainWatch.timed("release page: \(old)") { kept[old] = nil }
                heights.discard(old)
            }
            let host = kept[tab] ?? {
                MainWatch.mark("build page: \(tab)")
                let arrival = Arrival()
                arrival.tab = tab
                arrival.heights = heights
                arrival.plates.arrival = arrival
                arrival.preparing = !ready
                let h = PageHost(rootView: KeptTab(tab: tab, content: content, heights: heights, arrival: arrival))
                h.sizingOptions = []   // the panel sizes the stage; the tab only fills it
                h.autoresizingMask = [.width, .height]
                kept[tab] = h
                return h
            }()
            host.alphaValue = ready ? 1 : 0
            // The selection can draw its chrome before the new page asks AppKit for layout.
            if !ready {
                guard heights.preparing != tab else { return }
                heights.prepare(tab)
                host.rootView.arrival.preparing = true
                host.rootView.arrival.active = true
                afterPanelCommit { [weak self, weak host, weak heights] in
                    guard let self, let host, heights?.preparing == tab, host.superview == nil else { return }
                    // Let the incoming list measure even when the outgoing tab
                    // is shorter than the new picture.
                    var frame = self.bounds
                    frame.size.height = PT.maxHeight
                    host.frame = frame
                    self.addSubview(host)
                }
                return
            }
            if host.frame != bounds { host.frame = bounds }
            if host.superview == nil { addSubview(host) }
            MainWatch.mark("show page: \(tab)")
            let from = open
            if let open {
                kept[open]?.rootView.arrival.active = false
                kept[open]?.removeFromSuperview()
            }
            host.rootView.arrival.preparing = false
            host.rootView.arrival.plates.resume()
            heights.currentQueue = host.rootView.arrival
            host.rootView.arrival.active = heights.presented
            let first = open == nil
            open = tab
            heights.didShow(tab)
            recent.removeAll { $0 == tab }
            recent.append(tab)
            if let from, tab == "remote" || tab == "tailscale" {
                host.rootView.arrival.webArrival.send(from)
                if !Motion.reduced, from == "remote" || from == "tailscale" { return }
            }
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
    let heights: TabHeights
    let arrival: Arrival

    var body: some View {
        Group {
            if Visibility.space(of: tab) != nil {
                content
            } else {
                BoardList(arrival: arrival) { content }
            }
        }
        .environment(\.arrival, arrival)
        .environment(\.lineSpace, Visibility.space(of: tab) ?? "")
        // only the panel keeps live tabs, and it has the line at its foot
        .environment(\.hasFooterTip, true)
        .coordinateSpace(name: ScrollTargets.space)
    }
}

/// The picture and its caption share the tab's height allowance with a single list.
/// Standalone sections and unbounded snapshots already have a container.
struct KitBoardPage<Picture: View, Rows: View>: View {
    var gap = PT.gap
    @State private var oversized: CGFloat?
    @ViewBuilder let picture: () -> Picture
    @ViewBuilder let rows: () -> Rows
    @Environment(\.arrival) private var arrival

    var body: some View {
        if let arrival {
            let limit = max(sc(80), PT.maxHeight - sw(158))
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: gap, content: picture)
                    .padding(.horizontal, PT.gap)
                    .padding(.top, gap)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                        let large = height > limit ? height : nil
                        if oversized != large { oversized = large }
                        arrival.pictureHeight = min(limit, height)
                    }
                    .scaleEffect(oversized.map { limit / $0 } ?? 1, anchor: .top)
                    .frame(height: oversized == nil ? nil : limit, alignment: .top)
                BoardList(arrival: arrival) {
                    VStack(alignment: .leading, spacing: gap, content: rows)
                        .padding(.horizontal, PT.gap).padding(.bottom, PT.gap)
                        .padding(.top, gap)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: gap) { picture(); rows() }.padding(PT.gap)
        }
    }
}

private struct BoardList<Rows: View>: View {
    let arrival: Arrival
    @ViewBuilder let rows: () -> Rows
    private var tab: String { arrival.tab }
    @Environment(\.boardQuery) private var query

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                rows()
                    .coordinateSpace(name: BoardStack.space)
                    .background(BoardAttachment(stack: arrival.plates))
                    .environment(\.plateStack, arrival.plates)
            }
            .frame(minHeight: 1)
            .onChange(of: query) { arrival.plates.top() }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height }) { _, height in
                arrival.listHeight = height
            }
            .onReceive(arrival.settled) {
                arrival.plates.resume()
                if let height = arrival.measuredHeight { arrival.heights?.report(tab, height, busy: false) }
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
                if tab == "notes", k.hasPrefix("note-") { arrival.finish() }
                DispatchQueue.main.async { withAnimation(Motion.fast) { proxy.scrollTo(k, anchor: .center) } }
            }
        }
    }

    private var isOpen: Bool { AppDefaults.store.string(forKey: PolicyPanel.tabKey) ?? "agents" == tab }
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
    let sizes = TabHeights()
    sizes.set("a", 200)
    sizes.didShow("a")
    sizes.set("b", 500)
    sizes.discard("b")
    check("rebuilding a page keeps the visible page until its own measurement", sizes.page(for: "b") == "a")
    sizes.set("b", 500)
    check("even an unchanged height releases the rebuilt page", sizes.page(for: "b") == "b" && sizes.height(for: "b") == 500)
    sizes.prepare("slow")
    var received = ""
    sizes.afterPreparation { received += "old" }
    wait(0.2)
    sizes.prepare("missing")
    sizes.afterPreparation { received += "new" }
    wait(0.25)
    check("a replacement cancels the first timeout and keeps its own wait", !sizes.canShow("slow") && !sizes.canShow("missing") && received.isEmpty)
    sizes.prepare("missing")
    wait(0.25)
    check("a page without a measurement appears at the previous size",
          sizes.canShow("missing") && sizes.page(for: "missing") == "a" && sizes.height(for: "missing") == 200)
    sizes.didShow("missing")
    wait(0.02)
    check("only the current page receives its waiting key", received == "new", received)
    sizes.discard("a")
    check("the fallback keeps the last viewport even if its page was evicted",
          sizes.page(for: "missing") == "a" && sizes.height(for: "missing") == 200)
    sizes.report("missing", 200, busy: false)
    check("a late measurement keeps the real height and hands over the chrome",
          sizes.page(for: "missing") == "missing" && sizes.height(for: "missing") == 200)
    sizes.prepare("early")
    sizes.set("early", 310)
    wait(0.45)
    check("a real measurement wins over the timeout", sizes.height(for: "early") == 310)
    let long = TabHeights()
    long.didShow("agents")
    long.prepare("notes")
    long.report("notes", PT.maxHeight - 1, busy: true)
    check("a partial desk list waits until the viewport is full", long.page(for: "notes") == "agents")
    long.report("notes", PT.maxHeight, busy: true)
    check("the last offscreen rows do not delay a full viewport", long.page(for: "notes") == "notes")
    long.prepare("appetite")
    long.report("appetite", PT.maxHeight + 1, busy: true)
    check("Appetite waits for its last model", long.page(for: "appetite") == "agents")
    long.cancelPreparation()
    let short = TabHeights()
    short.set("agents", 200)
    short.didShow("agents")
    var sizeChanges = 0
    let sizeWatch = short.objectWillChange.sink { sizeChanges += 1 }
    short.prepare("timers")
    short.report("timers", 150, busy: true)
    check("a partially measured short page holds the old viewport", short.page(for: "timers") == "agents" && sizeChanges == 0)
    short.report("timers", 320, busy: true)
    short.report("timers", 320, busy: false)
    short.didShow("timers")
    short.report("timers", 320, busy: false)
    withExtendedLifetime(sizeWatch) {
        check("the last batch publishes the short page's final height once", short.height(for: "timers") == 320 && sizeChanges == 1)
    }
    let paused = Arrival()
    _ = paused.turn(rows: Arrival.screenful)
    let waiting = paused.turn(rows: 2)
    long.currentQueue = paused
    long.presented = false
    wait(0.06)
    check("a closed panel suspends the remaining rows", !waiting.here)
    long.presented = true
    wait(0.08)
    check("the remaining rows finish when it opens again", waiting.here && !paused.busy)
    let hidden = Arrival()
    hidden.preparing = true
    var completions = 0
    let completionWatch = hidden.settled.sink { completions += 1 }
    _ = hidden.turn(rows: Arrival.screenful)
    let hiddenRows = hidden.turn(rows: Arrival.group)
    check("a hidden batch waits for the current turn", !hiddenRows.here && hidden.busy)
    wait(0.12)
    withExtendedLifetime(completionWatch) {
        check("a hidden batch draws and publishes completion once", hiddenRows.here && !hidden.busy && completions == 1)
    }

    let kept = TabHeights()
    kept.set("scroll-a", 880)
    kept.set("scroll-b", 120)
    let rect = NSRect(x: -4_000, y: -4_000, width: PT.width, height: 200)
    let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
    let stage = TabStage.StageView(frame: NSRect(origin: .zero, size: rect.size))
    window.contentView = stage
    Front.show(window)
    defer { window.orderOut(nil) }
    let list = AnyView(VStack(spacing: 0) {
        ForEach(0..<40) { i in Text("Row \(i)").frame(height: 22) }
    })
    func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
    stage.show("scroll-a", list, kept)
    wait(0.1)
    if let scroll = scrollView(in: stage) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 210))
        scroll.reflectScrolledClipView(scroll.contentView)
        wait(0.05)
        let before = scroll.contentView.bounds.origin.y
        stage.show("scroll-b", AnyView(Text("Short page")), kept)
        wait(0.05)
        stage.show("scroll-a", list, kept)
        wait(0.1)
        let returned = scrollView(in: stage)
        check("a kept page returns at the same scroll position",
              before > 1 && returned === scroll && abs(scroll.contentView.bounds.origin.y - before) < 1)
    } else {
        check("the kept page mounts a native scroll view", false)
    }
    final class Told { var footer = false }
    struct Asks: View {
        let told: Told
        @Environment(\.hasFooterTip) private var footer
        var body: some View { Text("Page").onAppear { told.footer = footer } }
    }
    let told = Told()
    kept.set("tips", 120)
    stage.show("tips", AnyView(Asks(told: told)), kept)
    wait(0.1)
    check("a live tab says its tips in the panel's foot", told.footer)
    // A tab opened again after another keeps its section headings pinned: leaving takes the headings out of
    // the window, and returning has to put each one back on the stack.
    kept.set("pins-a", 880)
    let sections = AnyView(VStack(spacing: 0) {
        ForEach(0..<4) { i in
            KitFoldSection(title: "Section \(i)", count: 5) {
                VStack(spacing: 0) { ForEach(0..<5) { r in Text("Row \(r)").frame(height: 30) } }
            }
        }
    })
    func pinned() -> Int {
        scrollView(in: stage).map { $0.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }.count } ?? -1
    }
    func pinnedAt(_ y: CGFloat) -> Int {
        guard let list = scrollView(in: stage) else { return -1 }
        list.contentView.scroll(to: NSPoint(x: 0, y: y))
        list.reflectScrolledClipView(list.contentView)
        wait(0.15)
        return pinned()
    }
    stage.show("pins-a", sections, kept)
    wait(0.6)
    check("a list pinned its section heading while scrolled", pinnedAt(300) >= 1, "\(pinnedAt(300))")
    _ = pinnedAt(0)
    stage.show("scroll-b", AnyView(Text("Short page")), kept)
    wait(0.1)
    stage.show("pins-a", sections, kept)
    wait(0.3)
    check("a list opened again after another tab still pins its section heading", pinnedAt(300) >= 1, "\(pinnedAt(300))")

    // Exercise the same clip notifications and buttons used by a mounted list.
    final class TestDocument: NSView { override var isFlipped: Bool { true } }
    let plates = BoardStack(), wheel = ScrollTargets()
    plates.targets = wheel
    let surface = NSScrollView(frame: NSRect(x: 0, y: 0, width: PT.width, height: sc(260)))
    surface.documentView = TestDocument(frame: NSRect(x: 0, y: 0, width: PT.width, height: 1400))
    plates.attach(surface)
    defer { plates.attach(nil) }
    var folded = ""
    func place(_ i: Int, _ y: CGFloat) {
        let title = "Group \(i)"
        plates.set(.init(key: "test::" + title, title: title, start: y, lamp: i == 0 ? .stop : nil,
                         height: sc(22), scope: "test", fold: i == 0 ? nil : { folded = title }, open: true,
                         face: { .init(view: AnyView(Text(title)), trailing: nil, look: .signal, line: "") }))
    }
    func buttons() -> [NSButton] {
        surface.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
    }
    func plate(_ i: Int) -> NSButton? { buttons().first { $0.toolTip == "Back to Group \(i)" } }
    for i in 0...4 { place(i, CGFloat(160 * i)) }
    wait(0.05)
    check("the first return plate has no single-row chevron", buttons().count == 1 && plate(0).map { !$0.subviews.contains { $0 is NSButton } } == true)
    let clip = surface.contentView
    check("a held heading keeps its room from the cards above the list",
          plate(0).map { surface.isFlipped ? $0.frame.minY : surface.bounds.maxY - $0.frame.maxY }.map { $0 >= BoardStack.lead - 1 } == true
          && surface.clipsToBounds, "\(plate(0)?.frame ?? .zero)")
    clip.scroll(to: NSPoint(x: 0, y: 730))
    wait(0.05)
    check("the native stack ends with two groups and an earlier menu",
          buttons().count == 3 && plate(3) != nil && plate(4) != nil && buttons().contains { $0.toolTip == "Go back to a group" })
    check("the wheel is told where the held headings stand", buttons().allSatisfy { wheel.heldInWindow.insetBy(dx: -1, dy: -1 - BoardStack.apart).contains(surface.convert($0.frame, to: nil)) }, "\(wheel.heldInWindow)")
    let strip = surface.subviews.first { $0 is BoardStack.Strip }
    check("the gap above a held heading takes the click, not the row hidden under it",
          strip.map { !$0.isHidden && $0.frame.height == BoardStack.lead && $0.hitTest(NSPoint(x: $0.frame.midX, y: $0.frame.midY)) === $0 } == true)
    place(5, 900)
    place(4, 700)
    wait(0.05)
    check("late content above the last plate preserves the reading offset", abs(clip.bounds.minY - 790) < 1 && plate(4) != nil)
    plate(3)?.subviews.compactMap { $0 as? NSButton }.first?.performClick(nil)
    place(4, 580)
    place(5, 780)
    wait(0.05)
    check("a native fold receives its group and keeps the anchor after collapse", folded == "Group 3" && abs(clip.bounds.minY - 670) < 1)
    /// Every position the list passes on its way to `y`, read until it is there or two seconds are up.
    func passed(to y: CGFloat) -> [CGFloat] {
        var seen: [CGFloat] = []
        let end = Date().addingTimeInterval(2)
        while Date() < end {
            wait(0.005)
            let now = clip.bounds.minY
            if abs(now - y) < 1 { break }
            if seen.last != now { seen.append(now) }
        }
        return seen
    }
    let from = clip.bounds.minY, stop = 480 - BoardStack.lead - 2 * (sc(22) + BoardStack.apart)
    plate(3)?.performClick(nil)
    let way = passed(to: stop).filter { $0 != from }
    check(Motion.reduced || Motion.asleep ? "clicking a pinned plate goes straight back with no motion to show" : "clicking a pinned plate eases back instead of jumping",
          way.isEmpty == (Motion.reduced || Motion.asleep), "from \(from), by way of \(way.prefix(4))")
    check("the earlier of two visible plates goes back to its stop", abs(clip.bounds.minY - stop) < 1, "\(clip.bounds.minY)")
    plates.jump("test::Group 0")
    _ = passed(to: 0)
    wait(0.05)
    check("returning to the beginning clears the earlier menu", clip.bounds.minY == 0 && buttons().count == 1 && plate(0) != nil)
    return lines
}

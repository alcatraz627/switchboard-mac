// KitFold.swift
// Two kinds of fold. `KitFold` hides the rows a switch governs while the switch is
// off. `KitFoldSection` folds a whole section down to its plate and remembers it, per
// tab and section, across opens and launches. Every such group in the app uses one of
// these two parts, so each folds with the same motion and none is half wired.
// How to use them: docs/dev/design-kit.md, "Folds".

import SwiftUI

/// The rows a switch governs. Put every row whose meaning depends on the switch
/// inside, and nothing else.
///
/// The fold animates its own rows. The rows below it move with the same motion only
/// when the card that holds them carries `.foldMotion(...)` over the same states.
struct KitFold<Content: View>: View {
    let open: Bool
    @ViewBuilder let content: () -> Content

    init(_ open: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.open = open
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            if open {
                VStack(spacing: 0, content: content).transition(Motion.arrive)
            }
        }
        // the rows fade inside the card's edge instead of drawing over the row below
        .clipped()
    }
}

extension View {
    /// Moves everything in this container with a fold's motion when any of the given
    /// fold states changes, so rows under a fold slide instead of jumping.
    func foldMotion(_ states: [Bool]) -> some View {
        animation(Motion.slow, value: states)
    }
}

/// Content that is drawn again only when `shows` changes, so one row opening does not redraw the rest of its page.
/// `live` content, such as the row that is open, is always drawn again.
struct KitStill<Shows: Equatable, Content: View>: View, Equatable {
    let shows: Shows
    var live = false
    @ViewBuilder let content: () -> Content
    static func == (a: Self, b: Self) -> Bool { !a.live && !b.live && a.shows == b.shows }
    // what slides when a row opens above it slides as one piece, not as each word and icon on its own
    var body: some View { content().geometryGroup() }
}

// ── Sections that fold and stay folded ──────────────────────────────────────

private struct FoldScopeKey: EnvironmentKey { static let defaultValue = "" }
private struct FoldSearchingKey: EnvironmentKey { static let defaultValue = false }
private struct OnlySectionKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The tab whose sections these are ("agents"), or "card.<page>" on the hover card. A section's
    /// fold is remembered under this and its title, so no call site passes a tab id.
    var foldScope: String {
        get { self[FoldScopeKey.self] }
        set { self[FoldScopeKey.self] = newValue }
    }
    /// The one section drawn, in a window of its own: the window's row names it, so its plate is left out.
    var onlySection: String? {
        get { self[OnlySectionKey.self] }
        set { self[OnlySectionKey.self] = newValue }
    }
    /// The tab's search box holds a query: every section draws open, and what the owner folded is left alone.
    var foldSearching: Bool {
        get { self[FoldSearchingKey.self] }
        set { self[FoldSearchingKey.self] = newValue }
    }
}

/// Which sections the owner folded or opened, by "tab::section". A key absent here takes its default.
///
/// It is written on a click or a key and never read on a timer, so a closed panel pays nothing for it.
/// Only keys the owner touched are stored, so changing a default later reaches every section they never touched.
final class FoldMemory: ObservableObject {
    static let shared = FoldMemory()
    static let key = "switchboard.foldedSections"

    /// Sections that start folded: long or rare, and a fold still shows their count and worst lamp.
    static let defaults: Set<String> = [
        "pace::Usual pace", "pace::Past weeks",
        "agents::Gates", "agents::Git and PRs","plugins::Plugins off", "plugins::In projects",
        "rules::Scoped rules", "rules::Hook scripts",
        "library::Knowledge", "library::Personas", "library::Parked skills", "library::Scripts",
        "ledger::All mistakes", "queue::Between agents",
        "runtime::Background", "schedules::Login and sessions",
        "approvals::Ended sessions", "notes::From agents", "timers::Older", "saved::#archive",
    ]

    /// true = folded.
    @Published private(set) var set: [String: Bool]
    /// Sections opened by a jump to a row inside them, until the panel closes. Never written.
    @Published private(set) var openForNow: Set<String> = []
    private let store: UserDefaults
    /// The titles each scope has drawn, so ⌥-click reaches all of a tab's sections.
    private var seen: [String: Set<String>] = [:]

    init(store: UserDefaults = AppDefaults.store) {
        self.store = store
        set = (store.dictionary(forKey: Self.key) as? [String: Bool]) ?? [:]
    }

    static func key(_ scope: String, _ title: String) -> String { scope + "::" + title }

    /// A section per other device ("runtime::On rpi") starts folded too: its device is named by the summary line.
    func isFolded(_ key: String) -> Bool { set[key] ?? (Self.defaults.contains(key) || key.hasPrefix("runtime::On ")) }

    /// Whether the section draws its rows: a search or a reveal opens it without touching memory.
    func isOpen(_ key: String, searching: Bool = false) -> Bool {
        searching || openForNow.contains(key) || !isFolded(key)
    }

    /// Folds an open section or opens a folded one, and remembers it.
    func toggle(_ key: String) {
        let fold = isOpen(key)
        openForNow.remove(key)
        write([key: fold])
    }

    /// Folds or opens every section the scope has drawn, as ⌥-click does in a Finder outline.
    func setAll(scope: String, folded: Bool) {
        let keys = (seen[scope] ?? []).map { Self.key(scope, $0) }
        guard !keys.isEmpty else { return }
        openForNow.subtract(keys)
        write(Dictionary(uniqueKeysWithValues: keys.map { ($0, folded) }))
    }

    /// True while any section of the scope that has drawn is open.
    func anyOpen(scope: String) -> Bool {
        (seen[scope] ?? []).contains { isOpen(Self.key(scope, $0)) }
    }

    func noteSeen(scope: String, title: String) { seen[scope, default: []].insert(title) }

    /// A jump to a row inside a folded section opens it for the rest of this panel visit.
    func reveal(_ key: String) { if isFolded(key) { openForNow.insert(key) } }
    func clearReveals() { if !openForNow.isEmpty { openForNow = [] } }

    /// Folds or opens a section for a picture, in memory only.
    func preview(_ key: String, folded: Bool) { set[key] = folded }

    private func write(_ changes: [String: Bool]) {
        var d = set
        d.merge(changes) { _, new in new }
        set = d
        store.set(d, forKey: Self.key)
    }

    /// The title of the section whose rows hold `rowKey` (a row's key or label, or a child's), if any.
    static func section(holding rowKey: String, in groups: [SystemGroup]) -> String? {
        func holds(_ r: SystemRow) -> Bool { (r.key ?? r.label) == rowKey || r.children.contains(where: holds) }
        return groups.first { $0.rows.contains(where: holds) }?.title
    }
}

/// A section the owner can fold to its plate, remembered per tab and section.
///
/// A folded section draws its plate alone: the rows are not built, so they cost no layout, no
/// tracking areas and no key registration. The plate keeps the count and the worst lamp, so a fold
/// never hides a problem, and its `words` show only while folded.
struct KitFoldSection<Trailing: View, Content: View>: View {
    let title: String
    var icon: String?
    var count: Int?
    var lamp: Aspect?
    var words: String?
    var gist: KitGist?
    let trailing: Trailing
    let content: () -> Content
    private var gap: CGFloat = PT.gapXS

    @Environment(\.foldScope) private var scope
    @Environment(\.foldSearching) private var searching
    @Environment(\.onlySection) private var only
    @Environment(\.look) private var look
    @ObservedObject private var memory = FoldMemory.shared

    init(title: String, icon: String? = nil, count: Int? = nil, lamp: Aspect? = nil, words: String? = nil, gist: KitGist? = nil,
         @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.icon = icon; self.count = count; self.lamp = lamp; self.words = words; self.gist = gist
        self.trailing = trailing(); self.content = content
    }

    /// The room between the plate and its rows, for a tab that keeps a tighter one.
    func gap(_ points: CGFloat) -> Self {
        var copy = self
        copy.gap = points
        return copy
    }

    @Environment(\.plateStack) private var stack
    @State private var appearances = 0
    @Environment(\.lineSpace) private var line
    private var key: String { FoldMemory.key(scope, title) }
    /// One row alone has nothing to fold away: it is as short as its own plate.
    private var foldable: Bool { count != 1 }
    private var open: Bool { only != nil || !foldable || memory.isOpen(key, searching: searching) }

    var body: some View {
        let open = open
        VStack(alignment: .leading, spacing: 0) {
            if only == nil {
                let normal = plate(open)
                    .keyRow("fold-" + key, RowKeyActions(isOpen: { !foldable || memory.isOpen(key, searching: searching) },
                                                        setOpen: { want in
                                                            if foldable, want != memory.isOpen(key, searching: searching) { tap() }
                                                        }), name: title)
                if let stack {
                    normal.onGeometryChange(for: Stamp.self, of: {
                        Stamp(rect: $0.frame(in: .named(BoardStack.space)), key: key, open: open, count: count,
                              lamp: lamp, words: words, searching: searching, appearances: appearances)
                    }) { stamp in
                        let title = title, scope = scope, key = stamp.key, searching = searching
                        let count = count, words = words, gist = gist, lamp = lamp, icon = icon, look = look, line = line, trailing = trailing
                        let foldable = foldable
                        let face: () -> BoardStack.Face = {
                            // the end controls keep their room in the drawing and work from a layer of their own
                            .init(view: AnyView(KitFoldHead(title: title, icon: icon, count: count, lamp: lamp, words: words, gist: gist, open: open,
                                                            foldable: foldable) { trailing.hidden() }),
                                  trailing: Trailing.self == EmptyView.self ? nil : AnyView(trailing), look: look, line: line)
                        }
                        let fold: () -> Void = {
                            guard !searching else { return }
                            Self.toggle(scope, key)
                        }
                        stack.set(.init(key: key, title: title, start: stamp.rect.minY, lamp: lamp,
                                        height: stamp.rect.height, x: stamp.rect.minX, width: stamp.rect.width, scope: scope, fold: foldable ? fold : nil,
                                        open: open, face: face))
                    }
                    .onDisappear { stack.remove(key) }
                } else { normal }
            }
            rows(open)
        }
        .geometryGroup()
        .onAppear {
            memory.noteSeen(scope: scope, title: title)
            // A kept tab is taken out of the window when another opens, which unregisters its plates;
            // coming back changes the stamp, so every plate registers again.
            appearances += 1
        }
    }

    private struct Stamp: Equatable {
        let rect: CGRect
        let key: String
        let open: Bool
        let count: Int?
        let lamp: Aspect?
        let words: String?
        let searching: Bool
        let appearances: Int
    }

    private func rows(_ open: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // clipped, so rows fade inside the section's edge instead of drawing over the one below
            VStack(alignment: .leading, spacing: 0) {
                if open {
                    InTurn(rows: min(count ?? 6, Arrival.group)) {
                        VStack(alignment: .leading, spacing: gap, content: content).padding(.top, gap)
                    }
                        .transition(Motion.arrive)
                }
            }
            // Even the empty clip needs the plate's width, or it cuts off the state column first.
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
    }

    private func plate(_ open: Bool) -> some View {
        KitFoldHead(title: title, icon: icon, count: count, lamp: lamp, words: words, gist: gist, open: open, foldable: foldable, tap: tap) { trailing }
        .help(!foldable ? "" : searching ? "A search shows every match" : "Fold or open this section. Option-click does every section of the tab.")
        .contextMenu {
            if DeskSection.source(scope) != nil {
                Button { DeskPanels.shared.pin(.section, DeskSection.id(scope, title)) } label: {
                    Label("Keep on the desktop", systemImage: "macwindow.on.rectangle")
                }
            }
        }
    }

    private func tap() {
        // a search already shows everything; a click would change what comes back after it, not what is seen
        guard !searching else { return }
        Self.toggle(scope, key)
    }

    private static func toggle(_ scope: String, _ key: String) {
        let memory = FoldMemory.shared
        let all = NSEvent.modifierFlags.contains(.option)
        withAnimation(Motion.slow) {
            if all { memory.setAll(scope: scope, folded: memory.anyOpen(scope: scope)) } else { memory.toggle(key) }
        }
    }
}

/// A section's heading: its icon, its name on the plate, its count and lamp, a rule, and the fold chevron.
/// The list draws this, and so does the copy held at the top while the list scrolls under it.
struct KitFoldHead<Trailing: View>: View {
    let title: String
    var icon: String?
    var count: Int?
    var lamp: Aspect?
    /// Said after the count while the section is folded, or drawn where it is all numbers.
    var words: String?
    var gist: KitGist?
    let open: Bool
    let foldable: Bool
    var tap: () -> Void = {}
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: PT.gapS) {
            Button(action: tap) {
                KitSection(title: title, icon: icon).afterTitle(bits).contentShape(Rectangle())
            }
            .buttonStyle(KitPressStyle()).allowsHitTesting(foldable)
            trailing()
            if foldable {
                Button(action: tap) {
                    Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .animation(Motion.fast, value: open)
                        .frame(width: si(18), height: PT.band).contentShape(Rectangle())
                }
                .buttonStyle(KitPressStyle())
            }
        }
    }

    private var bits: some View {
        HStack(spacing: PT.gapS) {
            if let count { Text("\(count)").font(PT.caption).foregroundStyle(look.faint.color) }
            if let lamp { KitLamp(aspect: lamp) }
            if !open, let words {
                Group { if let gist { KitGistView(gist: gist).accessibilityElement(children: .ignore).accessibilityLabel(words) } else { Text(words).lineLimit(1) } }
                    .font(PT.caption).foregroundStyle(look.faint.color)
            }
        }
    }
}

extension KitFoldSection where Trailing == EmptyView {
    init(title: String, icon: String? = nil, count: Int? = nil, lamp: Aspect? = nil, words: String? = nil, gist: KitGist? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, icon: icon, count: count, lamp: lamp, words: words, gist: gist, trailing: { EmptyView() }, content: content)
    }
}

/// Sets the fold scope and the search flag for everything inside a tab, and follows the tab's query.
struct FoldScoped<Content: View>: View {
    let tab: String
    @ObservedObject var store: PolicyStore
    let content: Content

    var body: some View {
        content
            .environment(\.foldScope, tab)
            .environment(\.boardQuery, store.queries[tab] ?? "")
            .environment(\.foldSearching, !(store.queries[tab] ?? "").isEmpty)
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

/// Checks the fold's promises without a mouse: defaults, memory across launches, search and reveal
/// leaving memory alone, a hidden section staying out, and ⌥ reaching one tab only.
func probeFolds() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let suite = "sb-probe-folds-\(getpid())"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    let a = FoldMemory(store: defaults)
    check("a section that starts folded reads folded with nothing stored",
          a.isFolded("agents::Gates") && !a.isFolded("agents::Code") && defaults.dictionary(forKey: FoldMemory.key) == nil)

    a.toggle("agents::Gates")
    a.toggle("agents::Code")
    let b = FoldMemory(store: defaults)
    check("an open and a fold persist across a fresh memory on the same store",
          !b.isFolded("agents::Gates") && b.isFolded("agents::Code"))
    check("only the keys the owner touched are stored",
          Set((defaults.dictionary(forKey: FoldMemory.key) ?? [:]).keys) == ["agents::Gates", "agents::Code"])

    let before = defaults.dictionary(forKey: FoldMemory.key) as? [String: Bool]
    check("a search opens a folded section without writing memory",
          b.isOpen("agents::Code", searching: true) && b.isFolded("agents::Code")
          && (defaults.dictionary(forKey: FoldMemory.key) as? [String: Bool]) == before)

    b.reveal("agents::Code")
    check("a reveal opens a folded section for now and writes nothing",
          b.isOpen("agents::Code") && (defaults.dictionary(forKey: FoldMemory.key) as? [String: Bool]) == before)
    b.clearReveals()
    check("closing the panel puts a revealed section back", !b.isOpen("agents::Code"))

    let scripts = SystemGroup(title: "Scripts", rows: [SystemRow(label: "x", state: .ok, note: "")])
    let skills = SystemGroup(title: "Skills", rows: [SystemRow(label: "y", state: .ok, note: "")])
    let shown = SystemTabView.visible([skills, scripts], tab: "library", hidden: ["library::Scripts"], scope: "all")
    check("a hidden section is not drawn even though it starts folded",
          FoldMemory(store: defaults).isFolded("library::Scripts") && shown.map(\.title) == ["Skills"], shown.map(\.title).joined(separator: ","))

    let c = FoldMemory(store: defaults)
    for t in ["One", "Two"] { c.noteSeen(scope: "tabA", title: t) }
    c.noteSeen(scope: "tabB", title: "Other")
    c.setAll(scope: "tabA", folded: true)
    check("⌥ folds every section of one tab", c.isFolded("tabA::One") && c.isFolded("tabA::Two"))
    check("and no section of another tab", !c.isFolded("tabB::Other"))
    c.setAll(scope: "tabA", folded: false)
    check("⌥ again opens them all", !c.isFolded("tabA::One") && !c.isFolded("tabA::Two") && c.anyOpen(scope: "tabA"))

    func row(_ s: SystemRow.State, note: String = "") -> SystemRow { SystemRow(label: "r", state: s, note: note) }
    check("a red count lights a stop lamp, an amber one caution, grey and green none",
          SectionState.lamp(for: [row(.count(2, menuRed))]) == .stop
          && SectionState.lamp(for: [row(.count(2, menuYellow))]) == .caution
          && SectionState.lamp(for: [row(.count(2, .systemGray)), row(.ok), row(.on(menuGreen))]) == nil)
    check("a note that starts with a warning sign is stop, and the worst row wins",
          SectionState.lamp(for: [row(.count(1, menuYellow)), row(.off, note: "\u{26A0}\u{FE0E} missing")]) == .stop)
    let plan = PlatePlan(starts: [10, 115, 225, 340, 460], height: 22, viewport: 220)
    check("no plate before the first group and none on returning to the top",
          [0, 12, 94, 181, 296, 450, 94, 0].map(plan.count) == [0, 1, 2, 3, 4, 5, 2, 0])
    check("the last group returns below two slots", plan.stops.last == 416 && plan.earlier(5) == 3)
    check("the earlier menu retains the worst signal", PlatePlan.worst([nil, .stop, .caution]) == .stop)
    let latePlan = PlatePlan(starts: [10, 115, 225, 340, 460, 610], height: 22, viewport: 220)
    check("a later group does not move the existing stack", latePlan.count(at: 450) == plan.count(at: 450))
    let folded = PlatePlan(starts: [10, 35, 145, 260, 380], height: 22, viewport: 220)
    check("folding above the last row preserves its offset", folded.count(at: 370) == plan.count(at: 450)
          && folded.stops[4] + 80 == plan.stops[4])
    let clock = ChangeClock(), first = UUID(), second = UUID()
    let now = CACurrentMediaTime()
    var faded = [String]()
    clock.start(first, at: now) { faded.append("first") }
    clock.start(second, at: now + 1) { faded.append("second") }
    clock.fire(at: now + 2.9)
    check("both rows hold for three seconds", faded.isEmpty && !clock.idle)
    clock.fire(at: now + 3)
    check("only the first fade starts", faded == ["first"] && !clock.idle)
    if ChangeClock.active(now, at: now + 4.5) {
        clock.start(first, at: now + 4.5) { faded.append("again") }
    }
    clock.fire(at: now + 7.4)
    check("re-entry during the fade starts a fresh hold", faded == ["first", "second"] && !clock.idle)
    clock.fire(at: now + 7.5)
    check("the last fade leaves no timer and expires at six seconds", faded.last == "again" && clock.idle
          && !ChangeClock.active(now + 4.5, at: now + 10.5))
    check("a section's key is its tab and its title", FoldMemory.key("rules", "Hook scripts") == "rules::Hook scripts")
    return lines
}

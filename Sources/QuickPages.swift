// QuickPages.swift
// The pages the hover card cycles through when the owner scrolls over the
// menu-bar icon: Home (the usual lines plus a row of status chips), then
// Limits, Approvals, Lights and Notes. Each page lists what is active
// at full width and squeezes the rest into small chips; a chip makes its
// thing active, and every page has a button that opens its full tab.

import AppKit
import SwiftUI

enum QuickPage: String, CaseIterable {
    case sessions, home, limits, approvals, bulbs, notes, timers, controls, models

    var title: String { Names.page(rawValue) }
    var icon: String {
        switch self {
        case .sessions: return "person.2.wave.2"
        case .home: return "house"
        case .limits: return Icons.tab["usage"] ?? "gauge"
        case .approvals: return Icons.tab["approvals"] ?? "hand.raised"
        case .bulbs: return "lightbulb"
        case .notes: return "pin"
        case .timers: return Icons.tab["timers"] ?? "timer"
        case .controls: return Icons.tab["controls"] ?? "slider.horizontal.3"
        case .models: return Icons.section["Local models"] ?? "cpu"
        }
    }
    /// The panel tab that shows this page in full.
    var tab: String? {
        switch self {
        case .sessions, .home: return nil
        case .limits: return "usage"
        case .approvals: return "approvals"
        case .bulbs: return "home"
        case .notes: return "notes"
        case .timers: return "timers"
        case .controls: return "controls"
        case .models: return "runtime"
        }
    }
}

/// Turns scroll-wheel movement into page turns: one page per push of the
/// wheel or swipe, never a run of pages from a single trackpad flick.
struct QuickCycle {
    typealias Phase = ScrollStepper.Phase

    /// The pages in the owner's order; scrolling and number keys walk this list.
    var pages: [QuickPage] = QuickPage.allCases
    private(set) var page: QuickPage = .home
    /// A swipe turns one page however long it runs; each wheel notch turns one, 0.2 s apart at most.
    private var stepper = ScrollStepper(perGesture: true, distance: 6, wheelPause: 0.2)

    /// One scroll event; true when the page changed. Content-style direction:
    /// scrolling the way that moves a list down goes forward.
    mutating func scroll(delta: CGFloat, precise: Bool, phase: Phase, momentum: Bool, at t: TimeInterval) -> Bool {
        let s = stepper.step(delta: delta, precise: precise, phase: phase, momentum: momentum, at: t)
        guard s != 0 else { return false }
        turn(s)
        return true
    }

    /// Wraps around at either end, so the card can be cycled in one direction.
    mutating func turn(_ by: Int) {
        let all = pages.isEmpty ? QuickPage.allCases : pages
        let i = all.firstIndex(of: page) ?? 0
        page = all[(i + by % all.count + all.count) % all.count]
    }

    /// Forgets any half-made gesture; the page stays where it was.
    mutating func forgetGesture() { stepper.reset() }
    /// Goes to a page. One that is no longer in the list falls back to the first.
    mutating func show(_ p: QuickPage) { page = pages.contains(p) ? p : (pages.first ?? .home) }

    /// The page a number key picks, 1 being the first in the owner's order.
    /// Nothing while a text field has the keyboard, so typing a digit stays typing.
    static func page(forKey chars: String, in pages: [QuickPage], typing: Bool) -> QuickPage? {
        guard !typing, chars.count == 1, let n = Int(chars), n >= 1, n <= pages.count else { return nil }
        return pages[n - 1]
    }

    /// Where a scroll happened, as far as page turning cares.
    enum Spot { case icon, card(fromTop: CGFloat), elsewhere }
    /// Scrolling turns pages over the menu-bar icon and the card's title bar;
    /// over the card's content it is left to the content.
    static func turnsPage(at spot: Spot, headerBottom: CGFloat) -> Bool {
        switch spot {
        case .icon: return true
        case .card(let y): return y >= 0 && y <= headerBottom
        case .elsewhere: return false
        }
    }
}

/// Checks the page-turning rules without a mouse.
func probeQuickCycle() -> String {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    // A swipe: began, many changed events, ended; then a second swipe.
    func swipe(_ c: inout QuickCycle, step: CGFloat, events: Int, from t0: TimeInterval) {
        _ = c.scroll(delta: step, precise: true, phase: .began, momentum: false, at: t0)
        for i in 1...events { _ = c.scroll(delta: step, precise: true, phase: .changed, momentum: false, at: t0 + Double(i) * 0.02) }
        _ = c.scroll(delta: 0, precise: true, phase: .ended, momentum: false, at: t0 + Double(events + 1) * 0.02)
    }
    var c = QuickCycle()
    check("starts on the usual card", c.page == .home)
    check("a nudge smaller than a step turns nothing",
          !c.scroll(delta: -2, precise: true, phase: .began, momentum: false, at: 0) && c.page == .home)
    c.forgetGesture()
    swipe(&c, step: -3, events: 60, from: 0)   // 1.2 s of continuous swiping
    check("a long swipe turns one page, not several", c.page == .limits, c.page.rawValue)
    swipe(&c, step: -3, events: 10, from: 5)
    check("the next swipe turns the next page", c.page == .approvals, c.page.rawValue)
    check("inertia after the finger lifts turns nothing",
          !c.scroll(delta: -40, precise: true, phase: .none, momentum: true, at: 6) && c.page == .approvals)
    var s = QuickCycle()
    _ = s.scroll(delta: -4, precise: true, phase: .changed, momentum: false, at: 0)
    check("half a swipe left behind is forgotten, not added to the next",
          !s.scroll(delta: -4, precise: true, phase: .changed, momentum: false, at: 600) && s.page == .home)
    var w = QuickCycle()
    check("one wheel notch turns a page", w.scroll(delta: -1, precise: false, phase: .none, momentum: false, at: 0) && w.page == .limits, w.page.rawValue)
    check("a fast spin steps, it does not race",
          !w.scroll(delta: -1, precise: false, phase: .none, momentum: false, at: 0.05) && w.page == .limits)
    check("the next notch after a pause turns again",
          w.scroll(delta: -1, precise: false, phase: .none, momentum: false, at: 0.5) && w.page == .approvals, w.page.rawValue)
    check("up goes back", w.scroll(delta: 1, precise: false, phase: .none, momentum: false, at: 1) && w.page == .limits, w.page.rawValue)
    var r = QuickCycle()
    r.show(.sessions)
    check("back from the first page wraps to the last",
          r.scroll(delta: 1, precise: false, phase: .none, momentum: false, at: 0) && r.page == .models, r.page.rawValue)
    check("forward from the last wraps to the first",
          r.scroll(delta: -1, precise: false, phase: .none, momentum: false, at: 1) && r.page == .sessions, r.page.rawValue)
    var d = QuickCycle()
    for (i, want) in [QuickPage.limits, .approvals, .bulbs, .notes, .timers, .controls, .models, .sessions, .home].enumerated() {
        _ = d.scroll(delta: -1, precise: false, phase: .none, momentum: false, at: Double(i))
        if d.page != want { check("pages come in order", false, d.page.rawValue); return lines.joined(separator: "\n") }
    }
    check("pages come in order: sessions, now, limits, approvals, bulbs, pinned notes, timers, controls, local models", true)

    // The panel's tabs and sliders: a swipe steps every so many points, not once per swipe.
    var tabs = ScrollStepper.tabs()
    var moved = 0
    _ = tabs.step(delta: -3, precise: true, phase: .began, momentum: false, at: 0)
    for i in 1...30 { moved += tabs.step(delta: -3, precise: true, phase: .changed, momentum: false, at: Double(i) * 0.01) }
    check("a long swipe over the tabs steps several tabs, one per stretch", moved == 3, "\(moved)")
    check("inertia over the tabs steps nothing", tabs.step(delta: -50, precise: true, phase: .none, momentum: true, at: 1) == 0)
    var slide = ScrollStepper.slider()
    check("each wheel notch over a slider steps it", slide.step(delta: 1, precise: false, phase: .none, momentum: false, at: 0) == -1
          && slide.step(delta: 1, precise: false, phase: .none, momentum: false, at: 0.05) == -1)
    check("a slider moves 5% a step and stops at the ends",
          sliderStep(0.5, by: 1) == 0.55 && sliderStep(0.98, by: 1) == 1 && sliderStep(0.02, by: -1) == 0)
    check("a slider off the 5% grid lands on it", sliderStep(0.43, by: 1) == 0.5)
    check("tabs stop at the ends rather than wrap",
          stepped(["a", "b", "c"], from: "c", by: 1) == nil && stepped(["a", "b", "c"], from: "a", by: 1) == "b")
    let targets = ScrollTargets()
    targets.contentFrame = CGRect(x: 0, y: 100, width: 300, height: 400)
    targets.set("tabs", frame: CGRect(x: 0, y: 60, width: 300, height: 20), inContent: false, stepper: .tabs())
    targets.set("slider", frame: CGRect(x: 0, y: 50, width: 300, height: 20), inContent: true, stepper: .slider())
    check("a slider scrolled up under the header does not catch a scroll", targets.target(at: CGPoint(x: 10, y: 55)) == nil)
    check("the tab row does", targets.target(at: CGPoint(x: 10, y: 65)) == "tabs")
    // the page scrolls under a still pointer until a slider is below it
    let spot = CGPoint(x: 10, y: 300)
    let onPage = targets.owner(at: spot, phase: .began, momentum: false, at: 0)
    targets.set("slider", frame: CGRect(x: 0, y: 290, width: 300, height: 20), inContent: true, stepper: .slider())
    check("a slider passing under the pointer does not take the page's scroll",
          onPage == nil && targets.owner(at: spot, phase: .changed, momentum: false, at: 0.1) == nil
          && targets.owner(at: spot, phase: .none, momentum: true, at: 0.2) == nil)
    check("a scroll that starts on the slider moves it", targets.owner(at: spot, phase: .began, momentum: false, at: 1) == "slider")
    check("a scroll along the tabs stays theirs when the pointer drifts off",
          targets.owner(at: CGPoint(x: 10, y: 65), phase: .began, momentum: false, at: 2) == "tabs"
          && targets.owner(at: CGPoint(x: 10, y: 200), phase: .changed, momentum: false, at: 2.1) == "tabs")
    check("a wheel starts again once the pointer moves",
          targets.owner(at: spot, phase: .none, momentum: false, at: 2.2) == "slider")

    targets.covered = CGRect(x: 0, y: 280, width: 300, height: 40)
    check("a slider hidden behind a held heading leaves the scroll to the page", targets.target(at: spot) == nil)

    // Where the card reopens: the page it last showed, or the first when that page is gone.
    var m = QuickCycle()
    m.show(.bulbs); m.forgetGesture()
    check("a new hover keeps the page the last one showed", m.page == .bulbs, m.page.rawValue)
    m.pages = [.limits, .notes, .home]
    m.show(.bulbs)
    check("a page no longer in the list falls back to the first", m.page == .limits, m.page.rawValue)
    _ = m.scroll(delta: -1, precise: false, phase: .none, momentum: false, at: 0)
    check("scrolling follows the owner's order", m.page == .notes, m.page.rawValue)

    // Hiding a page from the card.
    let hp = QuickCard.hidePlan(pages: [.home, .limits, .notes], current: .limits)
    check("hiding a page turns to the one after it", hp?.next == .notes && hp?.hide == "limits")
    check("hiding the last page turns to the one before it", QuickCard.hidePlan(pages: [.home, .limits], current: .limits)?.next == .home)
    check("the only page cannot be hidden", QuickCard.hidePlan(pages: [.home], current: .home) == nil)

    // The header's focus ring.
    check("a focused control stays unringed until the keyboard is used",
          !QuickState.ringShows(focused: "pill-home", id: "pill-home", keyboardDriven: false))
    check("after Tab the focused control is ringed", QuickState.ringShows(focused: "pill-home", id: "pill-home", keyboardDriven: true))
    check("only the one focused control is ringed",
          ["pill-home", "pill-limits", "hide", "desk", "open"].filter { QuickState.ringShows(focused: "hide", id: $0, keyboardDriven: true) } == ["hide"])
    check("nothing is ringed when nothing is focused",
          !QuickState.ringShows(focused: nil, id: "pill-home", keyboardDriven: true))

    // The dot beside a tab.
    let standing = Problem.hooks(unwired: 8, missing: 1) + [Problem(text: "1 gate is off", tab: "rules", level: .warn)]
    let hookStore = PolicyStore()
    let hook = SystemRow(label: "Hook", state: .ok, note: "missing file")
    hookStore.landCatalog("rules", [SystemGroup(title: "Hook scripts", rows: [hook])], changed: true)
    let warnings = Problem.hooks(in: hookStore)
    check("a new hook warning links the Now badge to the matching rows without an error dot",
          warnings.count == 1 && StatusBadge(problem: warnings[0], index: 0).query == "missing file"
          && Problem.tabMarks(warnings).isEmpty)
    hookStore.landCatalog("rules", [], changed: true)
    check("a repaired hook leaves the badge list at once", Problem.hooks(in: hookStore).isEmpty)
    check("hook and gate warnings put no dot on their tab", Problem.tabMarks(standing).isEmpty)
    check("a failing job does, in red, even beside warnings",
          Problem.tabMarks(standing + [Problem(text: "nightly failed", tab: "runtime", level: .error)]) == ["runtime": .error])
    check("an error on the same tab as a warning shows as the error",
          Problem.tabMarks(standing + [Problem(text: "hook crashed", tab: "rules", level: .error)]) == ["rules": .error])

    // Number keys.
    let order: [QuickPage] = [.home, .limits, .approvals, .bulbs, .notes]
    check("2 opens the second page", QuickCycle.page(forKey: "2", in: order, typing: false) == .limits)
    check("a digit typed into a field turns nothing", QuickCycle.page(forKey: "2", in: order, typing: true) == nil)
    check("0 and keys past the last page turn nothing",
          QuickCycle.page(forKey: "0", in: order, typing: false) == nil && QuickCycle.page(forKey: "6", in: order, typing: false) == nil)
    check("letters turn nothing", QuickCycle.page(forKey: "a", in: order, typing: false) == nil)

    // Where scrolling turns pages.
    check("scrolling over the icon turns pages", QuickCycle.turnsPage(at: .icon, headerBottom: 34))
    check("scrolling over the title bar turns pages", QuickCycle.turnsPage(at: .card(fromTop: 12), headerBottom: 34))
    check("scrolling over the content does not", !QuickCycle.turnsPage(at: .card(fromTop: 90), headerBottom: 34))
    check("scrolling anywhere else does not", !QuickCycle.turnsPage(at: .elsewhere, headerBottom: 34))

    // Limits: the week and the 5h window of Claude and of Codex; no per-model or reserve rows.
    let cl = [UsageWindow(id: "five_hour", label: "5 hours", pct: 10, resetsAt: nil),
              UsageWindow(id: "seven_day", label: "Week", pct: 20, resetsAt: nil),
              UsageWindow(id: "seven_day_opus", label: "Week · opus", pct: 5, resetsAt: nil)]
    let cx = [UsageWindow(id: "codex.primary", label: "5 hours", pct: 1, resetsAt: nil),
              UsageWindow(id: "codex.secondary", label: "Week", pct: 30, resetsAt: nil),
              UsageWindow(id: "gpt-reserve.secondary", label: "Week · gpt-reserve", pct: 2, resetsAt: nil)]
    let bars = QuickCard.limitSources(claude: cl, codex: cx).map { "\($0.name): " + $0.windows.map { "\($0.label) \($0.pct)" }.joined(separator: ", ") }
    check("Settings knows every hover page", PolicyStore.quickPageIDs == QuickPage.allCases.map(\.rawValue))
    check("the mouse-away delay snaps to its steps, 0 included, and tops out at 15 s",
          PolicyStore.clampedLinger(0) == 0 && PolicyStore.clampedLinger(0.4) == 0.5 && PolicyStore.clampedLinger(40) == 15
          && PolicyStore.clampedLinger(7.6) == 8 && PolicyStore.clampedLinger(1) == 0.8)
    check("the new pages start hidden for someone who never saw them",
          PolicyStore.startingHidden(saved: [], seen: ["home", "limits", "approvals", "bulbs", "notes"]) == ["controls", "models"])
    check("the header offers Timers to someone who never changed the page list",
          !PolicyStore.startingHidden(saved: [], seen: []).contains("timers") && QuickPage.allCases.contains(.timers))
    check("Models stays an opt-in page", PolicyStore.startingHidden(saved: [], seen: []).contains("models"))
    let once = UserDefaults(suiteName: "sb-probe-timers-\(getpid())")!
    check("a saved hidden Timers is shown once, and hiding it again afterwards is kept",
          PolicyStore.timersShownOnce(["timers", "models"], defaults: once) == ["models"]
          && PolicyStore.timersShownOnce(["timers", "models"], defaults: once) == ["timers", "models"])
    once.removePersistentDomain(forName: "sb-probe-timers-\(getpid())")
    let tick = StatusBadge(id: "t", icon: "timer", text: "Tea", kind: .info, help: "", until: Date(timeIntervalSince1970: 1000))
    check("a timer badge counts down with the clock, not with when it was made",
          tick.text(at: Date(timeIntervalSince1970: 940)) == "Tea · 1:00" && tick.text(at: Date(timeIntervalSince1970: 970)) == "Tea · 0:30"
          && tick.text(at: Date(timeIntervalSince1970: 1100)) == "Tea · 0:00")
    check("a pinned note's Open and row click carry that note's id",
          NotesNav.focus(forRevealKey: NotesNav.revealKey("abc")) == .open("abc", nil, typing: false)
          && NotesNav.focus(forRevealKey: "timer-abc") == nil)
    check("a page the owner already switched on stays on",
          PolicyStore.startingHidden(saved: ["bulbs"], seen: PolicyStore.quickPageIDs) == ["bulbs"])
    check("a saved page order survives, a gone page drops out, a new one joins at the end",
          PolicyStore.mergedOrder(saved: ["notes", "gone", "home"], all: ["home", "limits", "notes"]) == ["notes", "home", "limits"])
    check("the Sessions page joins a saved order at the front",
          PolicyStore.mergedOrder(saved: ["home", "limits"], all: ["sessions", "home", "limits", "notes"]) == ["sessions", "home", "limits", "notes"])
    check("limits are each source's week then its 5h window, with no per-model or reserve rows",
          bars == ["Claude: Week 20, 5 hours 10", "Codex: Week 30, 5 hours 1"], bars.joined(separator: " | "))
    let badge = StatusBadge(problem: Problem(text: "refresh failed", tab: "runtime", level: .error), index: 0)
    check("a problem badge names its tab and states its sentence until it carries its own words",
          badge.boardName == "Services" && badge.stateText(at: Date()) == "refresh failed" && badge.aspect == .stop)
    check("a badge made without a name reads its whole sentence as the name", tick.boardName == "Tea" && StatusBadge(id: "x", icon: "bell", text: "Whole sentence", kind: .info, help: "").boardName == "Whole sentence")
    check("a countdown badge's state word is the clock", tick.stateText(at: Date(timeIntervalSince1970: 970)) == "0:30")
    check("a Now board over its lines folds the rest behind one more row, and open shows all",
          QuickMetrics.boardSplit(count: 4, open: false) == (4, 0) && QuickMetrics.boardSplit(count: 8, open: false) == (4, 4)
          && QuickMetrics.boardSplit(count: 8, open: true) == (8, 0))
    let many = Array(repeating: "Release work", count: 30)
    let fit = ChipFlow.fitting(many, rows: 2)
    check("thirty chips are cut to what two rows hold", fit > 2 && fit < 12, "\(fit)")
    check("a few short chips all fit", ChipFlow.fitting(["a", "b", "c"], rows: 2) == 3)
    return lines.joined(separator: "\n")
}

extension Problem {
    static func hooks(in store: PolicyStore) -> [Problem] {
        let rows = (store.catalogs["rules"] ?? []).flatMap(\.rows)
        return hooks(unwired: rows.filter { $0.note.hasPrefix("not wired") }.count,
                     missing: rows.filter { $0.note.hasPrefix("missing file") }.count)
    }

    /// The dots beside tab and space names: errors only. A warning such as "8 hook scripts have no event"
    /// is a standing condition that never clears by itself, so a dot for it is furniture; the Now page badge still names it.
    static func tabMarks(_ ps: [Problem]) -> [String: ProblemLevel] {
        levels(ps.filter { $0.level == .error })
    }
}

/// What the card shows and which page it is on; the view follows it.
final class QuickState: ObservableObject {
    @Published var page: QuickPage = .home {
        willSet {
            // which way the turn went, read while the new page draws; going round the end still counts as onward
            guard let a = pages.firstIndex(of: page), let b = pages.firstIndex(of: newValue), a != b else { return }
            let n = pages.count
            forward = (a == n - 1 && b == 0) ? true : (a == 0 && b == n - 1) ? false : b > a
        }
    }
    /// The last page turn went onward through the pages, not back.
    private(set) var forward = true
    /// The pages in the owner's order.
    @Published var pages: [QuickPage] = QuickPage.allCases
    /// How far down the card the title bar ends, measured when it draws;
    /// scrolling above this line turns pages.
    var headerBottom: CGFloat = 34
    @Published var badges: [StatusBadge] = []
    /// The window space this card draws in; each desk panel has its own.
    var space = ScrollTargets.cardSpace
    /// A desk panel: it stays on screen, so it refreshes at a calmer pace than the hover card.
    var onDesk = false
    /// Set by a Tab or arrow key on the card, cleared when the card opens. The header's focus ring
    /// draws only while this is set, so nothing sits ringed just because the card appeared.
    @Published var keyboardDriven = false

    /// The header control that wears the ring: the focused one, and only after the keyboard was used.
    static func ringShows(focused: String?, id: String, keyboardDriven: Bool) -> Bool {
        keyboardDriven && focused == id
    }
}

/// One standard badge for something that needs the owner, coloured by how
/// much: broken, could use a look, waiting on you, or just running.
/// On the Now board it is a row: `name` and `state` are its two words, `detail` a grey word after
/// the name. A badge built without them reads as one sentence in the name.
struct StatusBadge: Identifiable {
    enum Kind { case error, warn, waiting, info }
    let id: String
    let icon: String
    let text: String
    let kind: Kind
    let help: String
    var opens: QuickPage? = nil
    var tab: String? = nil
    /// The search that finds the badge's row in its tab.
    var query: String? = nil
    /// A countdown badge: `text` is its lead ("Tea") and the time left to this moment follows it, redrawn each second.
    var until: Date? = nil
    var name = ""
    var state = ""
    var detail = ""
    /// Number of pushes and asks shown on the Approvals link.
    var count = 0

    /// What the badge says at a moment; a countdown badge reads the time left then.
    func text(at now: Date) -> String {
        guard let until else { return text }
        return "\(text) · \(clock(max(0, until.timeIntervalSince(now))))"
    }

    /// The board row's name: its own word, or the whole sentence for a badge that has none.
    var boardName: String { name.isEmpty ? text : name }

    /// The board row's state word at a moment; a countdown badge reads the time left.
    func stateText(at now: Date) -> String {
        guard let until else { return state }
        return clock(max(0, until.timeIntervalSince(now)))
    }

    /// The signal aspect of its lamp: broken stops, a look or a wait is caution, running is clear.
    var aspect: Aspect {
        switch kind {
        case .error: return .stop
        case .warn, .waiting: return .caution
        case .info: return .clear
        }
    }

    /// Only a state that wants attention is coloured; a running one reads in plain text.
    var stateAspect: Aspect? { kind == .info ? nil : aspect }

    init(id: String, icon: String, text: String, kind: Kind, help: String,
         opens: QuickPage? = nil, tab: String? = nil, query: String? = nil, until: Date? = nil,
         name: String = "", state: String = "", detail: String = "", count: Int = 0) {
        self.id = id; self.icon = icon; self.text = text; self.kind = kind; self.help = help
        self.opens = opens; self.tab = tab; self.query = query; self.until = until
        self.name = name; self.state = state; self.detail = detail; self.count = count
    }

    /// A problem names its tab and says its sentence, until the problem carries a name and state of its own.
    init(problem p: Problem, index: Int) {
        self.init(id: "problem-\(index)", icon: p.level.icon, text: p.text, kind: p.level == .error ? .error : .warn,
                  help: p.text, tab: p.tab, query: p.query, name: Names.tab(p.tab), state: p.text)
    }
}

/// The tabs the Now page offers as shortcuts, in grid order.
let quickLaunchTabs: [(id: String, title: String)] = [
    ("agents", "Agents"), ("rules", "Hooks"), ("notes", "Notes"),
    ("timers", "Timers"), ("controls", "Controls"), ("system", "Machine"),
]

extension View {
    /// A header control's own focus ring in place of the system one, which sat on the first icon
    /// as soon as the card opened. Drawn only for the focused control after a Tab or arrow key.
    func headerRing(_ id: String, _ focus: FocusState<String?>.Binding, _ state: QuickState, radius: CGFloat = 5) -> some View {
        focusEffectDisabled().focused(focus, equals: id)
            .keyRing(QuickState.ringShows(focused: focus.wrappedValue, id: id, keyboardDriven: state.keyboardDriven), radius: radius)
    }
}

/// Sizes the card keeps whatever page or data it shows.
enum QuickMetrics {
    /// One line of a board, the foot's rows and the waiting slots.
    static var row: CGFloat { sc(26) }
    /// The card's height in base points: the Now page's height with a full board, found from a
    /// `--natural` frame at Small. It never changes with the page or the data; a page that is
    /// longer scrolls inside the card.
    static let cardHeight: CGFloat = 363
    /// How many lines the Now board holds before it says how many more there are.
    static let boardLines = 5
    /// The most waiting rows the foot shows; it takes no room while nothing waits.
    static let waitingSlots = 2

    /// The board's rows split into those drawn and how many are folded behind "+N more".
    /// A board over `lines` keeps one line for the "more" row.
    static func boardSplit(count: Int, lines: Int = boardLines, open: Bool) -> (shown: Int, hidden: Int) {
        guard count > lines, !open else { return (count, 0) }
        return (lines - 1, count - (lines - 1))
    }
}

/// The hover card: a header with a pill for every page, the page in an area that scrolls inside
/// a card of one fixed height, and a foot that is the same under every page.
struct QuickCard: View {
    @ObservedObject var state: QuickState
    @Namespace private var pillSpace
    @ObservedObject var policy: PolicyStore
    @ObservedObject var usage: UsageStore
    @ObservedObject var lights: LightsStore
    @ObservedObject var notes: NotesStore
    @ObservedObject var timers: TimerStore = .shared
    @ObservedObject var controls: ControlsStore
    @ObservedObject var sessions: SessionsStore = .shared
    @ObservedObject var history: NowHistory = .shared
    var previewEvents: [NowItem]? = nil
    let openTab: (String) -> Void
    /// Opens a tab with its search filled in, so the row a badge names is in view.
    var openSearch: (String, String) -> Void = { _, _ in }
    /// Opens a tab and lands on one row there, flashing it.
    var openReveal: (String, String) -> Void = { _, _ in }
    /// Pins a page to the desktop as a desk panel.
    var pin: ((QuickPage) -> Void)? = nil
    /// Why the footer's Hub button could not open the hub, if it could not.
    @State private var hubFailed: String?
    /// Which header control the keyboard is on; at most one, so at most one ring.
    @FocusState private var focus: String?
    /// The optional Status list can expand without changing the five-item board.
    @State private var boardOpen = false
    @State private var showStatus = false
    @Environment(\.look) private var look

    /// A headless frame draws the card at its content's own height, to measure what the fixed height should be.
    static var naturalHeight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.onDesk {
                // a desk panel names its page in its own title row and keeps its own size
                page.id(state.page).transition(Motion.turn(forward: state.forward))
                    .padding(.horizontal, sc(10)).padding(.top, sc(6)).padding(.bottom, sc(10))
                    .scrollContentFrame().environment(\.panelSpace, state.space)
            } else {
                header.padding(.horizontal, sc(10)).frame(height: sc(38))
                    .background(GeometryReader { g in
                        Color.clear.onAppear { state.headerBottom = g.frame(in: .named(state.space)).maxY + 5 }
                    })
                KitRule()
                pageArea
                foot
            }
        }
        // the hover card is a fixed width and height; a pinned page fills the window it is given
        .frame(width: state.onDesk ? nil : sw(320),
               height: state.onDesk || Self.naturalHeight ? nil : sc(QuickMetrics.cardHeight), alignment: .top)
        .frame(minWidth: state.onDesk ? sw(320) : nil, maxWidth: state.onDesk ? .infinity : nil, alignment: .leading)
        .animation(Motion.fast, value: state.page)
        .coordinateSpace(name: state.space)
        .environment(\.cardSpace, state.space)
    }

    /// The page, top-aligned in the room between header and foot; a longer page scrolls there.
    @ViewBuilder private var pageArea: some View {
        let content = page.padding(.horizontal, sc(10)).padding(.top, sc(4)).padding(.bottom, sc(8))
        if Self.naturalHeight {
            content.id(state.page)
        } else {
            // the wheel steps a slider only where the slider shows, so the scrolling area marks its frame
            ScrollView(.vertical) { GroupDocument { content } }
                .scrollContentFrame().environment(\.panelSpace, state.space)
                .id(state.page).transition(Motion.turn(forward: state.forward))
                .frame(maxHeight: .infinity)
        }
    }

    /// Each page wears the line colour of the space its full tab lives in.
    private var lineSpace: String { Visibility.space(of: state.page.tab ?? "") ?? "claude" }

    private var page: some View {
        VStack(alignment: .leading, spacing: sc(6)) {
            switch state.page {
            case .sessions: SessionsPage(store: sessions)
            case .home: home
            case .limits: limits
            case .approvals: approvals
            case .bulbs: bulbs
            case .notes: pinned
            case .timers: timerPage
            case .controls: controlsPage
            case .models: modelsPage
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .environment(\.lineSpace, lineSpace)
        // a page's sections fold under the page they are on, on the card and on a desk panel alike
        .environment(\.foldScope, "card." + state.page.rawValue)
    }

    /// One pill per page, the panel's tab grammar in small: an icon each, the
    /// current one also named, a click or its number key goes there.
    private var header: some View {
        HStack(spacing: 4) {
            if !state.onDesk { pills }
            Spacer(minLength: 4)
            if !state.onDesk, let plan = QuickCard.hidePlan(pages: state.pages, current: state.page) {
                Button {
                    state.page = plan.next
                    policy.hiddenQuickPages.insert(plan.hide)
                } label: {
                    Image(systemName: "eye.slash").font(.sbIcon(12, weight: .medium))
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary).headerRing("hide", $focus, state)
                .help("Hide \(state.page.title); Settings, Hover card restores it")
            }
            if let pin, !state.onDesk {
                Button { pin(state.page) } label: {
                    // a floating window, not a pin: a pin is what notes carry
                    Image(systemName: "pip.enter").font(.sbIcon(12, weight: .medium))
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary).headerRing("desk", $focus, state)
                .help("Pin \(state.page.title) to the desktop")
            }
            if let tab = state.page.tab {
                Button { openTab(tab) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.sbIcon(12, weight: .medium))
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary).headerRing("open", $focus, state)
                .help("Open \(state.page.title) in the panel")
            } else {
                // Now has no tab of its own; its button opens the hover card's own settings
                Button { openSearch("settings", "hover") } label: {
                    Image(systemName: "gearshape").font(.sbIcon(12, weight: .medium))
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary).headerRing("gear", $focus, state)
                .footerTip("Hover card settings")
            }
        }
    }

    /// Hiding the page on show: the page to turn to first (the one after it, else the one before) and the id to hide.
    /// Nothing when it is the only page, so the card always has one.
    static func hidePlan(pages: [QuickPage], current: QuickPage) -> (next: QuickPage, hide: String)? {
        guard pages.count > 1, let i = pages.firstIndex(of: current) else { return nil }
        return (pages[i + 1 < pages.count ? i + 1 : i - 1], current.rawValue)
    }

    /// How many things on a page wait on the owner, for the count on its pill.
    private func needCount(_ p: QuickPage) -> Int {
        switch p {
        case .approvals: return policy.needsWaiting
        case .sessions: return sessions.counts.needsYou
        default: return 0
        }
    }

    private var pills: some View {
        HStack(spacing: 4) {
            ForEach(Array(state.pages.enumerated()), id: \.element) { i, p in
                let on = p == state.page
                Button { state.page = p } label: {
                    Image(systemName: p.icon).font(.sbIcon(10, weight: .semibold))
                    .frame(width: si(24), height: si(20))
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    // the highlight travels from pill to pill rather than jumping
                    .background {
                        if on { Capsule().fill(look.line(lineSpace).color.opacity(0.4)).matchedGeometryEffect(id: "pill", in: pillSpace) }
                    }
                    .foregroundStyle(on ? .primary : .secondary)
                    .contentShape(Capsule())
                    .overlay(alignment: .topTrailing) {
                        let n = needCount(p)
                        if n > 0 { TabBadge(count: n).offset(x: 5, y: -5) }
                    }
                }
                .buttonStyle(.plain).headerRing("pill-" + p.rawValue, $focus, state, radius: 11).help("\(p.title) (\(i + 1))")
            }
        }
        .fixedSize()
    }

    // ── Now ─────────────────────────────────────────────────────────────────
    private var home: some View {
        let tabs = quickLaunchTabs.filter { !policy.hiddenTabs.contains($0.id) }.prefix(6)
        let all = state.badges.filter { $0.id != "approvals" }
        let split = QuickMetrics.boardSplit(count: all.count, open: boardOpen)
        return VStack(alignment: .leading, spacing: sc(6)) {
            TimelineView(.periodic(from: .now, by: timers.running.isEmpty ? 10 : 1)) { tick in
                let items = nowItems(at: tick.date)
                KitFoldSection(title: "Board", count: items.isEmpty ? nil : items.count, lamp: items.first?.aspect) {
                    if items.isEmpty { empty(state.badges.contains { [.waiting, .error, .warn].contains($0.kind) } ? "Nothing new" : "All quiet") }
                    else {
                        VStack(spacing: 0) {
                            ForEach(items) { item in notice(item, now: tick.date) }
                        }
                    }
                }
            }
            links(Array(tabs))
            HStack {
                if !all.isEmpty {
                    Button { showStatus.toggle() } label: {
                        Label("Status", systemImage: showStatus ? "chevron.up" : "chevron.down")
                    }.help("Show ongoing conditions, reminders and running timers")
                }
                Spacer()
                if let n = state.badges.first(where: { $0.id == "approvals" })?.count, n > 0 {
                    Button { state.page = .approvals } label: {
                        Label("Approvals · \(n)", systemImage: "hand.raised")
                    }.footerTip("Open waiting approvals")
                }
            }.buttonStyle(.plain).font(PT.caption).foregroundStyle(.secondary)
            if showStatus {
                ForEach(all.prefix(split.shown)) { b in boardRow(b) }
                if all.count > QuickMetrics.boardLines {
                    Button(boardOpen ? "Show fewer" : "Show \(split.hidden) more") { boardOpen.toggle() }
                        .buttonStyle(.link).font(PT.caption)
                }
            }
        }
    }

    private func nowItems(at now: Date) -> [NowItem] {
        if let previewEvents { return NowItem.top(previewEvents, at: now) }
        let chosen = policy.hoverItems
        var items = history.events.values.filter {
            guard case let .row(tab, _) = $0.target else { return false }
            if tab == "controls" && Visibility.sectionHidden("controls", "Bluetooth") { return false }
            return chosen.contains(tab == "runtime" ? .services : .problems)
        }
        if chosen.contains(.timers) {
            items += timers.running.map { .timer(id: $0.id, title: $0.label, end: $0.fireAt) }
        }
        if sessions.failure == nil, let scan = sessions.lastScan, now.timeIntervalSince(scan) < 90 {
            items += sessions.sessions.compactMap(NowItem.session)
        }
        for source in Self.limitSources(claude: usage.claude, codex: usage.codex) {
            guard let date = source.asOf(usage) else { continue }
            for window in source.windows {
                if let item = history.limit(window, read: date, now: now) { items.append(item) }
            }
        }
        return NowItem.top(items.filter {
            if case let .row(tab, _) = $0.target { return !policy.hiddenTabs.contains(tab) }
            return true
        }, at: now)
    }

    private func notice(_ item: NowItem, now: Date) -> some View {
        let age = Int(now.timeIntervalSince(item.at) / 60)
        let word = item.rank == .timer ? clock(item.expires.timeIntervalSince(now)) :
            item.word + (age > 0 && item.rank != .limit && item.rank != .reset ? " · \(age)m ago" : "")
        func open() {
            switch item.target {
            case let .row(tab, key):
                if tab == "runtime" || tab == "schedules" {
                    policy.queries[tab] = item.name
                    policy.queries[tab + "::scope"] = "all"
                }
                openReveal(tab, key)
            case let .session(id):
                if let s = sessions.sessions.first(where: { $0.id == id }) {
                    SessionActions.openTranscript(s) { hubFailed = $0 }
                }
            }
        }
        return KitBoardRow(lamp: item.aspect, name: item.name, state: word,
                           tint: item.aspect == .idle || item.aspect == .clear ? nil : item.aspect,
                           slot: { chevron("chevron.right") })
            .onTap(open).slotShown().slotWidth(sc(16)).rowHelp(item.name + " · " + word)
            .background(RoundedRectangle(cornerRadius: sc(8)).fill(look.word(.stop).color.opacity(item.rank == .failed ? 0.09 : 0)))
            .onMiddleClick("now-" + item.id, space: state.space, open)
    }

    private func boardRow(_ b: StatusBadge) -> some View {
        var row = KitBoardRow(lamp: b.aspect, name: b.boardName, small: b.detail.isEmpty ? nil : b.detail,
                              state: b.until == nil && !b.state.isEmpty ? b.state : nil, tint: b.stateAspect,
                              slot: { chevron("chevron.right") })
            .onTap {
                if let p = b.opens { state.page = p }
                else if let t = b.tab { if let q = b.query { openSearch(t, q) } else { openTab(t) } }
            }
            .rowHelp(b.help).slotShown().slotWidth(sc(18))
        if b.until != nil {
            row = row.stateView(LiveClock(every: 1) { now in
                Text(b.stateText(at: now)).font(PT.label.monospacedDigit()).lineLimit(1).fixedSize()
            })
        }
        // a middle click always goes to the full tab, even for a badge that opens a hover page
        return row.onMiddleClick("badge-" + b.id, space: state.space) {
            if let t = b.tab ?? b.opens?.tab { if let q = b.query { openSearch(t, q) } else { openTab(t) } }
        }
    }

    private func chevron(_ name: String) -> some View {
        Image(systemName: name).font(.sbIcon(9, weight: .semibold)).foregroundStyle(.tertiary)
    }

    /// The tabs used most as underlined words, each underline in the line colour of the space it lives in.
    private func links(_ tabs: [(id: String, title: String)]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { i, t in
                if i > 0 { Spacer(minLength: 0) }
                Button { openTab(t.id) } label: {
                    Text(t.title).font(.sb(11.5)).lineLimit(1).foregroundStyle(.secondary)
                        .padding(.horizontal, sc(4)).padding(.top, 3).padding(.bottom, 5)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(look.line(Visibility.space(of: t.id) ?? "").color.opacity(0.85)).frame(height: 2)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(KitPressStyle(radius: 3)).help("Open \(t.title) in the panel")
            }
        }
        .padding(.top, sc(2))
    }

    // ── Limits ──────────────────────────────────────────────────────────────
    /// One block per source, each window it reports with its bar and the posts that act on it,
    /// then the two switches that decide which windows are watched.
    private var limits: some View {
        let sources = QuickCard.limitSources(claude: usage.claude, codex: usage.codex)
        let tab = UsageTabView(part: .claude, usage: usage, policy: policy)
        return VStack(alignment: .leading, spacing: sc(6)) {
            if sources.isEmpty { empty("No limits read yet") }
            ForEach(sources, id: \.name) { src in
                KitFoldSection(title: src.name, trailing: {
                    if let d = src.asOf(usage) {
                        Text(relative(d, now: Date())).font(PT.caption).foregroundStyle(look.faint.color)
                            .help("Read " + d.formatted(date: .abbreviated, time: .shortened))
                    }
                }, content: {
                    KitCard(board: true) {
                        VStack(spacing: 0) {
                            ForEach(Array(src.windows.enumerated()), id: \.element.id) { i, w in
                                if i > 0 { KitRule() }
                                limitWindow(w, in: tab, codex: src.name == "Codex")
                            }
                        }
                    }
                })
            }
            watching
        }
        .onAppear { usage.loadClaude() }   // fresh numbers even when the Limits hover item is off
    }

    private func limitWindow(_ w: UsageWindow, in tab: UsageTabView, codex: Bool) -> some View {
        let t = tab.thresholds(for: w)
        let week = w.id.contains("seven") || w.label == "Week"
        return VStack(alignment: .leading, spacing: 0) {
            UsageWindowBlock(window: w, now: policy.now, ring: tab.ring(w, posts: true), size: week ? .regular : .small,
                             resets: codex && week ? usage.codexResets : [])
            if !t.posts.isEmpty {
                HStack(spacing: sc(12)) {
                    ForEach(t.posts) { post in
                        HStack(spacing: 5) {
                            KitLamp(aspect: post.aspect, hold: post.hold)
                            Text("\(post.name) \(post.pct)").lineLimit(1)
                        }
                    }
                }
                .font(.sb(11.5)).foregroundStyle(.secondary)
                .padding(.horizontal, sc(12)).padding(.bottom, sc(7))
            }
        }
    }

    /// The two switches that say which Claude windows the limits act on, read here and changed in Usage.
    @ViewBuilder private var watching: some View {
        let rows: [(String, Bool)] = ["ops.usage_watch_7d", "ops.usage_watch_5h"].compactMap { key in
            guard let item = policy.items.first(where: { $0.key == key }) else { return nil }
            var on = item.value != .text("off") && item.value != .text("block")
            if case .toggle(let onValue, _) = item.kind { on = item.value == .text(onValue) }
            return (Names.usageRows[key] ?? item.label, on)
        }
        if !rows.isEmpty {
            KitFoldSection(title: "Watching") {
                KitCard(board: true) {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                            if i > 0 { KitRule() }
                            KitBoardRow(lamp: r.1 ? .clear : .idle, name: r.0, state: r.1 ? "On" : "Off", slot: { chevron("chevron.right") })
                                .onTap { openTab("usage") }.slotShown().slotWidth(sc(18)).rowHelp("Change it in Usage")
                        }
                    }
                }
            }
        }
    }

    /// The windows the owner acts on, by source: the week and the 5h window of Claude and of Codex.
    /// Per-model and reserve windows stay in the Usage tab.
    static func limitSources(claude: [UsageWindow], codex: [UsageWindow]) -> [LimitSource] {
        func pick(_ ws: [UsageWindow], _ keep: (UsageWindow) -> Bool) -> [UsageWindow] {
            let kept = ws.filter(keep)
            return kept.filter { $0.label == "Week" || $0.id == "seven_day" } + kept.filter { !($0.label == "Week" || $0.id == "seven_day") }
        }
        let c = pick(claude) { $0.id == "five_hour" || $0.id == "seven_day" }
        let x = pick(codex) { $0.id.hasPrefix("codex.") && ($0.label == "Week" || $0.label == "5 hours") }
        return [LimitSource(name: "Claude", windows: c), LimitSource(name: "Codex", windows: x)].filter { !$0.windows.isEmpty }
    }

    // ── Approvals ───────────────────────────────────────────────────────────
    /// The Approvals tab's groups in its order; only pushes and asks a live
    /// session waits on carry the yellow hand.
    private var approvals: some View {
        // what ended sessions left behind is housekeeping, and stays in the panel
        let groups = policy.needGroups.filter { $0.title != "Ended sessions" }.map { ($0.title, $0.rows.filter { !$0.buttons.isEmpty }) }.filter { !$0.1.isEmpty }
        let total = groups.reduce(0) { $0 + $1.1.count }
        // at most five rows in all, taken group by group in the tab's order
        var left = 5
        let shown: [(String, [SystemRow])] = groups.compactMap { title, rows in
            let take = Array(rows.prefix(left)); left -= take.count
            return take.isEmpty ? nil : (title, take)
        }
        return VStack(alignment: .leading, spacing: sc(6)) {
            if groups.isEmpty { empty("Nothing waits on you") }
            ForEach(shown, id: \.0) { title, rows in
                KitFoldSection(title: title, count: rows.count) {
                    KitCard(board: true) {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                                if i > 0 { KitRule() }
                                QuickNeedRow(row: r, waiting: title == "Pushes" || title == "Policy asks" || title == "Claude asks")
                                    .onMiddleClick("qneed-" + (r.key ?? r.label), space: state.space) {
                                        openReveal("approvals", r.key ?? r.label)
                                    }
                            }
                        }
                    }
                }
            }
            if total > 5 { more(total - 5, tab: "approvals") }
        }
    }

    // ── The foot, under every page ──────────────────────────────────────────
    /// One line: the hub, then the Claude week. A push, ask or Claude prompt waiting on the owner adds a line above it, when
    /// that is switched on, and only while something waits.
    private var foot: some View {
        // only what a live session waits on; leftovers from ended sessions stay in the panel
        let live: Set<String> = ["Pushes", "Policy asks", "Claude asks"]
        let rows = policy.needGroups.filter { live.contains($0.title) }.flatMap { g in g.rows.filter { !$0.buttons.isEmpty } }
        return VStack(alignment: .leading, spacing: 0) {
            KitRule()
            if policy.approvalsUnderEveryPage, state.page != .approvals {
                ForEach(0..<min(rows.count, QuickMetrics.waitingSlots), id: \.self) { i in waitingSlot(i, of: rows) }
            }
            HStack(spacing: sc(8)) {
                Button { hubFailed = nil; SessionActions.openHub { hubFailed = $0 } } label: {
                    Image(systemName: "rectangle.grid.2x2").font(.sbIcon(12)).frame(width: si(18), height: sc(22)).contentShape(Rectangle())
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Hub")
                .help("The session board; middle-click for the browser")
                .onMiddleClick("fhub", space: state.space) { hubFailed = nil; SessionActions.openHub(inBrowser: true) { hubFailed = $0 } }
                if let f = hubFailed {
                    Text(f).font(.sb(10.5)).foregroundStyle(look.word(.stop).color).lineLimit(1).help(f)
                    Spacer(minLength: 0)
                } else { week }
            }
            .padding(.horizontal, sc(12)).frame(height: QuickMetrics.row)
        }
        .onAppear { if previewEvents == nil { usage.loadClaude() } }
    }

    /// One of the foot's waiting lines: a row, or "+N more" in the last when more wait.
    @ViewBuilder private func waitingSlot(_ i: Int, of rows: [SystemRow]) -> some View {
        let last = QuickMetrics.waitingSlots - 1
        Group {
            if rows.count > QuickMetrics.waitingSlots && i == last {
                KitBoardRow(lamp: .caution, name: "+\(rows.count - last) more", slot: { chevron("chevron.right") })
                    .onTap { state.page = .approvals }.slotShown().slotWidth(sc(18)).rowHelp("Open the Approvals page")
            } else if i < rows.count {
                QuickNeedRow(row: rows[i], compact: true)
                    .onMiddleClick("fneed-" + (rows[i].key ?? rows[i].label), space: state.space) { openReveal("approvals", rows[i].key ?? rows[i].label) }
            }
        }
        .frame(height: QuickMetrics.row)
    }

    /// The Claude week as a thin bar, its figure and when it resets.
    private var week: some View {
        let w = usage.claude.first { $0.id == "seven_day" }
        return HStack(spacing: sc(8)) {
            if let w {
                KitWeekBar(ring: .init(pct: w.pct, hue: look.rings.week, warn: usage.warnPct, danger: usage.dangerPct), size: .strip).frame(maxWidth: .infinity)
                Text("\(w.pct)%").font(.sb(11.5, weight: .semibold).monospacedDigit()).frame(width: sw(34), alignment: .trailing)
                Text(w.resetsAt.map { $0 > Date() ? countdownText(to: $0, now: Date()) : "" } ?? "")
                    .font(.sb(11.5)).foregroundStyle(.secondary).lineLimit(1).frame(width: sw(54), alignment: .trailing)
            } else {
                Text("Not read").font(.sb(11.5)).foregroundStyle(look.faint.color)
                Spacer(minLength: 0)
            }
        }
        .footerTip("Claude's weekly limit")
    }

    // ── Lights ──────────────────────────────────────────────────────────────
    /// Lights that are on, or were on in the last two hours, as rows; the rest as chips.
    /// A middle click on either opens the light in the Lights tab and flashes it there.
    private var bulbs: some View {
        let rows = lights.bulbs.filter { LightsStore.keepsRow($0, lastOn: lights.lastOn[$0.mac]) }
        let chips = lights.bulbs.filter { !LightsStore.keepsRow($0, lastOn: lights.lastOn[$0.mac]) }
        return VStack(alignment: .leading, spacing: sc(6)) {
            if lights.bulbs.isEmpty { empty(lights.discovering ? "Looking for bulbs" : "No bulbs found") }
            if !rows.isEmpty {
                KitFoldSection(title: Names.page("bulbs"), count: rows.count) {
                    Group {
                        VStack(spacing: sc(4)) {
                            ForEach(rows) { b in
                                QuickBulbRow(bulb: b, lights: lights, lastOn: lights.lastOn[b.mac])
                                    .onMiddleClick("qbulb-" + b.mac, space: state.space) { openReveal("home", BulbRow.revealKey(b.mac)) }
                            }
                        }
                    }
                }
            }
            if !chips.isEmpty {
                ChipFlow(items: chips.map { b in
                    ChipItem(id: b.mac, icon: "lightbulb", text: b.title, enabled: b.reachable && !lights.busy.contains(b.mac),
                             help: b.reachable ? "Turn \(b.title) on. Middle-click to open it in Lights." : "\(b.title) is not answering",
                             middle: { openReveal("home", BulbRow.revealKey(b.mac)) }) { lights.set(b, ["state=on"]) }
                })
            }
        }
        .onAppear {
            // lights are scanned when their tab opens; a page reached first, or a
            // list older than five minutes, scans now
            if !lights.discovering, (lights.lastScan?.timeIntervalSinceNow ?? -.infinity) < -300 { lights.discover() }
        }
    }

    // ── Notes ───────────────────────────────────────────────────────────────
    private var pinned: some View {
        // pinned notes and ones edited in the last two hours are rows; the rest are chips
        let live = notes.live
        // one file read per note per draw
        let row = Dictionary(live.map { ($0.id, Note.keepsRow(pinned: $0.pinned, modified: $0.modified)) }, uniquingKeysWith: { a, _ in a })
        let pins = live.filter { row[$0.id] == true }
        let rest = live.filter { row[$0.id] != true }
        let pinnedRows = pins.filter(\.pinned), recent = pins.filter { !$0.pinned }
        return VStack(alignment: .leading, spacing: sc(6)) {
            if pins.isEmpty { empty("No pinned notes. Pin one below or in the Notes tab.") }
            if !pinnedRows.isEmpty { noteList("Pinned", pinnedRows) }
            if !recent.isEmpty { noteList("Recent", recent) }
            createButton("New note", tab: "notes")
            if !rest.isEmpty {
                ChipFlow(items: rest.map { n in
                    ChipItem(id: n.id, icon: "pin", text: chipLabel(n.heading), enabled: true, help: "Pin \u{201C}\(n.heading)\u{201D}. Middle-click to open it in Notes.",
                             middle: { openReveal("notes", NotesNav.revealKey(n.id)) }) {
                        var m = n; m.pinned = true; notes.update(m)
                    }
                }, overflow: { more in
                    ChipItem(id: "more", icon: "ellipsis", text: "\(more) more", enabled: true, help: "Open the Notes tab") { openTab("notes") }
                })
            }
        }
    }

    private func noteList(_ title: String, _ list: [Note]) -> some View {
        KitFoldSection(title: title, count: list.count) {
            KitCard(board: true) {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, n in
                        if i > 0 { KitRule() }
                        noteRow(n)
                    }
                }
            }
        }
    }

    /// A note as a board line: its colour as a flat dot (never a lamp), its title, and open, copy and pin always drawn.
    private func noteRow(_ n: Note) -> some View {
        KitBoardRow(lamp: .idle, name: n.heading, slot: {
            HStack(spacing: sc(7)) {
                Button { openReveal("notes", NotesNav.revealKey(n.id)) } label: { Image(systemName: "square.and.pencil").font(.sbIcon(10.5)) }
                    .buttonStyle(.borderless).help("Open the note to read or edit")
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(n.content, forType: .string)
                } label: { Image(systemName: "doc.on.doc").font(.sbIcon(10.5)) }
                    .buttonStyle(.borderless).footerTip("Copy the note")
                Button { var m = n; m.pinned.toggle(); notes.update(m) } label: {
                    Image(systemName: n.pinned ? "pin.slash" : "pin").font(.sbIcon(10.5))
                }
                .buttonStyle(.borderless).help(n.pinned ? "Unpin" : "Pin")
            }
            .foregroundStyle(.secondary)
        })
        .mark(noteMark(n))
        .onTap { openReveal("notes", NotesNav.revealKey(n.id)) }
        .rowHelp("Open the note").slotShown().slotWidth(sc(62))
        .onMiddleClick("qnote-" + n.id, space: state.space) { openReveal("notes", NotesNav.revealKey(n.id)) }
    }

    @ViewBuilder private func noteMark(_ n: Note) -> some View {
        if let c = n.color {
            Circle().fill(timerColor(c)).frame(width: si(8), height: si(8)).help(n.pinned ? "Pinned" : "Edited in the last two hours")
        } else {
            Image(systemName: n.pinned ? "pin.fill" : "clock.arrow.circlepath").font(.sbIcon(9.5)).foregroundStyle(.secondary)
                .help(n.pinned ? "Pinned" : "Edited in the last two hours")
        }
    }

    // ── Timers ──────────────────────────────────────────────────────────────
    private var timerPage: some View {
        let running = timers.timers.filter(\.running)
        let ringing = timers.timers.filter { timers.ringing.contains($0.id) }
        return VStack(alignment: .leading, spacing: sc(6)) {
            if running.isEmpty && ringing.isEmpty { empty("No timers running") }
            if !ringing.isEmpty {
                KitFoldSection(title: "Ringing", count: ringing.count) {
                    KitCard(board: true) {
                        VStack(spacing: 0) {
                            ForEach(Array(ringing.enumerated()), id: \.element.id) { i, t in
                                if i > 0 { KitRule() }
                                KitBoardRow(lamp: .caution, name: t.label).slotWidth(0)
                                    .mark(Image(systemName: "bell.and.waves.left.and.right.fill").font(.sbIcon(10.5)).foregroundStyle(timerColor(t.color)))
                                    .stateView(HStack(spacing: sc(5)) {
                                        Button { timers.stopRinging(t.id) } label: { Label("Stop", systemImage: "bell.slash.fill") }
                                            .buttonStyle(.borderedProminent).tint(timerColor(t.color)).sbControlSize(.small).footerTip("Stop the ring")
                                        Button { timers.extend(t, by: 60) } label: { Label("1 min", systemImage: "plus") }
                                            .sbControlSize(.small).footerTip("One more minute")
                                    }, tappable: false)
                            }
                        }
                    }
                }
            }
            if !running.isEmpty {
                KitFoldSection(title: "Running", count: running.count) {
                    KitCard(board: true) {
                        VStack(spacing: 0) {
                            ForEach(Array(running.enumerated()), id: \.element.id) { i, t in
                                if i > 0 { KitRule() }
                                runningRow(t)
                            }
                        }
                    }
                }
            }
            createButton("New timer", tab: "timers")
            if !timers.recent.isEmpty {
                ChipFlow(items: timers.recent.map { r in
                    ChipItem(id: "again-" + r.label + "\(r.seconds)", icon: "arrow.clockwise", text: "\(clock(r.seconds)) \(r.label)",
                             enabled: true, help: "Start \(r.label) again for \(clock(r.seconds))") {
                        timers.add(label: r.label, color: r.color, fireAt: Date().addingTimeInterval(r.seconds))
                    }
                })
            }
        }
    }

    /// A running timer: its colour as a flat dot, its name, the time left ticking, and a minute more or stop.
    private func runningRow(_ t: SBTimer) -> some View {
        KitBoardRow(lamp: .clear, name: t.label, slot: {
            HStack(spacing: sc(6)) {
                Button { timers.extend(t, by: 60) } label: { Image(systemName: "plus.circle").font(.sbIcon(11)) }
                    .buttonStyle(.borderless).footerTip("Add a minute")
                Button { timers.remove(t) } label: { Image(systemName: "xmark.circle").font(.sbIcon(11)) }
                    .buttonStyle(.borderless).footerTip("Stop it")
            }
            .foregroundStyle(.secondary)
        })
        .mark(Circle().fill(timerColor(t.color)).frame(width: si(8), height: si(8)))
        .stateView(LiveClock(every: 1) { now in
            Text(clock(t.fireAt.timeIntervalSince(now))).font(.sb(12, weight: .semibold).monospacedDigit()).lineLimit(1).fixedSize()
        }, tappable: false)
        .slotShown().slotWidth(sc(44))
        .rowHelp("Scroll to add or take away a minute. Middle-click to open it in Timers.")
        // the wheel over a timer moves it a minute a notch; a middle click opens it in the tab
        .scrollSteps("q-timer-" + t.id, inContent: true, card: state.space, stepper: .slider()) { st in timers.nudge(t, minutes: -st) }
        .onMiddleClick("qtimer-" + t.id, space: state.space) { openReveal("timers", "timer-" + t.id) }
    }

    /// The create action on a page: opens the full tab, whose create field takes the keyboard on open.
    private func createButton(_ title: String, tab: String) -> some View {
        Button { openTab(tab) } label: { Label(title, systemImage: "plus") }
            .buttonStyle(.borderedProminent).tint(look.line(Visibility.space(of: tab) ?? "").color).sbControlSize(.small)
            .help("\(title): opens the panel with the input ready")
    }

    // ── Controls ────────────────────────────────────────────────────────────
    private var controlsPage: some View {
        ControlCards(controls: controls, card: state.space)
            .onAppear { if !Front.quiet { controls.load(devices: controls.mac.devices != nil) } }
    }

    // ── Local models ────────────────────────────────────────────────────────
    /// The Services tab's Models rows as they are, so the keep-loaded menu and buttons work here too.
    private var modelsPage: some View {
        let group = policy.systemGroups.first { $0.title == "Models" }
        return VStack(alignment: .leading, spacing: sc(6)) {
            if let st = group?.status {
                ReadingStatus(state: st, retry: { policy.requestSystemRefresh() })
            }
            if let g = group, !g.rows.isEmpty {
                KitCard {
                    VStack(spacing: 0) {
                        ForEach(Array(g.rows.enumerated()), id: \.element.id) { i, r in
                            if i > 0 { KitRule() }
                            SystemRowView(row: r, store: policy)
                        }
                    }
                }
            } else if group?.status == nil {
                // A failed read still makes the group, with its status; none at all means not read yet or no suite.
                if policy.systemReadOnce { empty("No local models suite on this Mac") } else { ReadingStatus(state: .loading) }
            }
        }
    }

    /// A chip names a note by its first few words, ending at a word; the full
    /// title is in the chip's tooltip.
    private func chipLabel(_ title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "Untitled" }
        var out = ""
        for w in t.split(separator: " ") {
            if !out.isEmpty && out.count + w.count + 1 > 18 { break }
            out += (out.isEmpty ? "" : " ") + w
        }
        return out
    }

    private func empty(_ s: String) -> some View {
        Text(s).font(.sb(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func more(_ n: Int, tab: String) -> some View {
        Button { openTab(tab) } label: { Text("\(n) more in the panel").font(.sb(11)) }.buttonStyle(.link)
    }
}

/// One source's windows on the Limits page, in the order the page draws them.
struct LimitSource {
    let name: String
    let windows: [UsageWindow]
    /// When the source was last read.
    func asOf(_ usage: UsageStore) -> Date? { name == "Codex" ? usage.codexAsOf : usage.claudeAsOf }
}

/// One waiting push or ask as a line of the board, with the same Approve and Cancel the Approvals tab has,
/// always drawn. `compact` is the foot's fixed line: a failure then replaces the name rather than adding a line.
struct QuickNeedRow: View {
    let row: SystemRow
    /// A live session waits on it (not approved already, not left by an ended one).
    var waiting = true
    var compact = false
    @State private var busy: String?
    @State private var failed: String?
    @Environment(\.look) private var look

    /// The symbol beside each answer, so the buttons read at a glance.
    static func icon(for label: String) -> String {
        switch label {
        case "Approve": return "checkmark"
        case "Deny": return "hand.raised.slash"
        case "Cancel": return "xmark"
        default: return "arrow.right"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: sc(6)) {
                KitLamp(aspect: waiting ? .caution : .idle).frame(width: si(18))
                Group {
                    if compact, let f = failed {
                        Text(f).font(PT.label).foregroundStyle(look.word(.stop).color).lineLimit(1).help(f)
                    } else {
                        Text(row.label).font(PT.label).nameFit(row.label).help(row.note.isEmpty ? row.label : row.label + "\n" + row.note)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(row.buttons.enumerated()), id: \.offset) { _, b in
                    if case .run(let act) = b.kind {
                        Button {
                            // the same question the tab asks before an action that is easy to regret
                            let go = {
                                busy = b.label; failed = nil
                                DispatchQueue.global(qos: .userInitiated).async {
                                    let err = act()
                                    DispatchQueue.main.async { busy = nil; failed = err }
                                }
                            }
                            if let q = b.confirm { RowConfirm.ask(q, verb: b.label, then: go) } else { go() }
                        } label: {
                            Label(b.label, systemImage: b.icon ?? Self.icon(for: b.label)).labelStyle(.titleAndIcon)
                        }
                        .sbControlSize(.small).disabled(busy != nil).help(b.help)
                    }
                }
            }
            .padding(.leading, sc(9)).padding(.trailing, sc(4)).frame(minHeight: QuickMetrics.row)
            if !compact, let f = failed {
                Text(f).font(.sb(10.5)).foregroundStyle(look.word(.stop).color).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, sc(9)).padding(.bottom, sc(4))
            }
        }
    }
}

/// An inactive thing as a small chip: icon and a short name; a click makes it active.
struct ChipItem: Identifiable {
    let id: String
    let icon: String
    let text: String
    let enabled: Bool
    let help: String
    /// A middle click: open the thing in its fuller home.
    var middle: (() -> Void)? = nil
    let act: () -> Void
}

/// Chips laid out in rows that wrap, each at its natural width.
struct ChipFlow: View {
    let items: [ChipItem]
    /// The spec's "one or two rows": past that, the last chip says how many more.
    var maxRows = 2
    var overflow: ((Int) -> ChipItem)? = nil

    /// How many chips fit in `maxRows` rows of the card's 296 points, from each
    /// chip's text length (icon, padding and gap included).
    static func fitting(_ texts: [String], rows: Int, width: CGFloat = sw(296), reserve: CGFloat = 0) -> Int {
        var row = 1, x: CGFloat = 0
        for (i, t) in texts.enumerated() {
            let w = sc(34) + CGFloat(t.count) * 6.1 * UIScale.text
            let limit = row == rows ? width - reserve : width
            if x > 0 && x + w > limit { row += 1; x = 0 }
            if row > rows || (row == rows && x + w > limit) { return i }
            x += w + 5
        }
        return texts.count
    }

    private var shown: [ChipItem] {
        let texts = items.map(\.text)
        guard let overflow, Self.fitting(texts, rows: maxRows) < items.count else { return items }
        let n = Self.fitting(texts, rows: maxRows, reserve: sw(74))   // room for the "N more" chip
        return Array(items.prefix(n)) + [overflow(items.count - n)]
    }

    var body: some View {
        FlowLayout(spacing: 5) {
            ForEach(shown) { c in
                Button(action: c.act) {
                    HStack(spacing: 4) {
                        Image(systemName: c.icon).font(.sbIcon(9.5))
                        Text(c.text).font(.sb(10.5)).lineLimit(1)
                    }
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .foregroundStyle(c.enabled ? .primary : .secondary)
                }
                .buttonStyle(.plain).disabled(!c.enabled).help(c.help)
                .modifier(MiddleClickIfAny(id: "chip-" + c.id, act: c.middle))
            }
        }
    }
}

/// Places children left to right and wraps to a new line when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 5

    /// True on a mark that only joins its neighbours: it gives up its room where the next one starts a new line.
    struct Joins: LayoutValueKey { static let defaultValue = false }

    /// The size each child takes; a joining mark at a line's end takes none.
    private func sizes(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        // offered the full row, so a child too long for it wraps rather than spills
        var out = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        var x: CGFloat = 0
        for i in out.indices {
            if subviews[i][Joins.self] {
                let next = i + 1 < out.count ? out[i + 1].width : 0
                if x + out[i].width + spacing + next > width { out[i].width = 0 }
            } else if x > 0 && x + out[i].width > width { x = 0 }
            x += out[i].width + spacing
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in sizes(subviews, width: width) {
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for (v, s) in zip(subviews, sizes(subviews, width: bounds.width)) {
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// Registers a middle click only when there is something for it to do.
struct MiddleClickIfAny: ViewModifier {
    let id: String
    let act: (() -> Void)?
    @Environment(\.cardSpace) private var cardSpace
    func body(content: Content) -> some View {
        if let act { content.onMiddleClick(id, space: cardSpace, act) } else { content }
    }
}

/// One light on the hover card: the whole row is its brightness.
struct QuickBulbRow: View {
    let bulb: Bulb
    @ObservedObject var lights: LightsStore
    let lastOn: Date?
    @Environment(\.cardSpace) private var cardSpace

    var body: some View {
        BulbLevel(bulb: bulb, lights: lights, name: bulb.title, key: "q-bulb-" + bulb.mac, card: cardSpace,
                  off: lastOn.map { "Off, on \(relative($0, now: Date()))" })
    }
}

/// A light's brightness as a bar, the same on the hover card and the Lights tab.
struct BulbLevel: View {
    let bulb: Bulb
    @ObservedObject var lights: LightsStore
    let name: String, key: String
    var card: String?
    var off: String?
    var map = false

    var body: some View {
        KitLevelBar(name: name, icon: bulb.on ? "lightbulb.fill" : "lightbulb", level: Double(bulb.dimming), on: bulb.on && bulb.reachable,
                    word: bulb.reachable ? off ?? "Off" : "Not answering", enabled: bulb.reachable, key: key, card: card,
                    height: map ? 36 : 30,
                    hint: map ? "\(bulb.title) · Click to switch, drag or scroll to dim. Ordered by name, not distance." : "Click on or off, drag or scroll to dim",
                    face: map ? { value, lit in AnyView(BulbLens(bulb: bulb, level: value, lit: lit)) } : nil,
                    toggle: { if !lights.busy.contains(bulb.mac) { lights.set(bulb, ["state=\(bulb.on ? "off" : "on")"]) } },
                    // dragging a light that is off turns it on at that level
                    set: { v in lights.set(bulb, (bulb.on ? [] : ["state=on"]) + ["dimming=\(Int(v))"]) },
                    input: lights.adjustment(bulb.mac))
    }
}

/// An item has a destination and a deadline. A refresh of the same condition never renews it.
struct NowItem: Identifiable, Equatable {
    enum Rank: Int { case failed, down, waiting, limit, timer, disconnected, recovered, finished, reset }
    enum Destination: Equatable { case row(String, String), session(String) }
    let id: String
    let name: String
    let word: String
    let rank: Rank
    let at: Date
    let expires: Date
    let target: Destination

    var aspect: Aspect {
        switch rank {
        case .failed, .down: return .stop
        case .waiting, .limit, .disconnected: return .caution
        case .recovered, .finished, .reset: return .clear
        case .timer: return .idle
        }
    }

    static func top(_ items: [Self], at now: Date) -> [Self] {
        var seen = Set<String>()
        return Array(items.filter { $0.at <= now && now < $0.expires }.sorted {
            if $0.rank != $1.rank { return $0.rank.rawValue < $1.rank.rawValue }
            if $0.at != $1.at { return $0.rank == .timer ? $0.at < $1.at : $0.at > $1.at }
            return $0.id < $1.id
        }.filter { seen.insert($0.id).inserted }.prefix(5))
    }

    static func timer(id: String, title: String, end: Date) -> Self {
        Self(id: "timer-" + id, name: title.isEmpty ? "Timer" : title, word: "Due", rank: .timer,
             at: end.addingTimeInterval(-120), expires: end, target: .row("timers", "timer-" + id))
    }

    static func session(_ s: LiveSession) -> Self? {
        guard let date = s.since, !s.title.isEmpty, s.attention == .needsYou ||
                (s.attention == .idle && !s.lastReply.isEmpty) else { return nil }
        let waiting = s.attention == .needsYou
        return Self(id: "session-" + s.id, name: s.title, word: waiting ? "Waiting for you" : "Replied",
                    rank: waiting ? .waiting : .finished, at: date, expires: date.addingTimeInterval(waiting ? 900 : 300),
                    target: .session(s.id))
    }

    static func limit(_ window: UsageWindow, tab: String, threshold: Int, read: Date, now: Date) -> Self? {
        guard let end = window.resetsAt, read <= now, now.timeIntervalSince(read) < 900,
              end > now, window.pct >= threshold else { return nil }
        let reset = end.timeIntervalSince(now) <= 600
        let name = (tab == "codex" ? "Codex " : "Claude ") + window.label.lowercased()
        let word = reset ? "Resets in \(Int(ceil(end.timeIntervalSince(now)/60)))m" : "\(window.pct)% used"
        return Self(id: "limit-" + window.id, name: name, word: word, rank: reset ? .reset : .limit,
                    at: reset ? end.addingTimeInterval(-600) : read, expires: end, target: .row(tab, "meter-" + tab))
    }
}

/// Keep the last observation even after its notice expires. Missing evidence never means recovery.
final class NowHistory: ObservableObject {
    static let shared = NowHistory()
    private var bad: [String: Bool] = [:]
    @Published private(set) var events: [String: NowItem] = [:]

    private var crossings: [String: NowItem] = [:]

    func observeLimits(usage: UsageStore, policy: PolicyStore, now: Date) {
        let meter = UsageTabView(part: .claude, usage: usage, policy: policy)
        for source in QuickCard.limitSources(claude: usage.claude, codex: usage.codex) {
            guard let read = source.asOf(usage) else { continue }
            for window in source.windows {
                let thresholds = meter.thresholds(for: window)
                let threshold = thresholds.posts.first(where: { $0.hold })?.pct ?? thresholds.danger
                let item = NowItem.limit(window, tab: source.name == "Claude" ? "usage" : "codex",
                                         threshold: max(1, threshold - 3), read: read, now: now)
                if window.pct < max(1, threshold - 3) { crossings[window.id] = nil }
                if let item, crossings[window.id]?.expires != item.expires { crossings[window.id] = item }
            }
        }
        objectWillChange.send()
    }

    func limit(_ w: UsageWindow, read: Date, now: Date) -> NowItem? {
        guard let first = crossings[w.id], first.expires == w.resetsAt,
              case .row(let tab, _) = first.target,
              let item = NowItem.limit(w, tab: tab, threshold: 1, read: read, now: now),
              item.rank == .reset || now.timeIntervalSince(first.at) < 900 else { return nil }
        return item
    }

    func observe(_ rows: [SystemRow], tab: String, at now: Date) {
        var next = events.filter { $0.value.expires > now }
        var present = Set<String>()
        for row in rows {
            guard let key = row.key else { continue }
            let id = tab + "/" + key
            let job = tab == "schedules"
            let device = tab == "controls"
            let fault: Bool
            if device { fault = !row.isOn }
            else if job {
                guard !row.struck, let failing = row.phone["failing"] as? Bool else { continue }
                fault = failing
            } else {
                guard row.phone["always_on"] as? Bool == true,
                      row.phone["running"] as? Bool == true || row.phone["down"] as? Bool == true else { continue }
                fault = row.phone["down"] as? Bool == true
            }
            present.insert(id)
            let old = bad.updateValue(fault, forKey: id)
            let dated = job && fault ? row.failedAt : nil
            if let date = dated {
                guard date <= now && now.timeIntervalSince(date) < 900 else { next[id] = nil; continue }
            } else {
                guard let old, old != fault else { continue }
            }
            if !fault && job { next[id] = nil; continue }
            let at = dated ?? now
            next[id] = NowItem(id: id, name: row.label,
                               word: fault ? (job ? "Failed" : device ? "Disconnected" : "Down") : "Back",
                               rank: fault ? (job ? .failed : device ? .disconnected : .down) : .recovered,
                               at: at, expires: at.addingTimeInterval(fault && !device ? 900 : 300),
                               target: .row(tab, key))
        }
        let prefix = tab + "/"
        bad = bad.filter { !$0.key.hasPrefix(prefix) || present.contains($0.key) }
        next = next.filter { !$0.key.hasPrefix(prefix) || present.contains($0.key) }
        if events != next { events = next }
    }

    func devices(_ mac: MacControls, at now: Date) {
        let rows = mac.bluetooth == true ? (mac.devices ?? []).map {
            SystemRow(label: $0.name, state: $0.connected ? .on(menuGreen) : .off, note: "", key: "ctl-bt-" + $0.id)
        } : []
        observe(rows, tab: "controls", at: now)
    }
}

func probeNow() -> [String] {
    let now = Date(timeIntervalSince1970: 10000)
    var lines = [String]()
    func check(_ title: String, _ ok: Bool) { lines.append((ok ? "ok   " : "FAIL ") + title) }
    let history = NowHistory()
    func sample(_ fault: Bool, _ offset: Double, _ job: Bool = false, _ date: Date? = nil) {
        var row = SystemRow(label: "Backup", state: .ok, note: "", key: "run-1")
        row.phone = ["always_on": true, "running": !fault, "down": fault, "failing": fault]
        row.failedAt = date
        history.observe([row], tab: job ? "schedules" : "runtime", at: now.addingTimeInterval(offset))
    }
    sample(true, 0)
    check("a standing outage is quiet", history.events.isEmpty)
    sample(false, 1)
    check("recovery points to the service", history.events.values.first?.rank == .recovered && history.events.values.first?.target == .row("runtime", "run-1"))
    sample(true, 2)
    sample(true, 300)
    check("a new outage replaces recovery once", history.events.count == 1 && history.events.values.first?.at == now.addingTimeInterval(2))
    sample(true, 902)
    check("polling cannot extend an outage", history.events.isEmpty)
    history.observe([], tab: "runtime", at: now)
    check("an absent row does not imply recovery", history.events.isEmpty)
    sample(true, 0, true, now.addingTimeInterval(-901))
    check("old failure stays out", history.events.isEmpty)
    sample(true, 0, true, now)
    check("dated failure on first sight", history.events.values.first?.target == .row("schedules", "run-1"))
    sample(false, 2, true)
    check("successful run removes failure", history.events.isEmpty)
    var mac = MacControls.sample
    history.devices(mac, at: now)
    mac.devices?[0].connected = false
    history.devices(mac, at: now)
    check("device loss has the original address", history.events.values.first?.target == .row("controls", "ctl-bt-one"))
    mac.bluetooth = false
    history.devices(mac, at: now)
    check("switching Bluetooth off clears devices", history.events.isEmpty)
    sample(false, 0, true)
    sample(true, 5, true)
    check("undated jobs require a transition", history.events.values.first?.rank == .failed)
    history.observe([], tab: "schedules", at: now)
    sample(true, 6, true)
    check("an initial undated failure is quiet", history.events.isEmpty)
    let timers = (1...7).reversed().map { NowItem.timer(id: "\($0)", title: "Tea", end: now.addingTimeInterval(Double($0*20))) }
    sample(false, 0)
    sample(true, 1)
    let mixed = Array(history.events.values) + timers
    check("an outage displaces the fifth timer", NowItem.top(mixed, at: now.addingTimeInterval(1)).map(\.rank) == [.down, .timer, .timer, .timer, .timer])
    check("nearest five distinct timers win", NowItem.top(timers + timers, at: now).map(\.id) == (1...5).map { "timer-\($0)" })
    check("timer edges", NowItem.top(timers, at: now.addingTimeInterval(-101)).isEmpty &&
          NowItem.top(timers, at: now.addingTimeInterval(-100)).count == 1 && NowItem.top(timers, at: now.addingTimeInterval(140)).isEmpty)
    func limit(_ pct: Int, _ left: Double, age: Double = 0) -> NowItem? {
        NowItem.limit(.init(id: "seven_day", label: "Week", pct: pct, resetsAt: now.addingTimeInterval(left)),
                      tab: "usage", threshold: 87, read: now.addingTimeInterval(-age), now: now)
    }
    check("near limit changes to reset only when close", limit(87, 601)?.rank == .limit && limit(87, 600)?.rank == .reset)
    check("expired or stale limits and routine resets are quiet", limit(90, 0) == nil && limit(90, 30, age: 900) == nil && limit(10, 30) == nil)
    let scan = Data(#"{"live":[{"session_id":"a","name":"Notes","attention":"needs_you","status_since":"1970-01-01T02:46:40Z"},{"session_id":"b","name":"Build","attention":"idle","last_reply":"Ready","status_since":"1970-01-01T02:46:40Z"},{"session_id":"c","attention":"working"}]}"#.utf8)
    let replies = (SessionScan.parse(scan) ?? []).compactMap(NowItem.session)
    check("a wait outranks the timer and a reply", NowItem.top(replies + timers, at: now).first?.target == .session("a") && replies.count == 2)
    check("a reply disappears after five minutes and a wait after fifteen", NowItem.top(replies, at: now.addingTimeInterval(300)).count == 1 && NowItem.top(replies, at: now.addingTimeInterval(900)).isEmpty)
    return lines
}

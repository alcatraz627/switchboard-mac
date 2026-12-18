// ScrollSteps.swift
// Scrolling over a thing adjusts that thing: over a row of tabs it moves to
// the next tab, over a slider it moves the slider by 5%. Each such place
// registers where it is on the panel; one scroll watcher on the panel finds
// the place under the pointer and turns the movement into whole steps.

import AppKit
import SwiftUI

/// Turns wheel and trackpad movement into whole steps, so a scroll moves
/// one tab or one notch at a time rather than racing.
struct ScrollStepper {
    /// Where a trackpad or Magic Mouse gesture is; a mouse wheel has none.
    enum Phase { case none, began, changed, ended }

    /// One step per swipe however long it runs (the hover card), or one per
    /// `distance` points of travel (tabs, sliders).
    var perGesture: Bool
    /// Points of trackpad travel for one step.
    var distance: CGFloat
    /// The shortest gap between two wheel steps, so a fast spin steps rather than races.
    var wheelPause: TimeInterval
    /// Travel older than this belongs to an earlier gesture and is forgotten.
    static let staleAfter: TimeInterval = 0.5

    private var acc: CGFloat = 0
    private var lastStep: TimeInterval = -.infinity
    private var lastEvent: TimeInterval = -.infinity
    private var steppedThisGesture = false

    init(perGesture: Bool, distance: CGFloat, wheelPause: TimeInterval) {
        self.perGesture = perGesture; self.distance = distance; self.wheelPause = wheelPause
    }

    /// One scroll event; +1 forward, -1 back, 0 for no step yet. Content-style
    /// direction: scrolling the way that moves a list down goes forward.
    mutating func step(delta: CGFloat, precise: Bool, phase: Phase, momentum: Bool, at t: TimeInterval) -> Int {
        if momentum { return 0 }                    // inertia after the finger lifts moves nothing
        guard delta != 0 || phase != .none else { return 0 }
        if !precise {
            guard delta != 0, t - lastStep >= wheelPause else { return 0 }
            lastStep = t
            return delta < 0 ? 1 : -1
        }
        if phase == .began || t - lastEvent > Self.staleAfter { acc = 0; steppedThisGesture = false }
        lastEvent = t
        if phase == .ended { acc = 0; steppedThisGesture = false; return 0 }
        guard !(perGesture && steppedThisGesture) else { return 0 }
        acc += delta
        guard abs(acc) >= distance else { return 0 }
        let s = acc < 0 ? 1 : -1
        acc = 0
        steppedThisGesture = true
        lastStep = t
        return s
    }

    mutating func reset() { acc = 0; lastStep = -.infinity; lastEvent = -.infinity; steppedThisGesture = false }

    /// The steppers in use, tuned so tabs follow a swipe without racing and a
    /// slider moves 5% a notch without crawling.
    static func tabs() -> ScrollStepper { ScrollStepper(perGesture: false, distance: 28, wheelPause: 0.12) }
    static func slider() -> ScrollStepper { ScrollStepper(perGesture: false, distance: 10, wheelPause: 0.03) }
}

extension ScrollStepper.Phase {
    init(_ e: NSEvent) {
        self = e.phase.contains(.began) ? .began
            : e.phase.contains(.ended) || e.phase.contains(.cancelled) ? .ended
            : e.phase.isEmpty ? .none : .changed
    }
}

/// The places on the panel that take scroll steps, by name, with where each
/// sits. Content places only count inside the visible part of the scrolling
/// content, so one scrolled out of sight under the header never catches a scroll.
final class ScrollTargets {
    static let shared = ScrollTargets()
    /// Each card window's own places (its sliders), by the card's space name:
    /// the hover card and every desk panel keep separate lists.
    private static var cards: [String: ScrollTargets] = [:]
    static func forSpace(_ space: String) -> ScrollTargets {
        if space == ScrollTargets.space { return shared }
        if let t = cards[space] { return t }
        let t = ScrollTargets(); cards[space] = t; return t
    }
    static var card: ScrollTargets { forSpace(cardSpace) }
    /// Drops a closed window's places.
    static func forget(_ space: String) { if space != ScrollTargets.space { cards[space] = nil } }
    static let stepped = Notification.Name("switchboard.scrollStep")
    static let space = "panel"
    static let cardSpace = "quickCard"

    struct Target {
        var frame: CGRect
        var inContent: Bool
        var stepper: ScrollStepper
    }
    private(set) var targets: [String: Target] = [:]
    /// The visible part of the panel's scrolling content.
    var contentFrame: CGRect = .null
    /// Where the content's own measurements start: the panel's tabs measure from their own corner, a card from the window's.
    var contentOrigin: CGPoint = .zero

    /// Where section headings are held over the list, in the window's own coordinates, and as a point is judged.
    var heldInWindow: CGRect = .null
    var covered: CGRect = .null

    /// A point in the window as the content measures it.
    func inContent(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - contentOrigin.x, y: p.y - contentOrigin.y) }

    func set(_ id: String, frame: CGRect, inContent: Bool, stepper: @autoclosure () -> ScrollStepper) {
        if targets[id] == nil { targets[id] = Target(frame: frame, inContent: inContent, stepper: stepper()) }
        else { targets[id]?.frame = frame }
    }
    func remove(_ id: String) { targets[id] = nil }

    /// The target under a point, header places first.
    func target(at p: CGPoint) -> String? {
        if let hit = targets.first(where: { !$0.value.inContent && $0.value.frame.contains(p) }) { return hit.key }
        guard contentFrame.contains(p), !covered.contains(p) else { return nil }
        let q = inContent(p)
        return targets.first { $0.value.inContent && $0.value.frame.contains(q) }?.key
    }

    /// What the scroll now going on belongs to: one of the places, or the page itself (nil).
    private var held: String?
    private var heldFrom = CGPoint.zero
    private var lastEvent: TimeInterval = -.infinity
    /// A wheel that has rested this long starts a new scroll.
    static let wheelRest: TimeInterval = 0.3

    /// Which place a scroll belongs to. It is decided where the scroll starts and kept until it ends, its glide
    /// included, so a slider that passes under the pointer while the page scrolls is never moved by it.
    /// A wheel has no start or end: it starts again after a rest, or once the pointer has moved.
    func owner(at p: CGPoint, phase: ScrollStepper.Phase, momentum: Bool, at t: TimeInterval) -> String? {
        let moved = abs(p.x - heldFrom.x) > 3 || abs(p.y - heldFrom.y) > 3
        let starts = phase == .began || (phase == .none && !momentum && (moved || t - lastEvent > Self.wheelRest))
        lastEvent = t
        if starts { held = target(at: p); heldFrom = p }
        if let h = held, targets[h] == nil { held = nil }
        return held
    }

    /// Handles a scroll over the window's content; true when a place took it, whether or not it was a
    /// whole step yet. A step is posted by name. Every window that scrolls goes through here.
    func handle(_ e: NSEvent, in v: NSView) -> Bool {
        let q = v.convert(e.locationInWindow, from: nil)
        let p = CGPoint(x: q.x, y: v.isFlipped ? q.y : v.bounds.height - q.y)
        let phase = ScrollStepper.Phase(e), momentum = !e.momentumPhase.isEmpty
        let h = heldInWindow.isNull ? CGRect.null : v.convert(heldInWindow, from: nil)
        covered = h.isNull || v.isFlipped ? h : CGRect(x: h.minX, y: v.bounds.height - h.maxY, width: h.width, height: h.height)
        guard let id = owner(at: p, phase: phase, momentum: momentum, at: e.timestamp) else { return false }
        // sideways travel counts too, for a trackpad swipe along a row of tabs
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        let s = targets[id]!.stepper.step(delta: d, precise: e.hasPreciseScrollingDeltas, phase: phase,
                                         momentum: momentum, at: e.timestamp)
        if s != 0 { NotificationCenter.default.post(name: Self.stepped, object: id, userInfo: ["step": s]) }
        return true
    }
}

extension View {
    /// Makes this view a place that takes scroll steps; `act` gets +1 or -1.
    /// `card` names the card window it registers with (the hover card or a desk
    /// panel); without one it registers with the panel it is drawn in (the
    /// popover, or a tab pinned as a desk panel).
    func scrollSteps(_ id: String, inContent: Bool = false, card: String? = nil,
                     stepper: @escaping @autoclosure () -> ScrollStepper = .tabs(),
                     _ act: @escaping (Int) -> Void) -> some View {
        modifier(ScrollStepsPlace(id: id, inContent: inContent, card: card, stepper: stepper, act: act))
    }

    /// Marks the visible frame of the panel's scrolling content. `local` when the content measures itself from its own corner.
    func scrollContentFrame(local: Bool = false) -> some View { modifier(ScrollContentPlace(local: local)) }
}

private struct ScrollStepsPlace: ViewModifier {
    let id: String, inContent: Bool, card: String?
    let stepper: () -> ScrollStepper
    let act: (Int) -> Void
    @Environment(\.panelSpace) private var panelSpace

    func body(content: Content) -> some View {
        let space = card ?? panelSpace
        let targets = ScrollTargets.forSpace(space)
        // a step is posted under the place's name; the space keeps a desk copy of a tab from answering the popover's
        let key = space + "|" + id
        return content.background(GeometryReader { g in
            let f = g.frame(in: .named(space))
            Color.clear
                .onAppear { targets.set(key, frame: f, inContent: inContent, stepper: stepper()) }
                .onChange(of: f) { nf in targets.set(key, frame: nf, inContent: inContent, stepper: stepper()) }
                .onDisappear { targets.remove(key) }
        })
        .onReceive(NotificationCenter.default.publisher(for: ScrollTargets.stepped)) { n in
            guard n.object as? String == key, let s = n.userInfo?["step"] as? Int else { return }
            act(s)
        }
    }
}

private struct ScrollContentPlace: ViewModifier {
    let local: Bool
    @Environment(\.panelSpace) private var panelSpace
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            let f = g.frame(in: .named(panelSpace))
            Color.clear
                .onAppear { place(f) }
                .onChange(of: f) { place($0) }
        })
    }

    private func place(_ f: CGRect) {
        let t = ScrollTargets.forSpace(panelSpace)
        t.contentFrame = f
        if local { t.contentOrigin = f.origin }
    }
}

/// The next item in a list, `by` places along, stopping at either end.
func stepped<T: Equatable>(_ items: [T], from current: T, by: Int) -> T? {
    guard let i = items.firstIndex(of: current) else { return items.first }
    let j = i + by
    return items.indices.contains(j) ? items[j] : nil
}

/// A slider value moved one scroll step: 5%, kept within 0 and 1.
func sliderStep(_ v: Float, by: Int) -> Float { max(0, min(1, ((v * 20).rounded() + Float(by)) / 20)) }

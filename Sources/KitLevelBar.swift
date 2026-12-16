// KitLevelBar.swift
// A level that is the whole row: how full it is filled is the level. A click turns it on or off, a drag sets it,
// and the wheel steps it by five. Lights use it on the hover card and on their tab.

import AppKit
import SwiftUI

struct KitLevelBar: View {
    let name: String
    let icon: String
    /// 0 to 100, as stored.
    let level: Double
    let on: Bool
    /// A word in place of the figure, such as "Off" or "Not answering".
    var word: String?
    var range: ClosedRange<Double> = 10...100
    var enabled = true
    /// A name the bar's scrolling is known by.
    let key: String
    var card: String?
    let toggle: () -> Void
    /// Called with the resting level: once a drag ends, or the wheel stops.
    let set: (Double) -> Void

    @State private var live: Double?
    @State private var send: DispatchWorkItem?
    @State private var settle: DispatchWorkItem?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    private var shown: Double { live ?? level }

    /// The level under a point this far along the bar, held to the range and to whole numbers.
    static func level(at share: Double, in range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, (share * 100).rounded()))
    }
    /// One notch of the wheel: five on, landing on a multiple of five. Up raises.
    static func notch(_ v: Double, _ by: Int, in range: ClosedRange<Double>) -> Double {
        let grid = by < 0 ? (v / 5).rounded(.down) : (v / 5).rounded(.up)
        return min(range.upperBound, max(range.lowerBound, (grid - Double(by)) * 5))
    }

    var body: some View {
        let c = look.line(lineSpace).color, lit = on || live != nil
        ZStack(alignment: .leading) {
            GeometryReader { g in
                Rectangle().fill(look.trackFill.color)
                Rectangle().fill(c.opacity(lit ? 0.38 : 0)).frame(width: g.size.width * shown / 100)
                    .overlay(alignment: .trailing) { Rectangle().fill(c).frame(width: 2).opacity(lit ? 1 : 0) }
                    .animation(live == nil ? Motion.fast : nil, value: shown)
            }
            HStack(spacing: sc(8)) {
                Image(systemName: icon).font(.sbIcon(12)).foregroundStyle(lit ? AnyShapeStyle(.primary) : AnyShapeStyle(look.faint.color)).frame(width: si(16))
                Text(name).font(PT.label).lineLimit(1)
                Spacer(minLength: sc(6))
                Text(lit ? "\(Int(shown.rounded()))%" : word ?? "Off").font(lit ? PT.figure(14) : PT.caption)
                    .foregroundStyle(lit ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
            .padding(.horizontal, sc(10)).allowsHitTesting(false)
            if enabled {
                LevelMouse(click: toggle, drag: { s, done in move(Self.level(at: s, in: range), rest: done ? 0 : nil) })
            }
        }
        .frame(height: sc(30))
        .clipShape(RoundedRectangle(cornerRadius: look.radius.control))
        .overlay(RoundedRectangle(cornerRadius: look.radius.control).strokeBorder(look.cardLine.color))
        .opacity(enabled ? 1 : 0.55)
        .modifier(Wheel(on: enabled && on, key: key, card: card) { by in move(Self.notch(shown, by, in: range), rest: 0.3) })
        .help(enabled ? "Click on or off, drag or scroll to dim" : word ?? "")
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(lit ? "\(Int(shown)) percent" : word ?? "Off")
        .accessibilityAddTraits(.isButton).accessibilityAction { if enabled { toggle() } }
        .accessibilityAdjustableAction { d in if enabled { move(Self.notch(shown, d == .increment ? -1 : 1, in: range), rest: 0) } }
    }

    /// Shows a level at once. It is sent after `rest` seconds without another, or not yet when nil (a drag still going).
    private func move(_ v: Double, rest: Double?) {
        live = v
        send?.cancel(); settle?.cancel()
        guard let rest else { return }
        let w = DispatchWorkItem {
            set(v)
            // the bar goes back to what the thing itself reports once that has had time to answer
            let back = DispatchWorkItem { live = nil }
            settle = back
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: back)
        }
        send = w
        DispatchQueue.main.asyncAfter(deadline: .now() + rest, execute: w)
    }

    private struct Wheel: ViewModifier {
        let on: Bool, key: String, card: String?
        let step: (Int) -> Void
        func body(content: Content) -> some View {
            if !on { content }
            else if let card { content.scrollSteps(key, inContent: true, card: card, stepper: .slider(), step) }
            else { content.scrollSteps(key, inContent: true, stepper: .slider(), step) }
        }
    }
}

/// The bar's mouse. The hover card is never the key window, and only a view of its own can take that first click.
private struct LevelMouse: NSViewRepresentable {
    let click: () -> Void
    let drag: (_ share: Double, _ done: Bool) -> Void

    final class Pad: NSView {
        var click: () -> Void = {}, drag: (Double, Bool) -> Void = { _, _ in }
        private var from: NSPoint?, dragging = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        private func share(_ e: NSEvent) -> Double { Double(convert(e.locationInWindow, from: nil).x / max(1, bounds.width)) }
        override func mouseDown(with e: NSEvent) { from = e.locationInWindow; dragging = false }
        override func mouseDragged(with e: NSEvent) {
            guard let from else { return }
            if !dragging, abs(e.locationInWindow.x - from.x) < 4 { return }
            dragging = true
            drag(share(e), false)
        }
        override func mouseUp(with e: NSEvent) {
            if dragging { drag(share(e), true) } else if from != nil { click() }
            from = nil; dragging = false
        }
    }
    func makeNSView(context: Context) -> Pad { let p = Pad(); updateNSView(p, context: context); return p }
    func updateNSView(_ p: Pad, context: Context) { p.click = click; p.drag = drag }
}

func probeLevelBar() -> [String] {
    func line(_ name: String, _ ok: Bool) -> String { "\(ok ? "ok  " : "FAIL") \(name)" }
    let r = 10.0...100.0
    return [
        line("a drag sets the level under the pointer, held to what a light takes", [0.44, -1, 0.02, 3].map { KitLevelBar.level(at: $0, in: r) } == [44, 10, 10, 100]),
        line("the wheel steps by five and lands on fives", KitLevelBar.notch(44, -1, in: r) == 45 && KitLevelBar.notch(44, 1, in: r) == 40
             && KitLevelBar.notch(45, -1, in: r) == 50 && KitLevelBar.notch(100, -1, in: r) == 100 && KitLevelBar.notch(10, 1, in: r) == 10),
    ]
}

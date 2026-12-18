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
    var height: CGFloat = 30
    var hint = "Click on or off, drag or scroll to dim"
    /// Local controls return the measured value as soon as the write finishes.
    var immediate = false
    /// A light on the map uses the bar's input and its in-progress reading.
    var face: ((Double, Bool) -> AnyView)?
    let toggle: () -> Void
    /// Called with the resting level: once a drag ends, or the wheel stops.
    let set: (Double) -> Void

    /// The lens and the bar share one preview and send just the last adjustment.
    final class Input: ObservableObject {
        @Published var live: Double?
        var send: DispatchWorkItem?
        var settle: DispatchWorkItem?

        func cancel() {
            send?.cancel()
            settle?.cancel()
            send = nil
            settle = nil
            live = nil
        }
    }
    @StateObject var input = Input()
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    private var live: Double? { input.live }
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

    /// Whether the bar takes a minus and a plus: where the wheel would move it too.
    private var steps: Bool { enabled && face == nil && (on || live != nil) }

    private var bar: some View {
        let c = look.line(lineSpace).color, lit = on || live != nil
        return ZStack(alignment: .leading) {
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
                    .frame(minWidth: steps ? sc(36) : nil).padding(.trailing, steps ? sc(14) : 0)
            }
            .padding(.horizontal, sc(10)).allowsHitTesting(false)
        }
        .frame(height: sc(height))
        .clipShape(RoundedRectangle(cornerRadius: look.radius.control))
        .overlay(RoundedRectangle(cornerRadius: look.radius.control).strokeBorder(look.cardLine.color))
    }

    var body: some View {
        let lit = on || live != nil
        ZStack {
            if let face { face(shown, lit) } else { bar }
            if enabled {
                LevelMouse(click: {
                    input.cancel()
                    toggle()
                }, drag: { s, done in move(Self.level(at: s, in: range), rest: done ? 0 : nil) })
            }
            if steps {
                HStack(spacing: sc(36)) {
                    KitStepSign(delta: -1, title: name, stop: shown <= range.lowerBound) { _ in move(Self.notch(shown, 1, in: range), rest: 0.3) }
                    KitStepSign(delta: 1, title: name, stop: shown >= range.upperBound) { _ in move(Self.notch(shown, -1, in: range), rest: 0.3) }
                }
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, sc(6))
            }
        }
        .frame(height: sc(height))
        .opacity(enabled ? 1 : 0.55)
        .modifier(Wheel(on: enabled && (on || immediate), key: key, card: card) { by in move(Self.notch(shown, by, in: range), rest: 0.3) })
        .help(enabled ? hint : word ?? "")
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(lit ? "\(Int(shown)) percent" : word ?? "Off")
        .accessibilityAddTraits(.isButton).accessibilityAction { if enabled { toggle() } }
        .accessibilityAdjustableAction { d in if enabled { move(Self.notch(shown, d == .increment ? -1 : 1, in: range), rest: 0) } }
    }

    /// Shows a level at once. It is sent after `rest` seconds without another, or not yet when nil (a drag still going).
    private func move(_ v: Double, rest: Double?) {
        input.live = v
        input.send?.cancel()
        input.settle?.cancel()
        guard let rest else { return }
        let w = DispatchWorkItem {
            input.send = nil
            set(v)
            if immediate { input.live = nil; return }
            // the bar goes back to what the thing itself reports once that has had time to answer
            let back = DispatchWorkItem { input.live = nil; input.settle = nil }
            input.settle = back
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: back)
        }
        input.send = w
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

/// Exercise both presentations with the same synthetic mouse and wheel as the panel.
func probeWeb() -> [String] {
    var lines = [String]()
    func check(_ title: String, _ ok: Bool) {
        lines.append((ok ? "ok   " : "FAIL ") + title)
    }
    func bulb(_ i: Int) -> Bulb {
        Bulb(["mac":"fixture\(i)", "ip":"", "name":"Long reading light by the window \(i)",
              "on":true, "reachable":true, "dimming":65])!
    }
    func valid(_ nodes: [WebNode]) -> Bool {
        let layout = WebLayout(nodes, faintCount: 5), reverse = WebLayout(nodes.reversed(), faintCount: 5)
        let frame = CGRect(x:0, y:0, width:400, height:layout.height)
        var boxes = [CGRect(x:175, y:layout.center.y-25, width:50, height:50)]
        guard layout.places.count == nodes.count else { return false }
        for (a,b) in zip(layout.places, reverse.places) {
            guard a.id == b.id, a.hit == b.hit, a.label == b.label, a.label.width >= 44 else { return false }
            for box in [a.hit,a.label] {
                guard frame.contains(box), boxes.allSatisfy({ !$0.intersects(box) }) else { return false }
                boxes.append(box)
            }
        }
        return true
    }
    for n in [1,4,9,20] {
        let ok = (0...n).allSatisfy { count in
            let devices: [[String:Any]] = (0..<n).map { i in
                ["node":"key\(i)","title":"Very long station name \(i)", "online":i%2 == 0, "listed":i<count, "unused":i==2]
            }
            let groups = AccessTab.groups(["devices":devices], status:nil) { _ in "Unexpected action" }
            let nodes = WebNode.devices(groups)
            return nodes.count == n && nodes.filter(\.linked).count == count && valid(nodes)
        }
        check("\(n) devices, every split between rings, stable and disjoint", ok)
    }
    for n in [1,7,14] {
        check("\(n) bulbs, stable and disjoint", valid((0..<n).map { WebNode(bulb($0)) }))
    }
    func named(_ names: [String]) -> [WebNode] {
        names.enumerated().compactMap { i, n in Bulb(["mac":"m\(i)", "ip":"", "name":n, "on":true, "reachable":true, "dimming":65]).map(WebNode.init) }
    }
    let side = named(["Desk 1", "Desk 2", "Hall", "Porch"])
    let gaps = WebLayout.angles(side, families: ["desk": 2, "hall": 1, "porch": 1]).at
    check("a name family sits closer together than its neighbours", gaps[1]-gaps[0] < gaps[2]-gaps[1])
    let few = WebLayout(named(["Desk 1", "Desk 2", "Hall", "Porch"])).height
    check("a few bulbs take less room than many", few < WebLayout(named((0..<14).map { "Lamp \($0)" })).height && few <= 180)

    func pad(in view: NSView) -> LevelMouse.Pad? {
        if let p = view as? LevelMouse.Pad { return p }
        for child in view.subviews { if let p = pad(in: child) { return p } }
        return nil
    }
    for map in [false,true] {
        let b = bulb(0), kind = map ? "lens" : "bar"
        var writes = [[String]]()
        let lights = LightsStore.standIn([b]) { id, pairs in writes.append([id]+pairs) }
        let view = map ? AnyView(BulbLine(lights:lights)) :
            AnyView(BulbLevel(bulb:b,lights:lights,name:"Brightness",key:"bulb-dim-"+b.id))
        let host = NSHostingView(rootView:view.frame(width:400))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        let win = NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let p = pad(in:host), !win.isVisible else { check(kind+" input pad",false); continue }
        func mouse(_ type: NSEvent.EventType, _ x: Double) {
            let point = p.convert(NSPoint(x:p.bounds.width*x,y:p.bounds.midY),to:nil)
            let e = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,
                                       windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            if type == .leftMouseDown { p.mouseDown(with:e) }
            else if type == .leftMouseDragged { p.mouseDragged(with:e) }
            else { p.mouseUp(with:e) }
        }
        mouse(.leftMouseDown,0.5)
        mouse(.leftMouseUp,0.5)
        check(kind+" click switches the same bulb",writes == [[b.id,"state=off"]])
        let key = ScrollTargets.space+"|"+(map ? "web-" : "bulb-dim-")+b.id
        NotificationCenter.default.post(name:ScrollTargets.stepped,object:key,userInfo:["step":-1])
        check(kind+" previews five before sending",lights.adjustment(b.id).live == 70 && writes.count == 1)
        RunLoop.main.run(until:Date().addingTimeInterval(0.38))
        check(kind+" sends one five-point step",writes.count == 2 && writes.last == [b.id,"dimming=70"])
        mouse(.leftMouseDown,0.25)
        mouse(.leftMouseDragged,0.75)
        mouse(.leftMouseUp,0.75)
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        check(kind+" drag sets the release level",writes.count == 3 && writes.last == [b.id,"dimming=75"])
        lights.adjustment(b.id).cancel()
    }
    return lines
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

/// Drive the same pad as the mouse, stopping before mouse-up for an offscreen picture.
func dragFirstLevel(in root: NSView) -> Bool {
    if let pad = root as? LevelMouse.Pad {
        for (type, share) in [(NSEvent.EventType.leftMouseDown, 0.6), (.leftMouseDragged, 0.83)] {
            let point = pad.convert(NSPoint(x: pad.bounds.width * share, y: pad.bounds.midY), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                windowNumber: pad.window?.windowNumber ?? 0, context: nil,
                                                eventNumber: 1, clickCount: 1, pressure: 1) else { return false }
            if type == .leftMouseDown { pad.mouseDown(with: event) } else { pad.mouseDragged(with: event) }
        }
        return true
    }
    return root.subviews.contains { dragFirstLevel(in: $0) }
}

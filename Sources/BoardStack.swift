import SwiftUI

private struct BoardQuery: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    var boardQuery: String {
        get { self[BoardQuery.self] }
        set { self[BoardQuery.self] = newValue }
    }
}

/// The first three plates stop in order. After that the top slot leads back to
/// the older groups. A short list can keep two slots and leave room for rows.
struct PlatePlan: Equatable {
    let slots: Int
    let stops: [CGFloat]
    /// `lead` is the room kept between the top of the list and the first heading held there.
    init(starts: [CGFloat], height: CGFloat, viewport: CGFloat, lead: CGFloat = 0) {
        let slots = viewport < height * 9 ? 2 : 3
        self.slots = slots
        stops = starts.enumerated().map { $1 - lead - CGFloat(min($0, slots - 1)) * height }
    }

    func count(at offset: CGFloat) -> Int {
        var low = 0, high = stops.count
        while low < high {
            let mid = (low + high) / 2
            if stops[mid] <= offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func earlier(_ count: Int) -> Int { count > slots ? count - slots + 1 : 0 }
    static func worst(_ lamps: [Aspect?]) -> Aspect? {
        [.stop, .caution, .changed, .clear, .idle].first { lamps.contains($0) }
    }
}

/// The document reports group starts only when its layout changes. The clip
/// view moves prepared plates without feeding scroll offsets back into SwiftUI.
final class BoardStack: NSObject {
    static let space = "switchboard.list"
    /// Room above the first heading held at the top, so it never touches what stands over the list.
    static var lead: CGFloat { PT.gapS }
    /// Room under each held heading, so two of them stand apart.
    static var apart: CGFloat { PT.gapXS }
    /// How far the rows take to fade out as they pass under the held headings.
    private static var fade: CGFloat { sc(8) }
    struct Entry {
        let key: String
        let title: String
        let start: CGFloat
        let lamp: Aspect?
        let height: CGFloat
        /// Where the heading stands across the list, so the held one is drawn exactly over it.
        var x: CGFloat = PT.gap
        var width: CGFloat = PT.width - 2 * PT.gap
        let scope: String
        let fold: (() -> Void)?
        let open: Bool
        /// Asked for when the heading is first pinned. A page still filling reports its headings
        /// for every batch of rows, and most visits never scroll one to the top.
        let face: () -> Face
    }
    /// The drawing of a held heading: the same view the list draws, with the same look.
    struct Face {
        let view: AnyView
        /// The controls at the heading's end, which keep working while it is held.
        let trailing: AnyView?
        let look: Look
        let line: String
        fileprivate func dressed(_ v: some View) -> AnyView {
            AnyView(v.environment(\.look, look).environment(\.lineSpace, line))
        }
    }

    /// One heading drawn as it is once pinned to the top of a list, for a picture of it on its own.
    static func pinnedView(_ item: Entry) -> NSView { Plate(item: item, stack: BoardStack()) }

    private weak var scroll: NSScrollView?
    /// The places on this list that take the wheel, told where the held headings stand over them.
    weak var targets: ScrollTargets?
    private var entries = [String: Entry]()
    private var ordered = [Entry]()
    private var plates = [String: Plate]()
    private var earlier = [Int: Plate]()
    private var visible = [Plate]()
    private var plan = PlatePlan(starts: [], height: 22, viewport: 0)
    private var height: CGFloat = 22
    private var viewport = CGSize.zero
    private var count = -1
    /// Cuts the list off under the stopped headings, so the panel's own blur is what they sit on.
    private let cut = CAGradientLayer()
    /// Over the gap above the held headings, where rows are cut from sight and would still take a click. Scrolling passes through.
    final class Strip: NSView {
        override func mouseDown(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
        override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && frame.contains(point) ? self : nil }
    }
    private let strip = Strip()
    private var pending = false
    weak var arrival: Arrival?
    private var deferred = false
    func resume() {
        if deferred { deferred = false; schedule() }
    }
    private var returning: String?

    /// What the stack holds right now, for a probe: whether it has a list, the headings it knows and the ones pinned.
    var state: String { "list \(scroll != nil ? "attached" : "missing"), \(entries.count) headings, \(visible.count) pinned" }

    func attach(_ target: NSScrollView?) {
        guard scroll !== target else { return }
        if let scroll {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            for v in plates.values { v.removeFromSuperview() }
            for v in earlier.values { v.removeFromSuperview() }
            visible = []
            strip.removeFromSuperview()
            scroll.contentView.layer?.mask = nil
            targets?.heldInWindow = .null
        }
        scroll = target
        guard let target else {
            entries.removeAll()
            plates.removeAll()
            earlier.removeAll()
            ordered.removeAll()
            return
        }
        target.contentView.postsBoundsChangedNotifications = true
        // a heading pushed out at the top goes behind the list's edge, never over the cards above it
        target.clipsToBounds = true
        strip.isHidden = true
        target.addSubview(strip, positioned: .above, relativeTo: target.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: target.contentView)
        schedule()
    }

    func set(_ item: Entry) {
        entries[item.key] = item
        plates[item.key]?.removeFromSuperview()
        plates[item.key] = nil
        schedule()
    }

    func remove(_ key: String) {
        entries[key] = nil
        plates[key]?.removeFromSuperview()
        plates[key] = nil
        schedule()
    }

    private func schedule() {
        guard !pending else { return }
        // Wait for the initial batches to settle before building the buttons.
        // Keep an existing stack responsive when rows arrive later.
        if let arrival, arrival.busy, ordered.isEmpty { deferred = true; return }
        pending = true
        DispatchQueue.main.async { [weak self] in self?.prepare() }
    }

    private func prepare() {
        pending = false
        guard let scroll else { return }
        let clip = scroll.contentView
        viewport = clip.bounds.size
        let anchor = ordered.indices.contains(count - 1) ? ordered[count - 1] : nil
        ordered = entries.values.sorted { $0.start < $1.start }
        height = max(PT.band, ordered.map(\.height).max() ?? 0) + Self.apart
        plan = PlatePlan(starts: ordered.map(\.start), height: height, viewport: viewport.height, lead: Self.lead)
        let size = NSSize(width: viewport.width, height: height)
        for v in earlier.values { v.removeFromSuperview() }
        earlier = [:]
        for v in plates.values { v.frame.size = size }
        count = -1
        if let key = returning, let i = ordered.firstIndex(where: { $0.key == key }) {
            seek(plan.stops[i])
        } else if let anchor, let next = entries[anchor.key], next.start != anchor.start {
            seek(clip.bounds.minY + next.start - anchor.start)
        }
        moved()
    }

    /// A stopped heading is made the first time the list is scrolled to it. Most visits never scroll,
    /// and a page still arriving would otherwise make every one of them again for each batch of rows.
    private func mounted(_ v: Plate) -> Plate {
        v.frame.size = NSSize(width: viewport.width, height: height)
        v.isHidden = true
        if let scroll { scroll.addSubview(v, positioned: .above, relativeTo: strip) }
        return v
    }
    private func plate(_ item: Entry) -> Plate {
        if let v = plates[item.key] { return v }
        let v = mounted(Plate(item: item, stack: self))
        plates[item.key] = v
        return v
    }
    private func menu(_ n: Int) -> Plate {
        if let v = earlier[n] { return v }
        let v = mounted(Plate(item: ordered[n - 1], stack: self, earlier: ordered.prefix(n)))
        earlier[n] = v
        return v
    }

    func top() {
        returning = nil
        count = -1
        seek(0)
        moved()
    }

    /// Draws a heading and takes no clicks, so the plate under it gets them.
    private final class Drawing: NSHostingView<AnyView> {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func accessibilityChildren() -> [Any]? { [] }
    }

    /// Prepared once per heading, the first time it is held. Moving these never
    /// changes the SwiftUI document, even when a menu replaces the first slot.
    private final class Plate: NSButton {
        let item: Entry
        let earlier: ArraySlice<Entry>
        weak var stack: BoardStack?

        init(item: Entry, stack: BoardStack, earlier: ArraySlice<Entry> = []) {
            self.item = item
            self.stack = stack
            self.earlier = earlier
            let title = earlier.isEmpty ? item.title : "\(earlier.count) earlier groups"
            let face = item.face()
            super.init(frame: CGRect(x: 0, y: 0, width: PT.width, height: item.height))
            isBordered = false
            self.title = ""
            setAccessibilityLabel(title)
            toolTip = earlier.isEmpty ? "Back to " + title : "Go back to a group"
            target = self
            action = #selector(activatePlate)
            let head = earlier.isEmpty ? face.view : AnyView(KitSection(title: title, icon: "chevron.down")
                .afterTitle(HStack { if let lamp = PlatePlan.worst(earlier.map(\.lamp)) { KitLamp(aspect: lamp) } }))
            let drawing = Drawing(rootView: face.dressed(head.frame(width: item.width, height: item.height)))
            drawing.frame = CGRect(x: item.x, y: 0, width: item.width, height: item.height)
            addSubview(drawing)
            guard earlier.isEmpty else { return }
            let end = item.x + item.width
            if item.fold != nil {
                // the drawing shows the chevron; this is the part of it that takes the click
                let b = NSButton(title: "", target: self, action: #selector(fold))
                b.isBordered = false
                b.isTransparent = true
                b.setAccessibilityLabel("Fold or open " + title)
                b.toolTip = "Fold or open this section. Option-click does every section of the tab."
                b.frame = CGRect(x: end - si(18), y: 0, width: si(18), height: item.height)
                addSubview(b)
            }
            if let trailing = face.trailing {
                let host = NSHostingView(rootView: face.dressed(trailing))
                let size = host.fittingSize
                let right = end - (item.fold == nil ? 0 : si(18) + PT.gapS)
                host.frame = CGRect(x: right - size.width, y: (item.height - size.height) / 2, width: size.width, height: size.height)
                addSubview(host)
            }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? {
            if isHidden { return nil }
            let local = convert(point, from: superview)
            for v in subviews.reversed() where v.frame.contains(local) {
                if let child = v.hitTest(local) { return child }
            }
            return super.hitTest(point)
        }
        override func draw(_ dirtyRect: NSRect) {}
        @objc private func fold() { item.fold?() }
        @objc private func activatePlate() {
            if !earlier.isEmpty {
                let menu = NSMenu()
                for group in earlier {
                    let link = menu.addItem(withTitle: group.title, action: #selector(pick(_:)), keyEquivalent: "")
                    link.target = self
                    link.representedObject = group.key
                }
                menu.popUp(positioning: nil, at: .zero, in: self)
            } else if NSEvent.modifierFlags.contains(.option) { fold() }
            else { stack?.jump(item.key) }
        }
        @objc private func pick(_ sender: NSMenuItem) {
            if let key = sender.representedObject as? String { stack?.jump(key) }
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            guard earlier.isEmpty, DeskSection.source(item.scope) != nil else { return nil }
            let menu = NSMenu()
            menu.addItem(withTitle: "Keep on the desktop", action: #selector(pin), keyEquivalent: "").target = self
            return menu
        }
        @objc private func pin() { DeskPanels.shared.pin(.section, DeskSection.id(item.scope, item.title)) }
    }

    func jump(_ key: String) {
        guard let i = ordered.firstIndex(where: { $0.key == key }) else { return }
        returning = key
        FoldMemory.shared.reveal(key)
        glide(plan.stops[i])
        moved()
        DispatchQueue.main.async { [weak self] in self?.returning = nil }
    }

    private func trim(_ clip: NSClipView, _ covered: CGFloat) {
        guard covered > 0 else {
            if clip.layer?.mask != nil { clip.layer?.mask = nil }
            return
        }
        clip.wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var shown = clip.bounds
        shown.size.height = max(0, shown.height - covered)
        if clip.isFlipped { shown.origin.y += covered }
        if cut.frame != shown {
            cut.frame = shown
            // rows fade out just under the held headings instead of being sliced
            cut.colors = [CGColor.clear, CGColor.black]
            let depth = shown.height > 0 ? min(1, Self.fade / shown.height) : 1
            cut.startPoint = CGPoint(x: 0.5, y: clip.isFlipped ? 0 : 1)
            cut.endPoint = CGPoint(x: 0.5, y: clip.isFlipped ? depth : 1 - depth)
        }
        if clip.layer?.mask !== cut { clip.layer?.mask = cut }
        CATransaction.commit()
    }

    /// Scrolls to a heading's stop the way the panel's other movements arrive: eased, and still when motion is reduced
    /// or the display is asleep.
    /// The clip's own notifications carry the pinned plates along, so they settle as the list does.
    private func glide(_ y: CGFloat) {
        guard let scroll, let doc = scroll.documentView else { return }
        let clip = scroll.contentView
        let target = max(0, min(y, doc.frame.height - clip.bounds.height))
        guard !Motion.reduced, !Motion.asleep, abs(target - clip.bounds.minY) > 1 else { seek(y); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Motion.slowTime
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: target))
        }, completionHandler: { [weak self, weak scroll] in
            if let scroll { scroll.reflectScrolledClipView(scroll.contentView) }
            self?.moved()
        })
    }

    private func seek(_ y: CGFloat) {
        guard let scroll, let doc = scroll.documentView else { return }
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: 0, y: max(0, min(y, doc.frame.height - clip.bounds.height))))
        scroll.reflectScrolledClipView(clip)
    }

    @objc private func moved() {
        guard let scroll else { return }
        let clip = scroll.contentView
        guard viewport == clip.bounds.size else { schedule(); return }
        let y = clip.bounds.minY
        let n = plan.count(at: y)
        if count != n {
            count = n
            let hidden = plan.earlier(n)
            var next = [Plate]()
            if hidden > 0 { next.append(menu(hidden)) }
            for entry in ordered[hidden..<n] { next.append(plate(entry)) }
            for v in visible where !next.contains(v) { v.isHidden = true }
            for v in next { v.isHidden = false }
            visible = next
        }
        // The incoming plate pushes the previous stack through the last slot.
        let push = n >= plan.slots && n < ordered.count ? max(0, y + Self.lead + CGFloat(plan.slots) * height - ordered[n].start) : 0
        for (i, view) in visible.enumerated() {
            let offset = Self.lead + CGFloat(i) * height - push
            let top = scroll.isFlipped ? clip.frame.minY + offset : clip.frame.maxY - offset - height
            if view.frame.origin.y != top { view.setFrameOrigin(NSPoint(x: clip.frame.minX, y: top)) }
            // the one being pushed out fades as it goes
            let alpha = i == 0 && push > 0 ? max(0, 1 - push / (height * 0.7)) : 1
            if view.alphaValue != alpha { view.alphaValue = alpha }
        }
        strip.isHidden = visible.isEmpty
        strip.frame = CGRect(x: clip.frame.minX, y: scroll.isFlipped ? clip.frame.minY : clip.frame.maxY - Self.lead, width: clip.frame.width, height: Self.lead)
        let covered = visible.isEmpty ? 0 : Self.lead + CGFloat(visible.count) * height - Self.apart - push
        trim(clip, covered)
        targets?.heldInWindow = covered <= 0 ? .null : scroll.convert(CGRect(x: clip.frame.minX, y: scroll.isFlipped ? clip.frame.minY : clip.frame.maxY - covered,
                                                                            width: clip.frame.width, height: covered), to: nil)
    }
}

/// A held section heading on its own, at the panel's width.
struct KitPinnedPlate: NSViewRepresentable {
    let title: String
    var icon: String?
    var count: Int?
    var lamp: Aspect?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line

    func makeNSView(context: Context) -> NSView {
        let face = BoardStack.Face(view: AnyView(KitFoldHead(title: title, icon: icon, count: count, lamp: lamp, open: true, foldable: false) { EmptyView() }),
                                   trailing: nil, look: look, line: line)
        return BoardStack.pinnedView(.init(key: "pinned-" + title, title: title, start: 0, lamp: lamp, height: PT.band, scope: "",
                                           fold: nil, open: true, face: { face }))
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct BoardAttachment: NSViewRepresentable {
    let stack: BoardStack
    final class Marker: NSView {
        weak var stack: BoardStack?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); stack?.attach(enclosingScrollView) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Marker { let v = Marker(); v.stack = stack; return v }
    func updateNSView(_ view: Marker, context: Context) {
        stack.targets = ScrollTargets.forSpace(context.environment.panelSpace)
        stack.attach(view.enclosingScrollView)
    }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.stack?.attach(nil) }
}

/// A scrolling surface outside the main panel gets its own return stack.
/// A single section on the desktop has no plate to register.
private struct PlateStackKey: EnvironmentKey { static let defaultValue: BoardStack? = nil }
extension EnvironmentValues {
    var plateStack: BoardStack? {
        get { self[PlateStackKey.self] }
        set { self[PlateStackKey.self] = newValue }
    }
}
struct GroupDocument<Content: View>: View {
    @State private var stack = BoardStack()
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .coordinateSpace(name: BoardStack.space)
            .background(BoardAttachment(stack: stack))
            .environment(\.plateStack, stack)
    }
}

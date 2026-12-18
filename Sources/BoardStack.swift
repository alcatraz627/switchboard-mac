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
    init(starts: [CGFloat], height: CGFloat, viewport: CGFloat) {
        let slots = viewport < height * 9 ? 2 : 3
        self.slots = slots
        stops = starts.enumerated().map { $1 - CGFloat(min($0, slots - 1)) * height }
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
    struct Entry {
        let key: String
        let title: String
        let start: CGFloat
        let lamp: Aspect?
        let height: CGFloat
        let scope: String
        let fold: (() -> Void)?
        let open: Bool
        /// Asked for when the heading is first pinned. A page still filling reports its headings
        /// for every batch of rows, and most visits never scroll one to the top.
        let face: () -> Face
    }
    struct Face {
        let label: NSAttributedString
        let symbol: NSImage?
        let color: NSColor
        let trailing: AnyView?
        /// The icon's colour (the line colour of the space) and the band the heading stands on.
        var tint: NSColor?
        var fill: NSColor?
    }

    /// One heading drawn as it is once pinned to the top of a list, for a picture of it on its own.
    static func pinnedView(_ item: Entry) -> NSView { Plate(item: item, stack: BoardStack()) }

    private weak var scroll: NSScrollView?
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
    private let cut = CALayer()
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
            scroll.contentView.layer?.mask = nil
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
        height = max(sc(22), ordered.map(\.height).max() ?? 0)
        plan = PlatePlan(starts: ordered.map(\.start), height: height, viewport: viewport.height)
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
        if let scroll { scroll.addSubview(v, positioned: .above, relativeTo: scroll.contentView) }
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

    /// Prepared once per heading. Clipping and translating these buttons never
    /// changes the SwiftUI document, even when a menu replaces the first slot.
    private final class Plate: NSButton {
        let item: Entry
        let earlier: ArraySlice<Entry>
        weak var stack: BoardStack?
        let caption: NSAttributedString
        let symbol: NSImage?
        let lamp: NSColor?
        let fill: NSColor?
        var trailingWidth: CGFloat = 0

        init(item: Entry, stack: BoardStack, earlier: ArraySlice<Entry> = []) {
            self.item = item
            self.stack = stack
            self.earlier = earlier
            let title = earlier.isEmpty ? item.title : "\(earlier.count) earlier groups"
            let face = item.face()
            let icon = earlier.isEmpty ? face.symbol : NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
            symbol = icon?.withSymbolConfiguration(.init(paletteColors: [earlier.isEmpty ? face.tint ?? .labelColor : .labelColor]))
            fill = face.fill
            caption = earlier.isEmpty ? face.label : NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: sw(11), weight: .semibold), .foregroundColor: NSColor.labelColor])
            let worst = PlatePlan.worst(earlier.map(\.lamp))
            lamp = earlier.isEmpty ? (item.lamp == nil ? nil : face.color) : earlier.first { $0.lamp == worst && worst != nil }?.face().color
            super.init(frame: CGRect(x: 0, y: 0, width: PT.width, height: sc(22)))
            isBordered = false
            self.title = ""
            setAccessibilityLabel(title)
            toolTip = earlier.isEmpty ? "Back to " + title : "Go back to a group"
            target = self
            action = #selector(activatePlate)
            if earlier.isEmpty {
                if item.fold != nil {
                    let b = NSButton(image: NSImage(systemSymbolName: item.open ? "chevron.down" : "chevron.right", accessibilityDescription: "Fold or open " + title)!,
                                     target: self, action: #selector(fold))
                    b.isBordered = false
                    b.toolTip = "Fold or open this section. Option-click does every section of the tab."
                    b.frame = CGRect(x: PT.width - PT.gap - si(18), y: 0, width: si(18), height: sc(22))
                    b.autoresizingMask = [.minXMargin, .height]
                    addSubview(b)
                }
                if let trailing = face.trailing {
                    let host = NSHostingView(rootView: trailing)
                    let size = host.fittingSize
                    trailingWidth = size.width + sc(6)
                    host.frame = CGRect(x: PT.width - PT.gap - si(22) - trailingWidth, y: 0, width: size.width, height: size.height)
                    host.autoresizingMask = [.minXMargin]
                    addSubview(host)
                }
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
        override func draw(_ dirtyRect: NSRect) {
            if let fill {
                fill.setFill()
                bounds.fill()
            }
            let inset = earlier.isEmpty && symbol != nil ? si(17) : 0
            if inset > 0 {
                symbol?.draw(in: CGRect(x: PT.gap, y: bounds.midY - si(6), width: si(12), height: si(12)))
            }
            let width = bounds.width - 2 * PT.gap - si(36) - trailingWidth - inset
            let size = caption.size()
            let rect = CGRect(x: PT.gap + inset, y: (bounds.height - size.height) / 2, width: max(1,width), height: size.height)
            caption.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            var x = rect.minX + min(width, size.width) + sc(6)
            if let lamp {
                lamp.setFill()
                NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - si(4), width: si(8), height: si(8))).fill()
                x += si(14)
            }
            if !earlier.isEmpty {
                symbol?.draw(in: CGRect(x: x, y: bounds.midY - 4, width: 10, height: 8))
                x += 16
            }
            NSColor.separatorColor.setFill()
            CGRect(x: x, y: floor(bounds.midY), width: max(0, bounds.width - x - PT.gap - si(23) - trailingWidth), height: 1).fill()
        }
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
        cut.backgroundColor = .black
        var shown = clip.bounds
        shown.size.height = max(0, shown.height - covered)
        if clip.isFlipped { shown.origin.y += covered }
        if cut.frame != shown { cut.frame = shown }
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
        let push = n >= plan.slots && n < ordered.count ? max(0, y + CGFloat(plan.slots) * height - ordered[n].start) : 0
        for (i, view) in visible.enumerated() {
            let offset = CGFloat(i) * height - push
            let top = scroll.isFlipped ? clip.frame.minY + offset : clip.frame.maxY - offset - height
            if view.frame.origin.y != top { view.setFrameOrigin(NSPoint(x: clip.frame.minX, y: top)) }
        }
        trim(clip, CGFloat(visible.count) * height - push)
    }
}

extension BoardStack.Face {
    /// A section heading's pinned face: its icon in the line colour, its name in capitals, a count and any words.
    static func heading(title: String, count: Int?, words: String?, icon: String?, lamp: Aspect?, look: Look, line: String,
                        trailing: AnyView?) -> BoardStack.Face {
        let label = NSMutableAttributedString(string: title.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: sw(11), weight: .semibold),
            .kern: 1, .foregroundColor: NSColor.labelColor])
        let detail = [count.map(String.init), words].compactMap { $0 }.joined(separator: "  ")
        label.append(NSAttributedString(string: "  " + detail, attributes: [
            .font: NSFont.systemFont(ofSize: sw(11)), .foregroundColor: look.faint.ns]))
        return .init(label: label, symbol: (icon ?? Icons.section[title]).flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) },
                     color: look.tone(lamp ?? .idle).ns, trailing: trailing, tint: look.line(line).ns, fill: look.pinPlate.ns)
    }
}

/// A pinned section heading on its own, at the panel's width.
struct KitPinnedPlate: NSViewRepresentable {
    let title: String
    var icon: String?
    var count: Int?
    var lamp: Aspect?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line

    func makeNSView(context: Context) -> NSView {
        let face = BoardStack.Face.heading(title: title, count: count, words: nil, icon: icon, lamp: lamp, look: look, line: line, trailing: nil)
        return BoardStack.pinnedView(.init(key: "pinned-" + title, title: title, start: 0, lamp: lamp, height: sc(22), scope: "",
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
    func updateNSView(_ view: Marker, context: Context) { stack.attach(view.enclosingScrollView) }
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

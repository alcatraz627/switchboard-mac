import AppKit
import SwiftUI

/// The panel that hangs flush under the menu bar icon, with no arrow, the way the
/// system's own menu bar dropdowns do. Every Claude-made Mac app uses this shape.
///
/// It answers the handful of calls the app used to make on an NSPopover (isShown,
/// show, performClose, a transient behaviour, the did-close callback), so the
/// controller kept its shape when the popover went. Its top edge stays put once
/// placed, so a tab that grows the content extends the panel downward.
final class AnchoredPanel: NSObject {
    private let window = AnchoredWindow()
    private var outsideClick: Any?
    private var localClick: Any?
    private var resign: Any?
    weak var delegate: NSPopoverDelegate?
    /// Transient closes on a click anywhere else; application-defined stays until closed.
    var behavior: NSPopover.Behavior = .transient
    /// Kept for the popover's API; the panel fades in either way unless motion is reduced.
    var animates = true

    override init() {
        super.init()
        window.onCancel = { [weak self] in self?.performClose(nil) }
    }

    var isShown: Bool { window.isVisible }

    /// The panel's window, which a confirm hangs its sheet from.
    var hostWindow: NSWindow { window }

    var contentViewController: NSViewController? {
        get { window.contentViewController }
        set { window.contentViewController = newValue }
    }

    /// Hang the panel under `view` (the status item's button) and give it the keyboard.
    func show(relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge) {
        guard !isShown else { return }
        window.anchor(below: view)
        let fade = animates && !Motion.reduced
        window.alphaValue = fade ? 0 : 1
        window.makeKeyAndOrderFront(nil)
        // a test run opens it too, see-through, so nobody sees it
        if Front.quiet { window.alphaValue = 0; window.ignoresMouseEvents = true }
        else if fade { NSAnimationContext.runAnimationGroup { $0.duration = Motion.fastTime; window.animator().alphaValue = 1 } }
        (view as? NSButton)?.highlight(true)
        highlighted = view as? NSButton
        // a click in another app closes a transient panel
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            // a question on the panel stays until it is answered, so a click elsewhere leaves both
            guard let self, self.behavior == .transient, self.window.attachedSheet == nil else { return }
            self.performClose(nil)
        }
        // a click in another of this app's windows closes it too; the panel's own small
        // popovers (a timed change, a colour) and the menu bar icon do not
        localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self, self.behavior == .transient, let w = e.window, w !== self.window,
                  w !== self.highlighted?.window, !Self.belongsToPanel(w, panel: self.window) else { return e }
            self.performClose(nil)
            return e
        }
    }

    private weak var highlighted: NSButton?

    /// A window that is part of the panel: a popover or menu opened from inside it, or a
    /// question it asked (a confirm sheet, a file chooser), so answering one keeps the panel open.
    static func belongsToPanel(_ w: NSWindow, panel: NSWindow) -> Bool {
        if w.parent === panel || w.sheetParent === panel || w is KitConfirmWindow || w === NSApp.modalWindow { return true }
        let kind = String(describing: type(of: w))
        return kind.contains("Popover") || kind.contains("Menu") || kind.contains("Alert")
    }

    func performClose(_ sender: Any?) {
        [outsideClick, localClick].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        outsideClick = nil
        localClick = nil
        guard isShown else { return }
        // closing the panel takes its question with it, and a cancelled question runs nothing
        KitConfirm.cancelSheet(on: window)
        window.orderOut(nil)
        highlighted?.highlight(false)
        highlighted = nil
        delegate?.popoverDidClose?(Notification(name: NSPopover.didCloseNotification, object: self))
    }
}

/// The window under the panel: borderless, above other apps, on every Space, and
/// able to take the keyboard without making Switchboard the frontmost app.
private final class AnchoredWindow: NSPanel {
    var onCancel: (() -> Void)?
    private var keepsTopEdge = false

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var r = frameRect
        if keepsTopEdge, frame.height > 0, r.height != frame.height { r.origin.y = frame.maxY - r.height }
        super.setFrame(r, display: flag)
    }

    /// Centred under the icon, kept on screen, its top a few points below the menu bar.
    func anchor(below view: NSView) {
        guard let bw = view.window, let screen = bw.screen ?? NSScreen.main else { return }
        let b = bw.convertToScreen(view.convert(view.bounds, to: nil))
        contentView?.layoutSubtreeIfNeeded()
        let size = contentViewController?.preferredContentSize.nonZero ?? contentView?.fittingSize ?? frame.size
        let vis = screen.visibleFrame
        let x = min(max(b.midX - size.width / 2, vis.minX + 6), vis.maxX - size.width - 6)
        keepsTopEdge = false
        setFrame(NSRect(x: x, y: b.minY - size.height - 5, width: size.width, height: size.height), display: true)
        keepsTopEdge = true
    }
}

private extension NSSize {
    var nonZero: NSSize? { width > 0 && height > 0 ? self : nil }
}

/// The rounded, translucent backdrop the panel's content sits on, with a hairline
/// edge that keeps it apart from a desktop of a similar colour.
struct PanelSurface: ViewModifier {
    @Environment(\.look) private var look

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: look.radius.panel, style: .continuous)
        content
            // a warm tint over the blur in light, so text keeps its contrast over a bright wallpaper; none in dark
            .background(PanelBlur().overlay(look.panelTint.color).clipShape(shape))
            .overlay(shape.strokeBorder(look.panelLine.color))
            .clipShape(shape)
    }
}

/// The same blur macOS puts behind its own menu bar panels, kept active while the app is not frontmost.
private struct PanelBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

extension View {
    func panelSurface() -> some View { modifier(PanelSurface()) }
}

// KitConfirm.swift
// The one confirm: a sheet that hangs from the panel and asks before an action that cannot be undone,
// reaches outside the Mac or widens access. Every ask in the app goes through here, so the panel stays
// open while one is up and no confirm can show two buttons of the same name.

import AppKit
import SwiftUI

enum KitConfirm {
    /// What one confirm says. `fields` are placeholders for text boxes, for the one ask that collects words.
    /// A `notice` has a single plain button and nothing to run.
    struct Ask: Equatable {
        var title: String
        var detail: String? = nil
        var verb: String
        var destructive = false
        var fields: [String] = []
        var notice = false
    }

    /// Titles a verb may never have: they say nothing about the action, and Cancel beside Cancel is the defect this part ends.
    static let refusedVerbs: Set<String> = ["cancel", "ok", "close"]
    static let fallbackVerb = "Continue"

    static func accepts(verb: String) -> Bool {
        let word = verb.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !word.isEmpty && !refusedVerbs.contains(word)
    }

    /// The verb as drawn: a refused one reads Continue, so no build ever shows two Cancels.
    static func safeVerb(_ verb: String) -> String { accepts(verb: verb) ? verb : fallbackVerb }

    /// The assertion: a refused verb stops a debug build at the call that wrote it.
    static func checked(_ verb: String) -> String {
        assert(accepts(verb: verb), "KitConfirm: the verb names the action, never Cancel, OK or Close: \(verb)")
        return safeVerb(verb)
    }

    /// Return confirms a plain action. A destructive one needs a click or ⌘Return, so a held key cannot delete.
    static func returnConfirms(destructive: Bool) -> Bool { !destructive }

    /// A question written as one sentence of title and one of body ("Stop it? Apps lose their connection.")
    /// becomes a title and a body; one sentence stays a title.
    static func split(_ question: String) -> (title: String, detail: String?) {
        guard let r = question.range(of: "? ") else { return (question, nil) }
        let title = String(question[..<r.upperBound]).trimmingCharacters(in: .whitespaces)
        let rest = String(question[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return (title, rest.isEmpty ? nil : rest)
    }

    private static let deletingWords: Set<String> = ["delete", "remove", "forget", "clear", "prune", "reap", "erase", "tear", "discard", "empty", "wipe", "uninstall", "trash"]

    /// True when a question whose button reads `verb` deletes something, so its button is the stop colour.
    static func deletes(verb: String, question: String) -> Bool {
        func first(_ s: String) -> String { s.lowercased().split(separator: " ").first.map(String.init) ?? "" }
        return deletingWords.contains(first(verb)) || deletingWords.contains(first(question))
            || question.lowercased().contains(" delete ")
    }

    // ── Presenting ──────────────────────────────────────────────────────────────

    /// The confirm that is up. A second ask while one is up is dropped, so a held key or a double click cannot stack two.
    private(set) static weak var open: KitConfirmSession?
    /// The confirm's own window when no panel could carry a sheet. Held here because nothing else owns it.
    fileprivate(set) static var standalone: KitConfirmWindow?

    /// The window a sheet can hang from: the key window when it is one of ours that can carry one, else the frontmost such window.
    /// A hover card is a popover and cannot carry a sheet, so it is passed over.
    static func hostWindow() -> NSWindow? {
        func carries(_ w: NSWindow) -> Bool {
            guard w.isVisible, w.sheetParent == nil, !(w is KitConfirmWindow), w.canBecomeKey, w.contentView != nil else { return false }
            let kind = String(describing: type(of: w))
            return !["Popover", "Menu", "StatusBar", "Alert", "Tooltip"].contains { kind.contains($0) }
        }
        for w in [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }) + NSApp.orderedWindows where carries(w) { return w }
        return nil
    }

    /// Asks, and runs `then` with the answers of its text boxes only if the verb is pressed, exactly once.
    /// Cancel, Escape, a closed panel and a dropped ask run nothing. Returns nil when another confirm is up.
    @discardableResult
    static func ask(_ a: Ask, on host: NSWindow? = KitConfirm.hostWindow(), then: @escaping ([String]) -> Void) -> KitConfirmSession? {
        if let up = open, up.answered == nil {
            // a host that closed without ending its sheet leaves a question nobody can answer: that is a cancel
            if up.window?.isVisible == true { return nil }
            up.answer(false)
        }
        let session = KitConfirmSession(a, action: then)
        open = session
        show(session, on: host)
        return session
    }

    /// The common case: a title, an optional body and a verb, with nothing to collect.
    @discardableResult
    static func ask(_ title: String, _ detail: String? = nil, verb: String, destructive: Bool = false,
                    on host: NSWindow? = KitConfirm.hostWindow(), then: @escaping () -> Void) -> KitConfirmSession? {
        ask(Ask(title: title, detail: detail, verb: verb, destructive: destructive), on: host) { _ in then() }
    }

    /// Tells something and asks nothing: one plain button.
    @discardableResult
    static func tell(_ title: String, _ detail: String? = nil, on host: NSWindow? = KitConfirm.hostWindow()) -> KitConfirmSession? {
        ask(Ask(title: title, detail: detail, verb: "Dismiss", notice: true), on: host) { _ in }
    }

    private static func lineSpace() -> String {
        Visibility.space(of: AppDefaults.store.string(forKey: PolicyPanel.tabKey) ?? "") ?? ""
    }

    private static func show(_ s: KitConfirmSession, on host: NSWindow?) {
        let root = ScaledRoot { KitConfirmView(session: s) }.environment(\.lineSpace, lineSpace())
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = [.preferredContentSize]
        let w = KitConfirmWindow(session: s)
        s.window = w
        w.contentViewController = controller
        w.setContentSize(controller.view.fittingSize)
        // a form takes typing, and a menu bar app only takes keystrokes once it is the active app
        if !s.ask.fields.isEmpty { Front.activate() }
        if let host {
            s.close = { [weak host, weak w] in if let host, let w { host.endSheet(w, returnCode: .cancel) } }
            // any other way the sheet ends (the host closing under it) is a cancel; after an answer this does nothing
            host.beginSheet(w) { _ in s.answer(false) }
            if Front.quiet { w.alphaValue = 0 }
            w.makeKey()
        } else {
            w.level = .floating
            if let f = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
                w.setFrameOrigin(NSPoint(x: f.midX - w.frame.width / 2, y: f.minY + f.height * 0.7 - w.frame.height / 2))
            }
            s.close = { w.orderOut(nil); if standalone === w { standalone = nil } }
            standalone = w
            Front.activate()
            Front.show(w)
            w.makeKey()
        }
    }

    /// Ends whatever sheet hangs from `host` as a cancel: the panel closing takes its question with it.
    static func cancelSheet(on host: NSWindow) {
        (host.attachedSheet as? KitConfirmWindow)?.session?.answer(false)
    }
}

/// One confirm's state and its single answer.
final class KitConfirmSession: ObservableObject {
    let ask: KitConfirm.Ask
    /// The verb as drawn.
    let verb: String
    @Published var values: [String]
    /// nil while it is up, true once the verb was pressed, false once it was cancelled.
    private(set) var answered: Bool?
    private let action: ([String]) -> Void
    /// Takes the sheet or window down; set by whoever showed it.
    var close: () -> Void = {}
    /// The sheet or window that carries it, to tell a question still up from one whose host went away.
    fileprivate(set) weak var window: NSWindow?

    init(_ ask: KitConfirm.Ask, action: @escaping ([String]) -> Void) {
        self.ask = ask
        self.verb = KitConfirm.checked(ask.verb)
        self.values = Array(repeating: "", count: ask.fields.count)
        self.action = action
    }

    /// The only way out. The first answer counts and every later one does nothing, so the action runs once or never.
    func answer(_ go: Bool) {
        guard answered == nil else { return }
        answered = go
        close()
        close = {}
        if go { action(values) }
    }
}

/// The sheet's window: no frame of its own, the view draws the surface. Escape cancels.
final class KitConfirmWindow: NSPanel {
    private(set) weak var session: KitConfirmSession?

    init(session: KitConfirmSession) {
        self.session = session
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { session?.answer(false) }
}

/// What the sheet shows: a title, an optional body, optional text boxes, then Cancel on the left and the verb on the right.
struct KitConfirmView: View {
    @ObservedObject var session: KitConfirmSession
    @FocusState private var focus: Int?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    var body: some View {
        let ask = session.ask
        VStack(alignment: .leading, spacing: PT.gap) {
            VStack(alignment: .leading, spacing: PT.gapXS) {
                Text(ask.title).font(PT.title).fixedSize(horizontal: false, vertical: true)
                if let detail = ask.detail {
                    Text(detail).font(PT.label).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !ask.fields.isEmpty {
                VStack(spacing: PT.gapXS) {
                    ForEach(Array(ask.fields.enumerated()), id: \.offset) { i, placeholder in field(i, placeholder) }
                }
            }
            HStack(spacing: PT.gapS) {
                Spacer(minLength: 0)
                if !ask.notice { cancel }
                verb
            }
        }
        .padding(PT.gapL)
        .frame(width: sw(320), alignment: .leading)
        .panelSurface()
        .onAppear { if !ask.fields.isEmpty { focus = 0 } }
    }

    private var cancel: some View {
        Button { session.answer(false) } label: { face("Cancel", fill: Color.primary.opacity(0.08), stroke: .clear, ink: .primary) }
            .buttonStyle(KitPressStyle(radius: look.radius.control))
            .keyboardShortcut(.cancelAction)
    }

    @ViewBuilder private var verb: some View {
        let ask = session.ask
        let line = look.line(space).color
        let button = Button { session.answer(true) } label: {
            if ask.destructive {
                // The darker of the two stop reds in both modes: white on the bright one is 3:1, too faint to read.
                face(session.verb, fill: Color(nsColor: look.aspect.stop.light), stroke: .clear, ink: .white)
            } else {
                face(session.verb, fill: line.opacity(0.22), stroke: line, ink: .primary)
            }
        }
        .buttonStyle(KitPressStyle(radius: look.radius.control))
        if KitConfirm.returnConfirms(destructive: ask.destructive) {
            button.keyboardShortcut(.defaultAction)
        } else {
            button.keyboardShortcut(.return, modifiers: .command)
        }
    }

    private func face(_ title: String, fill: Color, stroke: Color, ink: Color) -> some View {
        Text(title).font(PT.label.weight(.semibold)).foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, PT.gap)
            .frame(minWidth: sc(72), minHeight: sc(28), maxHeight: sc(28))
            .background(RoundedRectangle(cornerRadius: look.radius.control).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: look.radius.control).strokeBorder(stroke, lineWidth: 1))
            .contentShape(Rectangle())
    }

    private func field(_ i: Int, _ placeholder: String) -> some View {
        TextField(placeholder, text: Binding(get: { session.values.indices.contains(i) ? session.values[i] : "" },
                                             set: { if session.values.indices.contains(i) { session.values[i] = $0 } }))
            .textFieldStyle(.plain).font(PT.label).focused($focus, equals: i)
            .padding(.horizontal, PT.gapS).frame(height: sc(28))
            .background(RoundedRectangle(cornerRadius: look.radius.control).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: look.radius.control)
                .strokeBorder(look.line(space).color.opacity(focus == i ? 0.7 : 0), lineWidth: 1))
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

func probeConfirm() -> [String] {
    var out: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") { out.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")") }
    func settle(_ seconds: Double = 0.35) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    // the verb: Cancel, OK and Close are refused, in any case and with stray spaces; an empty one too
    let refused = ["Cancel", "cancel", " CANCEL ", "OK", "Ok", "Close", "close", ""]
    check("a verb titled Cancel, OK, Close or nothing is refused", refused.allSatisfy { !KitConfirm.accepts(verb: $0) },
          refused.filter { KitConfirm.accepts(verb: $0) }.joined(separator: ","))
    check("a verb that names an action is accepted", ["Delete", "Turn off", "Allow", "Save", "Stop"].allSatisfy { KitConfirm.accepts(verb: $0) })
    check("a refused verb is drawn as Continue, never as Cancel",
          KitConfirm.safeVerb("Cancel") == "Continue" && KitConfirm.safeVerb("OK") == "Continue" && KitConfirm.safeVerb("Delete") == "Delete")
    check("a row button named Cancel, OK or Close reads Continue in its confirm",
          ["Cancel", "OK", "Close"].allSatisfy { RowConfirm.verb($0) == "Continue" } && RowConfirm.verb("Clear all") == "Clear all")

    // the answer: Cancel runs nothing, the verb runs the action exactly once
    func run(_ answers: [Bool]) -> Int {
        var ran = 0
        let s = KitConfirmSession(.init(title: "t", verb: "Delete", destructive: true), action: { _ in ran += 1 })
        for a in answers { s.answer(a) }
        return ran
    }
    check("Cancel runs nothing", run([false]) == 0)
    check("the verb runs the action once", run([true]) == 1)
    check("a second press of the verb runs nothing more", run([true, true, true]) == 1, "\(run([true, true, true]))")
    check("an answer after Cancel runs nothing", run([false, true]) == 0)
    check("a cancel after the verb does not undo it or run it again", run([true, false]) == 1)
    var heard: [String] = []
    let form = KitConfirmSession(.init(title: "t", verb: "Save", fields: ["a", "b"]), action: { heard = $0 })
    form.values = ["one", "two"]; form.answer(true)
    check("the text boxes' words reach the action", heard == ["one", "two"], "\(heard)")

    // keys: Return confirms a plain action, never a destructive one
    check("Return confirms a plain verb and not a destructive one",
          KitConfirm.returnConfirms(destructive: false) && !KitConfirm.returnConfirms(destructive: true))

    // words: one question becomes a title and a body; which verbs delete
    let two = KitConfirm.split("Stop csync? Apps connected to it lose their connection.")
    check("a question of two sentences is a title and a body",
          two.title == "Stop csync?" && two.detail == "Apps connected to it lose their connection.", "\(two)")
    check("a one-sentence question stays a title", KitConfirm.split("Undo lets A back in. Go ahead?") == ("Undo lets A back in. Go ahead?", nil))
    check("deleting verbs and questions are told apart",
          KitConfirm.deletes(verb: "Delete", question: "x") && KitConfirm.deletes(verb: "Clear all", question: "x")
          && KitConfirm.deletes(verb: "Continue", question: "Cancel it and delete what has arrived?")
          && !KitConfirm.deletes(verb: "Stop", question: "Stop it? Apps lose their connection.") && !KitConfirm.deletes(verb: "Turn off", question: "Turn Wi-Fi off?"))

    // the panel: a sheet on its window leaves it open, a click inside the sheet does not close it, and closing it cancels the question
    let panel = AnchoredPanel()
    panel.contentViewController = NSHostingController(rootView: Color.clear.frame(width: 300, height: 260))
    let anchor = NSWindow(contentRect: NSRect(x: -4000, y: -3000, width: 40, height: 22), styleMask: [.borderless], backing: .buffered, defer: false)
    let button = NSButton(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
    anchor.contentView = button
    panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    let host = panel.hostWindow
    var ran = 0
    let s1 = KitConfirm.ask("Delete it?", verb: "Delete", destructive: true, on: host) { ran += 1 }
    check("a confirm hangs from the panel's own window", s1 != nil && host.attachedSheet is KitConfirmWindow && panel.isShown)
    check("a second ask while one is up is dropped", KitConfirm.ask("Again?", verb: "Go", on: host) { ran += 10 } == nil)
    if let sheet = host.attachedSheet {
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
        if let click { NSApp.postEvent(click, atStart: false) }
        while let e = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
        check("a click inside the sheet keeps the panel open", panel.isShown)
        check("a window hung from the panel counts as part of it", AnchoredPanel.belongsToPanel(sheet, panel: host) && !AnchoredPanel.belongsToPanel(NSWindow(), panel: host))
    }
    s1?.answer(true); settle()
    check("the verb ends the sheet, runs the action once and leaves the panel open", ran == 1 && host.attachedSheet == nil && panel.isShown, "ran \(ran)")
    let s2 = KitConfirm.ask("Delete it?", verb: "Delete", destructive: true, on: host) { ran += 1 }
    (host.attachedSheet as? KitConfirmWindow)?.cancelOperation(nil); settle()
    check("Escape cancels the sheet, runs nothing and leaves the panel open", s2?.answered == false && ran == 1 && host.attachedSheet == nil && panel.isShown)
    let s3 = KitConfirm.ask("Delete it?", verb: "Delete", destructive: true, on: host) { ran += 1 }
    panel.performClose(nil); settle()
    check("closing the panel cancels its question and runs nothing", s3?.answered == false && ran == 1 && !panel.isShown)

    // no panel: the confirm stands in a window of its own and answers the same way
    var lone = 0
    let s4 = KitConfirm.ask("Stop it?", "Apps lose their connection.", verb: "Stop", on: nil) { lone += 1 }
    check("with no panel the confirm opens in its own window", s4 != nil && KitConfirm.standalone?.isVisible == true)
    s4?.answer(false); settle(0.1)
    check("cancelling it closes the window and runs nothing", lone == 0 && KitConfirm.standalone == nil)
    let s5 = KitConfirm.ask("Stop it?", verb: "Stop", on: nil) { lone += 1 }
    s5?.answer(true)
    check("pressing the verb in it runs the action once", lone == 1 && KitConfirm.standalone == nil)
    return out
}

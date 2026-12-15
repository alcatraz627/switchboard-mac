// KeyDrive.swift
// Drives the real Notes views with key events, in a window of their own, so
// the keyboard path can be checked end to end without a person at the keys:
// the same router the panel uses, then the window's own text handling. Runs
// on the scratch notes folder the caller points SWITCHBOARD_STATE at, and
// saves a picture of the window at each step.

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class KeyDrive {
    private let out: String
    private let space = "drive"
    private var window: NSWindow!
    private var lines: [String] = []
    private var steps: [(String, () -> Void)] = []
    private var shot = 0
    private var trace: Any?
    private var deaf: Any?
    private var nav: NotesNav { NotesNav.forSpace(space) }
    private let store = NotesStore.shared

    init(out: String) { self.out = out }

    func run() {
        guard AppDefaults.store.string(forKey: NotesStore.folderKey)?.isEmpty ?? true else {
            print("FAIL a notes folder is chosen in Settings; the drive only runs on a scratch state folder"); exit(1)
        }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        // The drive hands its keys to the window directly. Anything arriving through
        // the event queue is a person typing elsewhere while the tests run; dropped,
        // so it can never land in a field and fail a step.
        deaf = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { _ in nil }
        // timers of the drive's own, under a key of their own, read when the store first loads
        TimerStore.key = "switchboard.timers.countdowns.drive"
        let seed = [SBTimer(label: "Tea", color: "green", start: Date(), fireAt: Date().addingTimeInterval(600)),
                    SBTimer(label: "Bread", color: "orange", start: Date(), fireAt: Date().addingTimeInterval(900))]
        AppDefaults.store.set(try? JSONEncoder().encode(seed), forKey: TimerStore.key)
        store.load()
        // an awkward note sits in the list the whole way: non-Latin, an emoji, a title past the width, markdown in the body
        _ = store.add(title: "Café ☕ 中文 — a title that goes on past the width of the panel to see what the row does with it",
                      body: "- [ ] task\n`code` and **bold**", color: "red")
        _ = store.add(title: "Second", body: "line two", color: "green")
        _ = store.add(title: "First", body: "the body\nsecond line", color: nil)

        let root = ScaledRoot {
            VStack(spacing: 0) {
                NoteCompose(notes: NotesStore.shared, space: "drive")
                ScrollView { NotesTabView(notes: NotesStore.shared) }.frame(height: 520)
            }
            .frame(width: PT.width)
            .environment(\.panelSpace, "drive")
            .background(Color(nsColor: .windowBackgroundColor))
        }
        let host = NSHostingView(rootView: AnyView(root))
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: PT.width, height: 640),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        Front.show(window)
        plan()
        if ProcessInfo.processInfo.environment["KEYDRIVE_TRACE"] != nil {
            trace = nav.$focus.sink { [weak self] f in
                let r = (self?.window.firstResponder).map { String(describing: Swift.type(of: $0)) } ?? "-"
                FileHandle.standardError.write("  focus → \(f)   (responder now \(r))\n".data(using: .utf8)!)
            }
        }
        // the views draw and hand out the keyboard first, as they would in the panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.next(0) }
    }

    // ── the steps ──

    private func plan() {
        step("the new note has the keyboard when the tab opens") {
            self.check(self.nav.focus == .compose, "\(self.nav.focus)")
            self.check(self.editing?.isEditable == true, "no editable field has the keyboard")
        }
        step("typing goes into the new note's title") {
            self.type("Alpha")
        }
        step("⌘↩ saves it and keeps typing in the saved note, same field, same place") {
            self.check(self.nav.draftTitle == "Alpha", self.nav.draftTitle)
            self.key(kVK_Return, [.command])
        }
        step("the saved note is open for typing") {
            let n = self.store.live.first { $0.title == "Alpha" }
            self.check(n != nil, "no note titled Alpha")
            self.check(self.nav.focus == .open(n?.id ?? "", .title, typing: true), "\(self.nav.focus)")
            self.check(self.nav.draftTitle.isEmpty, "the new-note box still holds \(self.nav.draftTitle)")
            self.check(self.editing?.string == "Alpha", self.editing?.string ?? "no field")
            self.check(self.editing?.selectedRange().location == 5, "cursor at \(self.editing?.selectedRange().location ?? -1)")
            self.type(" more")
        }
        step("Escape stops typing, saves, and leaves the note open to read") {
            self.key(kVK_Escape)
        }
        step("reading: the title holds the keyboard, read-only") {
            let n = self.store.live.first { $0.title.hasPrefix("Alpha") }
            self.check(n?.title == "Alpha more", n?.title ?? "nil")
            self.check(self.nav.focus == .open(n?.id ?? "", .title, typing: false), "\(self.nav.focus)")
            self.check(self.editing == nil, "a field still takes typing: \"\(self.editing?.string ?? "")\"")
            self.key(kVK_DownArrow)
        }
        step("↓ moves to the body, laid out for reading; nothing takes typing") {
            if case .open(_, .body, typing: false) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.check(self.editing == nil, "a field still takes typing")
            self.key(kVK_LeftArrow)
        }
        step("← closes the note and leaves the ring on it") {
            if case .row = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.check(self.responder == nil, "a field still has the keyboard")
            self.key(kVK_DownArrow)
        }
        step("↓ moves to the next note") {
            let ids = self.nav.visible(self.store.live).map(\.id)
            self.check(self.nav.focus == .row(ids[1]), "\(self.nav.focus) of \(ids)")
            self.key(kVK_UpArrow); self.key(kVK_UpArrow)
        }
        step("↑ past the first note reaches the colour filter") {
            self.check(self.nav.focus == .filter(0), "\(self.nav.focus)")
            for _ in 0..<4 { self.key(kVK_RightArrow) }
        }
        step("Space on the green dot shows only green notes") {
            self.check(self.nav.focus == .filter(4), "\(self.nav.focus)")
            self.key(kVK_Space)
        }
        step("only the green note is listed") {
            self.check(self.nav.visible(self.store.live).map(\.title) == ["Second"], "\(self.nav.visible(self.store.live).map(\.title))")
            self.key(kVK_LeftArrow); self.key(kVK_LeftArrow); self.key(kVK_LeftArrow); self.key(kVK_LeftArrow)
            self.key(kVK_Space)
        }
        step("All clears it; ↑ goes to search, ↑ again to the new note") {
            self.check(self.nav.filter.isEmpty, "\(self.nav.filter)")
            self.key(kVK_UpArrow); self.key(kVK_UpArrow)
        }
        step("the new note has the keyboard again; Escape keeps a draft") {
            self.check(self.nav.focus == .compose, "\(self.nav.focus)")
            self.type("draft kept")
            self.key(kVK_Escape)
        }
        step("the draft is still there and the list has the keyboard") {
            self.check(self.nav.draftTitle == "draft kept", self.nav.draftTitle)
            if case .row = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.key(kVK_RightArrow); self.key(kVK_RightArrow)
        }
        step("→ → opens the note and starts typing at the end of the title") {
            if case .open(_, .title, typing: true) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            let tv = self.editing
            self.check(tv?.selectedRange().location == (tv?.string as NSString?)?.length, "cursor at \(tv?.selectedRange().location ?? -1)")
            self.key(kVK_Tab)
        }
        step("Tab from the title goes on typing in the body") {
            if case .open(_, .body, typing: true) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.check(self.editing != nil, "the body does not have the keyboard")
            self.key(kVK_Tab)
        }
        step("Tab from the body types in the tags") {
            if case .open(_, .tags, typing: true) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.check(self.editing?.isFieldEditor == true, "the tags box does not have the keyboard")
            self.type("ops")
            self.key(kVK_Tab)
        }
        step("Tab from the tags reaches the expiry, saved, no longer typing") {
            if case .open(_, .expiry, typing: false) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.check(self.editing == nil, "a field still takes typing")
            self.key(kVK_Return)
        }
        step("Return on the expiry opens its picker") {
            self.check(self.nav.picker == .expiry, "\(String(describing: self.nav.picker))")
            // the picker is its own window and takes the keys; Escape there closes it, as this does
            self.nav.picker = nil
        }
        step("the picker closed, the keyboard is back on the expiry") {
            if case .open(_, .expiry, typing: false) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.check(self.editing == nil, "a field took the keyboard: \(String(describing: self.responder.map { Swift.type(of: $0) }))")
            self.key(kVK_Tab); self.key(kVK_Tab); self.key(kVK_Tab)
        }
        step("three Tabs pass the reminder and the history and reach the colour") {
            if case .open(_, .color, typing: false) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.key(kVK_ANSI_3, chars: "3")
        }
        step("a digit on the colour sets it; the tags were saved") {
            let n = self.store.live.first { $0.title == "Alpha more" }
            self.check(n?.color == "yellow", n?.color ?? "none")
            self.check(n?.tags == ["ops"], "\(n?.tags ?? [])")
            self.key(kVK_Escape)
        }
        step("Escape closes the note; the list is back with the ring on it") {
            self.check(!KeyRouter.keepsTab(space: self.space, tab: "notes"), "the list keeps Tab from the panel")
            if case .row = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.key(kVK_ANSI_Slash, chars: "/")
        }
        step("/ goes to search; the colour set before Escape is still there") {
            self.check(self.store.live.first { $0.title == "Alpha more" }?.color == "yellow",
                       self.store.live.first { $0.title == "Alpha more" }?.color ?? "none")
            self.check(self.nav.focus == .search, "\(self.nav.focus)")
            self.check(self.editing?.isFieldEditor == true, "the search box does not have the keyboard")
            self.type("two")
        }
        step("only the matching note is listed") {
            self.check(self.nav.visible(self.store.live).map(\.title) == ["Second"],
                       "\(self.nav.visible(self.store.live).map(\.title)) query \"\(self.nav.query)\" field \"\(self.responder?.string ?? "-")\" \(self.nav.focus)")
            self.key(kVK_Escape)
        }
        step("Escape empties the search and stays in it") {
            self.check(self.nav.query.isEmpty && self.nav.focus == .search, "query \(self.nav.query), \(self.nav.focus)")
            self.key(kVK_Escape)
        }
        step("Escape again goes to the first note") {
            if case .row = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.showSecondWindow()
        }

        // The capture chord's path (⌥⇧L) as it runs in the panel: the cursor is placed, then the note edited last is
        // opened for typing in its body, on a list that had no note open. The keyboard must land in it every time.
        for round in 1...5 {
            step("capture \(round): the list shows with no note open") { self.nav.focus = .none }
            step("capture \(round): the note edited last opens for typing, the cursor at its end") {
                guard let n = self.store.live.first(where: { $0.title == "Alpha more" }) else {
                    self.check(false, "no note titled \"Alpha more\""); return
                }
                self.nav.caret = PolicyStatusController.endCaret(of: n.body)
                self.nav.focus = .open(n.id, .body, typing: true)
            }
            step("capture \(round): the keyboard is in its body") {
                self.check(self.editing != nil, "responder \(String(describing: self.responder)); focus \(self.nav.focus)")
                self.nav.caret = nil
            }
        }

        // The notes folder cannot be written while someone types: the note says so, and the words land once it can.
        step("typing while the notes folder is locked") {
            NotesStore.retryEvery = 0.3
            self.lockFolder(true)
            self.type("kept words")
        }
        step("a save is tried") {}
        step("and again, still locked") {}
        step("the save is held; the words stay in the field") {
            self.check(self.store.unsaved.count == 1, "\(self.store.unsaved.count) unsaved")
            self.check(self.editing?.string.hasSuffix("kept words") == true, self.editing?.string ?? "no field")
            self.lockFolder(false)
        }
        step("the folder is open again") {}
        step("the file has the words") {
            self.check(self.store.unsaved.isEmpty, "still unsaved")
            let n = self.store.live.first { $0.title == "Alpha more" }
            let file = n.flatMap { try? String(contentsOfFile: $0.path, encoding: .utf8) } ?? ""
            self.check(file.contains("kept words"), file)
            self.editing?.selectAll(nil)
            self.editing?.insertText("", replacementRange: self.editing?.selectedRange() ?? NSRange(location: 0, length: 0))
        }
        step("the body is empty; F2 goes to the title") {
            self.key(kVK_F2)
        }
        step("the title takes typing; Tab from it goes to the body") {
            if case .open(_, .title, typing: true) = self.nav.focus { self.check(true) } else { self.check(false, "\(self.nav.focus)") }
            self.key(kVK_Tab)
        }
        step("an open note keeps Tab from the panel; in a list item it indents") {
            self.check(KeyRouter.keepsTab(space: self.space, tab: "notes"), "the panel would take Tab")
            self.type("- one")
            self.key(kVK_Tab)
            self.check(self.editing?.string == "  - one", self.editing?.string ?? "no field")
            self.key(kVK_Tab, [.shift])
            self.check(self.editing?.string == "- one", self.editing?.string ?? "no field")
            self.editing?.selectAll(nil)
            self.editing?.insertText("", replacementRange: self.editing?.selectedRange() ?? NSRange(location: 0, length: 0))
        }
        step("and saved") {}

        // The same note open in two windows, as the panel and a pinned Notes tab are.
        step("the same note is open for typing in both windows") {
            guard let n = self.store.live.first(where: { $0.title == "Alpha more" }) else {
                self.check(false, "no note titled \"Alpha more\"; the notes are " + self.store.live.map(\.title).joined(separator: " | "))
                return
            }
            self.nav.focus = .open(n.id, .body, typing: true)
            self.nav2.focus = .open(n.id, .body, typing: true)
        }
        step("typing in the first window") {
            self.check(self.editing != nil, "the first window's body does not have the keyboard")
            self.check(self.editing2 != nil, "the second window's body does not have the keyboard")
            self.type("from one")
        }
        step("the save lands a moment later") {}
        step("and a moment more") {}
        step("the second window shows what the first typed; the file holds it") {
            self.check(self.editing2?.string == "from one", self.editing2?.string ?? "no field")
            let n = self.store.live.first { $0.title == "Alpha more" }
            self.check(n?.body == "from one", n?.body ?? "nil")
            self.type2(" and two")
        }
        step("the second window's typing saves") {}
        step("and a moment more") {}
        step("the first window shows both, and nothing was saved over") {
            self.check(self.editing?.string == "from one and two", self.editing?.string ?? "no field")
            let n = self.store.live.first { $0.title == "Alpha more" }
            self.check(n?.body == "from one and two", n?.body ?? "nil")
            // the second window is the key one now; the text view gets the key as the key window would hand it over
            self.editing?.setSelectedRange(NSRange(location: 5, length: 3))
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: self.window.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b",
                                        isARepeat: false, keyCode: UInt16(kVK_ANSI_B)) {
                self.editing?.keyDown(with: e)
            }
        }
        step("⌘B wraps the selected word in bold and keeps it selected") {
            self.check(self.editing?.string == "from **one** and two", self.editing?.string ?? "no field")
            self.check(self.editing?.selectedRange() == NSRange(location: 7, length: 3), "\(String(describing: self.editing?.selectedRange()))")
            self.editing?.setSelectedRange(NSRange(location: (self.editing?.string as NSString?)?.length ?? 0, length: 0))
            self.type((1...14).map { "\nline \($0) of a body long enough to need the whole height of the sheet" }.joined())
        }
        step("a long body grows the sheet with it; nothing draws over the last lines") {
            guard let tv = self.editing, let lm = tv.layoutManager, let tc = tv.textContainer, let sv = tv.enclosingScrollView else { self.check(false, "no body"); return }
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc).height
            self.check(sv.frame.height >= min(460 * UIScale.text, used) - 1, "scroll view \(Int(sv.frame.height)) for \(Int(used)) of text")
            self.nav2.focus = .none
            self.window2.orderOut(nil)
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            self.key(kVK_ANSI_F, .command, chars: "f")
        }
        step("⌘F in the text opens the find line and gives it the keyboard") {
            self.check(self.nav.find != nil && self.editing?.isFieldEditor == true, "\(String(describing: self.responder))")
            self.type("LINE")
        }
        step("typing finds every match, and Return steps to the next") {
            self.check(self.nav.find?.matches.count == 14 && self.nav.find?.at == 0, "\(self.nav.find?.matches.count ?? -1) at \(self.nav.find?.at ?? -1)")
            self.key(kVK_Return)
        }
        step("Escape closes the find line and the text has the keyboard, on the second match") {
            self.check(self.nav.find?.at == 1, "\(self.nav.find?.at ?? -1)")
            self.key(kVK_Escape)
        }
        step("the note is still open for typing") {
            let picked = self.editing.map { ($0.string as NSString).substring(with: $0.selectedRange()) }
            self.check(self.nav.find == nil && picked == "line", picked ?? "no field")
            self.beforeRestore = self.editing?.string ?? ""
            guard var n = self.store.live.first(where: { $0.title == "Alpha more" }) else { self.check(false, "no note"); return }
            n.body = "a version from before"
            self.store.update(n)
        }
        step("text brought in from outside shows in the editor, and one ⌘Z takes it back") {
            self.check(self.editing?.string == "a version from before", self.editing?.string ?? "no field")
            self.check(self.editing?.font?.pointSize == 12 * UIScale.text, "\(self.editing?.font?.pointSize ?? 0) pt")
            self.editing?.undoManager?.undo()
        }
        step("the words from before are back, whole") {
            self.check(self.editing?.string == self.beforeRestore, self.editing?.string ?? "no field")
            self.nav.focus = .none
            self.showTimers()
        }

        // Timers, on a timer list of the drive's own
        step("the new timer's label has the keyboard") {
            self.tab = "timers"
            self.check(self.editing != nil, "no editable field")
            self.key(kVK_Escape)
        }
        step("Escape hands the keyboard to the first timer") {
            self.check(self.rows.focus == .row(self.timerIDs[0]), "\(self.rows.focus)")
            self.check(self.responder == nil, "a field still has the keyboard")
            self.firedAt = TimerStore.shared.timers.first?.fireAt
            self.key(kVK_ANSI_Equal, chars: "+")
        }
        step("+ adds a minute to it") {
            let now = TimerStore.shared.timers.first { $0.id == self.timerIDs[0] }?.fireAt
            self.check(now.map { Int($0.timeIntervalSince(self.firedAt ?? $0)) } == 60, "\(String(describing: now)) vs \(String(describing: self.firedAt))")
            self.key(kVK_DownArrow)
            self.key(kVK_Return)
        }
        step("Return on the second timer renames it") {
            self.check(self.rows.renaming == self.timerIDs[1], "\(String(describing: self.rows.renaming))")
            self.check(self.editing != nil, "no editable field")
            self.editing?.selectAll(nil)
            self.type("Pasta")
            self.key(kVK_Return)
        }
        step("Return saves the name and the keyboard stays on the timer") {
            let t = TimerStore.shared.timers.first { $0.id == self.timerIDs[1] }
            self.check(t?.label == "Pasta", t?.label ?? "nil")
            self.check(self.rows.renaming == nil && self.rows.focus == .row(self.timerIDs[1]), "\(self.rows.focus), renaming \(String(describing: self.rows.renaming))")
            self.key(kVK_Delete)
        }
        step("⌫ clears it and the keyboard moves to the one before") {
            self.check(!TimerStore.shared.timers.contains { $0.id == self.timerIDs[1] }, "still listed")
            self.check(self.rows.focus == .row(self.timerIDs[0]), "\(self.rows.focus)")
            self.key(kVK_UpArrow)
        }
        step("↑ from the first timer goes back to the label") {
            self.check(self.rows.focus == .field, "\(self.rows.focus)")
            self.check(self.editing != nil, "the label does not have the keyboard")
            self.showDeskNotes()
        }
        step("a pinned Notes tab carries its new-note box and search") {
            let fields = self.textFields(in: self.window.contentView)
            self.check(fields >= 2, "\(fields) text fields drawn")
            self.showSharedRows()
        }
        // any other tab: the shared rows, made up for the drive so no real setting changes
        step("↓ on a tab of shared rows reaches the first row") {
            self.tab = "machine"
            self.key(kVK_DownArrow)
        }
        step("the first row has the keyboard; Return does what its click does") {
            self.check(KeyRows.forSpace(self.space).focused?.contains("Run me") == true, "\(String(describing: KeyRows.forSpace(self.space).focused))")
            self.key(kVK_Return)
        }
        step("its action ran; ↓ then → opens the row with children") {
            self.check(self.log == ["run"], "\(self.log)")
            self.key(kVK_DownArrow); self.key(kVK_RightArrow)
        }
        step("the children show and take the keyboard in turn") {
            let child = KeyRows.forSpace(self.space).ordered.contains { $0.contains("A child") }
            self.check(child, "\(KeyRows.forSpace(self.space).ordered)")
            self.key(kVK_DownArrow); self.key(kVK_DownArrow); self.key(kVK_RightArrow)
        }
        step("→ on a choice row picks the next choice") {
            self.check(self.chosen == 1, "chosen \(self.chosen)")
            self.showStack()
        }
        step("two pinned panels combine into one window of stacked cards") {
            self.check(self.stack?.items.first?.children?.count == 2, "\(String(describing: self.stack?.items))")
            self.snapStack("stack-open")
            self.stack?.foldCard("page-limits", in: self.stack?.items.first?.key ?? "")
        }
        step("folding the second card leaves its title row") {
            self.check(Front.seen.isEmpty, "on screen: \(Front.seen.map { $0.identifier?.rawValue ?? $0.className })")
            self.snapStack("stack-folded")
            self.check(self.stack?.items.first?.children?.last?.isCollapsed == true)
            self.stack?.closeAll()
            AppDefaults.store.removeObject(forKey: DeskPanels.saveKey)
        }
    }

    private func lockFolder(_ on: Bool) {
        try? FileManager.default.setAttributes([.posixPermissions: on ? 0o555 : 0o755], ofItemAtPath: NotesStore.dir)
    }

    private var tab = "notes"
    private var stack: DeskPanels?

    /// Two real cards (the Notes tab and a short page) pinned and combined, on a panel list of the drive's own.
    private func showStack() {
        DeskPanels.saveKey = "switchboard.deskPanels.drive"
        AppDefaults.store.removeObject(forKey: DeskPanels.saveKey)
        let d = DeskPanels(probe: true)
        d.content = { i in
            i.id == "notes" ? AnyView(DeskTab(concern: SwitchboardConcern(id: "notes", title: "Notes", subtitle: "", icon: "note.text", footer: "",
                                                                          footerIcon: "doc.text", content: AnyView(NotesTabView(notes: NotesStore.shared)),
                                                                          pinned: AnyView(NotesTop())), space: i.space))
                            : AnyView(Text("Claude 5h 13% · 7d 84%").font(PT.label).padding(12).frame(maxWidth: .infinity, alignment: .leading))
        }
        d.title = { $0.id == "notes" ? "Notes" : "Limits" }
        d.pin(.tab, "notes"); d.pin(.page, "limits")
        d.combine("page-limits", into: "tab-notes")
        stack = d
    }

    private func snapStack(_ name: String) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("stack-") == true && $0.isVisible }),
              let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { check(false, "no stack window"); return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    }
    private var log: [String] = []
    private var chosen = 0

    /// Three shared rows as a tab draws them: one with an action, one with children, one with choices.
    private func showSharedRows() {
        window.makeFirstResponder(nil)
        var run = SystemRow(label: "Run me", state: .ok, note: "", tip: "", action: { [weak self] in self?.log.append("run") })
        run.buttonLabel = "Run"
        var parent = SystemRow(label: "Has children", state: .ok, note: "", tip: "")
        parent.children = [SystemRow(label: "A child", state: .ok, note: "child", tip: "")]
        var pick = SystemRow(label: "Pick one", state: .ok, note: "", tip: "")
        pick.choices = ["One", "Two", "Three"]; pick.selected = 0
        pick.onChoose = { [weak self] i in self?.chosen = i }
        let store = PolicyStore()
        (window.contentView as? NSHostingView<AnyView>)?.rootView = AnyView(ScaledRoot {
            VStack(spacing: 0) {
                SystemRowView(row: run, store: store)
                SystemRowView(row: parent, store: store)
                SystemRowView(row: pick, store: store)
            }
            .frame(width: PT.width)
            .coordinateSpace(name: "drive")
            .environment(\.panelSpace, "drive")
            .background(Color(nsColor: .windowBackgroundColor))
        })
    }
    private var firedAt: Date?
    private var timerIDs: [String] = []
    private var rows: RowNav { RowNav.forSpace(space, "timers") }

    /// The desk panel's own view around a Notes tab, as a pinned Notes window draws it.
    private func showDeskNotes() {
        window.makeFirstResponder(nil)
        let c = SwitchboardConcern(id: "notes", title: "Notes", subtitle: "", icon: "note.text", footer: "", footerIcon: "doc.text",
                                   content: AnyView(NotesTabView(notes: NotesStore.shared)), pinned: AnyView(NotesTop()))
        (window.contentView as? NSHostingView<AnyView>)?.rootView = AnyView(ScaledRoot {
            DeskTab(concern: c, space: "desk-tab-notes").background(Color(nsColor: .windowBackgroundColor))
        })
    }

    /// Text inputs drawn in a view tree: the new-note box and the search box each count once or more.
    private func textFields(in v: NSView?) -> Int {
        guard let v else { return 0 }
        return (v is NSTextView || v is NSTextField ? 1 : 0) + v.subviews.reduce(0) { $0 + textFields(in: $1) }
    }

    private func showTimers() {
        let ts = TimerStore.shared
        ts.chimeAloud = false
        timerIDs = ts.timers.map(\.id)
        window.makeFirstResponder(nil)
        (window.contentView as? NSHostingView<AnyView>)?.rootView = AnyView(ScaledRoot {
            ScrollView { TimersTabView(timers: TimerStore.shared) }.frame(height: 520)
                .frame(width: PT.width).environment(\.panelSpace, "drive")
                .background(Color(nsColor: .windowBackgroundColor))
        })
    }

    // ── machinery ──

    private func step(_ name: String, _ body: @escaping () -> Void) { steps.append((name, body)) }

    private var current = ""
    private func next(_ i: Int) {
        guard i < steps.count else { finish(); return }
        current = steps[i].0
        if trace != nil { FileHandle.standardError.write("step: \(current)\n".data(using: .utf8)!) }
        steps[i].1()
        // the views settle, then the picture and the next step
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.snap()
            self.next(i + 1)
        }
    }

    private func check(_ ok: Bool, _ got: String = "") {
        let line = "\(ok ? "ok  " : "FAIL") \(current)\(ok || got.isEmpty ? "" : " (got: \(got))")"
        lines.append(line)
        // printed as it happens, so a crash later in the run still leaves every line before it
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private func finish() {
        AppDefaults.store.removeObject(forKey: TimerStore.key)
        exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
    }

    private var responder: NSTextView? { window.firstResponder as? NSTextView }
    private var editing: NSTextView? { responder.flatMap { $0.isEditable ? $0 : nil } }
    private var editing2: NSTextView? { (window2?.firstResponder as? NSTextView).flatMap { $0.isEditable ? $0 : nil } }

    private var window2: NSWindow!
    private var beforeRestore = ""
    private var nav2: NotesNav { NotesNav.forSpace("drive2") }

    /// A second window on the same notes, as a pinned Notes tab is beside the panel.
    private func showSecondWindow() {
        let root = ScaledRoot {
            ScrollView { NotesTabView(notes: NotesStore.shared) }.frame(height: 520)
                .frame(width: PT.width).environment(\.panelSpace, "drive2")
                .background(Color(nsColor: .windowBackgroundColor))
        }
        let host = NSHostingView(rootView: AnyView(root))
        window2 = NSWindow(contentRect: NSRect(x: -4000, y: -3300, width: PT.width, height: 540),
                           styleMask: [.titled], backing: .buffered, defer: false)
        window2.contentView = host
        Front.show(window2)
    }

    private func type2(_ s: String) {
        for ch in s { editing2?.insertText(String(ch), replacementRange: editing2?.selectedRange() ?? NSRange(location: 0, length: 0)) }
    }

    /// A key as the panel would get it: the router first, then the window.
    private func key(_ code: Int, _ mods: NSEvent.ModifierFlags = [], chars: String? = nil) {
        let c = chars ?? Self.char(code)
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, characters: c,
                                       charactersIgnoringModifiers: c, isARepeat: false, keyCode: UInt16(code)) else { return }
        if !KeyRouter.handle(e, space: space, tab: tab) { window.sendEvent(e) }
    }

    private func type(_ s: String) {
        for ch in s { responder?.insertText(String(ch), replacementRange: responder?.selectedRange() ?? NSRange(location: 0, length: 0)) }
    }

    private static func char(_ code: Int) -> String {
        switch code {
        case kVK_Return: return "\r"
        case kVK_Escape: return "\u{1b}"
        case kVK_Space: return " "
        case kVK_ANSI_A: return "a"
        case kVK_Tab: return "\t"
        case kVK_UpArrow: return String(UnicodeScalar(UInt32(NSUpArrowFunctionKey))!)
        case kVK_DownArrow: return String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!)
        case kVK_LeftArrow: return String(UnicodeScalar(UInt32(NSLeftArrowFunctionKey))!)
        case kVK_RightArrow: return String(UnicodeScalar(UInt32(NSRightArrowFunctionKey))!)
        default: return ""
        }
    }

    private func snap() {
        guard let v = window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        shot += 1
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/step-\(String(format: "%02d", shot)).png"))
    }
}

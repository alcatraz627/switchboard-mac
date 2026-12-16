// NotesView.swift
// The Notes tab: a one-line compose bar pinned on top, then the notes in the
// owner's order (drag the grip), then expired ones folded away at the end.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The bar above the list: a title line that opens into a title and body
/// sheet, with buttons to save, save what is on the clipboard, or save and
/// copy the new note's path. Enter in the title opens the body; ⌘↩ saves and
/// carries on typing in the saved note; Escape leaves the draft where it is.
struct NoteCompose: View {
    @ObservedObject var notes: NotesStore
    @ObservedObject private var nav: NotesNav
    @ObservedObject private var palette = NotePalette.shared
    @State private var expanded = false
    @State private var flash: String?
    @State private var focus: NoteSheet.Field?
    /// Snapshots draw the composer opened up.
    static var startExpanded = false

    init(notes: NotesStore, space: String = ScrollTargets.space) {
        self.notes = notes
        nav = NotesNav.forSpace(space)
        if Self.startExpanded { _expanded = State(initialValue: true) }
    }

    private var title: String { nav.draftTitle }
    private var text: String { nav.draftBody }

    var body: some View {
        content
            .onChange(of: focus) { f in
                if let f {
                    nav.composeField = f == .body ? .body : .title
                    // macOS hands a window's keyboard back to its first field when a picker closes;
                    // only a click, or the keyboard path itself, moves the keyboard here
                    if nav.focus != .compose {
                        if nav.focus == .none || clickedNow() { nav.focus = .compose } else { focus = nil }
                    }
                } else if nav.focus == .compose {
                    nav.focus = .none
                }
            }
            .onChange(of: nav.focus) { f in
                if f == .compose, focus == nil { focus = expanded && nav.composeField == .body ? .body : .title }
                else if f != .compose, focus != nil { focus = nil }
            }
    }

    private var content: some View {
        // while a note is open the tab is that note; the new-note box waits in the list
        Group { if case .open = nav.focus { EmptyView() } else if NoteRow.startOpen { EmptyView() } else { composeBox } }
    }

    private var composeBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                // the new note's colour, the same dot every note wears
                ColorDot(selection: $nav.draftColor, size: si(9), palette: palette.colors).padding(.top, 7)
                Group {
                    if expanded {
                        VStack(alignment: .leading, spacing: 0) {
                            NoteSheet(title: $nav.draftTitle, text: $nav.draftBody, focus: $focus, titlePrompt: "Title", bodyPrompt: "Note", bodyMax: 160)
                        }
                    } else {
                        ZStack(alignment: .leading) {
                            if title.isEmpty { Text("New note").font(PT.label).foregroundStyle(.tertiary).allowsHitTesting(false) }
                            EditorText(text: $nav.draftTitle, focused: Binding(get: { focus == .title }, set: { focus = $0 ? .title : nil }),
                                       font: .systemFont(ofSize: 12 * UIScale.text), singleLine: true, onReturn: { before, after in
                                           let r = InputRules.splitTitle(before: before, after: after, body: text)
                                           nav.draftTitle = r.title; nav.draftBody = r.body
                                           withAnimation(Motion.slow) { expanded = true }
                                           focus = .body
                                       })
                        }
                        .padding(.horizontal, 9).padding(.vertical, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focus != nil ? Color.accentColor.opacity(0.6) : .clear))
                // expanded, the buttons stack down the side so the sheet keeps its width
                let buttons = Group {
                    icon(expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         expanded ? "Back to one line" : "Open a title and body") {
                        withAnimation(Motion.slow) { expanded.toggle() }
                    }
                    icon("checkmark", "Save (⌘↩); ⇧⌘↩ saves and pins it") { save(copyPath: false) }
                        .keyboardShortcut(.return, modifiers: .command)
                    icon("pin", "Save and pin it to the hover card (⇧⌘↩)") { save(copyPath: false, pin: true) }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                    icon("doc.on.clipboard", "Save what is on the clipboard as a note") {
                        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { show("The clipboard has no text"); return }
                        let before = notes.notes.count
                        if notes.add(s) != nil { show(notes.notes.count == before ? "Already saved" : "Saved from the clipboard") }
                    }
                    icon("tray.and.arrow.down", "Save and copy the note's path") { save(copyPath: true) }
                }
                if expanded { VStack(spacing: 8) { buttons }.padding(.top, 6) } else { HStack(spacing: 6) { buttons }.padding(.top, 6) }
            }
            if let f = flash {
                Text(f).font(PT.caption).foregroundStyle(.secondary).padding(.leading, 4).transition(Motion.arrive)
            }
        }
        .padding(.horizontal, PT.gap).padding(.top, PT.gap - 2).padding(.bottom, 2)
        .onAppear {
            // the new note gets the keyboard, unless a note below is open or has the keyboard
            guard InputRules.focusNewInput(editing: EditingState.shared.note), nav.focus == .none || nav.focus == .compose else { return }
            DispatchQueue.main.async { if focus == nil { focus = .title } }
        }
    }

    private func save(copyPath: Bool, pin: Bool = false) {
        let before = notes.notes.count
        guard var n = notes.add(title: title, body: text, color: nav.draftColor) else {
            if !InputRules.canSave(title: title, body: text) { show("Type a title or a note first") }
            return
        }
        nav.draftTitle = ""; nav.draftBody = ""; nav.draftColor = nil
        if pin { n.pinned = true; notes.update(n) }
        if copyPath {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(n.path, forType: .string)
        }
        show(notes.notes.count == before ? "Already saved" : copyPath ? "Saved; path copied" : pin ? "Saved and pinned" : "Saved")
    }

    private func show(_ s: String) {
        withAnimation { flash = s }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { if flash == s { flash = nil } } }
    }

    private func icon(_ name: String, _ help: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: name).font(.sbIcon(11)) }
            .buttonStyle(.borderless).foregroundStyle(.secondary).help(help)
    }
}

/// The new-note box for whichever window it is drawn in: the panel, or a desk panel.
struct NotesTop: View {
    @Environment(\.panelSpace) private var space
    var body: some View { NoteCompose(notes: NotesStore.shared, space: space) }
}

struct NotesTabView: View {
    @ObservedObject var notes: NotesStore
    @Environment(\.panelSpace) private var space

    var body: some View { NotesList(notes: notes, nav: NotesNav.forSpace(space)) }
}

/// What just happened to a note (duplicated, shown on the Pi), until it clears itself.
private struct NoticeLine: View {
    @ObservedObject var notes: NotesStore
    var body: some View {
        if let n = notes.notice {
            Label(n.text, systemImage: n.ok ? "checkmark.circle" : "exclamationmark.triangle").font(PT.caption)
                .foregroundStyle(n.ok ? Color.secondary : Color.orange).padding(.horizontal, 4).transition(Motion.arrive)
        }
    }
}

/// Says when the notes are not reaching GitHub, in plain words with how old the copy is; nothing when all is well.
private struct SyncLine: View {
    @ObservedObject var sync = NotesSync.shared
    var body: some View {
        if let p = sync.problem {
            Label(p, systemImage: "exclamationmark.triangle").font(PT.caption).foregroundStyle(Color.orange)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
    }
}

/// The notes under the colour filter, each row knowing whether it has the keyboard.
private struct NotesList: View {
    @ObservedObject var notes: NotesStore
    @ObservedObject var nav: NotesNav
    @ObservedObject private var inbox = NotesInbox.shared
    @State private var showExpired = false

    /// The open note, when one is: the tab then shows only that note, at full size.
    private var openNote: Note? {
        var id: String?
        if case .open(let i, _, _) = nav.focus { id = i } else if NoteRow.startOpen { id = notes.live.first?.id }
        return id.flatMap { i in notes.notes.first { $0.id == i } }
    }

    var body: some View {
        if let n = openNote {
            KitBoardPage(gap: 6) { EmptyView() } rows: {
                NoticeLine(notes: notes)
                Card { NoteRow(note: n, notes: notes, nav: nav, grip: AnyView(EmptyView()), takeover: true).id("note-" + n.id) }
            }
            .transition(.identity)
        } else {
            list.transition(.identity)
                .onAppear {
                    // Back replaces the editor with a new list, even when the mouse chose it.
                    if case .row(let id) = nav.focus { FocusScroll.shared.show(NotesNav.revealKey(id)) }
                }
        }
    }

    private var list: some View {
        // an agent's note waits in its lane above until it is kept, and is not part of the owner's own list
        let lane = inbox.agentLaneIDs
        let mine = lane.isEmpty ? notes.live : notes.live.filter { !lane.contains($0.id) }
        let shown = nav.visible(mine)
        return KitBoardPage {
                if !mine.isEmpty {
                    LeadsTab {
                        NoteStrip(notes: nav.sort.apply(mine), shown: Set(shown.map(\.id))) { nav.focus = .open($0.id, nil, typing: false) }
                    }
                }
        } rows: {
            if let e = notes.error {
                ReadingStatus(state: .failed(e)).padding(.horizontal, 4)
            }
            SyncLine()
            NoticeLine(notes: notes)
            InboxSection(nav: nav)
            if !notes.loaded {
                ReadingStatus(state: .loading).padding(.horizontal, 4)
            } else if notes.live.isEmpty && notes.expired.isEmpty && notes.error == nil {
                Text("No notes yet. Type one above and press Enter.").font(PT.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            if !notes.live.isEmpty {
                NoteFilterBar(nav: nav, hidden: mine.count - shown.count, tags: notes.live.tagCounts)
            }
            if !shown.isEmpty {
                Card {
                    ReorderStack(items: shown, move: { if nav.sort == .manual { notes.move($0, to: $1) } },
                                 commit: { if nav.sort == .manual { notes.commitMove(visible: nav.visible(notes.live).map(\.id)) } }) { i, n, grip in
                        VStack(spacing: 0) {
                            if let head = PinGroupHead.title(at: i, in: shown) { PinGroupHead(text: head, pinned: n.pinned) }
                            else if i > 0 { Divider().padding(.leading, PT.rowH) }
                            NoteRow(note: n, notes: notes, nav: nav, grip: grip)
                                .revealFlash("note-" + n.id).id("note-" + n.id)
                        }
                    }
                }
            } else if !notes.live.isEmpty {
                Text(nav.query.isEmpty ? "No notes in the chosen colours." : "No notes match \u{201C}\(nav.query)\u{201D}.").font(PT.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            NotesFolderLink()
            if !notes.trashed.isEmpty { RecentlyDeleted(notes: notes) }
            if !notes.expired.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Button { withAnimation(Motion.slow) { showExpired.toggle() } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.right").font(.sbIcon(8, weight: .semibold))
                                .rotationEffect(.degrees(showExpired ? 90 : 0))
                            Text("Expired \(notes.expired.count)").font(PT.section)
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).padding(.leading, 4)
                    if showExpired {
                        Card {
                            ForEach(Array(notes.expired.enumerated()), id: \.element.id) { i, n in
                                if i > 0 { Divider().padding(.leading, PT.rowH) }
                                NoteRow(note: n, notes: notes, nav: nav, grip: AnyView(Color.clear.frame(width: si(14))))
                            }
                        }
                        .opacity(0.6)
                    }
                }
            }
        }
    }
}

/// The strip that marks where pinned notes end and the rest begin; drags never cross it.
struct PinGroupHead: View {
    let text: String
    let pinned: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: pinned ? "pin.fill" : "note.text").font(.sbIcon(9))
            Text(text).font(PT.caption).lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, PT.rowH).padding(.vertical, 4)
        .background(Color.primary.opacity(0.05))
    }

    /// The head the row at `i` opens a group with, or nil. Only shown while some pinned note is in view.
    static func title(at i: Int, in rows: [Note]) -> String? {
        guard rows.contains(where: \.pinned) else { return nil }
        if i == 0 { return rows[0].pinned ? "Pinned" : "Other notes" }
        return rows[i].pinned != rows[i - 1].pinned ? "Other notes" : nil
    }
}

/// One small row: "All" and the eight colours. Chosen colours narrow the list;
/// ← and → walk it from the keyboard, Space picks.
struct NoteFilterBar: View {
    @ObservedObject var nav: NotesNav
    @ObservedObject private var palette = NotePalette.shared
    let hidden: Int
    /// Every tag the live notes carry, for the tag row.
    var tags: [(tag: String, count: Int)] = []
    @Environment(\.arrival) private var arrival
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if arrival == nil {
            // search: "/" from anywhere on the list; Escape empties it, then leaves
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.sbIcon(10)).foregroundStyle(.secondary)
                TextField("Search notes  /", text: $nav.query).textFieldStyle(.plain).font(PT.caption)
                    .focused($searching)
                if !nav.query.isEmpty {
                    Button { nav.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.sbIcon(10)) }
                        .buttonStyle(.borderless).foregroundStyle(.tertiary).help("Clear the search")
                }
            }
            .inputBox(focused: searching)
            .onChange(of: searching) { on in
                if on, nav.focus != .search {
                    if nav.focus == .none || clickedNow() { nav.focus = .search } else { searching = false }
                }
                else if !on, nav.focus == .search { nav.focus = .none }
            }
            .onChange(of: nav.focus) { f in if (f == .search) != searching { searching = f == .search } }
            // the list can come back (a note closed) with the keyboard already sent to the search
            .onAppear { if nav.focus == .search, !searching { DispatchQueue.main.async { searching = true } } }
            }
            dots
            if !tags.isEmpty { tagRow }
        }
    }

    /// Tags as chips: choosing several keeps the notes that carry all of them.
    private var tagRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                Image(systemName: "tag").font(.sbIcon(9.5)).foregroundStyle(.tertiary)
                ForEach(tags, id: \.tag) { t in
                    let on = nav.tagFilter.contains(t.tag)
                    Button { if on { nav.tagFilter.remove(t.tag) } else { nav.tagFilter.insert(t.tag) } } label: {
                        Text("#\(t.tag) \(t.count)").font(.sb(10.5, weight: on ? .semibold : .regular)).lineLimit(1)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(on ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07)))
                            .foregroundStyle(on ? Color.primary : .secondary)
                    }
                    .buttonStyle(.plain).help(on ? "Stop filtering by #\(t.tag)" : "Only notes tagged #\(t.tag); choose more to narrow further")
                }
                if !nav.tagFilter.isEmpty {
                    Button { nav.tagFilter = [] } label: { Label("Clear", systemImage: "xmark.circle").font(.sb(10.5)).lineLimit(1) }
                        .buttonStyle(.plain).foregroundStyle(.tertiary).help("Show every tag again")
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(NoteSort.allCases) { o in
                Button { nav.sort = o } label: { Label(o.label, systemImage: nav.sort == o ? "checkmark" : o.icon) }
            }
        } label: {
            Label(nav.sort == .manual ? "Sort" : nav.sort.label, systemImage: "arrow.up.arrow.down").font(PT.caption).lineLimit(1).fixedSize()
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(nav.sort == .manual ? .secondary : Color.primary)
        .help(nav.sort == .manual ? "Sort the list; your own order is kept" : "Sorted \(nav.sort.label.lowercased()); choose My order to drag again")
    }

    private var dots: some View {
        HStack(spacing: 7) {
            Text("All").font(.sb(10.5, weight: nav.filter.isEmpty ? .semibold : .regular))
                .foregroundStyle(nav.filter.isEmpty ? Color.primary : .secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(nav.filter.isEmpty ? 0.1 : 0)))
                .keyRing(nav.focus == .filter(0), radius: 8)
                .contentShape(Rectangle())
                .onTapGesture { nav.toggleFilter(0) }
            ForEach(Array(palette.colors.enumerated()), id: \.element.0) { i, c in
                let on = nav.filter.contains(c.0)
                Circle().fill(c.1).frame(width: si(10), height: si(10))
                    .opacity(nav.filter.isEmpty || on ? 1 : 0.35)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(on ? 0.8 : 0), lineWidth: 1.5).padding(-3))
                    .padding(3)
                    .keyRing(nav.focus == .filter(i + 1), radius: 9)
                    .contentShape(Circle())
                    .onTapGesture { nav.toggleFilter(i + 1) }
                    .accessibilityLabel(palette.label(c.0))
                    .help(palette.label(c.0))
            }
            Spacer(minLength: 4)
            if hidden > 0 { Text("\(hidden) hidden").font(PT.caption).foregroundStyle(.tertiary).lineLimit(1).fixedSize() }
            sortMenu
        }
        .padding(.horizontal, 4)
    }
}

/// Deleted notes, folded away until asked for: each can be brought back or removed for good.
struct RecentlyDeleted: View {
    @ObservedObject var notes: NotesStore
    @State private var show = RecentlyDeleted.startOpen
    /// A snapshot run with --show-trash draws the section opened.
    static var startOpen = CommandLine.arguments.contains("--show-trash")

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { withAnimation(Motion.slow) { show.toggle() } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.sbIcon(8, weight: .semibold)).rotationEffect(.degrees(show ? 90 : 0))
                    Image(systemName: "trash").font(.sbIcon(9.5))
                    Text("Recently deleted \(notes.trashed.count)").font(PT.section)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).padding(.leading, 4).help("Deleted notes, until restored or removed for good")
            if show {
                Card {
                    ForEach(Array(notes.trashed.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Divider().padding(.leading, PT.rowH) }
                        row(t)
                    }
                }
            }
        }
    }

    private func row(_ t: NotesStore.Trashed) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.note.heading.isEmpty ? "Untitled" : t.note.heading).font(PT.label).lineLimit(1).truncationMode(.middle)
                Text("Deleted " + age(t.deleted)).font(PT.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { notes.restore(t) } label: { Label("Restore", systemImage: "arrow.uturn.backward").lineLimit(1).fixedSize() }
                .sbControlSize(.small).help("Put this note back in the list")
            Button { notes.purge(t) } label: { Label("Remove", systemImage: "trash").lineLimit(1).fixedSize() }
                .sbControlSize(.small).help("Remove for good, to the macOS Trash")
        }
        .padding(.horizontal, PT.rowH).padding(.vertical, PT.rowV + 2)
    }
}

/// The folder the notes live in: click opens it in Finder, the icon copies it.
struct NotesFolderLink: View {
    @State private var copied = false

    var body: some View {
        let dir = NotesStore.dir
        HStack(spacing: 6) {
            Button { NSWorkspace.shared.open(URL(fileURLWithPath: dir)) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "folder").font(.sbIcon(10.5))
                    Text(abbreviateHome(dir)).font(PT.caption).lineLimit(1).truncationMode(.middle)
                }
            }
            .buttonStyle(.link).help("Open the notes folder in Finder")
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(dir, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.sbIcon(10.5))
                    .foregroundStyle(copied ? Color(nsColor: menuGreen) : .secondary)
            }
            .buttonStyle(.borderless).help("Copy the folder's path")
            Spacer()
        }
        .padding(.horizontal, 4)
    }
}

/// One note: title, first line of the body, tags and what is set on it, with
/// copy buttons; clicking opens an editor below.
struct NoteRow: View {
    let note: Note
    @ObservedObject var notes: NotesStore
    @ObservedObject var nav: NotesNav
    @ObservedObject private var palette = NotePalette.shared
    let grip: AnyView
    /// The note is the whole tab: a way back to the list, Write and Read, and room for the text.
    let takeover: Bool
    /// The note has a window of its own, with no list to go back to.
    var alone = false
    /// Snapshots draw the first note open without touching where the keyboard is.
    @State private var snapshotOpen = false
    @State private var draft: Note?
    /// The note as the store last had it, so a change from outside can be told from typing here.
    @State private var base: Note?
    @State private var tagsText = ""
    @State private var expireWithReminder = false
    @State private var copied: String?
    @State private var savedAt: Date?
    /// The last save was refused because the note was empty.
    @State private var refused = false
    @State private var focus: NoteSheet.Field?
    @FocusState private var tagsFocused: Bool
    @ObservedObject private var ringer = ReminderRinger.shared
    @State private var showComments = false
    /// The note's saved versions, read when it opens and again when the list is asked for.
    @State private var versions: [NoteVersion] = []
    /// The note as another program wrote it while words typed here were still unsaved. Saving waits for a choice.
    @State private var theirs: Note?
    /// The copy of the words typed here that is kept while the other app's change waits for an answer.
    @State private var recoveryID: String?
    @State private var showCompare = CommandLine.arguments.contains("--compare")
    /// A snapshot run with --other-app draws the open note with that choice up.
    static var startClash = CommandLine.arguments.contains("--other-app")
    /// Snapshots open the first note's editor so its look can be checked.
    static var startOpen = false
    /// Snapshots draw the open note laid out for reading rather than being typed in.
    static var startReading = false

    @State private var hovering = false
    @State private var editingTitle = false
    @State private var titleDraft = ""
    @State private var hoveringTitle = false
    @FocusState private var titleFocused: Bool
    /// A snapshot run with --edit-title draws the open note with its title box up.
    static var startTitleEdit = CommandLine.arguments.contains("--edit-title")

    /// This note's place in the keyboard's path: open (and which block, reading or typing) or not.
    private var openState: (block: NoteBlock?, typing: Bool)? {
        guard takeover else { return nil }
        if case .open(let id, let b, let t) = nav.focus, id == note.id { return (b, t) }
        return snapshotOpen ? (.body, !Self.startReading) : nil
    }
    /// Reading: the body is laid out, nothing takes typing. Esc while typing gets here; Return or a click leaves it.
    private var reading: Bool { takeover && !splitting && !(openState?.typing ?? true) }
    /// The text and the page it makes, together.
    private var splitting: Bool { takeover && (nav.split || Self.startSplit) }
    /// Snapshots draw the open note split.
    static var startSplit = CommandLine.arguments.contains("--split")
    /// There is room for the page beside the text rather than under it.
    @State private var wide = false
    private var open: Bool { openState != nil }
    /// The part of this note the keyboard is on, when it is open.
    private var part: NoteBlock? { openState?.block }
    /// The ring that says the keyboard is on this part (reading, not typing in it).
    private func ringed(_ b: NoteBlock) -> Bool { part == b && !(openState?.typing ?? false) }

    /// The note's colour, saved at once wherever it is changed.
    private var colorBinding: Binding<String?> {
        Binding(get: { (draft ?? note).color }, set: { c in
            if draft != nil { draft?.color = c }
            var n = draft ?? note; n.color = c; notes.update(n)
        })
    }
    /// Whether this open note's expiry, reminder or colour picker shows; the keyboard opens them too.
    private func pickerBinding(_ b: NoteBlock) -> Binding<Bool> {
        Binding(get: { open && nav.picker == b }, set: { on in
            nav.picker = on ? b : (nav.picker == b ? nil : nav.picker)
            if on, open { nav.focus = .open(note.id, b, typing: false) }
        })
    }

    var body: some View {
        // Only the full page owns a draft and watches for edits.
        if takeover { editingRow } else { rows }
    }

    private var editingRow: some View {
        rows
            .onChange(of: open) { o in
                if o { begin() } else { leave() }
                // a note in a window of its own is always open, which must not keep the panel's new-note box from the keyboard
                if alone { return }
                if o { EditingState.shared.note = note.id } else if EditingState.shared.note == note.id { EditingState.shared.note = nil }
            }
            .onChange(of: nav.focus) { _ in
                // the find line belongs to a body being typed in
                if open, nav.find != nil, nav.focus != .open(note.id, .body, typing: true) { nav.find?.clear(); nav.find = nil }
                syncFields()
            }
            .onChange(of: draft?.body) { _ in if open { nav.find?.refresh() } }
            .onChange(of: focus) { f in
                // a click into a field of this note: the keyboard is here, typing
                guard let f, let s = openState else { return }
                let b: NoteBlock = f == .title ? .title : .body
                if s.block != b { nav.focus = .open(note.id, b, typing: s.typing) }
            }
            .onChange(of: tagsFocused) { on in
                // as with the new-note box: a click, or the keyboard path, puts typing here; macOS handing focus back does not
                guard on, open, part != .tags else { return }
                if clickedNow() { nav.focus = .open(note.id, .tags, typing: true) } else { tagsFocused = false }
            }
            .onChange(of: nav.saveTick) { _ in if open { save(asked: true) } }
            // a colour or pin set by a key while the note is open goes into the open copy,
            // or its next save would put the old value back
            .onChange(of: note.color) { c in if draft != nil { draft?.color = c } }
            .onChange(of: note.pinned) { p in if draft != nil { draft?.pinned = p } }
            // the same note open in another window, or pulled from the Pi: its text lands here
            // unless something typed here is not saved yet, so two windows never save over each other
            .onChange(of: note) { n in adopt(n) }
            // the row leaves the tree when the list comes back; what was typed in the last moment is kept
            .onDisappear {
                if open { leave() }
                // The whole editor can go away before its focus observer runs.
                if !alone, !open, EditingState.shared.note == note.id { EditingState.shared.note = nil }
            }
            .onAppear {
                // the note ⌘↩ just saved is drawn already open, so nothing above fires for it
                guard open, draft == nil else { return }
                begin()
                if !alone { EditingState.shared.note = note.id }
                syncFields()
            }
    }

    /// Hands the keyboard to the text part the keyboard path is on: the title or
    /// body (also while reading, read-only, so ⌘A and ⌘C work), or the tags while typing.
    private func syncFields() {
        let want: NoteSheet.Field? = part == .title ? .title : part == .body ? .body : nil
        if focus != want { focus = want }
        let tags = part == .tags && (openState?.typing ?? false)
        if tagsFocused != tags { tagsFocused = tags }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                if takeover { if !alone { backToList }; readWriteSwitch } else { grip }
                // the note's one colour: shown here, and changed here
                ColorDot(selection: colorBinding, size: si(9), isOpen: open ? pickerBinding(.color) : nil, palette: palette.colors)
                    .keyRing(ringed(.color), radius: 8)
                if !takeover { heading } else { titleHeader }
                Spacer(minLength: 4)
                // two actions, out of the way until the row is pointed at, open or has the keyboard
                let shown = hovering || open || nav.focus == .row(note.id)
                copyMenu
                    .keyRing(ringed(.copy), radius: 5)
                    .opacity(shown ? 1 : 0)
                // a pinned note shows on the menu-bar quick page
                Button { setPinned(!note.pinned) } label: {
                    Image(systemName: note.pinned ? "pin.fill" : "pin").font(.sbIcon(11))
                        .foregroundStyle(note.pinned ? Color.accentColor : .secondary).frame(width: si(16))
                }
                .buttonStyle(.borderless).help(note.pinned ? "Unpin: leave the menu-bar quick page (P)" : "Pin to the menu-bar quick page (P)")
                .keyRing(ringed(.pin), radius: 5)
                .opacity(note.pinned || shown ? 1 : 0)
            }
            .padding(.leading, 4).padding(.trailing, PT.rowH).padding(.vertical, PT.rowV)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering && !open ? 0.05 : 0)))
            .keyRing(nav.focus == .row(note.id))
            .contentShape(Rectangle())
            .onTapGesture { if !takeover { toggleOpen() } }
            .onHover { hovering = $0 }
            // every action the note has, each with its icon, grouped (owner: "ALL actions + icons ... groups by list divider")
            .contextMenu {
                // macOS draws menu items as words only unless the labels ask for their icons
                Group {
                Button { if !open { toggleOpen() } } label: { Label("Open", systemImage: "square.and.pencil") }
                Button { duplicate() } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                Button { setPinned(!note.pinned) } label: {
                    Label(note.pinned ? "Unpin" : "Pin to the quick page", systemImage: note.pinned ? "pin.slash" : "pin")
                }
                Menu {
                    ForEach(palette.colors, id: \.0) { name, _ in
                        Button { colorBinding.wrappedValue = name } label: {
                            Label(palette.label(name), systemImage: note.color == name ? "checkmark.circle.fill" : "circle.fill")
                        }
                    }
                    Divider()
                    Button { colorBinding.wrappedValue = nil } label: { Label("No colour", systemImage: "circle.slash") }
                } label: { Label("Colour", systemImage: "paintpalette") }
                Divider()
                Button { openTo(.reminder) } label: { Label(note.remindAt == nil ? "Remind me…" : "Change the reminder…", systemImage: "bell") }
                Button { openTo(.expiry) } label: { Label(note.expires == nil ? "Expire it…" : "Change the expiry…", systemImage: "hourglass") }
                Button { openTo(.history) } label: { Label("Versions…", systemImage: "clock.arrow.circlepath") }
                Divider()
                Button { send() } label: { Label("Send…", systemImage: "square.and.arrow.up") }
                Button { showOnPi() } label: { Label("Show on Pi", systemImage: "tv") }
                if !alone { Button { DeskPanels.shared.pin(.note, note.id) } label: { Label("Keep on the desktop", systemImage: "macwindow.on.rectangle") } }
                Divider()
                if !note.title.isEmpty { Button { copy(note.title) } label: { Label("Copy title", systemImage: "textformat") } }
                if !note.body.isEmpty { Button { copy(note.body) } label: { Label("Copy text", systemImage: "text.alignleft") } }
                Button { copy(note.content) } label: { Label("Copy title and text", systemImage: "doc.on.doc") }
                Button { copy(note.path) } label: { Label("Copy file path", systemImage: "link") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: note.path)]) } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                Divider()
                Button(role: .destructive) { confirmDelete() } label: { Label("Delete…", systemImage: "trash") }
                }
                .labelStyle(.titleAndIcon)
            }
            if takeover, editingTitle { titleBox }
            if open, draft != nil { editor.transition(Motion.arrive) }
        }
    }

    /// ← or Esc: the list, with the ring on this note.
    private var backToList: some View {
        Button { leave(); nav.focus = .row(note.id) } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.sbIcon(10, weight: .semibold))
                Text("All notes").font(PT.caption).lineLimit(1).fixedSize()
                KeyPill(text: "Esc").fixedSize()
            }
            .foregroundStyle(.secondary).fixedSize()
        }
        .buttonStyle(.plain).help("Back to the list (Esc or ←)")
    }

    /// Write is the text as typed; Read lays it out. Return starts writing, Esc goes back to reading.
    private var readWriteSwitch: some View {
        let typing = openState?.typing ?? false
        // words when there is room, icons alone (words in the tooltip) when there is not; a word never breaks
        return ViewThatFits(in: .horizontal) {
            switchButtons(typing: typing, words: true)
            switchButtons(typing: typing, words: false)
        }
        .help("Write it, read it, or both")
    }
    private func switchButtons(typing: Bool, words: Bool) -> some View {
        HStack(spacing: 0) {
            modeButton("pencil", "Write", on: typing && !splitting, words: words) { nav.split = false; nav.focus = .open(note.id, .body, typing: true) }
            modeButton("rectangle.split.1x2", "Split", on: splitting, words: words) { nav.split = true; nav.focus = .open(note.id, .body, typing: true) }
            modeButton("book", "Read", on: !typing && !splitting, words: words) { save(); nav.split = false; nav.focus = .open(note.id, .body, typing: false) }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
    }
    private func modeButton(_ icon: String, _ text: String, on: Bool, words: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.sbIcon(10))
                if words { Text(text).font(.sb(11, weight: on ? .semibold : .regular)).lineLimit(1).fixedSize() }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(on ? 0.12 : 0)))
        }
        .buttonStyle(.plain).foregroundStyle(on ? Color.primary : .secondary).help(text)
    }

    /// The open note's title on one line, cut in the middle; a click opens a box holding all of it.
    private var titleHeader: some View {
        let t = (draft ?? note).title
        return Button { startTitleEdit() } label: {
            HStack(spacing: 4) {
                Text(t.isEmpty ? "Untitled" : t).font(PT.label).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(t.isEmpty ? Color.secondary : Color.primary)
                Image(systemName: "pencil").font(.sbIcon(9)).foregroundStyle(.tertiary).opacity(hoveringTitle ? 1 : 0).layoutPriority(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hoveringTitle = $0 }
        .opacity(editingTitle ? 0 : 1).allowsHitTesting(!editingTitle)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(t.isEmpty ? "Give this note a title" : "\(t)\nClick to edit the whole title")
    }

    /// The whole title, every line of it, under the header. Return saves it, Esc leaves it as it was.
    private var titleBox: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "textformat").font(.sbIcon(10)).foregroundStyle(.tertiary).padding(.top, 6)
            TextField("Title", text: $titleDraft, axis: .vertical).textFieldStyle(.plain).font(PT.label).lineLimit(1...8)
                .focused($titleFocused).inputBox(focused: true)
                .onSubmit { commitTitle() }
                .onExitCommand { editingTitle = false }
                .onAppear { titleFocused = true }
                .onChange(of: titleFocused) { f in if !f, editingTitle { commitTitle() } }
        }
        .padding(.horizontal, 6).padding(.bottom, 6)
    }

    private func startTitleEdit() {
        titleDraft = (draft ?? note).title
        // the keyboard leaves the note's own parts, so Esc and Return reach the box and not the key rules
        nav.focus = .open(note.id, nil, typing: false)
        editingTitle = true
    }
    private func commitTitle() {
        guard editingTitle else { return }
        editingTitle = false
        let clean = titleDraft.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard clean != (draft ?? note).title else { return }
        draft?.title = clean
        save()
    }

    /// The closed row's text: the heading, the marks, a link, and a line of what is set.
    private var heading: some View {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        // one line, cut in the middle so the end of a long title still shows; the marks keep their room
                        Text(note.heading).font(PT.label).lineLimit(1).truncationMode(.middle)
                            .strikethrough(note.expired).help(note.heading)
                        if note.conflicted {
                            KeyPill(text: "both sides").help("Edited on two devices; both versions kept, marked")
                                .layoutPriority(1).fixedSize()
                        }
                        if let a = note.agent {
                            Image(systemName: "cpu").font(.sbIcon(9)).foregroundStyle(.secondary).help("Written by the \(a) agent")
                                .layoutPriority(1)
                        }
                    }
                    if let url = firstLink {
                        // a note that starts with a link shows it as one, opening on click
                        Button { NSWorkspace.shared.open(url) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: url.isFileURL ? "doc" : "link").font(.sbIcon(9.5))
                                // one line, cut in the middle so the host and the end of the path both show
                                Text(linkLabel(url)).font(PT.caption).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .buttonStyle(.link).help("Open \(url.absoluteString)")
                    }
                    if !note.tags.isEmpty || NoteComments.openCount(of: note.path) > 0 {
                        HStack(spacing: 6) { if !note.tags.isEmpty { TagChips(tags: note.tags) }; CommentsBadge(path: note.path) }
                    }
                    let summary = summary
                    if !summary.isEmpty {
                        // one line too: the first words and the reminder at the end stay, the middle gives way; the tooltip has all of it
                        Text(summary).font(PT.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(summary)
                    }
                }
    }

    /// The first body line, when it is a link (http or a file URL).
    private var firstLink: URL? {
        // a pin carries its link in the frontmatter; a plain note may start with one
        if let u = note.url.flatMap(URL.init(string:)) { return u }
        guard let first = note.body.components(separatedBy: "\n").first(where: { !$0.isEmpty })?
                .trimmingCharacters(in: .whitespaces),
              first.hasPrefix("http") || first.hasPrefix("file://"),
              let u = URL(string: first) else { return nil }
        return u
    }
    /// A link as a person reads it: the file name, or the site and path.
    private func linkLabel(_ u: URL) -> String {
        if u.isFileURL { return u.lastPathComponent }
        return (u.host ?? "") + u.path
    }
    private func setPinned(_ on: Bool) {
        var n = draft ?? note
        n.pinned = on
        if draft != nil { draft = n }
        notes.update(n)
    }
    private func duplicate() {
        if notes.duplicate(draft ?? note) != nil { notes.say("Duplicated \u{201C}\(note.heading)\u{201D}.") }
    }
    /// The macOS share menu with the note's words: AirDrop, Messages, Mail and the rest.
    private func send() {
        guard let view = NSApp.keyWindow?.contentView, let e = NSApp.currentEvent else { return }
        let picker = NSSharingServicePicker(items: [note.content])
        let p = view.convert(e.locationInWindow, from: nil)
        picker.show(relativeTo: NSRect(x: p.x, y: p.y, width: 1, height: 1), of: view, preferredEdge: .minY)
    }
    private func showOnPi() {
        let n = draft ?? note
        notes.say("Sending to the Pi")
        PiLink.show(n, remote: NotesSync.shared.remote) { ok, message in notes.say(message, ok: ok) }
    }
    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    init(note: Note, notes: NotesStore, nav: NotesNav, grip: AnyView, takeover: Bool = false, alone: Bool = false) {
        self.note = note
        self.alone = alone
        self.notes = notes
        self.nav = nav
        self.grip = grip
        self.takeover = takeover
        // Snapshots start the first note open; changing state mid-capture blanks the frame.
        if Self.startOpen, notes.live.first?.id == note.id {
            _snapshotOpen = State(initialValue: true)
            _draft = State(initialValue: note)
            if Self.startClash {
                // the other app rewrote the first line of the body and added one under it
                var other = note
                other.body = "Rewritten by the other app\n" + note.body.components(separatedBy: "\n").dropFirst().joined(separator: "\n") + "\nAn added line"
                _theirs = State(initialValue: other)
            }
            if Self.startTitleEdit { _editingTitle = State(initialValue: true); _titleDraft = State(initialValue: note.title) }
        }
    }

    /// First line of the body, the tags, and a word for any expiry or reminder.
    private static let shortDate: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM, h:mm a"; return f }()
    private static let longDate: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE d MMM, h:mm a"; return f }()

    private var summary: String {
        let f = Self.shortDate
        var parts: [String] = []
        // with no title the body's first line is already the heading; show the next one
        let bodyLines = note.body.components(separatedBy: "\n").filter { !$0.isEmpty }
        if firstLink == nil, let first = bodyLines.dropFirst(note.title.isEmpty ? 1 : 0).first { parts.append(first) }
        if let r = note.remindAt {
            parts.append((r <= Date() && note.remindOn != "phone" ? (ringer.ringing.contains(note.id) ? "ringing since " : "missed ") : "reminds ") + f.string(from: r) + (note.remindRepeat == .never ? "" : ", " + note.remindRepeat.rawValue) + (note.remindOn == "phone" ? ", on the phone" : ""))
        }
        if let e = note.expires { parts.append((note.expired ? "expired " : "expires ") + f.string(from: e)) }
        return parts.joined(separator: " · ")
    }

    /// The list gives way to the editor in one layout pass.
    private func toggleOpen() {
        snapshotOpen = false
        nav.focus = open ? .row(note.id) : .open(note.id, nil, typing: true)
    }

    /// A change from the store: taken here when nothing typed here is unsaved.
    private func adopt(_ n: Note) {
        guard draft != nil else { return }
        if draft == base || draft == n { draft = n }
        else if let d = draft, NoteMerge.wordsClash(base: base, draft: d, theirs: n) {
            // the words are the owner's to choose; what the other app changed besides them (reminder, tags, link, colour, expiry) is carried in now
            draft = NoteMerge.carryFields(draft: d, base: base, theirs: n)
            theirs = n
        }
        else if let b = base, b.remindAt != n.remindAt || b.remindRepeat != n.remindRepeat || b.remindOn != n.remindOn || b.remindPersist != n.remindPersist {
            // words typed here and not saved yet stay, but a reminder changed elsewhere (dismissed from its notification,
            // or on the phone) must not come back with this note's next save
            draft?.remindAt = n.remindAt; draft?.remindRepeat = n.remindRepeat; draft?.remindOn = n.remindOn
            draft?.remindPersist = n.remindPersist; draft?.reminderID = n.reminderID
        }
        base = n
    }

    private func begin() {
        draft = note
        base = note
        tagsText = ""
        expireWithReminder = note.remindAt != nil && note.expires == note.remindAt
        loadVersions()
        // the cursor position carried from the new note applies once
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { nav.caret = nil }
    }

    /// git answers in a moment, off the main thread so typing never waits on it.
    private func loadVersions() {
        let id = note.id
        DispatchQueue.global(qos: .utility).async {
            let v = NotesSync.shared.history(of: id)
            DispatchQueue.main.async { versions = v }
        }
    }

    /// "3 versions": every save of this note, and the way back to any of them.
    private var historyChip: some View {
        Button { loadVersions(); pickerBinding(.history).wrappedValue.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath").font(.sbIcon(10))
                Text(versions.count == 1 ? "1 version" : "\(versions.count) versions").font(.sb(11))
            }
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain).help("Every save; pick one to bring back")
        .keyRing(ringed(.history), radius: 6)
        .onChange(of: nav.picker) { p in if p == .history { loadVersions() } }
        .popover(isPresented: pickerBinding(.history), arrowEdge: .bottom) {
            HistoryPanel(note: note, versions: versions,
                         read: { NotesSync.shared.version(of: note.id, at: $0) },
                         restore: { v in draft?.title = v.title; draft?.body = v.body },
                         dismiss: { pickerBinding(.history).wrappedValue = false })
        }
    }

    /// The editor saves by itself shortly after each change, so there is no
    /// Save button to find; collapsing the row saves too.
    private var editor: some View {
        let d = Binding(get: { draft ?? note }, set: { draft = $0 })
        return VStack(alignment: .leading, spacing: 8) {
            // owner N1: "if there's a merge I am able to reconcile them"
            if NotesSync.conflicted(d.wrappedValue.body) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.merge").font(.sbIcon(10.5)).foregroundStyle(.orange)
                    Text("Two versions · keep").font(PT.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                    ForEach([("This Mac", "desktopcomputer", NotesSync.Keep.mine, "Keep this Mac's side of every clash"),
                             ("Other", "iphone", NotesSync.Keep.theirs, "Keep the other device's side of every clash"),
                             ("Both", "square.on.square", NotesSync.Keep.both, "Keep both sides, this Mac's first")], id: \.0) { title, icon, keep, help in
                        Button {
                            // the clash was the whole file, header included: the settled text is read again as a note
                            let settled = NotesSync.resolve(d.wrappedValue.body, keep: keep)
                            d.wrappedValue = NotesStore.parse(id: note.id, settled) ?? { var n = d.wrappedValue; n.body = settled; return n }()
                            save()
                        } label: {
                            Label(title, systemImage: icon).lineLimit(1).fixedSize()
                        }
                        .sbControlSize(.small).help(help)
                    }
                }
            }
            // another program wrote this note while words typed here were unsaved: neither side is dropped silently
            if let other = theirs {
                let say = HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.sbIcon(10.5)).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Another app changed this note").font(PT.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        Text("Your words are kept as a copy meanwhile").font(.sb(10)).foregroundStyle(.tertiary).lineLimit(1).fixedSize()
                    }
                }
                let choose = HStack(spacing: 6) {
                    Button { loadTheirs(other) } label: { Label("Load theirs", systemImage: "arrow.down.doc").lineLimit(1).fixedSize() }
                        .sbControlSize(.small).help("Use theirs; your words become a new note")
                    Button { keepMine(other) } label: { Label("Keep mine", systemImage: "pencil").lineLimit(1).fixedSize() }
                        .sbControlSize(.small).help("Keep yours; theirs goes to the note's history")
                    Button { withAnimation(Motion.slow) { showCompare.toggle() } } label: { Label("Compare", systemImage: "rectangle.split.2x1").lineLimit(1).fixedSize() }
                        .sbControlSize(.small).help("Lines that differ between theirs and yours")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { say; Spacer(minLength: 4); choose }
                    VStack(alignment: .leading, spacing: 5) { say; choose }
                }
                if showCompare { compareView(other, draft ?? note) }
            }
            // title and body are one sheet, like a note app, not two boxed fields
            VStack(alignment: .leading, spacing: 0) {
                if reading {
                    readView(d)
                } else {
                    if let find = nav.find { NoteFindBar(find: find) { closeFind() } } else { formatRow }
                    let sides = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    sides {
                    NoteSheet(title: d.title, text: d.body, focus: $focus, bodyMax: splitting && !wide ? 230 : takeover ? 460 : 220, editable: openState?.typing ?? true, caret: nav.caret,
                              onClickReadOnly: { f in nav.focus = .open(note.id, f == .title ? .title : .body, typing: true) },
                              onSave: { save(asked: true) }, onStep: { step($0) }, onDelete: { confirmDelete() }, onImage: { d, tv in pasteImages(d, in: tv) })
                        .frame(minHeight: splitting && !wide ? 110 : takeover ? 220 : 0, alignment: .top)
                    if splitting {
                        if !wide { Divider().padding(.horizontal, 8) }
                        page(d.wrappedValue.body).overlay(alignment: .leading) { if wide { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1) } }
                    }
                    }
                    .background(GeometryReader { g in
                        Color.clear.onAppear { wide = g.size.width > sw(620) }.onChange(of: g.size.width) { _, w in wide = w > sw(620) }
                    })
                }
                // tags as chips; the box after them takes the next one (comma or Return), ⌫ on an empty box drops the last
                FlowLayout(spacing: 4) {
                    Text("#").font(PT.caption).foregroundStyle(.tertiary)
                    ForEach(d.wrappedValue.tags, id: \.self) { t in tagChip(t, d) }
                    TextField(d.wrappedValue.tags.isEmpty ? "tags" : "+ tag", text: $tagsText)
                        .textFieldStyle(.plain).font(PT.caption).frame(minWidth: 44)
                        .focused($tagsFocused)
                        .onSubmit { commitTag(d) }
                        .onChange(of: tagsText) { t in if t.contains(",") { commitTag(d) } }
                        .onKeyPress(.delete) {
                            guard tagsText.isEmpty, !d.wrappedValue.tags.isEmpty else { return .ignored }
                            d.wrappedValue.tags.removeLast(); return .handled
                        }
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .keyRing(ringed(.tags), radius: 5)
                // a pin: the address this note is about, opened from the row
                HStack(spacing: 4) {
                    Image(systemName: "link").font(.sbIcon(10)).foregroundStyle(.tertiary)
                    TextField("link", text: Binding(get: { d.wrappedValue.url ?? "" },
                                                    set: { d.wrappedValue.url = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }))
                        .textFieldStyle(.plain).font(PT.caption)
                    if let u = d.wrappedValue.url, !u.isEmpty {
                        Button { if let url = URL(string: u) { NSWorkspace.shared.open(url) } } label: { Image(systemName: "arrow.up.right.square").font(.sbIcon(10)) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Open \(u)")
                        Button { copy(u); hint("Link copied") } label: { Image(systemName: "doc.on.doc").font(.sbIcon(10)) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Copy the link")
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .padding(.bottom, 4)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
            // everything else about the note on one line: expiry, reminder, save state, delete
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { whenChips(d); historyChip; Spacer(minLength: 6); saveState; trash }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { whenChips(d); Spacer(minLength: 0) }
                    HStack(spacing: 6) { historyChip; saveState; Spacer(); trash }
                }
            }
            if d.wrappedValue.remindAt != nil {
                reminderSettings(d)
            }
        }
        .padding(.horizontal, PT.rowH).padding(.bottom, 10).padding(.top, 2)
        // Every change lands 0.7 s after the typing stops.
        .task(id: draft) {
            guard let n = draft, n != note else { return }
            try? await Task.sleep(nanoseconds: 700_000_000)
            if !Task.isCancelled { save() }
        }
    }

    /// A set value is a filled pill; an unset one reads as an action ("+ Add reminder").
    private func chip(icon: String, _ text: String, set: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: set ? icon : "plus").font(.sbIcon(10, weight: .medium))
            Text(text).font(.sb(11))
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(set ? Color.accentColor.opacity(0.14) : Color.clear))
        .overlay(Capsule().strokeBorder(set ? Color.clear : Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .foregroundStyle(set ? Color.accentColor : .secondary)
    }
    private func clearButton(_ help: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: "xmark.circle.fill").font(.sbIcon(11)) }
            .buttonStyle(.borderless).foregroundStyle(.tertiary).help(help)
    }

    /// The body as it reads, under or beside the text while both show. It follows each change as it is typed.
    private func page(_ text: String) -> some View {
        ScrollView(.vertical) {
            Group {
                if text.isEmpty { Text("The page shows here").font(.sb(12)).foregroundStyle(.tertiary) }
                else { MarkdownBody(text: text, dir: NotesStore.dir) }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading).padding(.horizontal, 8).padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity, minHeight: 110, maxHeight: wide ? 460 : 230)
    }

    /// The note laid out: the title, then the body as headings, lists, code and pictures. A click starts writing there.
    private func readView(_ d: Binding<Note>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(d.wrappedValue.title.isEmpty ? "Untitled" : d.wrappedValue.title).font(.sb(13, weight: .semibold))
                .foregroundStyle(d.wrappedValue.title.isEmpty ? Color.secondary : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.top, 7).padding(.bottom, 5)
                .keyRing(ringed(.title), radius: 5)
                .contentShape(Rectangle())
                .onTapGesture { nav.focus = .open(note.id, .title, typing: true) }
            Divider().opacity(0.5).padding(.horizontal, 8)
            Group {
                if d.wrappedValue.body.isEmpty {
                    Text("Nothing written yet. Return or a click starts.").font(.sb(12)).foregroundStyle(.tertiary)
                } else {
                    MarkdownBody(text: d.wrappedValue.body, dir: NotesStore.dir)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .keyRing(ringed(.body), radius: 5)
            .contentShape(Rectangle())
            .onTapGesture { nav.focus = .open(note.id, .body, typing: true) }
        }
    }

    // ── The formatting line ──

    private static let tools: [(icon: String, text: String, help: String, kind: NoteFormat.Kind)] = [
        ("bold", "Bold", "⌘B", .bold), ("italic", "Italic", "⌘I", .italic),
        ("chevron.left.forwardslash.chevron.right", "Code", "⌘E", .code),
        ("strikethrough", "Strike", "⌘⇧X", .strike),
        ("textformat.size", "Heading", "each press adds a level up to ###, then clears (⌘⇧H)", .heading),
        ("text.quote", "Quote", "⌘⇧.", .quote),
        ("list.bullet", "List", "a dash on each line of the selection; again takes it off", .list),
        ("list.number", "Numbers", "⌘⇧7", .olist),
        ("checklist", "Task", "a box on each line of the selection; again takes it off", .task),
        ("link", "Link", "the clipboard's address around the selection (⌘K)", .link),
        ("tablecells", "Table", "a table to fill in", .table),
        ("photo", "Picture", "the clipboard's picture, saved under attachments and shown in Read; pasting one does the same", .image),
    ]

    /// Every edit is also a key; the line is where they are found. Icons with words when the width allows.
    private var formatRow: some View {
        // the save key goes first when the panel is narrow: a line wider than the panel pushes the whole note past its edges
        ViewThatFits(in: .horizontal) {
            toolLine(words: true, save: true)
            toolLine(words: false, save: true)
            toolLine(words: false, save: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.top, 7)
    }
    private func toolLine(words: Bool, save: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(Self.tools, id: \.text) { t in tool(t, words: words && Self.wordy.contains(t.kind)) }
            if save {
                Spacer(minLength: 4)
                HStack(spacing: 4) { KeyPill(text: "⌘↩"); Text("save").font(PT.caption).foregroundStyle(.tertiary).fixedSize() }
            }
        }
    }
    /// The tools that carry their word while there is room; the rest are glyphs.
    private static let wordy: Set<NoteFormat.Kind> = [.task, .link, .image]
    private func tool(_ t: (icon: String, text: String, help: String, kind: NoteFormat.Kind), words: Bool) -> some View {
        Button { format(t.kind) } label: {
            HStack(spacing: 4) {
                Image(systemName: t.icon).font(.sbIcon(10))
                if words { Text(t.text).font(.sb(10.5)) }
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).help("\(t.text): \(t.help)")
    }

    /// The body's text view, while it is being typed in. It is found from the windows, not from which app is in
    /// front, so a button press still lands when the app is not active.
    private var bodyView: EditorTextView? {
        for w in [NSApp.keyWindow].compactMap({ $0 }) + NSApp.windows {
            if let tv = w.firstResponder as? EditorTextView, !tv.isFieldEditor, tv.isEditable { return tv }
        }
        return nil
    }

    /// A format button: the text edits are made by the text view itself (the same code its keys run); the picture
    /// is fetched here because the note has to store it.
    private func format(_ k: NoteFormat.Kind) {
        guard let tv = bodyView else {
            // the text takes the keyboard first, with the cursor at its end, then the edit is made there
            nav.focus = .open(note.id, .body, typing: true)
            func whenTyping(_ triesLeft: Int) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    if bodyView != nil { format(k) } else if triesLeft > 0 { whenTyping(triesLeft - 1) }
                }
            }
            whenTyping(10)
            return
        }
        if k != .image { tv.applyFormat(k); return }
        // the clipboard's picture when it holds one, else a picture chosen from disk
        let pb = NSPasteboard.general
        let files = EditorTextView.pastedImageFiles(pb)
        if !files.isEmpty { pasteImages(files, in: tv); return }
        if let d = pb.data(forType: .png) ?? pb.data(forType: .tiff) { pasteImages([d], in: tv); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Choose pictures for this note"
        Front.activate()
        guard panel.runModal() == .OK else { return }
        pasteImages(panel.urls.compactMap { try? Data(contentsOf: $0) }, in: tv)
    }

    /// Saves each picture beside the notes and links it, one undo step apiece. Notes sync to the phone and the Pi,
    /// so a file over 20 MB is left out and one over 5 MB is mentioned.
    private func pasteImages(_ all: [Data], in tv: EditorTextView) {
        var added = 0, big = 0, refused = 0
        for d in all {
            switch PictureSize.of(d) {
            case .tooBig: refused += 1; continue
            case .large: big += 1
            case .fine: break
            }
            guard let rel = NoteFormat.savePNG(d, noteID: note.id, dir: NotesStore.dir) else { refused += 1; continue }
            let e = NoteFormat.image(tv.string, tv.selectedRange(), path: rel, name: "picture")
            LineEdit.apply(LineEdit.change(from: tv.string, to: e.text, selection: e.selection), to: tv)
            added += 1
        }
        if added > 0 { NotesSync.shared.commit("picture") }
        if refused > 0 { hint(all.count == 1 ? "Picture not added: over 20 MB or unreadable" : "\(refused) of \(all.count) not added: over 20 MB or unreadable") }
        else if big > 0 { hint("Added. Over 5 MB, so it syncs slowly") }
    }

    /// The find line goes and the keyboard returns to the text, at the match it was on.
    private func closeFind() {
        nav.find?.giveBack()
        nav.find?.clear()
        nav.find = nil
        syncFields()
    }

    /// ⌥⌘↑ and ⌥⌘↓: the note before or after this one in the list, opened for typing.
    private func step(_ by: Int) {
        let list = nav.visible(notes.live)
        guard let i = list.firstIndex(where: { $0.id == note.id }), list.indices.contains(i + by) else { return }
        leave()
        nav.focus = .open(list[i + by].id, .body, typing: true)
    }

    @State private var hintText: String?
    private func hint(_ s: String) {
        withAnimation { hintText = s }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation { if hintText == s { hintText = nil } } }
    }

    private func tagChip(_ t: String, _ d: Binding<Note>) -> some View {
        HStack(spacing: 3) {
            if let c = TagColors.forTag(t) { Circle().fill(c).frame(width: 6, height: 6) }
            Text("#" + t).font(.sb(10.5)).lineLimit(1).fixedSize()
            Button { d.wrappedValue.tags.removeAll { $0 == t } } label: { Image(systemName: "xmark").font(.sbIcon(7, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove #\(t)")
        }
        .padding(.leading, 6).padding(.trailing, 4).padding(.vertical, 2)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
    }

    /// What is in the tag box becomes chips: one per comma, no repeats, nothing empty.
    private func commitTag(_ d: Binding<Note>) {
        let r = InputRules.addTags(typed: tagsText, to: d.wrappedValue.tags)
        if let why = r.problem { hint(why); return }
        d.wrappedValue.tags = r.tags
        tagsText = ""
    }

    /// The lines that differ: the other app's version against the words typed here, with a line of context around each change.
    private func compareView(_ other: Note, _ mine: Note) -> some View {
        let rows = NoteMerge.diff(mine: NoteMerge.lines(of: mine), theirs: NoteMerge.lines(of: other))
        return VStack(alignment: .leading, spacing: 0) {
            if rows.allSatisfy({ $0.kind == .gap }) {
                Text("The two copies have the same lines.").font(PT.caption).foregroundStyle(.secondary).padding(8)
            } else {
                HStack(spacing: 10) {
                    Text("\u{2212} the other app").foregroundStyle(.red)
                    Text("+ typed here").foregroundStyle(.green)
                }
                .font(.sb(10, weight: .semibold)).padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 3)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                            HStack(alignment: .top, spacing: 6) {
                                Text(r.kind == .theirs ? "\u{2212}" : r.kind == .mine ? "+" : " ").frame(width: 10)
                                Text(r.text.isEmpty ? " " : r.text).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(r.kind == .gap ? Color.secondary : Color.primary)
                            .padding(.horizontal, 8).padding(.vertical, 1)
                            .background(r.kind == .theirs ? Color.red.opacity(0.14) : r.kind == .mine ? Color.green.opacity(0.14) : Color.clear)
                        }
                    }
                }
                .frame(maxHeight: 150).padding(.bottom, 4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
    }

    /// Leaving the note with the other app's change still unanswered: its version is kept as a note of its own, so
    /// neither side's words are lost, and what was typed here is saved.
    private func leave() {
        if let o = theirs {
            _ = notes.add(title: (o.title.isEmpty ? "Untitled" : o.title) + " (other app's version)", body: o.body)
            theirs = nil
            dropRecovery()
        }
        save()
    }

    /// Take the other app's version. The words typed here are kept as a note of their own, so nothing is lost.
    private func loadTheirs(_ other: Note) {
        if let d = draft, d.title != other.title || d.body != other.body {
            recoveryID = notes.keepCopy(id: recoveryID, title: d.title, body: d.body, label: "typed here")
        }
        recoveryID = nil
        draft = other
        theirs = nil
    }

    /// Keep the words typed here. The other app's version is committed from disk first, so it is in the note's history.
    private func keepMine(_ other: Note) {
        theirs = nil
        save(keepingOther: true)
        dropRecovery()
    }

    /// The copy of the typed words is no longer needed once they are saved in the note itself.
    private func dropRecovery() {
        if let id = recoveryID, let n = notes.notes.first(where: { $0.id == id }) { notes.delete(n) }
        recoveryID = nil
    }

    /// `asked` is true for ⌘S and ⌘↩: while the other app's change waits for an answer they say so.
    private func save(asked: Bool = false, keepingOther: Bool = false) {
        if !tagsText.isEmpty, draft != nil { commitTag(Binding(get: { draft ?? note }, set: { draft = $0 })) }
        if theirs != nil {
            // the note itself waits for the choice; what is typed here goes on being saved, as a copy
            if let d = draft, d.title != note.title || d.body != note.body {
                recoveryID = notes.keepCopy(id: recoveryID, title: d.title, body: d.body, label: "typed here")
            }
            if asked { hint("Choose Load theirs or Keep mine first; your words are kept as a copy") }
            return
        }
        guard var n = draft, n != note else { refused = false; return }
        // a note with neither title nor text is refused, not saved; Delete is how a note goes
        guard InputRules.canSave(title: n.title, body: n.body, url: n.url ?? "") else { refused = true; return }
        // a title the owner did not touch stays as it is; one typed or pasted over 200 characters sends the rest to the body
        if n.title != note.title {
            let t = InputRules.settleTitle(old: note.title, new: n.title, body: n.body)
            n.title = t.title; n.body = t.body
            draft?.title = t.title; draft?.body = t.body
        }
        n.url = n.url.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        refused = false
        if notes.update(n, keepingOtherVersion: keepingOther) { savedAt = Date() }
    }

    /// The expiry and reminder: each reads as an action until it is set, then as its date.
    @ViewBuilder private func whenChips(_ d: Binding<Note>) -> some View {
        let f = Self.shortDate
        WhenButton(title: "Expire this note at", presets: WhenPreset.long,
                   extra: d.wrappedValue.expires == nil ? [] : [("No expiry", { d.wrappedValue.expires = nil; expireWithReminder = false })],
                   initial: d.wrappedValue.expires,
                   onPick: { t, _ in d.wrappedValue.expires = t; expireWithReminder = false },
                   isOpen: pickerBinding(.expiry)) {
            chip(icon: "hourglass", d.wrappedValue.expires.map { "Expires " + f.string(from: $0) } ?? "Expiry",
                 set: d.wrappedValue.expires != nil)
        }
        .keyRing(ringed(.expiry), radius: 11)
        if d.wrappedValue.expires != nil {
            clearButton("Remove the expiry") { d.wrappedValue.expires = nil; expireWithReminder = false }
        }
        WhenButton(title: "Remind me", presets: WhenPreset.long,
                   choices: ["Once", "Every day", "Every week", "Every month"],
                   extra: d.wrappedValue.remindAt == nil ? [] : [("No reminder", { d.wrappedValue.remindAt = nil; expireWithReminder = false })],
                   templates: WhenTemplate.shared(Runs.shared.templates),
                   initial: d.wrappedValue.remindAt,
                   initialChoice: [.never, .daily, .weekly, .monthly].firstIndex(of: d.wrappedValue.remindRepeat) ?? 0,
                   onPick: { t, i in
                       d.wrappedValue.remindAt = t
                       d.wrappedValue.remindRepeat = [.never, .daily, .weekly, .monthly][i]
                       if expireWithReminder { d.wrappedValue.expires = t }
                   },
                   isOpen: pickerBinding(.reminder)) {
            chip(icon: "bell", d.wrappedValue.remindAt.map { "Reminds " + f.string(from: $0)
                + (d.wrappedValue.remindRepeat == .never ? "" : ", " + d.wrappedValue.remindRepeat.rawValue) } ?? "Reminder",
                 set: d.wrappedValue.remindAt != nil)
        }
        .keyRing(ringed(.reminder), radius: 11)
        if d.wrappedValue.remindAt != nil {
            if let at = d.wrappedValue.remindAt, at <= Date(), d.wrappedValue.remindOn != "phone" {
                // due and not dismissed: it rings now, or it was missed and stays here until dismissed
                Button {
                    ReminderRinger.shared.dismiss(note.id)
                    if let fresh = notes.notes.first(where: { $0.id == note.id }) {
                        d.wrappedValue.remindAt = fresh.remindAt; d.wrappedValue.remindRepeat = fresh.remindRepeat
                        d.wrappedValue.remindOn = fresh.remindOn; d.wrappedValue.remindPersist = fresh.remindPersist
                    }
                } label: { chip(icon: "bell.slash", ringer.ringing.contains(note.id) ? "Dismiss" : "Missed: dismiss", set: true) }
                .buttonStyle(.plain).help("Dismiss everywhere; repeats move to the next time")
            }
            clearButton("Remove the reminder") { d.wrappedValue.remindAt = nil; d.wrappedValue.remindOn = nil; d.wrappedValue.remindPersist = false; expireWithReminder = false }
        }
        // comments, kept beside the note the way bfb keeps them for any markdown file
        let open = NoteComments.openCount(of: note.path)
        Button { showComments.toggle() } label: { chip(icon: "bubble.left", open > 0 ? "\(open) comment\(open == 1 ? "" : "s")" : "Comment", set: open > 0) }
            .buttonStyle(.plain).help("Comments on this note, shared with bfb")
            .popover(isPresented: $showComments, arrowEdge: .bottom) { CommentsPanel(note: d.wrappedValue) }
    }

    /// What the reminder does once it is set: which device rings it, whether it keeps ringing, and whether it takes the note with it.
    private func reminderSettings(_ d: Binding<Note>) -> some View {
        let phone = d.wrappedValue.remindOn == "phone"
        return VStack(alignment: .leading, spacing: 6) {
            // The phone's choice stops macOS Reminders from getting a copy.
            HStack(spacing: 8) {
                Text("Ring on").font(PT.caption)
                Spacer(minLength: 6)
                DevicePicker(phone: Binding(get: { phone }, set: { d.wrappedValue.remindOn = $0 ? "phone" : nil }))
            }
            .help(phone ? "The phone rings this reminder; macOS Reminders gets no copy" : "This Mac rings it; choose the phone to ring it there instead")
            switchRow("Keep ringing until dismissed", isOn: Binding(get: { d.wrappedValue.remindPersist }, set: { d.wrappedValue.remindPersist = $0 }))
                .help("This Mac rings until dismissed")
            if d.wrappedValue.remindRepeat == .never {
                switchRow("Expire the note when it fires", isOn: Binding(get: { expireWithReminder }, set: { on in
                    expireWithReminder = on
                    d.wrappedValue.expires = on ? d.wrappedValue.remindAt : nil
                }))
            }
        }
    }

    /// A caption and its switch on one line, for a two-state choice inside the note.
    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(PT.caption)
            Spacer(minLength: 6)
            SwitchWord(on: isOn.wrappedValue)
            Toggle("", isOn: isOn).toggleStyle(.switch).sbControlSize(.small).labelsHidden()
        }
    }

    private var saveState: some View {
        let stuck = notes.unsaved[note.id] != nil
        let edited = draft.map { $0 != note } ?? false
        return Text(hintText ?? (refused ? "Empty notes are not saved" : stuck ? "Not saved, trying again" : edited ? "Edited"
                                 : savedAt.map { "Saved " + age($0) } ?? "Saves as you type"))
            .font(PT.caption).foregroundStyle(refused || stuck || hintText != nil ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
            .fixedSize(horizontal: false, vertical: true)
            .help(stuck ? notes.error ?? "" : "")
            .onChange(of: stuck) { was, now in if was, !now { savedAt = Date() } }
    }

    private func confirmDelete() {
        let a = NSAlert(); a.messageText = "Delete \u{201C}\(note.heading)\u{201D}?"
        a.informativeText = "The file and any reminder it set are removed."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        Front.activate()
        if a.runModal() == .alertFirstButtonReturn { notes.delete(note) }
    }

    /// Opens the note with one of its pickers up, for the right-click menu.
    private func openTo(_ b: NoteBlock) {
        snapshotOpen = false
        withAnimation(Motion.slow) { nav.focus = .open(note.id, b, typing: false) }
        DispatchQueue.main.async { nav.picker = b }
    }

    private var trash: some View {
        Button { confirmDelete() } label: { Image(systemName: "trash").font(.sbIcon(11)) }
            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Delete the note (⌫)")
            .keyRing(ringed(.delete), radius: 5)
    }

    /// One button for every copy: the whole note, its title, its text, or its file's path.
    private var copyMenu: some View {
        Menu {
            Button("Copy title and text") { KeyRouter.copyNote(note, .all) }
            if !note.title.isEmpty { Button("Copy title (T)") { KeyRouter.copyNote(note, .title) } }
            if !note.body.isEmpty { Button("Copy text (X)") { KeyRouter.copyNote(note, .text) } }
            Button("Copy file path (L)") { KeyRouter.copyNote(note, .path) }
        } label: {
            Image(systemName: "doc.on.doc").font(.sbIcon(11)).foregroundStyle(.secondary)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Copy title, text or path (C copies all)")
    }
}

/// True while a mouse click is being handled, so a field taking the keyboard
/// can tell a click from macOS handing focus back on its own.
func clickedNow() -> Bool {
    guard let t = NSApp.currentEvent?.type else { return false }
    return t == .leftMouseDown || t == .leftMouseUp
}

import SwiftUI

/// One field owns typing and selection. Leaving it keeps the page filter.
/// Only the independent key reference (⌘/) has its own editor.
struct BoardField: View {
    let tab: String
    let help: String?
    @ObservedObject var store: PolicyStore
    @ObservedObject private var reg = ActionRegistry.shared
    @ObservedObject private var notes = NotesNav.forSpace(ScrollTargets.space)
    @FocusState private var focused: Bool
    private var value: String { tab == "notes" ? notes.query : store.queries[tab] ?? "" }
    private var prompt: String { "Search here or go to…" }

    private func begin() {
        if reg.palette != .all { reg.open(.all) }
        reg.query = value
        if tab == "notes", notes.focus != .search { notes.focus = .search }
    }

    private func change(_ word: String) {
        if reg.palette != .all { reg.open(.all) }
        reg.query = word
        if tab == "notes" { notes.query = word }
        else { store.queries[tab] = word }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.sbIcon(11)).foregroundStyle(.secondary)
            TextField(prompt, text: Binding(get: { value }, set: change))
                .textFieldStyle(.plain).font(PT.label)
                .focused($focused)
                .help((help ?? "Search " + Names.tab(tab)) + ", then tabs, notes, timers and actions")
                .onSubmit { reg.runChosen() }
            if !value.isEmpty {
                Button { change(""); focused = true } label: {
                    Image(systemName: "xmark.circle.fill").font(.sbIcon(11))
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Clear the search")
            }
        }
        .inputBox(focused: focused)
        .onTapGesture { Front.activate(); focused = true }
        .onChange(of: focused) {
            if focused { begin() }
            else {
                if reg.palette == .all { reg.close() }
                if tab == "notes", notes.focus == .search { notes.focus = .none }
            }
        }
        .onChange(of: reg.palette) {
            if reg.palette == .all { focused = true; begin() }
            else { focused = false }
        }
        .onChange(of: notes.focus) {
            if tab == "notes" { focused = notes.focus == .search }
        }
        .onChange(of: value) { if focused { reg.query = value } }
        // one box for every tab: a switch leaves it, as it did when each tab had its own
        .onChange(of: tab) {
            focused = false
            if reg.palette == .all { reg.close() }
        }
        .onDisappear { if reg.palette == .all { reg.close() } }
    }
}

extension PolicyStore {
    /// Return reveals a match without clicking it. Catalog matches include rows
    /// outside the preview, with the same scope and hidden groups as the page.
    func localMatches(_ tab: String, _ query: String) -> [KeyAction] {
        let space = ScrollTargets.space
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        func matches(_ s: String) -> Bool { words.allSatisfy { s.lowercased().contains($0) } }
        func hit(_ key: String, _ title: String, _ run: @escaping () -> Void) -> KeyAction {
            KeyAction(id: "local." + key, title: title, short: title, key: "", surface: "local", depth: "row", run: run)
        }
        let groups: [SystemGroup]
        switch tab {
        case "notes":
            let nav = NotesNav.forSpace(space)
            let lane = NotesInbox.shared.agentLaneIDs
            return nav.visible(NotesStore.shared.live.filter { !lane.contains($0.id) }).map { note in
                hit(note.id, note.heading) { nav.focus = .open(note.id, nil, typing: false) }
            }
        case "saved":
            let saved = SavedStore.shared
            return saved.items.filter { n in
                (saved.panelKind == nil || SavedKind.of(n) == saved.panelKind) &&
                    saved.panelTags.isSubset(of: n.tags) && matches(([n.title, n.url ?? "", n.body] + n.tags).joined(separator: " "))
            }.map { n in
                hit(n.id, n.heading) {
                    KeyRows.forSpace(space).focused = "saved-" + n.id
                    Reveal.shared.show(n.id)
                }
            }
        case "timers":
            return TimerStore.shared.timers.filter { matches($0.label) }.map { t in
                hit(t.id, t.label) {
                    RowNav.forSpace(space, tab).focus = .row(t.id)
                    Reveal.shared.show("timer-" + t.id)
                }
            }
        case "home":
            return (KeyRouter.lights?.bulbs ?? []).filter { matches($0.name) }.map { b in
                hit(b.id, b.name) {
                    RowNav.forSpace(space, tab).focus = .row(b.id)
                    FocusScroll.shared.show(BulbRow.revealKey(b.id))
                }
            }
        case "system": groups = systemGroups.filter { SystemTabView.groupHome[$0.title] == nil }
        case "remote": groups = remoteGroups
        case "tailscale": groups = tailscaleGroups
        case "approvals": groups = needGroups
        case "runtime", "schedules", "plugins", "rules", "library", "ledger", "queue":
            let moved = systemGroups.filter { SystemTabView.groupHome[$0.title] == tab }
            groups = SystemTabView.visible(moved + (catalogs[tab] ?? []), tab: tab, hidden: hiddenSections,
                                           scope: queries[tab + "::scope"] ?? "all")
        default:
            let keys = KeyRows.forSpace(space)
            return keys.ordered.compactMap { key in
                guard let name = keys.names[key], matches(name) else { return nil }
                return hit(key, name) {
                    keys.focused = key
                    FocusScroll.shared.show("kr-" + key)
                }
            }
        }
        return TabShapes.of(tab, store: self).plan(Catalog.filter(groups, query)).flatMap { section in
            section.rows.map { row in
                let key = row.key ?? row.label
                return hit(key, row.label) {
                    FoldMemory.shared.reveal(FoldMemory.key(tab, section.title))
                    KeyRows.forSpace(space).focused = "sys-" + key + "-0"
                    Reveal.shared.show(key)
                }
            }
        }
    }
}

// TabShape.swift
// How one tab is laid out: what to see first, the line that says its state, and how its
// reader's groups become the sections the owner reads. A tab's shape lives in one place, so
// regrouping a tab never touches the shared view that draws it, and `--json` group titles
// and Settings' hide keys stay as the readers produce them.

import SwiftUI

/// One section as the owner reads it: a reader's group, possibly merged or split, with what its plate shows.
struct ShapedSection: Identifiable {
    var title: String
    var icon: String?
    var rows: [SystemRow]
    var status: ReadingState?
    /// Shown on the plate only while the section is folded.
    var words: String?
    /// Nil takes the worst state among the rows (`SectionState.lamp`).
    var lamp: Aspect?
    /// The plate's count; nil takes the number of rows.
    var count: Int?

    var id: String { title }

    init(title: String, icon: String? = nil, rows: [SystemRow], status: ReadingState? = nil,
         words: String? = nil, lamp: Aspect? = nil, count: Int? = nil) {
        self.title = title; self.icon = icon; self.rows = rows; self.status = status
        self.words = words; self.lamp = lamp; self.count = count
    }

    init(_ g: SystemGroup) { self.init(title: g.title, rows: g.rows, status: g.status) }

    var group: SystemGroup { SystemGroup(title: title, rows: rows, status: status) }
}

struct TabShape {
    /// The one strip a tab leads with, at most 48 points; nil for a tab where no one fact outranks the rest.
    var focal: (() -> AnyView)? = nil
    /// Up to four bits that say what state the tab is in; empty draws no line.
    var summary: () -> [KitSummaryBit] = { [] }
    /// Turns the reader's groups into the tab's sections. It runs after the search filter and before
    /// "Show all", so splits and merges are what search and the preview act on.
    var plan: ([SystemGroup]) -> [ShapedSection] = { $0.map(ShapedSection.init) }
}

enum TabShapes {
    /// The shape of a tab by its id. Every tab draws its groups as they come until it has a shape of its own.
    static func of(_ tab: String, store: PolicyStore) -> TabShape {
        switch tab {
        case "runtime": return ShapeMac.runtime(store: store)
        case "schedules": return ShapeMac.schedules(store: store)
        case "agents": return ShapeTabs.permissions(store: store)
        case "plugins", "rules", "library": return ShapeTabs.shelf(tab, store: store)
        case "ledger", "queue": return ShapeTabs.counts(tab, store: store)
        case "system": return ShapeTabs.machine(store: store)
        case "remote": return ShapeTabs.devices(tab, store.remoteGroups)
        case "tailscale": return ShapeTabs.devices(tab, store.tailscaleGroups)
        default: return TabShape()
        }
    }
}

/// What a plate says about the rows under it.
enum SectionState {
    /// The worst state among the rows: stop, then caution. A red count is stop, an amber count is caution,
    /// and a note that starts with a warning sign is stop. Nil when no row carries one.
    static func lamp(for rows: [SystemRow]) -> Aspect? {
        var worst: Aspect?
        for r in rows {
            var a: Aspect?
            if case .count(_, let tint) = r.state { a = SystemRowView.aspect(of: tint) }
            if r.note.hasPrefix("\u{26A0}\u{FE0E}") { a = .stop }
            if r.broken, a == nil { a = .caution }
            if a == .stop { return .stop }
            if a == .caution { worst = .caution }
        }
        return worst
    }

    /// How many items a section holds: a preview's "Show all N" row says the real number.
    static func count(of rows: [SystemRow]) -> Int {
        if let last = rows.last, last.key?.hasSuffix("::toggle") == true, case .count(let n, _) = last.state { return n }
        return rows.count
    }
}

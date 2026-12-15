// ShapeTabs.swift
// What the Agents and Devices tabs, and Machine, lead with. Each picture is drawn from rows the tab
// already has, so leading with one never reads anything more.

import SwiftUI

enum ShapeTabs {
    /// Permissions: how much is let through, asked about and blocked.
    static func permissions(store: PolicyStore) -> TabShape {
        let rows = store.visibleItems.filter { i in
            let o = i.options.map(\.cli)
            return o.contains("allow") && (o.contains("block") || o.contains("ask"))
        }
        func n(_ v: [String]) -> Int { rows.filter { v.contains($0.value.cli) }.count }
        guard !rows.isEmpty else { return TabShape() }
        return TabShape(focal: { AnyView(KitSplit(parts: [
            .init(name: "Allowed", count: n(["allow", "encourage"]), aspect: .clear),
            .init(name: "Ask first", count: n(["ask", "warn"]), aspect: .caution),
            .init(name: "Blocked", count: n(["block"]), aspect: .stop),
        ])) })
    }

    /// Reference: the three shelves, the open one ringed.
    static func shelf(_ tab: String, store: PolicyStore) -> TabShape {
        let on = store.tabOrder.filter { Visibility.shelf.contains($0) && !store.hiddenTabs.contains($0) }
        guard on.count > 1 else { return TabShape() }
        return TabShape(focal: { AnyView(Shelf(tab: tab, tabs: on)) })
    }

    /// The shelf turns the panel to another tab, so a tab pinned to the desktop goes without it.
    private struct Shelf: View {
        let tab: String, tabs: [String]
        @Environment(\.panelSpace) private var space
        var body: some View {
            if space == ScrollTargets.space {
                KitTiles(tiles: tabs.map { id in
                    KitTile(title: Names.tab(id), icon: Icons.tab[id] ?? "square", on: id == tab, help: "Open " + Names.tab(id),
                            action: id == tab ? nil : { PolicyStatusController.current?.switchTab(id) })
                })
            }
        }
    }

    /// A tile per section with its number of rows, for a tab whose sections are lists to look through.
    static func counts(_ tab: String, store: PolicyStore) -> TabShape {
        let groups = (store.catalogs[tab] ?? []).filter { !store.hiddenSections.contains(tab + "::" + $0.title) }
        guard groups.count > 1 else { return TabShape() }
        return TabShape(focal: { AnyView(KitTiles(tiles: groups.map { g in
            KitTile(title: g.title, icon: Icons.section[g.title] ?? "square", figure: "\(SectionState.count(of: g.rows))",
                    action: g.rows.isEmpty ? nil : ShapeMac.go(tab, g.title, g.rows))
        })) })
    }

    /// Machine: the state of the repositories, which is what there is to tidy on it.
    static func machine(store: PolicyStore) -> TabShape {
        let names = ["Unpushed commits": ("Unpushed", "arrow.up.circle"), "Uncommitted changes": ("Changed", "pencil.circle"), "Worktrees to tidy": ("Worktrees", "square.split.2x1")]
        guard let repos = store.systemGroups.first(where: { $0.title == "Repos" }) else { return TabShape() }
        var tiles = repos.rows.compactMap { r -> KitTile? in
            guard let n = names[r.label], case .count(let c, let tint) = r.state else { return nil }
            return KitTile(title: n.0, icon: n.1, figure: "\(c)", lamp: SystemRowView.aspect(of: tint) == .caution ? .caution : nil,
                           help: r.label, action: ShapeMac.go("system", "Repos", [r]))
        }
        if let clean = repos.rows.first(where: { $0.label.hasSuffix(" clean") }) {
            tiles.append(KitTile(title: "Clean", icon: "checkmark.circle", figure: String(clean.label.dropLast(6)), help: clean.note))
        }
        return tiles.count > 1 ? TabShape(focal: { AnyView(KitTiles(tiles: tiles)) }) : TabShape()
    }

    /// Remote and Tailscale: the devices as stations on this Mac's line.
    static func devices(_ tab: String, _ groups: [SystemGroup]) -> TabShape {
        let rows = groups.flatMap(\.rows).filter { $0.phone["device"] as? Bool == true }
        guard !rows.isEmpty else { return TabShape() }
        return TabShape(focal: { AnyView(KitDeviceLine(devices: rows.map { r in
            KitDeviceLine.Device(id: r.id, name: r.label, icon: KitDeviceLine.icon(os: r.phone["os"] as? String ?? ""),
                                 online: r.phone["online"] as? Bool ?? false, linked: r.phone["linked"] as? Bool ?? true,
                                 help: r.note, action: { Reveal.shared.show(r.id) })
        })) })
    }
}

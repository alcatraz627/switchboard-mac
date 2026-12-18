// ShapeTabs.swift
// What the Agents and Devices tabs, and Machine, lead with. Each picture is drawn from rows the tab
// already has, so leading with one never reads anything more.

import SwiftUI

enum ShapeTabs {
    /// Reference: the three shelves, the open one ringed.
    static func shelf(_ tab: String, store: PolicyStore) -> TabShape {
        let on = store.tabOrder.filter { Visibility.shelf.contains($0) && !store.hiddenTabs.contains($0) }
        guard on.count > 1 else { return TabShape() }
        return TabShape(focal: { AnyView(Shelf(tab: tab, tabs: on, store: store)) })
    }

    /// What each shelf holds, in the order a reader looks for it, as the tab's own sections name it.
    private static let shelfKinds: [String: [(titles: [String], one: String, many: String)]] = [
        "plugins": [(["MCP servers", "Project MCP servers"], "server", "servers"), (["Plugins", "Project plugins"], "plugin", "plugins")],
        "rules": [(["Hook scripts"], "hook", "hooks"), (["Rules"], "rule", "rules")],
        "library": [(["Skills"], "skill", "skills"), (["Knowledge"], "doc", "docs")],
    ]

    /// "4 servers", "28 plugins" for a shelf, from the list its tab already read; nothing until it has been read.
    /// A broken row takes the second place, since that is the one to look at.
    static func shelfParts(_ id: String, store: PolicyStore) -> [String] {
        guard let groups = store.catalogs[id], let kinds = shelfKinds[id] else { return [] }
        let shown = groups.filter { !store.hiddenSections.contains(id + "::" + $0.title) }
        let parts = kinds.map { k in
            KitCardTab.count(shown.filter { k.titles.contains($0.title) }.reduce(0) { $0 + SectionState.count(of: $1.rows) }, k.one, k.many)
        }
        let broken = shown.flatMap(\.rows).filter(\.broken).count
        return broken > 0 ? [parts[0], "\(broken) broken"] : parts
    }

    /// The shelf turns the panel to another tab, so a tab pinned to the desktop goes without it.
    private struct Shelf: View {
        let tab: String, tabs: [String], store: PolicyStore
        @Environment(\.panelSpace) private var space
        var body: some View {
            if space == ScrollTargets.space {
                KitCardTabs(mode: .go(selected: tab), tabs: tabs.map { id in
                    KitCardTab(id: id, title: Names.tab(id), icon: Icons.tab[id] ?? "square", parts: shelfParts(id, store: store),
                               help: "Open " + Names.tab(id), action: id == tab ? nil : { PolicyStatusController.current?.switchTab(id) })
                })
            }
        }
    }

    /// A card per section with its number of rows, for a tab whose sections are lists to look through.
    static func counts(_ tab: String, store: PolicyStore) -> TabShape {
        let groups = (store.catalogs[tab] ?? []).filter { !store.hiddenSections.contains(tab + "::" + $0.title) }
        guard groups.count > 1 else { return TabShape() }
        return TabShape(focal: { AnyView(KitCardTabs(mode: .jump, tabs: groups.map { g in
            KitCardTab(id: g.title, title: g.title, icon: Icons.section[g.title] ?? "square",
                       parts: [KitCardTab.count(SectionState.count(of: g.rows), "item", "items")],
                       action: g.rows.isEmpty ? nil : ShapeMac.go(tab, g.title, g.rows))
        })) })
    }

    /// Machine: the state of the repositories, which is what there is to tidy on it.
    static func machine(store: PolicyStore) -> TabShape {
        let names = ["Unpushed commits": ("Unpushed", "arrow.up.circle"), "Uncommitted changes": ("Changed", "pencil.circle"), "Worktrees to tidy": ("Worktrees", "square.split.2x1")]
        guard let repos = store.systemGroups.first(where: { $0.title == "Repos" }) else { return TabShape() }
        var tiles = repos.rows.compactMap { r -> KitCardTab? in
            guard let n = names[r.label], case .count(let c, let tint) = r.state else { return nil }
            return KitCardTab(id: n.0, title: n.0, icon: n.1, parts: [KitCardTab.count(c, "repo", "repos")],
                              lamp: SystemRowView.aspect(of: tint) == .caution ? .caution : nil,
                              help: r.label, action: ShapeMac.go("system", "Repos", [r]))
        }
        if let clean = repos.rows.first(where: { $0.label.hasSuffix(" clean") }) {
            tiles.append(KitCardTab(id: "Clean", title: "Clean", icon: "checkmark.circle",
                                    parts: [KitCardTab.count(Int(clean.label.dropLast(6)) ?? 0, "repo", "repos")], help: clean.note))
        }
        return tiles.count > 1 ? TabShape(focal: { AnyView(KitCardTabs(mode: .jump, tabs: tiles)) }) : TabShape()
    }

    static func devices(_ tab: String, _ store: PolicyStore) -> TabShape {
        let groups = tab == "remote" ? store.remoteGroups : store.tailscaleGroups
        guard groups.contains(where: { !$0.rows.isEmpty }) else { return TabShape() }
        return TabShape(focal: {
            let approval = groups.first?.rows.contains { $0.presence == .approval } ?? false
            return AnyView(DeviceWeb(tab: tab, nodes: WebNode.devices(groups), store: store, approval: approval))
        })
    }
}

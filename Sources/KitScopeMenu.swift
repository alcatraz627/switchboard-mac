// KitScopeMenu.swift
// The one scope control: a capsule that opens a list of scopes, on one pinned line.
// A click that writes picks a target (Everywhere or one project); a click that only
// narrows a list picks a filter (All too). Built from KitMenuRow, the menu's own row.

import SwiftUI

/// What a scope control holds: every scope at once, the machine-wide one, or one project by its root.
enum KitScope: Hashable {
    case all, everywhere, project(String)

    /// The string a list tab keeps its filter in, read back by `init(key:)`.
    var key: String {
        switch self {
        case .all: return "all"
        case .everywhere: return "everywhere"
        case .project(let root): return "project:" + root
        }
    }

    init(key: String) {
        if key == "everywhere" { self = .everywhere }
        else if key.hasPrefix("project:") { self = .project(String(key.dropFirst("project:".count))) }
        else { self = .all }
    }

    var title: String {
        switch self {
        case .all: return "All"
        case .everywhere: return "Everywhere"
        case .project(let root): return (root as NSString).lastPathComponent
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.stack.3d.up"
        case .everywhere: return "globe"
        case .project: return "folder.fill"
        }
    }
}

/// What a list tab last chose among projects, so the projects used most sit on top of the list.
enum KitScopeRecent {
    private static let key = "switchboard.scope.recent"
    static var roots: [String] { AppDefaults.store.stringArray(forKey: key) ?? [] }
    static func note(_ root: String) {
        AppDefaults.store.set(Array(([root] + roots.filter { $0 != root }).prefix(20)), forKey: key)
    }
}

struct KitScopeMenu: View {
    /// `.target`: a click writes where the pick says, so no All. `.filter`: a click only narrows a list.
    enum Mode { case target, filter }

    /// One row of the open list, in order.
    enum Entry: Hashable {
        case all, everywhere, divider
        /// The group plate over the projects, with how many there are.
        case plate(Int)
        case search
        case project(String)
    }

    /// Projects past this many get a search field, and the list scrolls at `scrollRows`.
    static let searchPast = 8
    static let scrollRows = 10

    /// Most recently used first, then by name.
    static func sorted(_ roots: [String], recent: [String]) -> [String] {
        let rank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return roots.sorted { a, b in
            let ra = rank[a] ?? Int.max, rb = rank[b] ?? Int.max
            if ra != rb { return ra < rb }
            let na = (a as NSString).lastPathComponent.lowercased(), nb = (b as NSString).lastPathComponent.lowercased()
            return na != nb ? na < nb : a < b
        }
    }

    /// The rows of the open list for a mode. `query` narrows the projects once the search field shows.
    static func entries(mode: Mode, projects: [String], recent: [String] = [], query: String = "") -> [Entry] {
        var out: [Entry] = mode == .filter ? [.all, .everywhere] : [.everywhere]
        guard !projects.isEmpty else { return out }
        out += [.divider, .plate(projects.count)]
        if projects.count > searchPast { out.append(.search) }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = sorted(projects, recent: recent).filter {
            q.isEmpty || $0.lowercased().contains(q)
        }
        return out + shown.map { .project($0) }
    }

    let mode: Mode
    let projects: [String]
    @Binding var choice: KitScope
    /// Names the face for the keyboard and for a tooltip.
    var id = "scope"
    @State private var open = false
    @State private var hover = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    var body: some View {
        let ink = look.line(space).color
        Button { open.toggle() } label: {
            HStack(spacing: PT.gapXS) {
                Image(systemName: choice.icon).font(.sbIcon(11))
                    .foregroundStyle({ if case .project = choice { return ink }; return Color.secondary }())
                    .frame(width: si(14))
                Text(choice.title).font(PT.caption.weight(.medium)).foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.sbIcon(8, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, PT.gapS)
            .frame(height: PT.hit)
            .background(Capsule().fill(Color.primary.opacity(hover || open ? 0.10 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(KitPressStyle(radius: PT.hit / 2))
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .help(choice.title)
        .keyRow("scope-" + id, RowKeyActions(primary: { open.toggle() }), name: "Scope")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            OpenList(mode: mode, projects: projects, choice: choice) { picked in
                if case .project(let root) = picked { KitScopeRecent.note(root) }
                choice = picked
                open = false
            }
            .environment(\.look, look).environment(\.lineSpace, space)
        }
    }

    /// The open list: the fixed rows, then the projects, scrolling past ten.
    struct OpenList: View {
        let mode: Mode
        let projects: [String]
        let choice: KitScope
        let pick: (KitScope) -> Void
        @State private var query = ""
        @Environment(\.look) private var look

        init(mode: Mode, projects: [String], choice: KitScope, pick: @escaping (KitScope) -> Void) {
            self.mode = mode; self.projects = projects; self.choice = choice; self.pick = pick
        }

        /// The one chosen is always listed, even when nothing else knows its folder.
        private var all: [String] {
            if case .project(let r) = choice, !projects.contains(r) { return projects + [r] }
            return projects
        }

        var body: some View {
            let all = all
            let rows = KitScopeMenu.entries(mode: mode, projects: all, recent: KitScopeRecent.roots, query: query)
            let fixed = rows.filter { if case .project = $0 { return false }; return true }
            let listed = rows.filter { if case .project = $0 { return true }; return false }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(fixed.enumerated()), id: \.offset) { _, e in view(e, all.count) }
                if listed.count > KitScopeMenu.scrollRows {
                    ScrollView { VStack(spacing: 0) { ForEach(listed, id: \.self) { view($0, all.count) } } }
                        .frame(height: sc(32) * CGFloat(KitScopeMenu.scrollRows))
                } else {
                    ForEach(listed, id: \.self) { view($0, all.count) }
                }
            }
            .padding(sc(6))
            .frame(width: sw(300))
        }

        @ViewBuilder private func view(_ e: Entry, _ count: Int) -> some View {
            switch e {
            case .all:
                KitMenuRow(icon: KitScope.all.icon, title: "All", selected: choice == .all) { pick(.all) }
            case .everywhere:
                KitMenuRow(icon: KitScope.everywhere.icon, title: "Everywhere", selected: choice == .everywhere) { pick(.everywhere) }
            case .divider:
                KitRule().padding(.vertical, PT.gapXS)
            case .plate(let n):
                HStack(spacing: PT.gapXS) {
                    Text("One project").textCase(.uppercase).font(PT.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text("\(n)").font(PT.caption).foregroundStyle(look.faint.color)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, sc(8)).frame(height: PT.band)
            case .search:
                ScopeSearch(text: $query).padding(.vertical, PT.gapXS)
            case .project(let root):
                KitMenuRow(icon: KitScope.project(root).icon, title: KitScope.project(root).title, detail: abbreviateHome(root),
                           tinted: true, selected: choice == .project(root),
                           trailing: ("arrow.up.forward.app", "Open \(abbreviateHome(root)) in Finder",
                                      { NSWorkspace.shared.open(URL(fileURLWithPath: root)) })) { pick(.project(root)) }
            }
        }
    }

    /// The project search: a field in the plate's own look, its edge in the line colour.
    private struct ScopeSearch: View {
        @Binding var text: String
        @FocusState private var focused: Bool
        @Environment(\.look) private var look
        @Environment(\.lineSpace) private var space

        var body: some View {
            HStack(spacing: PT.gapXS) {
                Image(systemName: "magnifyingglass").font(.sbIcon(10)).foregroundStyle(.secondary)
                TextField("Search", text: $text).textFieldStyle(.plain).font(PT.caption).focused($focused)
            }
            .padding(.horizontal, PT.gapS).frame(height: PT.hit)
            .background(RoundedRectangle(cornerRadius: look.radius.control).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: look.radius.control)
                .strokeBorder(look.line(space).color.opacity(focused ? 0.7 : 0), lineWidth: 1))
        }
    }
}

/// One row of a menu: a check column, an icon, a name over an optional line, and an optional button at the end.
/// 32 high, so a row with two lines and a row with one are the same height.
struct KitMenuRow: View {
    let icon: String
    let title: String
    var detail: String?
    /// The icon takes the line colour, for a thing that is a place (a project).
    var tinted = false
    var selected = false
    /// A menu of things to do has nothing chosen, so it drops the check column.
    var checks = true
    /// A button at the end: its icon, its tooltip and what it does. The row's own click is not used by it.
    var trailing: (icon: String, help: String, action: () -> Void)?
    let pick: () -> Void
    @State private var hover = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    var body: some View {
        let ink = look.line(space).color
        HStack(spacing: PT.gapS) {
            if checks {
                Image(systemName: "checkmark").font(.sbIcon(10, weight: .semibold)).foregroundStyle(ink)
                    .opacity(selected ? 1 : 0).frame(width: si(12))
            }
            Image(systemName: icon).font(.sbIcon(12)).foregroundStyle(tinted ? ink : Color.secondary).frame(width: si(14))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(PT.label).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                if let detail {
                    Text(detail).font(PT.caption).foregroundStyle(look.faint.color).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: PT.gapXS)
            if let t = trailing {
                Button(action: t.action) { Image(systemName: t.icon).font(.sbIcon(11)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help(t.help)
            }
        }
        .padding(.horizontal, sc(8))
        .frame(height: sc(32))
        .background(RoundedRectangle(cornerRadius: look.radius.control).fill(hover ? look.cardHover.color : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: pick)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The scope line a screen pins above its list: what the scope is for, the face that changes it, and a fact about the scope.
struct KitScopeLine: View {
    let mode: KitScopeMenu.Mode
    let projects: [String]
    @Binding var choice: KitScope
    /// A fact about this scope ("3 of 17 overridden"), or nil when there is none to give.
    var summary: String?
    var summaryHelp = ""
    var id = "scope"
    /// Further controls for the page, at the end of the same line.
    var controls: AnyView?
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: PT.gapS) {
            Text(mode == .target ? "Applies to" : "Showing").font(PT.caption).foregroundStyle(.secondary)
            KitScopeMenu(mode: mode, projects: projects, choice: $choice, id: id)
            Spacer(minLength: 0)
            if let summary {
                Text(summary).font(PT.caption).foregroundStyle(look.faint.color).lineLimit(1).help(summaryHelp)
            }
            if let controls { controls }
        }
        // as high as its control: the page's own gaps are the room around it
        .frame(height: PT.hit)
        .padding(.horizontal, PT.gap).padding(.top, PT.gapXS)
    }
}

func probeScopeMenu() -> [String] {
    var out: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") { out.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")") }
    let a = "/Users/x/Code/alpha", b = "/Users/x/Code/Beta", c = "/Users/x/Code/gamma"
    let target = KitScopeMenu.entries(mode: .target, projects: [a, b, c])
    let filter = KitScopeMenu.entries(mode: .filter, projects: [a, b, c])
    // N11: where a click writes, "All" is never offered. The Agents tabs' line is the one that writes.
    let writing = KitScopeMenu.entries(mode: PolicyScopeLine.mode, projects: [a, b, c])
    check("N11: no All where a click decides where a change is written", !writing.contains(.all), "\(writing)")
    check("a target list is Everywhere, a divider, the group plate, then the projects",
          target == [.everywhere, .divider, .plate(3), .project(a), .project(b), .project(c)], "\(target)")
    check("a filter list adds All above Everywhere",
          filter == [.all, .everywhere, .divider, .plate(3), .project(a), .project(b), .project(c)], "\(filter)")
    check("no projects leaves no empty group", KitScopeMenu.entries(mode: .filter, projects: []) == [.all, .everywhere])
    check("projects go by last use, then by name, ignoring case",
          KitScopeMenu.sorted([a, b, c], recent: [c]) == [c, a, b] && KitScopeMenu.sorted([c, b, a], recent: []) == [a, b, c])
    let nine = (1...9).map { "/p/proj\($0)" }
    check("a search field shows past eight projects and not at eight",
          KitScopeMenu.entries(mode: .filter, projects: nine).contains(.search)
          && !KitScopeMenu.entries(mode: .filter, projects: Array(nine.prefix(8))).contains(.search))
    check("the search narrows the projects and keeps the count of all",
          KitScopeMenu.entries(mode: .filter, projects: nine, query: "proj3").suffix(1) == [.project("/p/proj3")]
          && KitScopeMenu.entries(mode: .filter, projects: nine, query: "proj3").contains(.plate(9)))
    check("a scope reads back from the key a list tab keeps it in",
          [KitScope.all, .everywhere, .project(a)].allSatisfy { KitScope(key: $0.key) == $0 } && KitScope(key: "stale") == .all)
    // the plugins list: a project's key keeps only that project's rows
    func row(_ name: String, project: String?) -> SystemRow {
        var r = SystemRow(label: name, state: .off, note: "")
        if let p = project { r.children = [SystemRow(label: "Project", state: .off, note: abbreviateHome(p))] }
        return r
    }
    let groups = [SystemGroup(title: "Plugins", rows: [row("g", project: nil)]),
                  SystemGroup(title: "Project plugins", rows: [row("one", project: a), row("two", project: b)]),
                  SystemGroup(title: "Project MCP servers", rows: [row("only-b", project: b)])]
    func titles(_ key: String) -> [String] {
        SystemTabView.visible(groups, tab: "plugins", hidden: [], scope: key).map { "\($0.title):\($0.rows.map(\.label).joined(separator: ","))" }
    }
    check("All keeps every section", titles("all").count == 3)
    check("Everywhere drops the project sections", titles("everywhere") == ["Plugins:g"], "\(titles("everywhere"))")
    check("a project keeps only its own rows and drops a section left empty",
          titles(KitScope.project(a).key) == ["Project plugins:one"] && titles(KitScope.project(b).key) == ["Project plugins:two", "Project MCP servers:only-b"],
          "\(titles(KitScope.project(a).key)) \(titles(KitScope.project(b).key))")
    return out
}

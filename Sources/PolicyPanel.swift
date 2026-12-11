// PolicyPanel.swift
// The Switchboard panel: the menu bar icon's popover, one tab per concern.
// The Agents tab lists every policy in the policy registry with the control its
// type asks for (switch, segmented choice, menu, slider), a scope picker for
// per-repo overrides, and a timed flip ("snooze") on any switch or choice.
//
// Layout follows conventions/visual-design.md: weight and spacing carry the
// hierarchy, one type scale, colour only where it means something (a blocked
// action, a pending flip, a changed value).

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

// ── Type and spacing, one place ─────────────────────────────────────────────

enum PT {
    // read while drawing, so they follow the size chosen in Settings (Scale.swift)
    static var title: Font   { .sb(14, weight: .semibold) }
    static var label: Font   { .sb(12.5) }
    static var caption: Font { .sb(11) }
    static var section: Font { .sb(11, weight: .semibold) }   // sentence case, so a point larger than caps needed
    static var mono: Font    { .sb(11.5, weight: .medium).monospacedDigit() }
    static var rowV: CGFloat { sc(5.5) }
    static var rowH: CGFloat { sc(12) }
    static var gap: CGFloat  { sc(12) }
    /// Wide enough for the longest label with a legacy (mouse) scrollbar showing.
    static var width: CGFloat { sw(424) }
    /// As tall as the screen allows, so the whole list usually fits unscrolled.
    static var maxHeight: CGFloat {
        let h = NSScreen.main?.visibleFrame.height ?? 800
        return max(360, min(h - 150, 980))
    }
    static var control: CGFloat { sw(160) }
    static var segment: CGFloat { sw(52) }
    static var slider: CGFloat  { sc(108) }
}

private let blockedTint = Color(nsColor: .systemRed)
private let snoozeTint = Color(nsColor: .systemTeal)
private let changedTint = Color(nsColor: .systemOrange)

// ── The panel ───────────────────────────────────────────────────────────────

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// One concern the Switchboard shows, as a tab. Adding a concern is one new
/// file (a store and a view) plus one entry in `SwitchboardConcerns.all`.
struct SwitchboardConcern: Identifiable {
    let id: String
    let title: String          // the tab label
    let subtitle: String       // the line under "Switchboard"
    let icon: String           // SF Symbol for the tab and subtitle
    let footer: String
    let footerIcon: String
    let content: AnyView
    /// Runs when the panel opens and on the footer's reload button.
    var refresh: () -> Void = {}
    /// Stays above the scrolling content, such as a search field.
    var pinned: AnyView? = nil
    /// False hides the tab, as Approvals is hidden while nothing waits.
    var isShown: () -> Bool = { true }
    /// A number on the tab label, or nil for none.
    var badge: () -> Int? = { nil }
    /// When the tab's data was last read, for the footer's age; nil where it is read live.
    var readAt: () -> Date? = { nil }
    /// What the tab's data comes from, as an SF Symbol and a few words, for the footer.
    var dependsOn: (icon: String, text: String)? = nil
}

/// The footer's facts for each tab: when its data was read and what it depends on.
/// A tab read live, or polled every few seconds, gets no age, since "just now" forever says nothing.
enum FooterFacts {
    static let dependsOn: [String: (icon: String, text: String)] = [
        "approvals": ("hand.raised", "Claude sessions"),
        "agents": ("bolt", "Claude hooks"),
        "usage": ("chart.bar", "Claude and Codex"),
        "plugins": ("folder", "~/.claude"), "rules": ("folder", "~/.claude"), "queue": ("folder", "~/.claude"),
        "ledger": ("folder", "~/.claude"), "library": ("folder", "~/.claude"),
        "system": ("desktopcomputer", "this Mac"), "runtime": ("desktopcomputer", "this Mac"),
        "controls": ("apple.logo", "macOS"),
        "home": ("wifi", "bulbs on the LAN"),
        "remote": ("terminal", "csync"),
        "notes": ("arrow.triangle.2.circlepath", "GitHub"),
        "saved": ("bookmark", "the notes folder"),
    ]

    static func decorate(_ c: SwitchboardConcern, policy: PolicyStore, lights: LightsStore) -> SwitchboardConcern {
        var c = c
        c.dependsOn = dependsOn[c.id]
        switch c.id {
        case "agents": c.readAt = { policy.loadedAt }
        case "plugins", "rules", "queue", "ledger", "library": let id = c.id; c.readAt = { policy.catalogReadAt[id] }
        case "home": c.readAt = { lights.lastScan }
        case "notes": c.readAt = { NotesSync.shared.lastSync }
        default: break
        }
        return c
    }
}

/// The registry: every concern, in tab order.
enum SwitchboardConcerns {
    /// A concern whose backing tool is not installed is left out, so a fresh
    /// Mac shows fewer tabs rather than an error.
    static func all(policy: PolicyStore, usage: UsageStore, lights: LightsStore, controls: ControlsStore) -> [SwitchboardConcern] {
        Catalog.reload = { id in
            // a row just changed what the list holds, so it is re-read however fresh it was
            DispatchQueue.main.async { if let read = catalogReaders[id] { policy.expireCatalog(id); policy.reloadCatalog(id, read) } }
        }
        let tabs = registry(policy: policy, usage: usage, lights: lights, controls: controls)
            .filter { $0.id != "agents" || Integrations.policyStore }
            .filter { $0.id != "remote" || Integrations.csync }
        // Settings lists every other tab, so it is built from the rest. Approvals
        // cannot be hidden: it is how a waiting push reaches you.
        let listed = tabs.filter { $0.id != "approvals" }.map { (id: $0.id, title: $0.title, icon: $0.icon) }
        SettingsWindow.shared.store = policy
        SettingsWindow.shared.tabs = listed
        let settings = SwitchboardConcern(id: "settings", title: Names.tab("settings"), subtitle: "Panel setup", icon: Icons.tab["settings"]!,
                                          footer: "Hidden tabs and sections are not read, so they cost nothing.", footerIcon: "eye.slash",
                                          content: AnyView(SettingsTabView(store: policy, tabs: listed)),
                                          pinned: AnyView(SearchField(text: Binding(get: { policy.queries["settings"] ?? "" },
                                                                                    set: { policy.queries["settings"] = $0 }),
                                                                      prompt: "Search tabs, sections and preview items")))
        return (tabs + [settings]).map { FooterFacts.decorate($0, policy: policy, lights: lights) }
    }

    private static func registry(policy: PolicyStore, usage: UsageStore, lights: LightsStore, controls: ControlsStore) -> [SwitchboardConcern] {
        [
            SwitchboardConcern(id: "approvals", title: Names.tab("approvals"), subtitle: "Waiting on you", icon: Icons.tab["approvals"]!,
                               footer: "Approve writes a one-time pass and wakes the session.", footerIcon: "checkmark.seal",
                               content: AnyView(SystemTabView(store: policy, source: .approvals)),
                               refresh: { policy.requestSystemRefresh() },
                               isShown: { !policy.needGroups.isEmpty },
                               badge: { policy.needsWaiting > 0 ? policy.needsWaiting : nil }),
            SwitchboardConcern(id: "agents", title: Names.tab("agents"), subtitle: "Agent permissions", icon: Icons.tab["agents"]!,
                               footer: "Applies to every session at once. Only you can change it.", footerIcon: "bolt.fill",
                               content: AnyView(AgentsTabView(store: policy)),
                               refresh: { policy.reload() }),
            SwitchboardConcern(id: "usage", title: Names.tab("usage"), subtitle: "Limits", icon: Icons.tab["usage"]!,
                               footer: "Bars mark the thresholds that act on them.", footerIcon: "line.diagonal",
                               content: AnyView(UsageTabView(usage: usage, policy: policy)),
                               refresh: { usage.reload() }),
            SwitchboardConcern(id: "system", title: Names.tab("system"), subtitle: "This Mac", icon: Icons.tab["system"]!,
                               footer: "The timer icon flips a switch for a while.", footerIcon: "timer",
                               content: AnyView(SystemTabView(store: policy)),
                               refresh: { policy.requestSystemRefresh() }),
            SwitchboardConcern(id: "home", title: Names.tab("home"), subtitle: "On the LAN", icon: Icons.tab["home"]!,
                               footer: "Talks to the bulbs directly over the LAN.", footerIcon: "wifi",
                               content: AnyView(LightsTabView(lights: lights)),
                               refresh: { lights.discover() }),
            SwitchboardConcern(id: "controls", title: Names.tab("controls"), subtitle: "Sound · screen · radios", icon: Icons.tab["controls"]!,
                               footer: "Talks to macOS directly; nothing to install.", footerIcon: "apple.logo",
                               content: AnyView(ControlsTabView(controls: controls)),
                               refresh: { controls.load(devices: true) }),
            SwitchboardConcern(id: "remote", title: Names.tab("remote"), subtitle: "Other machines", icon: Icons.tab["remote"]!,
                               footer: "Every action is a csync command, recorded in its log.", footerIcon: "terminal",
                               content: AnyView(SystemTabView(store: policy, source: .remote)),
                               refresh: { policy.requestSystemRefresh() }),
            SwitchboardConcern(id: "runtime", title: Names.tab("runtime"), subtitle: "What runs", icon: Icons.tab["runtime"]!,
                               footer: "Stop and Disable ask first; a command copies instead of opening a terminal.", footerIcon: "doc.on.doc",
                               content: AnyView(SystemTabView(store: policy, source: .catalog("runtime"))),
                               refresh: { policy.requestSystemRefresh() },
                               pinned: AnyView(SearchField(text: Binding(get: { policy.queries["runtime"] ?? "" },
                                                                         set: { policy.queries["runtime"] = $0 }),
                                                           prompt: "Search services, ports, models and jobs"))),
            SwitchboardConcern(id: "plugins", title: Names.tab("plugins"), subtitle: "Plugins · MCP", icon: Icons.tab["plugins"]!,
                               footer: "On and off apply to new sessions. MCP keys and tokens are never shown.", footerIcon: "lock",
                               content: AnyView(SystemTabView(store: policy, source: .catalog("plugins"))),
                               refresh: { policy.reloadCatalog("plugins", PluginsCatalog.groups) },
                               pinned: AnyView(ScopedSearch(store: policy, id: "plugins", prompt: "Search plugins and MCP servers"))),
            SwitchboardConcern(id: "timers", title: Names.tab("timers"), subtitle: "Countdowns", icon: Icons.tab["timers"]!,
                               footer: "A timer keeps running if the app restarts. + adds a minute.", footerIcon: "bell",
                               content: AnyView(TimersTabView(timers: TimerStore.shared))),
            SwitchboardConcern(id: "notes", title: Names.tab("notes"), subtitle: "One file each", icon: Icons.tab["notes"]!,
                               footer: "Drag the grip to reorder. Point at a note, or right-click it, to copy it.",
                               footerIcon: "doc.text",
                               content: AnyView(NotesTabView(notes: NotesStore.shared)),
                               refresh: { NotesStore.shared.loadInBackground() },
                               pinned: AnyView(NotesTop())),
            SwitchboardConcern(id: "saved", title: Names.tab("saved"), subtitle: "Links · files", icon: Icons.tab["saved"]!,
                               footer: "One file each in .saved. Point at a row to tag, copy or remove it.",
                               footerIcon: "bookmark",
                               content: AnyView(SavedTabView(saved: SavedStore.shared)),
                               refresh: { SavedStore.shared.loadInBackground() },
                               pinned: AnyView(SavedTop())),
            catalogTab(policy, id: "rules", title: Names.tab("rules"), subtitle: "Rules · hooks", icon: Icons.tab["rules"]!,
                       footer: "Problems sort first: a hook with no event, or one whose file is gone.",
                       search: "Search rules, gates and hooks", read: RulesCatalog.groups),
            catalogTab(policy, id: "queue", title: Names.tab("queue"), subtitle: "Waiting to happen", icon: Icons.tab["queue"]!,
                       footer: "Frontdesk cards, agents' unanswered asks, and what runs on a timer. Older than a day folds into one row.",
                       search: "Search cards, asks, schedules and deploys", read: QueueCatalog.groups),
            catalogTab(policy, id: "ledger", title: Names.tab("ledger"), subtitle: "Kept record", icon: Icons.tab["ledger"]!,
                       footer: "Mistakes sort by how often they recur; closed proposals fold; a checkpoint copies its /catchup line.",
                       search: "Search mistakes, proposals and checkpoints", read: LedgerCatalog.groups),
            catalogTab(policy, id: "library", title: Names.tab("library"), subtitle: "Skills · docs", icon: Icons.tab["library"]!,
                       footer: "Open a row for its details; the path copies on click.",
                       search: "Search skills, docs, personas and scripts", read: LibraryCatalog.groups),
        ]
    }

    /// A list tab on the catalog machinery: sections read off the main
    /// thread, a pinned search across all of them, rows that open and copy.
    static func catalogTab(_ policy: PolicyStore, id: String, title: String, subtitle: String, icon: String,
                           footer: String, search: String, read: @escaping () -> [SystemGroup]) -> SwitchboardConcern {
        SwitchboardConcern(id: id, title: title, subtitle: subtitle, icon: icon,
                           footer: footer, footerIcon: "doc.on.doc",
                           content: AnyView(SystemTabView(store: policy, source: .catalog(id))),
                           refresh: { policy.reloadCatalog(id, read) },
                           pinned: AnyView(SearchField(text: Binding(get: { policy.queries[id] ?? "" },
                                                                     set: { policy.queries[id] = $0 }),
                                                       prompt: search)))
    }
}

struct PolicyPanel: View {
    let concerns: [SwitchboardConcern]
    /// Feeds the Needs-you strip and decides which tabs show.
    @ObservedObject var store: PolicyStore
    /// Fixed-height rendering for snapshots, where a ScrollView would clip.
    var unbounded = false
    /// Pins a tab for snapshots; nil follows the owner's last choice.
    var forcedTab: String? = nil
    @State private var contentHeight: CGFloat = 0
    static let tabKey = "policyPanel.tab"
    @AppStorage(PolicyPanel.tabKey, store: AppDefaults.store) private var storedTab = "agents"

    /// Visible tabs in the owner's order, so a drag in Settings moves the bar at once.
    private var shown: [SwitchboardConcern] {
        let rank = Dictionary(store.tabOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return concerns.filter { $0.isShown() && !store.hiddenTabs.contains($0.id) }
            .sorted { (rank[$0.id] ?? 99) < (rank[$1.id] ?? 99) }
    }

    /// The chosen tab, or the first other one when the chosen tab is hidden,
    /// so Approvals emptying out never leaves the panel on a blank tab.
    private var current: SwitchboardConcern {
        // The Skills tab became Library > Skills.
        let id = (forcedTab ?? storedTab) == "skills" ? "library" : (forcedTab ?? storedTab)
        let tabs = shown
        // Settings opens its own window; only a snapshot still draws it in the panel
        if id == "settings" && forcedTab == nil { return tabs.first { $0.id != "approvals" && $0.id != "settings" } ?? concerns[0] }
        return tabs.first { $0.id == id } ?? tabs.first { $0.id != "approvals" } ?? concerns[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let pinned = current.pinned { pinned }
            contentArea
                // the palette floats over the content, so the panel never changes height for it
                .overlay(alignment: .top) {
                    if actions.palette != nil { PaletteView().padding(.horizontal, PT.gap).padding(.top, 4) }
                }
            Divider()
            footer
        }
        .frame(width: PT.width)
        .coordinateSpace(name: ScrollTargets.space)
    }

    @ViewBuilder private var contentArea: some View {
            if unbounded {
                current.content
            } else {
                // Sized to the content, up to the screen cap, so a short tab
                // does not leave the popover padded with space.
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        current.content.background(GeometryReader { g in
                            Color.clear.preference(key: ContentHeightKey.self, value: g.size.height)
                        })
                    }
                    // a link that lands on a row brings it into view, then the row flashes
                    .onReceive(Reveal.shared.$key) { k in
                        guard let k else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            withAnimation(Motion.slow) { proxy.scrollTo(k, anchor: .center) }
                        }
                    }
                    // the row the keyboard moved to stays in view, scrolled no further than needed
                    .onReceive(FocusScroll.shared.$key) { k in
                        guard let k else { return }
                        DispatchQueue.main.async { withAnimation(Motion.fast) { proxy.scrollTo(k) } }
                    }
                }
                .frame(height: min(max(contentHeight, 120), PT.maxHeight))
                .scrollContentFrame()
                .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Switchboard", systemImage: "slider.vertical.3").font(PT.title)
                Spacer(minLength: 8)
                Text(current.subtitle).font(PT.caption).foregroundStyle(.secondary).lineLimit(1)
                if !unbounded {
                    Button { DeskPanels.shared.pin(.tab, current.id) } label: {
                        Image(systemName: "pin.square").font(.sbIcon(12, weight: .medium))
                    }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .keyRing(keys.zone == .spaces && keys.spacePick == "hdr.pindesk", radius: 4)
                    .help("Pin \(current.title) to the desktop as a panel that stays up (⌘D)")
                }
                // pinned open: a click outside no longer closes the panel (⌘P)
                if !unbounded {
                    Button { actions.runners["panel.pinopen"]?() } label: {
                        Image(systemName: pin.on ? "pin.fill" : "pin").font(.sbIcon(12, weight: .medium))
                    }
                    .buttonStyle(.borderless).foregroundStyle(pin.on ? keyTint : .secondary)
                    .keyRing(keys.zone == .spaces && keys.spacePick == "hdr.pinopen", radius: 4)
                    .help(pin.on ? "Pinned open; click to let a click outside close it again" : "Keep the panel open until you close it (⌘P)")
                }
                // ⓘ keeps the key hints up on every tab; holding ⌘ shows them for a moment
                Button { actions.hintsPinned.toggle() } label: {
                    Image(systemName: actions.hintsPinned ? "info.circle.fill" : "info.circle").font(.sbIcon(12, weight: .medium))
                }
                .buttonStyle(.borderless).foregroundStyle(actions.hintsPinned ? keyTint : .secondary)
                .keyRing(keys.zone == .spaces && keys.spacePick == "hdr.hints", radius: 4)
                .help(actions.hintsPinned ? "Hide the key hints (hold ⌘ to see them for a moment)" : "Keep the key hints up on every tab")
                ForEach(shown.filter { Visibility.space(of: $0.id) == nil }) { c in headerButton(c) }
            }
            spaceBar
            if currentSpaceTabs.count > 1 { subTabs }
            if keys.jumping && !unbounded { jumpStrip }
            if actions.showHints { HintStrip() }
        }
        .padding(.horizontal, PT.gap)
        .padding(.vertical, 10)
    }

    @ObservedObject private var keys = PanelKeys.shared
    @ObservedObject private var pin = PanelPin.shared
    @ObservedObject private var actions = ActionRegistry.shared
    @ObservedObject private var toast = Toast.shared

    /// After ⌘⌘: each tab's letter. A letter jumps there; Escape or ⌘⌘ again stops listening.
    private var jumpStrip: some View {
        let items = shown.compactMap { c in JumpLetters.letter(for: c.id).map { (c, $0) } }
        return FlowLayout(spacing: 8) {
            ForEach(items, id: \.0.id) { c, l in
                HStack(spacing: 3) {
                    Text(String(l).uppercased()).font(.sb(10.5, weight: .bold).monospaced())
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.18)))
                    Text(c.title).font(PT.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func open(_ c: SwitchboardConcern) {
        if c.id == "settings" { SettingsWindow.shared.show(); return }
        storedTab = c.id
        Visibility.rememberTab(c.id)
        c.refresh()
    }

    /// Settings and Approvals: small icons in the header, since they are
    /// about the panel and about you, not a place among the others.
    private func headerButton(_ c: SwitchboardConcern) -> some View {
        let on = c.id == current.id
        return Button { open(c) } label: {
            HStack(spacing: 3) {
                Image(systemName: c.icon).font(.sbIcon(12, weight: on ? .semibold : .regular))
                if let n = c.badge() { TabBadge(count: n, onAccent: on) }
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
            .foregroundStyle(on ? Color.white : Color.primary.opacity(0.7))
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyRing(keys.zone == .spaces && keys.spacePick == c.id, radius: 5)
        .help(c.title + ": " + c.subtitle)
    }

    /// Spaces that have at least one visible tab, with those tabs in the owner's order.
    private var spaces: [(id: String, title: String, icon: String, tabs: [SwitchboardConcern])] {
        Visibility.spaces.compactMap { s in
            let tabs = shown.filter { s.tabs.contains($0.id) }
            return tabs.isEmpty ? nil : (s.id, s.title, s.icon, tabs)
        }
    }

    private var currentSpaceTabs: [SwitchboardConcern] {
        spaces.first { $0.id == Visibility.space(of: current.id) }?.tabs ?? []
    }

    // A drawn bar: the native segmented control drops a label's icon on macOS.
    private var spaceBar: some View {
        HStack(spacing: 2) {
            ForEach(spaces, id: \.id) { s in
                let on = s.id == Visibility.space(of: current.id)
                let badge = s.tabs.compactMap { $0.badge() }.reduce(0, +)
                Button {
                    let last = Visibility.lastTab(in: s.id)
                    open(s.tabs.first { $0.id == last } ?? s.tabs[0])
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: s.icon).font(.sbIcon(10.5))
                        Text(s.title).font(.sb(11.5, weight: on ? .semibold : .regular)).lineLimit(1)
                        if badge > 0 { TabBadge(count: badge, onAccent: on) }
                        else if let l = s.tabs.compactMap({ store.problemLevels[$0.id] }).max() { ProblemMark(level: l, onAccent: on) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.accentColor : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyRing(keys.zone == .spaces && keys.spacePick == s.id, radius: 5)
                .help(s.tabs.map(\.title).joined(separator: ", "))
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
        // scrolling over the spaces moves between them, each opening on its last-used tab
        .scrollSteps("panel.spaces") { by in
            let ids = spaces.map(\.id)
            // from Settings or Approvals, which sit outside the spaces, forward enters the first and back the last
            let next = Visibility.space(of: current.id).flatMap { stepped(ids, from: $0, by: by) }
                ?? (Visibility.space(of: current.id) == nil ? (by > 0 ? ids.first : ids.last) : nil)
            guard let next, let s = spaces.first(where: { $0.id == next }) else { return }
            let last = Visibility.lastTab(in: s.id)
            open(s.tabs.first { $0.id == last } ?? s.tabs[0])
        }
    }

    /// The chosen space's tabs, each with its own icon, the current one filled.
    private var subTabs: some View {
        SubTabStrip(items: currentSpaceTabs.map { c in
                        SubTabItem(id: c.id, title: c.title, icon: c.icon, help: c.subtitle,
                                   badge: c.badge(), problem: store.problemLevels[c.id])
                    },
                    selected: current.id, ringed: keys.zone == .tabs) { id in
            if let c = currentSpaceTabs.first(where: { $0.id == id }) { open(c) }
        }
        .padding(.horizontal, 2)
        // scrolling over the tab row moves along it, on its own, without changing space
        .scrollSteps("panel.tabs") { by in
            let tabs = currentSpaceTabs.map(\.id)
            guard let next = stepped(tabs, from: current.id, by: by), let c = currentSpaceTabs.first(where: { $0.id == next }) else { return }
            open(c)
        }
    }

    @State private var busySince: Date?
    private var tabBusy: Bool {
        let readsMachine = current.id == "system" || current.id == "remote" || SystemTabView.groupHome.values.contains(current.id)
        return store.catalogReading.contains(current.id) || (readsMachine && store.systemRefreshing)
    }

    /// The build's id from Info.plist (26-Dec-11_14-52), or the commit for a build made before the stamp.
    static let buildStamp: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["SBBuildStamp"] as? String ?? info["CFBundleVersion"] as? String ?? "dev"
    }()
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

    /// "⏱ Read 2m ago · 📁 ~/.claude": when the tab's data was read and what it comes from.
    /// Either half is left out when the tab has nothing true to put there.
    /// The age is redrawn by the panel's 30-second ticker, which runs only while the panel is open.
    private var restingFacts: some View {
        HStack(spacing: 5) {
            if let d = current.readAt() {
                Image(systemName: "stopwatch").font(.sbIcon(9))
                Text("Read " + age(d)).monospacedDigit()
                    .help(d.formatted(date: .abbreviated, time: .shortened))
            }
            if let dep = current.dependsOn {
                if current.readAt() != nil { Text("·").foregroundStyle(.tertiary) }
                Image(systemName: dep.icon).font(.sbIcon(9))
                Text(dep.text)
            }
        }
        .font(PT.caption).foregroundStyle(.secondary).lineLimit(1)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let t = toast.text {
                // what a key just did, briefly, in place of the resting line
                Text(t).font(PT.caption).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            } else if actions.showHints {
                // the tab's own explanation lives behind the (i), beside the key hints
                Image(systemName: current.footerIcon).font(.sbIcon(9)).foregroundStyle(.secondary)
                Text(current.footer).font(PT.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                restingFacts
            }
            Spacer(minLength: 4)
            // A Machine read can take a minute; the spinner says the click was heard.
            if let since = busySince { PendingMark(since: since, help: "Reading") }
            // which build is running, so a report or a phone call can name it
            Text(Self.buildStamp).font(PT.caption).monospacedDigit().foregroundStyle(.tertiary)
                .help("Build \(Self.buildStamp), version \(Self.version)")
            Button { store.expireCatalog(current.id); current.refresh() } label: {
                Image(systemName: "arrow.clockwise").font(.sbIcon(11))
            }
            .buttonStyle(.borderless)
            .help("Reload this tab")
        }
        .padding(.horizontal, PT.gap)
        .padding(.vertical, 8)
        .onChange(of: tabBusy) { busy in busySince = busy ? Date() : nil }
    }
}

// ── The Agents concern: the policy store, with its scope picker ────────────

struct AgentsTabView: View {
    @ObservedObject var store: PolicyStore

    var body: some View {
        VStack(alignment: .leading, spacing: PT.gap) {
            HStack(spacing: 6) {
                Text("Applies to").font(PT.caption).foregroundStyle(.secondary)
                scopeMenu
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            // A write's refusal shows on its own row; this line is only for the
            // store itself failing to load.
            if let e = store.error {
                ReadingStatus(state: store.items.isEmpty ? .failed(e) : .stale(store.loadedAt ?? store.now, e),
                              retry: { store.reload() })
                    .padding(.horizontal, 4)
            }
            if store.scopeIsProject, case .project(let root) = store.scope {
                Text("Overrides for \((root as NSString).lastPathComponent)")
                    .help("A row with no override follows Everywhere")
                    .font(PT.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            // Rows read for another scope are not shown as this one's while the read runs.
            if store.error == nil && (store.loadedScope != store.scope || (store.loading && store.items.isEmpty)) {
                ReadingStatus(state: .loading).padding(.horizontal, 4)
            } else if store.error == nil && store.scopeIsProject && store.visibleItems.isEmpty {
                Text("Nothing here can be overridden per repository.")
                    .font(PT.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            // Usage settings (the *_pct thresholds and the per-window watch
            // switches) live on the Usage tab, next to the bars they act on.
            ForEach(store.loadedScope == store.scope ? store.groups : [], id: \.name) { g in
                let items = g.items.filter { !PolicyItem.isUsageLimit($0) }
                if !items.isEmpty { PolicyGroupView(name: g.name, items: items, store: store) }
            }
            // Machine groups that moved here (Context). They are machine-wide, so
            // they show under Everywhere only, never as a project override.
            if !store.scopeIsProject {
                ForEach(store.systemGroups.filter { SystemTabView.groupHome[$0.title] == "agents" }) { g in
                    VStack(alignment: .leading, spacing: 5) {
                        GroupHeader(name: g.title)
                        if let st = g.status { ReadingStatus(state: st, retry: { store.requestSystemRefresh() }).padding(.horizontal, 4) }
                        Card {
                            ForEach(Array(g.rows.enumerated()), id: \.element.id) { i, row in
                                if i > 0 { Divider().padding(.leading, PT.rowH) }
                                SystemRowView(row: row, store: store)
                            }
                        }
                    }
                }
            }
        }
        .padding(PT.gap)
    }

    @State private var showScopes = false

    // A list, not a native menu: menus cannot draw a two-line item or hold a
    // button inside an item, and each project row wants both.
    private var scopeMenu: some View {
        Button { showScopes.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: store.scopeIsProject ? "folder" : "globe")
                Text(store.scope.title)
                Image(systemName: "chevron.down").font(.sbIcon(8, weight: .semibold))
            }
            .font(PT.caption)
        }
        .buttonStyle(.borderless)
        .help("Where a change applies: everywhere, or one repository's override")
        .popover(isPresented: $showScopes, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(store.scopes, id: \.self) { s in ScopeRow(scope: s, selected: s == store.scope) {
                    store.scope = s
                    store.reload()
                    showScopes = false
                } }
            }
            .padding(6)
            .frame(width: sw(300))
        }
    }
}

/// One scope in the picker: name over its dimmed path, with a folder button.
private struct ScopeRow: View {
    let scope: PolicyScope
    let selected: Bool
    let pick: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if selected { Image(systemName: "checkmark").font(.sbIcon(10, weight: .semibold)) }
                else { Color.clear }
            }
            .frame(width: si(12), height: si(12))
            .foregroundStyle(Color.accentColor)
            Image(systemName: isGlobal ? "globe" : "folder.fill")
                .font(.sbIcon(12))
                .foregroundStyle(isGlobal ? Color.secondary : Color.accentColor.opacity(0.8))
            VStack(alignment: .leading, spacing: 1) {
                Text(scope.title).font(PT.label).lineLimit(1)
                Text(subtitle).font(.sb(10.5)).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if case .project(let root) = scope {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: root)) } label: {
                    Image(systemName: "arrow.up.forward.app").font(.sbIcon(11))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Open \(abbreviateHome(root)) in Finder")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.primary.opacity(0.08) : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: pick)
    }

    private var isGlobal: Bool { if case .global = scope { return true }; return false }
    private var subtitle: String {
        switch scope {
        case .global: return "All projects, unless one overrides"
        case .project(let root): return abbreviateHome(root)
        }
    }
}

// ── The Machine concern: the bar's system switches ─────────────────────────

struct SystemTabView: View {
    @ObservedObject var store: PolicyStore
    /// Which of the store's group lists this tab draws with the shared rows.
    enum Source: Equatable { case machine, remote, approvals, catalog(String) }
    var source: Source = .machine

    /// Machine groups that live on another tab now, by that tab's id. The
    /// snapshot still builds them; only where they are drawn changes.
    static let groupHome: [String: String] = Visibility.groupTab.filter { $0.value != "system" }

    private var groups: [SystemGroup] {
        switch source {
        case .machine: return store.systemGroups.filter { SystemTabView.groupHome[$0.title] == nil }
        case .remote: return store.remoteGroups
        case .approvals: return store.needGroups
        case .catalog(let id):
            let q = store.queries[id] ?? ""
            let moved = store.systemGroups.filter { SystemTabView.groupHome[$0.title] == id }
            // Sections titled "Project …" apply in one repo; the scope filter picks them in or out.
            let scoped = (moved + (store.catalogs[id] ?? [])).filter { g in
                if store.hiddenSections.contains(id + "::" + g.title) { return false }
                switch store.queries[id + "::scope"] ?? "all" {
                case "everywhere": return !g.title.hasPrefix("Project")
                case "project": return g.title.hasPrefix("Project")
                default: return true
                }
            }
            let all = Catalog.filter(scoped, q)
            return q.isEmpty ? all.map { Catalog.preview($0, tab: id, store: store) } : all
        }
    }

    private var retryable: Bool {
        switch source {
        case .machine, .remote: return true
        default: return false
        }
    }

    /// Words for an empty tab: nothing waiting, no search match, or still reading.
    @ViewBuilder private var emptyLine: some View {
        switch source {
        case .approvals:
            Text("Nothing is waiting on you.").font(PT.caption).foregroundStyle(.secondary)
        case .catalog(let id) where (store.queries[id] ?? "").isEmpty && !(store.catalogs[id] ?? []).isEmpty
            && (store.catalogs[id] ?? []).allSatisfy({ store.hiddenSections.contains(id + "::" + $0.title) }):
            Text("All sections are hidden in Settings.").font(PT.caption).foregroundStyle(.secondary)
        case .catalog(let id) where store.catalogs[id] != nil || !(store.queries[id] ?? "").isEmpty:
            Text("Nothing matches \u{201C}\(store.queries[id] ?? "")\u{201D}.").font(PT.caption).foregroundStyle(.secondary)
        default:
            ReadingStatus(state: .loading)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PT.gap) {
            if groups.isEmpty { emptyLine.padding(.horizontal, 4) }
            // the Session group shows at once, so the tab is never empty while the first read runs
            else if case .machine = source, !store.systemReadOnce { ReadingStatus(state: .loading).padding(.horizontal, 4) }
            ForEach(groups) { g in
                VStack(alignment: .leading, spacing: 5) {
                    GroupHeader(name: g.title)
                    if let st = g.status {
                        // Machine and Remote groups re-read through the snapshot; a list tab's own sections have no retry here.
                        ReadingStatus(state: st, retry: retryable ? { store.requestSystemRefresh() } : nil).padding(.horizontal, 4)
                    }
                    if !g.rows.isEmpty {
                        Card {
                            ForEach(Array(g.rows.enumerated()), id: \.element.id) { i, row in
                                if i > 0 { Divider().padding(.leading, PT.rowH) }
                                SystemRowView(row: row, store: store)
                            }
                        }
                    }
                }
            }
        }
        .padding(PT.gap)
    }
}

// ── One group: a tracked header over a rounded card of rows ────────────────

private struct PolicyGroupView: View {
    let name: String
    let items: [PolicyItem]
    @ObservedObject var store: PolicyStore

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: name)
            Card {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Divider().padding(.leading, PT.rowH) }
                    PolicyRowView(item: item, store: store)
                }
            }
        }
    }
}

// ── Shared chrome: the tracked group label and the rounded card ────────────

/// The round count on a tab label, in the Needs-you yellow so it reads as
/// "waiting on you" on any tab, selected or not.
struct TabBadge: View {
    let count: Int
    var onAccent = false

    var body: some View {
        Text("\(count)")
            .font(.sb(9.5, weight: .bold).monospacedDigit())
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, count > 9 ? 4 : 0)
            .frame(minWidth: si(15), minHeight: si(15))
            .background(Capsule().fill(Color(nsColor: menuYellow)))
            .overlay(Capsule().strokeBorder(onAccent ? Color.white.opacity(0.7) : .clear, lineWidth: 1))
            .help("\(count) waiting on you")
    }
}

/// The dot beside a space or tab showing something wrong: red for an error,
/// orange for a warning, the colours the badges use.
struct ProblemMark: View {
    var level: ProblemLevel = .error
    var onAccent = false

    var body: some View {
        Circle().fill(level.tint)
            .frame(width: si(7), height: si(7))
            .overlay(Circle().strokeBorder(onAccent ? Color.white.opacity(0.8) : .clear, lineWidth: 1))
            .help(level == .error ? "Something here is broken" : "Something here could use a look")
    }
}

extension ProblemLevel {
    var color: NSColor { self == .error ? menuRed : .systemOrange }
    var tint: Color { Color(nsColor: color) }
    /// A different shape per level as well as a colour, so the two read apart without colour.
    var icon: String { self == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill" }
}

struct GroupHeader: View {
    let name: String
    var body: some View {
        HStack(spacing: 5) {
            if let icon = Icons.section[name] {
                Image(systemName: icon).font(.sbIcon(9.5, weight: .semibold))
            }
            Text(name).font(PT.section)
        }
        .foregroundStyle(.secondary)
        .padding(.leading, 4)
    }

}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }
}

// ── A system row: the dropdown Switchboard's row, as a panel row ───────────

struct SystemRowView: View {
    let row: SystemRow
    @ObservedObject var store: PolicyStore
    @Environment(\.panelSpace) private var panelSpace
    /// A flip asked for and not yet seen by the next probe.
    @State private var pendingFlip: PendingChange<Bool>?
    @State private var failure: String?
    @State private var expanded: Bool
    @State private var hovering = false
    /// The row button still working, and since when.
    @State private var busyButton: String?
    @State private var busySince = Date()
    @State private var copiedButton: String?
    /// An ask button waiting for its line of text.
    @State private var asking: RowButton?
    @State private var askDraft = ""
    @FocusState private var askFocused: Bool
    var indent: CGFloat = 0

    init(row: SystemRow, store: PolicyStore, indent: CGFloat = 0) {
        self.row = row
        self.store = store
        self.indent = indent
        // Headless --expand opens the top rows only, so nested lists stay folded.
        _expanded = State(initialValue: (SystemRowView.startExpanded && indent == 0) || row.startsOpen)
    }

    /// Headless renders set this (--expand) so opened rows can be checked.
    static var startExpanded = false

    private var opens: Bool { !row.children.isEmpty }

    /// What a click on a row that does not open does: its menu, its one copy, or its labelled action.
    private var clickAction: (() -> Void)? {
        if let menu = row.menu { return { menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) } }
        // A row whose one action is a copy (a file path) copies anywhere it is clicked.
        if row.buttons.count == 1, case .copy = row.buttons[0].kind { return { press(row.buttons[0]) } }
        // So does a row whose one action is a labelled button ("Show all").
        if row.buttonLabel != nil, row.buttons.isEmpty, let a = row.action { return a }
        return nil
    }

    /// The same row by keyboard. Return falls back to the row's first button when a click does nothing.
    private var keyActions: RowKeyActions {
        var k = RowKeyActions()
        if opens {
            k.isOpen = { expanded }
            k.setOpen = { o in withAnimation(Motion.slow) { expanded = o } }
        } else {
            k.primary = clickAction ?? row.buttons.first.map { b in { press(b) } }
        }
        if row.isSwitch, row.enabled { k.toggle = { flip(to: !(pendingFlip?.target ?? row.isOn)) } }
        if let choose = row.onChoose, let ch = row.choices, !ch.isEmpty {
            k.step = { by in choose(min(ch.count - 1, max(0, row.selected + by))) }
        }
        // a request's Approve and Deny, by key, only once its details are open
        if let yes = row.buttons.first(where: { $0.label == "Approve" }) { k.confirm = { if expanded || !opens { press(yes) } } }
        if let no = row.buttons.first(where: { $0.label == "Deny" || $0.label == "Cancel" }) { k.deny = { if expanded || !opens { press(no) } } }
        return k
    }
    /// A row that only shows text (an opened item's details): its words can be
    /// selected and copied like a web page. Rows a click acts on stay clickable.
    private var readOnly: Bool {
        !opens && row.menu == nil && row.action == nil && row.buttons.isEmpty && !row.isSwitch && row.timerKey == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            mainLine
                .background(hovering && (opens || row.menu != nil) ? Color.primary.opacity(0.05) : .clear)
                .onHover { hovering = $0 }
                // The whole row is the target for a row that opens something;
                // the small chevron alone was too hard to hit.
                .onTapGesture {
                    if opens { withAnimation(Motion.slow) { expanded.toggle() } }
                    else { clickAction?() }
                }
                // the keyboard does what the mouse does: Return clicks, Space flips, arrows open or step
                .keyRow("sys-" + (row.key ?? row.label) + "-\(Int(indent))", keyActions)
            if let b = asking, case .ask(let placeholder, _) = b.kind {
                HStack(spacing: 6) {
                    TextField(placeholder, text: $askDraft)
                        .textFieldStyle(.plain).font(PT.label)
                        .focused($askFocused)
                        .inputBox(focused: askFocused)
                        .onSubmit { submitAsk(b) }
                        // Escape lets go of the keyboard and keeps what was typed; Cancel closes it
                        .onExitCommand { askFocused = false }
                    Button("Cancel") { asking = nil }.sbControlSize(.small)
                }
                .padding(.leading, PT.rowH + indent).padding(.trailing, PT.rowH).padding(.bottom, PT.rowV + 2)
            }
            if opens && expanded {
                VStack(spacing: 0) {
                    ForEach(row.children) { child in
                        Divider().padding(.leading, PT.rowH + indent + 14)
                        AnyView(SystemRowView(row: child, store: store, indent: indent + 14))
                    }
                }
                .background(Color.primary.opacity(0.025))
            }
            if let f = failure {
                RowFailure(message: f, retry: row.isSwitch ? { flip(to: !row.isOn) } : nil,
                           dismiss: { failure = nil })
                    .padding(.leading, indent)
            }
        }
        .revealFlash(row.key)
        .id(row.key ?? row.label)
        // A switch reports nothing back; the next probe showing it in the asked
        // position is the confirmation.
        .onChange(of: row.isOn) { now in
            if pendingFlip?.target == now { pendingFlip = nil; failure = nil }
        }
    }

    private func flip(to on: Bool) {
        let p = PendingChange(target: on, since: Date())
        pendingFlip = p
        failure = nil
        row.action?()
        // Past the grace time, the verdict is a snapshot started after it, however
        // long that takes: a slow helper is not a switch that failed.
        let id = row.id, label = row.label
        DispatchQueue.main.asyncAfter(deadline: .now() + Pending.giveUpAfter) {
            guard pendingFlip == p else { return }
            store.afterFreshSnapshot {
                guard pendingFlip == p else { return }
                pendingFlip = nil
                let now = store.systemRowIsOn(id)
                if now == on { failure = nil; return }
                failure = "\(label) did not turn \(on ? "on" : "off")." + (now.map { " It is still \($0 ? "on" : "off")." } ?? "")
                dwarn("switch did not confirm: \(label) -> \(on ? "on" : "off")")
            }
        }
    }

    private var mainLine: some View {
        HStack(alignment: .center, spacing: 8) {
            if let icon = row.icon {
                Image(systemName: icon).font(.sbIcon(11)).foregroundStyle(.secondary).frame(width: si(16))
            }
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if row.labelIsName { Text(row.label).nameFit(row.label) }
                    else { Text(row.label).fixedSize(horizontal: false, vertical: true) }
                }
                .font(PT.label)
                .strikethrough(row.struck)
                .foregroundStyle(row.struck ? .secondary : row.enabled || !row.isSwitch ? .primary : .secondary)
                .selectable(readOnly)
                if let t = row.timer, let key = row.timerKey {
                    HStack(spacing: 4) {
                        Text("→ \(t.restoreOn ? "On" : "Off") in \(countdown(to: t.until, now: store.now))")
                            .lineLimit(1)
                        Button { store.cancelSystemTimer(key) } label: {
                            Image(systemName: "xmark.circle.fill").font(.sbIcon(10))
                        }
                        .buttonStyle(.borderless)
                        .help("Cancel the timer and keep the current state")
                    }
                    .font(PT.caption).foregroundStyle(snoozeTint)
                } else if !row.note.isEmpty {
                    Text(row.note).font(PT.caption).foregroundStyle(.secondary)
                        .lineLimit(row.noteLines == 0 ? nil : row.noteLines).fixedSize(horizontal: false, vertical: true)
                        .selectable(readOnly)
                }
            }
            .opacity(row.struck ? 0.55 : 1)
            Spacer(minLength: 6)
            if let p = pendingFlip { PendingMark(since: p.since) }
            else if busyButton != nil { PendingMark(since: busySince) }
            else if let key = row.timerKey { timerMenu(key).frame(width: si(18)) }
            // Fixed size: long wrapping text beside them must never squeeze a button out.
            HStack(spacing: 8) {
                ForEach(row.buttons.indices, id: \.self) { i in rowButton(row.buttons[i]) }
            }
            .fixedSize()
            if let link = row.link, let url = URL(string: link) {
                Button { openLink(url) } label: {
                    Image(systemName: "arrow.up.right.square").font(.sbIcon(12))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(TranscriptWindow.isHub(url) ? "Open \(link) in Switchboard's window. Middle-click for the browser." : "Open \(link)")
                .onMiddleClick("link-" + (row.key ?? row.label), space: panelSpace) { NSWorkspace.shared.open(url) }
            }
            control.frame(minWidth: row.showsBadge ? 44 : 0, alignment: .trailing)
        }
        .padding(.leading, PT.rowH + indent)
        .padding(.trailing, PT.rowH)
        .padding(.vertical, PT.rowV)
        .contentShape(Rectangle())
        .help(row.tip)
    }

    // ── Row buttons ──

    /// A row button is an icon by default, like the timer beside it; its name
    /// moves to the tooltip. One table so a new button cannot come out as text
    /// by accident; a button that sets `words` draws its word beside the icon on purpose.
    static func symbol(for label: String) -> String {
        switch label {
        case "Copy": return "doc.on.doc"
        case "All": return "chevron.down"
        case "Fewer": return "chevron.up"
        case "Transcript": return "text.bubble"
        case "Start": return "play.fill"
        case "Stop": return "stop.fill"
        case "Open": return "doc.text"
        case "Reap": return "trash"
        case "Load": return "arrow.down.circle"
        case "Unload": return "eject"
        case "Wake": return "power"
        case "Forget": return "minus.circle"
        case "Add…": return "plus.circle"
        case "Re-arm", "Lift": return "checkmark.shield"
        case "Fix": return "wrench.and.screwdriver"
        case "Screenshot": return "camera"
        case "Shell": return "terminal"
        case "Teardown": return "xmark.circle"
        case "Invite": return "person.badge.plus"
        case "Finder": return "folder"
        case "Terminal": return "apple.terminal"
        case "Editor": return "chevron.left.forwardslash.chevron.right"
        case "Fetch": return "arrow.triangle.2.circlepath"
        case "Prune": return "scissors"
        case "Eject": return "eject.fill"
        case "Disk Utility": return "internaldrive"
        case "Kill": return "xmark.octagon"
        case "Disable": return "nosign"
        case "Enable": return "checkmark.circle"
        case "Cancel": return "xmark.circle"
        case "Approve": return "checkmark.seal.fill"
        default: return "circle"
        }
    }

    private func iconButton(_ symbol: String, tip: String, tint: Color? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.sbIcon(12)).frame(width: si(18), height: si(16))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
        .help(tip)
    }

    @ViewBuilder private func rowButton(_ b: RowButton) -> some View {
        if case .menu(let items) = b.kind {
            Menu {
                ForEach(items.indices, id: \.self) { i in
                    if let work = items[i].run {
                        Button(items[i].title) { runWork(b, items[i].title, work) }
                    } else {
                        Divider()
                    }
                }
            } label: {
                Image(systemName: b.icon ?? "ellipsis.circle").font(.sbIcon(12)).frame(width: si(18), height: si(16))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .foregroundStyle(.secondary)
            .disabled(busyButton != nil)
            .help(b.help.isEmpty ? b.label : b.help)
        } else {
            plainRowButton(b)
        }
    }

    @ViewBuilder private func plainRowButton(_ b: RowButton) -> some View {
        let copied = copiedButton == b.label
        let symbol = copied ? "checkmark" : (b.icon ?? Self.symbol(for: b.label))
        let tip = copied ? (b.doneTip ?? "Copied") : (b.help.isEmpty ? b.label : "\(b.label): \(b.help)")
        if b.words {
            Button { press(b) } label: {
                Label(b.label, systemImage: symbol).labelStyle(.titleAndIcon).font(.sb(11))
            }
            .sbControlSize(.small).help(tip).disabled(busyButton != nil)
        } else {
            iconButton(symbol, tip: tip, tint: copied ? Color(nsColor: .systemGreen) : nil) { press(b) }
                .disabled(busyButton != nil)
        }
    }

    private func press(_ b: RowButton) {
        failure = nil
        switch b.kind {
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copiedButton = b.label
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if copiedButton == b.label { copiedButton = nil }
            }
        case .ask:
            askDraft = ""
            asking = b
            // A menu bar app only takes keystrokes once it is the active app.
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { askFocused = true }
        case .menu:
            break
        case .run(let work):
            if let question = b.confirm {
                let a = NSAlert()
                a.messageText = question
                a.alertStyle = .warning
                a.addButton(withTitle: b.label)
                a.addButton(withTitle: "Cancel")
                NSApp.activate(ignoringOtherApps: true)
                guard a.runModal() == .alertFirstButtonReturn else { return }
            }
            runWork(b, b.doing ?? "\(b.label.lowercased()) \(row.label)", work)
        }
    }

    /// Run one action off the main thread with the row's spinner, and turn
    /// what it reports into the row's failure line.
    private func runWork(_ b: RowButton, _ doing: String, _ work: @escaping () -> String?) {
        failure = nil
        busyButton = b.label
        busySince = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let err = work()
            DispatchQueue.main.async {
                busyButton = nil
                if let err = err {
                    failure = "Couldn't \(doing): \(err)"
                    dwarn("row button failed: \(doing): \(err)")
                } else if b.doneTip != nil {
                    copiedButton = b.label
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if copiedButton == b.label { copiedButton = nil }
                    }
                }
            }
        }
    }

    private func submitAsk(_ b: RowButton) {
        guard case .ask(_, let work) = b.kind else { return }
        let text = askDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        asking = nil
        failure = nil
        busyButton = b.label
        busySince = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let err = work(text)
            DispatchQueue.main.async {
                busyButton = nil
                if let err = err {
                    failure = "Couldn't \(b.doing ?? b.label.lowercased()): \(err)"
                    dwarn("row ask failed: \(b.label) \(text): \(err)")
                } else {
                    copiedButton = b.label
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        if copiedButton == b.label { copiedButton = nil }
                    }
                }
            }
        }
    }

    // ── Timers: flip now, flip back later ──

    private func timerMenu(_ key: String) -> some View {
        let active = row.timer != nil
        // While a timer runs the switch shows the temporary state; the title says where it goes back to.
        let title = active ? "Change when it turns back \(row.timer!.restoreOn ? "on" : "off")"
                           : "\(row.isOn ? "Off" : "On") until…"
        return WhenButton(title: title, presets: WhenPreset.short,
                          extra: active ? [("End now", { store.endSystemTimerNow(key) }),
                                           ("Cancel the timer", { store.cancelSystemTimer(key) })] : [],
                          initial: row.timer?.until,
                          onPick: { d, _ in store.startSystemTimer(key, d) }) {
            Image(systemName: active ? "timer.circle.fill" : "timer")
                .font(.sbIcon(11))
                .foregroundStyle(active ? AnyShapeStyle(snoozeTint) : AnyShapeStyle(.tertiary))
        }
        .fixedSize()
        .help(row.isOn ? "Turn this off for a while" : "Turn this on for a while")
    }


    @ViewBuilder private var control: some View {
        if opens {
            HStack(spacing: 4) {
                if row.showsBadge { StateBadge(state: row.state) }
                Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
        } else if let label = row.buttonLabel, let action = row.action {
            iconButton(Self.symbol(for: label), tip: "\(label): \(row.tip)", action: action)
        } else if let choices = row.choices {
            // Up to three words sit side by side; more than that is a menu, as a policy's choices are.
            let pick = Binding(get: { row.selected }, set: { row.onChoose?($0) })
            if choices.count <= PolicyItem.maxSegments {
                Picker("", selection: pick) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { i, c in Text(c).tag(i) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .sbControlSize(.small)
                .fixedSize()
                .disabled(!row.enabled)
            } else {
                Picker("", selection: pick) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { i, c in Text(c).tag(i) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .sbControlSize(.small)
                .fixedSize()
                .disabled(!row.enabled)
            }
        } else if row.isSwitch {
            let shown = pendingFlip?.target ?? row.isOn
            HStack(spacing: 8) {
                SwitchWord(on: shown)
                Toggle("", isOn: Binding(get: { shown }, set: { flip(to: $0) }))
                    .toggleStyle(.switch)
                    .sbControlSize(.small)
                    .labelsHidden()
                    .disabled(!row.enabled)
                    .allowsHitTesting(pendingFlip == nil)
            }
        } else if let menu = row.menu {
            // The dropdown's own drill-down menu, popped where the click was.
            Button {
                menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            } label: {
                HStack(spacing: 4) {
                    StateBadge(state: row.state)
                    Image(systemName: "chevron.down").font(.sbIcon(9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        } else if let action = row.action, row.enabled {
            Button(action: action) { StateBadge(state: row.state) }
                .buttonStyle(.plain)
        } else if row.showsBadge {
            StateBadge(state: row.state)
        }
    }
}

/// The dropdown's pill: filled and tinted when engaged, hollow when not.
private struct StateBadge: View {
    let state: SystemRow.State

    private var text: String {
        switch state {
        case .on: return "on"
        case .off: return "off"
        case .count(let n, _): return "\(n)"
        case .ok: return "ok"
        }
    }
    private var tint: NSColor? {
        switch state {
        case .on(let c), .count(_, let c): return c
        case .off, .ok: return nil
        }
    }

    var body: some View {
        let label = Text(text).font(.sb(10, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 7).padding(.vertical, 1.5)
        if let t = tint {
            label.foregroundStyle(Color(nsColor: t))
                .background(Capsule().fill(Color(nsColor: t).opacity(0.18)))
        } else {
            label.foregroundStyle(.secondary)
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.2)))
        }
    }
}

/// The small word beside every switch: "On" or "Off", or "Allowed" or "Blocked" for a permission, a block tinted red.
struct SwitchWord: View {
    let on: Bool
    var permission = false

    var body: some View {
        Text(permission ? (on ? "Allowed" : "Blocked") : (on ? "On" : "Off"))
            .font(PT.caption)
            .foregroundStyle(on || !permission ? AnyShapeStyle(.secondary) : AnyShapeStyle(blockedTint))
    }
}

// ── One row: label and state on the left, the control on the right ─────────

struct PolicyRowView: View {
    let item: PolicyItem
    @ObservedObject var store: PolicyStore
    @State private var draft: Double = 0
    @State private var dragging = false

    private var pendingChange: PendingChange<PolicyValue?>? { store.pending[item.key] }
    /// What the row shows: the value just asked for while it is being saved,
    /// otherwise the stored one.
    private var shown: PolicyValue { (pendingChange?.target ?? nil) ?? item.value }

    var body: some View {
        // Space flips a switch, ← and → step a choice or a slider, as the mouse would
        rowBody.keyRow("pol-" + item.key, keyActions)
    }

    private var keyActions: RowKeyActions {
        var k = RowKeyActions()
        switch item.kind {
        case .toggle(let on, let off):
            k.toggle = { store.set(item, .text(shown == .text(on) ? off : on)) }
            k.primary = k.toggle
        case .segmented(let opts), .menu(let opts):
            k.step = { by in
                let i = opts.firstIndex(of: shown.cli) ?? 0
                store.set(item, .text(opts[min(opts.count - 1, max(0, i + by))]))
            }
        case .slider(let lo, let hi, let step, _):
            k.step = { by in
                let notch = max(step, ((hi - lo) / 20).rounded())
                store.set(item, .number(min(hi, max(lo, numeric(shown) + Double(by) * notch))))
            }
        }
        return k
    }

    private var rowBody: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(item.label).font(PT.label).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        if !item.isDefault {
                            Circle().fill(changedTint).frame(width: si(5), height: si(5))
                                .help("Changed from the default (\(item.defaultValue.cli))")
                        }
                    }
                    caption
                }
                Spacer(minLength: 6)
                // Fixed columns: the clock and the control line up down the whole
                // panel whatever each control's own width is. While a change is
                // saving, the clock's slot holds the pending mark instead.
                Group {
                    if let p = pendingChange { PendingMark(since: p.since) }
                    else if !clockInCaption { snoozeMenu }
                }
                .frame(width: si(18), alignment: .center)
                control
                    .allowsHitTesting(pendingChange == nil)
                    .frame(width: PT.control, alignment: .trailing)
            }
            .padding(.horizontal, PT.rowH)
            .padding(.vertical, PT.rowV)
            if let f = store.failures[item.key] {
                RowFailure(message: f, retry: { store.retry(item.key) },
                           dismiss: { store.failures[item.key] = nil })
            }
        }
        .contentShape(Rectangle())
        .help(item.help)
    }

    // What sits under the label: a pending flip, an override, or nothing.
    @ViewBuilder private var caption: some View {
        if let z = item.snooze, !z.expired {
            HStack(spacing: 4) {
                Text("→ \(word(z.then)) in \(countdown(to: z.until, now: store.now))")
                    .lineLimit(1)
                Button { store.cancelSnooze(item) } label: {
                    Image(systemName: "xmark.circle.fill").font(.sbIcon(10))
                }
                .buttonStyle(.borderless)
                .help("Cancel the timed change and keep the current value")
            }
            .font(PT.caption).foregroundStyle(snoozeTint)
        } else if store.scopeIsProject {
            if item.source == "project" {
                resettable("Everywhere is \(word(item.globalValue ?? item.defaultValue))")
            } else {
                Text("Follows Everywhere").font(PT.caption).foregroundStyle(.tertiary)
            }
        } else if store.hasOwnValue(item) && !item.isDefault {
            resettable("Default is \(word(item.defaultValue))")
        }
    }

    /// The second line under a changed value: what the default is, undo, then the timed change,
    /// all in the idle clock's grey so the line reads as one quiet aside.
    private func resettable(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).font(PT.caption)
            Button { store.reset(item) } label: {
                Image(systemName: "arrow.uturn.backward").font(.sbIcon(9, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .help(store.scopeIsProject ? "Remove this repo's override" : "Back to the default")
            if pendingChange == nil { snoozeMenu }
        }
        .foregroundStyle(.tertiary)
    }

    /// Whether the clock rides the "Default is" line rather than its own column.
    private var clockInCaption: Bool {
        if let z = item.snooze, !z.expired { return false }
        if store.scopeIsProject { return item.source == "project" }
        return store.hasOwnValue(item) && !item.isDefault
    }

    /// Where a timed change can go: any other named value, or for a number its default and its top.
    private var snoozeTargets: [PolicyValue] {
        var out = item.options
        if case .slider(_, let hi, _, _) = item.kind { out = [item.defaultValue, .number(hi)] }
        var seen = Set<PolicyValue>()
        return out.filter { $0 != item.value && seen.insert($0).inserted }
    }

    // ── The control, chosen by the policy's declared type ──

    @ViewBuilder private var control: some View {
        switch item.kind {
        case .toggle(let on, let off):
            let isOn = shown == .text(on)
            // A permission reads Allowed / Blocked and tints a block; a plain switch reads On / Off.
            let permission = on == "allow"
            HStack(spacing: 8) {
                SwitchWord(on: isOn, permission: permission)
                Toggle("", isOn: Binding(
                    get: { isOn },
                    set: { store.set(item, .text($0 ? on : off)) }))
                    .toggleStyle(.switch)
                    .sbControlSize(.small)
                    .labelsHidden()
            }
        case .segmented(let opts):
            Picker("", selection: Binding(
                get: { shown.cli },
                set: { store.set(item, .text($0)) })) {
                ForEach(opts, id: \.self) { Text(word(.text($0))).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .sbControlSize(.small)
            .frame(width: CGFloat(max(2, opts.count)) * PT.segment)
        case .menu(let opts):
            Picker("", selection: Binding(
                get: { shown.cli },
                set: { store.set(item, .text($0)) })) {
                ForEach(opts, id: \.self) { Text(word(.text($0))).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .sbControlSize(.small)
            .fixedSize()
        case .slider(let lo, let hi, let step, let unit):
            HStack(spacing: 8) {
                // Snapped by hand rather than with `step:`, which draws a tick
                // mark per step and turns a 50-100 range into a row of dots.
                Slider(value: Binding(
                    get: { dragging ? draft : numeric(shown) },
                    set: { draft = (($0 - lo) / step).rounded() * step + lo }),
                       in: lo...hi,
                       onEditingChanged: { editing in
                           if editing { draft = numeric(item.value); dragging = true }
                           else { dragging = false; store.set(item, .number(draft)) }
                       })
                    .sbControlSize(.small)
                    .frame(width: PT.slider)
                    // up raises, a twentieth of the range a notch (5 on a percent), as every slider in the app turns
                    .scrollSteps("policy-" + item.key, inContent: true, stepper: .slider()) { by in
                        let notch = max(step, ((hi - lo) / 20).rounded())
                        store.set(item, .number(min(hi, max(lo, numeric(shown) - Double(by) * notch))))
                    }
                Text("\(Int(dragging ? draft : numeric(shown)))\(unit)")
                    .font(PT.mono)
                    .frame(width: sw(36), alignment: .trailing)
            }
        }
    }

    // ── Timed flip: switch to another value later, keep this one until then ──

    private var isNumber: Bool { if case .slider = item.kind { return true }; return false }
    private var unitWord: String { if case .slider(_, _, _, let u) = item.kind { return u }; return "" }

    @ViewBuilder private var snoozeMenu: some View {
        let targets = snoozeTargets
        if !targets.isEmpty {
            let active = item.snooze.map { !$0.expired } ?? false
            WhenButton(title: "Switch later, keeping \(word(item.value)) until then", presets: WhenPreset.short,
                       choices: targets.map { "To " + word($0) + (isNumber ? unitWord : "") },
                       extra: active ? [("Cancel the timed change", { store.cancelSnooze(item) })] : [],
                       onPick: { d, i in
                           store.snooze(item, seconds: max(60, Int(d.timeIntervalSinceNow)), then: targets[min(i, targets.count - 1)])
                       }) {
                Image(systemName: active ? "clock.fill" : "clock")
                    .font(.sbIcon(11))
                    .foregroundStyle(active ? AnyShapeStyle(snoozeTint) : AnyShapeStyle(.tertiary))
            }
            .fixedSize()
            .help("Change this later, keeping the current value until then")
        }
    }
}

// ── Small formatting helpers ────────────────────────────────────────────────

private func numeric(_ v: PolicyValue) -> Double {
    if case .number(let d) = v { return d }
    return 0
}

/// The word a person reads for a stored value.
private func word(_ v: PolicyValue) -> String {
    switch v {
    case .number: return v.cli
    case .text(let s):
        switch s {
        case "allow": return "Allow"
        case "block": return "Block"
        case "ask": return "Ask"
        case "warn": return "Warn"
        case "off": return "Off"
        case "enforce": return "Enforce"
        case "encourage": return "Prefer"
        default: return s.prefix(1).uppercased() + s.dropFirst()
        }
    }
}

// The panel's shared look, under the names other tabs (Usage, Home) use.
typealias SBStyle = PT
typealias SBGroupHeader = GroupHeader
typealias SBCard = Card
func countdownText(to date: Date, now: Date) -> String { countdown(to: date, now: now) }

private func countdown(to date: Date, now: Date) -> String {
    let s = Int(date.timeIntervalSince(now))
    if s < 60 { return "under a minute" }
    let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
    if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
    return "\(m)m"
}

// ── The menu bar icon that opens the panel ─────────────────────────────────

final class PolicyStatusController: NSObject, NSPopoverDelegate {
    /// The menu bar item this copy of the app owns, so a second launch can ask it to open.
    static weak var current: PolicyStatusController?
    let store = PolicyStore()
    let usage = UsageStore()
    let lights = LightsStore()
    let controls = ControlsStore()
    private var concerns: [SwitchboardConcern] = []
    private let item: NSStatusItem
    /// The panel under the icon; named for the popover it replaced, whose calls it answers.
    private let popover = AnchoredPanel()
    private var ticker: Timer?
    private var peek: HoverPeek?
    private var dot: IconDot?
    private var dotWatch: AnyCancellable?
    private var panelScroll: Any?
    private var panelMiddle: Any?
    private var panelKeys: Any?
    /// The app in front when a key opened the panel; Escape hands the keyboard back to it.
    private var cameFrom: NSRunningApplication?
    private var pageWatch: AnyCancellable?
    private var countWatch: AnyCancellable?
    /// A Now page pinned to the desktop shares the hover card's badges; they refresh while it is up.
    private var deskBadges: [String: AnyCancellable] = [:]
    private var deskRefresh: Timer?
    /// Switches set to flip back on a timer, in words, for the Now page's badges.
    var appTimedFlips: () -> [String] = { [] }
    /// Services that are down, by name, for the Now page's chips.
    var appServicesDown: () -> [String] = { [] }
    /// What the hover card shows and which quick page it is on.
    let quick = QuickState()

    /// Fill the Now page's badges.
    func refreshQuick() {
        quick.badges = statusBadges()
    }

    /// One badge per thing that needs the owner, for the hover items chosen in
    /// Settings: what waits, each problem, what is down, running timers.
    func statusBadges() -> [StatusBadge] {
        var out: [StatusBadge] = []
        let chosen = store.hoverItems
        let n = store.needsWaiting
        if chosen.contains(.approvals), n > 0 {
            out.append(StatusBadge(id: "approvals", icon: "hand.raised.fill", text: "\(n) waiting", kind: .waiting,
                                   help: "\(n) push\(n == 1 ? "" : "es") or ask\(n == 1 ? "" : "s") wait on you", opens: .approvals))
        }
        // the notes side of what needs you: arrivals nobody has looked at, reminders that rang with nobody there, agents' notes
        if chosen.contains(.approvals) {
            out += NotesWaiting.badges(inbox: NotesInbox.shared, notes: NotesStore.shared.notes, ringer: ReminderRinger.shared)
        }
        if chosen.contains(.problems) {
            out += problemList.enumerated().map { StatusBadge(problem: $1, index: $0) }
        }
        let down = chosen.contains(.services) ? appServicesDown() : []
        if !down.isEmpty {
            out.append(StatusBadge(id: "down", icon: "bolt.slash.fill", text: "Down: " + down.joined(separator: ", "),
                                   kind: .error, help: "Open Runtime", tab: "runtime"))
        }
        if chosen.contains(.timers) {
            for t in TimerStore.shared.running.prefix(2) {
                out.append(StatusBadge(id: "timer-\(t.id)", icon: Icons.tab["timers"] ?? "timer",
                                       text: t.label.isEmpty ? "Timer" : t.label,
                                       kind: .info, help: "Open Timers", tab: "timers", until: t.fireAt))
            }
            for (i, f) in appTimedFlips().enumerated() {
                out.append(StatusBadge(id: "flip-\(i)", icon: "timer", text: f, kind: .info, help: "Open Machine", tab: "system"))
            }
            if let n = NotesStore.shared.notes.filter({ ($0.remindAt ?? .distantPast) > Date() }).min(by: { $0.remindAt! < $1.remindAt! }) {
                out.append(StatusBadge(id: "reminder", icon: "bell", text: "\(n.heading) · \(WhenText.describe(n.remindAt!))",
                                       kind: .info, help: "The next note reminder; open Notes", tab: "notes"))
            }
        }
        return out
    }

    init(liveDirs: @escaping () -> [String], requestSystemRefresh: @escaping () -> Void) {
        // variable width: the icon carries the number of open Claude sessions beside it
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        Self.current = self
        item.autosaveName = "switchboard"
        store.liveDirs = liveDirs
        store.requestSystemRefresh = requestSystemRefresh
        if let b = item.button {
            b.image = switchboardGlyph()
            b.target = self
            b.action = #selector(toggle(_:))
            // a right click opens the hover card at once, for when the hover itself feels slow
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // The tooltip would cover the preview; the preview says more.
            b.toolTip = nil
            let card = QuickCard(state: quick, policy: store, usage: usage, lights: lights, notes: NotesStore.shared, controls: controls,
                                 openTab: { [weak self] tab in self?.peek?.hide(); self?.show(tab: tab) },
                                 openSearch: { [weak self] tab, q in
                                     self?.store.queries[tab] = q
                                     self?.peek?.hide(); self?.show(tab: tab)
                                 },
                                 openReveal: { [weak self] tab, key in self?.reveal(tab: tab, key: key) },
                                 pin: { page in DeskPanels.shared.pin(.page, page.rawValue) })
            peek = HoverPeek(button: b, state: quick, card: AnyView(ScaledRoot { card }),
                             refresh: { [weak self] in self?.refreshQuick() },
                             panelOpen: { [weak self] in self?.popover.isShown ?? false })
            peek?.openSpace = { [weak self] n in
                guard let self else { return }
                let spaces = self.tabOrder.spaces
                guard spaces.indices.contains(n - 1), let tab = spaces[n - 1].first else { return }
                self.peek?.hide()
                self.frontDoor(tab: tab)
            }
            let d = IconDot(on: b)
            dot = d
            // One writer for the dot: this and updateDot both go through renderDot,
            // so a change in what waits never erases a red "something is wrong".
            dotWatch = store.$needsWaiting.combineLatest(store.$hoverItems)
                .sink { [weak self] n, items in self?.renderDot(waiting: n, items: items) }
            // The card's pages follow Settings; the values come as arguments, the store has not changed yet.
            pageWatch = store.$quickPageOrder.combineLatest(store.$hiddenQuickPages)
                .sink { [weak self] order, hidden in
                    let shown = order.filter { !hidden.contains($0) }
                    self?.quick.pages = (shown.isEmpty ? Array(order.prefix(1)) : shown).compactMap(QuickPage.init(rawValue:))
                }
            // Only the count and the size show in the menu bar, so a session changing state redraws nothing.
            countWatch = SessionsStore.shared.$sessions.map(\.count).removeDuplicates()
                .combineLatest(UIScale.shared.$size.removeDuplicates())
                .sink { count, _ in
                    // runs after the size is stored, so the glyph and count are drawn at the new size
                    DispatchQueue.main.async {
                        b.image = switchboardGlyph()
                        b.imagePosition = count == 0 ? .imageOnly : .imageLeading
                        b.attributedTitle = count == 0 ? NSAttributedString() : NSAttributedString(
                            string: "\(count)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: min(14, 11 * UIScale.text), weight: .medium)])
                    }
                }
            SessionsStore.shared.start()
        }
        concerns = SwitchboardConcerns.all(policy: store, usage: usage, lights: lights, controls: controls)
        let host = NSHostingController(rootView: ScaledRoot { PolicyPanel(concerns: concerns, store: store) }.panelSurface())
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = PanelPin.shared.on ? .applicationDefined : .transient
        popover.animates = true
        popover.delegate = self
        // Scrolling over a row of tabs or a slider steps it; anywhere else scrolls as usual.
        panelScroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, self.popover.isShown, let v = self.popover.contentViewController?.view, e.window === v.window else { return e }
            let p = v.convert(e.locationInWindow, from: nil)
            let at = CGPoint(x: p.x, y: v.isFlipped ? p.y : v.bounds.height - p.y)
            return ScrollTargets.shared.handle(e, at: at) ? nil : e
        }
        // A middle click on a row that has a fuller home opens it there.
        panelMiddle = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] e in
            guard let self, self.popover.isShown, let v = self.popover.contentViewController?.view, e.window === v.window else { return e }
            return MiddleClickTargets.shared.handle(e, in: v, space: ScrollTargets.space) ? nil : e
        }
        // The keyboard: panel-wide keys first, then the open tab's own (Keys.swift).
        panelKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.popover.isShown, let v = self.popover.contentViewController?.view, e.window === v.window else { return e }
            return self.handleKey(e) ? nil : e
        }
        KeyRouter.lights = lights
        // Notes: the folder moves to ~/Notes once, becomes a repository, and syncs with the Pi on a timer.
        NotesStore.migrateIfNeeded()
        NotesSync.shared.ensureRepo()
        SavedStore.shared.migrateOldPinsInBackground()   // older notes with a link become saves, once
        NotesSync.shared.commit("start")   // whatever arrived while the app was closed becomes a version too
        NotesSync.shared.start()
        NotesSync.shared.sync()
        ReminderRinger.shared.start()   // a reminder rings with every panel closed
        // The palette and the hint strip read this; the probe and the docs read the same table.
        let reg = ActionRegistry.shared
        reg.currentTab = { [weak self] in self?.currentTab ?? "agents" }
        reg.currentDepth = { [weak self] in self?.keyboardDepth ?? "tab" }
        reg.runners = [
            "panel.pin": { [weak self] in if let t = self?.currentTab { DeskPanels.shared.pin(.tab, t) } },
            "panel.reload": { [weak self] in
                guard let self else { return }
                self.store.expireCatalog(self.currentTab); self.concerns.first { $0.id == self.currentTab }?.refresh()
            },
            "panel.settings": { [weak self] in self?.switchTab("settings") },
            "panel.hints": { ActionRegistry.shared.hintsPinned.toggle() },
            "panel.pinopen": { [weak self] in
                PanelPin.shared.on.toggle()
                self?.popover.behavior = PanelPin.shared.on ? .applicationDefined : .transient
                Toast.shared.show(PanelPin.shared.on ? "Pinned open: a click outside leaves it; Escape or the icon closes it" : "Unpinned")
            },
            "panel.search": { [weak self] in
                // the tab's search box is the first editable field in the panel; a tab without one says so
                guard let v = self?.popover.contentViewController?.view, let w = v.window else { return }
                func field(in view: NSView) -> NSView? {
                    if let t = view as? NSTextField, t.isEditable { return t }
                    if let t = view as? NSTextView, t.isEditable { return t }
                    for s in view.subviews { if let f = field(in: s) { return f } }
                    return nil
                }
                if let f = field(in: v) { w.makeFirstResponder(f) } else { Toast.shared.show("No search box on this tab") }
            },
            "panel.close": { [weak self] in self?.popover.performClose(nil) },
            "panel.goto": { reg.open(.goTo) },
            "panel.keys": { reg.open(.keys) },
        ]
        reg.places = { [weak self] in
            guard let self else { return [] }
            var out: [KeyAction] = self.tabOrder.tabs.compactMap { id -> KeyAction? in
                guard let c = self.concerns.first(where: { $0.id == id }) else { return nil }
                let letter = JumpLetters.letter(for: id).map { "⌘⌘ " + String($0).uppercased() } ?? "tab"
                return KeyAction(id: "place.tab." + id, title: "Go to " + c.title, short: c.title, key: letter, surface: "place", depth: "anywhere",
                                 run: { [weak self] in self?.switchTab(id) })
            }
            out += NotesStore.shared.notes.prefix(60).map { n in
                KeyAction(id: "place.note." + n.id, title: "Note: " + n.title, short: n.title, key: "note", surface: "place", depth: "anywhere",
                          run: { [weak self] in self?.reveal(tab: "notes", key: "note-" + n.id) })
            }
            out += TimerStore.shared.timers.map { t in
                KeyAction(id: "place.timer." + t.id, title: "Timer: " + t.label, short: t.label, key: "timer", surface: "place", depth: "anywhere",
                          run: { [weak self] in self?.reveal(tab: "timers", key: "timer-" + t.id) })
            }
            return out
        }
        HotKeys.shared.onDoubleCommand = { [weak self] in self?.frontDoor(tab: nil) }
        HotKeys.shared.onChord = { [weak self] tab in
            if tab.hasPrefix("capture:") { self?.capture(last: tab == "capture:last") }
            else { self?.frontDoor(tab: tab == "leader" ? nil : tab) }
        }
        HotKeys.shared.start()

        // Desk panels draw from the same stores as the hover card and the panel.
        DeskPanels.shared.title = { [weak self] item in
            item.kind == .page ? (QuickPage(rawValue: item.id)?.title ?? item.id)
                : (self?.concerns.first { $0.id == item.id }?.title ?? item.id)
        }
        DeskPanels.shared.content = { [weak self] item in
            guard let self else { return nil }
            switch item.kind {
            case .page:
                guard let page = QuickPage(rawValue: item.id) else { return nil }
                let st = QuickState()
                st.page = page; st.pages = [page]; st.space = item.space; st.onDesk = true
                if page == .home {
                    st.badges = self.quick.badges
                    self.deskBadges[item.key] = self.quick.$badges.sink { [weak st] b in st?.badges = b }
                    if self.deskRefresh == nil {
                        self.refreshQuick()
                        self.deskRefresh = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                            guard let self, DeskPanels.shared.isPinned(.page, QuickPage.home.rawValue) else { return }
                            self.refreshQuick()
                        }
                        self.deskRefresh?.tolerance = 6
                    }
                }
                return AnyView(QuickCard(state: st, policy: self.store, usage: self.usage, lights: self.lights,
                                         notes: NotesStore.shared, controls: self.controls,
                                         openTab: { [weak self] tab in self?.show(tab: tab) },
                                         openSearch: { [weak self] tab, q in self?.store.queries[tab] = q; self?.show(tab: tab) },
                                         openReveal: { [weak self] tab, key in self?.reveal(tab: tab, key: key) }))
            case .tab:
                guard let c = self.concerns.first(where: { $0.id == item.id }) else { return nil }
                c.refresh()
                return AnyView(DeskTab(concern: c, space: item.space))
            case .stack:
                // a stack draws its cards itself, one card per child
                return nil
            }
        }
        DispatchQueue.main.async { DeskPanels.shared.restore() }

        // Pay the first-open costs now, not on the owner's click: load the
        // values and lay out the view once while nobody is waiting.
        store.reload()
        usage.reload()
        host.view.layoutSubtreeIfNeeded()

        // Lets a script or hotkey tool open or close the panel without a click.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("dev.switchboard.toggle"),
            object: nil, queue: .main) { [weak self] _ in self?.toggle(nil) }
    }

    @objc private func toggle(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp { if !popover.isShown { peek?.showNow() }; return }
        if popover.isShown { popover.performClose(sender); return }
        show()
    }

    /// ⌘⌘ and the chords. Closed: open (on the tab asked for, or the last one).
    /// Open: a chord switches tab; ⌘⌘ shows the jump letters, and again closes.
    func frontDoor(tab: String?) {
        if !popover.isShown {
            // so Escape can hand the keyboard back to the app the owner came from
            cameFrom = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)
            show(tab: tab ?? AppDefaults.store.string(forKey: PolicyPanel.tabKey))
            return
        }
        if let tab { switchTab(tab); return }
        if PanelKeys.shared.jumping { PanelKeys.shared.jumping = false; popover.performClose(nil) }
        else { PanelKeys.shared.jumping = true }
    }

    /// Set while the panel was opened by a capture chord: Escape then goes straight back to the app the owner was in.
    private var capturing = false

    /// The capture chords: the Notes tab with the cursor in a new note, or in the note edited last.
    /// Escape returns to the app the owner came from, in one press.
    func capture(last: Bool) {
        let nav = NotesNav.forSpace(ScrollTargets.space)
        if !popover.isShown {
            cameFrom = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)
            show(tab: "notes")
        } else {
            switchTab("notes")
        }
        capturing = true
        nav.picker = nil
        let target = Self.captureTarget(last: last, notes: NotesStore.shared.notes)
        if case .open(let id, _, _) = target, let n = NotesStore.shared.notes.first(where: { $0.id == id }) { nav.caret = Self.endCaret(of: n.body) }
        else { nav.composeField = .title }
        nav.focus = target
    }

    /// The cursor position at the end of a body, counted the way the text view counts (UTF-16), so emoji do not leave it short.
    static func endCaret(of body: String) -> Int { body.utf16.count }

    /// Where a capture chord puts the keyboard: the new-note box, or the body of the note edited last
    /// (the new-note box again when there are no notes).
    static func captureTarget(last: Bool, notes: [Note]) -> NoteFocus {
        guard last, let n = notes.max(by: { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }) else { return .compose }
        return .open(n.id, .body, typing: true)
    }

    private var currentTab: String { AppDefaults.store.string(forKey: PolicyPanel.tabKey) ?? "agents" }

    /// Visible tabs in the bar's order, and each space's tabs with its last-used one first.
    private var tabOrder: (tabs: [String], spaces: [[String]]) {
        let rank = Dictionary(store.tabOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let tabs = concerns.filter { $0.isShown() && !store.hiddenTabs.contains($0.id) }
            .sorted { (rank[$0.id] ?? 99) < (rank[$1.id] ?? 99) }.map(\.id)
        let spaces: [[String]] = Visibility.spaces.compactMap { s in
            let ts = tabs.filter(s.tabs.contains)
            guard !ts.isEmpty else { return nil }
            guard let last = Visibility.lastTab(in: s.id), let i = ts.firstIndex(of: last) else { return ts }
            var out = ts
            out.insert(out.remove(at: i), at: 0)
            return out
        }
        return (tabs, spaces)
    }

    private func switchTab(_ tab: String) {
        if tab == "settings" { SettingsWindow.shared.show(); return }
        guard tab != currentTab else { return }
        AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
        Visibility.rememberTab(tab)
        concerns.first { $0.id == tab }?.refresh()
    }

    /// Where the keyboard is on the open tab, for the hint strip: typing in a
    /// field, inside an open note, on a row, or at the tab itself.
    private var keyboardDepth: String {
        if (popover.contentViewController?.view.window?.firstResponder as? NSTextView)?.isEditable == true { return "field" }
        if currentTab == "notes" {
            switch NotesNav.forSpace(ScrollTargets.space).focus {
            case .open: return "open"
            case .row: return "row"
            default: return "tab"
            }
        }
        if currentTab == "home" || currentTab == "timers" {
            return RowNav.forSpace(ScrollTargets.space, currentTab).focusedID == nil ? "tab" : "row"
        }
        return KeyRows.forSpace(ScrollTargets.space).focused == nil ? "tab" : "row"
    }

    /// The first editable field in the panel (a tab's search box, the new-note box), if any.
    private var topField: NSView? {
        guard let v = popover.contentViewController?.view else { return nil }
        func field(in view: NSView) -> NSView? {
            if let t = view as? NSTextField, t.isEditable { return t }
            if let t = view as? NSTextView, t.isEditable { return t }
            for s in view.subviews { if let f = field(in: s) { return f } }
            return nil
        }
        return field(in: v)
    }

    /// The zones above the rows, by key: Tab walks spaces, tabs, the box, the rows;
    /// ↑ climbs out of the rows; ←/→ move along a bar and switch at once. True when used.
    private func zoneKey(_ e: NSEvent) -> Bool {
        let keys = PanelKeys.shared
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let code = Int(e.keyCode)
        let w = popover.contentViewController?.view.window
        let typing = (w?.firstResponder as? NSTextView)?.isEditable == true
        let o = tabOrder
        let headerTabs = o.tabs.filter { t in !o.spaces.contains { $0.contains(t) } }
        // the bar's ring walks the spaces, then the header: Approvals, Settings, pin to desk, pin open, hints
        let headerActions = ["hdr.pindesk", "hdr.pinopen", "hdr.hints"]
        let picks = Visibility.spaces.filter { s in o.spaces.contains { $0.first.map(s.tabs.contains) ?? false } }.map(\.id) + headerTabs + headerActions
        let actionOf = ["hdr.pindesk": "panel.pin", "hdr.pinopen": "panel.pinopen", "hdr.hints": "panel.hints"]
        func enter(_ z: PanelKeys.Zone) {
            keys.zone = z
            switch z {
            case .spaces: keys.spacePick = Visibility.space(of: currentTab) ?? currentTab
            case .top: w?.makeFirstResponder(topField)
            case .none, .tabs: if typing { w?.makeFirstResponder(nil) }
            }
            if z == .none { _ = KeyRouter.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(kVK_DownArrow))!, space: ScrollTargets.space, tab: currentTab) }
        }
        let order: [PanelKeys.Zone] = topField == nil ? [.spaces, .tabs, .none] : [.spaces, .tabs, .top, .none]
        // Tab and ⇧Tab walk the zones from anywhere, a field included
        if code == kVK_Tab, mods.isEmpty || mods == .shift {
            let here: PanelKeys.Zone = typing ? .top : keys.zone
            let i = order.firstIndex(of: here) ?? order.count - 1
            enter(order[(i + (mods == .shift ? -1 : 1) + order.count) % order.count])
            return true
        }
        guard keys.zone == .spaces || keys.zone == .tabs, mods.isEmpty else { return false }
        switch code {
        case kVK_Escape: keys.zone = .none; return true
        case kVK_LeftArrow, kVK_RightArrow:
            let by = code == kVK_RightArrow ? 1 : -1
            if keys.zone == .spaces, let at = keys.spacePick, let i = picks.firstIndex(of: at) {
                let next = picks[(i + by + picks.count) % picks.count]
                keys.spacePick = next
                if let s = Visibility.spaces.first(where: { $0.id == next }) {
                    switchTab(s.tabs.first { $0 == Visibility.lastTab(in: next) } ?? s.tabs.first { t in o.tabs.contains(t) } ?? s.tabs[0])
                } else if actionOf[next] == nil { switchTab(next) }
            } else if let s = o.spaces.first(where: { $0.contains(currentTab) }), let i = s.firstIndex(of: currentTab) {
                switchTab(s[(i + by + s.count) % s.count])
            }
            return true
        case kVK_DownArrow, kVK_Return:
            // Return on a header action does it; on a space or tab it steps down a zone
            if keys.zone == .spaces, let a = keys.spacePick.flatMap({ actionOf[$0] }) {
                if code == kVK_Return { ActionRegistry.shared.runners[a]?() }
                return true
            }
            if keys.zone == .spaces { enter(o.spaces.contains { $0.contains(currentTab) && $0.count > 1 } ? .tabs : (topField == nil ? .none : .top)) }
            else { enter(topField == nil ? .none : .top) }
            return true
        case kVK_UpArrow:
            if keys.zone == .tabs { enter(.spaces) }
            return true
        default: return false
        }
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        let reg = ActionRegistry.shared
        // opened by a capture chord, one Escape saves nothing away and goes back, even from inside the note
        if capturing, Int(e.keyCode) == kVK_Escape, e.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           NotesNav.forSpace(ScrollTargets.space).picker == nil {
            capturing = false
            popover.performClose(nil)
            if let app = cameFrom, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { app.activate() }
            cameFrom = nil
            return true
        }
        if reg.handle(e) { return true }
        if zoneKey(e) { return true }
        let o = tabOrder
        switch PanelNav.move(e, current: currentTab, tabs: o.tabs, spaces: o.spaces, jumping: PanelKeys.shared.jumping) {
        case .tab(let t)?: switchTab(t); return true
        case .close?: popover.performClose(nil); return true
        case .none?: return true
        case .palette(let m)?: if reg.palette == m { reg.close() } else { reg.open(m) }; return true
        case .action(let id)?: reg.runners[id]?(); return true
        case nil: break
        }
        if KeyRouter.handle(e, space: ScrollTargets.space, tab: currentTab) { return true }
        // ↑ that no row took climbs into the box above the list, or the tab bar
        if Int(e.keyCode) == kVK_UpArrow, e.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           !((e.window?.firstResponder as? NSTextView)?.isEditable ?? false) {
            PanelKeys.shared.zone = topField == nil ? .tabs : .top
            if PanelKeys.shared.zone == .top { e.window?.makeFirstResponder(topField) }
            return true
        }
        // Escape with nothing left to step out of closes the panel and goes back where the keyboard was
        if Int(e.keyCode) == kVK_Escape, !((e.window?.firstResponder as? NSTextView)?.isEditable ?? false) {
            popover.performClose(nil)
            if let app = cameFrom, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { app.activate() }
            cameFrom = nil
            return true
        }
        return false
    }

    /// Opens the panel on a tab and lands on one row there: scrolled into view and flashed.
    func reveal(tab: String, key: String) {
        peek?.hide()
        // a note's row is opened, not just scrolled to, and it must be the clicked note
        if tab == "notes", let f = NotesNav.focus(forRevealKey: key) { NotesNav.forSpace(ScrollTargets.space).focus = f }
        if popover.isShown {
            AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
            Visibility.rememberTab(tab)
        } else {
            show(tab: tab)
        }
        // after the tab has drawn its rows, so the row is there to scroll to
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Reveal.shared.show(key) }
    }

    func show(tab chosen: String? = nil) {
        // Open at once on what is already loaded, then refresh underneath. The
        // values rarely change between opens, and waiting for pol.sh first is
        // what made the click feel slow.
        if chosen == "settings" { peek?.hide(); SettingsWindow.shared.show(); return }
        guard let b = item.button, !popover.isShown else { return }
        peek?.hide()
        // A tab asked for by name (a quick page's Open button) wins; otherwise
        // open on whatever turned the dot red or yellow, once per new cause.
        if let tab = chosen {
            AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
            Visibility.rememberTab(tab)
        } else if let tab = attentionTab() {
            AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
            Visibility.rememberTab(tab)
        }
        // Picks up a notification setting changed in System Settings. A ringing timer
        // keeps ringing until its Stop is pressed (owner: it stopped after a few seconds).
        TimerStore.shared.checkNotifications()
        let t0 = Date()
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        dlog("policy panel shown in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        NotesSync.shared.sync()
        // Every concern refreshes on open: each is cheap or runs in the
        // background (a Codex re-ask only when its cache is stale).
        store.reload()
        // A tab hidden in Settings is never refreshed, so it costs nothing.
        concerns.filter { !store.hiddenTabs.contains($0.id) }.forEach { $0.refresh() }
        // Keep countdowns honest while open, and pick up changes made elsewhere.
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.store.reload()
            self?.usage.loadClaude()
        }
        ticker?.tolerance = 6
    }

    /// The icon dot: red while something is broken, yellow while something waits.
    func updateDot(problems: [Problem]) {
        lastProblems = problems.contains { $0.level == .error }
        problemList = problems
        let levels = Problem.tabMarks(problems)
        if store.problemLevels != levels { store.problemLevels = levels }
        renderDot(waiting: store.needsWaiting, items: store.hoverItems)
    }
    /// Whether any error stands; warnings never turn the icon red.
    private var lastProblems = false
    private var problemList: [Problem] = []
    /// What the panel last jumped to, so an unchanged problem does not pull
    /// the owner away from the tab they chose on every open.
    private var lastAttention = ""

    /// The tab behind the dot: the first problem's tab when it is red, Approvals
    /// when it is yellow. Nil when nothing asks, when it is the same thing the
    /// panel already jumped to, or when that tab is hidden.
    func attentionTab() -> String? {
        let r = Self.attention(problems: problemList, hidden: store.hiddenTabs, waiting: store.needsWaiting,
                               waitingKeys: store.needGroups.flatMap(\.rows).compactMap(\.key), last: lastAttention)
        lastAttention = r.signature
        return r.tab
    }

    /// The decision behind `attentionTab`, without the panel, so a probe can drive it.
    /// Only errors pull the panel to a tab; a warning waits for the owner to look.
    static func attention(problems: [Problem], hidden: Set<String>, waiting: Int,
                          waitingKeys: [String], last: String) -> (tab: String?, signature: String) {
        let visible = problems.filter { $0.level == .error && !hidden.contains($0.tab) }
        if let p = visible.first {
            let sig = "p:" + visible.map(\.text).joined(separator: "|")
            return (sig == last ? nil : p.tab, sig)
        }
        if waiting > 0 {
            let sig = "n:" + waitingKeys.joined(separator: ",")
            return (sig == last ? nil : "approvals", sig)
        }
        return (nil, "")
    }

    /// Takes the values as arguments: a @Published sink fires before the store property changes.
    private func renderDot(waiting n: Int, items: Set<HoverItem>) {
        dot?.show(items.contains(.iconDot) && (lastProblems || n > 0), color: lastProblems ? .systemRed : menuYellow)
    }

    func popoverDidClose(_ notification: Notification) {
        ticker?.invalidate()
        ticker = nil
        capturing = false
    }
}

// ── The menu bar glyph ─────────────────────────────────────────────────────

/// A bank of three vertical faders: a mixing desk, which reads as "switches
/// and levels" and stays clearly apart from Control Center's stacked toggles.
/// An SF Symbol, so it is hinted for the menu bar at 1x and 2x alike.
func switchboardGlyph() -> NSImage {
    // the menu bar's height is fixed, so the icon grows with the size setting only as far as it fits
    let cfg = NSImage.SymbolConfiguration(pointSize: min(17, 14 * UIScale.icon), weight: .medium)
    let img = NSImage(systemSymbolName: "slider.vertical.3", accessibilityDescription: "Switchboard")?
        .withSymbolConfiguration(cfg) ?? NSImage()
    img.isTemplate = true
    return img
}

// ── Headless: render the panel to a PNG, in a chosen appearance and scope ──

/// Each list tab's reader, for drawing it offscreen without the panel's refresh.
let catalogReaders: [String: () -> [SystemGroup]] = [
    "library": LibraryCatalog.groups,
    "rules": RulesCatalog.groups,
    "ledger": LedgerCatalog.groups,
    "plugins": PluginsCatalog.groups,
    "queue": QueueCatalog.groups,
]

/// Draws the real panel offscreen, so it can be checked in dark and light
/// without opening anything on the owner's screen. Returns false on failure.
@discardableResult
func snapshotPolicyPanel(to path: String, dark: Bool, scopeDir: String?,
                         tab: String = "agents", system: [SystemGroup] = [], remote: [SystemGroup] = []) -> Bool {
    let store = PolicyStore()
    if let d = scopeDir, let root = PolicyCLI.root(of: d) { store.scope = .project(root) }
    let r = PolicyCLI.load(store.scope)
    store.applyForSnapshot(items: r.items, projects: r.projects, error: r.error)
    store.systemGroups = system
    store.remoteGroups = remote
    if let read = catalogReaders[tab] { store.catalogs[tab] = read() }
    if tab == "timers", CommandLine.arguments.contains("--demo-states"), TimerStore.shared.timers.isEmpty {
        TimerStore.shared.add(label: "Tea", color: "green", fireAt: Date().addingTimeInterval(245))
        TimerStore.shared.add(label: "Stand-up", color: "purple", fireAt: Date().addingTimeInterval(1800))
    }
    if tab == "settings", CommandLine.arguments.contains("--demo-notes") {
        NotesStore.remindersOff = true
        NotesStore.shared.load()
        NotesFixture.seed(NotesStore.shared)
        SavedStore.shared.load(); NotesFixture.seedSaved(SavedStore.shared)
    }
    if tab == "saved" {
        SavedStore.shared.load()
        if CommandLine.arguments.contains("--demo-notes") { NotesFixture.seedSaved(SavedStore.shared) }
    }
    if tab == "notes" {
        NotesStore.remindersOff = true
        NotesStore.shared.load()
        if CommandLine.arguments.contains("--demo-notes") { NotesFixture.seed(NotesStore.shared) }
        if CommandLine.arguments.contains("--demo-inbox") { NotesFixture.seedInbox(NotesStore.shared); InboxSection.startLaneOpen = true }
        NoteRow.startOpen = CommandLine.arguments.contains("--expand")
        NoteCompose.startExpanded = NoteRow.startOpen
    }
    if let f = CommandLine.arguments.firstIndex(of: "--filter").flatMap({ $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil }) {
        store.queries[tab + "::scope"] = f
    }
    if let m = CommandLine.arguments.firstIndex(of: "--problem-tabs").flatMap({ $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil }) {
        // tab or tab:warn, comma separated
        store.problemLevels = Dictionary(m.split(separator: ",").map { part -> (String, ProblemLevel) in
            let bits = part.split(separator: ":")
            return (String(bits[0]), bits.count > 1 && bits[1] == "warn" ? .warn : .error)
        }, uniquingKeysWith: max)
    }
    if let q = CommandLine.arguments.firstIndex(of: "--query").flatMap({ $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil }) { store.queries[tab] = q }
    var needs = NeedsYou.items()
    if CommandLine.arguments.contains("--demo-states") {
        var push = NeedItem(id: "demo-push", kind: .push, title: "Push switchboard-mac",
                            sessionID: "demo", sessionDir: NSHomeDirectory() + "/Code/Claude/switchboard-mac",
                            since: Date().addingTimeInterval(-240), approveLine: "approve push 0000demo", files: [])
        push.approvedFile = NSTemporaryDirectory() + "sb-demo-never-written"
        push.details = [("Repository", "~/Code/Claude/switchboard-mac"), ("Why it is held", "push targets main"),
                        ("Session", "demo"), ("Approve line", "approve push 0000demo"), ("Cancel line", "cancel push")]
        needs.append(push)
        needs.append(NeedItem(id: "demo-ask", kind: .ask, title: "Posting to Slack",
                              sessionID: "gone", sessionDir: nil, since: Date().addingTimeInterval(-7200),
                              approveLine: "approve slack.post 1111demo", files: []))
    }
    store.setNeeds(needs) {}
    let usage = UsageStore()
    let lights = LightsStore()
    if tab == "usage" { usage.reload() }   // file reads only; never starts Codex
    if tab == "home" { lights.loadForSnapshot() }
    let controls = ControlsStore()
    // Paired Bluetooth devices would raise a permission prompt; a snapshot never does.
    if tab == "controls" { controls.load(devices: false) }
    // --demo-states plants one failure per tab so their look can be checked.
    if CommandLine.arguments.contains("--demo-states") {
        if let k = store.items.first(where: { if case .toggle = $0.kind { return true }; return false })?.key {
            store.failures[k] = "pol.sh: invalid value (demo failure)"
        }
        if let b = lights.bulbs.first {
            lights.failures[b.mac] = LightsStore.plain("bulb did not confirm the change")
        }
        usage.demoRefreshFailure("Codex did not answer within 20s (demo failure)")
    }
    let concerns = SwitchboardConcerns.all(policy: store, usage: usage, lights: lights, controls: controls)

    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    // "scopes" renders the scope picker's list on its own; a popover cannot be
    // drawn offscreen, so this is how its rows get checked.
    // "settings-window" draws the Settings window on the page --settings-section names
    if tab == "settings-window" { SettingsWindowView.pageOverride = SettingsTabView.sectionOverride ?? "general" }
    let listed = concerns.filter { $0.id != "approvals" && $0.id != "settings" }.map { (id: $0.id, title: $0.title, icon: $0.icon) }
    let root: AnyView = tab == "settings-window"
        ? AnyView(SettingsWindowView(store: store, tabs: listed).frame(width: 760, height: 640))
        : tab == "scopes"
        ? AnyView(VStack(alignment: .leading, spacing: 0) {
              ForEach(store.scopes, id: \.self) { s in ScopeRow(scope: s, selected: s == store.scope) {} }
          }.padding(6).frame(width: sw(300)))
        : AnyView(PolicyPanel(concerns: concerns, store: store, unbounded: true, forcedTab: tab))
    let host = NSHostingView(rootView: root.background(Color(nsColor: .windowBackgroundColor)))
    host.appearance = appearance
    host.safeAreaRegions = []
    let size = host.fittingSize
    host.frame = NSRect(origin: .zero, size: size)
    let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    win.appearance = appearance
    win.backgroundColor = .windowBackgroundColor
    win.contentView = host
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}

/// A search field with an Everywhere / One project filter beside it, for a
/// list whose sections split by where they apply.
struct ScopedSearch: View {
    @ObservedObject var store: PolicyStore
    let id: String
    let prompt: String

    var body: some View {
        // SearchField brings its own outer padding; the picker matches its edges.
        VStack(spacing: 4) {
            SearchField(text: Binding(get: { store.queries[id] ?? "" }, set: { store.queries[id] = $0 }), prompt: prompt)
            Picker("", selection: Binding(get: { store.queries[id + "::scope"] ?? "all" },
                                          set: { store.queries[id + "::scope"] = $0 })) {
                Text("All").tag("all")
                Text("Everywhere").tag("everywhere")
                Text("One project").tag("project")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .sbControlSize(.small)
            .padding(.horizontal, PT.gap)
        }
    }
}

// ── A search field pinned above a list ──────────────────────────────────────

/// A search field in the panel's own look: the rounded fill of the tab bar,
/// a magnifying glass, and a clear button once there is text.
struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool
    /// What is typed; handed to `text` once typing pauses for 250 ms.
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.sbIcon(11)).foregroundStyle(.secondary)
            // one word; the tab already says what is being searched, and the tooltip says it in full
            TextField("Search", text: $draft)
                .textFieldStyle(.plain).font(PT.label)
                .focused($focused)
                .help(prompt)
                // Escape lets go of the keyboard and keeps the search; the x clears it
                .onExitCommand { focused = false }
                .onAppear { draft = text }
                // a search set from outside (a badge or the hover's settings button) shows in the box too
                .onChange(of: text) { t in if t != draft { draft = t } }
                .task(id: draft) {
                    // Cancelled and restarted by every keystroke, so only a pause lands.
                    if draft.isEmpty { text = ""; return }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if !Task.isCancelled { text = draft }
                }
            if !draft.isEmpty {
                Button { draft = ""; text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.sbIcon(11))
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Clear")
            }
        }
        .inputBox(focused: focused)
        .padding(.horizontal, PT.gap).padding(.top, PT.gap - 2).padding(.bottom, 2)
        // A menu bar app takes keystrokes only once it is active.
        .onTapGesture { NSApp.activate(ignoringOtherApps: true); focused = true }
    }
}

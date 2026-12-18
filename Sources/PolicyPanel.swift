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
    // Metrics: one control height, one row padding, four gaps (docs/design-system.md, Metrics).
    /// The height of every interactive control, so two controls on one line never differ.
    static var hit: CGFloat { sc(24) }
    /// A row's top and bottom padding: a row holding one control is `hit + 2 * rowPad` high.
    static var rowPad: CGFloat { sc(6) }
    /// Between controls on a line, and inside a control between its icon and word.
    static var gapXS: CGFloat { sc(4) }
    static var gapS: CGFloat { sc(8) }
    /// Between groups, and a card's inset.
    static var gap: CGFloat  { sc(12) }
    /// Between sections.
    static var gapL: CGFloat { sc(16) }
    /// A heading band (a section plate, a card head, a summary line): text, never a control.
    static var band: CGFloat { sc(22) }
    /// Older screens still read these two; they are the row padding and the group gap under their first names.
    static var rowV: CGFloat { rowPad }
    static var rowH: CGFloat { gap }
    /// Wide enough for the longest label with a legacy (mouse) scrollbar showing.
    static var width: CGFloat { sw(424) }
    /// As tall as the screen allows, so the whole list usually fits unscrolled.
    static var maxHeight: CGFloat {
        let h = NSScreen.main?.visibleFrame.height ?? 800
        return max(120, min(h - sc(170), 980))
    }
    static var control: CGFloat { sw(160) }
    static var segment: CGFloat { sw(52) }
    static var slider: CGFloat  { sc(108) }
}

// ── The panel ───────────────────────────────────────────────────────────────

/// One concern the Switchboard shows, as a tab. Adding a concern is one new
/// file (a store and a view) plus one entry in `SwitchboardConcerns.all`.
struct SwitchboardConcern: Identifiable {
    let id: String
    let title: String          // the tab label
    let subtitle: String       // the line under "Switchboard"
    let icon: String           // SF Symbol for the tab and subtitle
    let footer: String
    let footerIcon: String
    var content: AnyView
    /// Runs when the panel opens and on the footer's reload button.
    var refresh: () -> Void = {}
    /// Stays above the scrolling content, such as a search field.
    var pinned: AnyView? = nil
    var searchHelp: String? = nil
    /// False hides the tab.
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
        "agents": ("bolt", "Claude hooks"), "house": ("bolt", "Claude hooks"), "localmodels": ("desktopcomputer", "this Mac"),
        "usage": ("chart.bar", "Claude"), "codex": ("terminal", "Codex"),
        "pace": ("chart.bar", "Claude"), "keepwarm": ("terminal", "Claude sessions"), "appetite": ("ear", "every session"),
        "plugins": ("folder", "~/.claude"), "rules": ("folder", "~/.claude"), "queue": ("folder", "~/.claude"),
        "ledger": ("folder", "~/.claude"), "library": ("folder", "~/.claude"),
        "system": ("desktopcomputer", "this Mac"), "runtime": ("desktopcomputer", "this Mac"),
        "schedules": ("clock", "launchd and gcc-schedule"),
        "controls": ("apple.logo", "macOS"),
        "home": ("wifi", "bulbs on the LAN"),
        "remote": ("terminal", "csync"),
        "tailscale": ("network", "Tailscale and csync"),
        "notes": ("arrow.triangle.2.circlepath", "GitHub"),
        "saved": ("bookmark", "the notes folder"),
    ]

    static func decorate(_ c: SwitchboardConcern, policy: PolicyStore, lights: LightsStore) -> SwitchboardConcern {
        var c = c
        c.dependsOn = dependsOn[c.id]
        switch c.id {
        case "agents", "house", "localmodels": c.readAt = { policy.loadedAt }
        case "plugins", "rules", "queue", "ledger", "library", "schedules": let id = c.id; c.readAt = { policy.catalogReadAt[id] }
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
    static func all(policy: PolicyStore, usage: UsageStore, lights: LightsStore, controls: ControlsStore,
                    includeUninstalled: Bool = false) -> [SwitchboardConcern] {
        Catalog.reload = { id in
            // a row just changed what the list holds, so it is re-read however fresh it was
            DispatchQueue.main.async { if let read = catalogReaders[id] { policy.expireCatalog(id); policy.reloadCatalog(id, read) } }
        }
        let tabs = registry(policy: policy, usage: usage, lights: lights, controls: controls)
            .filter { includeUninstalled || PolicyPart(rawValue: $0.id) == nil || Integrations.policyStore }
            .filter { includeUninstalled || $0.id != "remote" || Integrations.csync }
            .filter { includeUninstalled || $0.id != "tailscale" || Integrations.csync }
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
        return (tabs + [settings]).map { c in
            var c = FooterFacts.decorate(c, policy: policy, lights: lights)
            // every section inside folds under this tab's id, in the panel and on a desk panel alike
            c.content = AnyView(FoldScoped(tab: c.id, store: policy, content: c.content))
            return c
        }
    }

    private static func registry(policy: PolicyStore, usage: UsageStore, lights: LightsStore, controls: ControlsStore) -> [SwitchboardConcern] {
        [
            SwitchboardConcern(id: "approvals", title: Names.tab("approvals"), subtitle: "Waiting on you", icon: Icons.tab["approvals"]!,
                               footer: "Approve writes a one-time pass and wakes the session.", footerIcon: "checkmark.seal",
                               content: AnyView(SystemTabView(store: policy, source: .approvals)),
                               refresh: { policy.requestSystemRefresh() },
                               badge: { policy.needsWaiting > 0 ? policy.needsWaiting : nil }),
            SwitchboardConcern(id: "agents", title: Names.tab("agents"), subtitle: "Agent permissions", icon: Icons.tab["agents"]!,
                               footer: "Applies to every session at once. Only you can change it.", footerIcon: "bolt.fill",
                               content: AnyView(AgentsTabView(store: policy)),
                               refresh: { policy.reload() },
                               pinned: AnyView(PolicyScopeLine(store: policy, part: .permissions))),
            SwitchboardConcern(id: "house", title: Names.tab("house"), subtitle: "How agents work", icon: Icons.tab["house"]!,
                               footer: "Applies to every session at once. Only you can change it.", footerIcon: "bolt.fill",
                               content: AnyView(AgentsTabView(store: policy, part: .house)),
                               refresh: { policy.reload() },
                               pinned: AnyView(PolicyScopeLine(store: policy, part: .house))),
            SwitchboardConcern(id: "localmodels", title: Names.tab("localmodels"), subtitle: "Models on this Mac", icon: Icons.tab["localmodels"]!,
                               footer: "Heavy local models use this Mac's memory, not a subscription.", footerIcon: "memorychip",
                               content: AnyView(AgentsTabView(store: policy, part: .models)),
                               refresh: { policy.reload(); policy.requestSystemRefresh() },
                               pinned: AnyView(PolicyScopeLine(store: policy, part: .models))),
            SwitchboardConcern(id: "usage", title: Names.tab("usage"), subtitle: "The week and the 5 hours", icon: Icons.tab["usage"]!,
                               footer: "Bars mark the thresholds that act on them.", footerIcon: "line.diagonal",
                               content: AnyView(UsageTabView(part: .claude, usage: usage, policy: policy)),
                               refresh: { usage.loadClaude() }),
            SwitchboardConcern(id: "codex", title: Names.tab("codex"), subtitle: "Its week, and who reviews", icon: Icons.tab["codex"]!,
                               footer: "Bars mark the thresholds that act on them.", footerIcon: "line.diagonal",
                               content: AnyView(UsageTabView(part: .codex, usage: usage, policy: policy)),
                               refresh: { usage.loadCodexCache() }),
            SwitchboardConcern(id: "pace", title: Names.tab("pace"), subtitle: "The week, hour by hour", icon: Icons.tab["pace"]!,
                               footer: "Agents slow down; nothing is blocked.", footerIcon: "tortoise",
                               content: AnyView(UsageTabView(part: .pace, usage: usage, policy: policy)),
                               refresh: { PaceStore.shared.refresh(now: Date()) }),
            SwitchboardConcern(id: "keepwarm", title: Names.tab("keepwarm"), subtitle: "Idle sessions", icon: Icons.tab["keepwarm"]!,
                               footer: "A warm session answers without reading everything again.", footerIcon: "flame",
                               content: AnyView(UsageTabView(part: .keepwarm, usage: usage, policy: policy))),
            SwitchboardConcern(id: "appetite", title: Names.tab("appetite"), subtitle: "More or less of", icon: Icons.tab["appetite"]!,
                               footer: "Agents hear this and decide for themselves.", footerIcon: "ear",
                               content: AnyView(UsageTabView(part: .appetite, usage: usage, policy: policy))),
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
            SwitchboardConcern(id: "tailscale", title: Names.tab("tailscale"), subtitle: "Who can open what", icon: Icons.tab["tailscale"]!,
                               footer: "Letting a device in asks first; taking one out does not.", footerIcon: "lock.open",
                               content: AnyView(SystemTabView(store: policy, source: .tailscale)),
                               refresh: { policy.requestSystemRefresh() }),
            SwitchboardConcern(id: "runtime", title: Names.tab("runtime"), subtitle: "What runs", icon: Icons.tab["runtime"]!,
                               footer: "Stop and Disable ask first; a command copies instead of opening a terminal.", footerIcon: "doc.on.doc",
                               content: AnyView(SystemTabView(store: policy, source: .catalog("runtime"))),
                               refresh: { policy.requestSystemRefresh() },
                               pinned: AnyView(SearchField(text: Binding(get: { policy.queries["runtime"] ?? "" },
                                                                         set: { policy.queries["runtime"] = $0 }),
                                                           prompt: "Search services, ports and models")), searchHelp: "Search services, ports and models"),
            catalogTab(policy, id: "schedules", title: Names.tab("schedules"), subtitle: "What runs on a clock", icon: Icons.tab["schedules"]!,
                       footer: "Turn off and Disable ask first; a command copies instead of opening a terminal.",
                       search: "Search jobs, times and duties", read: ScheduleCatalog.groups),
            SwitchboardConcern(id: "plugins", title: Names.tab("plugins"), subtitle: "Plugins · MCP", icon: Icons.tab["plugins"]!,
                               footer: "On and off apply to new sessions. MCP keys and tokens are never shown.", footerIcon: "lock",
                               content: AnyView(SystemTabView(store: policy, source: .catalog("plugins"))),
                               refresh: { policy.reloadCatalog("plugins", PluginsCatalog.groups) },
                               pinned: AnyView(ScopedSearch(store: policy, id: "plugins", prompt: "Search plugins and MCP servers")), searchHelp: "Search plugins and MCP servers"),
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
                       footer: "Your Frontdesk cards, and what agents asked each other. What waits on your yes is in Approvals.",
                       search: "Search cards and asks", read: QueueCatalog.groups),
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
                                                       prompt: search)), searchHelp: search)
    }
}

struct PolicyPanel: View {
    let concerns: [SwitchboardConcern]
    /// Feeds the Needs-you strip and decides which tabs show.
    @ObservedObject var store: PolicyStore
    /// Fixed-height rendering for snapshots, where a ScrollView would clip.
    var unbounded = false
    /// Draws the header's every button in a picture too.
    static var wholeHeader = false
    /// Pins a tab for snapshots; nil follows the owner's last choice.
    var forcedTab: String? = nil
    @StateObject var heights = TabHeights()
    static let tabKey = "policyPanel.tab"
    @AppStorage(PolicyPanel.tabKey, store: AppDefaults.store) private var storedTab = "agents"

    /// Visible tabs in the owner's order, so a drag in Settings moves the bar at once.
    private var shown: [SwitchboardConcern] {
        let rank = Dictionary(store.tabOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return concerns.filter { $0.id == "approvals" || ($0.isShown() && !store.hiddenTabs.contains($0.id)) }
            .sorted { (rank[$0.id] ?? 99) < (rank[$1.id] ?? 99) }
    }

    /// The chosen tab, with a fallback when Settings hides it.
    private var current: SwitchboardConcern {
        // The Skills tab became Library > Skills.
        let id = (forcedTab ?? storedTab) == "skills" ? "library" : (forcedTab ?? storedTab)
        let tabs = shown
        // Settings opens its own window; only a snapshot still draws it in the panel
        if id == "settings" && forcedTab == nil { return tabs.first { $0.id != "approvals" && $0.id != "settings" } ?? concerns[0] }
        return tabs.first { $0.id == id } ?? tabs.first { $0.id != "approvals" } ?? concerns[0]
    }

    @Environment(\.look) private var look

    private var page: SwitchboardConcern {
        let current = current
        let id = heights.page(for: current.id)
        return unbounded || id == current.id ? current : concerns.first { $0.id == id } ?? current
    }

    var body: some View {
        let page = page
        VStack(spacing: 0) {
            header
            KitRule()
            if page.id == "plugins" {
                ScopedSearch(store: store, id: page.id, prompt: "", scopeOnly: true)
                    .disabled(page.id != current.id)
            } else if page.searchHelp == nil, let pinned = page.pinned { pinned.disabled(page.id != current.id) }
            contentArea
                // the palette floats over the content, so the panel never changes height for it
                .overlay(alignment: .top) {
                    if actions.palette == .keys { PaletteView().padding(.horizontal, PT.gap).padding(.top, 4) }
                    else if actions.palette != nil, !actions.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        BoardResults(tab: current.id).padding(.horizontal, PT.gap).padding(.top, 4)
                    }
                }
            DraftBar(actions: false, policy: store)
            KitRule()
            HintLine()
            KitRule()
            footer
        }
        // every row, switch, section icon, key ring and the palette wear the current space's line colour
        .environment(\.lineSpace, Visibility.space(of: current.id) ?? "")
        .environment(\.hasFooterTip, true)
        .frame(width: PT.width)
        .coordinateSpace(name: ScrollTargets.space)
    }

    @ViewBuilder private var contentArea: some View {
            if unbounded {
                current.content
            } else {
                // Sized to the content, up to the screen cap, so a short tab
                // does not leave the popover padded with space.
                TabStage(tab: current.id, content: current.content, heights: heights)
                    .frame(width: PT.width, height: min(max(heights.height(for: current.id), 120), PT.maxHeight))
                    .clipped()
                    .scrollContentFrame(local: true)
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: sc(9)) {
                TileBars(index: tileIndex).animation(Motion.fast, value: tileIndex)
                if current.id == "settings" {
                    Text("Switchboard").font(PT.title)
                    Spacer(minLength: 8)
                } else {
                    BoardField(tab: current.id, help: current.searchHelp, store: store)
                        .disabled(page.id != current.id)
                    Spacer(minLength: sc(16)).frame(width: sc(16))
                }
                if !unbounded || Self.wholeHeader {
                    let places = recents
                    headerIcon("clock.arrow.circlepath", on: showRecent, ring: "hdr.recent", help: "Recent pages") { showRecent.toggle() }
                        .disabled(places.isEmpty)
                        .popover(isPresented: $showRecent, arrowEdge: .bottom) {
                            KitPickList(items: places) { $0.act(); showRecent = false }.environment(\.look, look)
                        }
                    headerIcon("pin.square", ring: "hdr.pindesk",
                               help: "Pin to the desktop ⌘D") {
                        DeskPanels.shared.pin(.tab, current.id)
                    }
                    // pinned open: a click outside no longer closes the panel (⌘P)
                    headerIcon(pin.on ? "pin.fill" : "pin", on: pin.on, ring: "hdr.pinopen",
                               help: pin.on ? "Let the panel close ⌘P" : "Keep the panel open ⌘P") {
                        actions.runners["panel.pinopen"]?()
                    }
                }
                // ⓘ keeps the key hints up on every tab; holding ⌘ shows them for a moment
                headerIcon(actions.hintsPinned ? "info.circle.fill" : "info.circle", on: actions.hintsPinned, ring: "hdr.hints",
                           help: actions.hintsPinned ? "Hide the key hints" : "Show the key hints") {
                    actions.hintsPinned.toggle()
                }
                ForEach(shown.filter { Visibility.space(of: $0.id) == nil }) { c in
                    headerIcon(c.icon, on: c.id == current.id, ring: c.id, help: c.title) { open(c) }
                }
            }
            .frame(height: sc(42))
            let destinations = navSpaces
            // Let the station row and the viewport change height in the same update.
            let landedSpace = Visibility.space(of: page.id)
            let stationRow = destinations.first { $0.id == landedSpace }.map { $0.tabs.count > 1 } ?? false
            LineNav(spaces: destinations, space: Visibility.space(of: aimed.id), tab: aimed.id,
                     ringedSpace: keys.zone == .spaces ? keys.spacePick : nil, ringedTabs: keys.zone == .tabs,
                     stationRow: stationRow,
                     pickSpace: pickSpace, pickTab: pickTab, scrollSpaces: scrollSpaces, scrollTabs: scrollTabs)
            if keys.jumping && !unbounded { jumpStrip.padding(.top, 6) }
            if actions.showHints { HintStrip().padding(.top, 6) }
        }
        .padding(.horizontal, PT.gap)
        .padding(.bottom, 4)
    }

    @State private var showRecent = false
    /// The pages opened lately, latest first, without the one on screen.
    private var recents: [KitPickItem] {
        Visibility.recentTabs.filter { $0 != current.id }.prefix(8).compactMap { id in
            shown.first { $0.id == id }.map { c in
                KitPickItem(icon: c.icon, title: c.title, detail: Visibility.spaces.first { $0.tabs.contains(id) }?.title) { open(c) }
            }
        }
    }
    @ObservedObject private var aim = TabAim.shared
    @ObservedObject private var keys = PanelKeys.shared
    @ObservedObject private var pin = PanelPin.shared
    @ObservedObject private var actions = ActionRegistry.shared

    /// After ⌘⌘: each tab's letter. A letter jumps there; Escape or ⌘⌘ again stops listening.
    private var jumpStrip: some View {
        let items = shown.compactMap { c in JumpLetters.letter(for: c.id).map { (c, $0) } }
        return FlowLayout(spacing: 8) {
            ForEach(items, id: \.0.id) { c, l in
                HStack(spacing: 4) {
                    KeyPill(text: String(l).uppercased())
                    Text(c.title).font(PT.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The tab the bars at the top show: the one being moved to, or the open one.
    private var aimed: SwitchboardConcern {
        guard forcedTab == nil, let t = aim.tab else { return current }
        return shown.first { $0.id == t } ?? current
    }

    private func open(_ c: SwitchboardConcern, rest: TimeInterval = TabAim.click) {
        if c.id == "settings" { SettingsWindow.shared.show(); return }
        aim.go(c.id, rest: rest) {
            guard c.id != current.id else { return }
            MainWatch.mark("tab switch: \(c.id)")
            storedTab = c.id
            Visibility.rememberTab(c.id)
            TabAim.afterLanding(on: c.id) { MainWatch.timed("refresh: \(c.id)") { c.refresh() } }
        }
    }

    /// A small icon button in the header's right cluster; lit in the line colour when it is switched on.
    private func headerIcon(_ symbol: String, on: Bool = false, ring: String, help: String,
                            action: @escaping () -> Void) -> some View {
        let tint = look.line(Visibility.space(of: current.id) ?? "").color
        return Button(action: action) {
            Image(systemName: symbol).font(.sbIcon(12, weight: .medium))
                .frame(width: sc(26), height: sc(26)).contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle())
        .foregroundStyle(on ? tint : Color.secondary)
        .keyRing(keys.zone == .spaces && keys.spacePick == ring, radius: 5, tint: tint)
        .footerTip(help).accessibilityLabel(help)
    }

    /// Spaces that have at least one visible tab, with those tabs in the owner's order.
    private var spaces: [(id: String, title: String, icon: String, tabs: [SwitchboardConcern])] {
        Visibility.spaces.compactMap { s in
            let tabs = shown.filter { s.tabs.contains($0.id) && $0.id != "approvals" }
                + shown.filter { s.tabs.contains($0.id) && $0.id == "approvals" }
            return tabs.isEmpty ? nil : (s.id, s.title, s.icon, tabs)
        }
    }

    private var currentSpaceTabs: [SwitchboardConcern] {
        spaces.first { $0.id == Visibility.space(of: aimed.id) }?.tabs ?? []
    }

    /// Which of the header tile's bars stands tall: the current space's place among the five, or -1 outside them.
    private var tileIndex: Double {
        Double(Visibility.spaces.firstIndex { $0.id == Visibility.space(of: aimed.id) } ?? -1)
    }

    private var navSpaces: [NavSpace] {
        spaces.map { s in
            NavSpace(id: s.id, title: s.title, tabs: stations(s.tabs).map { c in
                // a station that stands for a shelf of tabs wears the worst of their marks
                guard Visibility.shelf.contains(c.id) else {
                    return NavTab(id: c.id, title: c.title, icon: c.icon, help: c.subtitle, badge: c.badge(), problem: store.problemLevels[c.id])
                }
                let on = s.tabs.filter { Visibility.shelf.contains($0.id) }
                return NavTab(id: "reference", title: Names.tab("reference"), icon: Icons.tab["reference"]!,
                              help: on.map(\.title).joined(separator: ", "), problem: on.compactMap { store.problemLevels[$0.id] }.max())
            })
        }
    }

    /// The tabs a row of stations stops at, the shelf's counted once.
    private func stations(_ tabs: [SwitchboardConcern]) -> [SwitchboardConcern] {
        Visibility.stations(tabs.map(\.id), current: aimed.id).compactMap { id in tabs.first { $0.id == id } }
    }

    private func pickSpace(_ id: String) { pickSpace(id, rest: TabAim.click) }
    private func pickSpace(_ id: String, rest: TimeInterval) {
        guard let s = spaces.first(where: { $0.id == id }) else { return }
        let last = Visibility.lastTab(in: s.id)
        open(s.tabs.first { $0.id == last } ?? s.tabs[0], rest: rest)
    }

    private func pickTab(_ id: String) { pickTab(id, rest: TabAim.click) }
    private func pickTab(_ id: String, rest: TimeInterval) {
        if let c = stations(currentSpaceTabs).first(where: { Visibility.station(of: $0.id) == Visibility.station(of: id) }) { open(c, rest: rest) }
    }

    private func scrollSpaces(_ by: Int) {
        let ids = spaces.map(\.id)
        // from Settings, which sits outside the spaces, forward enters the first and back the last
        let at = Visibility.space(of: aimed.id)
        let next = at.flatMap { stepped(ids, from: $0, by: by) } ?? (at == nil ? (by > 0 ? ids.first : ids.last) : nil)
        guard let next else { return }
        pickSpace(next, rest: TabAim.scroll)
    }

    private func scrollTabs(_ by: Int) {
        let tabs = stations(currentSpaceTabs).map(\.id)
        guard let next = stepped(tabs, from: aimed.id, by: by) else { return }
        pickTab(next, rest: TabAim.scroll)
    }

    @ObservedObject private var drafts = Drafts.shared

    /// The build's id from Info.plist (26-Dec-11_14-52), or the commit for a build made before the stamp.
    static let buildStamp: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["SBBuildStamp"] as? String ?? info["CFBundleVersion"] as? String ?? "dev"
    }()
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

    /// "⏱ Read 2m ago   📁 ~/.claude": when the tab's data was read and what it comes from.
    /// Either half is left out when the tab has nothing true to put there.
    /// The age is redrawn by the panel's 30-second ticker, which runs only while the panel is open.
    private func restingFacts(_ read: Date?) -> some View {
        HStack(spacing: sc(12)) {
            if let d = read {
                HStack(spacing: 5) {
                    Image(systemName: "stopwatch").font(.sbIcon(9))
                    Text("Read " + age(d)).monospacedDigit()
                        .help(d.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if let dep = current.dependsOn {
                HStack(spacing: 5) {
                    Image(systemName: dep.icon).font(.sbIcon(9))
                    Text(dep.text)
                }
            }
        }
        .font(PT.caption).foregroundStyle(look.faint.color).lineLimit(1)
    }

    /// What the tab's data is and how old it is on the left; the build and reload on the right.
    /// What a key just did shows on the hint line above, and the tab's own explanation is in its tooltip.
    private var footer: some View {
        Group {
            if !drafts.changed.isEmpty { DraftActions(policy: store).transition(.opacity) }
            else {
                ReadProgress(current: current, store: store, heights: heights, content: restingFooter)
                    .id(current.id).transition(.opacity)
            }
        }
        .padding(.horizontal, PT.gap)
        .frame(height: sc(34))      // one height, so a first change does not move the panel
        .animation(Motion.fast, value: drafts.changed.isEmpty)
    }

    // Only this tab's footer needs to hear that a read started or finished without changes.
    private struct ReadProgress<Content: View>: View {
        let current: SwitchboardConcern
        @ObservedObject var store: PolicyStore
        let heights: TabHeights
        let content: (Date?, Date?) -> Content
        @State private var busySince: Date?
        @State private var lastRead: Date?

        private var busy: Bool {
            let id = current.id
            let machine = ["system", "remote", "tailscale"].contains(id) || SystemTabView.groupHome.values.contains(id)
            return store.catalogReading.contains(id) || (machine && store.systemRefreshing)
        }

        var body: some View {
            content(busySince, lastRead ?? current.readAt())
                .onChange(of: busy, initial: true) { _, reading in
                    busySince = reading ? busySince ?? Date() : nil
                }
                .onReceive(store.catalogProgress) { id in
                    guard id == current.id, heights.presented else { return }
                    lastRead = current.readAt()
                    busySince = busy ? busySince ?? Date() : nil
                }
                .onReceive(heights.reopened) {
                    lastRead = current.readAt()
                    busySince = busy ? Date() : nil
                }
        }
    }

    private func restingFooter(_ busySince: Date?, _ read: Date?) -> some View {
        HStack(spacing: 6) {
            restingFacts(read)
            Spacer(minLength: 4)
            // A Machine read can take a minute; the spinner says the click was heard.
            if let since = busySince { PendingMark(since: since, help: "Reading") }
            // which build is running, so a report or a phone call can name it
            Text(Self.buildStamp).font(PT.caption).monospacedDigit().foregroundStyle(look.faint.color)
                .help("Build \(Self.buildStamp), version \(Self.version)")
            Button { store.expireCatalog(current.id); current.refresh() } label: {
                Image(systemName: "arrow.clockwise").font(.sbIcon(11))
            }
            .buttonStyle(.borderless)
            .footerTip("Reload this tab")
        }
    }
}

// ── The Agents concern: the policy store, with its scope picker ────────────

/// The policy store across three tabs: what agents may do, how they work, and the models on this Mac.
/// A setting is on exactly one of them, and a group nobody placed stays on Permissions.
enum PolicyPart: String, CaseIterable {
    case permissions = "agents", house, models = "localmodels"
    static func of(_ i: PolicyItem) -> PolicyPart {
        if i.key == "model.heavy_local" { return .models }
        return ["Git and PRs", "Gates"].contains(i.group) ? .house : .permissions
    }
}

struct AgentsTabView: View {
    @ObservedObject var store: PolicyStore
    var part: PolicyPart = .permissions

    /// The groups of this tab, without the rules its board holds.
    private var groups: [(name: String, items: [PolicyItem])] {
        guard store.loadedScope == store.scope else { return [] }
        return store.groups.compactMap { g in
            let items = g.items.filter { PolicyPart.of($0) == part && !PermissionBoard.holds($0) && (store.scopeIsProject || !PolicyItem.isUsageLimit($0)) }
            return items.isEmpty ? nil : (g.name, items)
        }
    }

    var body: some View {
        KitBoardPage {
            TabShapeHeader(tab: part.rawValue, store: store)
        } rows: {
            // A write's refusal shows on its own row; this line is only for the
            // store itself failing to load.
            if let e = store.error {
                ReadingStatus(state: store.items.isEmpty ? .failed(e) : .stale(store.loadedAt ?? store.now, e),
                              retry: { store.reload() })
                    .padding(.horizontal, 4)
            }
            // Rows read for another scope are not shown as this one's while the read runs.
            if store.error == nil && (store.loadedScope != store.scope || (store.loading && store.items.isEmpty)) {
                ReadingStatus(state: .loading).padding(.horizontal, 4)
            } else if store.error == nil && store.scopeIsProject && !store.visibleItems.contains(where: { PolicyPart.of($0) == part }) {
                Text("Nothing here can be overridden per repository.")
                    .font(PT.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            // What a Usage tab sets is left to that tab. One repository's override of it has no other place, so it shows here.
            let board = part == .permissions && store.loadedScope == store.scope ? PermissionBoard.rules(store) : []
            if !board.isEmpty { PermissionBoard(read: board, store: store) }
            if part != .models { ForEach(groups, id: \.name) { g in PolicyGroupView(name: g.name, items: g.items, store: store) } }
            // What is loaded now, the same rows Services lists. One Mac has one set, whatever the scope.
            if part == .models {
                let mac = store.systemGroups.first { $0.title == "Models" }
                LocalModelsLive(store: store, settings: groups.flatMap(\.items), server: (mac?.rows ?? []).filter { $0.key == "models-ollama" })
                if let g = mac, case let rows = g.rows.filter({ $0.key != "models-ollama" }), !rows.isEmpty || g.status != nil {
                    KitFoldSection(title: "Memory", icon: "gauge.with.dots.needle.50percent", count: rows.count, lamp: SectionState.lamp(for: rows)) {
                        if let st = g.status { ReadingStatus(state: st, retry: { store.requestSystemRefresh() }).padding(.horizontal, 4) }
                        Card {
                            let columns = SystemRowView.Columns(rows)
                            KitRows(items: rows) { SystemRowView(row: $0, store: store, columns: columns).equatable() }
                        }
                    }
                }
            }
        }
        .modifier(FollowsRules(policy: store))
    }
}

// ── The Machine concern: the bar's system switches ─────────────────────────

struct SystemTabView: View {
    @ObservedObject var store: PolicyStore
    @Environment(\.arrival) private var arrival
    @State private var version = 0
    /// Which of the store's group lists this tab draws with the shared rows.
    enum Source: Equatable { case machine, remote, tailscale, approvals, catalog(String) }
    var source: Source = .machine
    @State private var pointedRow: String? = PicturePoint.row

    /// Machine groups that live on another tab now, by that tab's id. The
    /// snapshot still builds them; only where they are drawn changes.
    static var groupHome: [String: String] { Visibility.groupTab.filter { $0.value != "system" } }

    /// The tab's id, which keys its folds, its shape and its search.
    private var tabID: String {
        switch source {
        case .machine: return "system"
        case .remote: return "remote"
        case .tailscale: return "tailscale"
        case .approvals: return "approvals"
        case .catalog(let id): return id
        }
    }

    /// The groups a list tab draws once Settings' hidden sections and the scope filter are applied.
    static func visible(_ groups: [SystemGroup], tab: String, hidden: Set<String>, scope: String) -> [SystemGroup] {
        let chosen = KitScope(key: scope)
        return groups.compactMap { g in
            if hidden.contains(tab + "::" + g.title) { return nil }
            switch chosen {
            case .all: return g
            case .everywhere: return g.title.hasPrefix("Project") ? nil : g
            case .project(let root):
                guard g.title.hasPrefix("Project") else { return nil }
                // a row names its project in its opened details
                let mine = g.rows.filter { r in r.children.contains { $0.label == "Project" && $0.note == abbreviateHome(root) } }
                return mine.isEmpty ? nil : SystemGroup(title: g.title, rows: mine, status: g.status)
            }
        }
    }

    /// The projects a list tab's sections name, for its scope menu: each project once, as a full path.
    static func projects(in groups: [SystemGroup]) -> [String] {
        let home = NSHomeDirectory()
        let named = groups.filter { $0.title.hasPrefix("Project") }.flatMap { g in
            g.rows.flatMap { r in r.children.filter { $0.label == "Project" }.map(\.note) }
        }
        return Array(Set(named.map { $0.hasPrefix("~") ? home + $0.dropFirst() : $0 }))
    }

    /// One section alone, in a window of its own; nil draws the whole tab.
    @Environment(\.onlySection) private var only

    /// The sections drawn: every one of the tab's, or the one chosen for a window.
    private var sections: [ShapedSection] { only.map { t in all.filter { $0.title == t } } ?? all }

    /// The sections the owner reads: the reader's groups, shaped by the tab, with a long list cut to a preview.
    private var all: [ShapedSection] {
        let shape = TabShapes.of(tabID, store: store)
        let query = only == nil ? store.queries[tabID] ?? "" : ""
        switch source {
        case .machine: return shape.plan(Catalog.filter(store.systemGroups.filter { SystemTabView.groupHome[$0.title] == nil }, query))
        case .remote: return shape.plan(Catalog.filter(store.remoteGroups, query))
        case .tailscale: return shape.plan(Catalog.filter(store.tailscaleGroups, query))
        case .approvals: return shape.plan(Catalog.filter(store.needGroups, query))
        case .catalog(let id):
            // a search or a scope chosen in the panel is the panel's own; a section's window shows all of it
            let q = only == nil ? store.queries[id] ?? "" : ""
            let moved = store.systemGroups.filter { SystemTabView.groupHome[$0.title] == id }
            // Sections titled "Project …" apply in one repo; the scope filter picks them in or out.
            let scoped = Self.visible(moved + (store.catalogs[id] ?? []), tab: id, hidden: store.hiddenSections,
                                      scope: only == nil ? store.queries[id + "::scope"] ?? "all" : "all")
            let planned = shape.plan(Catalog.filter(scoped, q))
            return q.isEmpty ? planned.map { previewed($0, tab: id) } : planned
        }
    }

    /// A section cut to its first rows plus "Show all"; its count and lamp still read every row.
    private func previewed(_ s: ShapedSection, tab: String) -> ShapedSection {
        var out = s
        out.rows = Catalog.preview(s.group, tab: tab, store: store).rows
        out.count = s.count ?? s.rows.count
        out.lamp = s.lamp ?? SectionState.lamp(for: s.rows)
        return out
    }

    private var retryable: Bool {
        switch source {
        case .machine, .remote, .tailscale: return true
        default: return false
        }
    }

    /// Words for an empty tab: nothing waiting, no search match, or still reading.
    @ViewBuilder private var emptyLine: some View {
        switch source {
        case _ where only != nil: Text("Nothing here now").font(PT.caption).foregroundStyle(.secondary)
        case _ where !(store.queries[tabID] ?? "").isEmpty:
            Text("Nothing matches here.").font(PT.caption).foregroundStyle(.secondary)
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
        // A desk section follows the same list even though it has no tab header.
        let catalogVersion = version
        let sections = MainWatch.timed("sections: \(tabID)") { self.sections }
        KitBoardPage {
            if only == nil { TabShapeHeader(tab: tabID, store: store, version: catalogVersion) }
        } rows: {
            if sections.isEmpty { emptyLine.padding(.horizontal, 4) }
            // the Session group shows at once, so the tab is never empty while the first read runs
            else if case .machine = source, !store.systemReadOnce { ReadingStatus(state: .loading).padding(.horizontal, 4) }
            ForEach(sections) { sec in
                KitFoldSection(title: sec.title, icon: sec.icon, count: sec.count ?? SectionState.count(of: sec.rows),
                               lamp: sec.lamp ?? SectionState.lamp(for: sec.rows), words: sec.words) {
                    if let st = sec.status {
                        // Machine and Remote groups re-read through the snapshot; a list tab's own sections have no retry here.
                        ReadingStatus(state: st, retry: retryable ? { store.requestSystemRefresh() } : nil).padding(.horizontal, 4)
                    }
                    if !sec.rows.isEmpty {
                        Card {
                            let columns = SystemRowView.Columns(sec.rows)
                            KitRows(items: sec.rows) { SystemRowView(row: $0, store: store, columns: columns).equatable() }
                        }
                    }
                }
                .transition(Motion.arrive)
            }
        }
        // a tab's first read lands as its sections arrive; later reads change values in place
        .animation(Motion.slow, value: sections.isEmpty)
        .environment(\.pointedRow, $pointedRow)
        .onReceive(store.catalogChanges) { tabs in
            if tabs.contains(tabID), arrival?.active != false { version = store.catalogVersions[tabID] ?? 0 }
        }
        .onReceive(arrival?.resumed ?? PassthroughSubject<Void, Never>()) {
            version = store.catalogVersions[tabID] ?? 0
        }
        .onAppear { version = store.catalogVersions[tabID] ?? 0 }
    }
}

/// The focal strip and the summary line a tab's shape gives it, above its sections. A tab on the default shape draws neither.
struct TabShapeHeader: View {
    let tab: String
    @ObservedObject var store: PolicyStore
    var version = 0

    var body: some View {
        let shape = TabShapes.of(tab, store: store)
        let bits = shape.summary()
        if let focal = shape.focal { LeadsTab { focal() } }
        if !bits.isEmpty { KitSummaryLine(bits: bits) }
    }
}

// ── One group: a tracked header over a rounded card of rows ────────────────

private struct PolicyGroupView: View {
    let name: String
    let items: [PolicyItem]
    @ObservedObject var store: PolicyStore

    var body: some View {
        // a folded plate still says when something in it is not at its default
        KitFoldSection(title: name, count: items.count, lamp: items.contains { !$0.isDefault } ? .changed : nil) {
            Card {
                KitRows(items: items) { RuledRow(item: $0, policy: store, mark: Names.policyMark($0.key)) }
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

/// The heading over a group of rows: the Kit's section plate.
struct GroupHeader: View {
    let name: String
    var body: some View { KitSection(title: name) }
}

/// The surface a group of rows sits on: the Kit's card.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { KitCard { content } }
}

// ── A system row: the dropdown Switchboard's row, as a panel row ───────────

struct SystemRowView: View, Equatable {
    @Environment(\.pointedRow) private var pointedRow
    @Environment(\.lineSpace) private var lineSpace
    /// This row has a point of its own in the picture above the list.
    private var pictured: Bool { row.presence != nil || row.phone["next_run"] != nil }
    let row: SystemRow
    /// What a click does goes through the store; nothing the row draws is read from it, so a change to
    /// the store never redraws a row. The one thing it draws from the store, the clock, is `clock`.
    let store: PolicyStore
    /// The store's clock for a row counting down to a timed flip; the same fixed value for every other row.
    private let clock: Date
    @Environment(\.panelSpace) private var panelSpace
    @Environment(\.look) private var look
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
    var columns = Columns()

    /// What the rows of one card share, so their state words line up: the width of the widest
    /// slot of buttons, and whether any row ends in a chevron.
    struct Columns {
        var slot: CGFloat = 0
        var tail = false
        init() {}
        init(_ rows: [SystemRow]) {
            let most = rows.map { r in
                (r.timerKey != nil ? 1 : 0) + r.buttons.count + (r.link != nil ? 1 : 0)
                    + (r.buttonLabel != nil && r.action != nil ? 1 : 0)
            }.max() ?? 0
            slot = most > 0 ? CGFloat(most) * si(18) + CGFloat(most - 1) * sc(4) : 0
            tail = rows.contains { !$0.children.isEmpty || $0.menu != nil }
        }
    }

    init(row: SystemRow, store: PolicyStore, indent: CGFloat = 0, columns: Columns = Columns()) {
        self.row = row
        self.store = store
        self.clock = row.timer == nil ? .distantPast : store.now
        self.indent = indent
        self.columns = columns
        // Headless --expand opens the top rows only, so nested lists stay folded.
        _expanded = State(initialValue: (SystemRowView.startExpanded && indent == 0) || row.startsOpen)
        _failure = State(initialValue: row.failure)
    }

    /// Two rows that read the same on screen are the same row: a re-read that changed nothing redraws nothing.
    static func == (a: SystemRowView, b: SystemRowView) -> Bool {
        a.indent == b.indent && a.columns.slot == b.columns.slot && a.columns.tail == b.columns.tail
            && a.clock == b.clock && a.row.signature == b.row.signature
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
            line
                // The whole row is the target for a row that opens something;
                // the small chevron alone was too hard to hit.
                .onTapGesture {
                    if opens { withAnimation(Motion.slow) { expanded.toggle() } }
                    else { clickAction?() }
                }
                .help(row.presence == nil ? (healthy ? row.note + "\n" + row.tip : row.tip) : WebNode(row).help)
                .background {
                    if pictured && pointedRow.wrappedValue == row.id {
                        RoundedRectangle(cornerRadius: look.radius.card).fill(look.line(lineSpace).color.opacity(0.18))
                    }
                }
                .onHover { inside in
                    guard pictured else { return }
                    if inside { pointedRow.wrappedValue = row.id } else if pointedRow.wrappedValue == row.id { pointedRow.wrappedValue = nil }
                }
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
                    if let id = row.message { KitRule(); KitLetters(id: id) }
                    let words = row.children.filter { $0.reading != nil }
                    if !words.isEmpty {
                        KitRule()
                        KitReading(text: words.first { $0.reading == .text }?.note,
                                   facts: words.filter { $0.reading == .fact }.map { ($0.label, $0.note) })
                    }
                    ForEach(row.children.filter { $0.reading == nil }) { child in
                        KitRule()
                        AnyView(SystemRowView(row: child, store: store, indent: indent + 14).equatable())
                    }
                }
                .background(look.cardHover.color.opacity(0.35))
            }
        }
        .revealFlash(row.key)
        .id(row.key ?? row.label)
        .background {
            if row.key == "tail-unused" {
                Color.clear.onReceive(Reveal.shared.$key) { key in
                    if row.children.contains(where: { $0.key == key }) { expanded = true }
                }
            }
        }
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

    /// The row in the Kit's grammar: a mark, the name with its note, a control, a state word,
    /// and a slot of small buttons that shows on hover or when the keyboard is on the row.
    private var line: some View {
        let timerActive = row.timer != nil && row.timerKey != nil
        let brief = (row.presence == .online || row.presence == .away)
            && (row.id.hasPrefix("host-") ? row.presence == .online : ["online","offline","yours · online","yours · offline"].contains(row.note))
        let detail = timerActive || row.note.isEmpty || brief || (healthy && row.key == "remote-health") ? nil : Names.rowNote(row.note)
        let pendingSince = pendingFlip?.since ?? (busyButton != nil ? busySince : nil)
        let failed = failure.map { f in
            KitFailure(message: f, retry: row.isSwitch ? { flip(to: !row.isOn) } : nil, dismiss: { failure = nil })
        }
        var r = KitSettingRow(key: "sys-" + (row.key ?? row.label) + "-\(Int(indent))", keys: keyActions,
                              mark: deviceIcon.map { KitMark.symbol($0) } ?? KitMark.none, name: row.label,
                              subtitle: detail, subtitleLines: row.noteLines, state: stateWord, note: timerNote,
                              failure: failed, pending: pendingSince, indent: indent > 0, below: progressTrack,
                              control: { controlView }, slot: { slotButtons })
            .tuned { base in
                var t = base.copying(row.copies)
                    .wrapsName(!row.labelIsName)
                    .struckThrough(row.struck)
                    .dimmedName(row.isSwitch && !row.enabled)
                    .selectableText(readOnly)
                    .slotAlwaysShown(slotStaysVisible)
                    .withoutControl(!hasControlColumn)
                    .slotMinWidth(columns.slot)
                if row.choices != nil { t = t.controlWidth(PT.control) }
                if opens {
                    t = t.trailing(Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold))
                        .foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: si(12)))
                } else if let menu = row.menu {
                    t = t.trailing(Button { menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) } label: {
                        Image(systemName: "chevron.down").font(.sbIcon(9, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: si(12))
                    }.buttonStyle(.plain))
                } else if columns.tail {
                    t = t.trailing(Color.clear.frame(width: si(12), height: 0))
                }
                return t
            }
        return r
    }

    /// The track under a row's name for something arriving: the week bar's strip, in the held colour while it waits.
    private var progressTrack: AnyView? {
        guard let p = row.progress else { return nil }
        let hue = row.progressHeld ? look.rings.model : look.rings.short
        return AnyView(KitWeekBar(ring: KitRing(pct: Int((p * 100).rounded()), hue: hue), size: .strip).padding(.trailing, sc(4)))
    }

    /// A button that carries a decision or a labelled word stays in view; the rest wait for the pointer.
    private var slotStaysVisible: Bool {
        if row.presence != nil || row.buttonsShown { return true }
        if row.buttons.contains(where: { $0.words || $0.label == "Approve" || $0.label == "Deny" }) { return true }
        // a row with nothing else to act on keeps its buttons in view
        return stateWord == nil && !hasControlColumn && !opens && row.menu == nil
    }

    /// Whether the row has a control of its own (a switch or a choice), not just a state word and buttons.
    private var hasControlColumn: Bool {
        if opens || (row.buttonLabel != nil && row.action != nil) { return false }
        return row.choices != nil || row.isSwitch
    }

    /// The second line of a switch with a timer running: where it goes back to, with a way to cancel.
    private var timerNote: RowNote? {
        guard let t = row.timer, let key = row.timerKey else { return nil }
        return .snoozed(text: "→ \(t.restoreOn ? "On" : "Off") in \(countdown(to: t.until, now: clock))",
                        cancel: { store.cancelSystemTimer(key) })
    }

    private var healthy: Bool {
        switch row.key {
        case "tail-state": return row.word == "Running"
        case "tail-rules", "tail-list": return row.word == "On"
        case "remote-health": if case .ok = row.state { return true }
        default: break
        }
        return false
    }

    private var stateWord: KitState? {
        guard var word = baseStateWord else { return nil }
        if let own = row.word { word.text = own }
        if healthy {
            word.signal = AnyView(KitLamp(aspect: .clear))
        } else if let presence = row.presence, presence != .approval {
            word.text = WebNode(row).help
            word.signal = AnyView(deviceSignal(presence))
        }
        return word
    }

    private var baseStateWord: KitState? {
        if opens { return row.showsBadge ? Self.badgeWord(row.state) : nil }
        if row.buttonLabel != nil, row.action != nil { return nil }
        if row.choices != nil { return nil }
        if row.isSwitch {
            let shown = pendingFlip?.target ?? row.isOn
            return KitState(shown ? "On" : "Off", dim: !shown)
        }
        if row.menu != nil { return Self.badgeWord(row.state) }
        if let action = row.action, row.enabled {
            var w = Self.badgeWord(row.state)
            w.action = action
            return w
        }
        return row.showsBadge ? Self.badgeWord(row.state) : nil
    }

    /// A dropdown's badge as a word: the number or "On", coloured by what its tint meant (green, amber, red).
    private static func badgeWord(_ state: SystemRow.State) -> KitState {
        switch state {
        case .on(let c): return KitState("On", aspect: aspect(of: c))
        case .off: return KitState("Off", aspect: .idle)
        case .count(let n, let c): return KitState("\(n)", aspect: aspect(of: c))
        case .ok: return KitState("OK", aspect: .clear)
        }
    }

    /// Which signal a tint stands for, told by its hue: red stops, amber cautions, grey says nothing, the rest is clear.
    static func aspect(of tint: NSColor) -> Aspect? {
        var out: Aspect?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            guard let c = tint.usingColorSpace(.sRGB) else { return }
            var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
            if sat < 0.18 { out = nil }
            else if h < 0.04 || h > 0.94 { out = .stop }
            else if h < 0.19 { out = .caution }
            else { out = .clear }
        }
        return out
    }

    @ViewBuilder private var controlView: some View {
        if let choices = row.choices {
            // Up to three words sit side by side; more than that is a menu, as a policy's choices are.
            let pick = Binding(get: { row.selected }, set: { row.onChoose?($0) })
            if choices.count <= PolicyItem.maxSegments {
                KitChoice(title: row.label,
                          options: choices.enumerated().map { ($0.offset, $0.element, Names.optionIcon($0.element, fallback: row.icon ?? "circle")) },
                          value: pick)
                    .disabled(!row.enabled)
            } else {
                KitChoice(title: row.label,
                          options: choices.enumerated().map { ($0.offset, $0.element, Names.optionIcon($0.element, fallback: row.icon ?? "circle")) },
                          value: pick, menu: true)
                    .disabled(!row.enabled)
            }
        } else if row.isSwitch {
            let shown = pendingFlip?.target ?? row.isOn
            KitToggle(isOn: Binding(get: { shown }, set: { flip(to: $0) }), disabled: !row.enabled, locked: pendingFlip != nil)
        }
    }

    /// What the slot holds: the timer, the row's buttons, its link and its one action.
    private var deviceIcon: String? {
        guard let presence = row.presence, presence != .approval else { return row.icon }
        return WebNode.icon(os: row.phone["os"] as? String ?? "")
    }

    private func deviceSignal(_ presence: SystemRow.Presence) -> some View {
        HStack(spacing: sc(4)) {
            if let linked = row.phone["linked"] as? Bool, row.id.hasPrefix("tail-dev-") {
                Image(systemName: linked ? "checkmark.shield.fill" : "shield")
                    .font(.sbIcon(12))
                    .foregroundStyle(linked ? look.line("around").color : look.faint.color)
                    .help(linked ? "On csync’s list" : "Outside csync’s list")
            }
            switch presence {
            case .online, .away:
                KitLamp(aspect: presence == .online ? .clear : .idle, hold: presence == .away)
            case .approval, .invited:
                Image(systemName: "hourglass.circle.fill").foregroundStyle(look.word(.caution).color)
            case .expired, .unknown:
                Image(systemName: presence == .expired ? "exclamationmark.circle" : "questionmark.circle")
                    .foregroundStyle(look.word(.caution).color)
            }
        }
    }

    private var slotButtons: some View {
        HStack(spacing: sc(4)) {
            if let key = row.timerKey { timerMenu(key) }
            ForEach(row.buttons.indices, id: \.self) { i in rowButton(row.buttons[i]) }
            if let link = row.link, let url = URL(string: link) {
                Button { openLink(url) } label: {
                    Image(systemName: "arrow.up.right.square").font(.sbIcon(12))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .footerTip(TranscriptWindow.isHub(url) ? "Open + middle-click for browser" : "Open in the browser")
                .onMiddleClick("link-" + (row.key ?? row.label), space: panelSpace) { NSWorkspace.shared.open(url) }
            }
            if let label = row.buttonLabel, let action = row.action {
                iconButton(Self.symbol(for: label), tip: FooterTips.brief(row.tip, name: label), action: action)
            }
        }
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
        .footerTip(tip).accessibilityLabel(tip)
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
            .footerTip(FooterTips.brief(b.help, name: b.label))
        } else {
            plainRowButton(b)
        }
    }

    @ViewBuilder private func plainRowButton(_ b: RowButton) -> some View {
        let copied = copiedButton == b.label
        let symbol = copied ? "checkmark" : (b.icon ?? Self.symbol(for: b.label))
        let tip = copied ? FooterTips.brief(b.doneTip ?? "Copied") : FooterTips.brief(b.help, name: b.label)
        if b.words {
            Button { press(b) } label: {
                Label(b.label, systemImage: symbol).labelStyle(.titleAndIcon).font(.sb(11))
            }
            .sbControlSize(.small).footerTip(tip).disabled(busyButton != nil)
        } else {
            iconButton(symbol, tip: tip, tint: copied ? look.aspect.clear.color : nil) { press(b) }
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
            Front.activate()
            DispatchQueue.main.async { askFocused = true }
        case .menu:
            break
        case .run(let work):
            let go = { runWork(b, b.doing ?? "\(b.label.lowercased()) \(row.label)", work) }
            if let question = b.confirm { RowConfirm.ask(question, verb: b.label, then: go) } else { go() }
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
                .foregroundStyle(active ? AnyShapeStyle(look.aspect.changed.color) : AnyShapeStyle(.secondary))
        }
        .fixedSize()
        .footerTip(row.isOn ? "Off for a while" : "On for a while")
    }
}

/// The small word beside every switch: "On" or "Off", or "Allowed" or "Blocked" for a permission, a block tinted red.
struct SwitchWord: View {
    let on: Bool
    var permission = false
    @Environment(\.look) private var look

    var body: some View {
        Text(permission ? (on ? "Allowed" : "Blocked") : (on ? "On" : "Off"))
            .font(PT.caption)
            .foregroundStyle(on || !permission ? AnyShapeStyle(.secondary) : AnyShapeStyle(look.word(.stop).color))
    }
}

// ── One row: label and state on the left, the control on the right ─────────

/// Where a row keeps the clock for a timed change: with its other buttons, at its end where its neighbours have a
/// chevron, or nowhere, since a row with rules has them say when.
enum RowClock { case slot, end, none }

struct PolicyRowView: View {
    let item: PolicyItem
    @ObservedObject var store: PolicyStore
    var clock: RowClock = .slot

    /// Reads what this row shows from the store and hands it to the row proper, which is redrawn
    /// only when one of those values changed: a change to another row, or to nothing this row shows,
    /// costs a comparison here and no drawing.
    var body: some View {
        PolicyRowContent(item: item, store: store, pendingChange: store.pending[item.key], failureText: store.failures[item.key],
                         // the clock matters only to a row counting down to a timed change
                         now: item.snooze == nil ? .distantPast : store.now,
                         scopeIsProject: store.scopeIsProject, hasOwn: store.hasOwnValue(item), clock: clock)
            .equatable()
    }
}

struct PolicyRowContent: View, Equatable {
    let item: PolicyItem
    /// Used for what a click does; never read while drawing, so it is left out of the comparison.
    let store: PolicyStore
    let pendingChange: PendingChange<PolicyValue?>?
    let failureText: String?
    let now: Date
    let scopeIsProject: Bool
    let hasOwn: Bool
    let clock: RowClock
    /// A number waiting out its pause before it is written; this row alone watches it.
    @ObservedObject private var stage: StagedValue
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @State private var draft: Double = 0
    @State private var dragging = false

    init(item: PolicyItem, store: PolicyStore, pendingChange: PendingChange<PolicyValue?>?, failureText: String?,
         now: Date, scopeIsProject: Bool, hasOwn: Bool, clock: RowClock = .slot) {
        self.item = item
        self.store = store
        self.pendingChange = pendingChange
        self.failureText = failureText
        self.now = now
        self.scopeIsProject = scopeIsProject
        self.hasOwn = hasOwn
        self.clock = clock
        _stage = ObservedObject(wrappedValue: store.stage(item.key))
    }

    static func == (a: PolicyRowContent, b: PolicyRowContent) -> Bool {
        a.item == b.item && a.pendingChange == b.pendingChange && a.failureText == b.failureText
            && a.now == b.now && a.scopeIsProject == b.scopeIsProject && a.hasOwn == b.hasOwn && a.clock == b.clock
    }

    /// What the row shows: the number waiting to be written, else the value just asked for
    /// while it is being saved, otherwise the stored one.
    private var shown: PolicyValue { stage.value ?? (pendingChange?.target ?? nil) ?? item.value }

    private var rowKey: String { "pol-" + item.key }

    /// The row in the Kit's grammar, with the control the policy's declared type asks for.
    var body: some View {
        Group {
            switch item.kind {
            case .toggle(let on, let off):
                // A permission reads Allowed / Blocked and tints a block; a plain switch reads On / Off.
                KitSettingRow(key: rowKey, keys: keyActions, name: Names.policy(item.key, item.label), subtitle: item.subtitle,
                              value: item.value.cli, state: .switched(on: shown == .text(on), permission: on == "allow"),
                              note: note, failure: failure, pending: pendingChange?.since,
                              control: {
                                  KitToggle(isOn: Binding(get: { shown == .text(on) }, set: { store.set(item, .text($0 ? on : off)) }),
                                            locked: pendingChange != nil)
                              },
                              slot: { clockSlot })
                    .changedDot(changedHelp).tuned(ending)
            case .segmented(let opts):
                KitSettingRow(key: rowKey, keys: keyActions, name: Names.policy(item.key, item.label), subtitle: item.subtitle,
                              value: item.value.cli, note: note, failure: failure, pending: pendingChange?.since,
                              control: {
                                  KitChoice(title: item.label, words: opts, value: Binding(get: { shown.cli }, set: { store.set(item, .text($0)) }),
                                            width: PT.control)
                                      .allowsHitTesting(pendingChange == nil)
                              },
                              slot: { clockSlot })
                    .changedDot(changedHelp).controlWidth(PT.control).tuned(ending)
            case .menu(let opts):
                KitSettingRow(key: rowKey, keys: keyActions, name: Names.policy(item.key, item.label), subtitle: item.subtitle,
                              value: item.value.cli, note: note, failure: failure, pending: pendingChange?.since,
                              control: {
                                  KitChoice(title: item.label, words: opts, value: Binding(get: { shown.cli }, set: { store.set(item, .text($0)) }),
                                            menu: true)
                                      .allowsHitTesting(pendingChange == nil)
                              },
                              slot: { clockSlot })
                    .changedDot(changedHelp).controlWidth(PT.control).tuned(ending)
            case .slider(let lo, let hi, let step, let unit):
                KitSettingRow(key: rowKey, keys: keyActions, name: Names.policy(item.key, item.label), subtitle: item.subtitle,
                       state: KitState(PolicyItem.figure(dragging ? draft : numeric(shown), unit: unit, key: item.key)),
                       note: note, failure: failure, pending: pendingChange?.since,
                       control: {
                           // Snapped by hand rather than with `step:`, which draws a tick
                           // mark per step and turns a 50-100 range into a row of dots.
                           KitStepped(title: item.label, value: numeric(shown), range: lo...hi,
                                      turn: { store.set(item, .number(min(hi, max(lo, numeric(shown) + Double($0) * step)))) }) { Slider(value: Binding(
                               get: { dragging ? draft : numeric(shown) },
                               set: { draft = (($0 - lo) / step).rounded() * step + lo }),
                                  in: lo...hi,
                                  onEditingChanged: { editing in
                                      if editing { draft = numeric(shown); dragging = true }
                                      else { dragging = false; store.set(item, .number(draft)) }
                                  })
                                .sbControlSize(.mini)
                                .tint(look.line(lineSpace).color)
                                // up raises, a twentieth of the range a notch (5 on a percent), as every slider in the app turns
                                .scrollSteps("policy-" + item.key, inContent: true, stepper: .slider()) { by in
                                    let notch = max(step, ((hi - lo) / 20).rounded())
                                    store.set(item, .number(min(hi, max(lo, numeric(shown) - Double(by) * notch))))
                                } }
                       },
                       slot: { clockSlot })
                    .changedDot(changedHelp).controlWidth(KitCol.stepped).tuned(ending)
            case .hours:
                EmptyView()   // drawn as blocks on the Pace tab
            }
        }
        .help(item.help)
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
        case .hours: break
        }
        return k
    }

    private var changedHelp: String? { item.isDefault ? nil : "Changed from the default (\(item.defaultValue.cli))" }

    private var failure: KitFailure? {
        failureText.map { f in
            KitFailure(message: f, retry: { store.retry(item.key) }, dismiss: { store.failures[item.key] = nil })
        }
    }

    // What sits under the label: a pending flip, an override, or nothing.
    private var note: RowNote? {
        if let z = item.snooze, !z.expired {
            return .snoozed(text: "→ \(word(z.then)) in \(countdown(to: z.until, now: now))",
                            cancel: { store.cancelSnooze(item) })
        }
        if scopeIsProject {
            if item.source == "project" {
                return .everywhere(text: "Everywhere is \(word(item.globalValue ?? item.defaultValue))",
                                   reset: { store.reset(item) }, snooze: clock != .none && pendingChange == nil ? AnyView(snoozeMenu) : nil)
            }
            return .follows
        }
        if hasOwn && !item.isDefault {
            return .defaultIs(text: "Default is \(word(item.defaultValue))",
                              undo: { store.reset(item) }, snooze: clock != .none && pendingChange == nil ? AnyView(snoozeMenu) : nil)
        }
        return nil
    }

    /// Whether the clock rides the second line rather than the row's slot.
    private var clockInCaption: Bool {
        if let z = item.snooze, !z.expired { return false }
        if scopeIsProject { return item.source == "project" }
        return hasOwn && !item.isDefault
    }

    /// The timed-change clock in the row's slot, unless the second line already carries it.
    @ViewBuilder private var clockSlot: some View {
        if clock == .slot && !clockInCaption { snoozeMenu }
    }

    private func ending<C: View, S: View>(_ row: KitRow<C, S>) -> KitRow<C, S> {
        guard clock == .end else { return row.withoutSlot(clock == .none) }
        return row.withoutSlot().trailing(Group { if clockInCaption { Color.clear } else { snoozeMenu } }.frame(width: sc(16)))
    }

    /// Where a timed change can go: any other named value, or for a number its default and its top.
    private var snoozeTargets: [PolicyValue] {
        var out = item.options
        if case .slider(_, let hi, _, _) = item.kind { out = [item.defaultValue, .number(hi)] }
        var seen = Set<PolicyValue>()
        return out.filter { $0 != item.value && seen.insert($0).inserted }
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
                    .foregroundStyle(active ? AnyShapeStyle(look.aspect.changed.color) : AnyShapeStyle(.secondary))
            }
            .fixedSize()
            .footerTip("Change later")
        }
    }
}

// ── Small formatting helpers ────────────────────────────────────────────────

private func numeric(_ v: PolicyValue) -> Double {
    if case .number(let d) = v { return d }
    return 0
}

/// The word a person reads for a stored value.
enum PolicyWords {
    static func word(_ v: PolicyValue) -> String {
        guard case .text(let s) = v else { return v.cli }
        return s == "encourage" ? "Prefer" : s.prefix(1).uppercased() + s.dropFirst()
    }
}
private func word(_ v: PolicyValue) -> String { PolicyWords.word(v) }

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
    private let panelHeights = TabHeights()
    /// The app in front when a key opened the panel; Escape hands the keyboard back to it.
    private var cameFrom: NSRunningApplication?
    private var pageWatch: AnyCancellable?
    private var nowWatches = Set<AnyCancellable>()
    private var hookWatch: AnyCancellable?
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
        SessionsStore.shared.refreshIfOlder(than: 30)
        if quick.page == .home { usage.loadCodexCache() }
        if quick.page == .controls || (quick.page == .home && controls.listRequested) { controls.load(devices: false) }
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
                                   help: "\(n) push\(n == 1 ? "" : "es") or ask\(n == 1 ? "" : "s") wait on you", opens: .approvals,
                                   name: "Approvals", state: "\(n) waiting", count: n))
        }
        // the notes side of what needs you: arrivals nobody has looked at, reminders that rang with nobody there, agents' notes
        if chosen.contains(.approvals) {
            out += NotesWaiting.badges(inbox: NotesInbox.shared, notes: NotesStore.shared.notes, ringer: ReminderRinger.shared)
        }
        if chosen.contains(.problems) {
            out += (problemList + Problem.hooks(in: store)).enumerated().map { StatusBadge(problem: $1, index: $0) }
        }
        let down = chosen.contains(.services) ? appServicesDown() : []
        if !down.isEmpty {
            out.append(StatusBadge(id: "down", icon: "bolt.slash.fill", text: "Down: " + down.joined(separator: ", "),
                                   kind: .error, help: "Down: " + down.joined(separator: ", ") + ". Open Services", tab: "runtime",
                                   name: "Services", state: "\(down.count) down", detail: down.joined(separator: ", ")))
        }
        if chosen.contains(.timers) {
            for t in TimerStore.shared.running.prefix(2) {
                out.append(StatusBadge(id: "timer-\(t.id)", icon: Icons.tab["timers"] ?? "timer",
                                       text: t.label.isEmpty ? "Timer" : t.label,
                                       kind: .info, help: "Open Timers", tab: "timers", until: t.fireAt,
                                       name: t.label.isEmpty ? "Timer" : t.label))
            }
            for (i, f) in appTimedFlips().enumerated() {
                // "Keep Awake off in 20m": the switch and what it does is the name, the wait is the state
                let cut = f.range(of: " in ", options: .backwards)
                out.append(StatusBadge(id: "flip-\(i)", icon: "timer", text: f, kind: .info, help: "Open Machine", tab: "system",
                                       name: cut.map { String(f[..<$0.lowerBound]) } ?? f,
                                       state: cut.map { String(f[$0.upperBound...]) } ?? ""))
            }
            if let n = NotesStore.shared.notes.filter({ ($0.remindAt ?? .distantPast) > Date() }).min(by: { $0.remindAt! < $1.remindAt! }) {
                out.append(StatusBadge(id: "reminder", icon: "bell", text: "\(n.heading) · \(WhenText.describe(n.remindAt!))",
                                       kind: .info, help: "The next note reminder; open Notes", tab: "notes",
                                       name: n.heading, state: WhenText.describe(n.remindAt!)))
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
        usage.$claudeAsOf.combineLatest(usage.$codexAsOf, usage.$claude, usage.$codex)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }
                NowHistory.shared.observeLimits(usage: self.usage, policy: self.store, now: Date())
            }.store(in: &nowWatches)
        store.$systemGroups.sink { groups in
            NowHistory.shared.observe(groups.flatMap(\.rows), tab: "runtime", at: Date())
        }.store(in: &nowWatches)
        store.catalogChanges.filter { $0.contains("schedules") }.sink { [weak store] _ in
            let groups = store?.catalogs["schedules"] ?? []
            NowHistory.shared.observe(groups.filter { $0.status == nil }.flatMap(\.rows), tab: "schedules", at: Date())
        }.store(in: &nowWatches)
        controls.$mac.sink { NowHistory.shared.devices($0, at: Date()) }.store(in: &nowWatches)
        hookWatch = store.catalogChanges.filter { $0.contains("rules") }
            .map { [store] _ in Problem.hooks(in: store) }
            .prepend(Problem.hooks(in: store)).removeDuplicates().dropFirst()
            .sink { [weak self] _ in
                guard let self, self.store.hoverItems.contains(.problems),
                      self.peek?.isShown == true || !self.deskBadges.isEmpty else { return }
                self.quick.badges = self.statusBadges()
            }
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
            // Approvals is a page only while a session waits on one.
            pageWatch = store.$quickPageOrder.combineLatest(store.$hiddenQuickPages, store.$needsWaiting.map { $0 > 0 }.removeDuplicates())
                .sink { [weak self] order, hidden, waiting in
                    let shown = order.filter { !hidden.contains($0) && (waiting || $0 != QuickPage.approvals.rawValue) }
                    self?.quick.pages = (shown.isEmpty ? Array(order.prefix(1)) : shown).compactMap(QuickPage.init(rawValue:))
                }
            // Only the count and the size show in the menu bar, so a session changing state redraws nothing.
            countWatch = SessionsStore.shared.$openCount.removeDuplicates()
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
        let heights = panelHeights
        let host = NSHostingController(rootView: ScaledRoot { PolicyPanel(concerns: concerns, store: store, heights: heights) }.panelSurface())
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = PanelPin.shared.on ? .applicationDefined : .transient
        popover.animates = true
        popover.delegate = self
        // Scrolling over a row of tabs or a slider steps it; anywhere else scrolls as usual.
        panelScroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, self.popover.isShown, let v = self.popover.contentViewController?.view, e.window === v.window else { return e }
            return ScrollTargets.shared.handle(e, in: v) ? nil : e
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
            "panel.search": { reg.open(.all) },
            "panel.close": { [weak self] in self?.popover.performClose(nil) },
            "panel.goto": { reg.open(.goTo) },
            "panel.keys": { reg.open(.keys) },
        ]
        reg.local = { [weak self] word in
            guard let self else { return [] }
            return self.store.localMatches(self.currentTab, word)
        }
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
            switch item.kind {
            case .page: return QuickPage(rawValue: item.id)?.title ?? item.id
            case .section: return DeskSection.parts(item.id)?.title ?? item.id
            case .note: return NotesStore.shared.notes.first { $0.id == item.id }?.heading ?? "Note"
            case .tab, .stack: return self?.concerns.first { $0.id == item.id }?.title ?? item.id
            }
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
            case .section:
                guard let (tab, title) = DeskSection.parts(item.id), DeskSection.source(tab) != nil else { return nil }
                self.concerns.first { $0.id == tab }?.refresh()
                return AnyView(DeskSection(tab: tab, title: title, store: self.store, space: item.space))
            case .note:
                NotesStore.shared.load()
                return AnyView(DeskNote(id: item.id, space: item.space, notes: NotesStore.shared))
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
            Front.activate()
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
            Front.activate()
            show(tab: "notes")
        } else {
            switchTab("notes")
            TabAim.shared.settle()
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

    private var currentTab: String { TabAim.shared.tab ?? AppDefaults.store.string(forKey: PolicyPanel.tabKey) ?? "agents" }

    /// Visible tabs in bar order, with each line rotated to its last-used station.
    private var tabOrder: (tabs: [String], spaces: [[String]]) {
        let rank = Dictionary(store.tabOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let tabs = concerns.filter { $0.id == "approvals" || ($0.isShown() && !store.hiddenTabs.contains($0.id)) }
            .sorted { (rank[$0.id] ?? 99) < (rank[$1.id] ?? 99) }.map(\.id)
        let spaces: [[String]] = Visibility.spaces.compactMap { s in
            let ts = Visibility.stations(tabs.filter(s.tabs.contains), current: currentTab)
            guard !ts.isEmpty else { return nil }
            guard let last = Visibility.lastTab(in: s.id), let i = ts.firstIndex(of: last) else { return ts }
            // Rotate rather than swapping stations so arrow keys still follow the line.
            return Array(ts[i...] + ts[..<i])
        }
        // every visible tab, the shelf's three too, so a letter or the palette reaches each
        return (tabs, spaces)
    }

    /// A held key walks the tabs the way a scroll does: the bars move at once, the content when it rests.
    func switchTab(_ tab: String) {
        if tab == "settings" { SettingsWindow.shared.show(); return }
        guard tab != currentTab else { return }
        TabAim.shared.go(tab, rest: TabAim.key) { [weak self] in
            AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
            Visibility.rememberTab(tab)
            TabAim.afterLanding(on: tab) { self?.concerns.first { $0.id == tab }?.refresh() }
        }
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
        let headerTabs = o.tabs.filter { Visibility.space(of: $0) == nil }
        // the bar's ring walks the spaces, then the header: Settings, pin to desk, pin open, hints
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
        // Tab and ⇧Tab walk the zones from anywhere, a field included; an open note keeps them for its own parts and lists
        if code == kVK_Tab, mods.isEmpty || mods == .shift, !KeyRouter.keepsTab(space: ScrollTargets.space, tab: currentTab) {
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
        if reg.palette == .all, currentTab == "notes", Int(e.keyCode) == kVK_Escape, !reg.query.isEmpty {
            NotesNav.forSpace(ScrollTargets.space).query = ""
        }
        if reg.handle(e) { return true }
        if let tab = panelHeights.preparing, reg.palette == nil {
            // The bars still take navigation immediately. A page key must never
            // run the old page's action while both sets of rows are registered.
            let keys = PanelKeys.shared
            if (keys.zone == .spaces || keys.zone == .tabs),
               [kVK_LeftArrow, kVK_RightArrow].contains(Int(e.keyCode)), zoneKey(e) { return true }
            let order = tabOrder
            let move = PanelNav.move(e, current: currentTab, tabs: order.tabs, spaces: order.spaces, jumping: keys.jumping)
            if case .tab(let next)? = move { switchTab(next); return true }
            if move == PanelNav.Move.none { return true }
            panelHeights.afterPreparation { [weak self, weak window = e.window] in
                guard let self, let window, self.popover.isShown, self.currentTab == tab,
                      window === self.popover.contentViewController?.view.window else { return }
                if !self.handleKey(e) { window.sendEvent(e) }
            }
            return true
        }
        // before the panel's own ⌘F, which would leave the note for the search box
        if KeyRouter.find(e, space: ScrollTargets.space, tab: currentTab) == true { return true }
        if zoneKey(e) { return true }
        let o = tabOrder
        switch PanelNav.move(e, current: currentTab, tabs: o.tabs, spaces: o.spaces, jumping: PanelKeys.shared.jumping) {
        case .tab(let t)?: switchTab(t); return true
        case .close?: popover.performClose(nil); return true
        case .none?: return true
        case .palette(let m)?: reg.open(m); return true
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
        TabAim.shared.drop()
        if popover.isShown {
            AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
            Visibility.rememberTab(tab)
        } else {
            show(tab: tab)
        }
        // a row inside a folded section opens that section for this visit, without changing what the owner folded
        if tab == "approvals" { store.queries[tab] = "" }
        let sections = (store.catalogs[tab] ?? []) + store.systemGroups + store.remoteGroups + store.tailscaleGroups + store.needGroups
        if tab == "controls", key.hasPrefix("ctl-bt-") {
            FoldMemory.shared.reveal(FoldMemory.key(tab, "Radios"))
        }
        if let title = FoldMemory.section(holding: key, in: sections) ?? store.items.first(where: { $0.key == key })?.group {
            FoldMemory.shared.reveal(FoldMemory.key(tab, ShapeMac.home(tab, title)))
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
            if tab == "approvals" { store.queries[tab] = "" }
            AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
            Visibility.rememberTab(tab)
        } else if let tab = attentionTab() {
            if tab == "approvals" { store.queries[tab] = "" }
            AppDefaults.store.set(tab, forKey: PolicyPanel.tabKey)
            Visibility.rememberTab(tab)
        }
        // Picks up a notification setting changed in System Settings. A ringing timer
        // keeps ringing until its Stop is pressed (owner: it stopped after a few seconds).
        TimerStore.shared.checkNotifications()
        let t0 = Date()
        panelHeights.presented = true
        MainWatch.timed("open panel") { popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY) }
        popover.contentViewController?.view.window?.makeKey()
        dlog("policy panel shown in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        NotesSync.shared.sync()
        // Every concern refreshes on open: each is cheap or runs in the
        // background (a Codex re-ask only when its cache is stale).
        store.reload()
        // A tab hidden in Settings is never refreshed, so it costs nothing.
        MainWatch.timed("refresh on open") {
            concerns.filter { !store.hiddenTabs.contains($0.id) }.forEach { $0.refresh() }
        }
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
        ActionRegistry.shared.close()
        panelHeights.presented = false
        // Ordering the window out can leave the slider mounted without a mouse-up.
        Drafts.shared.finishSlide(in: ScrollTargets.space)
        panelHeights.dropKeys()
        TabAim.shared.settle()
        // a section opened by a jump goes back to how the owner left it
        FoldMemory.shared.clearReveals()
        // a number still waiting out its pause is written now, so closing the panel never loses it
        store.flushHeld()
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
    "schedules": ScheduleCatalog.groups,
]

/// `--desk-section TAB::TITLE` and `--desk-note` draw that window's card in place of the panel.
private func deskPicture(store: PolicyStore) -> AnyView? {
    let args = CommandLine.arguments
    func frame<V: View>(_ item: DeskItem, _ title: String, _ card: V) -> AnyView {
        AnyView(DeskFrame(item: item, title: title, inStack: false, first: true, others: { [] }, toggleTop: {}, toggleFold: {}, combine: { _ in },
                          takeOut: {}, close: {}) { card }.frame(width: args.contains("--wide") ? 760 : PT.width, height: 460))
    }
    if let i = args.firstIndex(of: "--desk-section"), i + 1 < args.count, let (tab, title) = DeskSection.parts(args[i + 1]) {
        let item = DeskItem(kind: .section, id: args[i + 1])
        return frame(item, title, DeskSection(tab: tab, title: title, store: store, space: item.space))
    }
    if args.contains("--desk-note"), let n = NotesStore.shared.live.first {
        let item = DeskItem(kind: .note, id: n.id)
        return frame(item, n.heading, DeskNote(id: n.id, space: item.space, notes: NotesStore.shared))
    }
    return nil
}

/// Draws the real panel offscreen, so it can be checked in dark and light
/// without opening anything on the owner's screen. Returns false on failure.
@discardableResult
func snapshotPolicyPanel(to path: String, dark: Bool, scopeDir: String?,
                         tab: String = "agents", system: [SystemGroup] = [], remote: [SystemGroup] = [],
                         tailscale: [SystemGroup] = []) -> Bool {
    let store = PolicyStore()
    if let d = scopeDir, let root = PolicyCLI.root(of: d) { store.scope = .project(root) }
    let r = PolicyCLI.load(store.scope)
    store.applyForSnapshot(items: r.items, projects: r.projects, error: r.error)
    store.systemGroups = system
    store.remoteGroups = remote
    store.tailscaleGroups = tailscale
    if let read = catalogReaders[tab] { store.catalogs[tab] = read() }
    // the live app has read every list tab by the time one is open, and the shelf's cards count the other two
    if Visibility.shelf.contains(tab) { for t in Visibility.shelf where t != tab { store.catalogs[t] = catalogReaders[t]?() } }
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
    if ["usage", "codex"].contains(tab) { usage.reload() }   // file reads only; never starts Codex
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
    // --window-height is a number of points, or "fit": draw tall, then cut the blank rows under the last thing drawn
    let heightArg = argAfter("--window-height")
    let fitHeight = tab == "settings-window" && heightArg == "fit"
    let windowHeight: CGFloat = fitHeight ? 24000 : (heightArg.flatMap { Double($0) }.map { CGFloat($0) } ?? 900)
    let root: AnyView = tab == "settings-window"
        ? AnyView(SettingsWindowView(store: store, tabs: listed).frame(width: 760, height: windowHeight))
        : tab == "scopes" || tab == "scopes-filter"
        ? AnyView(KitScopeMenu.OpenList(mode: tab == "scopes" ? .target : .filter,
                                        projects: store.scopes.compactMap { if case .project(let r) = $0 { return r }; return nil },
                                        choice: PolicyScopeLine.choice(of: store.scope)) { _ in }
              .environment(\.look, Look.signal).environment(\.lineSpace, "claude"))
        : deskPicture(store: store) ?? AnyView(PolicyPanel(concerns: concerns, store: store, unbounded: true, forcedTab: tab))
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
    var shown = rep
    if fitHeight, let data = rep.bitmapData {
        // the last row that differs from the bottom row, plus a margin
        let rowBytes = rep.bytesPerRow, last = rep.pixelsHigh - 1
        var end = last
        while end > 0 && memcmp(data + end * rowBytes, data + last * rowBytes, min(rowBytes, rep.pixelsWide * 4)) == 0 { end -= 1 }
        let keep = min(rep.pixelsHigh, end + 1 + 24)
        if let cut = rep.cgImage?.cropping(to: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: keep)) { shown = NSBitmapImageRep(cgImage: cut) }
    }
    guard let png = shown.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}

/// A list tab's pinned top: an optional search field, then the scope line that filters its sections.
struct ScopedSearch: View {
    @ObservedObject var store: PolicyStore
    let id: String
    let prompt: String
    var scopeOnly = false

    var body: some View {
        VStack(spacing: 0) {
            if !scopeOnly { SearchField(text: Binding(get: { store.queries[id] ?? "" }, set: { store.queries[id] = $0 }), prompt: prompt) }
            KitScopeLine(mode: .filter, projects: SystemTabView.projects(in: store.systemGroups.filter { SystemTabView.groupHome[$0.title] == id } + (store.catalogs[id] ?? [])),
                         choice: Binding(get: { KitScope(key: store.queries[id + "::scope"] ?? "all") },
                                         set: { store.queries[id + "::scope"] = $0.key }), id: id)
        }
    }
}

/// The scope line of the Agents, House rules and Models tabs: where a change is written.
struct PolicyScopeLine: View {
    @ObservedObject var store: PolicyStore
    let part: PolicyPart
    /// A click here writes to the scope it picks, so All is never offered.
    static let mode: KitScopeMenu.Mode = .target

    static func choice(of scope: PolicyScope) -> KitScope {
        if case .project(let root) = scope { return .project(root) }
        return .everywhere
    }

    /// "3 of 17 overridden" in one repository; nothing to say Everywhere.
    private var summary: String? {
        guard store.scopeIsProject, store.loadedScope == store.scope else { return nil }
        let mine = store.visibleItems.filter { PolicyPart.of($0) == part }
        return mine.isEmpty ? nil : "\(mine.filter { store.hasOwnValue($0) }.count) of \(mine.count) overridden"
    }

    var body: some View {
        KitScopeLine(mode: Self.mode,
                     projects: store.scopes.compactMap { if case .project(let r) = $0 { return r }; return nil },
                     choice: Binding(get: { Self.choice(of: store.scope) }, set: { picked in
                         let to: PolicyScope = { if case .project(let r) = picked { return .project(r) }; return .global }()
                         guard to != store.scope else { return }
                         store.scope = to
                         store.reload()
                     }),
                     summary: summary, summaryHelp: "A row with no override follows Everywhere", id: part.rawValue)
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
                .footerTip("Clear")
            }
        }
        .inputBox(focused: focused)
        .padding(.horizontal, PT.gap).padding(.top, PT.gap - 2).padding(.bottom, 2)
        // A menu bar app takes keystrokes only once it is active.
        .onTapGesture { Front.activate(); focused = true }
    }
}

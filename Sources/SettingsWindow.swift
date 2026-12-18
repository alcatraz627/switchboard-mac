import AppKit
import SwiftUI

/// Switchboard's settings, in their own window laid out like macOS System Settings:
/// a translucent sidebar of pages, each with a coloured icon tile, and the chosen
/// page beside it. Every way into Settings (the panel's gear, ⌘ comma, the hover
/// card's settings button, the action palette) opens this window.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    /// Set by the panel when it builds its tabs, so the window lists the same ones.
    var store: PolicyStore?
    var tabs: [(id: String, title: String, icon: String)] = []
    private var window: NSWindow?
    private var scrollWatch: Any?
    /// The name the window's scroll places register under.
    static let space = "settings"

    /// Open the window, on a page if one is named, with a search if one is given.
    func show(page: String? = nil, query: String? = nil) {
        guard let store else { return }
        if let query { store.queries["settings"] = query }
        if let page { SettingsWindowView.savedPage = page }
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            MainActor.assumeIsolated { DockPresence.windowOpened() }
            return
        }
        let host = NSHostingController(rootView: ScaledRoot { SettingsWindowView(store: store, tabs: self.tabs) })
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Switchboard Settings"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.contentViewController = host
        w.setContentSize(NSSize(width: 760, height: 620))
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setFrameAutosaveName("settings-window")
        // open on the screen under the pointer, as every main window does
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
            let v = screen.visibleFrame
            w.setFrameOrigin(NSPoint(x: v.midX - w.frame.width / 2, y: v.midY - w.frame.height / 2))
        } else { w.center() }
        MainActor.assumeIsolated { DockPresence.decorate(w) }
        window = w
        scrollWatch = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak w] e in
            guard let w, e.window === w, let v = w.contentView else { return e }
            return ScrollTargets.forSpace(Self.space).handle(e, in: v) ? nil : e
        }
        MainActor.assumeIsolated { DockPresence.windowOpened() }
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        if let s = scrollWatch { NSEvent.removeMonitor(s); scrollWatch = nil }
        ScrollTargets.forget(Self.space)
        MainActor.assumeIsolated { DockPresence.windowClosed() }
    }
}

/// One page in the sidebar: its name, its symbol, and the colour of its tile.
struct SettingsPageInfo: Identifiable {
    let id: String
    let title: String
    let icon: String
    let tint: Color
    static let all: [SettingsPageInfo] = [
        .init(id: "general", title: "General", icon: "gearshape", tint: .gray),
        .init(id: "usage", title: "Usage and rules", icon: "gauge.with.dots.needle.50percent", tint: .green),
        .init(id: "keyboard", title: "Keyboard", icon: "keyboard", tint: .blue),
        .init(id: "tabs", title: "Tabs", icon: "square.grid.2x2", tint: .indigo),
        .init(id: "hover", title: "Hover card", icon: "rectangle.on.rectangle", tint: .purple),
        .init(id: "desk", title: "Notes and timers", icon: "note.text", tint: .orange),
        .init(id: "design", title: "Design system", icon: "paintpalette", tint: .pink),
    ]
}

struct SettingsWindowView: View {
    @ObservedObject var store: PolicyStore
    let tabs: [(id: String, title: String, icon: String)]
    @AppStorage("switchboard.settings.page", store: AppDefaults.store) private var savedPageValue = "general"
    /// Set by a snapshot, so a picture never changes the page the owner left open.
    static var pageOverride: String?
    private var page: String {
        get { Self.pageOverride ?? savedPageValue }
        nonmutating set { Self.pageOverride = nil; savedPageValue = newValue }
    }
    /// Set before the view opens so the window lands on a chosen page.
    static var savedPage: String {
        get { AppDefaults.store.string(forKey: "switchboard.settings.page") ?? "general" }
        set { AppDefaults.store.set(newValue, forKey: "switchboard.settings.page") }
    }

    private var query: Binding<String> {
        Binding(get: { store.queries["settings"] ?? "" }, set: { store.queries["settings"] = $0 })
    }
    private var searching: Bool { !query.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty }
    private var info: SettingsPageInfo { SettingsPageInfo.all.first { $0.id == page } ?? SettingsPageInfo.all[0] }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(searching ? "Search" : info.title)
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 20).padding(.top, 36).padding(.bottom, 4)
                // the design system's tabs stay put while its page scrolls
                if page == "design" && !searching {
                    DesignTabs.Strip().frame(maxWidth: 560, alignment: .leading)
                        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 8)
                }
                ScrollView {
                    SettingsTabView(store: store, tabs: tabs, page: page)
                        .frame(maxWidth: 560, alignment: .leading)
                        .padding(.horizontal, 8)
                }
                .scrollContentFrame()
                // a rule switched on the Usage page waits for Apply, as it does in the panel
                DraftBar(policy: store)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 640, minHeight: 480)
        .ignoresSafeArea(.container, edges: .top)
        .coordinateSpace(name: SettingsWindow.space)
        .environment(\.panelSpace, SettingsWindow.space)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Switchboard").font(.system(size: 13, weight: .semibold))
                    Text("Settings · version \(PolicyPanel.version)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6).padding(.bottom, 8)
            SearchField(text: query, prompt: "Search settings").padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 2) { pageList }
                .scrollSteps("settings.pages") { by in
                    if let next = stepped(SettingsPageInfo.all.map(\.id), from: page, by: by) { page = next; query.wrappedValue = "" }
                }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 40)   // clears the window buttons in the see-through title bar
        .frame(width: 210)
        .frame(maxHeight: .infinity)
        .background(SidebarBlur().ignoresSafeArea())
    }

    private var pageList: some View {
            ForEach(SettingsPageInfo.all) { p in
                let on = p.id == page && !searching
                Button { page = p.id; query.wrappedValue = "" } label: {
                    HStack(spacing: 9) {
                        Image(systemName: p.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.tint.gradient))
                        Text(p.title).font(.system(size: 13)).foregroundStyle(on ? Color.white : Color.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Color.accentColor : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(p.title)
            }
    }
}

/// The system sidebar material, kept active while Switchboard is not the frontmost app.
private struct SidebarBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

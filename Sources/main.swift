// main.swift
// Switchboard's entry point. With no flags it runs as a menu bar app; the
// flags below run one check headlessly and exit, reading only (except
// --probe-timers, which flips Keep Awake and puts it back).
//
//   --dump                  print every Machine-tab row
//   --dump-policy [--scope <dir>]
//   --snapshot <out.png> [--tab <tab id, e.g. agents, rules, notes, controls>] [--light] [--scope <dir>] [--expand] [--palette | --hints] [--focus <row key>]
//                           [--fold-open "tab::Section|..."] [--fold-shut "tab::Section|..."]   (any snapshot flag: sections open or folded for the picture only)
//       [--point <row key>] [--point-at <0 to 1>]   drawn as if the pointer rested there
//   --snapshot-kit <out.png> [--light]   every shared row, lamp, card and control on one page
//   --probe-timers          exercise the timed-flip engine on Keep Awake
//   --snapshot-controls <directory>    paired fixture captures in light and dark\n//   --probe-controls        exercise Controls against stand-ins only
//   --probe-approve         approve a planted push in a scratch folder, never ~/.claude
//   --probe-shell           tell a clean, failed, hung and missing command apart
//   --probe-snapshot        one snapshot per burst of requests; a wait gets a fresh one
//   --probe-catalog         the list tabs' parsing, failure, preview and search
//   --probe-arrival         tab preparation, sizing and retained scroll position
//   --open                  open the panel shortly after launch

import AppKit
import Foundation
import SwiftUI

#if WHEN_FIXTURES
NSApplication.shared.setActivationPolicy(.prohibited)
guard CommandLine.arguments.contains("--when-fixtures") else { exit(2) }
try runWhenFixtures()
exit(0)
#endif
#if PACE_FIXTURES
if CommandLine.arguments.contains("--pace-fixtures") {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try runPaceFixtures()
    exit(0)
}
#endif
let app = NSApplication.shared
// menu bar only, no Dock icon; a test run can never be the app in front, which macOS otherwise allows at launch
app.setActivationPolicy(Front.quiet ? .prohibited : .accessory)
let delegate = SwitchboardApp()

func argAfter(_ flag: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: flag), i + 1 < a.count else { return nil }
    return a[i + 1]
}

let args = CommandLine.arguments
// headless renders at a chosen size (sm, md, lg) without touching the saved choice
if let z = argAfter("--size").flatMap(UISize.init(rawValue:)) { UIScale.override = z }
// --fold-open / --fold-shut "tab::Section|tab::Other": draw those sections open or folded in a picture, in memory only
for (flag, folded) in [("--fold-open", false), ("--fold-shut", true)] {
    if let list = argAfter(flag) { for k in list.split(separator: "|") { FoldMemory.shared.preview(String(k), folded: folded) } }
}
if args.contains("--help") || args.contains("-h") {
    print("""
    Switchboard: the menu bar app. With no flags it runs in the menu bar; a second
    launch opens the running copy's panel instead.

      --open                 open the panel shortly after launch
      --version              print the version
      --dump                 print every Machine-tab row
      --dump-policy          print the agent policy rows
      --snapshot <out.png> [--tab <id>] [--light]   draw one tab to an image
      --time-tabs            how long each list tab takes to read
      --json <tab>           one list tab's rows as JSON, for the phone
      --act <tab> --key <row> [--button <b>] [--value <v>] [--confirmed]
                             press a row's control headlessly

    The full list, with every probe, is at the top of Sources/main.swift.
    """)
    exit(0)
}
// What this build can do headlessly, for the csync agent to check before it calls a flag.
// Each name is a stable token, never UI wording, so rewording a screen cannot make the
// phone think the app is too old. The agent also finds "sb-export:<name>" in the binary, so
// the tokens live in one long literal: Swift keeps a string of 15 bytes or fewer inside the
// instructions, where a byte scan never sees it.
let headlessExportList = "sb-export:json sb-export:act sb-export:phone-tabs sb-export:approvals"
let headlessExports = headlessExportList.split(separator: " ").map(String.init)
if args.contains("--version") {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "dev"
    if args.contains("--json") {
        let out: [String: Any] = ["version": version,
                                  "commit": info["CFBundleVersion"] as? String ?? "dev",
                                  "build": info["SBBuildStamp"] as? String ?? "dev",
                                  "exports": headlessExports.map { String($0.dropFirst("sb-export:".count)) }]
        if let d = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) {
            print(String(decoding: d, as: UTF8.self))
        }
    } else {
        print(version)
    }
    exit(0)
}
if args.contains("--dump") {
    print(delegate.dumpSwitchboard())
    exit(0)
}
if args.contains("--probe-timers") {
    let report = delegate.probeSystemTimers()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--probe-snapshot") {
    let report = delegate.probeSnapshot()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--probe-approve") {
    let report = probeApprove()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--probe-shell") {
    let report = probeShell()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--probe-catalog") {
    let lines = probeCatalog().components(separatedBy: "\n").dropLast() + probeCheckpoints() + probeHookCallers() + probeRecords() + probeRedaction() + probeToggles() + probeReorder() + probeWhen() + probeMonth() + probeReading()
    print((lines + [lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed"]).joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-visibility") {
    let report = delegate.probeVisibility()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--probe-board") {
    let lines = probeActions() + probeKeys() + probeFolds() + probeDayClock() + probeCardTabs() + probeScopeMenu() + probeConfirm() + probeLook()
    print(lines.joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-arrival") {
    let lines = probeArrival()
    print(lines.joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-timers-tab") {
    let report = probeTimers()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--probe-options") {
    // every option word in the live policy registry has an icon, and every House rules setting a short line; reads only
    let path = SwitchboardPaths.gccRoot + "/policy/registry.json"
    let rows = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path)))) as? [[String: Any]] ?? []
    var lines = [rows.isEmpty ? "FAIL the registry reads (\(path))" : "ok   the registry reads: \(rows.count) settings"]
    let words = Set(rows.flatMap { r -> [String] in
        (r["options"] as? [String] ?? []) + ((r["type"] as? String) == "bool" ? ["allow", "block"] : [])
    })
    let missing = words.filter { Names.optionIcons[$0] == nil }.sorted()
    lines.append(missing.isEmpty ? "ok   every option word has an icon (\(words.count))"
                                 : "FAIL option words with no icon: \(missing.joined(separator: ", "))")
    let unknown = Names.optionIcons.filter { NSImage(systemSymbolName: $0.value, accessibilityDescription: nil) == nil }.keys.sorted()
    lines.append(unknown.isEmpty ? "ok   every option icon is a symbol this Mac draws"
                                 : "FAIL option icons this Mac cannot draw: \(unknown.joined(separator: ", "))")
    lines.append(Names.optionIcons["off"] != Names.optionIcons["block"]
                 ? "ok   off and block never share an icon" : "FAIL off and block share an icon")
    // A line under a name earns its place only with what the name does not say: short, and none of the name's words.
    let labels = Dictionary(rows.compactMap { r in (r["key"] as? String).map { ($0, (r["label"] as? String ?? "").lowercased()) } },
                            uniquingKeysWith: { a, _ in a })
    let words4 = { (s: String) in Set(s.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 }) }
    let padded = Names.policySubtitles.filter { key, line in
        line.count > 26 || line.split(separator: " ").count > 4 || !words4(line).isDisjoint(with: words4(labels[key] ?? ""))
    }.keys.sorted()
    lines.append(padded.isEmpty ? "ok   every subtitle is 4 words or fewer and repeats nothing from its name"
                                : "FAIL subtitles that are long or repeat their name: \(padded.joined(separator: ", "))")
    print((lines + [lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed"]).joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-spec") {
    // the notes spec's fixtures against the reader and writer; reads fixtures only, writes nothing
    let lines = probeSpecFixtures()
    print((lines + [lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed"]).joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-notes") {
    // The probe adds, reorders and deletes notes; run against the owner's own folder it once left
    // test notes in ~/Notes and reset their order. It runs only inside a scratch state folder.
    guard let state = ProcessInfo.processInfo.environment["SWITCHBOARD_STATE"], !state.isEmpty else {
        print("--probe-notes writes notes; set SWITCHBOARD_STATE to a scratch folder (tests/run-tests.sh does)")
        exit(2)
    }
    let report = probeNotes()
    let sync = probeSpecFixtures() + probeCapture() + probeLineEdit() + probeListEdit() + probeFinish() + probeReminders() + probeSaved() + probeNotesMore() + probeNotesSync() + probeMarkdown() + probeFormat() + probeNotesFuzz()
    print(report)
    print(sync.joined(separator: "\n"))
    exit(report.hasSuffix("all passed") && !sync.contains { $0.hasPrefix("FAIL") } ? 0 : 1)
}
if args.contains("--probe-act") {
    let lines = probeAct()
    print((lines + [lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed"]).joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-transcript") {
    let report = probeTranscript()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--probe-web") {
    let lines = probeWeb() + probeLevelBar() + probeMeter()
    print(lines.joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-now") {
    let lines = probeNow()
    print(lines.joined(separator: "\n"))
    exit(lines.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
}
if args.contains("--probe-controls-read") {
    let mac = MacControls.read(false)
    print("sound", mac.output.devices.count, mac.input.devices.count, "levels", mac.output.level != nil, mac.input.level != nil,
          "mute", mac.output.muted != nil, mac.input.muted != nil)
    print("displays", mac.levels.filter { !$0.keyboard }.map { $0.value != nil }, "keyboards", mac.levels.filter(\.keyboard).count,
          "wifi", mac.wifi != nil, "bluetooth", mac.bluetooth != nil, "AirDrop", mac.air != nil, "appearance", mac.dark != nil)
    exit(0)
}
if args.contains("--probe-controls") {
    let report = probeControls()
    print(report)
    exit(report.hasSuffix("all passed") ? 0 : 1)
}
if args.contains("--dump-policy") {
    let store = PolicyStore()
    if let d = argAfter("--scope"), let root = PolicyCLI.root(of: d) { store.scope = .project(root) }
    let r = PolicyCLI.load(store.scope)
    store.applyForSnapshot(items: r.items, projects: r.projects, error: r.error)
    print(policyDump(store))
    exit(r.error == nil ? 0 : 1)
}
/// One popover panel drawn on its own, at its fitting size, for a picture.
func snapshotPanel<V: View>(_ v: V, to out: String, dark: Bool) -> Bool {
    let host = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)))
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    win.contentView = host
    host.layoutSubtreeIfNeeded()
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    return (try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))) != nil
}
// All data and actions on the review pages are local to this run, including failed writes.
if let out = argAfter("--snapshot-controls") {
    let pages = ["panel", "card", "airdrop", "drag", "unsupported", "failure", "now-five", "now-one", "now-none"]
    for page in pages {
        var frames = [NSBitmapImageRep]()
        for light in [true, false] {
            frames.append(controlFrame(page, light: light))
        }
        let width = frames[0].pixelsWide
        let height = frames[0].pixelsHigh
        guard frames[1].pixelsHigh == height, frames[1].pixelsWide == width,
              let pair = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height*2,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: width*4, bitsPerPixel: 32) else { exit(1) }
        for i in 0..<2 {
            let frame = frames[i]
            for y in 0..<height {
                memcpy(pair.bitmapData! + (i * height + y) * pair.bytesPerRow,
                       frame.bitmapData! + y * frame.bytesPerRow, width * 4)
            }
        }
        pair.size = NSSize(width: CGFloat(width)/2, height: CGFloat(height))
        guard let data = pair.representation(using: .png, properties: [:]) else { exit(1) }
        try data.write(to: URL(fileURLWithPath: out).appendingPathComponent(page + ".png"))
        print(page, width, height*2)
    }
    exit(0)
}

func controlFrame(_ page: String, light: Bool) -> NSBitmapImageRep {
    let policy = PolicyStore(), usage = UsageStore(), lights = LightsStore()
    let state = QuickState()
    state.pages = [.sessions, .home, .limits, .approvals, .bulbs, .notes, .timers, .controls]
    let controls = ControlsStore(read: { _ in .sample }, write: { _ in false })
    if page == "failure" { controls.change(.volume(.output, 1, 0.8)) }
    let now = Date()
    func sample(_ name: String, _ rank: NowItem.Rank, _ word: String, _ age: Double, _ tab: String) -> NowItem {
        NowItem(id: name, name: name, word: word, rank: rank, at: now.addingTimeInterval(-age),
                expires: now.addingTimeInterval(240), target: .row(tab, name))
    }
    let events: [NowItem] = [
        sample("Nightly backup", .failed, "Failed", 130, "schedules"),
        sample("Session hub", .down, "Down", 65, "runtime"),
        sample("Notes sync", .waiting, "Waiting for you", 30, "sessions"),
        sample("Claude week", .limit, "89% used", 0, "usage"),
        .timer(id: "tea", title: "Tea", end: now.addingTimeInterval(85))
    ]
    let view: AnyView
    if page.hasPrefix("now") || page == "card" {
        state.page = page == "card" ? .controls : .home
        let rows = page == "now-five" ? events : page == "now-one" ? [events[0]] : []
        view = AnyView(QuickCard(state: state, policy: policy, usage: usage, lights: lights, notes: NotesStore.shared,
                                 controls: controls, previewEvents: rows, openTab: { _ in }, pin: { _ in }))
    } else if page == "panel" {
        view = AnyView(ControlsTabView(controls: controls).frame(width: sw(424)))
    } else {
        view = AnyView(ControlCards(controls: controls, card: state.space, airOpen: page == "airdrop")
            .padding(sc(10)).frame(width: sw(320)).environment(\.lineSpace, Visibility.space(of: "controls") ?? ""))
    }
    let host = NSHostingView(rootView: ScaledRoot { view.background(Color(nsColor: .windowBackgroundColor)) })
    let appearance = NSAppearance(named: light ? .aqua : .darkAqua)!
    host.appearance = appearance
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    win.appearance = appearance
    win.contentView = host
    host.layoutSubtreeIfNeeded()
    if page == "drag" {
        guard dragFirstLevel(in: host) else { print("No level bar"); exit(1) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        host.layoutSubtreeIfNeeded()
    }
    var area = host.bounds
    if page == "airdrop" { area.size.height = min(area.height, sc(103)) }
    if page == "failure" { area.size.height = min(area.height, sc(184)) }
    if page == "drag" { area.size.height = min(area.height, sc(153)) }
    if page == "now-five" { area.size.height = min(area.height, sc(242)) }
    if page == "now-one" { area.size.height = min(area.height, sc(138)) }
    if page == "now-none" { area.size.height = min(area.height, sc(126)) }
    if page == "unsupported" {
        area.origin.y += sc(205)
        area.size.height = min(area.height, sc(162))
    }
    if !host.isFlipped { area.origin.y = host.bounds.height - area.maxY }
    area = area.intersection(host.bounds)
    let size = area.size
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width))*2, pixelsHigh: Int(ceil(size.height))*2,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
    rep.size = size
    host.cacheDisplay(in: area, to: rep)
    guard !win.isVisible else { exit(1) }
    return rep
}
if let out = argAfter("--snapshot-when") {
    // --with-templates adds the shared timer templates a reminder's picker offers
    let shared = args.contains("--with-templates")
        ? [WhenTemplate(id: "t-1", title: "10 min Pasta", minutes: 10), WhenTemplate(id: "t-2", title: "2 h Oven roast with a rather long label", minutes: 120),
           WhenTemplate(id: "t-3", title: "45 min Laundry", minutes: 45)] : []
    // --when-typing "fri 5pm" draws it with that in the field
    // --when-choices 4 draws the reminder's repeat, which is more than three choices and so a menu
    // --when-calendar draws its calendar in place of the usual lengths
    let repeats = argAfter("--when-choices") == "4"
    WhenPanel.calendarFirst = args.contains("--when-calendar")
    let v = WhenPanel(title: repeats ? "Remind me" : "Switch later", presets: WhenPreset.short,
                      choices: repeats ? ["Once", "Every day", "Every week", "Every month"] : ["To Ask", "To Block"],
                      extra: [("Cancel the timed change", {})], templates: shared, typing: argAfter("--when-typing") ?? "", onPick: { _, _ in })
    let ok = snapshotPanel(v.environment(\.controlActiveState, .key).environment(\.lineSpace, "agents"), to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot-parts") {
    // --snapshot-parts <out.png> [--light]: the parts page whole, which the Settings window's picture cuts at its height
    DesignTabs.override = "primitives"
    let ok = snapshotPanel(DesignSystemPage().padding(PT.gap).frame(width: sw(540)).environment(\.controlActiveState, .key), to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot-range") {
    // --snapshot-range <out.png> [--light]: the popover that says where the Pace chart looks
    PaceStore.shared.zoom = "Days"
    let ok = snapshotPanel(PaceWhere(store: PaceStore.shared).environment(\.lineSpace, "claude"), to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot-kit") {
    // --snapshot-kit <out.png> [--light]: every Kit part on one page
    // an offscreen window is never key, and a slider in one draws grey; say it is key so the tint shows
    let ok = snapshotPanel(KitGallery().padding(PT.gap).frame(width: PT.width).environment(\.controlActiveState, .key), to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot-nav") {
    // --snapshot-nav <out.png> [--tab <id>] [--nav-width <points>] [--light]: the space and station rows alone,
    // as narrow as you like, to see which rung of the tight-width ladder draws
    let tab = argAfter("--tab") ?? "agents"
    let width = argAfter("--nav-width").flatMap { Double($0) }.map { CGFloat($0) } ?? PT.width
    let spaces = Visibility.spaces.map { s in
        NavSpace(id: s.id, title: s.title, tabs: s.tabs.map { NavTab(id: $0, title: Names.tab($0), icon: Icons.tab[$0] ?? "square") })
    }
    let v = LineNav(spaces: spaces, space: Visibility.space(of: tab), tab: tab, pickSpace: { _ in }, pickTab: { _ in })
        .environment(\.lineSpace, Visibility.space(of: tab) ?? "")
        .frame(width: width).padding(PT.gap)
    let ok = snapshotPanel(v.background(Color(nsColor: .windowBackgroundColor)), to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot-editor-mock") {
    // --snapshot-editor-mock <out.png> --mock a|b|c [--light]
    let which = argAfter("--mock") ?? "a"
    let v = which == "b" ? EditorMock.b() : which == "c" ? EditorMock.c() : EditorMock.a()
    let ok = snapshotPanel(v.background(Color(nsColor: .windowBackgroundColor)), to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot-confirm") {
    // --snapshot-confirm <out.png> [--kind destructive|plain|long|notice|form] [--alone] [--light]: the sheet's content as it draws,
    // by default hung over the Controls tab; the system's slide-in and window frame are not drawn offscreen
    let asks: [String: KitConfirm.Ask] = [
        "destructive": .init(title: "Delete \u{201C}Groceries and the Pi\u{201D}?", detail: "The file and any reminder it set are removed.", verb: "Delete", destructive: true),
        "plain": .init(title: "Turn Wi-Fi off?", detail: "This can disconnect remote sessions and other network connections.", verb: "Turn off"),
        "long": .init(title: "Stop csync and keep it off?", detail: "launchd runs it as root, so it would come back after a kill. Enable it again under Services.", verb: "Stop"),
        "notice": .init(title: "That setting was not changed", detail: "Claude's settings.json could not be written.", verb: "Dismiss", notice: true),
        "form": .init(title: "Add a device to wake", detail: "Its MAC address, for example 3c:22:fb:12:34:56. The machine must have wake-on-LAN turned on.", verb: "Save",
                      fields: ["Name (e.g. Desktop PC)", "MAC address"]),
    ]
    guard let ask = asks[argAfter("--kind") ?? "destructive"] else { print("no such kind"); exit(2) }
    let session = KitConfirmSession(ask, action: { _ in })
    let space = Visibility.space(of: "controls") ?? ""
    let sheet = KitConfirmView(session: session)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .environment(\.lineSpace, space)
    let v: AnyView
    if args.contains("--alone") {
        v = AnyView(sheet.padding(sc(10)))
    } else {
        let controls = ControlsStore(read: { _ in .sample }, write: { _ in false })
        v = AnyView(ZStack(alignment: .top) {
            ControlsTabView(controls: controls).frame(width: sw(424)).environment(\.lineSpace, space)
            sheet.padding(.top, sc(6))
        })
    }
    let ok = snapshotPanel(ScaledRoot { v }, to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot-history") {
    let v = HistoryPanel(note: HistoryFixture.note, versions: HistoryFixture.versions, read: HistoryFixture.read, restore: { _ in })
    let ok = snapshotPanel(v, to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if args.contains("--time-tabs") {
    // How long each list tab takes to read its source: the wait before an opened tab fills in.
    for (tab, read) in catalogReaders.sorted(by: { $0.key < $1.key }) {
        let t0 = Date()
        let rows = read().reduce(0) { $0 + $1.rows.count }
        print("\(tab): \(Int(Date().timeIntervalSince(t0) * 1000)) ms, \(rows) rows")
    }
    exit(0)
}
// The rule editor's checks alone, with a picture of a condition being dragged if a path follows.
if args.contains("--probe-when") {
    let r = probeWhenChain(picture: argAfter("--probe-when")).joined(separator: "\n")
    print(r)
    exit(r.contains("FAIL") ? 1 : 0)
}
if args.contains("--probe-quick") {
    let r = probeQuickCycle() + "\n" + (probePointer() + probeScale() + probeDesk() + probeTimerShorthand() + probeKeys() + probeActions() + probeLook() + probeFolds() + probeArrival() + probeWhatRuns() + probePace() + probePermissions() + probeDayClock() + probeLevelBar() + probeNow() + probeAppetite() + probeWhenChain() + probeDrafts()).joined(separator: "\n")
    print(r)
    exit(r.contains("FAIL") ? 1 : 0)
}
if args.contains("--probe-sessions") {
    let r = probeSessions(scanFile: argAfter("--scan-file"))
    print(r)
    exit(r.hasSuffix("all passed") ? 0 : 1)
}
if let out = argAfter("--snapshot-quick") {
    // One quick page, drawn from the real stores (read only): --page home|limits|approvals|bulbs|notes|timers|controls|models
    let page = QuickPage(rawValue: argAfter("--page") ?? "home") ?? .home
    // --demo-timers plants two running timers under a key of their own, in the scratch store only
    if args.contains("--demo-timers"), ProcessInfo.processInfo.environment["SWITCHBOARD_STATE"] != nil {
        TimerStore.key = "switchboard.timers.countdowns.demo"
        let now = Date()
        let demo = [SBTimer(label: "Tea", color: "green", start: now, fireAt: now.addingTimeInterval(245)),
                    SBTimer(label: "Standup in the big room", color: "blue", start: now, fireAt: now.addingTimeInterval(1490))]
        AppDefaults.store.set(try? JSONEncoder().encode(demo), forKey: TimerStore.key)
    }
    let policy = PolicyStore()
    var needs = NeedsYou.items()
    // --demo-needs N adds N waiting pushes and asks, so the foot's waiting rows can be drawn
    if let n = argAfter("--demo-needs").flatMap({ Int($0) }), n > 0 {
        let titles = ["Push switchboard-mac", "Posting to Slack", "Delete 14 files in build", "Send the weekly report", "Run the migration"]
        for i in 0..<min(n, titles.count) {
            var item = NeedItem(id: "demo-\(i)", kind: i == 0 ? .push : .ask, title: titles[i],
                                sessionID: "demo", sessionDir: NSHomeDirectory() + "/Code/Claude/switchboard-mac", since: Date().addingTimeInterval(-Double(240 + i * 600)),
                                approveLine: "approve demo \(i)", files: [])
            if i == 0 { item.approvedFile = NSTemporaryDirectory() + "sb-demo-never-written" }
            needs.append(item)
        }
    }
    policy.setNeeds(needs, refresh: {})
    let usage = UsageStore()
    usage.loadClaude()
    // the Limits page reads the posts and the two watch switches from the policy store, and Codex from its cache
    if page == .limits {
        usage.reload()
        policy.reload()
        let until = Date().addingTimeInterval(8)
        while policy.loading && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    }
    let lights = LightsStore()
    if page == .bulbs {
        lights.discover()
        let until = Date().addingTimeInterval(8)
        while lights.discovering && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    }
    NotesStore.shared.load()
    // awkward notes into the scratch store only; never into ~/Notes
    if args.contains("--demo-notes"), ProcessInfo.processInfo.environment["SWITCHBOARD_STATE"] != nil, NotesStore.shared.notes.isEmpty { NotesFixture.seed(NotesStore.shared) }
    let state = QuickState()
    // the header as a first-time owner sees it: the pages that are on until switched off
    state.pages = QuickPage.allCases.filter { !PolicyStore.quickPagesOffAtFirst.contains($0.rawValue) || $0 == page }
    state.page = page
    // every badge kind, with the longest wording seen live, so wrapping shows
    let problems = [Problem(text: "refresh session index failed (exit 1)", tab: "runtime", level: .error, query: "refresh session index")]
        + [Problem(text: "1 gate is off", tab: "rules", level: .warn, query: "gates")]
        + Problem.hooks(unwired: 8, missing: 0)
    state.badges = [StatusBadge(id: "approvals", icon: "hand.raised.fill", text: "12 waiting", kind: .waiting, help: "", opens: .approvals,
                                name: "Approvals", state: "12 waiting", count: 12)]
        + problems.enumerated().map { StatusBadge(problem: $1, index: $0) }
        + [StatusBadge(id: "down", icon: "bolt.slash.fill", text: "Down: kanban, session hub", kind: .error, help: "", tab: "runtime",
                       name: "Services", state: "2 down", detail: "kanban, session hub"),
           StatusBadge(id: "timer", icon: Icons.tab["timers"] ?? "timer", text: "Tea", kind: .info, help: "", tab: "timers",
                       until: Date().addingTimeInterval(245), name: "Tea")]
    // --demo-badges-many adds more than the Now board holds, so its "+N more" row can be drawn
    if args.contains("--demo-badges-many") {
        state.badges += [StatusBadge(id: "flip-0", icon: "timer", text: "Keep Awake off in 20m", kind: .info, help: "", tab: "system",
                                     name: "Keep Awake off", state: "in 20m"),
                         StatusBadge(id: "reminder", icon: "bell", text: "Call the bank", kind: .info, help: "", tab: "notes",
                                     name: "Call the bank", state: "tomorrow 9:00"),
                         StatusBadge(id: "notes-agents", icon: "cpu", text: "2 from agents", kind: .info, help: "", tab: "notes",
                                     name: "Agent notes", state: "2 new")]
    }
    // --natural draws the card at its content's own height, to measure the fixed height by
    QuickCard.naturalHeight = args.contains("--natural")
    // --demo-inbox plants what arrived and what was missed, so the notes badges on Now can be drawn
    if args.contains("--demo-inbox"), ProcessInfo.processInfo.environment["SWITCHBOARD_STATE"] != nil {
        NotesStore.remindersOff = true
        NotesFixture.seedInbox(NotesStore.shared)
        state.badges += NotesWaiting.badges(inbox: NotesInbox.shared, notes: NotesStore.shared.notes, ringer: ReminderRinger.shared)
    }
    // Pages that read on appear are filled first, so the card is measured at its real size.
    let controls = ControlsStore()
    if page == .controls { controls.load(devices: false) }
    if page == .models { policy.systemGroups = delegate.panelSystemGroupsFresh(); policy.systemReadOnce = true }
    if page == .sessions {
        // a recorded scan when given (--scan-file), else a live one from the installed scanner
        if let f = argAfter("--scan-file"), let d = FileManager.default.contents(atPath: f) { SessionsStore.shared.show(d) }
        else if let s = Integrations.scanScript { SessionsStore.shared.show(Data(Services.run("/bin/bash", [s, "--quick"], timeout: 10).out.utf8)) }
        else { SessionsStore.shared.show(Data("{\"live\": []}".utf8)) }
    }
    // --desk draws the page as a desk panel would show it
    if args.contains("--approvals-card") { policy.approvalsUnderEveryPage = true }
    let desk = args.contains("--desk")
    if desk { state.pages = [page]; state.onDesk = true; state.space = DeskItem(kind: .page, id: page.rawValue).space }
    let card = QuickCard(state: state, policy: policy, usage: usage, lights: lights, notes: NotesStore.shared, controls: controls, openTab: { _ in }, pin: { _ in })
    let shown = desk ? AnyView(DeskFrame(item: DeskItem(kind: .page, id: page.rawValue), title: page.title, inStack: false, first: true, others: { [] }, toggleTop: {}, toggleFold: {}, combine: { _ in }, takeOut: {}, close: {}) { card })
                     : AnyView(card)
    let ok = snapshotCard(shown, to: out, dark: !args.contains("--light"))
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}
if let out = argAfter("--snapshot") {
    let tab = argAfter("--tab") ?? "agents"
    BulbRow.startExpanded = args.contains("--expand")
    UsageTabView.startExpanded = args.contains("--expand")
    // --tip "Excludes Friday night" draws that in the foot, --week-band 2 lights that band, --when-library opens the ready-made rules
    FooterTips.preview = argAfter("--tip")
    WhenWeek.preview = argAfter("--week-band").flatMap(Int.init)
    WhenControl.startInLibrary = args.contains("--when-library")
    // --point-at shows one limit of the meter (its window id, e.g. five_hour) as if the pointer were on it
    KitMeter.startLit = argAfter("--point-at")
    // --demo-draft tries changes on the Usage tabs, so the picture shows them beside what is saved and the bar that applies them
    if args.contains("--demo-draft") {
        Drafts.shared.set(PaceTab.blocksKey, .text("22-8:46>70/8,9-14:70,18-21:w30@\(PaceSpan.day(Date()))"), stored: nil)
        Drafts.shared.set("keepwarm.due_min", .number(40), stored: nil)
        var said = Lean(about: "Fable", way: "less")
        said.words = "only where the call is hard"
        said.when = .above(meter: "week", pct: 70)
        Drafts.shared.leans = [said, Lean(about: "Codex", way: "more"), Lean(about: "handing work to sub-agents", way: "less"), Lean(about: "long test runs", way: "less")]
    }
    SystemRowView.startExpanded = args.contains("--expand")
    NoteRow.startReading = args.contains("--reading")
    // Demo timers go under a key of their own, set before the store first loads.
    if args.contains("--demo-states") {
        TimerStore.key = "switchboard.timers.countdowns.demo"
        AppDefaults.store.removeObject(forKey: TimerStore.key)
    }
    if args.contains("--notifications-off") { TimerStore.shared.notificationsOff = true }
    if args.contains("--demo-sync-failure") { NotesSync.shared.demoFailure() }
    SettingsTabView.sectionOverride = argAfter("--settings-section")
    KitLetters.preview = KitLetters.sample
    PolicyPanel.wholeHeader = args.contains("--whole-header")
    DesignTabs.override = argAfter("--design-tab")
    // The keyboard on one row (its key as the row registers it, e.g. ctl-sound), so a picture shows its ring and slot.
    if let k = argAfter("--focus") { KeyRows.forSpace(ScrollTargets.space).focused = k }
    // The palette open, or the hint strip as if ⌘ were held, for a picture of either.
    if args.contains("--palette") { ActionRegistry.shared.currentTab = { tab }; ActionRegistry.shared.open(.all) }
    if args.contains("--hints") { ActionRegistry.shared.currentTab = { tab }; ActionRegistry.shared.hints = true }
    // Tabs that draw Machine groups, their own or ones moved to them, need the probe.
    let usesSystem = tab == "system" || tab == "remote" || tab == "tailscale" || tab == "localmodels" || SystemTabView.groupHome.values.contains(tab)
    let fresh = usesSystem ? delegate.panelSystemGroupsFresh() : []
    if tab == "localmodels" { LocalModelsStore.shared.readSync() }
    // these two ask the rules engine, so the picture waits for its answer
    func wait(_ ready: () -> Bool) {
        let until = Date().addingTimeInterval(12)
        while !ready() && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    // --rules opens the rules of one setting on the Claude tab, by its policy key
    RuledRow.startOpen = argAfter("--rules")
    // --carry draws a condition on its way into the open rule
    WhenControl.startCarry = args.contains("--carry")
    WhenControl.startPicked = argAfter("--pick").flatMap(Int.init)
    // Settings' Usage page lists the rules of all three tabs
    let allRules = tab == "settings-window" && argAfter("--settings-section") == "usage"
    if ["usage", "codex", "keepwarm", "appetite", "agents", "house", "localmodels", "settings-window"].contains(tab) { SettingRules.shared.reload(); wait { SettingRules.shared.known || SettingRules.shared.failure != nil } }
    if tab == "appetite" || allRules { LeansStore.shared.reload(); wait { LeansStore.shared.known || LeansStore.shared.failure != nil } }
    if tab == "pace" || allRules { PaceStore.shared.refresh(now: Date()); wait { PaceStore.shared.output != nil || PaceStore.shared.error != nil } }
    // --pace-rule opens one rule of the schedule, by its number; --pace-replay replays the latest past week
    if let n = argAfter("--pace-rule").flatMap(Int.init), let rules = PaceStore.shared.bank.plan.rules, rules.indices.contains(n - 1) { PaceStore.shared.open = rules[n - 1].id }
    if args.contains("--pace-replay") {
        PaceStore.shared.loadStreams(); wait { PaceStore.shared.streams != nil }
        FoldMemory.shared.reveal("pace::Past weeks")
        if let w = PaceStore.shared.streams?.first { PaceStore.shared.play(w); wait { PaceStore.shared.replayed != nil || PaceStore.shared.replayError != nil } }
    }
    let ok = snapshotPolicyPanel(to: out, dark: !args.contains("--light"), scopeDir: argAfter("--scope"), tab: tab,
                                 system: tab == "remote" || tab == "tailscale" ? [] : fresh,
                                 remote: tab == "remote" ? delegate.panelRemoteGroups() : [],
                                 tailscale: tab == "tailscale" ? delegate.panelTailscaleGroups() : [])
    print(ok ? "wrote \(out)" : "snapshot failed")
    exit(ok ? 0 : 1)
}

// One list tab's rows as JSON, built by the same readers the panel draws, for the phone (via the csync agent).
func rowJSON(_ r: SystemRow) -> [String: Any] {
    var d: [String: Any] = ["label": r.label, "note": r.note, "enabled": r.enabled]
    switch r.state {
    case .on: d["state"] = "on"
    case .off: d["state"] = "off"
    case .count(let n, _): d["state"] = "count"; d["count"] = n
    case .ok: d["state"] = "ok"
    }
    if let k = r.key { d["key"] = k }
    if !r.tip.isEmpty, r.tip != r.note { d["tip"] = r.tip }   // most rows repeat the note as the tip
    if let l = r.link { d["link"] = l }
    if r.action != nil { d["acts"] = true }
    if let c = r.choices { d["choices"] = c; d["selected"] = r.selected }
    if !r.buttons.isEmpty { d["buttons"] = r.buttons.map { b -> [String: Any] in
        // "runs": --act can press it (a plain run button); the phone hides the rest
        var runs = false
        if case .run = b.kind { runs = true }
        return ["label": b.label, "icon": b.icon ?? "", "runs": runs]
    } }
    if !r.children.isEmpty { d["children"] = r.children.map(rowJSON) }
    for (k, v) in r.phone { d[k] = v }
    return d
}
if let tab = argAfter("--json") {
    guard let reader = phoneReaders[tab] else {
        print("{\"error\": \"no list tab named \(tab); try \(phoneReaders.keys.sorted().joined(separator: ", "))\"}"); exit(2)
    }
    // a page at a time: --limit rows per group (40), or one --group from --offset
    let limit = Int(argAfter("--limit") ?? "") ?? 40, offset = Int(argAfter("--offset") ?? "") ?? 0
    let only = argAfter("--group")
    let groups = reader().filter { only == nil || $0.title == only }.map { g -> [String: Any] in
        let page = Array(g.rows.dropFirst(only == nil ? 0 : offset).prefix(limit))
        var d: [String: Any] = ["title": g.title, "total": g.rows.count, "offset": only == nil ? 0 : offset, "rows": page.map(rowJSON)]
        // why a section is empty or partial, in the panel's own words
        switch g.status {
        case .failed(let m)?, .unavailable(let m)?, .stale(_, let m)?: d["status"] = m
        default: break
        }
        return d
    }
    let data = (try? JSONSerialization.data(withJSONObject: ["tab": tab, "groups": groups], options: [.sortedKeys])) ?? Data()
    print(String(data: data, encoding: .utf8) ?? "{}")
    exit(0)
}

// One button on one list-tab row, pressed from the phone: the same closure the panel's button runs.
// A button that asks first answers with its question until the phone sends --confirmed.
/// Every enabled row with this key, anywhere in the tab's groups and children.
func findRows(_ rows: [SystemRow], key: String) -> [SystemRow] {
    var out: [SystemRow] = []
    for r in rows {
        if r.key == key && r.enabled { out.append(r) }
        out += findRows(r.children, key: key)
    }
    return out
}
/// The one row --act may press, or the sentence saying why none: a key that is gone, disabled everywhere, or shared by two rows.
func actRow(_ rows: [SystemRow], key: String) -> (row: SystemRow?, error: String?) {
    let hits = findRows(rows, key: key)
    if hits.count == 1 { return (hits[0], nil) }
    if hits.isEmpty { return (nil, "That row is no longer on the Mac; refresh the list") }
    return (nil, "More than one row on this tab has that key, so nothing was run")
}
/// --confirmed counts only as a flag of its own, never as the text after --key, --value or --button.
func actConfirmed(_ argv: [String]) -> Bool {
    var i = 0
    while i < argv.count {
        if ["--key", "--value", "--button", "--act"].contains(argv[i]) { i += 2; continue }
        if argv[i] == "--confirmed" { return true }
        i += 1
    }
    return false
}
/// A phone-sent --key or --value that starts with "-" could pose as a flag; --act refuses it.
func actArgsOK(_ argv: [String]) -> Bool {
    for f in ["--key", "--value"] {
        if let i = argv.firstIndex(of: f), i + 1 < argv.count, argv[i + 1].hasPrefix("-") { return false }
    }
    return true
}

func probeAct() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    func row(_ key: String, enabled: Bool = true, kind: RowButton.Kind = .run({ nil })) -> SystemRow {
        SystemRow(label: key, state: .ok, note: "", enabled: enabled, key: key, buttons: [RowButton(label: "Go", kind: kind)])
    }
    check("a confirm never shows two Cancel buttons",
          RowConfirm.verb("Cancel") != "Cancel" && RowConfirm.verb("Clear all") == "Clear all",
          RowConfirm.verb("Cancel"))
    let alert = NSAlert().window, stranger = NSWindow()
    check("answering a confirm does not close the panel",
          AnchoredPanel.belongsToPanel(alert, panel: stranger) && !AnchoredPanel.belongsToPanel(NSWindow(), panel: stranger),
          String(describing: type(of: alert)))
    check("--confirmed as a flag counts", actConfirmed(["--act", "t", "--key", "a", "--button", "Go", "--confirmed"]))
    check("--confirmed as the text after --key or --value does not count",
          !actConfirmed(["--act", "t", "--key", "--confirmed"]) && !actConfirmed(["--act", "t", "--key", "a", "--value", "--confirmed"]))
    check("a key or value starting with a dash is refused",
          !actArgsOK(["--key", "--confirmed"]) && !actArgsOK(["--key", "a", "--value", "-x"]) && actArgsOK(["--key", "a", "--value", "5"]))
    check("a key shared by two rows is refused", actRow([row("k"), row("k")], key: "k").row == nil && actRow([row("k"), row("k")], key: "k").error?.contains("More than one") == true)
    check("a key shared across a row and a child is refused", actRow([SystemRow(label: "p", state: .ok, note: "", key: "p", children: [row("k")]), row("k")], key: "k").row == nil)
    check("a disabled row is skipped, so its enabled twin is the one", actRow([row("k", enabled: false), row("k")], key: "k").row?.enabled == true)
    check("a row that is only disabled is not found", actRow([row("k", enabled: false)], key: "k").row == nil)
    check("a unique key is found", actRow([row("a"), row("b")], key: "b").row?.key == "b")
    func runs(_ k: RowButton.Kind) -> Any? { (rowJSON(row("r", kind: k))["buttons"] as? [[String: Any]])?.first?["runs"] }
    check("the phone's row JSON marks only run buttons as runnable",
          runs(.run({ nil })) as? Bool == true && runs(.copy("x")) as? Bool == false && runs(.ask(placeholder: "", { _ in nil })) as? Bool == false)
    return lines
}

if let tab = argAfter("--act") {
    func reply(_ d: [String: Any], _ code: Int32) -> Never {
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
        print(String(data: data, encoding: .utf8) ?? "{}")
        exit(code)
    }
    guard let reader = phoneReaders[tab] else { reply(["error": "no list tab named \(tab)"], 2) }
    guard actArgsOK(args) else { reply(["error": "--key and --value may not start with a dash"], 4) }
    guard let key = argAfter("--key") else { reply(["error": "That row is no longer on the Mac; refresh the list"], 3) }
    let found = actRow(reader().flatMap { $0.rows }, key: key)
    guard let row = found.row else { reply(["error": found.error ?? "That row is no longer on the Mac; refresh the list"], 3) }
    if let label = argAfter("--button") {
        guard let button = row.buttons.first(where: { $0.label == label }) else {
            reply(["error": "\(row.label) has no \(label) button on the Mac now; refresh the list"], 3)
        }
        if let ask = button.confirm, !actConfirmed(args) { reply(["confirm": ask], 0) }
        switch button.kind {
        case .run(let run):
            if let why = run() { reply(["ok": false, "error": "Couldn't \(button.doing ?? label.lowercased()): \(why)"], 1) }
        case .ask(_, let run):
            // a button that wants a line of text (a brightness, a colour) takes it as --value
            guard let value = argAfter("--value") else { reply(["error": "\(label) needs a --value"], 4) }
            if let why = run(value) { reply(["ok": false, "error": "Couldn't \(button.doing ?? label.lowercased()): \(why)"], 1) }
        default:
            reply(["error": "\(label) works only on the Mac"], 4)
        }
    } else if let action = row.action {
        action()
    } else {
        reply(["error": "\(row.label) has nothing to run"], 4)
    }
    reply(["ok": true], 0)
}

// Each note in a folder as Switchboard reads it, one tab-separated line per file, for a test to diff.
if let dir = argAfter("--dump-notes") {
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".md") }.sorted()
    for f in files {
        guard let text = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8),
              let n = NotesStore.parse(id: String(f.dropLast(3)), text) else { print("\(f)\t<unreadable>"); continue }
        print([f, n.heading.replacingOccurrences(of: "\t", with: "\\t"), n.color ?? "", n.pinned ? "pinned" : ""].joined(separator: "\t"))
    }
    exit(0)
}

if let out = argAfter("--drive-notes") {
    // the Notes tab by keyboard, end to end, on the scratch state folder; runs its own steps and exits
    NotesStore.remindersOff = true
    let drive = KeyDrive(out: out)
    DispatchQueue.main.async { drive.run() }
    app.run()
}

if let out = argAfter("--drive-smooth") {
    // How long the panel holds the main thread, driven off screen on the real rows; writes go to a scratch policy folder
    FooterTips.preview = argAfter("--tip")
    let drive = SmoothDrive(out: out, run: Int(argAfter("--smooth-run") ?? "") ?? 1, label: argAfter("--smooth-label") ?? "run")
    drive.prepare()
    DispatchQueue.main.async { drive.begin() }
    app.run()
}

// One copy in the menu bar. A second launch asks the running copy to open its panel and
// leaves, so a stray run of the build (or a mistyped flag) never displaces the owner's copy.
// The lock dies with the process, so build.sh's kill-then-launch still replaces it.
let showRequest = Notification.Name("io.github.alcatraz627.switchboard.show")
let lockDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Switchboard")
try? FileManager.default.createDirectory(at: lockDir, withIntermediateDirectories: true)
let instanceLock = open(lockDir.appendingPathComponent("app.lock").path, O_CREAT | O_RDWR, 0o600)
if instanceLock >= 0, flock(instanceLock, LOCK_EX | LOCK_NB) != 0 {
    // --open-settings asks for the Settings window instead of the panel
    let wantsSettings = args.contains("--open-settings")
    DistributedNotificationCenter.default().postNotificationName(showRequest, object: wantsSettings ? "settings" : nil, deliverImmediately: true)
    print("Switchboard is already running; asked it to open its \(wantsSettings ? "Settings window" : "panel").")
    exit(0)
}
DistributedNotificationCenter.default().addObserver(forName: showRequest, object: nil, queue: .main) { n in
    if (n.object as? String) == "settings" { SettingsWindow.shared.show() } else { PolicyStatusController.current?.show() }
}

app.delegate = delegate
app.run()

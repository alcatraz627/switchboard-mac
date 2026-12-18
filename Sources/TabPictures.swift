// TabPictures.swift
// What Lights, Controls, Notes, Saved and Timers lead with: the bulbs in the colour they are showing,
// the levels of sound and screen, the notes as a run of cards, the saves by kind, and the timers on
// their way in. Each is drawn from what its tab already holds.

import SwiftUI

// ── Lights ──────────────────────────────────────────────────────────────────

struct BulbLine: View {
    @ObservedObject var lights: LightsStore

    var body: some View {
        DeviceWeb(tab: "home", nodes: lights.bulbs.map(WebNode.init), lights: lights)
    }


    /// The colour a bulb is showing. White runs from candle to daylight; a scene has no one colour, so it takes the white.
    static func color(_ b: Bulb) -> Color {
        if let c = b.rgb { return Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255) }
        let t = min(1, max(0, (Double(b.temp ?? 2700) - 2200) / 4300))
        return Color(red: 1 - 0.18 * t, green: 0.72 + 0.18 * t, blue: 0.32 + 0.68 * t)
    }
}

// ── Controls ────────────────────────────────────────────────────────────────

/// The four switches are shared by the hover card and the full tab.
struct ControlsTiles: View {
    @ObservedObject var controls: ControlsStore
    var compact: Bool
    var card: String?
    var airOpen: Bool
    let openAir: () -> Void
    let request: (ControlChange) -> Void
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    var body: some View {
        let mac = controls.mac
        HStack(spacing: sc(5)) {
            if !Visibility.sectionHidden("controls", "Wi-Fi") {
                tile("Wi-Fi", mac.wifi == false ? "wifi.slash" : "wifi", mac.wifi,
                     mac.wifi == true ? mac.ssid ?? "On" : nil, "wifi", "Switch Wi-Fi") {
                    if let on = controls.mac.wifi { request(.wifi(!on)) }
                }
            }
            if !Visibility.sectionHidden("controls", "Bluetooth") {
                tile("Bluetooth", "dot.radiowaves.left.and.right", mac.bluetooth,
                     mac.devices.map { "\($0.filter(\.connected).count) linked" }, "bluetooth", "Switch Bluetooth") {
                    if let on = controls.mac.bluetooth { request(.bluetooth(!on)) }
                }
            }
            tile("AirDrop", "airplayaudio", (mac.air ?? mac.airSaved).map { $0 != .off } ?? false,
                 (mac.air ?? mac.airSaved)?.title ?? "Settings", "air", "Choose who can send files to this Mac", openAir)
            tile("Appearance", mac.dark == true ? "moon.fill" : "sun.max", mac.dark,
                 mac.dark.map { $0 ? "Dark" : "Light" }, "dark", "Switch between Light and Dark using System Events") {
                if let dark = controls.mac.dark { request(.dark(!dark)) }
            }
        }
    }

    private func tile(_ title: String, _ icon: String, _ on: Bool?, _ detail: String?, _ key: String,
                      _ help: String, _ act: @escaping () -> Void) -> some View {
        let busy = controls.busy.contains(key)
        let state = busy ? "Changing" : detail ?? (on == true ? "On" : on == false ? "Off" : "Unknown")
        let color = look.line(lineSpace).color
        let active = on == true || (key == "air" && airOpen)
        let enabled = !busy && on != nil
        return Button(action: act) {
            VStack(spacing: sc(3)) {
                Image(systemName: icon).font(.sbIcon(compact ? 14 : 17)).foregroundStyle(active ? color : look.faint.color)
                    .frame(height: si(compact ? 16 : 20))
                Text(title).font(.sb(compact ? 10.5 : 12, weight: .medium)).minimumScaleFactor(0.83)
                HStack(spacing: 2) {
                    Text(state).font(PT.caption).truncationMode(.middle)
                    if key == "air" { Image(systemName: airOpen ? "chevron.up" : "chevron.down").font(.sbIcon(8)) }
                }.foregroundStyle(.secondary)
            }.lineLimit(1).padding(.vertical, sc(compact ? 5 : 8)).padding(.horizontal, sc(2))
             .frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: look.radius.card)
                 .fill(active ? color.opacity(0.15) : look.boardFill.color))
             .contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle()).disabled(!enabled)
        .choiceSteps("tile-" + key, card) { by in
            guard enabled else { return }
            if key == "air" {
                if airOpen != (by > 0) { openAir() }
            } else if on != (by > 0) { act() }
        }
        .help(help + " · " + state + (key == "air" ? ". Drag or scroll to open or close." : ". Drag right or scroll up for on, left or down for off."))
        .keyRow("ctl-" + key, RowKeyActions(primary: act), name: title)
    }
}

// ── Notes ───────────────────────────────────────────────────────────────────

/// Every note as a small card in its own colour, in the order of the list: a pinned one stands taller, one
/// with a reminder to come wears a dot, and one the filter leaves out is faint. A click opens it.
struct NoteStrip: View {
    let notes: [Note]
    let shown: Set<String>
    let open: (Note) -> Void
    @State private var over: String?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    private static let most = 40

    var body: some View {
        let due = notes.filter { ($0.remindAt ?? .distantPast) > Date() }.count, pinned = notes.filter(\.pinned).count
        KitCard(board: true) {
            VStack(alignment: .leading, spacing: sc(7)) {
                HStack(alignment: .bottom, spacing: 3) { ForEach(notes.prefix(Self.most)) { card($0) } }
                    .frame(maxWidth: .infinity, minHeight: sc(34), alignment: .bottomLeading)
                ZStack(alignment: .leading) {
                    HStack(spacing: sc(14)) {
                        figure("note.text", notes.count, "notes")
                        if pinned > 0 { figure("pin.fill", pinned, "pinned") }
                        if due > 0 { figure("bell.fill", due, due == 1 ? "reminder" : "reminders") }
                    }
                    .opacity(over == nil ? 1 : 0)
                    if let n = notes.first(where: { $0.id == over }) { Text(n.heading).font(PT.caption).lineLimit(1) }
                }
                .frame(height: sc(18))
            }
            .padding(sc(11))
        }
    }

    private func figure(_ icon: String, _ n: Int, _ word: String) -> some View {
        HStack(spacing: sc(5)) {
            Image(systemName: icon).font(.sbIcon(10)).foregroundStyle(look.line(lineSpace).color)
            Text("\(n)").font(PT.figure(15)).contentTransition(.numericText())
            Text(word).font(PT.caption).foregroundStyle(.secondary)
        }
    }

    private func card(_ n: Note) -> some View {
        let c = n.color.map(noteColor) ?? look.faint.color.opacity(0.55), on = over == n.id
        return RoundedRectangle(cornerRadius: 2).fill(c.opacity(on ? 1 : 0.8))
            .frame(maxWidth: sc(18)).frame(height: sc(n.pinned ? 30 : 20))
            .overlay(alignment: .top) {
                if (n.remindAt ?? .distantPast) > Date() { Circle().fill(look.tone(.caution).color).frame(width: 5, height: 5).offset(y: -7) }
            }
            .opacity(shown.contains(n.id) ? 1 : 0.25)
            .contentShape(Rectangle())
            .onHover { h in if h { over = n.id } else if over == n.id { over = nil } }
            .onTapGesture { open(n) }
            .accessibilityElement().accessibilityLabel(n.heading).accessibilityAddTraits(.isButton).accessibilityAction { open(n) }
    }
}

// ── Saved ───────────────────────────────────────────────────────────────────

/// What a save points at.
enum SavedKind: String, CaseIterable {
    case link = "Links", file = "Files", folder = "Folders", text = "Text"

    static func of(_ n: Note) -> SavedKind {
        guard let u = n.url else { return .text }
        if u.lowercased().hasPrefix("file://") { return u.hasSuffix("/") ? .folder : .file }
        return .link
    }

    var icon: String {
        switch self {
        case .link: return "link"
        case .file: return "doc"
        case .folder: return "folder"
        case .text: return "text.alignleft"
        }
    }
}

/// How many of each kind are saved. A click shows only that kind, and again shows them all.
struct SavedTiles: View {
    let items: [Note]
    @Binding var kind: SavedKind?

    var body: some View {
        let n = Dictionary(grouping: items, by: SavedKind.of).mapValues(\.count)
        KitCardTabs(mode: .go(selected: kind?.rawValue), tabs: SavedKind.allCases.filter { $0 != .text || n[.text] != nil }.map { k in
            KitCardTab(id: k.rawValue, title: k.rawValue, icon: k.icon, parts: [KitCardTab.count(n[k] ?? 0, "item", "items")],
                       help: kind == k ? "Show every kind" : "Show only \(k.rawValue.lowercased())",
                       action: n[k] == nil && kind != k ? nil : { withAnimation(Motion.slow) { kind = kind == k ? nil : k } })
        })
    }
}

// ── Timers ──────────────────────────────────────────────────────────────────

/// The running timers on one track, each drawing closer to the station on the left as its time runs out.
struct TimerTrack: View {
    @ObservedObject var timers: TimerStore
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.colorScheme) private var scheme

    private func tone(_ t: Tone) -> Color { Color(nsColor: scheme == .dark ? t.dark : t.light) }

    /// The length the track stands for: the first of these that holds every running timer.
    static func span(_ longest: TimeInterval) -> TimeInterval {
        [300, 900, 1800, 3600, 7200, 14400, 28800, 86400].first { $0 >= longest } ?? longest
    }

    var body: some View {
        let running = timers.timers.filter(\.running).sorted { $0.fireAt < $1.fireAt }
        let left = { (t: SBTimer) in max(0, t.fireAt.timeIntervalSince(timers.now)) }
        let span = Self.span(running.map(left).max() ?? 0)
        let labels = min(running.count, 3)
        let line = sw(16)
        KitCard(board: true) {
            VStack(spacing: sc(3)) {
                GeometryReader { g in
                    let w = g.size.width - sc(22), base = g.size.height - 8
                    Canvas { ctx, size in
                        for s in stride(from: CGFloat(3), to: size.width, by: 8) {
                            ctx.fill(Path(CGRect(x: s, y: base - 4, width: 1.5, height: 10)), with: .color(tone(look.trackSleeper)))
                        }
                        for y in [base - 2.5, base + 3.5] { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(tone(look.trackRail))) }
                    }
                    Circle().fill(look.boardFill.color).overlay(Circle().strokeBorder(look.line(lineSpace).color, lineWidth: 2))
                        .frame(width: 12, height: 12).position(x: 8, y: base)
                    ForEach(Array(running.prefix(6).enumerated()), id: \.element.id) { i, t in
                        let x = sc(16) + w * CGFloat(left(t) / span)
                        // Even simultaneous timers need separate lines. Keep each mark at its time.
                        if i < labels {
                            Text(clock(left(t))).font(PT.figure(11)).monospacedDigit().fixedSize()
                                .alignmentGuide(.leading) { d in
                                    -min(max(0, x - d.width / 2), max(0, g.size.width - d.width))
                                }
                                .frame(width: g.size.width, height: line, alignment: .leading)
                                .offset(y: CGFloat(i) * line)
                        }
                        Capsule().fill(timerColor(t.color)).frame(width: 18, height: 8)
                            .position(x: min(max(x, 24), g.size.width - 20), y: base - 4 - CGFloat(i % 2) * 14)
                            .help("\(t.label.isEmpty ? "Timer" : t.label), rings \(t.fireAt.formatted(date: .omitted, time: .shortened))")
                    }
                }
                .frame(height: running.isEmpty ? sc(18) : 32 + CGFloat(labels) * line)
                HStack {
                    Text(running.isEmpty ? "None running" : "Now")
                    Spacer()
                    if !running.isEmpty { Text(clock(span)) }
                }
                .font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
            }
            .padding(.horizontal, sc(12)).padding(.vertical, sc(8))
        }
    }
}

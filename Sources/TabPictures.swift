// TabPictures.swift
// What Lights, Controls, Notes, Saved and Timers lead with: the bulbs in the colour they are showing,
// the levels of sound and screen, the notes as a run of cards, the saves by kind, and the timers on
// their way in. Each is drawn from what its tab already holds.

import SwiftUI

// ── Lights ──────────────────────────────────────────────────────────────────

/// A lamp per bulb, lit in the bulb's own colour and as strong as it is bright. A click switches it.
struct BulbLine: View {
    @ObservedObject var lights: LightsStore
    @Environment(\.look) private var look

    var body: some View {
        KitCard(board: true) {
            HStack(alignment: .top, spacing: 0) { ForEach(lights.bulbs.prefix(8)) { lamp($0) } }
                .padding(.vertical, sc(10)).padding(.horizontal, sc(6))
        }
    }

    private func lamp(_ b: Bulb) -> some View {
        let lit = b.on && b.reachable, c = Self.color(b)
        return Button { lights.set(b, ["state=\(b.on ? "off" : "on")"]) } label: {
            VStack(spacing: sc(5)) {
                ZStack {
                    if lit { Circle().fill(c.opacity(0.1 + 0.25 * Double(b.dimming) / 100)).frame(width: si(34), height: si(34)) }
                    Circle().fill(lit ? c.opacity(0.35 + 0.65 * Double(b.dimming) / 100) : .clear).frame(width: si(22), height: si(22))
                    Circle().strokeBorder(lit ? c : look.faint.color.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: b.reachable ? [] : [3, 3]))
                        .frame(width: si(22), height: si(22))
                }
                .frame(height: sc(36))
                Text(b.title).font(.sb(10)).foregroundStyle(lit ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
                Text(lit ? "\(b.dimming)%" : b.reachable ? "Off" : "Away").font(.sb(9.5)).monospacedDigit().foregroundStyle(look.faint.color)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle())
        .allowsHitTesting(b.reachable && !lights.busy.contains(b.mac))
        .help(b.reachable ? "Turn \(b.title) \(b.on ? "off" : "on")" : "\(b.title) is not answering")
        .animation(Motion.slow, value: b)
    }

    /// The colour a bulb is showing. White runs from candle to daylight; a scene has no one colour, so it takes the white.
    static func color(_ b: Bulb) -> Color {
        if let c = b.rgb { return Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255) }
        let t = min(1, max(0, (Double(b.temp ?? 2700) - 2200) / 4300))
        return Color(red: 1 - 0.18 * t, green: 0.72 + 0.18 * t, blue: 0.32 + 0.68 * t)
    }
}

// ── Controls ────────────────────────────────────────────────────────────────

/// How loud, how bright, and which radios are on.
struct ControlsTiles: View {
    @ObservedObject var controls: ControlsStore

    var body: some View {
        let t = tiles
        if t.count > 1 { KitTiles(tiles: t) }
    }

    private func percent(_ v: Float) -> String { "\(Int((v * 100).rounded()))%" }

    private var tiles: [KitTile] {
        func shown(_ s: String) -> Bool { !Visibility.sectionHidden("controls", s) }
        var out: [KitTile] = []
        if shown("Sound"), let v = controls.volume {
            let muted = controls.muted == true
            out.append(KitTile(title: muted ? "Muted" : "Sound", icon: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", figure: percent(v), share: muted ? 0 : Double(v),
                               help: controls.muted == nil ? "" : muted ? "Unmute" : "Mute", action: controls.muted == nil ? nil : { controls.toggleMute() }))
        }
        if shown("Display"), let b = controls.brightness {
            out.append(KitTile(title: "Display", icon: "sun.max.fill", figure: percent(b), share: Double(b)))
        }
        if shown("Wi-Fi"), let on = controls.wifiOn {
            out.append(KitTile(title: "Wi-Fi", icon: on ? "wifi" : "wifi.slash", figure: on ? "On" : "Off", lamp: on ? .clear : .idle))
        }
        if shown("Bluetooth"), let on = controls.btOn {
            let n = controls.btDevices.filter(\.connected).count
            out.append(KitTile(title: "Bluetooth", icon: "dot.radiowaves.left.and.right", figure: on ? (controls.btListed ? "\(n)" : "On") : "Off", lamp: on ? .clear : .idle,
                               help: on && controls.btListed ? "\(n) connected" : ""))
        }
        return out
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
        KitTiles(tiles: SavedKind.allCases.filter { $0 != .text || n[.text] != nil }.map { k in
            KitTile(title: k.rawValue, icon: k.icon, figure: "\(n[k] ?? 0)", on: kind == k,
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

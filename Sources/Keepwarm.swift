import SwiftUI

// ── Keep-warm: how an idle session is held, drawn over a day ────────────────
// Keep-warm pings an idle session to keep its cache alive while the chance of the
// owner coming back is worth the session's size. This draws that chance for every
// hour of the day at a few lengths of absence, marks where it is enough to warm a
// session of a chosen size, and walks one session left idle now, wake by wake.
//
// The numbers come from ~/.claude/scripts/keepwarm/keepwarm.py preview, which runs
// the same decision code the wakes run, so the picture and the behaviour agree.

struct KeepwarmHour: Decodable, Equatable {
    let hour: Int
    let band: Bool
    let chance: [String: Double]
    let warm: [String: Bool]
}

struct KeepwarmWake: Decodable, Equatable, Identifiable {
    let wake: Int
    let at_min: Int
    let clock: String
    let chance: Double
    let action: String
    let why: String
    var id: Int { wake }
}

struct KeepwarmPreview: Decodable, Equatable {
    let formula: String
    let needed: Double
    let compact_line: Double
    let on: Bool
    let away: [Int]
    let now_hour: Double
    let hours: [KeepwarmHour]
    let walk: [KeepwarmWake]

    /// The settings and the session size to draw, as keepwarm.py takes them.
    struct Trial: Hashable {
        var knobs: [String: Double]
        var ctx: Int
        var arg: String { knobs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") }
    }

    fileprivate static func run(_ t: Trial) -> KeepwarmPreview? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = [NSHomeDirectory() + "/.claude/scripts/keepwarm/keepwarm.py", "preview", "--json",
                       "--ctx", String(t.ctx), "--set", t.arg]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return try? JSONDecoder().decode(KeepwarmPreview.self, from: data)
    }
}

/// Holds the last picture and fetches a new one off the main thread, so the panel never waits on the script.
final class KeepwarmStore: ObservableObject {
    static let shared = KeepwarmStore()
    @Published private(set) var value: KeepwarmPreview?
    private var trial: KeepwarmPreview.Trial?
    private var at = Date.distantPast
    private var busy = false
    private var queued: KeepwarmPreview.Trial?

    func want(_ t: KeepwarmPreview.Trial, now: Date) {
        // asked first: while another picture is being made, the one on screen is about to be replaced by it
        if busy { queued = t; return }
        if trial == t && now.timeIntervalSince(at) < 300 { return }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            let v = KeepwarmPreview.run(t)
            DispatchQueue.main.async {
                self.value = v; self.trial = t; self.at = now; self.busy = false
                let next = self.queued
                self.queued = nil
                if let next, next != t { self.want(next, now: Date()) }
            }
        }
    }

    /// A snapshot draws once and gets no later turn, so it reads the picture where it stands.
    func now(_ t: KeepwarmPreview.Trial) -> KeepwarmPreview? {
        if CommandLine.arguments.contains("--snapshot"), value == nil { return KeepwarmPreview.run(t) }
        return value
    }
}

private extension Tone {
    func flat(_ scheme: ColorScheme) -> Color { Color(nsColor: scheme == .dark ? dark : light) }
}

/// The day as a grid: an hour per column, a length of absence per row. A cell is as
/// strong as the chance of return, green where that warms the session and red where it does not.
struct KeepwarmGrid: View {
    let preview: KeepwarmPreview
    /// The cell under the pointer, as (hour, row), so the block can read it out.
    @Binding var over: KeepwarmCell?
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    static func label(_ minutes: Int) -> String { minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h" }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(preview.away, id: \.self) { a in
                        Text(Self.label(a)).font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
                            .frame(height: sc(14))
                    }
                }
                GeometryReader { g in
                    Canvas { ctx, size in draw(&ctx, size) }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let p) = phase, g.size.width > 0, g.size.height > 0 {
                                over = KeepwarmCell(hour: min(23, max(0, Int(p.x / g.size.width * 24))),
                                                    row: min(preview.away.count - 1, max(0, Int(p.y / g.size.height * CGFloat(preview.away.count)))))
                            } else { over = nil }
                        }
                }
                .frame(height: sc(14) * CGFloat(preview.away.count))
                .help("Green: worth a ping. Stronger: likelier you're back.")
            }
            HStack {
                Text("away").fixedSize()
                Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("23")
            }
            .font(.sb(9)).monospacedDigit().foregroundStyle(look.faint.color)
        }
        .padding(.horizontal, sc(12)).padding(.top, sc(8))
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let warm = look.tone(.clear).flat(scheme), cold = look.tone(.stop).flat(scheme)
        let band = look.tone(.caution).flat(scheme)
        let w = size.width / 24, h = size.height / CGFloat(max(preview.away.count, 1))
        for col in preview.hours {
            let x = CGFloat(col.hour) * w
            for (r, a) in preview.away.enumerated() {
                let c = col.chance[String(a)] ?? 0
                let cell = CGRect(x: x + 0.5, y: CGFloat(r) * h + 0.5, width: w - 1, height: h - 1)
                let on = col.warm[String(a)] ?? false
                ctx.fill(Path(roundedRect: cell, cornerRadius: 2),
                         with: .color((on ? warm : cold).opacity(on ? 0.18 + 0.82 * c : 0.14 + 0.5 * c)))
            }
            // the owner's weighted band, as a bar along the top of its hours
            if col.band { ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: 2)), with: .color(band)) }
        }
        // now, as a frame round its hour
        let nx = CGFloat(Int(preview.now_hour) % 24) * w
        ctx.stroke(Path(CGRect(x: nx + 0.5, y: 0.5, width: w - 1, height: size.height - 1)),
                   with: .color(Color.primary.opacity(0.8)), lineWidth: 1)
        // the cell under the pointer
        if let o = over {
            ctx.stroke(Path(roundedRect: CGRect(x: CGFloat(o.hour) * w, y: CGFloat(o.row) * h, width: w, height: h), cornerRadius: 2),
                       with: .color(Color.primary), lineWidth: 1.5)
        }
    }
}

struct KeepwarmCell: Equatable {
    let hour: Int
    let row: Int
}

/// Keep-warm's block: the day grid, what the chosen session size needs, one session's walk
/// from now, the formula, and the slider that sets the session size being drawn.
struct KeepwarmBlock: View {
    let knobs: [String: Double]
    let now: Date
    @State private var ctxK = 300
    @State private var over: KeepwarmCell?
    @ObservedObject private var store = KeepwarmStore.shared
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    private var trial: KeepwarmPreview.Trial { .init(knobs: knobs, ctx: ctxK * 1000) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let v = store.now(trial) {
                KeepwarmGrid(preview: v, over: $over)
                HStack(spacing: sc(8)) {
                    if let o = over, let col = v.hours.first(where: { $0.hour == o.hour }), o.row < v.away.count {
                        let a = v.away[o.row]
                        let on = col.warm[String(a)] ?? false
                        figure(String(format: "%02d:00", o.hour), "clock")
                        figure("away " + KeepwarmGrid.label(a), "figure.walk")
                        figure(pct(col.chance[String(a)] ?? 0) + " back within the hour", "arrow.uturn.backward")
                        Spacer(minLength: 0)
                        Text(on ? "Pinged" : "Left cold").font(SBStyle.caption.weight(.semibold))
                            .foregroundStyle(on ? look.word(.clear).color : look.word(.stop).color)
                    } else {
                        figure("pinged above \(pct(v.needed))", "flame")
                            .help("Pinged while the chance you return beats this.")
                        figure("checkpoint past \(Int(v.compact_line / 1000))k", "gauge.high")
                            .help("From the second wake, larger sessions are checkpointed.")
                        Spacer(minLength: 0)
                        Text(v.on ? "On" : "Off").font(SBStyle.caption.weight(.semibold))
                            .foregroundStyle(v.on ? look.word(.clear).color : Color.secondary)
                            .help("Set with /away and the keep-warm file.")
                    }
                }
                .lineLimit(1)
                .padding(.horizontal, sc(12)).padding(.top, sc(6))
                walk(v)
                VStack(alignment: .leading, spacing: 1) {
                    Text("pinged while chance × (3.06M + cold start cost) > session size")
                    Text("chance = return model fitted on your sessions × the weight in your hours")
                }
                .font(.sb(9)).foregroundStyle(look.faint.color).lineLimit(1)
                .padding(.horizontal, sc(12)).padding(.top, sc(4)).padding(.bottom, sc(4))
                .help(v.formula)
                KitRule()
            }
            KitRow(key: "usage-keepwarm-ctx", keys: RowKeyActions(step: { by in ctxK = min(1000, max(50, ctxK + by * 50)) }),
                   mark: .none, name: "Session size", state: KitState("\(ctxK)k"), indent: true,
                   control: {
                       Slider(value: Binding(get: { Double(ctxK) }, set: { ctxK = Int(($0 / 50).rounded() * 50) }), in: 50...1000)
                           .sbControlSize(.mini)
                           .tint(look.line(lineSpace).color)
                           .scrollSteps("usage-keepwarm-ctx", inContent: true, stepper: .slider()) { by in
                               ctxK = min(1000, max(50, ctxK - by * 50))
                           }
                   })
        }
        .onAppear { store.want(trial, now: now) }
        .onChange(of: trial) { _, t in store.want(t, now: Date()) }
        .onChange(of: Int(now.timeIntervalSince1970) / 300) { _, _ in store.want(trial, now: now) }
    }

    /// One session left idle now: a dot per wake, then what ends the run and when.
    private func walk(_ v: KeepwarmPreview) -> some View {
        let pings = v.walk.filter { $0.action == "warm" }.count
        let end = v.walk.last { $0.action != "warm" }
        return HStack(spacing: sc(6)) {
            Text("Idle from now").font(SBStyle.caption).foregroundStyle(.secondary)
            HStack(spacing: 3) {
                ForEach(v.walk) { w in
                    Circle().fill(w.action == "warm" ? look.word(.clear).color : look.word(.caution).color)
                        .frame(width: si(7), height: si(7))
                        .help("Wake \(w.wake) at \(w.clock): \(w.action), \(w.why)")
                }
            }
            Text("\(pings) ping\(pings == 1 ? "" : "s")" + (end.map { ", checkpoint \($0.clock)" } ?? ", still warm"))
                .font(SBStyle.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sc(12)).padding(.top, sc(4))
        .help(end?.why ?? "")
    }

    private func pct(_ d: Double) -> String { String(format: "%.1f%%", d * 100) }

    private func figure(_ s: String, _ icon: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.sbIcon(9))
            Text(s).monospacedDigit()
        }
        .font(SBStyle.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }
}

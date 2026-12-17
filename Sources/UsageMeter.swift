import AppKit
import SwiftUI

/// How full one provider's limits are, as the card at the top of its tab: the week on the gauge with the busiest
/// model that has a week of its own and the 5 hours inside it, then every other window as a bar, so nothing the
/// provider sends is dropped. Claude and Codex give it their readings and draw nothing themselves.
struct UsageMeter: View {
    /// The panel tab it stands on, which is where a jump to the meter lands, and the provider's name in keys.
    let tab: String, source: String
    let windows: [UsageWindow]
    var models: [UsageWindow] = []
    let state: ReadingState
    let asOf: Date?
    /// Set while a fresh reading is on its way.
    var busySince: Date?
    let now: Date
    /// The colours and limits of a window; `true` asks for its signal posts too.
    let ring: (UsageWindow, Bool) -> KitRing
    /// A line under the gauge about the days ahead.
    var note: Text?
    var noteHelp = ""
    /// Free full resets the provider has given.
    var credits: [CodexResetCredit] = []
    let link: String
    let refresh: () -> Void
    let refreshHelp: String
    @Environment(\.look) private var look
    /// Whether the busiest model's week and the 5 hours are drawn as rings inside the week. Set in Settings;
    /// a limit that is not a ring is a bar below, so nothing is dropped.
    static let modelKey = "usage.meter.modelRing", fiveKey = "usage.meter.fiveRing"
    @AppStorage(UsageMeter.modelKey, store: AppDefaults.store) private var modelRing = true
    @AppStorage(UsageMeter.fiveKey, store: AppDefaults.store) private var fiveRing = true

    var body: some View {
        let week = windows.first(where: \.isWeek)
        let five = week != nil && !fiveRing ? nil : windows.first(where: \.isFive)
        let model = week == nil || !modelRing ? nil : models.first
        let others = windows.filter { !$0.isWeek && $0.id != five?.id } + models.filter { $0.id != model?.id }
        KitCard(board: true) {
            VStack(spacing: 0) {
                if case .fresh = state {} else { ReadingStatus(state: state, staleAfter: 3600).padding(sc(10)) }
                if let main = week ?? five {
                    KitMeter(main: part(main, main: true),
                             inner: [model.map { part($0, help: "The thin ring: \($0.label)'s own week") },
                                     week == nil ? nil : five.map { part($0, help: "The innermost ring") }].compactMap { $0 })
                }
                if let note {
                    KitRule()
                    note.font(PT.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, sc(12)).padding(.vertical, sc(8))
                        .help(noteHelp)
                }
                ForEach(others) { w in
                    KitRule()
                    UsageWindowBlock(window: w, now: now, ring: ring(w, false), size: .small)
                }
            }
        }
        .revealFlash("meter-" + tab)
        .id("meter-" + tab)
        .overlay(alignment: .topTrailing) { tools.padding(sc(8)) }
        .overlay(alignment: .topLeading) { if !credits.isEmpty { gift.padding(sc(8)) } }
    }

    /// A window as the meter takes it. The main ring says how long is left; the 5 hours end today, so they add the
    /// time of day. A model's week ends with the week and does not repeat it.
    private func part(_ w: UsageWindow, main: Bool = false, help: String = "") -> KitMeterPart {
        var p = KitMeterPart(id: w.id, name: w.label, ring: ring(w, main), help: help)
        guard let r = w.resetsAt else { return p }
        let clock = r.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
        if w.ended(now) { p.over = "reset " + clock } else if main || w.isFive {
            let left = countdownText(to: r, now: now)
            p.reset = .init(words: main ? "in \(left)" : "\(clock), \(left)",
                            help: "\(w.label) resets " + r.formatted(date: .abbreviated, time: .shortened))
        }
        return p
    }

    /// Free full resets, with the day the first runs out.
    private var gift: some View {
        let n = credits.count, first = credits.compactMap(\.expiresAt).min()
        return Label("\(n) reset\(n == 1 ? "" : "s")", systemImage: "gift").font(PT.caption).foregroundStyle(look.word(.changed).color)
            .help("\(n) free full reset\(n == 1 ? "" : "s")" + (first.map { ", first expires " + $0.formatted(.dateTime.day().month(.abbreviated)) } ?? ""))
    }

    /// How old the reading is, read again, and the provider's own page.
    private var tools: some View {
        HStack(spacing: sc(7)) {
            if let d = asOf {
                Text(age(d)).font(PT.caption).monospacedDigit()
                    .foregroundStyle(Date().timeIntervalSince(d) > 3600 ? look.word(.caution).color : Color.secondary)
                    .help("Read " + d.formatted(date: .abbreviated, time: .shortened))
            }
            if let since = busySince { PendingMark(since: since) } else {
                Button(action: refresh) { Image(systemName: "arrow.clockwise").font(.sbIcon(11)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help(refreshHelp)
                    .keyRow("usage-refresh-\(source)", RowKeyActions(primary: refresh))
            }
            Link(destination: URL(string: link)!) { Image(systemName: "arrow.up.right").font(.sbIcon(11)) }
                .foregroundStyle(.secondary).help("Usage page: " + link)
                .keyRow("usage-link-\(source)", RowKeyActions(primary: { NSWorkspace.shared.open(URL(string: link)!) }))
        }
    }
}

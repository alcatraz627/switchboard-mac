// KitDraft.swift
// Trying a change before living with it. On Pace, Keep-warm and Appetite a control moves the
// picture at once and nothing else; the bar at the foot of the panel then offers Apply and
// Reset. Two shared pieces live here with it: that bar, and the one line of help that opens.

import SwiftUI

/// What has been changed on the Usage tabs and not applied yet. It outlives the tab and the panel, so
/// looking something up elsewhere never loses a half-made change; quitting the app does.
final class Drafts: ObservableObject {
    static let shared = Drafts()

    private var recent = [String]()
    func touched(_ key:String) {
        recent.removeAll { $0 == key }
        recent.insert(key,at:0)
        if recent.count > 256 { recent.removeLast() }
    }
    func latest(in items:[PendingEdit])->PendingEdit? {
        for key in recent {
            if let item = items.first(where:{ $0.id == key || ($0.tab == "pace" && key == "pace-"+$0.name) }) { return item }
        }
        return items.last
    }
    /// Policy values being tried, by key.
    @Published private(set) var values: [String: PolicyValue] = [:]
    /// The leans being tried, or nil when they are as stored.
    @Published var leans: [Lean]? {
        didSet {
            let before = oldValue ?? LeansStore.shared.leans
            for item in (leans ?? [])+before where leans?.first(where:{$0.id == item.id}) != before.first(where:{$0.id == item.id}) {
                touched("lean-"+item.id)
                touched("removed-"+item.id)
            }
        }
    }
    @Published var library: [WhenRule]? {
        didSet {
            let before = oldValue ?? LeansStore.shared.library
            for item in library ?? [] where before.first(where:{$0.id == item.id}) != item { touched("preset-"+item.id) }
        }
    }
    /// Rules being tried on a setting, by its key.
    @Published private var settings: [String: WhenRow] = [:]
    /// The saved rules each of those was begun on.
    private var begun: [String: WhenRow] = [:]
    func rules(_ key: String) -> WhenRow? { settings[key].map { r in WhenRow(base: SettingRules.shared.settings[key]?.plain ?? r.base, rules: r.rules, snooze: r.snooze) } }
    func setRules(_ key: String, _ row: WhenRow, stored: WhenRow) {
        touched("rules-"+key)
        if settings[key] == nil { begun[key] = stored }
        settings[key] = row.rules == stored.rules && row.snooze == stored.snooze ? nil : row
    }
    func discardRules(_ key: String) { settings[key] = nil }
    var ruled: [String] { settings.keys.sorted() }

    /// Set when the pace values are to hold only until this time.
    @Published var paceUntil: Date?

    @Published var scheduleChanged = false
    @Published var scheduleReady = false
    @Published var temporarySchedule = false

    static func isPace(_ key: String) -> Bool { key.hasPrefix("ops.weekpace") }

    /// Writes on their way, by key, and how many batches are still out.
    private var sending: [String: PolicyValue] = [:]
    @Published private(set) var batches = 0

    /// Only the row under the pointer needs every step. The other views share the latest sample.
    final class Slide: ObservableObject {
        @Published fileprivate(set) var value: Double?
        fileprivate var reserveDetail = false
    }
    private var drag: (row: Slide, space: String, key: String, stored: PolicyValue)?
    private var preview: DispatchWorkItem?
    private var nextPreview = DispatchTime.now()

    func slide(_ row: Slide, in space: String, key: String, stored: PolicyValue, to value: Double) {
        if drag?.row !== row || drag?.key != key {
            finishSlide()
            drag = (row, space, key, stored)
            row.reserveDetail = values[key] != nil
            nextPreview = .now()
        }
        row.value = value
        guard preview == nil else { return }
        if DispatchTime.now() >= nextPreview { publishSlide() }
        else {
            // A pause with the button still down should leave the chart at the thumb.
            let work = DispatchWorkItem { [weak self] in self?.publishSlide() }
            preview = work
            DispatchQueue.main.asyncAfter(deadline: nextPreview, execute: work)
        }
    }

    private func publishSlide() {
        preview = nil
        guard let drag, let value = drag.row.value else { return }
        nextPreview = .now() + 1.0 / 12
        if (values[drag.key] ?? sending[drag.key] ?? drag.stored) != .number(value) {
            set(drag.key, .number(value), stored: drag.stored)
        }
    }

    func finishSlide(_ row: Slide? = nil, in space: String? = nil) {
        guard let drag, row == nil || row === drag.row, space == nil || space == drag.space else { return }
        preview?.cancel()
        publishSlide()
        drag.row.value = nil
        self.drag = nil
        clearUnusedTimer()
    }

    // Crossing the saved value on the way to a new one must not discard the chosen end time.
    private func clearUnusedTimer() {
        if paceUntil != nil, !values.keys.contains(where: Self.isPace) { paceUntil = nil }
    }

    /// Tries a value. Going back to the stored one forgets the draft, unless another value is on its way there.
    func set(_ key: String, _ value: PolicyValue, stored: PolicyValue?) {
        touched("draft-"+key)
        if value == (sending[key] ?? stored) { values[key] = nil } else if values[key] != value { values[key] = value }
        if drag == nil { clearUnusedTimer() }
    }

    /// The tabs holding a change, in their order along the line.
    var changed: [String] {
        var out: [String] = []
        if !settings.isEmpty { out.append("usage") }
        if scheduleChanged || values.keys.contains(where: Self.isPace) { out.append("pace") }
        if values.keys.contains(where: { $0.hasPrefix("keepwarm.") || $0.hasPrefix("away.") }) { out.append("keepwarm") }
        if library != nil || leans != nil || values.keys.contains(where: { $0.hasPrefix("ops.subagent") || $0.hasPrefix("ops.workflow") }) { out.append("appetite") }
        return out
    }

    func reset() { if scheduleChanged { PaceStore.shared.reset() }; finishSlide(); values = [:]; settings = [:]; leans = nil; library = nil; paceUntil = nil }

    /// Writes everything being tried, everywhere. What could not be written stays a draft, with the reason in the bar.
    func apply(_ policy: PolicyStore) {
        guard batches == 0 else { return }
        finishSlide()
        policy.failures[Self.row] = nil
        if let until = paceUntil, until <= Date() {
            paceUntil = nil
            policy.failures[Self.row] = "The time you picked has passed. Pick another, or apply for good."
            return
        }
        if scheduleChanged {
            guard scheduleReady else { return }
            batches += 1
            PaceStore.shared.apply { error in
                self.batches -= 1
                if let error { policy.failures[Self.row] = error }
            }
        }
        let pace = values.filter { Self.isPace($0.key) }
        if let until = paceUntil {
            // a value already running on a timer goes back to what it was going back to, not to the timed one
            let usual = policy.everywhere.reduce(into: [String: PolicyValue]()) { out, i in
                out[i.key] = i.snooze.flatMap { $0.expired ? nil : $0.then } ?? i.value
            }
            let changes = pace.compactMap { k, v in usual[k].map { (key: k, new: v, usual: $0) } }
            send(pace) { done in policy.startTimed(changes, until: until, failure: Self.row, done: done) }
        }
        let plain = paceUntil == nil ? values : values.filter { !Self.isPace($0.key) }
        // what Apply was pressed on; a change made while it is being saved waits for the next one
        let tried = Tried(settings: settings, leans: leans, library: library, seen: LeansStore.shared.leans)
        guard !plain.isEmpty else { return applyRules(tried, policy) }
        // setting a plain value can change the rule document too, so the rules are saved on what that leaves
        batches += 1
        send(plain) { done in
            policy.setAll(plain, failure: Self.row) { ok in
                done(ok)
                if ok, !tried.settings.isEmpty { SettingRules.shared.reload { self.applyRules(tried, policy); self.batches -= 1 } }
                else { if ok { self.applyRules(tried, policy) }; self.batches -= 1 }
            }
        }
    }

    private struct Tried {
        let settings: [String: WhenRow], leans: [Lean]?, library: [WhenRule]?
        /// The saved leans the tried ones were made from.
        let seen: [Lean]
    }

    /// Both kinds of rule live in one document, saved at the revision it was read at, so one waits for the other. A
    /// condition can be shared by both, so when the settings are turned down the leans wait with them.
    private func applyRules(_ tried: Tried, _ policy: PolicyStore) {
        let leansToo = tried.leans != nil || tried.library != nil, sent = tried.settings
        if sent.isEmpty { if leansToo { applyLeans(tried, policy) }; return }
        batches += 1
        SettingRules.shared.save(sent, begun: begun) { complaint, moved in
            if let complaint {
                policy.failures[Self.row] = complaint
                // these were named as changed, so a second Apply means it for them and for no others
                for k in moved { self.begun[k] = SettingRules.shared.settings[k]?.row }
            } else {
                for (k, v) in sent {
                    if self.settings[k] == v { self.settings[k] = nil } else { self.begun[k] = SettingRules.shared.settings[k]?.row }
                }
            }
            LeansStore.shared.reload {
                if leansToo, complaint == nil { self.applyLeans(tried, policy) }
                self.batches -= 1
            }
            policy.reload()
        }
    }

    private func applyLeans(_ tried: Tried, _ policy: PolicyStore) {
        batches += 1
        let saved = LeansStore.shared.leans
        LeansStore.shared.save(tried.leans.map { Lean.rebase($0, from: tried.seen, onto: saved) } ?? saved, library: tried.library) { [weak self] complaint in
            self?.batches -= 1
            if let complaint { policy.failures[Self.row] = complaint }
            SettingRules.shared.reload()
        }
    }

    private func send(_ written: [String: PolicyValue], _ write: (@escaping (Bool) -> Void) -> Void) {
        batches += 1
        sending.merge(written) { _, new in new }
        write { [weak self] ok in
            guard let self else { return }
            self.batches -= 1
            for (k, v) in written {
                self.sending[k] = nil
                // dropped once stored, unless it has been changed again since
                if ok, self.values[k] == v { self.values[k] = nil }
            }
            if self.drag == nil { self.clearUnusedTimer() }
        }
    }

    static let row = "usage-drafts"

    func discardValue(_ key:String) {
        values[key] = nil
        clearUnusedTimer()
    }
}

/// Reset and Apply for changes not saved yet, with the tabs that hold them. It sits in the footer, so a
/// change never moves the page or floats over it.
struct DraftActions: View {
    var previewOpen = false
    @ObservedObject var policy: PolicyStore
    @ObservedObject private var drafts = Drafts.shared
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: PT.gapS) {
            KitLamp(aspect: .changed)
            PendingLine(policy:policy,previewOpen:previewOpen)
            Spacer(minLength: 4)
            Button { withAnimation(Motion.slow) { drafts.reset() } } label: { Label("Reset", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.borderless).font(PT.label)
                .disabled(drafts.batches > 0)
                .footerTip("Back to what is saved")
            Button { drafts.apply(policy) } label: { Label(drafts.paceUntil == nil && !drafts.temporarySchedule ? "Apply" : "Start", systemImage: "checkmark") }
                .buttonStyle(.borderedProminent).sbControlSize(.small)
                .tint(look.aspect.changed.color)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(drafts.batches > 0 || (drafts.scheduleChanged && !drafts.scheduleReady))
                .footerTip("Save and use it (\u{2318}\u{21A9})")
        }
    }
}

/// Why a change could not be saved, above the footer. On a desk panel, which has no footer, the actions too.
struct DraftBar: View {
    var actions = true
    @ObservedObject var policy: PolicyStore
    @ObservedObject private var drafts = Drafts.shared
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 0) {
            if !drafts.changed.isEmpty, actions || policy.failures[Drafts.row] != nil {
                VStack(spacing: 0) {
                    KitRule()
                    if actions { DraftActions(policy: policy).padding(.horizontal, PT.gap).frame(height: PT.hit + 2 * PT.gapS) }
                    if let f = policy.failures[Drafts.row] {
                        RowFailure(message: f, dismiss: { policy.failures[Drafts.row] = nil })
                    }
                }
                .background(look.cardFill.color)
                .transition(Motion.arrive)
            }
        }
        .animation(Motion.slow, value: drafts.changed)
    }
}

/// One policy value as a row that tries a change instead of making it. The controls are the ones
/// `PolicyRowView` draws, so a setting looks the same whether it applies at once or waits.
struct DraftRow: View {
    let item: PolicyItem
    var name: String?
    var mark: KitMark = .none
    var indent = false
    @ObservedObject private var drafts = Drafts.shared
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.panelSpace) private var space
    @StateObject private var slide = Drafts.Slide()

    private var shown: PolicyValue { drafts.values[item.key] ?? item.value }
    private var number: Double { if case .number(let d) = shown { return d }; return 0 }
    private var changed: Bool { drafts.values[item.key] != nil }
    private func put(_ v: PolicyValue) { drafts.set(item.key, v, stored: item.value) }

    /// The stored value, said under the name while another is being tried.
    private var was: String? {
        guard changed else { return nil }
        if case .slider(_, _, _, let unit) = item.kind, case .number(let n) = item.value { return "now " + PolicyItem.figure(n, unit: unit, key: item.key) }
        return "now " + PolicyWords.word(item.value)
    }

    var body: some View {
        let title = name ?? Names.policy(item.key, item.label)
        Group {
            switch item.kind {
            // an hour of the clock steps round midnight, as a block on Pace does
            case .slider where item.key.hasSuffix("_hour"):
                KitRow(mark: mark, name: title, detail: was, detailLines: 2, indent: indent, control: {
                    FormDial(key: "draft-" + item.key, title: title, value: Binding(get: { number * 60 }, set: { put(.number(Double(Int($0) / 60 % 24))) }),
                             range: 0...1439, step: 60, clock: true, width: 104)
                })
                    .changedDot(changed ? "Not applied yet" : nil).controlWidth(sw(104))
            case .slider(let lo,let hi,let step,let unit) where item.key == "ops.workflow_size":
                KitRow(mark:mark,name:title,detail:was,control:{
                    FormDial(key:"draft-"+item.key,title:title,value:Binding(get:{number},set:{put(.number($0))}),
                             range:lo...hi,step:step,unit:unit,integral:true)
                }).changedDot(changed ? "Not applied yet" : nil).controlWidth(sw(106))
            case .slider(let lo, let hi, let step, let unit):
                KitRow(key: "draft-" + item.key, keys: RowKeyActions(step: { nudge($0, lo, hi, step) }), mark: mark, name: title,
                       detail: slide.value == nil ? was : (slide.reserveDetail ? " " : nil), detailLines: 2,
                       state: KitState(PolicyItem.figure(slide.value ?? number, unit: unit, key: item.key)), indent: indent,
                       control: {
                           KitStepped(title: title, value: slide.value ?? number, range: lo...hi,
                                      turn: { put(.number(min(hi, max(lo, number + Double($0) * step)))) }) { Slider(value: Binding(get: { slide.value ?? number }, set: {
                               drafts.slide(slide, in: space, key: item.key, stored: item.value,
                                            to: (($0 - lo) / step).rounded() * step + lo)
                           }), in: lo...hi, onEditingChanged: { editing in
                               if !editing { drafts.finishSlide(slide) }
                           })
                               .onDisappear { drafts.finishSlide(slide) }
                               .sbControlSize(.mini).tint(look.line(lineSpace).color)
                               .scrollSteps("draft-" + item.key, inContent: true, stepper: .slider()) { nudge(-$0, lo, hi, step) } }
                       })
                    .wrapsName().changedDot((slide.value == nil ? changed : slide.reserveDetail) ? "Not applied yet" : nil).controlWidth(KitCol.stepped)
            case .toggle(let on, let off):
                KitSwitchRow(key: "draft-" + item.key, keys: RowKeyActions(toggle: { put(.text(shown == .text(on) ? off : on)) }), mark: mark, name: title,
                             isOn: Binding(get: { shown == .text(on) }, set: { put(.text($0 ? on : off)) }))
                    .changedDot(changed ? "Not applied yet" : nil)
            case .segmented(let opts), .menu(let opts):
                KitRow(key: "draft-" + item.key, keys: RowKeyActions(step: { by in
                           put(.text(opts[min(opts.count - 1, max(0, (opts.firstIndex(of: shown.cli) ?? 0) + by))]))
                       }), mark: mark, name: title, detail: was, detailLines: 2, indent: indent,
                       control: {
                           KitChoice(title:title,words:opts,value:Binding(get:{shown.cli},set:{put(.text($0))}),width:PT.control)
                       })
                    .wrapsName().changedDot(changed ? "Not applied yet" : nil).controlWidth(PT.control)
            case .hours:
                EmptyView()   // drawn as blocks on the Pace tab
            }
        }
        .help(item.help).id("draft-"+item.key)
    }

    private func nudge(_ by: Int, _ lo: Double, _ hi: Double, _ step: Double) {
        let notch = max(step, ((hi - lo) / 20).rounded())
        put(.number(min(hi, max(lo, number + Double(by) * notch))))
    }
}

// ── One line of help that opens ─────────────────────────────────────────────

/// What sits under a control to explain it: one short line, and behind its chevron a line per fact.
/// It never draws a paragraph.
struct KitAside: View {
    struct Line: Identifiable {
        var lamp: Aspect?
        let name: String
        var detail: String?
        var id: String { name + (detail ?? "") }
    }
    let icon: String
    let words: String
    let lines: [Line]
    var key: String?
    /// A small drawing after the words.
    var figure: AnyView?
    @State private var open: Bool
    @Environment(\.look) private var look

    init(icon: String, words: String, lines: [Line], key: String? = nil, figure: AnyView? = nil, startOpen: Bool = false) {
        self.figure = figure
        self.icon = icon; self.words = words; self.lines = lines; self.key = key
        _open = State(initialValue: startOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.slow) { open.toggle() } } label: {
                HStack(spacing: PT.gapS) {
                    Image(systemName: icon).font(.sbIcon(11)).foregroundStyle(look.faint.color).frame(width: si(16))
                    Text(words).font(PT.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let figure { figure }
                    Spacer(minLength: 4)
                    if !lines.isEmpty {
                        Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold)).foregroundStyle(look.faint.color)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                }
                .padding(.horizontal, PT.gapS).frame(height: PT.hit).contentShape(Rectangle())
            }
            .buttonStyle(KitPressStyle())
            .disabled(lines.isEmpty)
            .keyRow("aside-" + (key ?? icon), RowKeyActions(isOpen: { open }, setOpen: { o in withAnimation(Motion.slow) { open = o } }), name: words)
            VStack(alignment: .leading, spacing: 0) {
                if open {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { l in
                            HStack(alignment: .firstTextBaseline, spacing: sc(7)) {
                                Group { if let a = l.lamp { KitLamp(aspect: a) } else { Circle().fill(look.faint.color).frame(width: 3, height: 3) } }
                                    .frame(width: si(16))
                                Text(l.name).font(PT.caption).fixedSize(horizontal: false, vertical: true)
                                if let d = l.detail {
                                    Text(d).font(PT.caption).foregroundStyle(look.faint.color).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, sc(9)).padding(.vertical, sc(3))
                        }
                    }
                    .padding(.bottom, sc(4))
                    .transition(Motion.arrive)
                }
            }
            .clipped()
        }
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

/// Tries, resets and applies changes against a scratch policy folder: what is written, when, and what a running
/// session would then read. The owner's own store is only copied from, for its registry.
func probeDrafts(paceOnly: Bool = false) -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let trial = Drafts(), row = Drafts.Slide()
    let ramp = "ops.weekpace_ramp_pct"
    func move(_ n: Double) { trial.slide(row, in: "menu", key: ramp, stored: .number(5), to: n) }
    var samples: [PolicyValue] = []
    let watch = trial.$values.sink { if let v = $0[ramp] { samples.append(v) } }
    withExtendedLifetime(watch) {
        for n in 6...35 { move(Double(n)) }
        check("a burst moves the thumb immediately and sends one chart sample", row.value == 35 && samples == [.number(6)])
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        check("the chart catches up during a pause", samples == [.number(6), .number(35)])
        move(36)
        trial.finishSlide(in: "desk")
        check("closing a different panel leaves the slider alone", row.value == 36)
        trial.finishSlide(in: "menu")
        check("closing the panel keeps the last step", row.value == nil && trial.values[ramp] == .number(36))
        move(37); move(38)
        trial.finishSlide(row)
        trial.finishSlide(row)
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        check("release or removal keeps the exact step once", samples.suffix(2) == [.number(37), .number(38)] && row.value == nil)
        let until = Date().addingTimeInterval(600)
        trial.paceUntil = until
        move(5); move(40)
        trial.finishSlide(row)
        check("crossing the saved value keeps a timed draft", trial.paceUntil == until && trial.values[ramp] == .number(40))
        move(39); move(5)
        trial.finishSlide(row)
        check("dragging back to the stored value leaves no draft", trial.changed.isEmpty && trial.paceUntil == nil)
    }
    let fm = FileManager.default, pol = NSTemporaryDirectory() + "sb-drafts-probe-\(getpid())"
    try? fm.createDirectory(atPath: pol, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: pol) }
    guard (try? fm.copyItem(atPath: NSHomeDirectory() + "/.claude/policy/registry.json", toPath: pol + "/registry.json")) != nil else {
        return lines + ["ok   no policy store on this Mac, so nothing to apply"]
    }
    let before = PolicyCLI.extraEnv
    PolicyCLI.extraEnv = ["POL_ROOT": pol]
    defer { PolicyCLI.extraEnv = before }
    let here = LeansStore.shared
    func wait(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }
    func stored(_ k: String) -> String { PolicyCLI.run(["get", k]).out.trimmingCharacters(in: .whitespacesAndNewlines) }

    let store = PolicyStore(), d = paceOnly ? Drafts() : Drafts.shared
    d.reset()
    var ready = false
    store.reload { ready = true }
    wait { ready }
    if !paceOnly { LeansStore.shared.reload() }
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    func value(_ k: String) -> PolicyValue? { store.items.first { $0.key == k }?.value }
    let blocks = PaceTab.blocksKey, due = "keepwarm.due_min"

    if paceOnly {
        d.set(blocks, .text("22-8:56,9-14:64"), stored: value(blocks))
        d.apply(store)
        wait { d.changed.isEmpty || store.failures[Drafts.row] != nil }
        check("Legacy Pace applies", stored(blocks) == "22-8:56,9-14:64")
    } else {
        d.set(blocks, .text("22-8:56,9-14:64"), stored: value(blocks))
        d.set(due, .number(40), stored: value(due))
        d.leans = [Lean(about: "Fable", way: "less")]
        check("a change waits on its own tab", d.changed == ["pace", "keepwarm", "appetite"] && stored(blocks) == "none", d.changed.joined(separator: ","))
        d.set(due, value(due)!, stored: value(due))
        check("going back to the saved value is no change", d.changed == ["pace", "appetite"])
        d.reset()
        check("Reset forgets everything and writes nothing", d.changed.isEmpty && stored(blocks) == "none")

        d.set(blocks, .text("22-8:56,9-14:64"), stored: value(blocks))
        d.set(due, .number(40), stored: value(due))
        d.leans = [Lean(about: "Fable", way: "less")]
        d.apply(store)
        wait { d.changed.isEmpty || store.failures[Drafts.row] != nil }
        check("Apply writes all of it and the bar goes", d.changed.isEmpty && stored(blocks) == "22-8:56,9-14:64" && stored(due) == "40", store.failures[Drafts.row] ?? "")
        check("the lean is in the list agents hear", LeansStore.shared.leans.map(\.about) == ["Fable"])
        let s = PaceSettings.read(store.items)
        check("an hour has its block's own number", s.blocks.first { $0.covers(23) }?.aim == 56 && s.blocks.first { $0.covers(10) }?.aim == 64)

        // another hand adds a lean while one is being tried
        d.leans = [Lean(about: "Fable", way: "more")]
        _ = LeansStore.run(["add", "Gemini", "less"])
        d.apply(store)
        wait { store.failures[Drafts.row] != nil && d.batches == 0 }
        let first = here.leans.map(\.about)
        d.apply(store)
        wait { d.changed.isEmpty }
        check("a lean added elsewhere is kept, and shown before the second Apply", Set(first) == ["Fable", "Gemini"]
              && Set(here.leans.map { $0.about + " " + $0.way }) == ["Fable more", "Gemini less"], here.leans.map { $0.about + " " + $0.way }.joined(separator: ","))

        d.set(due, .number(45), stored: value(due))
        d.apply(store)
        d.set(due, .number(40), stored: value(due))
        wait { d.batches == 0 }
        check("a change made while one is being saved is not lost", d.values[due] == .number(40) && stored(due) == "45")
        d.reset()

        // a rule and a new plain value waiting together on one setting
        let rules = SettingRules.shared
        func read() { var back = false; rules.reload { back = true }; wait { back } }
        read()
        let always = WhenRule(id: "always", name: nil, enabled: true, value: "30", when: WhenTerm(all: []))
        if let s = rules.settings[due] { d.setRules(due, WhenRow(base: s.plain ?? "", rules: [always], snooze: nil), stored: s.row) }
        d.apply(store)
        wait { d.changed.isEmpty && d.batches == 0 || store.failures[Drafts.row] != nil }
        read()
        ready = false; store.reload { ready = true }; wait { ready }
        if let s = rules.settings[due], let item = store.everywhere.first(where: { $0.key == due }) {
            let answer = s.worded.first?.answer
            check("a rule's answer keeps its own name for the week chart and says it with its unit", answer?.value == "30" && answer?.said == "30m", "\(answer as Any)")
            check("under a rule the row still shows the owner's own value", item.value == .number(30) && rules.plain(item).value == .number(45), "\(item.value)")
            var off = always
            off.enabled = false
            d.setRules(due, WhenRow(base: "45", rules: [off], snooze: nil), stored: s.row)
            d.set(due, .number(40), stored: rules.plain(item).value)
            let waiting = d.pending(store)
            check("a rule and a plain value waiting on one setting are two changes, the newest named", waiting.count == 2 && Set(waiting.map(\.id)).count == 2
                  && d.latest(in: waiting)?.id == "draft-" + due, waiting.map(\.line).joined(separator: " / "))
            check("the plain change starts from the owner's value, not the rule's", waiting.first { $0.id == "draft-" + due }?.old == "45 m", waiting.map(\.line).joined(separator: " / "))
            check("and the week is tried over the value being tried", RuledRow.tried(due, s, d).base == "40")
            // the rule is switched off elsewhere while a change to it waits
            d.reset()
            var nudged = always
            nudged.value = "35"
            d.setRules(due, WhenRow(base: "45", rules: [nudged], snooze: nil), stored: s.row)
            var turned = false
            rules.save([due: WhenRow(base: "45", rules: [off], snooze: nil)], begun: [due: s.row]) { complaint, _ in turned = complaint == nil }
            wait { turned }
            store.failures[Drafts.row] = nil
            d.apply(store)
            wait { store.failures[Drafts.row] != nil && d.batches == 0 }
            check("a rule changed elsewhere is not written over by an older draft", turned && rules.settings[due]?.rules.first?.enabled == false && d.ruled == [due], store.failures[Drafts.row] ?? "")
            d.apply(store)
            wait { d.changed.isEmpty && d.batches == 0 }
            check("and a second Apply is the owner's word on it", rules.settings[due]?.rules.first?.value == "35")
            // another rule is tried while Apply is still saving a plain value
            let other = "keepwarm.max_pings"
            if let o = rules.settings[other], let item = store.everywhere.first(where: { $0.key == due }) {
                d.set(due, .number(41), stored: rules.plain(item).value)
                d.apply(store)
                d.setRules(other, WhenRow(base: o.plain ?? "", rules: [WhenRule(id: "late", enabled: true, value: "1", when: WhenTerm(all: []))], snooze: nil), stored: o.row)
                wait { d.values.isEmpty && d.batches == 0 || store.failures[Drafts.row] != nil }
                check("a rule tried while Apply is saving waits for the next Apply", d.ruled == [other] && rules.settings[other]?.rules.isEmpty == true, store.failures[Drafts.row] ?? "")
                // both were changed elsewhere; the first is named, and so is the second
                d.reset()
                let first = rules.settings[due]!.row, second = rules.settings[other]!.row
                func one(_ id: String, _ v: String) -> WhenRow { WhenRow(base: "", rules: [WhenRule(id: id, enabled: true, value: v, when: WhenTerm(all: []))], snooze: nil) }
                var done = false
                rules.save([due: one("a", "31"), other: one("b", "1")], begun: [:]) { _, _ in done = true }
                wait { done }
                var named = [String]()
                rules.save([due: one("a", "32"), other: one("b", "2")], begun: [due: first, other: second]) { _, moved in named = moved }
                check("every setting changed elsewhere is named at once", named == [due, other].sorted(), named.joined(separator: " "))
            } else { check("a second Keep-warm setting takes rules", false) }
        } else { check("a rule on Keep-warm is saved", false, store.failures[Drafts.row] ?? "") }
        d.reset()

    }
    d.set(blocks, .text("22-8:20"), stored: value(blocks))
    d.paceUntil = Date().addingTimeInterval(-60)
    d.apply(store)
    check("a time that has passed says so", store.failures[Drafts.row] != nil && d.changed == ["pace"] && stored(blocks) == "22-8:56,9-14:64")

    d.set(blocks, .text("22-8:40"), stored: value(blocks))
    d.paceUntil = Date().addingTimeInterval(3600)
    d.apply(store)
    wait { d.changed.isEmpty || store.failures[Drafts.row] != nil }
    d.set(blocks, .text("22-8:30"), stored: value(blocks))
    d.paceUntil = Date().addingTimeInterval(3600)
    d.apply(store)
    wait { d.changed.isEmpty || store.failures[Drafts.row] != nil }
    let held = store.items.first { $0.key == blocks }
    check("values set until a time go back to the saved ones after it",
          stored(blocks) == "22-8:30" && held?.snooze?.then == .text("22-8:56,9-14:64") && d.paceUntil == nil, store.failures[Drafts.row] ?? stored(blocks))
    if let held {
        store.endTimed([held], failure: PaceTab.overrideRow)
        wait { store.busyKey == nil && !store.reloading }
        check("End now puts them back early", stored(blocks) == "22-8:56,9-14:64", stored(blocks))
    }

    d.set(blocks, .text("25-9:5"), stored: value(blocks))
    d.apply(store)
    wait { store.failures[Drafts.row] != nil && d.batches == 0 }
    check("a refused change stays a draft and says why", d.changed == ["pace"] && store.failures[Drafts.row] != nil)
    d.reset()
    return lines
}

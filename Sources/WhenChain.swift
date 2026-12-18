import SwiftUI

/// A rule's conditions as one list with a word between each pair. "And" binds tighter than "or" unless the owner moves
/// the brackets, so flipping one word regroups the rest and none is ever placed by hand.
struct WhenChain: Equatable {
    var terms: [WhenTerm] = []
    /// True where the word after a condition is "or". One shorter than `terms`.
    var ors: [Bool] = []
    /// The brackets stand round the runs of "or": "a and (b or c)".
    var tightOr = false
    /// When the rule stops for good. It ends the whole rule, so no word joins it to the conditions.
    var ends: [WhenTerm] = []

    init(_ saved: WhenTerm) {
        var found = [WhenTerm]()
        func strip(_ t: WhenTerm) -> WhenTerm? {
            if t.end != nil { found.append(t); return nil }
            guard !t.children.isEmpty else { return t.blank ? nil : t }
            var copy = t
            copy.children = t.children.compactMap(strip)
            return copy.children.isEmpty ? nil : copy
        }
        var root = strip(saved) ?? WhenTerm(all: [])
        if root.any == nil, root.children.count == 1, !root.children[0].children.isEmpty { root = root.children[0] }
        ends = found
        let loose = root.any != nil
        tightOr = !loose && root.children.contains { $0.any != nil }
        for child in root.children {
            for (j, term) in (child.children.isEmpty ? [child] : child.children).enumerated() {
                if !terms.isEmpty { ors.append(j == 0 ? loose : child.any != nil) }
                terms.append(term)
            }
        }
    }

    /// The conditions, then the end.
    var all: [WhenTerm] { terms + ends }
    subscript(i: Int) -> WhenTerm {
        get { all[i] }
        set { if i < terms.count { terms[i] = newValue } else { ends[i - terms.count] = newValue } }
    }
    /// Whether the brackets could stand elsewhere.
    var mixed: Bool { ors.contains(true) && ors.contains(false) }

    /// The runs that belong together, as places in `terms`.
    var groups: [[Int]] {
        guard !terms.isEmpty else { return [] }
        var out = [[0]]
        for i in ors.indices {
            if ors[i] == tightOr { out[out.count - 1].append(i + 1) } else { out.append([i + 1]) }
        }
        return out
    }
    var root: WhenTerm {
        func pack(_ t: [WhenTerm], or: Bool) -> WhenTerm { or ? WhenTerm(any: t) : WhenTerm(all: t) }
        let runs = groups.map { $0.map { terms[$0] } }
        let core = runs.count > 1 ? pack(runs.map { $0.count == 1 ? $0[0] : pack($0, or: tightOr) }, or: !tightOr) : pack(terms, or: terms.count > 1 && tightOr)
        return ends.isEmpty ? core : WhenTerm(all: (core.any == nil ? core.children : [core]) + ends)
    }

    mutating func insert(_ term: WhenTerm, at place: Int) {
        guard term.end == nil else { ends.append(term); return }
        let i = min(terms.count, max(0, place))
        terms.insert(term, at: i)
        // a rule that is all "or" goes on that way
        if terms.count > 1 { ors.insert(!ors.isEmpty && !ors.contains(false), at: min(ors.count, max(0, i - 1))) }
    }
    mutating func remove(at i: Int) {
        guard all.indices.contains(i) else { return }
        guard i < terms.count else { ends.remove(at: i - terms.count); return }
        terms.remove(at: i)
        if !ors.isEmpty { ors.remove(at: max(0, i - 1)) }
    }
    /// The words stay where they are and the conditions change places.
    mutating func move(_ from: Int, to: Int) {
        guard terms.indices.contains(from) else { return }
        let term = terms.remove(at: from)
        terms.insert(term, at: min(terms.count, max(0, to)))
    }
    /// The whole rule in one line.
    var brief: String {
        let runs = groups.map { g -> String in
            let text = g.map { terms[$0].label }.joined(separator: tightOr ? " or " : " + ")
            return tightOr && g.count > 1 && groups.count > 1 ? "(" + text + ")" : text
        }
        let said = [runs.joined(separator: tightOr ? " + " : " or ")].filter { !$0.isEmpty } + ends.map(\.label)
        return said.isEmpty ? "Always" : said.joined(separator: " · ")
    }
}

extension WhenRule {
    /// Changes the conditions, unless that would give the rule a second end. A rule that had ended stays off until it is switched on again, even when its end moves.
    mutating func edit(at now: Date, _ body: (inout WhenChain) -> Void) {
        var chain = WhenChain(when)
        let ends = chain.ends.count
        body(&chain)
        // a condition turned into an end leaves its group and stands last
        chain = WhenChain(chain.root)
        guard !chain.all.isEmpty, chain.ends.count <= max(1, ends) else { return }
        if ended(now) != nil { enabled = false }
        when = chain.root
    }
}

extension WhenTerm {
    /// The same condition the other way round, or nil where the engine has no word for it.
    var opposite: WhenTerm? {
        var t = self
        if let a = account { t.account = WhenAccount(match: a.except, except: a.match, name: a.name); return t }
        if var m = meter {
            (m.lt, m.gte, m.lte, m.gt) = (m.gte, m.lt, m.gt, m.lte)
            t.meter = m
            return t
        }
        if let r = reset { t.reset?.test = r.test == "before" ? "from" : "before"; return r.bound == nil && t.valid ? t : nil }
        guard let s = schedule, s.dates == nil else { return nil }
        if let h = s.hours, h.count == 2, s.weekdays == nil { t.schedule?.hours = [h[1], h[0]]; return t }
        if s.hours == nil, let days = s.weekdays, days.count < 7 { t.schedule?.weekdays = PaceWhen.days.filter { !days.contains($0) }; return t }
        return nil
    }
    /// No condition at all, which is how a rule that always holds is written.
    var blank: Bool { self == WhenTerm() || self == WhenTerm(all: []) || self == WhenTerm(any: []) }
    var icon: String {
        if account != nil { return "person.crop.circle" }
        if meter != nil { return "gauge.with.dots.needle.33percent" }
        if reset != nil { return "arrow.clockwise" }
        if let s = schedule { return s.dates != nil ? "calendar.badge.clock" : s.hours != nil ? "clock" : "calendar" }
        return "hourglass"
    }
}

/// Where one condition stands: the row, the rule in it, and the place in that rule.
struct WhenPlace: Equatable { var row, rule: String; var at: Int }

/// Every condition the owner already uses, anywhere, so one can be put in another rule or changed in all of them at once.
/// Nothing has to be saved first: using a condition is what puts it here.
enum WhenShelf {
    static var rows: [(id: String, row: WhenRow)] {
        let drafts = Drafts.shared, settings = SettingRules.shared.settings
        return (drafts.leans ?? LeansStore.shared.leans).map { ("lean " + $0.id, $0.plan) }
            + settings.keys.sorted().compactMap { key in (drafts.rules(key) ?? settings[key]?.row).map { (key, $0) } }
    }
    /// How many rules use each condition, in the order they are met.
    struct Tally {
        private(set) var order: [WhenTerm] = []
        private(set) var count: [WhenTerm: Int] = [:]
        init(_ rows: [WhenRow]) {
            for rule in rows.flatMap(\.rules) {
                var seen = Set<WhenTerm>()
                for term in WhenChain(rule.when).all where seen.insert(term).inserted {
                    if count[term] == nil { order.append(term) }
                    count[term, default: 0] += 1
                }
            }
        }
        /// The most used first. An end is left out: a moment that passes is not worth keeping.
        func used(besides: [WhenTerm]) -> [(term: WhenTerm, count: Int)] {
            let skip = Set(besides)
            return order.filter { $0.end == nil && !skip.contains($0) }.map { ($0, count[$0] ?? 0) }.enumerated()
                .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.map { (term: $0.element.0, count: $0.element.1) }
        }
    }
    static func places(of term: WhenTerm, in rows: [(id: String, row: WhenRow)]) -> [WhenPlace] {
        rows.flatMap { r in r.row.rules.flatMap { rule in
            WhenChain(rule.when).all.enumerated().filter { $0.element == term }.map { WhenPlace(row: r.id, rule: rule.id, at: $0.offset) }
        } }
    }
    /// Whether a linked change would give one of its rules a second end, which that rule has no room for.
    static func full(_ places: [WhenPlace], for new: WhenTerm, was old: WhenTerm, in rows: [(id: String, row: WhenRow)]) -> Bool {
        guard new.end != nil, old.end == nil else { return false }
        return places.contains { p in
            rows.first { $0.id == p.row }?.row.rules.first { $0.id == p.rule }.map { !WhenChain($0.when).ends.isEmpty } ?? false
        }
    }
    static func put(_ new: WhenTerm, for old: WhenTerm, at places: [WhenPlace], in row: WhenRow, now: Date) -> WhenRow {
        var next = row
        for p in places {
            guard let i = next.rules.firstIndex(where: { $0.id == p.rule }) else { continue }
            let all = WhenChain(next.rules[i].when).all
            // a place whose rule was changed since is no longer the same condition
            if all.indices.contains(p.at), all[p.at] == old { next.rules[i].edit(at: now) { $0[p.at] = new } }
        }
        return next
    }
    /// Changes a condition in the places given and no others, as drafts that wait for Apply like any other.
    static func replace(_ old: WhenTerm, with new: WhenTerm, at places: [WhenPlace], now: Date) {
        let drafts = Drafts.shared, store = LeansStore.shared, leans = drafts.leans ?? store.leans
        let byRow = Dictionary(grouping: places, by: \.row)
        let next = leans.map { lean -> Lean in
            guard let here = byRow["lean " + lean.id] else { return lean }
            let row = put(new, for: old, at: here, in: lean.plan, now: now)
            guard row != lean.plan else { return lean }
            var l = lean
            l.replace(row)
            return l
        }
        if next != leans { drafts.leans = next == store.leans ? nil : next }
        for (key, saved) in SettingRules.shared.settings {
            guard let here = byRow[key] else { continue }
            let row = drafts.rules(key) ?? saved.row, changed = put(new, for: old, at: here, in: row, now: now)
            if changed != row { drafts.setRules(key, changed, stored: saved.row) }
        }
    }
    /// Reads the rules of the other tabs, so a condition is known everywhere it stands before it is counted or changed.
    static func load(_ then: @escaping () -> Void) {
        if !LeansStore.shared.known { LeansStore.shared.reload(then) }
        if !SettingRules.shared.known { SettingRules.shared.reload(then) }
    }
}

// ── One condition ────────────────────────────────────────────────────────────

/// A condition drawn on its own scale: where it holds is filled, a line marks now, and the edge is dragged.
/// The drag is drawn here at once; the rest of the page hears about it a few times a second and when it ends.
struct WhenTrack: View {
    struct Scale {
        /// Filled from the first to the second; a first past the second wraps round the end.
        var zone: (Double, Double)
        var now: Double?
        var nowText: String?
        var edges: [Double]
        var ticks: [(Double, String)] = []
        var parts = 24
    }
    let scale: Scale
    let holds: Bool
    /// A drag from the first place to the second, and whether it is over.
    var drag: ((Double, Double, Bool) -> Void)?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space
    @State private var over = false

    var body: some View {
        let ink = look.line(space).color
        GeometryReader { g in
            Canvas { c, s in
                let head = sc(9), bar = CGRect(x: 0, y: head, width: s.width, height: s.height - head)
                func x(_ f: Double) -> CGFloat { min(s.width, max(0, s.width * f)) }
                func fill(_ a: Double, _ b: Double) {
                    c.fill(Path(CGRect(x: x(a), y: bar.minY, width: max(0, x(b) - x(a)), height: bar.height)), with: .color(ink.opacity(holds ? 0.5 : 0.24)))
                }
                c.clip(to: Path(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: 0))
                c.fill(Path(roundedRect: bar, cornerRadius: 3), with: .color(.primary.opacity(0.07)))
                if scale.zone.1 < scale.zone.0 { fill(0, scale.zone.1); fill(scale.zone.0, 1) } else { fill(scale.zone.0, scale.zone.1) }
                for i in 1..<max(2, scale.parts) {
                    c.fill(Path(CGRect(x: x(Double(i) / Double(scale.parts)), y: bar.minY + bar.height * 0.72, width: 1, height: bar.height * 0.28)), with: .color(.secondary.opacity(0.4)))
                }
                let nowX = scale.now.flatMap { (0...1).contains($0) ? x($0) : nil }
                for (f, word) in scale.ticks {
                    let text = c.resolve(Text(word).font(.sb(8.5)).foregroundColor(.secondary)), w = text.measure(in: s).width
                    let at = min(s.width - w / 2, max(w / 2, x(f)))
                    // the reading has the line to itself where the two would meet
                    if let nowX, scale.nowText != nil, abs(nowX - at) < w / 2 + sc(14) { continue }
                    c.draw(text, at: CGPoint(x: at, y: head / 2 - 0.5))
                }
                for e in scale.edges {
                    let grip = CGRect(x: min(s.width - 4, max(0, x(e) - 2)), y: bar.minY - 1, width: 4, height: bar.height + 1)
                    c.fill(Path(roundedRect: grip, cornerRadius: 2), with: .color(ink))
                }
                if let nowX {
                    let line = min(s.width - 1, max(0.5, nowX))
                    c.fill(Path(CGRect(x: line - 0.5, y: bar.minY - 1, width: 1, height: bar.height + 1)), with: .color(.primary))
                    if let word = scale.nowText {
                        let text = c.resolve(Text(word).font(.sb(8.5, weight: .semibold)).foregroundColor(.primary)), w = text.measure(in: s).width
                        c.draw(text, at: CGPoint(x: min(s.width - w / 2, max(w / 2, line)), y: head / 2 - 0.5))
                    }
                }
            }
            .background(alignment: .bottom) { RoundedRectangle(cornerRadius: 3).fill(look.cardHover.color).frame(height: g.size.height - sc(9)).opacity(over && drag != nil ? 1 : 0) }
            .contentShape(Rectangle())
            .onHover { over = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag?($0.startLocation.x / g.size.width, min(1, max(0, $0.location.x / g.size.width)), false) }
                .onEnded { drag?($0.startLocation.x / g.size.width, min(1, max(0, $0.location.x / g.size.width)), true) })
            .allowsHitTesting(drag != nil)
        }
        .frame(height: sc(23))
    }
}

/// One condition as one line: what it reads, which way round, how much, and a track to drag.
struct WhenTermRow: View {
    let term: WhenTerm
    let key: String
    let readings: [String: WhenReading]
    let accounts: [WhenSignedIn]
    let now: Date
    let holds: Bool
    /// How many other rules use this same condition.
    let shared: Int
    let linked: Bool
    let open: Bool
    /// Changes the condition as it is by then, which may have moved on since this line was drawn.
    let edit: (@escaping (WhenTerm) -> WhenTerm) -> Void
    let link: () -> Void
    let detail: () -> Void
    let remove: (() -> Void)?
    /// A pause of the rule, drawn as the time it lasts until.
    var asleep = false
    /// Moves the condition up or down by one, for the keyboard and VoiceOver.
    var shift: ((Int) -> Void)?
    /// The grip's drag, in the editor's own space.
    let carry: (DragGesture.Value, Bool) -> Void
    let space: String
    @State private var live: WhenTerm?
    @State private var sent = Date.distantPast
    @State private var handle: Int?
    @State private var lastDay: Int?
    @State private var over = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line

    private var shown: WhenTerm { live ?? term }
    private func put(_ next: WhenTerm) { edit { _ in next } }

    /// Drawn now, passed on at most ten times a second, and always at the end.
    private func move(_ next: WhenTerm, done: Bool) {
        if next != shown { live = next }
        if done { live = nil; handle = nil; put(next); return }
        guard Date().timeIntervalSince(sent) > 0.1, next != term else { return }
        sent = Date()
        put(next)
    }

    var body: some View {
        let t = shown, ink = look.line(line).color
        HStack(spacing: sc(4)) {
            HStack(spacing: sc(3)) {
                Image(systemName: "line.3.horizontal").font(.sbIcon(8.5)).foregroundStyle(.secondary).opacity(over ? 1 : 0.55)
                Image(systemName: asleep ? "moon.zzz.fill" : t.icon).font(.sbIcon(11)).foregroundStyle(asleep ? Color.secondary : ink).frame(width: sc(15))
            }
                .frame(height: PT.hit).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(space)).onChanged { carry($0, false) }.onEnded { carry($0, true) })
                .footerTip("Drag to move")
            name(t).frame(width: sw(72), alignment: .leading)
            way(t).frame(width: sc(18))
            amount(t).frame(width: sw(48), alignment: .leading)
            Group {
                if let scale = scale(t) {
                    WhenTrack(scale: scale, holds: holds, drag: { a, b, done in move(dragged(t, from: a, to: b), done: done) })
                        .scrollSteps(key + "track", inContent: true, stepper: .slider()) { by in edit { stepped($0, -by) } }
                } else if t.schedule?.dates == nil, let s = t.schedule { days(s) } else { Spacer(minLength: 0) }
            }.frame(maxWidth: .infinity)
            ZStack { if shared > 0 {
                Button(action: link) {
                    HStack(spacing: 1) { Image(systemName: "link").font(.sbIcon(9)); Text("\(shared + 1)").font(.sb(9.5, weight: .semibold)) }
                        .foregroundStyle(linked ? ink : Color.secondary).padding(.horizontal, sc(3)).frame(height: sc(16))
                        .background(ink.opacity(linked ? 0.2 : 0), in: Capsule()).contentShape(Rectangle())
                }.buttonStyle(KitPressStyle()).footerTip(linked ? "Changes every rule using it" : "Changes only this rule")
            } }.frame(width: sc(26))
            if !asleep || remove != nil { ZStack {
                Circle().fill(holds ? look.tone(.clear).color : .clear).overlay(Circle().strokeBorder(holds ? .clear : Color.secondary.opacity(0.5), lineWidth: 1))
                    .frame(width: sc(7), height: sc(7)).opacity(asleep || (over || open) && remove != nil ? 0 : 1).footerTip(holds ? "True now" : "Not true now")
                if over || open, let remove {
                    Button(action: remove) { Image(systemName: "xmark").font(.sbIcon(9, weight: .semibold)).foregroundStyle(.secondary).frame(width: sc(16), height: PT.hit).contentShape(Rectangle()) }
                        .buttonStyle(KitPressStyle()).footerTip(asleep ? "Wake" : "Remove")
                }
            }.frame(width: sc(16)) }
        }
        .frame(minHeight: sc(28)).contentShape(Rectangle()).onHover { over = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel(t.label).accessibilityValue(holds ? "True now" : "Not true now")
        .accessibilityActions {
            if let shift { Button("Move up") { shift(-1) }; Button("Move down") { shift(1) } }
            if let remove { Button("Remove", action: remove) }
        }
    }

    // ── The columns ──

    @ViewBuilder private func name(_ t: WhenTerm) -> some View {
        if let id = t.meter?.id ?? t.reset?.id {
            Menu {
                ForEach(WhenReading.meters, id: \.0) { m, title in
                    Button { var next = term; next.meter?.id = m; next.reset = next.reset?.on(m, readings); put(next) } label: { Label(title, systemImage: m == id ? "checkmark" : "gauge.with.dots.needle.33percent") }
                        .disabled(t.reset?.bound != nil && readings[m]?.reset == nil)
                }
            } label: { Text(WhenReading.title(id)) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        } else {
            let s = t.schedule
            word(asleep ? "Asleep until" : t.account != nil ? "Signed in" : t.until != nil ? "Until" : s?.hours.map { $0.joined(separator: "–") } ?? (s?.dates != nil ? "Dates" : "Days"))
        }
    }
    private func word(_ text: String) -> some View {
        Button(action: detail) { Text(text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(open ? look.line(line).color : Color.primary).contentShape(Rectangle()) }
            .buttonStyle(KitPressStyle()).footerTip("Exact values")
    }
    /// The turn: below or at least, before or after, in or out. The one control for "not".
    @ViewBuilder private func way(_ t: WhenTerm) -> some View {
        if let turned = t.opposite {
            let icon: String = {
                if let r = t.reset { return r.test == "before" ? "arrow.left.to.line" : "arrow.right.to.line" }
                if let a = t.account { return a.except == nil ? "equal" : "notequal" }
                return "arrow.left.arrow.right"
            }()
            Button { withAnimation(Motion.fast) { put(turned) } } label: {
                Group { if let m = t.meter { Text(m.sign).font(.sb(13, weight: .semibold)) } else { Image(systemName: icon).font(.sbIcon(10, weight: .semibold)) } }.frame(width: sc(18), height: sc(18))
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle())
            }.buttonStyle(KitPressStyle()).footerTip("Not: " + turned.label).accessibilityLabel("Turn round")
        }
    }
    @ViewBuilder private func amount(_ t: WhenTerm) -> some View {
        if let m = t.meter { word("\(m.number)%").fontWeight(.semibold) }
        else if let r = t.reset { word(r.offset_s == 0 ? "Reset" : FormDial.length(r.offset_s / 60) + (r.offset_s > 0 ? " in" : "")).fontWeight(.semibold) }
        else if let a = t.account {
            Menu {
                ForEach(accounts, id: \.id) { one in
                    Button(WhenAccount.short[one.id] ?? one.name) { var next = term; next.account = WhenAccount(match: a.match == nil ? nil : one.id, except: a.match == nil ? one.id : nil, name: one.name); put(next) }
                }
            } label: { Text(WhenAccount.short[a.id] ?? a.name ?? "Account").lineLimit(1) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        else if let end = t.until { word(whenTime(end)).fontWeight(.semibold) }
        else if let s = t.schedule, s.dates == nil, s.hours != nil {
            let work = Array(PaceWhen.days.prefix(5)), rest = Array(PaceWhen.days.suffix(2))
            Button {
                var next = term
                next.schedule?.weekdays = s.weekdays == nil ? work : s.weekdays == work ? rest : nil
                put(next)
            } label: {
                Text(s.weekdays == nil ? "Daily" : s.weekdays == work ? "Mon–Fri" : s.weekdays == rest ? "Sat Sun" : "\(s.weekdays?.count ?? 7) days")
                    .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8).contentShape(Rectangle())
            }.buttonStyle(KitPressStyle()).footerTip("Daily + Mon–Fri + weekend")
        } else if let dates = t.schedule?.dates { word(dates[0] == dates[1] ? String(dates[0].suffix(5)) : dates.map { String($0.suffix(5)) }.joined(separator: "–")) }
    }
    /// Seven cells, clicked or painted across.
    private func days(_ s: WhenSchedule) -> some View {
        let on = s.weekdays ?? PaceWhen.days, ink = look.line(line).color, today = FormDays.resetIndex(now, TimeZone(identifier: s.zone) ?? .current)
        return GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { i in
                    let lit = on.contains(PaceWhen.days[i])
                    Text(String(FormDays.names[i].prefix(1))).font(.sb(10, weight: .semibold)).foregroundStyle(lit ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(lit ? ink.opacity(holds ? 0.5 : 0.24) : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 3))
                        .overlay(alignment: .bottom) { if i == today { Circle().fill(Color.primary).frame(width: sc(3), height: sc(3)).padding(.bottom, 1) } }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                let i = min(6, max(0, Int(e.location.x / g.size.width * 7))), day = PaceWhen.days[i]
                // the first cell decides whether the stroke lights or clears
                let lights = handle ?? (on.contains(day) ? 0 : 1), from = lastDay ?? i
                handle = lights
                guard lastDay != i else { return }
                lastDay = i
                // a quick stroke skips cells, so everything since the last one is painted
                let stroke = Set((min(from, i)...max(from, i)).map { PaceWhen.days[$0] })
                edit { t in
                    var t = t
                    let was = t.schedule?.weekdays ?? PaceWhen.days
                    let next = PaceWhen.days.filter { stroke.contains($0) ? lights == 1 : was.contains($0) }
                    if !next.isEmpty { t.schedule?.weekdays = next }
                    return t
                }
            }.onEnded { _ in handle = nil; lastDay = nil })
        }.frame(height: sc(18))
    }

    // ── The track ──

    private static func cycle(_ id: String) -> Double { id.contains("five_hour") ? 300 : 10080 }

    private func scale(_ t: WhenTerm) -> WhenTrack.Scale? {
        if let m = t.meter {
            let f = Double(m.number) / 100, p = readings[m.id]?.percent
            return .init(zone: m.below ? (0, f) : (f, 1), now: p.map { $0 / 100 }, nowText: p.map { "\(Int($0.rounded()))" }, edges: [f], ticks: [(0, "0"), (0.5, "50"), (1, "100")], parts: 10)
        }
        if let r = t.reset {
            let cycle = Self.cycle(r.id), minutes = Double(r.offset_s) / 60
            let f = min(1, max(0, (r.fromStart ? 0 : 1) + minutes / cycle))
            let edge = r.bound ?? readings[r.id]?.reset
            return .init(zone: r.test == "before" ? (0, f) : (f, 1), now: edge.map { 1 - $0.timeIntervalSince(now) / (cycle * 60) }, nowText: edge.map { _ in "now" },
                         edges: [f], ticks: [(0, cycle > 300 ? "7d" : "5h"), (0.5, cycle > 300 ? "3d 12h" : "2h 30m"), (1, "reset")], parts: cycle > 300 ? 7 : 5)
        }
        if let s = t.schedule, s.dates == nil, let a = s.minute(0), let b = s.minute(1) {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: s.zone) ?? .current
            let at = cal.dateComponents([.hour, .minute], from: now)
            return .init(zone: (Double(a) / 1440, Double(b) / 1440), now: Double((at.hour ?? 0) * 60 + (at.minute ?? 0)) / 1440, nowText: nil,
                         edges: [Double(a) / 1440, Double(b) / 1440], ticks: [(0, "0"), (0.25, "6"), (0.5, "12"), (0.75, "18"), (1, "24")], parts: 24)
        }
        if let end = t.until {
            let f = min(1, max(0, end.timeIntervalSince(now) / 604800))
            return .init(zone: (0, f), now: nil, nowText: nil, edges: [f], ticks: [(0, "now"), (0.5, "3d 12h"), (1, "7d")], parts: 7)
        }
        return nil
    }
    private func dragged(_ t: WhenTerm, from: Double, to f: Double) -> WhenTerm {
        var next = t
        if t.meter != nil { next.meter?.number = Int((f * 20).rounded()) * 5 }
        else if let r = t.reset {
            let cycle = Self.cycle(r.id), step = cycle > 300 ? 180.0 : 15.0
            let far = min(cycle - 15, ((r.fromStart ? f : 1 - f) * cycle / step).rounded() * step)
            next.reset?.offset_s = (r.fromStart ? Int(max(step, far)) : -Int(far)) * 60
        } else if t.until != nil { next.until = now.addingTimeInterval(max(1, (f * 168).rounded()) * 3600) }
        else if let a = t.schedule?.minute(0), let b = t.schedule?.minute(1) {
            let i = handle ?? (abs(from - Double(a) / 1440) <= abs(from - Double(b) / 1440) ? 0 : 1)
            if handle != i { handle = i }
            let time = (Int((f * 48).rounded()) % 48) * 30
            if time != (i == 0 ? b : a) { next.schedule?.hours?[i] = FormDial.time(time) }
        }
        return next
    }
    private func stepped(_ t: WhenTerm, _ by: Int) -> WhenTerm {
        var next = t
        if let m = t.meter { next.meter?.number = min(100, max(0, m.number + by)) }
        else if let r = t.reset { let c = Self.cycle(r.id), to = Double(r.offset_s) / 60 + Double(by) * (c > 300 ? 60 : 15); next.reset?.offset_s = Int(r.fromStart ? min(c - 15, max(15, to)) : min(0, max(15 - c, to))) * 60 }
        else if let end = t.until { next.until = max(now.addingTimeInterval(3600), end.addingTimeInterval(Double(by) * 3600)) }
        return next
    }
}

private struct WhenBarsKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// Whether an exact-values form draws its own bars. Under a condition's line the track is already there.
    var whenBars: Bool {
        get { self[WhenBarsKey.self] }
        set { self[WhenBarsKey.self] = newValue }
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

/// The editor without the panel: how words group conditions, what turning one round means, and what real drags do.
func probeWhenChain(picture: String? = nil) -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") { lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")") }
    let a = WhenTerm(meter: WhenMeter(id: "claude.week.fable", lt: 70)), b = WhenTerm(schedule: WhenSchedule(hours: ["22:00", "08:00"]))
    let c = WhenTerm(schedule: WhenSchedule(all_day: true, weekdays: ["sat", "sun"]))
    for root in [WhenTerm(all: [a]), WhenTerm(all: [a, b, c]), WhenTerm(any: [a, b]), WhenTerm(any: [WhenTerm(all: [a, b]), c]), WhenTerm(all: [a, WhenTerm(any: [b, c])])] {
        check("a saved rule comes back as it was: " + root.label, WhenChain(root).root == root, WhenChain(root).root.label)
    }
    var chain = WhenChain(WhenTerm(all: [a, b, c]))
    chain.ors[1] = true
    check("turning one word groups the rest", chain.root == WhenTerm(any: [WhenTerm(all: [a, b]), c]), chain.root.label)
    chain.move(2, to: 0)
    check("a moved condition leaves the words where they are", chain.terms == [c, a, b] && chain.ors == [false, true])
    chain.remove(at: 0)
    check("a removed one takes the word before it, or after it when first", chain.terms == [a, b] && chain.ors == [true])
    chain.insert(c, at: 2)
    check("a rule that is all or goes on that way", chain.root == WhenTerm(any: [a, b, c]))
    check("turned round twice is where it began", [a, b, c, WhenTerm(account: WhenAccount(match: "x"))].allSatisfy { $0.opposite?.opposite == $0 && $0.opposite != $0 })
    check("a rule with no condition says so, and takes its first", WhenChain(WhenTerm(all: [])).brief == "Always" && { var c = WhenChain(WhenTerm(all: [])); c.insert(a, at: 0); return c.root == WhenTerm(all: [a]) }())
    check("what the engine has no word for is not offered", WhenTerm(until: Date()).opposite == nil
          && WhenTerm(schedule: WhenSchedule(hours: ["22:00", "08:00"], weekdays: ["mon"])).opposite == nil)
    let over = WhenTerm(meter: WhenMeter(id: "claude.week", gt: 80)), end = WhenTerm(until: Date(timeIntervalSinceNow: 7200))
    check("turning above 80 round leaves no reading in neither", [79.0, 80, 80.5, 81].allSatisfy { over.meter!.holds($0) != over.opposite!.meter!.holds($0) } && over.opposite?.opposite == over)
    check("a reading cut to whole numbers is judged that way", !WhenMeter(gt: 80, truncate: true).holds(80.5) && WhenMeter(gt: 80, truncate: true).holds(81.2))
    var timed = WhenChain(WhenTerm(any: [a, c]))
    timed.insert(end, at: 1)
    check("an end stops the whole rule and joins no group", timed.root == WhenTerm(all: [WhenTerm(any: [a, c]), end]) && WhenChain(timed.root) == timed)
    let deep = WhenTerm(all: [WhenTerm(any: [WhenTerm(all: [a, b]), c]), end])
    check("a timed rule with groups comes back as it was", WhenChain(deep).root == deep && WhenChain(deep).terms == [a, b, c])
    var brackets = WhenChain(WhenTerm(any: [WhenTerm(all: [a, b]), c]))
    let loose = brackets.brief
    brackets.tightOr.toggle()
    check("the brackets can stand round the or", brackets.root == WhenTerm(all: [a, WhenTerm(any: [b, c])]) && brackets.brief != loose && brackets.brief.contains("("), brackets.brief)
    let short = WhenReset(id: "claude.week", offset_s: -86400).on("claude.five_hour", [:])
    check("a reset moved to a shorter limit fits in it", short.offset_s == -285 * 60)
    let once = WhenReset(id: "claude.week", bound: Date(timeIntervalSinceNow: 9000))
    check("a single reset is not turned into every reset by a limit with no reading", once.on("codex.five_hour", [:]) == once
          && once.on("codex.five_hour", ["codex.five_hour": WhenReading(reset: end.until)]).bound == end.until)
    let two = WhenRow(base: "usual", rules: [WhenRule(id: "1", value: "less", when: WhenTerm(all: [a])), WhenRule(id: "2", value: "more", when: WhenTerm(any: [WhenTerm(all: [a, b]), c]))])
    let raised = WhenTerm(meter: WhenMeter(id: "claude.week.fable", lt: 80)), now = Date()
    let places = WhenShelf.places(of: a, in: [("two", two)]), swapped = WhenShelf.put(raised, for: a, at: places, in: two, now: now), tally = WhenShelf.Tally([swapped])
    check("one condition changes in every rule that uses it, and nothing else does",
          tally.count[raised] == 2 && tally.count[b] == 1 && swapped.rules[1].when == WhenTerm(any: [WhenTerm(all: [raised, b]), c]))
    check("the most used condition is offered first, once", WhenShelf.Tally([two, WhenRow(base: "", rules: [WhenRule(value: "x", when: WhenTerm(all: []))])]).used(besides: [c]).map(\.count) == [2, 1])
    var third = swapped
    third.rules.append(WhenRule(id: "3", value: "more", when: WhenTerm(all: [raised])))
    let on = WhenTerm(meter: WhenMeter(id: "claude.week.fable", lt: 90)), dragged = WhenShelf.put(on, for: raised, at: places, in: third, now: now)
    check("a linked drag that passes another rule's number leaves that rule alone", dragged.rules[2].when == WhenTerm(all: [raised]) && WhenShelf.Tally([dragged]).count[on] == 2)
    let every = WhenTerm(reset: WhenReset(id: "claude.week", offset_s: -3600)), full = WhenRow(base: "usual", rules: [WhenRule(id: "f", value: "less", when: WhenTerm(all: [every, end]))])
    check("a linked change never gives a rule a second end", WhenShelf.put(WhenTerm(reset: once), for: every, at: WhenShelf.places(of: every, in: [("f", full)]), in: full, now: now) == full)
    check("and says so before any rule it reaches has changed", WhenShelf.full(WhenShelf.places(of: every, in: [("f", full)]), for: WhenTerm(reset: once), was: every, in: [("f", full)]))
    let home = WhenTerm(account: WhenAccount(match: "home", name: "Home")), opened = WhenTerm(reset: WhenReset(id: "codex.five_hour", edge: "start", offset_s: 3600, test: "from"))
    let unread = WhenRow(base: "block", rules: [WhenRule(id: "u", enabled: true, value: "allow", when: WhenTerm(any: [home, opened]))])
    check("a condition the app cannot judge never names another as the reason",
          unread.holding(WhenAnswer(value: "allow", winner: "u", reason: ""), WhenPreview(readings: ["codex.five_hour": WhenReading(percent: 5, reset: now + 9000)], account: WhenSignedIn(id: "work", name: "Work")), at: now).isEmpty)
    let either = WhenRow(base: "usual", rules: [WhenRule(id: "o", value: "less", when: WhenTerm(any: [a, every]))])
    check("a condition made the end leaves its or", WhenShelf.put(WhenTerm(reset: once), for: every, at: WhenShelf.places(of: every, in: [("o", either)]), in: either, now: now).rules[0].when == WhenTerm(all: [a, WhenTerm(reset: once)]))
    let past = WhenTerm(until: now - 60), ended = WhenRow(base: "usual", rules: [WhenRule(id: "e", enabled: true, value: "less", when: WhenTerm(all: [a, past]))])
    let later = WhenShelf.put(end, for: past, at: WhenShelf.places(of: past, in: [("e", ended)]), in: ended, now: now)
    check("moving a past end does not switch the rule on", later.rules[0].when.leaves.last == end && !later.rules[0].enabled)

    final class Held: ObservableObject { @Published var row: WhenRow; init(_ r: WhenRow) { row = r } }
    struct Page: View {
        @ObservedObject var held: Held
        var body: some View {
            WhenControl(row: $held.row, key: "probe", choices: WhenChoice.appetite, engine: WhenPreview(readings: ["claude.week.fable": WhenReading(percent: 8, reset: Date() + 200000)]), now: Date(), editing: "2-none")
                .frame(width: 400).fixedSize(horizontal: false, vertical: true).background(Color(nsColor: .windowBackgroundColor)).environment(\.lineSpace, "usage")
        }
    }
    let held = Held(two)
    final class Host: NSHostingView<Page> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
    let host = Host(rootView: Page(held: held)), size = NSSize(width: 400, height: 460)
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    window.setContentSize(size)
    Front.show(window)
    defer { window.orderOut(nil) }
    func pump(_ s: TimeInterval = 0.05) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
    host.layoutSubtreeIfNeeded(); pump(0.4)
    func send(_ type: NSEvent.EventType, _ p: CGPoint) {
        if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: host.bounds.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
        pump()
    }
    /// The page is centred in the window when it is shorter, so every place is found from where the rules say they are.
    func drag(_ from: CGPoint, _ to: CGPoint, midway: (() -> Void)? = nil) {
        send(.leftMouseDown, from)
        for i in 1...6 { send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * Double(i) / 6, y: from.y + (to.y - from.y) * Double(i) / 6)) }
        midway?()
        send(.leftMouseUp, to)
        pump(0.4)
    }
    guard let carry = WhenCarry.last else { check("the editor is on screen", false); return lines }
    let top = (host.bounds.height - host.fittingSize.height) / 2
    func at(_ r: CGRect?, _ x: CGFloat) -> CGPoint { CGPoint(x: x, y: (r?.midY ?? 0) + top) }
    // the first condition's track runs from here to here in its line
    let line = carry.terms["2-0"], right = (line?.maxX ?? 0) - 66
    func grip(_ id: String) -> CGPoint { at(carry.terms[id], (carry.terms[id]?.minX ?? 0) + 10) }
    let before = held.row.rules[1].when.leaves[0].meter?.number
    drag(at(line, right), at(line, right - 40))
    let after = held.row.rules[1].when.leaves[0].meter?.number ?? -1
    check("dragging a track changes its number", before == 70 && after != 70 && after >= 0 && after <= 100, "\(after)")
    check("and leaves the same condition elsewhere alone", held.row.rules[0].when.leaves[0].meter?.number == 70)
    if picture != nil {
        // how long one step of a drag takes from the event to the finished drawing
        let y = host.bounds.height - at(line, 0).y
        var took: [Double] = [], seen = Set<Int>()
        send(.leftMouseDown, at(line, right))
        for i in 0..<90 {
            let start = CACurrentMediaTime()
            if let e = NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: right - Double(i % 60), y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
            RunLoop.current.run(mode: .default, before: Date())
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); CATransaction.flush()
            took.append((CACurrentMediaTime() - start) * 1000)
            seen.insert(held.row.rules[1].when.leaves[0].meter?.number ?? -1)
            pump(0.008)
        }
        send(.leftMouseUp, at(line, right - 40))
        took.sort()
        check("the timed drag really moved the number", seen.count > 2, "\(seen.sorted())")
        lines.append(String(format: "     a drag step: median %.1f ms, worst tenth %.1f ms, worst %.1f ms", took[45], took[81], took[89]))
        pump(0.4)
    }
    drag(grip("2-0"), CGPoint(x: 60, y: (carry.terms["2-2"]?.maxY ?? 0) + top + 2)) {
        if let picture, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: picture))
        }
    }
    check("a condition dragged by its icon lands where the line showed", held.row.rules[1].when.leaves.last?.meter != nil, held.row.rules[1].when.label)
    let first = held.row.rules[0].id, whole = held.row
    drag(grip("2-0"), CGPoint(x: 60, y: carry.fresh.maxY + top + 24))
    check("a condition let go under New rule changes nothing", held.row == whole, held.row.rules.map { $0.when.label }.joined(separator: " | "))
    drag(at(carry.rules["1"], 23), CGPoint(x: 23, y: (carry.rules["2"]?.maxY ?? 0) + top + 4))
    check("a rule dragged by its number changes the order", held.row.rules.last?.id == first, held.row.rules.map(\.id).joined(separator: ","))
    let count = held.row.rules.count
    drag(grip("2-0"), CGPoint(x: 60, y: carry.fresh.midY + top))
    check("a condition dropped on New rule starts one and leaves its own", held.row.rules.count == count + 1 && held.row.rules.first { $0.id == "2" }?.when.leaves.count == 2,
          held.row.rules.map { $0.when.label }.joined(separator: " | "))
    return lines
}

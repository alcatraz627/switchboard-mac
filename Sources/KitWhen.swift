import SwiftUI

struct WhenChoice: Equatable {
    var id: String
    var name: String
    var help: String
    var icon = "equal"
    static let appetite = [
        WhenChoice(id:"less",name:"Less",help:"Use sparingly. Still available when needed.",icon:"minus"),
        WhenChoice(id:"usual",name:"Usual",help:"Leave the choice to the agent."),
        WhenChoice(id:"more",name:"More",help:"Prefer this when it fits the job.",icon:"plus")
    ]
}

/// The numbers a rule may answer with, where the setting is a number and not one of a few words.
struct WhenNumber: Equatable {
    var range: ClosedRange<Double>
    var step: Double
    var unit: String
}

/// What is being dragged in the editor and where it would land. Only the two small views that draw it watch it, so a
/// drag never redraws the rules under it.
final class WhenCarry: ObservableObject {
    /// A sleep is lifted from a rule, from the whole setting (an empty name) or from the shelf (none).
    enum Load: Equatable { case rule(String), term(String, Int, WhenTerm), fresh(WhenTerm), sleep(String?, WhenPause) }
    enum Drop: Equatable { case rule(Int), term(String, Int), newRule }
    @Published var load: Load?
    @Published var at = CGPoint.zero
    @Published var drop: Drop?
    @Published var mark = CGRect.zero
    /// Where each rule and each condition stands, kept by the views themselves and read only while dragging.
    var rules = [String: CGRect]()
    var terms = [String: CGRect]()
    var fresh = CGRect.zero
    /// The editor last put on screen, for a check that drags in it.
    static weak var last: WhenCarry?
}

/// The rules of one setting. A rule is one quiet line until it is picked; the picked one opens into a line for each
/// condition, each with its own track. Under the rules, a menu adds a condition of any kind; one already in use elsewhere can be clicked or dragged in.
struct WhenControl: View {
    @Binding var row: WhenRow
    let key: String
    let choices: [WhenChoice]
    var number: WhenNumber?
    let engine: any WhenEngine
    let now: Date
    /// The condition whose exact values are open, as "rule-place".
    @State var editing: String?
    /// Opens on the ready-made rules, for a picture.
    static var startInLibrary = false
    /// Draws a drag in progress, for a picture.
    static var startCarry = false
    /// Opens the rule at this place, for a picture.
    static var startPicked: Int?
    @State var libraryOpen: Bool
    @State private var warning: String?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line

    @State var hoverRule: String?
    /// The rule whose band in the week the pointer is on.
    @State private var weekRule: String?
    /// The rule that is open. Nil puts the shelf's conditions in a new one.
    @State private var picked: String?
    /// Conditions whose edits reach other rules, and the places each reaches, fixed when its link was switched on.
    @State private var linked = [String: [WhenPlace]]()
    /// Counts the reads of the other tabs' rules, so the shelf is drawn again when they arrive.
    @State private var reads = 0
    @State private var carry = WhenCarry()
    @Environment(\.panelSpace) var panel
    var readings: [String: WhenReading] { engine.readings }

    init(row: Binding<WhenRow>, key: String, choices: [WhenChoice], number: WhenNumber? = nil, engine: any WhenEngine, now: Date,
         editing: String? = nil, libraryOpen: Bool = WhenControl.startInLibrary, hoverRule: String? = nil) {
        _row = row; self.key = key; self.choices = choices; self.number = number; self.engine = engine; self.now = now
        _editing = State(initialValue: editing); _libraryOpen = State(initialValue: libraryOpen); _hoverRule = State(initialValue: hoverRule)
        let rules = row.wrappedValue.rules
        // a lone rule is open from the start, which saves the click that would always follow
        _picked = State(initialValue: rules.first { editing?.hasPrefix($0.id + "-") == true }?.id ?? Self.startPicked.flatMap { rules.indices.contains($0) ? rules[$0].id : nil } ?? (rules.count == 1 ? rules[0].id : nil))
    }

    private var space: String { "rules-" + key }
    var body: some View {
        let projection = engine.preview(row, at: now), tally = { _ in WhenShelf.Tally(WhenShelf.rows.map(\.row)) }(reads)
        VStack(alignment: .leading, spacing: sc(6)) {
            if libraryOpen {
                WhenLibrary(row: $row, now: now, readings: readings, back: { libraryOpen = false }, edit: { id in
                    libraryOpen = false
                    editing = id
                    picked = row.rules.first { id.hasPrefix($0.id + "-") }?.id
                })
            } else {
                let winner = row.rules.firstIndex { $0.id == projection.first?.answer.winner }
                asleep("", $row.snooze)
                VStack(alignment: .leading, spacing: sc(2)) {
                    ForEach(Array(row.rules.enumerated()), id: \.element.id) { i, rule in card(i, rule, winner, tally) }
                    newRule
                }
                if let warning { Text(warning).foregroundStyle(look.word(.caution).color) }
                shelf(tally)
                if !row.rules.isEmpty {
                    KitRule()
                    WhenWeek(slices: projection, ids: row.rules.map(\.id), base: row.base, choices: choices, reset: readings["claude.week"]?.reset,
                             rule: hoverRule ?? picked, rules: row.rules, why: { row.why($0, at: now) }, terms: { row.holding($0.answer, engine, at: $0.start) }, over: { weekRule = $0 }).equatable()
                }
            }
        }
        .font(PT.caption).sbControlSize(.small).padding(.horizontal, sc(10)).padding(.vertical, sc(8))
        .coordinateSpace(name: space)
        .overlay(alignment: .topLeading) { CarryMark(carry: carry) }
        .overlay(alignment: .topLeading) { CarryGhost(carry: carry) }
        .onReceive(Reveal.shared.$key) { key in if key?.hasPrefix("preset-") == true { libraryOpen = true } }
        .onAppear { WhenCarry.last = carry; WhenShelf.load { reads += 1 }; if Self.startCarry { DispatchQueue.main.async { showCarry() } } }
    }

    func title(_ value: String) -> String { choices.first { $0.id == value }?.name ?? value.capitalized }
    func insert(_ term: WhenTerm) {
        // a rule that answers what the row already says would change nothing, so it starts on another choice
        let other = choices == WhenChoice.appetite ? "more" : choices.first { $0.id != row.base }?.id
        let rule = WhenRule(value: other ?? row.base, when: WhenTerm(all: [term]))
        row.rules.append(rule)
        picked = rule.id
        editing = nil
    }
    /// Puts a condition in the open rule, or starts a new one with it.
    private func add(_ term: WhenTerm) {
        withAnimation(Motion.slow) {
            guard let rule = row.rules.first(where: { $0.id == picked }) else {
                if row.rules.count < 16 { insert(term) }
                return
            }
            let chain = WhenChain(rule.when)
            if term.end != nil, !chain.ends.isEmpty { editing = token(rule.id, chain.terms.count) }
            else if chain.all.count >= 8 { warning = "Eight conditions at most." }
            else { change(rule.id) { $0.insert(term, at: $0.terms.count) } }
        }
    }
    private func change(_ id: String, _ body: (inout WhenChain) -> Void) {
        guard let i = row.rules.firstIndex(where: { $0.id == id }) else { return }
        var next = row.rules[i]
        next.edit(at: now, body)
        // the places after a new or a lost condition are no longer the ones they were
        if size(next) != size(row.rules[i]) { linked = [:]; editing = nil }
        warning = nil
        row.rules[i] = next
    }
    private func size(_ rule: WhenRule) -> Int { WhenChain(rule.when).all.count }
    private func term(_ rule: String, _ i: Int) -> WhenTerm? {
        let all = row.rules.first { $0.id == rule }.map { WhenChain($0.when).all } ?? []
        return all.indices.contains(i) ? all[i] : nil
    }
    /// Changes one condition, here or everywhere its link reaches. It starts from what the condition is now.
    private func set(_ rule: String, _ i: Int, _ edit: (WhenTerm) -> WhenTerm) {
        guard let old = term(rule, i) else { return }
        let next = edit(old)
        guard next != old else { return }
        if let places = linked[token(rule, i)], WhenShelf.full(places, for: next, was: old, in: WhenShelf.rows) {
            warning = "A linked rule already has an end time."
            return
        }
        if let places = linked[token(rule, i)] { WhenShelf.replace(old, with: next, at: places, now: now) }
        if term(rule, i) == old { change(rule) { $0[i] = next } }
        guard term(rule, i) != next else { return }
        // what ends the rule stands last, so the condition may have moved and taken the places after it along
        let all = row.rules.first { $0.id == rule }.map { WhenChain($0.when).all } ?? []
        if let at = all.lastIndex(of: next) {
            if editing == token(rule, i) { editing = token(rule, at) }
            linked = [:]
        } else { warning = "One end time per rule." }
    }
    var today: [String] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return Array(repeating: f.string(from: now), count: 2)
    }
    // ── Sleep ──

    /// Tomorrow morning, which is where a new sleep starts; its line is then dragged or typed like any other time.
    private var morning: Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)).flatMap { cal.date(bySettingHour: 8, minute: 0, second: 0, of: $0) } ?? now.addingTimeInterval(43200)
    }
    /// Puts one rule to sleep, or every rule of the setting when none is named.
    private func sleep(_ id: String?, _ pause: WhenPause) {
        if let id { if let i = row.rules.firstIndex(where: { $0.id == id }) { row.rules[i].snooze = pause } } else { row.snooze = pause }
    }
    /// A sleep as a line of its own, with the track and the exact time every condition has.
    @ViewBuilder private func asleep(_ id: String, _ pause: Binding<WhenPause?>) -> some View {
        if let until = pause.wrappedValue?.until, until > now {
            let place = id + "-sleep", term = WhenTerm(until: until)
            let edit = { (f: (WhenTerm) -> WhenTerm) in
                guard let was = pause.wrappedValue, let next = f(WhenTerm(until: was.until)).until, next != was.until else { return }
                // put on a reset it moves with that limit, unless two limits reset then and either could be meant
                let there = WhenReading.meters.map(\.0).filter { readings[$0]?.reset == next }
                pause.wrappedValue = WhenPause(until: next, reset: there.count == 1 ? there[0] : nil)
            }
            WhenTermRow(term: term, key: key + place, readings: readings, accounts: [], now: now, holds: false, shared: 0, linked: false, open: editing == place,
                        edit: edit, link: {}, detail: { withAnimation(Motion.slow) { editing = editing == place ? nil : place } },
                        remove: { withAnimation(Motion.slow) { pause.wrappedValue = nil } }, asleep: true,
                        carry: { e, done in if done { drop() } else { lift(.sleep(id, pause.wrappedValue ?? WhenPause(until: until)), e.location) } }, space: space)
                .padding(.leading, sc(26))
            if editing == place {
                WhenField(term: Binding(get: { term }, set: { next in edit { _ in next } }), key: key + place, readings: readings, now: now,
                          picked: { pause.wrappedValue = WhenPause(until: $1, reset: $0) })
                    .environment(\.whenBars, false).padding(.leading, sc(26)).transition(Motion.arrive)
            }
        }
    }

    private func token(_ id: String, _ i: Int) -> String { "\(id)-\(i)" }

    func binding(_ rule:WhenRule) -> Binding<WhenRule> {
        Binding(get:{row.rules.first { $0.id == rule.id } ?? rule},set:{ next in
            guard let i = row.rules.firstIndex(where:{ $0.id == rule.id }) else { return }
            row.rules[i] = next
        })
    }
    func enable(_ rule:WhenRule,_ on:Bool) {
        let ref = binding(rule)
        var new = ref.wrappedValue
        warning = nil
        if !new.setEnabled(on,at:now,readings:readings) {
            let all = WhenChain(new.when).all
            if let i = all.firstIndex(where:{ ($0.end ?? .distantFuture) <= now }) {
                picked = new.id
                editing = token(new.id,i)
                warning = all[i].until != nil ? "Choose a later time, then switch on." : "Waiting for the next reset time."
            }
        }
        ref.wrappedValue = new
    }
    func actions(_ rule: WhenRule) -> RowKeyActions {
        let ref = binding(rule)
        return RowKeyActions(primary: { pick(rule.id) }, toggle: { enable(rule, !ref.wrappedValue.enabled || ref.wrappedValue.ended(now) != nil) },
                             step: { row.move(rule.id, by: $0) })
    }
    private func pick(_ id: String) { withAnimation(Motion.slow) { picked = picked == id ? nil : id; editing = nil; warning = nil } }

    // ── A rule ──

    private func holds(_ term: WhenTerm) -> Bool { engine.holds(term, at: now) }

    private func card(_ i: Int, _ rule: WhenRule, _ winner: Int?, _ tally: WhenShelf.Tally) -> some View {
        let ref = binding(rule), end = rule.ended(now), on = end == nil && rule.enabled, open = picked == rule.id
        let id = key + "-" + rule.id, ink = look.line(line).color
        let asleep = [rule.snooze?.until, row.snooze?.until].compactMap { $0 }.filter { $0 > now }.max()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: sc(6)) {
                badge(i, rule, wins: i == winner, on: on)
                if open { answer(ref, id) } else { said(rule.value) }
                if open { Text(rule.name ?? "").lineLimit(1).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                else {
                    Group { if let name = rule.name { Text(name).lineLimit(2) } else { WhenBrief(chain: WhenChain(rule.when)) } }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if let asleep, on { Image(systemName: "moon.fill").font(.sbIcon(9)).foregroundStyle(.secondary).footerTip("Asleep until " + whenTime(asleep)) }
                if let end { Text("Ended " + whenTime(end)).font(.sb(10)).foregroundStyle(.secondary).fixedSize() }
                if open { tools(rule, ref) }
                KitToggle(isOn: Binding(get: { on }, set: { enable(rule, $0) })).accessibilityLabel("Rule \(i + 1)").footerTip(on ? "Rule on" : "Rule off")
            }
            .frame(minHeight: sc(30)).contentShape(Rectangle()).onTapGesture { pick(rule.id) }
            if open { conditions(rule, ref, tally).transition(Motion.arrive) }
        }
        .opacity(on || open ? 1 : 0.62).padding(.horizontal, sc(4)).padding(.bottom, open ? sc(6) : 0)
        .background(ink.opacity(weekRule == rule.id ? 0.14 : open ? 0.07 : hoverRule == rule.id ? 0.045 : 0), in: RoundedRectangle(cornerRadius: sc(7)))
        .onHover { hoverRule = $0 ? rule.id : nil }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(space)) }) { carry.rules[rule.id] = $0 }
        .keyRow(id, actions(rule), name: "Rule \(i + 1)")
    }

    /// The number is the order, and the order decides. It is also the grip.
    private func badge(_ i: Int, _ rule: WhenRule, wins: Bool, on: Bool) -> some View {
        let ink = look.line(line).color
        return ZStack {
            Circle().fill(wins ? ink : on ? look.inkPlate.color : .clear)
            Circle().strokeBorder(wins ? ink : Color.secondary, style: StrokeStyle(lineWidth: 1, dash: on ? [] : [2, 2]))
            if hoverRule == rule.id && row.rules.count > 1 { Image(systemName: "line.3.horizontal").font(.sbIcon(8.5, weight: .semibold)) }
            else { Text("\(i + 1)").font(.sb(10, weight: .semibold)) }
        }
        .foregroundStyle(on ? Color.white : Color.secondary).frame(width: sc(17), height: sc(17)).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(space))
            .onChanged { lift(.rule(rule.id), $0.location) }.onEnded { _ in drop() })
        .footerTip(wins ? "Deciding now" : "First match wins + drag")
        .accessibilityLabel("Rule \(i + 1). First match wins. Drag to change the order.")
    }

    @ViewBuilder private func answer(_ ref: Binding<WhenRule>, _ id: String) -> some View {
        let value = Binding<String>(get: { ref.wrappedValue.value }, set: { ref.wrappedValue.value = $0 })
        if let number {
            FormDial(key: id + "-answer", title: "Answer", value: Binding(get: { Double(value.wrappedValue) ?? 0 }, set: { value.wrappedValue = PolicyValue.number($0).cli }),
                     range: number.range, step: number.step, unit: number.unit, integral: number.step == number.step.rounded(), helpText: "Value when this rule wins")
        } else if choices == WhenChoice.appetite { KitLean(key: id, title: "Answer", value: value) }
        else { KitChoice(title: "Answer", options: choices.map { ($0.id, $0.name, $0.icon) }, value: value, menu: choices.count > 3) }
    }
    /// The answer of a closed rule: its icon where the choices have one, else the number.
    private func said(_ value: String) -> some View {
        Group {
            if let number { Text(PolicyItem.figure(Double(value) ?? 0, unit: number.unit, key: "")).fontWeight(.semibold).monospacedDigit().fixedSize() }
            else {
                let choice = choices.first { $0.id == value }, lean = choices == WhenChoice.appetite
                HStack(spacing: sc(3)) {
                    Image(systemName: choice?.icon ?? "circle").font(.sbIcon(10, weight: .bold)).foregroundStyle(lean ? KitLean.tone(value, look, line).color : look.line(line).color)
                    if !lean { Text(choice?.name ?? value).fontWeight(.semibold).fixedSize() }
                }.accessibilityElement(children: .ignore).accessibilityLabel(title(value))
            }
        }.frame(minWidth: sc(16))
    }

    /// What can be done to the open rule, each one icon.
    private func tools(_ rule: WhenRule, _ ref: Binding<WhenRule>) -> some View {
        HStack(spacing: 0) {
            tool("plus.square.on.square", "Duplicate") {
                var copy = rule
                copy.id = UUID().uuidString; copy.preset = nil; copy.enabled = false
                if let i = row.rules.firstIndex(where: { $0.id == rule.id }) { row.rules.insert(copy, at: i + 1); picked = copy.id }
            }.disabled(row.rules.count >= 16)
            if choices == WhenChoice.appetite {
                tool("books.vertical", "Save to library") {
                    let store = LeansStore.shared
                    let item = WhenLibrary.template(rule, id: UUID().uuidString, name: rule.name ?? String(WhenChain(rule.when).brief.prefix(60)))
                    Drafts.shared.library = (Drafts.shared.library ?? store.library) + [item]
                }
            }
            tool("trash", "Remove rule") { row.rules.removeAll { $0.id == rule.id }; picked = nil; warning = nil }
        }.foregroundStyle(.secondary)
    }
    private func tool(_ icon: String, _ tip: String, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.slow, act) } label: {
            Image(systemName: icon).font(.sbIcon(11)).frame(width: sc(22), height: PT.hit).contentShape(Rectangle())
        }.buttonStyle(KitPressStyle()).footerTip(tip).accessibilityLabel(tip)
    }

    // ── Its conditions ──

    /// Conditions in their own column, and the words in a layer to the left of them. Where "and" and "or" mix, the outer
    /// word keeps the first column and each group stands one step in, in a box of its own.
    private func conditions(_ rule: WhenRule, _ ref: Binding<WhenRule>, _ tally: WhenShelf.Tally) -> some View {
        let chain = WhenChain(rule.when), all = chain.all, nests = chain.mixed
        let runs = nests ? chain.groups : chain.terms.isEmpty ? [] : [Array(chain.terms.indices)], ink = look.line(line).color
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(runs.indices, id: \.self) { g in
                let run = runs[g], inner = nests && run.count > 1
                HStack(spacing: 0) {
                    if nests { rail(top: g == 0, bottom: g == runs.count - 1).frame(width: sc(26)) }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(run, id: \.self) { i in
                            condition(rule, chain, all, i, tally, width: inner ? 20 : nests ? 4 : 26, rail: run.count > 1 ? (i == run.first, i == run.last) : nil)
                            if i != run.last { joiner(rule, chain, i, width: inner ? 20 : 26) }
                        }
                    }
                    .padding(.vertical, inner ? sc(2) : 0)
                    .background(ink.opacity(inner ? 0.07 : 0), in: RoundedRectangle(cornerRadius: sc(6)))
                }
                // the rail would take any height it is offered
                .fixedSize(horizontal: false, vertical: true)
                if g < runs.count - 1, let last = run.last { joiner(rule, chain, last, width: 26, outer: true) }
            }
            if !chain.ends.isEmpty || (rule.snooze?.until ?? .distantPast) > now {
                Rectangle().fill(look.rule.color).frame(height: 1).padding(.leading, sc(26)).padding(.vertical, sc(4))
            }
            ForEach(chain.terms.count..<max(chain.terms.count, all.count), id: \.self) { i in condition(rule, chain, all, i, tally, width: 26) }
            asleep(rule.id, ref.snooze)
        }
    }
    private func condition(_ rule: WhenRule, _ chain: WhenChain, _ all: [WhenTerm], _ i: Int, _ tally: WhenShelf.Tally,
                           width: CGFloat, rail ends: (top: Bool, bottom: Bool)? = nil) -> some View {
        let term = all[i], id = token(rule.id, i)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Group { if let ends { rail(top: ends.top, bottom: ends.bottom) } else { Color.clear } }.frame(width: sc(width))
                WhenTermRow(term: term, key: key + id, readings: readings, accounts: engine.accounts, now: now, holds: holds(term),
                            shared: max(0, (tally.count[term] ?? 0) - 1), linked: linked[id] != nil, open: editing == id,
                            edit: { set(rule.id, i, $0) },
                            link: { if linked.removeValue(forKey: id) == nil { linked[id] = WhenShelf.places(of: term, in: WhenShelf.rows) } },
                            detail: { withAnimation(Motion.slow) { editing = editing == id ? nil : id } },
                            remove: all.count > 1 ? { withAnimation(Motion.slow) { change(rule.id) { $0.remove(at: i) } } } : nil,
                            shift: i < chain.terms.count ? { by in withAnimation(Motion.slow) { editing = nil; linked = [:]; change(rule.id) { $0.move(i, to: i + by) } } } : nil,
                            carry: { e, done in if done { drop() } else { lift(.term(rule.id, i, term), e.location) } }, space: space)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(space)) }) { carry.terms[id] = $0 }
            }
            .fixedSize(horizontal: false, vertical: true)
            if editing == id {
                WhenField(term: Binding(get: { self.term(rule.id, i) ?? term }, set: { next in set(rule.id, i) { _ in next } }), key: key + id, readings: readings, accounts: engine.accounts, now: now)
                    .environment(\.whenBars, false).padding(.leading, sc(26)).transition(Motion.arrive)
            }
        }
    }
    /// The line that ties a column together, with an arm to each thing it holds.
    private func rail(top: Bool, bottom: Bool) -> some View {
        let ink = look.line(line).color.opacity(0.7)
        return Canvas { c, s in
            let x = s.width / 2, y = s.height / 2
            var p = Path()
            p.move(to: CGPoint(x: x, y: top ? y : 0)); p.addLine(to: CGPoint(x: x, y: bottom ? y : s.height))
            p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: s.width, y: y))
            c.stroke(p, with: .color(ink), lineWidth: 1.5)
        }.accessibilityHidden(true)
    }
    /// The word between two conditions or two groups, on their line. A click turns it.
    private func joiner(_ rule: WhenRule, _ chain: WhenChain, _ i: Int, width: CGFloat, outer: Bool = false) -> some View {
        let or = chain.ors[i], ink = look.line(line).color
        let first = outer && chain.ors.firstIndex(of: !chain.tightOr) == i
        return HStack(spacing: sc(6)) {
            ZStack {
                Rectangle().fill(ink.opacity(0.7)).frame(width: 1.5)
                Button { withAnimation(Motion.fast) { change(rule.id) { $0.ors[i].toggle() } } } label: {
                    Text(or ? "or" : "and").font(.sb(9.5, weight: .semibold)).foregroundStyle(or ? Color.white : Color.primary)
                        .frame(width: sc(26), height: sc(14)).background(or ? look.inkPlate.color : .clear, in: Capsule()).background(look.cardFill.color, in: Capsule())
                        .overlay(Capsule().strokeBorder(ink.opacity(or ? 1 : 0.55), lineWidth: 1)).contentShape(Rectangle())
                }.buttonStyle(KitPressStyle(radius: 7)).footerTip("Click: " + (or ? "and" : "or")).accessibilityLabel(or ? "or" : "and").fixedSize()
            }.frame(width: sc(width))
            if first {
                Button { withAnimation(Motion.fast) { change(rule.id) { $0.tightOr.toggle() } } } label: {
                    Image(systemName: "parentheses").font(.sbIcon(9.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: sc(22), height: sc(18)).contentShape(Rectangle())
                }.buttonStyle(KitPressStyle()).footerTip("Move the brackets").accessibilityLabel("Move the brackets")
            }
        }
        .frame(height: sc(outer ? 20 : 13))
    }

    // ── What can be added ──

    /// Where the next rule goes: the shelf fills it, and a condition dropped here starts it.
    private var newRule: some View {
        HStack(spacing: sc(6)) {
            Button { withAnimation(Motion.slow) { picked = nil; editing = nil } } label: {
                HStack(spacing: sc(6)) {
                    Image(systemName: "plus").font(.sbIcon(9, weight: .semibold)).frame(width: sc(17), height: sc(17))
                        .overlay(Circle().strokeBorder(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                    Text("New rule")
                }.foregroundStyle(picked == nil ? Color.primary : Color.secondary).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(KitPressStyle()).disabled(row.rules.count >= 16)
            if choices == WhenChoice.appetite { tool("books.vertical", "Ready-made rules") { libraryOpen = true }.foregroundStyle(.secondary) }
        }
        .frame(minHeight: sc(28)).padding(.horizontal, sc(4))
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(space)) }) { carry.fresh = $0 }
    }

    private var blanks: [(icon: String, tip: String, term: WhenTerm)] {
        var out: [(icon: String, tip: String, term: WhenTerm)] = [
            ("gauge.with.dots.needle.33percent", "Usage", WhenTerm(meter: WhenMeter(id: "claude.week", lt: 70))),
            ("arrow.clockwise", "Before a reset", WhenTerm(reset: WhenReset(id: "claude.week", offset_s: -86400))),
            ("clock", "Hours", WhenTerm(schedule: WhenSchedule(hours: ["08:00", "20:00"]))),
            ("calendar", "Days", WhenTerm(schedule: WhenSchedule(all_day: true, weekdays: Array(PaceWhen.days.prefix(5))))),
            ("calendar.badge.clock", "Dates", WhenTerm(schedule: WhenSchedule(all_day: true, dates: today))),
            ("hourglass", "Until a time", WhenTerm(until: now.addingTimeInterval(86400)))]
        if let a = engine.accounts.first { out.append(("person.crop.circle", "Claude account", WhenTerm(account: WhenAccount(match: a.id, name: a.name)))) }
        return out
    }
    /// What each kind of condition reads now, under its name in the menu.
    private func reading(_ t: WhenTerm) -> String {
        if let m = t.meter, let p = readings[m.id]?.percent { return WhenReading.title(m.id) + " at \(Int(p.rounded()))%" }
        if let r = t.reset, let at = readings[r.id]?.reset { return WhenReading.title(r.id) + " resets " + whenTime(at) }
        return t.account != nil ? "Signed in: " + t.short : t.short
    }
    private func blankItems() -> [KitPickItem] {
        blanks.map { b in KitPickItem(icon: b.icon, title: b.tip, detail: reading(b.term)) { add(b.term) } }
    }
    /// The menu of every kind of condition, then the ones already in use somewhere, ready to be used again.
    private func shelf(_ tally: WhenShelf.Tally) -> some View {
        let open = row.rules.first { $0.id == picked }, ink = look.line(line).color
        let used = tally.used(besides: open.map { WhenChain($0.when).all } ?? []).prefix(6)
        return VStack(alignment: .leading, spacing: sc(5)) {
            HStack(spacing: sc(6)) {
                KitPick(key: "condition", title: open == nil ? "Starts a new rule" : "Adds to the open rule", items: blankItems) { KitAddFace(words: "Condition", over: $0) }
                Spacer(minLength: 0)
                // a sleep is not a condition, so it stands apart from them, and needs a rule to act on
                WhenShelfItem(label: Image(systemName: "moon.zzz").font(.sbIcon(12)).foregroundStyle(.secondary).frame(width: sc(40), height: sc(26)))
                    .footerTip(open == nil ? "Snooze every rule" : "Snooze this rule").accessibilityLabel(open == nil ? "Snooze every rule" : "Snooze this rule").accessibilityAddTraits(.isButton)
                    .onTapGesture { snooze(open?.id) }.accessibilityAction { snooze(open?.id) }
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(space)).onChanged { lift(.sleep(nil, WhenPause(until: morning)), $0.location) }.onEnded { _ in drop() })
                    .opacity(row.rules.isEmpty ? 0.35 : 1).allowsHitTesting(!row.rules.isEmpty)
            }
            if !used.isEmpty {
                FlowLayout(spacing: sc(4)) {
                    ForEach(Array(used.enumerated()), id: \.offset) { _, u in
                        shelfItem(u.term, tip: u.count == 1 ? "In 1 rule" : "In \(u.count) rules") {
                            HStack(spacing: sc(4)) {
                                Image(systemName: u.term.icon).font(.sbIcon(9.5)).foregroundStyle(ink)
                                Text(u.term.short).lineLimit(1)
                                if u.count > 1 { Text("\(u.count)").font(.sb(9.5, weight: .semibold)).foregroundStyle(.secondary) }
                            }.font(.sb(10.5)).padding(.horizontal, sc(9)).frame(height: sc(21)).background(.primary.opacity(0.06), in: Capsule())
                        }
                    }
                }
            }
        }
        .opacity((open.map(size) ?? 0) >= 8 ? 0.4 : 1)
    }
    /// One click sleeps until tomorrow morning; on a rule already asleep it opens the exact time.
    private func snooze(_ id: String?) {
        let was = id.flatMap { id in row.rules.first { $0.id == id } }.map(\.snooze) ?? row.snooze
        withAnimation(Motion.slow) { if (was?.until ?? .distantPast) > now { editing = (id ?? "") + "-sleep" } else { sleep(id, WhenPause(until: morning)) } }
    }
    private func shelfItem(_ term: WhenTerm, tip: String, @ViewBuilder _ label: () -> some View) -> some View {
        WhenShelfItem(label: label()).footerTip(tip).accessibilityLabel(tip + ": " + term.label).accessibilityAddTraits(.isButton)
            .onTapGesture { add(term) }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(space)).onChanged { lift(.fresh(term), $0.location) }.onEnded { _ in drop() })
            .accessibilityAction { add(term) }
    }

    // ── Dragging ──

    private func lift(_ load: WhenCarry.Load, _ p: CGPoint) {
        if carry.load != load { carry.load = load }
        carry.at = p
        let (to, mark) = target(load, p)
        if carry.drop != to { withAnimation(Motion.fast) { carry.drop = to; carry.mark = mark } }
    }
    /// What is under the pointer takes it: a gap between rules, a gap between conditions, or the new rule.
    private func target(_ load: WhenCarry.Load, _ p: CGPoint) -> (WhenCarry.Drop?, CGRect) {
        func gap(_ y: CGFloat, _ r: CGRect) -> CGRect { CGRect(x: r.minX, y: y - 1, width: r.width, height: 2) }
        let frames = row.rules.compactMap { carry.rules[$0.id] }
        guard frames.count == row.rules.count else { return (nil, .zero) }
        if case .rule = load {
            let i = frames.filter { $0.midY < p.y }.count
            guard let last = frames.last else { return (nil, .zero) }
            return (.rule(i), gap(i < frames.count ? frames[i].minY - 1 : last.maxY + 1, last))
        }
        if case .sleep(let from, _) = load {
            if let at = frames.firstIndex(where: { $0.minY <= p.y && p.y < $0.maxY }) { return row.rules[at].id == from ? (nil, .zero) : (.term(row.rules[at].id, 0), frames[at]) }
            return from != "" && carry.fresh.minY - 4 <= p.y && p.y <= carry.fresh.maxY + 4 ? (.newRule, carry.fresh) : (nil, .zero)
        }
        var ending = false, home: String?
        if case .term(let from, _, let term) = load { ending = term.end != nil; home = from }
        if case .fresh(let term) = load { ending = term.end != nil }
        guard let at = frames.firstIndex(where: { $0.minY <= p.y && p.y < $0.maxY }) else {
            // a rule's only condition is already a rule of its own
            let alone = row.rules.first { $0.id == home }.map { size($0) < 2 } ?? false
            let over = carry.fresh.minY - 4 <= p.y && p.y <= carry.fresh.maxY + 4
            return over && !alone && row.rules.count < 16 ? (.newRule, carry.fresh) : (nil, .zero)
        }
        let rule = row.rules[at], chain = WhenChain(rule.when), count = chain.terms.count
        if home != rule.id, chain.all.count >= 8 { return (nil, .zero) }
        // an end belongs to the whole rule, which has room for one
        if ending { return chain.ends.isEmpty ? (.term(rule.id, count), frames[at]) : (nil, .zero) }
        guard picked == rule.id else { return (.term(rule.id, count), frames[at]) }
        let lines = (0..<count).compactMap { carry.terms[token(rule.id, $0)] }
        guard lines.count == count, let last = lines.last else { return (.term(rule.id, count), frames[at]) }
        let i = lines.filter { $0.midY < p.y }.count
        return (.term(rule.id, i), i < count ? gap(lines[i].minY, lines[i]) : gap(last.maxY, last))
    }
    private func drop() {
        defer { carry.load = nil; carry.drop = nil }
        guard let load = carry.load, let to = carry.drop else { return }
        withAnimation(Motion.slow) {
            editing = nil
            linked = [:]
            switch (load, to) {
            case (.rule(let id), .rule(let i)):
                guard let from = row.rules.firstIndex(where: { $0.id == id }) else { return }
                row.move(id, by: (i > from ? i - 1 : i) - from)
            case (.fresh(let term), .term(let id, let i)): change(id) { $0.insert(term, at: i) }; picked = id
            case (.fresh(let term), .newRule): insert(term)
            case (.sleep(let from, let pause), .term(let id, _)): wake(from); sleep(id, pause)
            case (.sleep(let from, let pause), .newRule): wake(from); sleep(nil, pause)
            case (.term(let from, let j, _), .term(let id, let i)) where from == id: change(id) { $0.move(j, to: i > j ? i - 1 : i) }
            case (.term(let from, let j, let term), .term(let id, let i)):
                change(id) { $0.insert(term, at: i) }
                leave(from, j)
                picked = id
            case (.term(let from, let j, let term), .newRule): leave(from, j); insert(term)
            default: break
            }
        }
    }
    private func wake(_ from: String?) {
        guard let from else { return }
        if let i = row.rules.firstIndex(where: { $0.id == from }) { row.rules[i].snooze = nil } else { row.snooze = nil }
    }
    /// A condition dragged out. The last one takes its rule with it, since a rule without one would always hold.
    private func leave(_ id: String, _ i: Int) {
        guard let rule = row.rules.first(where: { $0.id == id }) else { return }
        if size(rule) > 1 { change(id) { $0.remove(at: i) } } else { row.rules.removeAll { $0.id == id } }
    }
    func showCarry() {
        guard let rule = row.rules.first(where: { $0.id == picked }), let term = WhenShelf.Tally(WhenShelf.rows.map(\.row)).used(besides: WhenChain(rule.when).all).first?.term,
              let line = carry.terms[token(rule.id, 1)] ?? carry.terms[token(rule.id, 0)] else { return }
        lift(.fresh(term), CGPoint(x: line.midX - sc(20), y: line.maxY - sc(8)))
    }
}

/// A thing on the shelf, lit under the pointer.
private struct WhenShelfItem<Label: View>: View {
    let label: Label
    @State private var over = false
    @Environment(\.look) private var look
    var body: some View {
        label.background(RoundedRectangle(cornerRadius: sc(7)).fill(look.cardHover.color).opacity(over ? 1 : 0)).contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// Where a drag would land: a line between two things, or a frame round the one that takes it.
private struct CarryMark: View {
    @ObservedObject var carry: WhenCarry
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line
    /// What is being carried, where it still stands.
    private var source: CGRect? {
        switch carry.load {
        case .rule(let id): return carry.rules[id]
        case .term(let id, let i, _): return carry.terms["\(id)-\(i)"]
        default: return nil
        }
    }
    var body: some View {
        if let r = source {
            Rectangle().fill(look.cardFill.color.opacity(0.62)).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
        }
        if carry.load != nil, carry.drop != nil {
            let ink = look.line(line).color, r = carry.mark
            RoundedRectangle(cornerRadius: r.height > 3 ? sc(7) : 1).fill(ink.opacity(r.height > 3 ? 0.14 : 1))
                .overlay(RoundedRectangle(cornerRadius: r.height > 3 ? sc(7) : 1).strokeBorder(ink, lineWidth: 1))
                .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
        }
    }
}

/// What is being dragged, beside the pointer.
private struct CarryGhost: View {
    @ObservedObject var carry: WhenCarry
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line
    private var said: (String, String)? {
        switch carry.load {
        case .rule: return ("line.3.horizontal", "Rule")
        case .term(_, _, let t), .fresh(let t): return (t.icon, t.short)
        case .sleep(_, let pause): return ("moon.zzz.fill", "Asleep until " + whenTime(pause.until))
        case nil: return nil
        }
    }
    var body: some View {
        if let (icon, word) = said {
            HStack(spacing: sc(4)) { Image(systemName: icon).font(.sbIcon(10)).foregroundStyle(look.line(line).color); Text(word).font(.sb(11, weight: .medium)).lineLimit(1) }
                .fixedSize().padding(.horizontal, sc(8)).frame(height: sc(24))
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule()).overlay(Capsule().strokeBorder(look.line(line).color, lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3).offset(x: carry.at.x + sc(8), y: carry.at.y - sc(34)).allowsHitTesting(false)
        }
    }
}

struct FormActions<Content:View>:View {
    let key:String
    let over:Bool
    @ObservedObject var rows:KeyRows
    @ViewBuilder var content:()->Content
    @FocusState private var active:Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    var body:some View {
        // a hidden menu costs as much to build as a shown one, and an opened row has two for every rule
        if over || active || spoken || rows.focused == key { HStack(spacing:sc(5),content:content).focused($active) }
    }
}

struct TermMark:View {
    let term:WhenTerm
    @Environment(\.look) var look
    var body:some View {
        let ink = look.line("claude").color
        if term.account != nil {
            Image(systemName:"person.crop.circle").font(.sbIcon(11)).foregroundStyle(ink).accessibilityHidden(true)
        } else {
        Canvas { c,s in
            if let schedule = term.schedule, schedule.hours == nil {
                for i in 0..<7 {
                    let active = schedule.weekdays?.contains(PaceWhen.days[i]) ?? true
                    c.fill(Path(ellipseIn:CGRect(x:Double(i)*s.width/7,y:s.height/2-1.5,width:3,height:3)),with:.color(active ? ink : .secondary.opacity(0.3)))
                }
            } else {
                let f = term.meter.map { Double($0.number)/100 } ?? Double(term.schedule?.minute(0) ?? 1440)/1440
                let to = Double(term.schedule?.minute(1) ?? 1440)/1440
                func span(_ a:Double,_ b:Double,_ color:Color) {
                    c.fill(Path(CGRect(x:a*s.width,y:s.height*0.3,width:(b-a)*s.width,height:s.height*0.4)),with:.color(color))
                }
                span(0,1,.secondary.opacity(0.25))
                if term.schedule != nil {
                    if to < f { span(f,1,ink); span(0,to,ink) } else { span(f,to,ink) }
                } else if term.meter?.below == true { span(0,f,ink) }
                else if term.meter != nil { span(f,1,ink) }
                else { span(0,1,ink.opacity(0.5)) }
                c.fill(Path(CGRect(x:min(s.width-2,f*s.width),y:0,width:2,height:s.height)),with:.color(ink))
            }
        }.frame(width:sc(28),height:sc(10)).accessibilityHidden(true)
        }
    }
}

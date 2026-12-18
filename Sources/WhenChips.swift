import SwiftUI

// A rule's conditions where there is little room: one line of words while it is short, and small boxes once it is not.

extension WhenTerm {
    /// The condition in as few characters as still tell it from the others. Its icon says what kind it is.
    var short: String {
        func name(_ id: String) -> String { WhenReading.title(id).replacingOccurrences(of: " week", with: "") }
        if let a = account { return (a.except == nil ? "" : "not ") + (WhenAccount.short[a.id] ?? a.name?.split(separator: "@").first.map(String.init) ?? "account") }
        if let m = meter { return name(m.id) + " " + m.sign + "\(m.number)%" }
        if let r = reset {
            if let end = term(r) { return name(r.id) + " → " + whenTime(end) }
            let far = FormDial.length(r.offset_s / 60).replacingOccurrences(of: " ", with: "")
            if r.offset_s == 0 { return name(r.id) + (r.test == "before" ? " → reset" : " reset") }
            // time left shrinks towards the reset, and time gone grows from the start
            return name(r.id) + (r.fromStart ? (r.test == "before" ? " first " : " after ") + far : (r.test == "before" ? " >" : " <") + far)
        }
        if let s = schedule {
            func day(_ d: String) -> String { d.prefix(1).uppercased() + d.dropFirst() }
            func hour(_ h: String) -> String { h.hasSuffix(":00") ? String(h.prefix(2)) : h }
            var said: [String] = []
            if let d = s.dates, d.count == 2 { said.append(d[0] == d[1] ? String(d[0].suffix(5)) : d.map { String($0.suffix(5)) }.joined(separator: "–")) }
            if let days = s.weekdays, days.count < 7 {
                let off = PaceWhen.days.filter { !days.contains($0) }
                if days == Array(PaceWhen.days.prefix(5)) { said.append("Mon–Fri") }
                else { said.append(off.count == 1 ? "not " + day(off[0]) : days.map(day).joined(separator: " ")) }
            }
            if let h = s.hours, h.count == 2 { said.append(h.map(hour).joined(separator: "–")) }
            return said.isEmpty ? "Daily" : said.joined(separator: " ")
        }
        if let t = until { return "→ " + whenTime(t) }
        return label
    }
    private func term(_ r: WhenReset) -> Date? { r.bound.map { $0.addingTimeInterval(Double(r.offset_s)) } }
}

extension WhenEngine {
    /// Whether one condition is true at a moment.
    func holds(_ term: WhenTerm, at now: Date) -> Bool {
        let rule = WhenRule(id: "one", enabled: true, value: "x", when: WhenTerm(all: [term]))
        return WhenPreview(readings: readings, account: account).preview(WhenRow(base: "", rules: [rule]), at: now).first?.answer.winner != nil
    }
}

extension WhenRow {
    /// The conditions that make an answer hold: one whole "and" group, or the true one out of each "or" group.
    func holding(_ a: WhenAnswer, _ engine: any WhenEngine, at now: Date) -> [WhenTerm] {
        guard let rule = rules.first(where: { $0.id == a.winner }) else { return [] }
        let chain = WhenChain(rule.when), runs = chain.groups.map { $0.map { chain.terms[$0] } }
        // the engine can know more than the app's readings do; then the reason is left to its own words, never guessed
        if chain.tightOr {
            let found = runs.map { run in run.first { engine.holds($0, at: now) } }
            return found.contains { $0 == nil } ? [] : found.compactMap { $0 }
        }
        return runs.first { $0.allSatisfy { engine.holds($0, at: now) } } ?? []
    }
}

/// Conditions as small boxes. A line joins two that must both be true, "or" parts two that stand in for each other, and
/// an underline runs beneath those that belong together.
struct WhenChips: View {
    let runs: [[WhenTerm]]
    /// "Or" joins inside a run, and "and" between them.
    var tightOr = false
    var ends: [WhenTerm] = []
    /// False keeps them on one line, cut at its end.
    var wraps = true
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var line

    init(_ chain: WhenChain, wraps: Bool = true) {
        runs = chain.groups.map { $0.map { chain.terms[$0] } }
        tightOr = chain.tightOr; ends = chain.ends; self.wraps = wraps
    }
    init(all terms: [WhenTerm], wraps: Bool = true) { runs = [terms]; self.wraps = wraps }

    private struct Item { let term: WhenTerm; var or: Bool?; var grouped = false, last = false }
    private var items: [Item] {
        var out: [Item] = []
        for (g, run) in runs.enumerated() {
            for (i, t) in run.enumerated() {
                let last = i == run.count - 1
                out.append(Item(term: t, or: !last ? tightOr : g < runs.count - 1 ? !tightOr : ends.isEmpty ? nil : false, grouped: run.count > 1 && runs.count > 1, last: last))
            }
        }
        for (i, t) in ends.enumerated() { out.append(Item(term: t, or: i < ends.count - 1 ? false : nil)) }
        return out
    }

    var body: some View {
        let items = items, ink = look.line(line).color
        let boxes = ForEach(items.indices, id: \.self) { i in
            let item = items[i]
            HStack(spacing: sc(3)) {
                Image(systemName: item.term.icon).font(.sbIcon(8.5)).foregroundStyle(ink)
                Text(item.term.short).lineLimit(1)
            }
            .padding(.horizontal, sc(6)).frame(height: sc(17)).background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: sc(4)))
            .overlay(alignment: .bottom) { under(item.grouped, ink) }
            .fixedSize().padding(.bottom, sc(4))
            if item.or == true {
                Text("or").font(.sb(9.5, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, sc(5))
                    .frame(height: sc(17)).overlay(alignment: .bottom) { under(item.grouped && !item.last, ink) }
                    .fixedSize().padding(.bottom, sc(4))
            } else if item.or == false {
                Rectangle().fill(.secondary).frame(height: 1)
                    .frame(height: sc(17)).overlay(alignment: .bottom) { under(item.grouped && !item.last, ink) }
                    .frame(minWidth: 0, idealWidth: sc(7), maxWidth: sc(7)).padding(.bottom, sc(4))
                    .layoutValue(key: FlowLayout.Joins.self, value: true)
            }
        }
        Group { if wraps { FlowLayout(spacing: 0) { boxes } } else { HStack(spacing: 0) { boxes }.fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: .leading).clipped() } }
            .font(.sb(10.5)).monospacedDigit().foregroundStyle(.primary)
            .accessibilityElement(children: .ignore).accessibilityLabel(items.map { $0.term.label + ($0.or.map { $0 ? " or" : " and" } ?? "") }.joined(separator: " "))
    }
    @ViewBuilder private func under(_ on: Bool, _ ink: Color) -> some View { if on { Rectangle().fill(ink.opacity(0.75)).frame(height: 1).offset(y: sc(2.5)) } }
}

/// A whole rule: its words while they fit on a line, else its boxes.
struct WhenBrief: View {
    let chain: WhenChain
    var most = 40
    var body: some View {
        let text = chain.brief
        if text.count <= most { Text(text).lineLimit(1) } else { WhenChips(chain).padding(.top, sc(4)) }
    }
}

/// What the rules make of a setting now: the answer, why, and until when.
struct WhenSaying: View {
    let words: String
    let lead: String?
    let terms: [WhenTerm]
    let next: Date?
    static let most = 34
    /// A time later today needs no day.
    private static func time(_ d: Date) -> String { whenTime(d, day: !Calendar.current.isDateInToday(d)) }

    init(lead: String? = nil, why: String? = nil, next: Date? = nil, terms: () -> [WhenTerm] = { [] }) {
        let until = next.map { (lead == nil && why == nil ? "Until " : "until ") + Self.time($0) }
        words = [lead, why, until].compactMap { $0 }.joined(separator: " · ")
        self.lead = lead; self.next = next
        self.terms = words.count > Self.most ? terms() : []
    }

    var body: some View {
        if terms.isEmpty { Text(words).font(PT.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
        else {
            VStack(alignment: .leading, spacing: 0) {
                if lead != nil || next != nil {
                    Text([lead, next.map { (lead == nil ? "Until " : "until ") + Self.time($0) }].compactMap { $0 }.joined(separator: " ")).font(PT.caption).foregroundStyle(.secondary).lineLimit(1).padding(.bottom, sc(3))
                }
                WhenChips(all: terms)
            }
        }
    }
}

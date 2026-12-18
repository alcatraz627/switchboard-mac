import SwiftUI

// The "Usage and rules" page of Settings: every rule in one list, the accounts rules can name, and what the
// meters draw as rings. The rules themselves are written on their own tabs; here they are seen, switched and found.

/// One rule, wherever it is kept, with what it needs to be read and switched here.
struct RuleLine: Identifiable {
    let tab, key, section: String
    let name, answer, condition: String
    /// Its conditions, where the shared engine keeps them.
    var when: WhenTerm?
    let enabled: Bool
    /// It decides the setting at this moment.
    let deciding: Bool
    /// Its time has passed and nothing can start it again from here.
    var over = false
    /// The accounts its conditions name, with the name each was saved under.
    var accounts: [WhenSignedIn] = []
    let id: String
    let set: (Bool) -> Void

    func visit() {
        if !section.isEmpty { FoldMemory.shared.reveal(FoldMemory.key(tab, section)) }
        PolicyStatusController.current?.reveal(tab: tab, key: key)
    }

    static let places = ["usage", "codex", "pace", "keepwarm", "appetite", "agents", "house", "localmodels"]

    /// Every rule as it stands with the changes being tried.
    static func all(at now: Date) -> [RuleLine] { onSettings(now) + onAppetite(now) + onPace() }

    /// One row of rules from the shared engine, whose rules are listed first to last.
    private static func lines(_ row: WhenRow, _ engine: any WhenEngine, at now: Date, tab: String, key: String, section: String, name: String,
                              word: (String) -> String, put: @escaping (WhenRow) -> Void) -> [RuleLine] {
        let winner = row.rules.isEmpty ? nil : engine.preview(row, at: now).first?.answer.winner
        return row.rules.map { rule in
            var renewed = rule
            let over = rule.ended(now) != nil && !renewed.setEnabled(true, at: now, readings: engine.readings)
            return RuleLine(tab: tab, key: key, section: section, name: name, answer: word(rule.value), condition: rule.when.label, when: rule.when,
                            enabled: rule.enabled, deciding: rule.enabled && winner == rule.id, over: over,
                            accounts: rule.when.leaves.compactMap { $0.account.map { WhenSignedIn(id: $0.id, name: $0.name ?? "Another account") } }, id: key + "/" + rule.id) { on in
                var next = row
                guard let i = next.rules.firstIndex(where: { $0.id == rule.id }) else { return }
                if next.rules[i].setEnabled(on, at: Date(), readings: engine.readings) { put(next) }
            }
        }
    }

    private static func onSettings(_ now: Date) -> [RuleLine] {
        let store = SettingRules.shared
        return store.settings.values.sorted { $0.target < $1.target }.flatMap { s -> [RuleLine] in
            let row = Drafts.shared.rules(s.target) ?? s.row, place = SettingRules.place(s), section = place.section
            return lines(row, SettingRules.Engine(store: store, target: s.target), at: now, tab: place.tab, key: place.row, section: section,
                         name: SettingRules.title(s), word: { SettingRules.word($0, s.target) }) {
                Drafts.shared.setRules(s.target, $0, stored: s.row)
            }
        }
    }

    private static func onAppetite(_ now: Date) -> [RuleLine] {
        let store = LeansStore.shared
        return (Drafts.shared.leans ?? store.leans).flatMap { lean -> [RuleLine] in
            let place = AppetiteTab.destination(lean.about)
            return lines(WhenRow(base: lean.way, rules: lean.rules, snooze: lean.pause), store.engine, at: now, tab: "appetite", key: "lean-" + lean.id,
                         section: place.section, name: place.name, word: { $0.capitalized }) { row in
                var list = Drafts.shared.leans ?? store.leans
                guard let i = list.firstIndex(where: { $0.id == lean.id }) else { return }
                list[i].rules = row.rules
                Drafts.shared.leans = list == store.leans ? nil : list
            }
        }
    }

    /// Pace's own rules can act together, so several can be deciding at once.
    private static func onPace() -> [RuleLine] {
        let store = PaceStore.shared
        guard store.saved != nil else { return [] }
        let acting = Set(store.output?.current.trace.map(\.id) ?? [])
        return (store.bank.plan.rules ?? []).map { rule in
            var shown = rule
            shown.enabled = true   // the switch says whether it is off
            return RuleLine(tab: "pace", key: "pace-" + rule.id, section: "Rules", name: rule.name, answer: shown.effect,
                            // a rule named after its hours does not say them twice
                            condition: rule.when.hours?.joined(separator: " to ") == rule.name && rule.when.weekdays == nil && rule.when.dates == nil ? "" : rule.when.summary,
                            enabled: rule.enabled, deciding: rule.enabled && acting.contains(rule.id), id: "pace/" + rule.id) { on in
                store.edit { plan in
                    if let i = plan.rules?.firstIndex(where: { $0.id == rule.id }) { plan.rules?[i].enabled = on }
                }
            }
        }
    }
}

struct SettingsUsagePage: View {
    @ObservedObject var store: PolicyStore
    /// Whether a word of the page is wanted; everything is while nothing is searched for.
    let matches: (String) -> Bool
    @ObservedObject private var settings = SettingRules.shared
    @ObservedObject private var leans = LeansStore.shared
    @ObservedObject private var pace = PaceStore.shared
    @ObservedObject private var drafts = Drafts.shared
    @AppStorage(UsageMeter.modelKey, store: AppDefaults.store) private var modelRing = true
    @AppStorage(UsageMeter.fiveKey, store: AppDefaults.store) private var fiveRing = true

    var body: some View {
        let lines = RuleLine.all(at: store.now)
        VStack(alignment: .leading, spacing: PT.gap) {
            let shown = matches("rules") ? lines : lines.filter { matches([$0.name, $0.answer, $0.condition].joined(separator: " ")) }
            if matches("rules") || !shown.isEmpty { rules(shown) }
            let known = Self.known(settings.accounts, lines)
            if matches("accounts") || known.contains(where: { matches($0.name + " " + settings.title($0)) }) { accounts(known, lines) }
            if matches("meter rings claude codex 5 hours model") { meter }
            let compaction = store.everywhere.filter { $0.key.hasPrefix("compact_gate.") }
            if !compaction.isEmpty && matches("compaction compact day turns") { compact(compaction) }
        }
        .onAppear { settings.reload(); leans.reload(); pace.refresh(now: Date()) }
    }

    private func rules(_ lines: [RuleLine]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Rules")
            caption("A rule stands in for a setting while its condition holds. A lit lamp is deciding now.")
            if lines.isEmpty { Card { KitRow(mark: .symbol("arrow.triangle.branch"), name: "No rules", state: nil).dimmedName() } }
            ForEach(RuleLine.places, id: \.self) { tab in
                let here = lines.filter { $0.tab == tab }
                if !here.isEmpty {
                    HStack(spacing: 4) {
                        if let icon = Icons.tab[tab] { Image(systemName: icon).font(.sbIcon(9.5)) }
                        Text(Names.tab(tab)).font(PT.caption)
                    }
                    .foregroundStyle(.secondary).padding(.leading, 4).padding(.top, 2)
                    Card {
                        ForEach(Array(here.enumerated()), id: \.element.id) { i, line in
                            if i > 0 { KitRule() }
                            row(line)
                        }
                    }
                }
            }
            if let why = settings.failure ?? leans.failure { caption(why) }
        }
    }

    private func row(_ line: RuleLine) -> some View {
        KitRow(key: "rule-" + line.id, keys: RowKeyActions(primary: line.visit, toggle: { line.set(!line.enabled) }),
               mark: .lamp(line.deciding ? .clear : .idle), name: line.name, control: {
                   HStack(spacing: PT.gapS) {
                       if line.over { Text("Ended").font(PT.caption).foregroundStyle(.secondary) }
                       Text(line.answer).font(PT.label.weight(.semibold)).monospacedDigit().foregroundStyle(line.enabled ? .primary : .secondary).fixedSize()
                       KitToggle(isOn: Binding(get: { line.enabled }, set: { line.set($0) }), disabled: line.over && !line.enabled)
                   }
               }, slot: {
                   Button(action: line.visit) { Image(systemName: "arrow.up.right").font(.sbIcon(11)) }
                       .buttonStyle(.borderless).footerTip("Go to this rule")
               })
            .controlWidth(KitCol.control)
            .kitRowDecor(under: line.condition.isEmpty ? nil : AnyView(Group {
                if let when = line.when { WhenBrief(chain: WhenChain(when), most: 34) } else { Text(line.condition).lineLimit(2) }
            }.font(PT.caption).foregroundStyle(.secondary)))
    }

    /// The accounts seen on this Mac, then any a rule names that has not been seen here.
    static func known(_ seen: [WhenSignedIn], _ lines: [RuleLine]) -> [WhenSignedIn] {
        var out = seen
        for a in lines.flatMap(\.accounts) where !out.contains(where: { $0.id == a.id }) { out.append(a) }
        return out
    }

    private func accounts(_ known: [WhenSignedIn], _ lines: [RuleLine]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Claude accounts")
            caption("Accounts this Mac has been signed in to. Rules can ask which one is in use.")
            Card {
                if known.isEmpty { KitRow(mark: .symbol("person.crop.circle"), name: "No account read", state: nil).dimmedName() }
                ForEach(Array(known.enumerated()), id: \.element.id) { i, a in
                    if i > 0 { Divider().padding(.leading, PT.rowH) }
                    SystemRowView(row: account(a, seen: settings.accounts.contains { $0.id == a.id }, used: lines.filter { $0.accounts.contains { $0.id == a.id } }.count), store: store)
                }
            }
        }
    }

    private func account(_ a: WhenSignedIn, seen: Bool, used: Int) -> SystemRow {
        let title = settings.title(a), present = a.id == settings.account?.id
        let facts = [title == a.name ? nil : a.name, used == 0 ? nil : used == 1 ? "1 rule" : "\(used) rules",
                     seen ? nil : "not seen on this Mac"].compactMap { $0 }
        var r = SystemRow(label: title, state: present ? .on(menuGreen) : .off, note: facts.joined(separator: " · "), tip: "")
        r.key = "settings-account-" + a.id
        r.icon = "person.crop.circle"
        r.labelIsName = true
        r.showsBadge = present
        r.word = present ? "Signed in" : nil
        r.buttons = [RowButton(label: "Name", kind: .ask(placeholder: "Work", { line in
            DispatchQueue.main.async { settings.name(a, line) }
            return nil
        }), help: "Give this account a short name", icon: "pencil")]
        if seen && !present {
            r.buttons.append(RowButton(label: "Forget", kind: .run({ DispatchQueue.main.async { settings.forget(a) }; return nil }),
                                       help: "Off this list; its rules stay", icon: "minus.circle"))
        }
        return r
    }

    private var meter: some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Meter")
            caption("Rings inside the week on the Claude and Codex meters. One turned off is a bar below.")
            Card {
                KitSwitchRow(key: "settings-ring-model", keys: RowKeyActions(toggle: { modelRing.toggle() }), mark: .symbol("sparkles"),
                             name: "Busiest model's week", isOn: $modelRing)
                KitRule()
                KitSwitchRow(key: "settings-ring-five", keys: RowKeyActions(toggle: { fiveRing.toggle() }), mark: .symbol("clock"),
                             name: "5 hours", isOn: $fiveRing)
            }
        }
    }

    /// How far an agent may carry on through compaction by day; nights are not limited.
    private func compact(_ items: [PolicyItem]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            GroupHeader(name: "Compaction by day")
            caption("An agent told to keep going stops after this many, outside the overnight hours.")
            Card {
                ForEach(Array(items.enumerated()), id: \.element.key) { i, item in
                    if i > 0 { KitRule() }
                    RuledRow(item: item, policy: store)
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(PT.caption).foregroundStyle(.secondary).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
    }
}

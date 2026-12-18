import SwiftUI

// ── Rules on a setting ───────────────────────────────────────────────────────
// A limit, a permission or a house rule keeps a plain value of its own. Rules can stand in for it: "on this
// account", "above 80%", "at night". They are tried here and saved with Apply, as on Appetite.

/// One setting as the engine lists it. Values are text, with numbers written out.
struct RuledSetting: Codable {
    var target, label: String
    var group, unit: String?
    var options: [String]?
    var plain: String?
    var rules: [WhenRule]
    /// It has rules written by hand that this editor cannot draw. They work, and are changed where they were made.
    var locked: Bool?
    var snooze: WhenPause?
    var preview: [WhenSlice]
    var worded: [WhenSlice] { preview.map { SettingRules.worded($0, target) } }
    var row: WhenRow { WhenRow(base: plain ?? "", rules: rules, snooze: snooze) }
}

struct RuledSettings: Codable {
    var version = 1
    var revision: Int
    var settings: [RuledSetting]
    var account: WhenSignedIn?
    var readings: [String: WhenReading]?
}

/// What the app sends back: only the settings being changed.
private struct RuledEdit: Codable {
    struct Entry: Codable { var target: String; var base: String?; var rules: [WhenRule]; var snooze: WhenPause? }
    var version = 1
    var revision: Int
    var settings: [Entry]
}

/// The saved rules on settings, and the one path that changes them.
final class SettingRules: ObservableObject {
    static let shared = SettingRules()
    @Published private(set) var settings: [String: RuledSetting] = [:]
    @Published private(set) var account: WhenSignedIn?
    /// Why the rules could not be read, if they could not.
    @Published private(set) var failure: String?
    private(set) var known = false
    private(set) var readings: [String: WhenReading] = [:]
    private var revision = 0
    private let previews = WhenPreviews()
    private let queue = DispatchQueue(label: "setting.rules", qos: .userInitiated)
    private static let seenKey = "usage.accounts"

    private static let namesKey = "usage.account_names"

    /// Every account this Mac has been signed in to while the app ran, the present one first, so a rule can name another.
    var accounts: [WhenSignedIn] {
        let seen = (AppDefaults.store.dictionary(forKey: Self.seenKey) as? [String: String] ?? [:]).map { WhenSignedIn(id: $0.key, name: $0.value) }
        return [account].compactMap { $0 } + seen.filter { $0.id != account?.id }.sorted { $0.name < $1.name }
    }

    private init() {
        WhenAccount.short = AppDefaults.store.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
    }

    /// What an account is called here: the short name given in Settings, else its email.
    func title(_ a: WhenSignedIn) -> String { WhenAccount.short[a.id] ?? a.name }

    /// Gives an account a short name; an empty one goes back to the email.
    func name(_ a: WhenSignedIn, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        WhenAccount.short[a.id] = t.isEmpty || t == a.name ? nil : String(t.prefix(40))
        AppDefaults.store.set(WhenAccount.short, forKey: Self.namesKey)
        objectWillChange.send()
    }

    /// Takes an account off the list of those seen. It comes back the next time this Mac signs in to it.
    func forget(_ a: WhenSignedIn) {
        var seen = AppDefaults.store.dictionary(forKey: Self.seenKey) as? [String: String] ?? [:]
        seen[a.id] = nil
        AppDefaults.store.set(seen, forKey: Self.seenKey)
        WhenAccount.short[a.id] = nil
        AppDefaults.store.set(WhenAccount.short, forKey: Self.namesKey)
        objectWillChange.send()
    }

    /// A setting's name where its own tab is not around it: "Week · Stand down at", "Quick review · Effort".
    static func title(_ s: RuledSetting) -> String {
        let name = Names.usageRows[s.target] ?? s.label, place = place(s)
        if s.target.hasPrefix("review."), name == "Effort" { return (s.target.contains("quick") ? "Quick" : "Premium") + " review · " + name }
        guard place.tab == "usage", place.section != "Other limits", !name.localizedCaseInsensitiveContains(place.section) else { return name }
        return place.section + " · " + name
    }

    /// Where a setting's own row sits: its tab, the section on it, and the key the row answers to.
    static func place(_ s: RuledSetting) -> (tab: String, section: String, row: String) {
        let key = s.target, group = s.group ?? "", row = "pol-" + key
        if key.hasPrefix("ops.usage5h") || key == "ops.usage_watch_5h" { return ("usage", "5 hours", row) }
        if key.hasPrefix("ops.usage") { return ("usage", "Week", row) }
        if key.contains("fable") { return ("usage", "Fable", row) }
        if key.hasPrefix("ops.astra") { return ("codex", "Astra", row) }
        if key.contains("codex") { return ("codex", "Week", row) }
        if key.hasPrefix("review.") { return ("codex", "Reviews", row) }
        if key.hasPrefix("keepwarm.") { return ("keepwarm", "Pings", "draft-" + key) }
        if key.hasPrefix("away.") { return ("keepwarm", "When you leave", "draft-" + key) }
        if ["ops.subagent_model", "ops.workflow_size"].contains(key) { return ("appetite", "How they work", "draft-" + key) }
        if group == "Limits" { return ("usage", "Other limits", row) }
        if key == "model.heavy_local" { return ("localmodels", group, row) }
        if ["Git and PRs", "Gates"].contains(group) { return ("house", group, row) }
        // the permission board holds what can only be allowed, asked about or blocked
        let ways = Set(s.options ?? [])
        return ("agents", ways.count > 1 && ways.contains("allow") && ways.isSubset(of: ["allow", "ask", "block"]) ? "Rules" : group, row)
    }

    /// The setting with the owner's own value, where a rule makes agents read another.
    func plain(_ item: PolicyItem) -> PolicyItem {
        guard let s = settings[item.key], !s.rules.isEmpty || s.locked == true, let text = s.plain else { return item }
        return item.showing(Double(text).map(PolicyValue.number) ?? .text(text))
    }

    private func accept(_ doc: RuledSettings) {
        revision = doc.revision
        readings = doc.readings ?? [:]
        settings = Dictionary(uniqueKeysWithValues: doc.settings.map { ($0.target, $0) })
        // worded with the units just read
        previews.reset(doc.settings.map { ($0.target, $0.row, $0.worded) })
        if account != doc.account { account = doc.account }
        if let a = doc.account {
            var seen = AppDefaults.store.dictionary(forKey: Self.seenKey) as? [String: String] ?? [:]
            if seen[a.id] != a.name { seen[a.id] = a.name; AppDefaults.store.set(seen, forKey: Self.seenKey) }
        }
        known = true
        failure = nil
    }

    func reload(_ then: (() -> Void)? = nil) {
        queue.async {
            let result = Result { try EngineBoard.request("settings") as RuledSettings }
            DispatchQueue.main.async {
                switch result {
                case .success(let doc): self.accept(doc)
                case .failure(let e): self.failure = (e as? EngineBoard.Refusal)?.message ?? "Rules could not be read."
                }
                then?()
            }
        }
    }

    /// Replaces the rules of the settings given and no others. `begun` is what each was changed from; one that has been
    /// saved by another hand since is turned down, not written over. `done` gets the complaint, or nil, and the settings
    /// it named as changed, which a second save may then replace.
    func save(_ rows: [String: WhenRow], begun: [String: WhenRow], tries: Int = 2, _ done: @escaping (String?, [String]) -> Void) {
        let moved = rows.keys.sorted().filter { k in
            guard let was = begun[k], let now = settings[k]?.row else { return false }
            return was.rules != now.rules || was.snooze != now.snooze
        }
        guard moved.isEmpty else {
            let names = moved.map { settings[$0].map(Self.title) ?? "A setting" }
            done(ListFormatter.localizedString(byJoining: names) + " changed elsewhere. Apply again to replace " + (moved.count == 1 ? "it." : "them."), moved)
            return
        }
        guard tries > 0 else { done("Rules changed elsewhere. Apply again.", []); return }
        guard rows.values.allSatisfy({ $0.rules.count <= 16 && $0.rules.allSatisfy { $0.when.valid } }) else {
            done("Check your hours, reset offsets and rule count.", [])
            return
        }
        let edit = RuledEdit(revision: revision, settings: rows.map { .init(target: $0, rules: $1.rules, snooze: $1.snooze) })
        queue.async {
            let result = Result { try EngineBoard.request("settings-apply", EngineBoard.encode(edit)) as RuledSettings }
            DispatchQueue.main.async {
                switch result {
                case .success(let doc): self.accept(doc); done(nil, [])
                // some other setting may be all that moved, so it is tried once more on what is saved now
                case .failure(let e as EngineBoard.Refusal) where e.stale:
                    self.reload { self.save(rows, begun: begun, tries: tries - 1, done) }
                case .failure(let e): done((e as? EngineBoard.Refusal)?.message ?? "Could not save rules.", [])
                }
            }
        }
    }

    /// The engine as one setting sees it.
    struct Engine: WhenEngine {
        let store: SettingRules
        let target: String
        var readings: [String: WhenReading] { store.readings }
        var account: WhenSignedIn? { store.account }
        var accounts: [WhenSignedIn] { store.accounts }

        func preview(_ row: WhenRow, at now: Date) -> [WhenSlice] {
            let target = target, revision = store.revision
            return store.previews.preview(row, for: target, at: now, changed: { SettingRules.shared.objectWillChange.send() }) {
                let edit = RuledEdit(revision: revision, settings: [.init(target: target, base: row.base, rules: row.rules, snooze: row.snooze)])
                let slices: [WhenSlice]? = try? EngineBoard.request("settings-preview", EngineBoard.encode(edit))
                return slices?.map { SettingRules.worded($0, target) }
            }
        }
    }

    /// A slice that also says its value as the setting's own row does: "80%", "Off", "Blocked".
    static func worded(_ slice: WhenSlice, _ target: String) -> WhenSlice {
        var s = slice
        s.answer.said = word(s.answer.value, target)
        // the engine names an account by the email saved in the rule; the owner's short name reads better
        for (id, short) in WhenAccount.short {
            if let email = shared.accounts.first(where: { $0.id == id })?.name { s.answer.reason = s.answer.reason.replacingOccurrences(of: email, with: short) }
        }
        return s
    }
    static func word(_ value: String, _ target: String) -> String { word(value, target, shared.settings[target]) }
    static func word(_ value: String, _ target: String, _ setting: RuledSetting?) -> String {
        if let n = Double(value) { return PolicyItem.figure(n, unit: setting?.unit ?? "", key: target) }
        // a permission reads Allowed or Blocked; where "block" is one strength of a check, it keeps its own word
        if value == "allow" { return "Allowed" }
        if value == "block", setting?.options?.contains("allow") == true { return "Blocked" }
        return PolicyWords.word(.text(value))
    }
}

// ── The row ──────────────────────────────────────────────────────────────────

/// Reads the rules when a tab that shows some comes up, and again each minute, whichever tab it is.
struct FollowsRules: ViewModifier {
    @ObservedObject var policy: PolicyStore
    func body(content: Content) -> some View {
        content.onAppear { SettingRules.shared.reload() }
            // a switch changes the plain value, and a minute can change who is signed in
            .onChange(of: policy.items) { _, _ in SettingRules.shared.reload() }
            .onChange(of: policy.now) { _, _ in SettingRules.shared.reload() }
    }
}

/// A setting's usual row with a chevron that opens its rules. The row keeps showing the plain value, since that is
/// what its switch changes; the line under the name says what a rule makes of it now.
struct RuledRow: View {
    /// Opens this setting's rules, with its first condition being edited, for a picture.
    static var startOpen: String?

    let item: PolicyItem
    @ObservedObject var policy: PolicyStore
    var mark: KitMark = .none
    var indent = false
    /// The row's name on a tab whose changes all wait for Apply. Nil for a row that is written as it is moved.
    var draft: String?
    @ObservedObject private var rules = SettingRules.shared
    @ObservedObject private var drafts = Drafts.shared
    @State private var open: Bool

    init(item: PolicyItem, policy: PolicyStore, mark: KitMark = .none, indent: Bool = false, draft: String? = nil) {
        self.item = item; self.policy = policy; self.mark = mark; self.indent = indent; self.draft = draft
        _open = State(initialValue: Self.startOpen == item.key)
    }

    var body: some View {
        // a row that waits for Apply always writes for everywhere, whichever repository Permissions is showing
        if let saved = rules.settings[item.key], draft != nil || !policy.scopeIsProject {
            let row = Self.tried(item.key, saved, drafts)
            let engine = SettingRules.Engine(store: rules, target: item.key)
            VStack(spacing: 0) {
                usual(rules.plain(item), clock: saved.locked == true ? .end : .none)
                    .kitRowDecor(mark: mark, indent: indent, under: saved.locked == true ? told(saved.worded.first?.answer, saved.row, engine) : detail(row, engine),
                                  tail: saved.locked == true ? AnyView(Self.blank) : AnyView(chevron), click: saved.locked == true ? nil : toggle)
                if open, saved.locked != true {
                    KitRule()
                    WhenControl(row: Binding(get: { Self.tried(item.key, saved, drafts) }, set: { drafts.setRules(item.key, $0, stored: saved.row) }),
                                key: "when-" + item.key, choices: choices, number: number, engine: engine, now: policy.now,
                                editing: Self.startOpen == item.key ? row.rules.first.map { $0.id + "-0" } : nil)
                        .transition(Motion.arrive)
                }
            }
            .revealFlash(Self.place(item.key, draft)).id(Self.place(item.key, draft))
        } else {
            usual(item, clock: policy.scopeIsProject ? .slot : rules.known || rules.failure != nil ? .end : .none).kitRowDecor(mark: mark, indent: indent, tail: AnyView(Self.blank))
                .revealFlash(Self.place(item.key, draft)).id(Self.place(item.key, draft))
        }
    }

    /// The name a jump finds this row by.
    private static func place(_ key: String, _ draft: String?) -> String { (draft == nil ? "pol-" : "draft-") + key }

    /// The rules being tried over the plain value being tried, so the week shows what Apply would save.
    static func tried(_ key: String, _ saved: RuledSetting, _ drafts: Drafts) -> WhenRow {
        var row = drafts.rules(key) ?? saved.row
        if let v = drafts.values[key] { row.base = v.cli }
        return row
    }

    @ViewBuilder private func usual(_ item: PolicyItem, clock: RowClock) -> some View {
        if let draft { DraftRow(item: item, name: draft, mark: mark, indent: indent) } else { PolicyRowView(item: item, store: policy, clock: clock) }
    }

    /// Keeps a row without rules in line with the rows that have them.
    static var blank: some View { Color.clear.frame(width: sc(16), height: 1) }

    private func toggle() { withAnimation(Motion.slow) { open.toggle() } }

    private var chevron: some View {
        Button(action: toggle) {
            // quiet on a row with no rules, so a page of settings is not a column of arrows
            Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold))
                .foregroundStyle(.secondary).opacity(open || rules.settings[item.key]?.rules.isEmpty == false ? 1 : 0.4)
                .rotationEffect(.degrees(open ? 90 : 0)).frame(width: sc(16), height: sc(24)).contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle()).accessibilityLabel("Rules").footerTip("Rules")
    }

    private func detail(_ row: WhenRow, _ engine: SettingRules.Engine) -> AnyView? {
        guard !row.rules.isEmpty else { return nil }
        let on = row.rules.filter(\.enabled).count
        return told(engine.preview(row, at: policy.now).first?.answer, row, engine) ?? AnyView(WhenSaying(lead: on == 0 ? "Rules off" : on == 1 ? "1 rule, waiting" : "\(on) rules, waiting"))
    }

    private func told(_ answer: WhenAnswer?, _ row: WhenRow, _ engine: SettingRules.Engine) -> AnyView? {
        guard let a = answer, a.winner != nil else { return nil }
        return AnyView(WhenSaying(lead: "Now " + (a.said ?? a.value), why: row.why(a, at: policy.now), next: a.next) { row.holding(a, engine, at: policy.now) })
    }

    private var number: WhenNumber? {
        guard case .slider(let lo, let hi, let step, let unit) = item.kind else { return nil }
        return WhenNumber(range: lo...hi, step: step, unit: unit)
    }

    private var choices: [WhenChoice] {
        item.options.map { v in
            WhenChoice(id: v.cli, name: SettingRules.word(v.cli, item.key), help: "", icon: Names.optionIcon(v.cli))
        }
    }
}

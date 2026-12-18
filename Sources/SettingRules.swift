import SwiftUI

// ── Rules on a setting ───────────────────────────────────────────────────────
// Claude's limits and Fable each keep a plain value, saved the moment its switch or slider moves. Rules can stand
// in for it: "on this account", "above 80%", "at night". They are tried here and saved with Apply, as on Appetite.

/// One setting as the engine lists it. Values are text, with numbers written out.
struct RuledSetting: Codable {
    var target, label: String
    var plain: String?
    var rules: [WhenRule]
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

    /// The part of the Claude tab a setting sits in.
    static func section(_ key: String) -> String {
        key.contains("usage5h") || key.hasSuffix("watch_5h") ? "5 hours" : key.contains("fable") ? "Fable" : "Week"
    }

    private func accept(_ doc: RuledSettings) {
        revision = doc.revision
        readings = doc.readings ?? [:]
        previews.reset(doc.settings.map { ($0.target, $0.row, $0.worded) })
        settings = Dictionary(uniqueKeysWithValues: doc.settings.map { ($0.target, $0) })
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

    /// Replaces the rules of the settings given and no others. `done` gets the complaint, or nil.
    func save(_ rows: [String: WhenRow], _ done: @escaping (String?) -> Void) {
        guard rows.values.allSatisfy({ $0.rules.count <= 16 && $0.rules.allSatisfy { $0.when.valid } }) else {
            done("Check your hours, reset offsets and rule count.")
            return
        }
        let edit = RuledEdit(revision: revision, settings: rows.map { .init(target: $0, rules: $1.rules, snooze: $1.snooze) })
        queue.async {
            let result = Result { try EngineBoard.request("settings-apply", EngineBoard.encode(edit)) as RuledSettings }
            DispatchQueue.main.async {
                switch result {
                case .success(let doc): self.accept(doc); done(nil)
                case .failure(let e as EngineBoard.Refusal) where e.stale: self.reload { done("Changed elsewhere. Now shown here. Apply again.") }
                case .failure(let e): done((e as? EngineBoard.Refusal)?.message ?? "Could not save rules.")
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

    /// A slice with its value as the setting's own row says it: "80%", "Off", "Blocked".
    static func worded(_ slice: WhenSlice, _ target: String) -> WhenSlice {
        var s = slice
        s.answer.value = word(s.answer.value, target)
        // the engine names an account by the email saved in the rule; the owner's short name reads better
        for (id, short) in WhenAccount.short {
            if let email = shared.accounts.first(where: { $0.id == id })?.name { s.answer.reason = s.answer.reason.replacingOccurrences(of: email, with: short) }
        }
        return s
    }
    static func word(_ value: String, _ target: String) -> String {
        Double(value) != nil ? value + "%" : target.hasPrefix("model.") ? (value == "allow" ? "Allowed" : "Blocked") : PolicyWords.word(.text(value))
    }
}

// ── The row ──────────────────────────────────────────────────────────────────

/// A setting's usual row with a chevron that opens its rules. The row keeps showing the plain value, since that is
/// what its switch changes; the line under the name says what a rule makes of it now.
struct RuledRow: View {
    /// Opens this setting's rules, with its first condition being edited, for a picture.
    static var startOpen: String?

    let item: PolicyItem
    @ObservedObject var policy: PolicyStore
    var mark: KitMark = .none
    var indent = false
    @ObservedObject private var rules = SettingRules.shared
    @ObservedObject private var drafts = Drafts.shared
    @State private var open: Bool

    init(item: PolicyItem, policy: PolicyStore, mark: KitMark = .none, indent: Bool = false) {
        self.item = item; self.policy = policy; self.mark = mark; self.indent = indent
        _open = State(initialValue: Self.startOpen == item.key)
    }

    private var plain: PolicyItem {
        guard let text = rules.settings[item.key]?.plain, rules.settings[item.key]?.rules.isEmpty == false else { return item }
        return item.showing(Double(text).map(PolicyValue.number) ?? .text(text))
    }

    var body: some View {
        if let saved = rules.settings[item.key], !policy.scopeIsProject {
            let row = drafts.rules(item.key) ?? saved.row
            let engine = SettingRules.Engine(store: rules, target: item.key)
            VStack(spacing: 0) {
                PolicyRowView(item: plain, store: policy)
                    .kitRowDecor(mark: mark, indent: indent, detail: detail(row, engine), tail: AnyView(chevron), click: toggle)
                if open {
                    KitRule()
                    WhenControl(row: Binding(get: { drafts.rules(item.key) ?? saved.row }, set: { drafts.setRules(item.key, $0, stored: saved.row) }),
                                key: "when-" + item.key, choices: choices, number: number, engine: engine, now: policy.now,
                                editing: Self.startOpen == item.key ? row.rules.first.map { $0.id + "-0" } : nil)
                        .transition(Motion.arrive)
                }
            }
        } else {
            PolicyRowView(item: item, store: policy).kitRowDecor(mark: mark, indent: indent, tail: AnyView(Self.blank))
        }
    }

    /// Keeps a row without rules in line with the rows that have them.
    static var blank: some View { Color.clear.frame(width: sc(16), height: 1) }

    private func toggle() { withAnimation(Motion.slow) { open.toggle() } }

    private var chevron: some View {
        Button(action: toggle) {
            Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold)).foregroundStyle(.secondary)
                .rotationEffect(.degrees(open ? 90 : 0)).frame(width: sc(16), height: sc(24)).contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle()).help("Rules, such as one account")
    }

    private func detail(_ row: WhenRow, _ engine: SettingRules.Engine) -> String? {
        guard !row.rules.isEmpty else { return nil }
        guard let a = engine.preview(row, at: policy.now).first?.answer, a.winner != nil else {
            let on = row.rules.filter(\.enabled).count
            return on == 0 ? "Rules off" : on == 1 ? "1 rule, waiting" : "\(on) rules, waiting"
        }
        return "Now " + a.value + " · " + a.reason + (a.next.map { " · until " + whenTime($0) } ?? "")
    }

    private var number: WhenNumber? {
        guard case .slider(let lo, let hi, let step, let unit) = item.kind else { return nil }
        return WhenNumber(range: lo...hi, step: step, unit: unit)
    }

    private var choices: [WhenChoice] {
        item.options.map { v in
            let icon = ["on": "checkmark", "allow": "checkmark", "off": "xmark", "block": "xmark", "smart": "wand.and.stars", "always": "infinity", "never": "nosign"][v.cli]
            return WhenChoice(id: v.cli, name: SettingRules.word(v.cli, item.key), help: "", icon: icon ?? "circle")
        }
    }
}

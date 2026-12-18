// Appetite.swift
// What the owner would like more or less of. The picture shows the last week of handed-over work by
// model; under it, each thing can be leaned to less or more, with a sentence of the owner's own and a
// time it applies. Agents hear the leans and decide for themselves: nothing here blocks anything.
//
// The legacy list goes through leans.py. With When enabled, the board uses the shared rule document.
// It starts empty. The rows offered below are places to lean, and one is stored only once it is moved.

import SwiftUI

struct Lean: Equatable, Identifiable {
    enum When: Equatable { case always, above(meter: String, pct: Int), until(Date) }
    /// The id the store gave it; nil for one not saved yet.
    var stored: String?
    var target: String?
    var about: String
    var way = "usual"
    var words = ""
    var when = When.always
    var rules: [WhenRule] = []
    var pause: WhenPause?

    var id: String { about.lowercased() }
    /// Nothing said: an offered row in this state is not kept.
    var isPlain: Bool { way == "usual" && words.isEmpty && when == .always && rules.isEmpty }

    init(about: String, way: String = "usual") { self.about = about; self.way = way }

    init?(json d: [String: Any]) {
        guard let id = d["id"] as? String, let about = d["about"] as? String, let way = d["way"] as? String else { return nil }
        stored = id; self.about = about; self.way = way
        words = d["words"] as? String ?? ""
        let w = d["when"] as? [String: Any] ?? [:]
        if let m = w["meter"] as? String, let p = w["above"] as? Int { when = .above(meter: m, pct: p) }
        else if let t = w["until"] as? Double { when = .until(Date(timeIntervalSince1970: t)) }
    }

    /// When it applies, as leans.py takes it.
    fileprivate var whenArgs: [String] {
        switch when {
        case .always: return []
        case .above(let m, let p): return ["--while", "\(m):\(p)"]
        case .until(let d): return ["--until", String(Int(d.timeIntervalSince1970))]
        }
    }

    static let meters: [(id: String, name: String)] = [("week", "Week"), ("5h", "5 hours"), ("codex", "Codex week")]

    /// The second line of its row: when it applies, then the owner's words.
    var subtitle: String? {
        var out: [String] = []
        switch when {
        case .always: break
        case .above(let m, let p): out.append("\(Self.meters.first { $0.id == m }?.name ?? m) above \(p)%")
        case .until(let d): out.append(d > Date() ? "until " + d.formatted(.dateTime.weekday(.abbreviated).hour().minute()) : "over")
        }
        if !words.isEmpty { out.append("\u{201C}\(words)\u{201D}") }
        return out.isEmpty ? nil : out.joined(separator: "  ")
    }

    /// A draft made against `base`, carried over to a list that has changed since: only what the draft touched is
    /// laid over it, so a lean someone else added or took away stays that way.
    static func rebase(_ draft: [Lean], from base: [Lean], onto now: [Lean]) -> [Lean] {
        func at(_ l: [Lean], _ id: String) -> Lean? { l.first { $0.id == id } }
        var out = now.compactMap { n -> Lean? in
            guard var d = at(draft, n.id) else { return at(base, n.id) == nil ? n : nil }
            if d == at(base, n.id) { return n }
            d.stored = n.stored
            return d
        }
        for var d in draft where at(now, d.id) == nil && d != at(base, d.id) { d.stored = nil; out.append(d) }
        return out
    }

    /// The commands that turn one saved list into another: what went, what changed, what is new.
    static func commands(from old: [Lean], to new: [Lean]) -> [[String]] {
        var out: [[String]] = []
        for o in old where !new.contains(where: { $0.id == o.id }) { if let s = o.stored { out.append(["remove", s]) } }
        for n in new {
            guard let o = old.first(where: { $0.id == n.id }), let s = o.stored else {
                out.append(["add", n.about, n.way] + (n.words.isEmpty ? [] : [n.words]) + n.whenArgs)
                continue
            }
            var a = ["set", s]
            if n.way != o.way { a += ["--way", n.way] }
            if n.words != o.words { a += ["--words", n.words] }
            if n.when != o.when { a += n.when == .always ? ["--always"] : n.whenArgs }
            if a.count > 2 { out.append(a) }
        }
        return out
    }
}

/// The saved leans, and the one path that changes them.
final class LeansStore: ObservableObject {
    static let shared = LeansStore()
    static var script = NSHomeDirectory() + "/.claude/scripts/pol/leans.py"
    @Published private(set) var leans: [Lean] = []
    /// Why the list could not be read, if it could not.
    @Published private(set) var failure: String?
    /// Whether the choices have been read once. Until then the page shows none, since "Usual" would be a guess.
    #if WHEN_FIXTURES
    @Published private(set) var known = true
    #else
    @Published private(set) var known = false
    #endif
    var board: (any WhenBoard)? = ProcessInfo.processInfo.environment["GCC_WHEN"] == "0" ? nil : EngineBoard()
    @Published private(set) var library = WhenLibrary.shipped
    private var revision = 0
    var engine: any WhenEngine { if let board { return board }; return WhenPreview() }
    private let queue = DispatchQueue(label: "leans.store", qos: .userInitiated)

    /// The owner's own surface, so the child carries none of the marks of an agent's shell.
    static func run(_ args: [String]) -> ShellResult {
        var env = Services.toolEnvironment
        for k in PolicyCLI.agentMarkers { env.removeValue(forKey: k) }
        for (k, v) in PolicyCLI.extraEnv { env[k] = v }
        return Services.run("/usr/bin/python3", [script] + args, timeout: 6, environment: env)
    }

    private static func read() -> [Lean]? {
        let r = run(["json"])
        guard let o = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
              let rows = o["leans"] as? [[String: Any]] else { return nil }
        return rows.compactMap(Lean.init(json:))
    }

    private func take(_ rows: [Lean]?) {
        let why = rows == nil ? "The leans could not be read." : nil
        if failure != why { failure = why }
        if rows != nil, !known { known = true }
        guard let rows, rows != leans else { return }
        if let d = Drafts.shared.leans {
            let moved = Lean.rebase(d, from: leans, onto: rows)
            Drafts.shared.leans = moved == rows ? nil : moved
        }
        leans = rows
    }

    private func receive(_ doc:WhenDocument?) {
        if let doc {
            revision = doc.revision
            (board as? EngineBoard)?.accept(doc)
            library = doc.library ?? WhenLibrary.shipped
        }
        take(doc?.rows.map(\.lean))
    }

    func reload(_ then: (() -> Void)? = nil) {
        if let board {
            queue.async {
                let result = try? board.load()
                DispatchQueue.main.async { self.receive(result); then?() }
            }
            return
        }
        if CommandLine.arguments.contains("--snapshot") { take(Self.read()); then?(); return }
        queue.async { let rows = Self.read(); DispatchQueue.main.async { self.take(rows); then?() } }
    }

    /// Makes the saved list equal to `new`, against what is stored at that moment. `done` gets the first complaint, or nil.
    func save(_ new: [Lean], library tried: [WhenRule]? = nil, _ done: @escaping (String?) -> Void) {
        let seen = leans
        guard new.count <= 20, new.allSatisfy({ $0.rules.count <= 16 && $0.rules.allSatisfy { $0.when.valid } }) else {
            done("Check your hours, reset offsets and row count.")
            return
        }
        if let board {
            let doc = WhenDocument(revision:revision,rows:new.map(WhenDocument.Entry.init),library:tried ?? library,
                                   legacy_stamp:(board as? EngineBoard)?.stamp)
            queue.async {
                let result = Result { try board.save(doc) }
                var latest: WhenDocument?
                if case .failure(let error as EngineBoard.Refusal) = result, error.stale { latest = try? board.load() }
                DispatchQueue.main.async {
                    guard case .success(let saved) = result else {
                        // someone else changed them: their change is shown, the draft is laid over it, and Apply works again
                        if let latest { self.receive(latest); done("Changed elsewhere. Now shown here. Apply again.") }
                        else if case .failure(let error as EngineBoard.Refusal) = result { done(error.message) }
                        else { done("Could not save rules. Reload and check your changes.") }
                        return
                    }
                    if Drafts.shared.leans == new { Drafts.shared.leans = nil }
                    if Drafts.shared.library == saved.library { Drafts.shared.library = nil }
                    self.receive(saved)
                    done(nil)
                }
            }
            return
        }
        guard tried == nil, !new.contains(where:{ !$0.rules.isEmpty || $0.pause != nil }) else {
            done("Rule storage unavailable. Your changes are still here.")
            return
        }
        queue.async {
            var complaint: String?
            if Self.read() != seen { complaint = "Someone else changed the leans. They are shown now; apply again." }
            else {
                for c in Lean.commands(from: seen, to: new) {
                    let r = Self.run(c)
                    if !r.ok { complaint = plainErrorText(r.err, fallback: "Could not save this lean."); break }
                }
            }
            let rows = Self.read()
            DispatchQueue.main.async { self.take(rows); done(complaint) }
        }
    }
}

// ── The last week of handed-over work ───────────────────────────────────────

/// How many sub-agents ran on each model, day by day, oldest first.
struct HandedOver: Equatable {
    static let models = ["fable", "opus", "sonnet", "haiku"]
    let days: [Date]
    let counts: [String: [Int]]

    func total(_ m: String) -> Int { counts[m]?.reduce(0, +) ?? 0 }
    var top: Int { max(1, counts.values.flatMap { $0 }.max() ?? 1) }

    static let path = NSHomeDirectory() + "/.claude/telemetry/sessions.jsonl"

    /// The file holds a row per session per day. The days end at the newest one in it, since it is counted up once a night.
    static func read(_ text: String) -> HandedOver? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        var by: [String: [String: Int]] = [:]
        for line in text.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let day = o["day"] as? String else { continue }
            let models = (o["subagents"] as? [String: Any])?["by_model"] as? [String: Int] ?? [:]
            by[day, default: [:]].merge(models, uniquingKeysWith: +)
        }
        guard let last = by.keys.max().flatMap(f.date) else { return nil }
        let days = (0..<7).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: last) }
        return HandedOver(days: days, counts: Dictionary(uniqueKeysWithValues: models.map { m in (m, days.map { by[f.string(from: $0)]?[m] ?? 0 }) }))
    }
}

final class HandedOverStore: ObservableObject {
    static let shared = HandedOverStore()
    @Published private(set) var value: HandedOver?
    #if WHEN_FIXTURES
    func demo(_ data:HandedOver?) { value = data }
    #endif
    private var at = Date.distantPast

    private static func load() -> HandedOver? { (try? String(contentsOfFile: HandedOver.path, encoding: .utf8)).flatMap(HandedOver.read) }

    func reload() {
        if CommandLine.arguments.contains("--snapshot") { value = Self.load(); return }
        guard Date().timeIntervalSince(at) > 600 else { return }
        at = Date()
        DispatchQueue.global(qos: .utility).async { let v = Self.load(); DispatchQueue.main.async { if let v, v != self.value { self.value = v } } }
    }
}

private extension Tone { func flat(_ s: ColorScheme) -> Color { Color(nsColor: s == .dark ? dark : light) } }

/// A line per model: a platform for each day as tall as the work handed to it, the week's total,
/// and an arrow where the owner leans.
private struct HandedOverBoard: View {
    let week: HandedOver
    let way: (String) -> String
    @State private var over: Int?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        KitCard(board: true) {
            VStack(spacing: 0) {
                ForEach(HandedOver.models, id: \.self) { m in
                    line(m)
                    KitRule()
                }
                HStack(spacing: sc(10)) {
                    Text("Sub-agents").frame(width: sc(58), alignment: .leading)
                    HStack(spacing: 0) {
                        ForEach(week.days.indices, id: \.self) { i in
                            Text(week.days[i].formatted(.dateTime.weekday(.narrow))).fontWeight(over == i ? .bold : .regular).frame(maxWidth: .infinity)
                        }
                    }
                    Text(over.map { week.days[$0].formatted(.dateTime.day().month(.abbreviated)) } ?? "7 days").frame(width: sc(74), alignment: .trailing)
                }
                .font(.sb(9.5)).foregroundStyle(look.faint.color)
                .padding(.horizontal, sc(12)).frame(height: sc(20))
            }
        }
    }

    private func line(_ m: String) -> some View {
        let counts = week.counts[m] ?? [], w = way(m)
        let ink = KitLean.tone(w, look, lineSpace)
        return HStack(spacing: sc(10)) {
            Text(m.capitalized).font(PT.label).frame(width: sc(58), alignment: .leading)
            GeometryReader { g in
                let col = g.size.width / CGFloat(max(counts.count, 1)), base = g.size.height - sc(7)
                ZStack(alignment: .topLeading) {
                    // the track the days stand along
                    Canvas { ctx, size in
                        let rail = look.trackRail.flat(scheme)
                        for x in stride(from: CGFloat(3), to: size.width, by: 8) {
                            ctx.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(look.trackSleeper.flat(scheme)))
                        }
                        for y in [CGFloat(1), size.height - 2] { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(rail)) }
                    }
                    .frame(height: sc(6)).offset(y: base)
                    ForEach(counts.indices, id: \.self) { i in
                        // by the square root, so one busy day does not flatten the rest
                        let h = counts[i] == 0 ? 0 : max(3, (base - 2) * CGFloat(sqrt(Double(counts[i]) / Double(week.top))))
                        RoundedRectangle(cornerRadius: 2).fill(ink.color.opacity(over == nil || over == i ? 0.9 : 0.4))
                            .frame(width: max(4, col - sc(9)), height: h)
                            .position(x: (CGFloat(i) + 0.5) * col, y: base - h / 2)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { p in
                    var at: Int?
                    if case .active(let l) = p, !counts.isEmpty { at = min(counts.count - 1, max(0, Int(l.x / col))) }
                    if over != at { over = at }
                }
            }
            HStack(spacing: sc(6)) {
                Image(systemName: w == "less" ? "arrow.down.right" : "arrow.up.right").font(.sbIcon(11, weight: .bold))
                    .foregroundStyle(ink.color).opacity(w == "usual" ? 0 : 1)
                    .help(w == "usual" ? "" : "Agents hear \(w)")
                Text("\(over.flatMap { counts.indices.contains($0) ? counts[$0] : nil } ?? week.total(m))").font(PT.figure(18))
                    .contentTransition(.numericText())
            }
            .frame(width: sc(74), alignment: .trailing)
        }
        .padding(.horizontal, sc(12)).frame(height: sc(38))
        .animation(Motion.fast, value: w).animation(Motion.fast, value: over)
    }
}

// ── The tab ─────────────────────────────────────────────────────────────────

struct AppetiteTab: View {
    @ObservedObject var policy: PolicyStore
    @ObservedObject private var drafts = Drafts.shared
    @ObservedObject private var store = LeansStore.shared
    @ObservedObject private var week = HandedOverStore.shared
    @State private var open: String? = UsageTabView.startExpanded ? "Fable" : nil
    @State private var adding = false
    @State private var newName = ""
    @FocusState private var typing: Bool
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    private struct Offer { let about: String, name: String, icon: String }
    private static let work = [Offer(about: "handing work to sub-agents", name: "Handing work over", icon: "arrow.triangle.branch"),
                               Offer(about: "several sub-agents at once", name: "Several at once", icon: "square.stack.3d.up"),
                               Offer(about: "second reviews of finished work", name: "Second reviews", icon: "text.magnifyingglass")]
    private static let claude = [("Fable", "book"), ("Opus", "music.quarternote.3"), ("Sonnet", "text.quote"), ("Haiku", "leaf")].map { Offer(about: $0.0, name: $0.0, icon: $0.1) }
    private static let others = [Offer(about: "Codex", name: "Codex", icon: "terminal"), Offer(about: "Codex astra", name: "Codex astra", icon: "terminal.fill"),
                                 Offer(about: "Gemini", name: "Gemini", icon: "diamond"), Offer(about: "local models", name: "Local models", icon: "desktopcomputer")]
    static func destination(_ about:String) -> (name:String,section:String) {
        for (section,offers) in [("How they work",work),("Claude models",claude),("Other models",others)] {
            if let offer = offers.first(where:{ $0.about.lowercased() == about.lowercased() }) { return (offer.name,section) }
        }
        return (about,"Yours")
    }
    private static let offered = Set((work + claude + others).map { $0.about.lowercased() })

    private var leans: [Lean] { drafts.leans ?? store.leans }
    private func lean(_ about: String) -> Lean { leans.first { $0.id == about.lowercased() } ?? Lean(about: about) }

    private func edit(_ about: String, _ change: (inout Lean) -> Void) {
        var all = leans, l = lean(about)
        change(&l)
        if let i = all.firstIndex(where: { $0.id == l.id }) { all[i] = l } else { all.append(l) }
        all.removeAll { $0.isPlain && Self.offered.contains($0.id) }
        put(all)
    }
    private func put(_ all: [Lean]) { drafts.leans = all == store.leans ? nil : all }

    private func resolved(_ l:Lean) -> Lean {
        guard !l.rules.isEmpty || (store.board != nil && l.when != .always) else { return l }
        var value = l
        value.way = store.engine.preview(l.plan,at:policy.now).first?.answer.value ?? l.plan.base
        return value
    }

    var body: some View {
        KitBoardPage {
            if let w = week.value {
                let ways = HandedOver.models.map { resolved(lean($0)).way }
                KitStill(shows: [w.days.description, w.counts.description] + ways) {
                    HandedOverBoard(week: w, way: { m in HandedOver.models.firstIndex(of: m).map { ways[$0] } ?? "usual" })
                }.equatable()
            }
        } rows: {
            if let f = store.failure { ReadingStatus(state: .failed(f), retry: { store.reload() }).padding(.horizontal, 4) }
            else if !store.known { ReadingStatus(state: .loading).padding(.horizontal, 4) }
            if store.known || drafts.leans != nil {
                heard
                group("How they work", "person.2", Self.work, defaults: true)
                group("Claude models", "sparkles", Self.claude)
                group("Other models", "cpu", Self.others)
                yours
            }
        }
        #if !WHEN_FIXTURES
        .onAppear { store.reload(); week.reload() }
        .onChange(of:policy.now) { _,_ in if store.board != nil { store.reload() } }
        #endif
        .onReceive(Reveal.shared.$key) { key in
            if let key, key.hasPrefix("preset-") {
                FoldMemory.shared.reveal("appetite::Claude models")
                open = "Fable"
            }
        }
    }

    /// What every session is told, one line per lean.
    private var heard: some View {
        let on = leans.map(resolved).filter { $0.way != "usual" }
        let less = on.filter { $0.way == "less" }, more = on.filter { $0.way == "more" }
        let words = on.isEmpty ? "Agents choose as usual"
            : "Agents hear " + [less.isEmpty ? nil : "\(less.count) less", more.isEmpty ? nil : "\(more.count) more"].compactMap { $0 }.joined(separator: ", ")
        return KitAside(icon: "ear", words: words, lines: (less + more).map {
            .init(lamp: $0.way == "less" ? .caution : .clear, name: "\($0.way.capitalized) \($0.about)", detail: $0.subtitle)
        }, key: "appetite-heard")
    }

    private func group(_ title: String, _ icon: String, _ offers: [Offer], defaults: Bool = false) -> some View {
        let moved = offers.compactMap { o -> String? in
            let w = resolved(lean(o.about)).way
            return w == "usual" ? nil : w+" "+o.name
        }
        return KitFoldSection(title: title, icon: icon, words: moved.isEmpty ? "as usual" : moved.joined(separator: ", ")) {
            KitCard {
                VStack(spacing: 0) {
                    ForEach(Array(offers.enumerated()), id: \.element.about) { i, o in
                        if i > 0 { KitRule() }
                        // a three-way control is slow to draw, so each row takes its own turn
                        InTurn(rows: 5) { row(o.about, o.name, o.icon) }
                    }
                    if defaults {
                        if let m = policy.everywhere.first(where: { $0.key == "ops.subagent_model" }) { KitRule(); RuledRow(item: m, policy: policy, mark: .symbol("person"), draft: "Usual sub-agent") }
                        if let w = policy.everywhere.first(where: { $0.key == "ops.workflow_size" }) { KitRule(); RuledRow(item: w, policy: policy, mark: .symbol("person.3"), draft: "Biggest team") }
                    }
                }
                .foldMotion(offers.map { open == $0.about })
            }
        }
    }

    private var yours: some View {
        let mine = leans.filter { !Self.offered.contains($0.id) }
        return KitFoldSection(title: "Yours", icon: "pencil", count: mine.isEmpty ? nil : mine.count, trailing: {
            Button { withAnimation(Motion.slow) { adding.toggle() }; if adding { typing = true } } label: { Label("Add", systemImage: "plus").font(PT.caption) }
                .buttonStyle(.borderless)
                .keyRow("appetite-add", RowKeyActions(primary: { adding = true; typing = true }))
        }) {
            let removed = store.leans.filter { item in !Self.offered.contains(item.id) && !mine.contains { $0.id == item.id } }
            if adding || !mine.isEmpty || !removed.isEmpty {
                KitCard {
                    VStack(spacing: 0) {
                        if adding {
                            HStack(spacing: sc(8)) {
                                TextField("What about?", text: $newName).textFieldStyle(.plain).font(PT.label).focused($typing).onSubmit(add)
                                Button("Add", action: add).buttonStyle(.borderless).font(PT.label)
                                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            .padding(.horizontal, sc(12)).frame(height: sc(34))
                        }
                        ForEach(removed) { item in
                            HStack {
                                Text(item.about).strikethrough()
                                Spacer()
                                Button("Undo removal") { drafts.restoreLean(item.id) }.buttonStyle(.borderless)
                            }.font(PT.caption).padding(sc(8)).id("removed-"+item.id)
                        }
                        ForEach(Array(mine.enumerated()), id: \.element.id) { i, l in
                            if i > 0 || adding { KitRule() }
                            row(l.about, l.about, "quote.opening", mine: true)
                        }
                    }
                    .foldMotion([adding] + mine.map { open == $0.about })
                }
            } else {
                Text("Anything else you want more or less of").font(PT.caption).foregroundStyle(look.faint.color).padding(.horizontal, sc(9))
            }
        }
    }

    private func add() {
        let name = String(newName.trimmingCharacters(in: .whitespaces).prefix(60))
        guard !name.isEmpty else { return }
        if !leans.contains(where: { $0.id == name.lowercased() }) { put(leans + [Lean(about: name, way: "more")]) }
        newName = ""
        withAnimation(Motion.slow) { adding = false; open = name }
    }

    // ── One row ──

    /// What a closed row draws from.
    private struct Shows: Equatable { let lean, was: Lean, answer: WhenAnswer?, subtitle: String? }

    func row(_ about: String, _ name: String, _ icon: String, mine: Bool = false, expanded: Bool = false) -> some View {
        let l = lean(about), on = expanded || open == about
        let answer = l.rules.isEmpty ? nil : store.engine.preview(l.plan,at:policy.now).first?.answer
        let was = store.leans.first { $0.id == l.id } ?? Lean(about: about)
        return KitStill(shows: Shows(lean: l, was: was, answer: answer, subtitle: l.subtitle), live: on) {
            rowBody(l, was, answer, on, about, name, icon, mine)
        }.equatable().id("lean-"+l.id)
    }

    private func rowBody(_ l: Lean, _ was: Lean, _ answer: WhenAnswer?, _ on: Bool, _ about: String, _ name: String, _ icon: String, _ mine: Bool) -> some View {
        let ways = ["less", "usual", "more"]
        let toggle = { withAnimation(Motion.slow) { open = open == about ? nil : about } }
        let changed = l != was
        let keys = RowKeyActions(primary: toggle, step: { by in
            edit(about) { $0.way = ways[min(2, max(0, (ways.firstIndex(of: $0.way) ?? 1) + by))] }
        }, isOpen: { open == about }, setOpen: { want in withAnimation(Motion.slow) { open = want ? about : nil } })
        return VStack(spacing: 0) {
            let said = answer.flatMap { a -> WhenSaying? in
                let s = WhenSaying(why: l.plan.why(a, at: policy.now), next: a.next) { l.plan.holding(a, store.engine, at: policy.now) }
                return s.words.isEmpty ? nil : s
            }
            KitRow(key: "lean-" + l.id, keys: keys,
                   mark: .symbol(icon),
                   name: name, detail: said == nil ? l.subtitle : nil, detailLines: 2,
                   control: {
                       KitLean(key:l.id,title:name,now:answer.map(\.value),value:Binding(get:{lean(about).way},set:{ w in edit(about) { $0.way = w } }))
                   })
                .controlWidth(sw(KitLean.step) * 3)
                .slotMinWidth(0)
                .changedDot(changed ? "Not applied yet" : nil)
                .trailing(Button(action: toggle) {
                    Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold)).foregroundStyle(.secondary).opacity(on || !l.rules.isEmpty ? 1 : 0.4)
                        .rotationEffect(.degrees(on ? 90 : 0)).frame(width: sc(16), height: sc(24)).contentShape(Rectangle())
                }.buttonStyle(KitPressStyle()).accessibilityLabel(on ? "Close" : "Open"))
                .kitRowDecor(under: said.map { AnyView($0) })
            if on {
                KitRule()
                VStack(spacing: 0) { editor(l, about, mine) }.geometryGroup().transition(Motion.arrive)
            }
        }
    }

    private func kind(_ w: Lean.When) -> String {
        switch w { case .always: return "always"; case .above: return "above"; case .until: return "until" }
    }

    @ViewBuilder func editor(_ l: Lean, _ about: String, _ mine: Bool) -> some View {
        WhenControl(row:Binding(get:{lean(about).plan},set:{ next in edit(about) { $0.replace(next) } }),
                    key:"when-"+l.id,choices:WhenChoice.appetite,engine:store.engine,now:policy.now,
                    libraryOpen:WhenControl.startInLibrary || Reveal.shared.key?.hasPrefix("preset-") == true)
        if store.board == nil && !l.rules.isEmpty {
            Text("Preview only. Enable When to save rules.").font(PT.caption).foregroundStyle(.secondary)
        }
        if l.rules.isEmpty && store.board == nil {
        KitRow(key: "lean-when-" + l.id, mark: .symbol("clock"), name: "Applies", indent: true, control: {
            HStack(spacing: sc(6)) {
                KitChoice(title:"Applies",options:[("always","Always","infinity"),("above","Above","greaterthan"),("until","Until","clock")],
                           value: Binding(get: { kind(l.when) }, set: { w in
                               withAnimation(Motion.slow) {
                                   edit(about) { $0.when = w == "above" ? .above(meter: "week", pct: 80) : w == "until" ? .until(Date().addingTimeInterval(86400)) : .always }
                               }
                           }))
                if case .until(let d) = l.when {
                    WhenButton(title: "Applies until", presets: WhenPreset.long, initial: d, onPick: { t, _ in edit(about) { $0.when = .until(t) } }) {
                        Image(systemName: "calendar.badge.clock").font(.sbIcon(12)).foregroundStyle(.secondary)
                    }
                    .footerTip("Change the time")
                }
            }
        })
        .controlWidth(PT.control)
        if case .above(let m, let p) = l.when { above(l, about, m, p) }
        }
        KitRule()
        HStack(alignment: .firstTextBaseline, spacing: sc(8)) {
            KitWords(prompt: "In your words", value: Binding(get: { l.words }, set: { t in edit(about) { $0.words = String(t.prefix(240)) } }))
            if mine || !l.isPlain {
                Button(mine ? "Remove" : "Back to usual") { withAnimation(Motion.slow) { open = nil; put(leans.filter { $0.id != l.id }) } }
                    .buttonStyle(.borderless).font(PT.caption)
            }
        }
        .padding(.horizontal, sc(12)).padding(.vertical, sc(6))
    }

    private func above(_ l: Lean, _ about: String, _ meter: String, _ pct: Int) -> some View {
        func put(_ v: Int) { edit(about) { $0.when = .above(meter: meter, pct: min(95, max(10, v))) } }
        return KitRow(mark:.symbol("gauge.with.dots.needle.33percent"),
                      name:Lean.meters.first { $0.id == meter }?.name ?? meter,indent:true,control:{
                        FormDial(key:"lean-above-"+l.id,title:"Above",value:Binding(get:{Double(pct)},set:{put(Int(($0/5).rounded())*5)}),range:10...95,step:5,unit:"%",integral:true)
                      })
            .trailing(Menu {
                ForEach(Lean.meters, id: \.id) { k in Button(k.name) { edit(about) { $0.when = .above(meter: k.id, pct: pct) } } }
            } label: { Image(systemName: "gauge.with.dots.needle.33percent") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().footerTip("Which meter"))
    }
}

// ── Probe ───────────────────────────────────────────────────────────────────

/// Leans without a panel: how a changed list becomes commands, and how the week's count reads the file.
func probeAppetite() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool) { lines.append("\(ok ? "ok  " : "FAIL") \(name)") }
    let old = [Lean(json: ["id": "fable", "about": "Fable", "way": "less", "words": "", "when": [String: Any]()])!,
               Lean(json: ["id": "codex", "about": "Codex", "way": "more", "words": "", "when": ["meter": "week", "above": 80]])!]
    var reworded = old[0]
    reworded.words = "only for hard calls"
    check("an unchanged list writes nothing", Lean.commands(from: old, to: old).isEmpty)
    check("one removed, one reworded and one new make three commands",
          Lean.commands(from: old, to: [reworded, Lean(about: "Gemini", way: "more")])
              == [["remove", "codex"], ["set", "fable", "--words", "only for hard calls"], ["add", "Gemini", "more"]])
    let theirs = Lean(json: ["id": "gemini", "about": "Gemini", "way": "less", "words": "", "when": [String: Any]()])!
    check("a draft keeps what changed elsewhere", Lean.rebase([reworded, old[1]], from: old, onto: [old[0], theirs]) == [reworded, theirs])
    var always = old[1]
    always.when = .always
    check("taking a condition off says always", Lean.commands(from: [old[1]], to: [always]) == [["set", "codex", "--always"]])
    let week = HandedOver.read("""
    {"day": "2026-12-14", "subagents": {"by_model": {"sonnet": 3}}}
    {"day": "2026-12-15", "subagents": {"by_model": {"sonnet": 4, "opus": 1}}}
    {"day": "2026-12-15", "subagents": {"by_model": {"sonnet": 2}}}
    """)
    check("sessions of one day add up, newest day last", week?.counts["sonnet"] == [0, 0, 0, 0, 0, 3, 6] && week?.total("opus") == 1)

    final class Seen: ObservableObject { @Published var open = false; @Published var way = "usual"; @Published var saving = false }
    struct Row: View {
        @ObservedObject var seen: Seen
        var body: some View {
            KitRow(key: "probe-row", keys: RowKeyActions(isOpen: { seen.open }, setOpen: { seen.open = $0 }), name: "A row",
                   control: { KitLean(key: "probe", value: $seen.way).allowsHitTesting(!seen.saving) })
                .controlWidth(sw(KitLean.step) * 3).frame(width: 400)
        }
    }
    let seen = Seen(), size = NSSize(width: 400, height: 60)
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
    final class Host: NSHostingView<Row> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
    let host = Host(rootView: Row(seen: seen))
    window.contentView = host
    window.setContentSize(size)
    Front.show(window)
    func pump() { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
    func click(_ x: CGFloat) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: host.bounds.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
            pump()
        }
    }
    host.layoutSubtreeIfNeeded(); pump()
    click(60)
    check("a click on a row's name opens it", seen.open)
    click(60)
    check("and a second click closes it", !seen.open)
    // the control ends where the row's own trailing room starts
    let plus = 400 - KitCol.trail - KitCol.slot - KitCol.gap - sw(KitLean.step) / 2
    click(plus)
    check("a click on More sets it and leaves the row shut", seen.way == "more" && !seen.open)
    seen.saving = true
    pump()
    click(plus)
    check("nor does a click on a control that is still saving open the row", !seen.open)

    let tips = FooterTips(), row = UUID(), button = UUID()
    window.orderOut(nil)
    tips.enter(row, "Excludes Friday night")
    tips.enter(button, "Clone")
    let inner = tips.text
    tips.leave(button)
    check("a button's tip shows over its row's, and the row's comes back", inner == "Clone" && tips.text == "Excludes Friday night")
    check("every ready-made rule has its one fact, until the owner changes it", WhenLibrary.shipped.allSatisfy { rule in
        var changed = rule
        changed.when = WhenTerm(all: [WhenTerm(until: Date())])
        return WhenLibrary.fact(rule, rule) != nil && WhenLibrary.fact(rule, changed) == nil
    })
    let hours = WhenRule(id: "h", enabled: true, value: "less", when: WhenTerm(all: [WhenTerm(schedule: WhenSchedule(hours: ["09:00", "18:00"]))]))
    let meter = WhenRule(id: "m", enabled: true, value: "less", when: WhenTerm(all: [WhenTerm(meter: WhenMeter(lt: 70))]))
    let plan = WhenRow(base: "usual", rules: [hours, meter])
    check("hours are not said twice, a reading is said once",
          plan.why(WhenAnswer(value: "less", winner: "h", reason: "09:00 to 18:00"), at: Date()) == nil
              && plan.why(WhenAnswer(value: "usual", reason: "Default"), at: Date()) == nil
              && plan.why(WhenAnswer(value: "usual", reason: WhenAnswer.wait), at: Date()) == WhenAnswer.wait
              && plan.why(WhenAnswer(value: "less", winner: "m", reason: "Codex 40%"), at: Date()) == "Codex 40%")
    return lines
}

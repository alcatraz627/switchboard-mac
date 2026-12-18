import SwiftUI

// The panel edits a complete document. Only the batch worker interprets it.
struct PaceNumber: Codable, Equatable {
    var shape = "fixed"
    var op: String?
    var value: Double?
    var offset, fraction, fallback: Double?
    var text, basis: String?
    var points: [[Double]]?
    var start, rate_per_hour: Double?
    var step_minutes: Int?
    var easing: Ease?

    enum Ease: Codable, Equatable {
        case common(String), segments([String])
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { self = .common(s) }
            else { self = .segments(try c.decode([String].self)) }
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self { case .common(let s): try c.encode(s); case .segments(let a): try c.encode(a) }
        }
    }
    var summary: String {
        let unit = op == "add" ? " pt" : "%"
        if let value { return paceFigure(value)+unit }
        if let points, let a = points.first?.last, let b = points.last?.last { return paceFigure(a)+" → "+paceFigure(b)+unit }
        if let offset { return "Week " + (offset >= 0 ? "+" : "") + paceFigure(offset) }
        if let fraction { return paceFigure(100*fraction)+"% left" }
        if let rate_per_hour { return paceFigure(rate_per_hour)+" pt/h" }
        return "Formula"
    }
}

func paceFigure(_ n: Double) -> String {
    n.formatted(.number.precision(.fractionLength(0...2)))
}

struct PaceSlow: Codable, Equatable { var width, power: Double? }
struct PaceBase: Codable, Equatable {
    var aim = PaceNumber(value: 70)
    var slowdown = PaceSlow(width: 5, power: 1)
}
struct PaceBounds: Codable, Equatable { var min, max_exclusive: Double? }
struct PaceWhen: Codable, Equatable {
    var hours, weekdays, dates: [String]?
    var since_reset_hours, until_reset_hours, ahead_pp: PaceBounds?
    static let days = ["mon","tue","wed","thu","fri","sat","sun"]
    var hoursName: String? { hours?.joined(separator: " to ") }
    var summary: String {
        var words: [String] = []
        if let dates { words.append(dates[0] == dates[1] ? dates[0] : dates.joined(separator:"–")) }
        // hours on all seven days need no days said
        if let weekdays, weekdays.count < 7 || hours == nil {
            words.append(weekdays.count == 7 ? "Every day" : weekdays == Array(Self.days.prefix(5)) ? "Mon–Fri" : weekdays.map(\.capitalized).joined(separator:", "))
        }
        if let hours { words.append(hours.joined(separator:"–") + (hours[0] > hours[1] ? " next day" : "")) }
        for (range, title) in [(until_reset_hours,"h left"), (since_reset_hours,"h in"), (ahead_pp,"pt ahead")] {
            if let range {
                let a = range.min.map(paceFigure), b = range.max_exclusive.map(paceFigure)
                words.append((a ?? "Under ") + (a != nil && b != nil ? "–" : "") + (b ?? "+") + " " + title)
            }
        }
        return words.isEmpty ? "All day" : words.joined(separator:" · ")
    }
}
struct PaceBlend: Codable, Equatable {
    var in_minutes = 0.0, out_minutes = 0.0
    init(in_minutes:Double = 0, out_minutes:Double = 0) {
        self.in_minutes = in_minutes
        self.out_minutes = out_minutes
    }
    init(from decoder:Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        in_minutes = try c.decodeIfPresent(Double.self,forKey:.in_minutes) ?? 0
        out_minutes = try c.decodeIfPresent(Double.self,forKey:.out_minutes) ?? 0
    }
}
extension PacePlan {
    /// This schedule after an edit, each rule matched to the one it was.
    func edited(_ next: PacePlan) -> PacePlan {
        var out = next
        out.rules = next.rules?.map { rule in rules?.first { $0.id == rule.id }?.edited(rule) ?? rule }
        return out
    }
}

extension PaceRule {
    /// True while the rule is only called by its hours.
    var namedByHours: Bool { when.hoursName != nil && when.hoursName == name }
    /// A name the owner gives; none goes back to the hours.
    var ownName: String {
        get { namedByHours ? "" : name }
        set { name = newValue.isEmpty ? when.hoursName ?? newValue : newValue }
    }
    /// This rule after an edit, its name moved with the hours it is called by.
    func edited(_ next: PaceRule) -> PaceRule {
        guard namedByHours, next.name == name, let hours = next.when.hoursName else { return next }
        var out = next
        out.name = hours
        return out
    }
}

struct PaceRule: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name = "New rule"
    var enabled = true
    var when = PaceWhen()
    var aim: PaceNumber? = PaceNumber(op:"set", value:70)
    var slowdown: PaceSlow?
    var blend: PaceBlend?
    var effect: String {
        let prefix = enabled ? "" : "Off · "
        guard let aim else { return prefix+"Slowdown" }
        let action = ["set":"Aim","add":"Add","min":"At most","max":"At least"][aim.op ?? ""] ?? ""
        return prefix+action+" "+aim.summary
    }
}

struct LegacyPace: Codable, Equatable {
    var mode, blocks: String
    var aim, ramp, daily, from, to, day_aim: Int
}
struct PaceTimer: Codable, Equatable {
    var until: Double
    var then: Scalar
    enum Scalar: Codable, Equatable {
        case number(Int), word(String)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Int.self) { self = .number(n) }
            else { self = .word(try c.decode(String.self)) }
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self { case .number(let n): try c.encode(n); case .word(let w): try c.encode(w) }
        }
    }
}

struct PacePlan: Codable, Equatable {
    var name = "New schedule"
    var zone = TimeZone.current.identifier
    var mode: String? = "off"
    var aim_range: [Double]? = [1,100]
    var base: PaceBase? = PaceBase()
    var rules: [PaceRule]? = []
    var stop: Bool?
    var legacy: LegacyPace?
    var timers: [String:PaceTimer]?

    func copyForEditing() -> PacePlan {
        var copy = self
        copy.name += " copy"
        guard let old = legacy else { return copy }
        copy = PacePlan(name:copy.name, zone:zone, mode:old.mode == "overnight" ? "in_blocks" : old.mode)
        copy.base = PaceBase(aim:PaceNumber(value:Double(old.aim)), slowdown:PaceSlow(width:Double(old.ramp),power:1))
        var spans = PaceSpan.parse(old.blocks)
        if spans.isEmpty {
            spans = [PaceSpan(from:old.from,to:old.to,aim:old.aim)]
            if old.day_aim > 0 && old.from != old.to { spans.append(PaceSpan(from:old.to,to:old.from,aim:old.day_aim)) }
        }
        copy.rules = spans.sorted { $0.rank < $1.rank }.map { span in
            var when = PaceWhen()
            if span.from != span.to { when.hours = [PaceSpan.clock(span.from), PaceSpan.clock(span.to)] }
            if let day = span.when {
                if day == "wd" { when.weekdays = Array(PaceWhen.days.prefix(5)) }
                else { when.dates = [day, day] }
            }
            var aim = PaceNumber(op:"set",value:Double(span.aim))
            if let n = span.week { aim = PaceNumber(shape:"week", op:"set", offset:Double(n)) }
            if let n = span.end { aim = PaceNumber(shape:"line",op:"set",basis:"block",points:[[0,Double(span.aim)],[1,Double(n)]]) }
            return PaceRule(name:span.title,when:when,aim:aim,slowdown:PaceSlow(width:Double(min(30,span.ease ?? old.ramp))))
        }
        return copy
    }
}

struct PaceOverride: Codable, Equatable {
    var schedule: PacePlan
    var start_at, end_at: Double
}
struct PaceBank: Codable, Equatable {
    var version = 1, revision = 0
    var active: String
    var schedules: [String:PacePlan]
    var override: PaceOverride?
    var plan: PacePlan {
        get { schedules[active]! }
        set { schedules[active] = newValue }
    }
}
struct PaceLoad: Codable {
    var bank: PaceBank
    var token: String
    var warning: String?
    var previous: PaceBank?
}
struct PaceSample: Decodable {
    var at: Double
    var aim, start, limit, pct, saved: Double?
    var projected: Bool
}
struct PaceStep: Decodable {
    var id, name: String
    var before, candidate, weight, after: Double
    var first, last: Double?
}
struct PaceReading: Decodable {
    var at, start, aim: Double
    var limit, pressure, pct: Double?
    var active: Bool
    var name, zone, mode: String
    var trace: [PaceStep]
    var warnings: [String]
}
struct PaceStream: Codable, Identifiable {
    var reset: Double
    var rows: [[Double]]
    var id: Double { reset }
}
struct PaceHistory: Decodable {
    var first, stop, left: Double?
    var gaps: Int
    var last, unused: Double
}
struct PaceOutput: Decodable {
    let identity = UUID()
    var points: [PaceSample]
    var current: PaceReading
    var reset, now, lo, hi: Double
    var assumed: Bool
    var age: Double?
    var errors: [String]
    var history: [PaceHistory]?
}
struct PaceRequest: Encodable {
    var bank: PaceBank
    var saved: PaceBank?
    var cursor, trial, from, to, reset: Double?
    var now, rate: Double?
    var meter: [String:Double]?
    var rows: [[Double]]?
    var replay: Bool?
}

final class PaceStore: ObservableObject {
    static let shared = PaceStore()
    @Published var saved: PaceLoad?
    @Published var bank = PaceBank(active:"new", schedules:["new":PacePlan()])
    @Published var output: PaceOutput?
    @Published var error: String?
    @Published var open: String?
    @Published var zoom = "Week"
    @Published var days = 3
    @Published var trial: Double?
    @Published var until: Date?
    @Published var streams: [PaceStream]?
    /// The past week being replayed and what came of it, drawn under Past weeks and never on the main chart.
    @Published var replay: PaceStream?
    @Published var replayed: PaceOutput?
    @Published var replayError: String?
    private var replayTicket = 0
    /// What an answer was worked out from, to tell whether it still answers the page.
    struct Asked: Equatable { let bank: PaceBank, saved: PaceBank?, until: Date?, comparing: Bool; var cursor, trial: Double? }
    private var replayOf: Asked?, wideOf: Asked?
    private var asked: Asked { Asked(bank:bank,saved:saved?.bank,until:until,comparing:comparing) }
    private var askedAt: Asked { var a = asked; a.cursor = cursor; a.trial = trial; return a }
    func keep(_ out: PaceOutput, for a: Asked? = nil) { wide = out; wideOf = a ?? askedAt }
    /// The last whole week drawn, while nothing it was worked out from has changed.
    var known: PaceOutput? { wideOf == askedAt ? wide : nil }
    /// The past weeks could not be read; the list says so and can be asked again.
    @Published var streamsFailed = false
    private var streamsAt = Date.distantPast, readingStreams = false
    /// The last whole week drawn, so a change of range shows at once while the engine works out the finer one.
    private var wide: PaceOutput?
    @Published var cursor: Double?
    @Published var busy = false
    @Published var comparing = true
    var fixture: PaceRequest?
    private var generation = 0
    var revealAt: Double?
    let grip = PaceGrip()
    private var formatters: [String:DateFormatter] = [:]
    private var refreshed = Date.distantPast
    private var origin = TimeZone.current.identifier
    private let worker = DispatchQueue(label:"switchboard.pace", qos:.userInitiated)
    var draft: Bool { saved != nil && (saved?.bank != bank || until != nil) }
    var zone: TimeZone { TimeZone(identifier:bank.plan.zone) ?? .current }
    var calendar: Calendar {
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = zone
        return cal
    }
    func label(_ t: Double, _ format: String) -> String {
        let key = zone.identifier+format
        if let f = formatters[key] { return f.string(from:Date(timeIntervalSince1970:t)) }
        let f = DateFormatter()
        f.timeZone = zone
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = format
        formatters[key] = f
        return f.string(from:Date(timeIntervalSince1970:t))
    }
    func resetLoad() { refreshed = .distantPast; refresh(now:Date()) }
    func refresh(now: Date) {
        guard fixture == nil, now.timeIntervalSince(refreshed) >= 60, !busy else { return }
        refreshed = now
        if draft { preview(); return }
        generation += 1
        let ticket = generation, place = TimeZone.current.identifier
        worker.async {
            let r = PolicyCLI.run(["get","ops.weekpace_schedule",place])
            let value = try? JSONDecoder().decode(PaceLoad.self, from:Data(r.out.utf8))
            DispatchQueue.main.async {
                guard self.generation == ticket else { return }
                guard let value else { self.error = "Preview unavailable. "+r.err; return }
                self.origin = place
                self.saved = value
                self.bank = value.bank
                self.preview()
            }
        }
    }
    func reset() {
        guard let saved else { return }
        bank = saved.bank
        open = nil
        until = nil
        refreshed = .distantPast
        if fixture == nil { refresh(now:Date()) } else { preview() }
        Drafts.shared.scheduleChanged = false
        Drafts.shared.scheduleReady = false
    }
    func edit(_ change: (inout PacePlan) -> Void) {
        var plan = bank.plan
        change(&plan)
        bank.plan = bank.plan.edited(plan)
        preview()
    }
    func select(_ plan: PacePlan) {
        let id = UUID().uuidString
        bank.schedules[id] = plan
        bank.active = id
        open = nil
        preview()
    }
    func undo() {
        guard let previous = saved?.previous else { return }
        let rev = bank.revision
        bank = previous
        bank.revision = rev
        if (bank.override?.end_at ?? 0) <= Date().timeIntervalSince1970 { bank.override = nil }
        until = nil
        open = nil
        preview()
    }
    var proposal: PaceBank {
        guard let until, var base = saved?.bank else { return bank }
        base.override = PaceOverride(schedule:bank.plan, start_at:Date().timeIntervalSince1970, end_at:until.timeIntervalSince1970)
        return base
    }
    func request() -> PaceRequest {
        var q = fixture ?? PaceRequest(bank:bank)
        q.bank = proposal
        if comparing && draft { q.saved = saved?.bank }
        q.cursor = cursor
        q.trial = trial
        if zoom != "Week" {
            let start = calendar.startOfDay(for:Date(timeIntervalSince1970:cursor ?? q.now ?? Date().timeIntervalSince1970))
            q.from = start.timeIntervalSince1970
            q.to = calendar.date(byAdding:.day,value:zoom == "Day" ? 1 : days,to:start)?.timeIntervalSince1970
        }
        return q
    }
    /// The part of an output between two times, or nil when it does not cover them.
    static func cut(_ out: PaceOutput, _ lo: Double, _ hi: Double) -> PaceOutput? {
        guard lo >= out.lo, hi <= out.hi, hi > lo else { return nil }
        var part = out
        part.lo = lo; part.hi = hi
        part.points = out.points.filter { $0.at >= lo && $0.at <= hi }
        return part.points.count > 1 ? part : nil
    }
    /// Changes how much of the week is drawn: the part already known now, the finer one when it is worked out.
    func show(_ range: String, days n: Int? = nil) {
        zoom = range
        if let n { days = n }
        let q = request()
        if let wide = known { output = range == "Week" ? wide : q.from.flatMap { a in q.to.flatMap { Self.cut(wide, a, $0) } } ?? output }
        // a dial turns through several counts, so it waits for the last one
        preview(after:n == nil ? 0 : 0.09)
    }
    private var replayOfWeek: Double?
    func play(_ week: PaceStream?) {
        replayTicket += 1
        replay = week; replayError = nil
        guard let week else { replayed = nil; return }
        if week.reset != replayOfWeek { replayed = nil }
        replayOfWeek = week.reset; replayOf = asked
        let ticket = replayTicket
        var q = PaceRequest(bank:proposal)
        if comparing && draft { q.saved = saved?.bank }
        q.cursor = week.rows.first?.first
        q.rows = week.rows; q.reset = week.reset; q.replay = true
        worker.async {
            let result = Result { try Self.run("pace-batch",JSONEncoder().encode(q)) }
            DispatchQueue.main.async {
                guard self.replayTicket == ticket else { return }
                switch result {
                case .success(let out): self.replayed = out; self.replayError = out.errors.first
                case .failure(let e): self.replayed = nil; self.replayError = e.localizedDescription
                }
            }
        }
    }
    static func run(_ command: String, _ input: Data) throws -> PaceOutput {
        let r = PolicyCLI.run([command], timeout:30, input:input)
        guard r.code == 0 else { throw NSError(domain:"Pace",code:Int(r.code),userInfo:[NSLocalizedDescriptionKey:r.err.isEmpty ? "Preview unavailable" : r.err]) }
        return try JSONDecoder().decode(PaceOutput.self, from:Data(r.out.utf8))
    }
    private var lastDraft:PaceBank?
    private var lastUntil:Date?
    private var recentLines = [String]()
    func preview(after delay: Double = 0.09) {
        if lastDraft != (draft ? bank : nil) || lastUntil != until {
            let changes = draft ? pendingChanges() : []
            for item in changes where !recentLines.contains(item.line) {
                Drafts.shared.touched("pace-"+item.name)
            }
            recentLines = changes.map(\.line)
            lastDraft = draft ? bank : nil
            lastUntil = until
        }
        generation += 1
        let ticket = generation, q = request(), of = askedAt
        if Drafts.shared.scheduleChanged != draft { Drafts.shared.scheduleChanged = draft }
        if Drafts.shared.temporarySchedule != (until != nil) { Drafts.shared.temporarySchedule = until != nil }
        if Drafts.shared.scheduleReady { Drafts.shared.scheduleReady = false }
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) {
            guard self.generation == ticket else { return }
            self.worker.async {
                let result = Result { try Self.run("pace-batch",JSONEncoder().encode(q)) }
                DispatchQueue.main.async {
                    guard self.generation == ticket else { return }
                    switch result {
                    case .success(let out):
                        self.output = out
                        if q.from == nil { self.keep(out,for:of) }
                        if let w = self.replay, self.fixture == nil, self.replayOf != self.asked { self.play(w) }
                        if self.revealAt == out.current.at, let step = out.current.trace.last(where:{ !$0.id.isEmpty }) {
                            self.open = step.id
                            FoldMemory.shared.reveal("pace::Rules")
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { Reveal.shared.show("pace-"+step.id) }
                        }
                        self.revealAt = nil
                        self.error = out.errors.first
                        Drafts.shared.scheduleReady = out.errors.isEmpty
                    case .failure(let e): self.error = e.localizedDescription
                    }
                }
            }
        }
    }
    func apply(_ done: @escaping (String?) -> Void) {
        struct Write: Encodable { let zone, token: String; let bank: PaceBank }
        guard let saved, !busy, Drafts.shared.scheduleReady else { done("Wait for the preview."); return }
        let doc = proposal
        if let until, until <= Date() { done("Choose a later end time."); return }
        let message = Write(zone:origin,token:saved.token,bank:doc)
        busy = true
        worker.async {
            guard let data = try? JSONEncoder().encode(message) else {
                DispatchQueue.main.async { self.busy = false; done("Check schedule values.") }
                return
            }
            let r = PolicyCLI.run(["pace-apply"], input:data)
            let reply = r.code == 0 ? PolicyCLI.run(["get","ops.weekpace_schedule",message.zone]).out : ""
            let value = try? JSONDecoder().decode(PaceLoad.self,from:Data(reply.utf8))
            DispatchQueue.main.async {
                self.busy = false
                guard let value else { done(r.code == 0 ? "Saved. Reload Pace." : r.err); return }
                self.saved = value
                self.bank = value.bank
                self.until = nil
                self.preview()
                done(nil)
            }
        }
    }
    func loadStreams() {
        guard fixture == nil, !readingStreams, streams == nil || Date().timeIntervalSince(streamsAt) > 600 else { return }
        readingStreams = true; streamsFailed = false
        // off the preview's own queue, so a slow read never holds the chart
        DispatchQueue.global(qos:.utility).async {
            let r = PolicyCLI.run(["pace-replay"],timeout:60)
            let list = try? JSONDecoder().decode([PaceStream].self,from:Data(r.out.utf8))
            DispatchQueue.main.async {
                self.readingStreams = false
                guard let list else { self.streamsFailed = self.streams == nil; return }
                self.streamsAt = Date()
                // the week still running is the chart at the top, not a past one
                self.streams = list.filter { $0.reset <= Date().timeIntervalSince1970 }
            }
        }
    }
}

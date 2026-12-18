import Foundation

/// The reading and reset belong to the same limit.
struct WhenReading: Codable, Equatable {
    var percent: Double?
    var reset: Date?
    var start: Date?
    static let meters = [
        ("claude.week","Claude week"), ("claude.five_hour","Claude 5h"),
        ("claude.week.fable","Fable week"), ("codex.week","Codex week"),
        ("codex.five_hour","Codex 5h"), ("codex.week.astra","Astra week")
    ]
    static func title(_ id: String) -> String { meters.first { $0.0 == id }?.1 ?? "Unknown meter" }
}

func whenTime(_ date: Date, day: Bool = true) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier:"en_US_POSIX")
    f.dateFormat = day ? "EEE HH:mm" : "HH:mm"
    return f.string(from:date)
}

struct WhenPause: Equatable, Codable {
    var until: Date
    var reset: String?
}

struct WhenMeter: Hashable, Codable {
    var id = "codex.week"
    var lt: Int?
    var gte: Int?
    var gt: Int?
    var truncate: Bool?
    var lte: Int?
    var number: Int {
        get { lt ?? lte ?? gte ?? gt ?? 0 }
        set { if gt != nil { gt = newValue } else if lt != nil { lt = newValue } else if lte != nil { lte = newValue } else { gte = newValue } }
    }
    /// Whether it holds under its number and not over it.
    var below: Bool { lt != nil || lte != nil }
    var sign: String { lt != nil ? "<" : lte != nil ? "≤" : gt != nil ? ">" : "≥" }
    func holds(_ percent: Double) -> Bool {
        let p = truncate == true ? percent.rounded(.towardZero) : percent, n = Double(number)
        return lt != nil ? p < n : lte != nil ? p <= n : gt != nil ? p > n : p >= n
    }
    var label: String { WhenReading.title(id) + " " + sign + " \(number)%" }
}

struct WhenReset: Hashable, Codable {
    var id = "codex.week"
    var edge = "end"
    var offset_s = 0
    var test = "before"
    // A saved deadline belongs to one occurrence. A repeating comparison has none.
    var bound: Date?
    /// Counted from when the window opened, and not back from when it resets.
    var fromStart: Bool { bound == nil && (edge == "start" || offset_s > 0) }
    /// The same test on another limit, whose window may be too short for the time asked for. A single reset stays where
    /// it is when the other limit has none to name yet, since without one it would come round every time.
    func on(_ id: String, _ readings: [String:WhenReading]) -> WhenReset {
        if bound != nil, readings[id]?.reset == nil { return self }
        var next = self
        let most = (id.contains("five_hour") ? 285 : 10065)*60
        next.id = id
        next.offset_s = max(-most,min(most,offset_s))
        if bound != nil { next.bound = readings[id]?.reset }
        return next
    }
    var label: String {
        let minutes = abs(offset_s)/60
        if test == "before", offset_s < 0, bound == nil {
            let days = minutes/1440, hours = minutes/60%24, rest = minutes%60
            let duration = (days > 0 ? "\(days)d" : "")+(hours > 0 ? "\(hours)h" : "")+(rest > 0 ? "\(rest)m" : "")
            return WhenReading.title(id)+" reset > "+duration+" away"
        }
        let distance = minutes % 60 == 0 ? "\(minutes/60)h" : "\(minutes)m"
        let shift = minutes == 0 ? "" : distance + (offset_s < 0 ? " before " : " after ")
        return (test == "before" ? "Until " : "From ") + shift + WhenReading.title(id) + " reset"
    }
}

struct WhenSchedule: Hashable, Codable {
    var zone = TimeZone.current.identifier
    var all_day: Bool?
    var hours, weekdays, dates: [String]?
    var pace: PaceWhen {
        get { PaceWhen(hours:hours,weekdays:weekdays,dates:dates) }
        set {
            hours = newValue.hours
            weekdays = newValue.weekdays
            dates = newValue.dates
            all_day = hours == nil ? true : nil
        }
    }
    func minute(_ i:Int) -> Int? {
        guard let hours, hours.count == 2 else { return nil }
        let parts = hours[i].split(separator:":",omittingEmptySubsequences:false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }),
              let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return 60*h+m
    }
    var valid: Bool {
        if let dates, dates.count != 2 || dates[0] > dates[1] { return false }
        if weekdays?.isEmpty == true { return false }
        return hours == nil || (minute(0) != nil && minute(1) != nil && minute(0) != minute(1))
    }

    /// Include yesterday so that a night shift belongs to the day it started.
    func intervals(_ now:Date) -> [DateInterval] {
        guard valid, let tz = TimeZone(identifier:zone) else { return [] }
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = tz
        let midnight = cal.startOfDay(for:now)
        let start = minute(0) ?? 0, end = minute(1) ?? 1440
        return (-1...7).compactMap { n in
            guard let date = cal.date(byAdding:.day,value:n,to:midnight) else { return nil }
            let c = cal.dateComponents([.year,.month,.day,.weekday],from:date)
            if let weekdays, !weekdays.contains(PaceWhen.days[(c.weekday!+5)%7]) { return nil }
            let key = String(format:"%04d-%02d-%02d",c.year!,c.month!,c.day!)
            if let dates, key < dates[0] || key > dates[1] { return nil }
            func point(_ m:Int) -> Date? {
                guard let day = cal.date(byAdding:.day,value:m/1440,to:date) else { return nil }
                return cal.date(bySettingHour:m/60%24,minute:m%60,second:0,of:day,matchingPolicy:.nextTime,repeatedTimePolicy:.first)
            }
            guard let a = point(start), let b = point(end <= start ? end+1440 : end), a < b else { return nil }
            return DateInterval(start:a,end:b)
        }
    }
}

/// A Claude account this Mac has been signed in to: its organization, and the email that names it.
struct WhenSignedIn: Equatable, Codable { var id, name: String }

/// The Claude account this Mac is signed in to, or any but that one.
struct WhenAccount: Hashable, Codable {
    var match: String?
    var except: String?
    var name: String?
    private enum CodingKeys: String, CodingKey { case match = "is", except = "not", name }
    var id: String { match ?? except ?? "" }
    func fits(_ id: String) -> Bool { match.map { $0 == id } ?? (except != id) }
    var label: String { (except == nil ? "Signed in as " : "Not signed in as ") + (Self.short[id] ?? name ?? "one account") }
    /// The short names the owner gave accounts in Settings, by id. A rule keeps the email it was saved with.
    static var short: [String: String] = [:]
}

struct WhenTerm: Hashable, Codable {
    var account: WhenAccount?
    var meter: WhenMeter?
    var reset: WhenReset?
    var schedule: WhenSchedule?
    var until: Date?
    var all, any: [WhenTerm]?

    var children: [WhenTerm] {
        get { all ?? any ?? [] }
        set { if any != nil { any = newValue } else { all = newValue } }
    }
    var join: String { any == nil ? "and" : "or" }
    mutating func flip() { swap(&all,&any) }
    var leaves: [WhenTerm] { children.isEmpty ? [self] : children.flatMap(\.leaves) }
    var end: Date? { until ?? reset.flatMap { r in r.bound?.addingTimeInterval(Double(r.offset_s)) } }
    var label: String {
        if let a = account { return a.label }
        if let m = meter { return m.label }
        if let r = reset { return r.label }
        if let s = schedule {
            if s.hours == nil && s.dates == nil, let days = s.weekdays, days.count == 6,
               let missing = PaceWhen.days.first(where:{ !days.contains($0) }) { return "not "+missing.capitalized }
            return s.pace.summary
        }
        if let t = until { return "Until "+whenTime(t) }
        return children.isEmpty ? "Always" : children.map { $0.children.isEmpty ? $0.label : "("+$0.label+")" }.joined(separator:" "+join+" ")
    }
    var valid: Bool {
        if let s = schedule { return s.valid }
        if let r = reset {
            return r.bound != nil || (r.offset_s <= 0 || r.test == "from")
        }
        return children.allSatisfy(\.valid)
    }
    mutating func change(_ path:[Int], _ body:(inout WhenTerm)->Void) {
        guard let i = path.first else { body(&self); return }
        guard children.indices.contains(i) else { return }
        children[i].change(Array(path.dropFirst()),body)
    }
    mutating func remove(_ path:[Int]) {
        guard let i = path.first, children.indices.contains(i) else { return }
        if path.count == 1 { children.remove(at:i) }
        else {
            children[i].remove(Array(path.dropFirst()))
            if children[i].children.isEmpty { children.remove(at:i) }
        }
    }
}

struct WhenRule: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String?
    var enabled = false
    var value: String
    var when: WhenTerm
    var snooze: WhenPause?
    var ended_at: Date?
    var preset: String?

    func ended(_ now:Date) -> Date? {
        ended_at ?? when.leaves.compactMap(\.end).filter { $0 <= now }.min()
    }
    mutating func setEnabled(_ on:Bool, at now:Date, readings:[String:WhenReading]) -> Bool {
        guard on else { enabled = false; return true }
        var copy = when
        func renew(_ term:inout WhenTerm) -> Bool {
            if let end = term.end, end <= now {
                guard let r = term.reset, let reset = readings[r.id]?.reset,
                      reset.addingTimeInterval(Double(r.offset_s)) > now else { return false }
                term.reset?.bound = reset
            }
            for i in term.children.indices where !renew(&term.children[i]) { return false }
            return true
        }
        guard renew(&copy) else { enabled = false; return false }
        when = copy
        ended_at = nil
        enabled = true
        return true
    }
}

struct WhenRow: Codable, Equatable {
    var base: String
    var rules = [WhenRule]()
    var snooze: WhenPause?

    mutating func move(_ id:String, by distance:Int) {
        guard let i = rules.firstIndex(where:{ $0.id == id }) else { return }
        let to = min(rules.count-1,max(0,i+distance))
        let rule = rules.remove(at:i)
        rules.insert(rule,at:to)
    }
    /// Why an answer holds, where its times do not already say it: a reading, a reset, an account or a snooze.
    /// A rule made only of hours, and the usual setting, have nothing to add.
    func why(_ answer:WhenAnswer,at now:Date) -> String? {
        guard let id = answer.winner else { return answer.stale || answer.checking || (snooze?.until ?? .distantPast) > now ? answer.reason : nil }
        let rule = rules.first { $0.id == id }
        return rule?.when.leaves.allSatisfy { $0.schedule != nil || $0.until != nil } == true ? rule?.name : answer.reason
    }
    mutating func settle(at now:Date) {
        for i in rules.indices {
            if let end = rules[i].ended(now) {
                rules[i].enabled = false
                rules[i].ended_at = end
            }
        }
    }
}

struct WhenAnswer: Codable, Equatable {
    var value: String
    /// The value as its setting says it, where that is not one of the choices' own names.
    var said: String?
    var winner: String?
    var reason: String
    var next: Date?
    var stale = false
    /// Said while the engine is still working the answer out.
    static let wait = "Checking rules"
    var checking: Bool { reason == Self.wait }
    var text: String {
        [value.capitalized,reason,next.map { "until "+whenTime($0) }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" · ")
    }
}

struct WhenSlice: Equatable, Codable {
    var start, end: Date
    var answer: WhenAnswer
}

protocol WhenEngine {
    var readings: [String:WhenReading] { get }
    /// Who is signed in, and everyone a rule may name. Empty where rules do not ask about accounts.
    var account: WhenSignedIn? { get }
    var accounts: [WhenSignedIn] { get }
    func preview(_ row:WhenRow, at now:Date) -> [WhenSlice]
}
extension WhenEngine {
    var account: WhenSignedIn? { nil }
    var accounts: [WhenSignedIn] { [] }
}

/// A preview uses supplied readings only. Never infer fresh headroom after a reset.
struct WhenPreview: WhenEngine {
    var readings = [String:WhenReading]()
    var account: WhenSignedIn?
    func preview(_ row:WhenRow, at now:Date) -> [WhenSlice] {
        let horizon = Calendar.current.date(byAdding:.day,value:7,to:now)!
        var cuts: Set<Date> = [now,horizon]
        var spans = [(WhenSchedule,[DateInterval])]()
        func cut(_ time:Date?) { if let time, time > now, time < horizon { cuts.insert(time) } }
        cut(row.snooze?.until)
        for rule in row.rules where rule.enabled && rule.ended(now) == nil {
            cut(rule.snooze?.until)
            for term in rule.when.leaves {
                cut(term.end)
                if let s = term.schedule {
                    let intervals = s.intervals(now)
                    spans.append((s,intervals))
                    for i in intervals { cut(i.start); cut(i.end) }
                }
                if let id = term.meter?.id ?? term.reset?.id, let reading = readings[id] {
                    cut(reading.reset)
                    if let r = term.reset {
                        cut((r.fromStart ? reading.start : reading.reset)?.addingTimeInterval(Double(r.offset_s)))
                    }
                }
            }
        }
        func evaluate(_ t:Date) -> WhenAnswer {
            if let pause = row.snooze, t < pause.until { return WhenAnswer(value:row.base,reason:"Snoozed") }
            var missing = false
            func reason(_ term:WhenTerm) -> String? {
                if let a = term.account {
                    guard let account else { missing = true; return nil }
                    return a.fits(account.id) ? a.label : nil
                }
                if let m = term.meter {
                    guard let fact = readings[m.id], let p = fact.percent, fact.reset.map({ t < $0 }) ?? true else { missing = true; return nil }
                    guard m.holds(p) else { return nil }
                    return WhenReading.title(m.id)+" "+paceFigure(p)+"%"
                }
                if let r = term.reset {
                    if let end = term.end { return t < end ? WhenReading.title(r.id)+" reset" : nil }
                    guard let fact = readings[r.id], let end = fact.reset, t < end,
                          let edge = r.fromStart ? fact.start : fact.reset else { missing = true; return nil }
                    let date = edge.addingTimeInterval(Double(r.offset_s))
                    return (r.test == "before" ? t < date : t >= date) ? r.label : nil
                }
                if let s = term.schedule {
                    return spans.first(where:{ $0.0 == s })?.1.contains(where:{ $0.start <= t && t < $0.end }) == true ? s.pace.summary : nil
                }
                if let end = term.until { return t < end ? "Timed rule" : nil }
                let reasons = term.children.compactMap(reason)
                return term.all != nil && reasons.count != term.children.count ? nil : reasons.first
            }
            for rule in row.rules where rule.enabled && rule.ended(t) == nil && (rule.snooze?.until ?? .distantPast) <= t {
                if let why = reason(rule.when) { return WhenAnswer(value:rule.value,winner:rule.id,reason:why) }
            }
            return WhenAnswer(value:row.base,reason:missing ? "No reading" : "Default",stale:missing)
        }
        var result = [WhenSlice]()
        let sorted = cuts.sorted()
        for (a,b) in zip(sorted,sorted.dropFirst()) {
            let answer = evaluate(a)
            if result.last?.answer == answer { result[result.count-1].end = b }
            else { result.append(WhenSlice(start:a,end:b,answer:answer)) }
        }
        for i in result.indices where result[i].end < horizon { result[i].answer.next = result[i].end }
        return result
    }
}

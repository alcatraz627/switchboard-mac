import SwiftUI

struct WhenField: View {
    @Binding var term: WhenTerm
    let key: String
    let readings: [String:WhenReading]
    var accounts = [WhenSignedIn]()
    let now: Date
    /// Told which limit's reset was picked as the end, where the end is to follow that limit.
    var picked: ((String, Date) -> Void)?
    @Environment(\.look) var look
    @Environment(\.whenBars) private var bars
    @State private var resetOrigin:Double?

    var threshold:Binding<Double> {
        Binding(get:{Double(term.meter?.number ?? 0)},set:{term.meter?.number = Int($0)})
    }
    var minutes:Binding<Double> {
        Binding(get:{Double(term.reset?.offset_s ?? 0)/60},set:{term.reset?.offset_s = Int($0)*60})
    }
    /// Counted towards the reset, so plus always means earlier.
    var early:Binding<Double> {
        Binding(get:{-minutes.wrappedValue},set:{minutes.wrappedValue = -$0})
    }
    func comparison(_ kind:String) {
        guard var m = term.meter else { return }
        let number = m.number
        m.lt = kind == "lt" ? number : nil
        m.lte = kind == "lte" ? number : nil
        m.gt = kind == "gt" ? number : nil
        m.gte = kind == "gte" ? number : nil
        term.meter = m
    }
    var body: some View {
        VStack(alignment:.leading,spacing:sc(7)) {
            if let m = term.meter {
                HStack {
                    meter(m.id) { term.meter?.id = $0 }
                    FormDial(key:key,title:"Threshold",value:threshold,range:0...100,unit:"%",integral:true)
                    Spacer(minLength:0)
                }
                let fraction = Double(m.number)/100
                HStack(spacing:sc(4)) {
                    KitChoice(title:"Usage",options:[("lt","Below","lessthan"),("lte","At most","lessthanorequalto"),("gt","Above","greaterthan"),("gte","At least","greaterthanorequalto")],value:Binding(
                        get:{m.lt != nil ? "lt" : m.lte != nil ? "lte" : m.gt != nil ? "gt" : "gte"},
                        set:comparison))
                    if bars { FormSpan(start:m.below ? 0 : fraction,end:m.below ? fraction : 1,
                             marker:readings[m.id]?.percent.map { $0/100 },limit:fraction,
                             select:{ _,v in term.meter?.number = Int((v*100).rounded()) })
                        .scrollSteps(key+"bar",inContent:true,stepper:.slider()) {
                            term.meter?.number = min(100,max(0,m.number-$0))
                        }.help("Click, drag or scroll to adjust") }
                }.padding(sc(3)).background(.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:6))
            }
            if let r = term.reset {
                HStack {
                    meter(r.id) { term.reset = r.on($0,readings) }
                    Spacer()
                    let available = (readings[r.id]?.reset ?? .distantPast) > now
                    KitChoice(title:"Repeat",options:[(true,"Each reset","repeat"),(false,"Next reset only","1.circle")],value:Binding(get:{ r.bound == nil },set:{ repeatIt in
                        guard repeatIt || available else { return }
                        var next = r
                        next.bound = repeatIt ? nil : readings[r.id]?.reset
                        if !repeatIt { next.test = "before" }
                        else if next.offset_s > 0 { next.test = "from" }
                        term.reset = next
                    })).disabled(!available && r.bound == nil)
                }
                let short = r.id.contains("five_hour")
                let limit = short ? 285.0 : 10065.0
                let step = short ? 30.0 : 360.0
                let cycle = short ? 300.0 : 10080.0
                HStack {
                    KitChoice(title:"Test",options:[("before","Until","arrow.left"),("from","From","arrow.right")],
                        value:Binding(get:{r.test},set:{ term.reset?.test = $0 })).disabled(r.bound != nil)
                    FormDial(key:key,title:"Time from the reset",value:early,range:-limit...limit,step:step,span:true,integral:true,width:112)
                    Text(r.offset_s > 0 ? "after reset" : "before reset").foregroundStyle(.secondary).fixedSize()
                    Spacer(minLength:0)
                }
                let edge = r.bound ?? readings[r.id]?.reset
                let fraction = (minutes.wrappedValue > 0 && r.bound == nil ? 0 : 1)+minutes.wrappedValue/cycle
                let cut = min(1,max(0,fraction))
                if bars { FormSpan(start:r.test == "before" ? 0 : cut,end:r.test == "before" ? cut : 1,
                         marker:edge.map { 1-$0.timeIntervalSince(now)/(cycle*60) },limit:cut,
                         select:{ _,v in
                            let origin = resetOrigin ?? (minutes.wrappedValue > 0 && r.bound == nil ? 0.0 : 1.0)
                            resetOrigin = origin
                            minutes.wrappedValue = min(limit,max(-limit,((v-origin)*cycle/step).rounded()*step))
                         })
                    .simultaneousGesture(DragGesture(minimumDistance:0).onEnded { _ in resetOrigin = nil })
                    .scrollSteps(key+"bar",inContent:true,stepper:.slider()) { n in
                        minutes.wrappedValue = min(limit,max(-limit,minutes.wrappedValue-Double(n)*step))
                    }.help("Click, drag or scroll to adjust") }
                if !term.valid { Text("After reset, use From or Next reset only.").foregroundStyle(look.word(.caution).color) }
                if let end = term.end { Text("Ends "+whenTime(end)) }
                else if readings[r.id]?.reset == nil { Text("Reset time unavailable").foregroundStyle(.secondary) }
            }
            if let s = term.schedule {
                ScheduleFields(when:Binding(get:{term.schedule?.pace ?? s.pace},set:{term.schedule?.pace = $0}),
                               id:key,zone:TimeZone(identifier:s.zone) ?? .current,reset:readings["claude.week"]?.reset)
                HStack {
                    Text(s.zone).foregroundStyle(.secondary)
                    Spacer()
                    if s.dates == nil {
                        Button("Add dates") {
                            let f = DateFormatter()
                            f.locale = Locale(identifier:"en_US_POSIX")
                            f.timeZone = TimeZone(identifier:s.zone)
                            f.dateFormat = "yyyy-MM-dd"
                            term.schedule?.dates = Array(repeating:f.string(from:now),count:2)
                        }.buttonStyle(.borderless)
                    }
                }
                if !s.valid { Text("Check the hours, days and date order.").foregroundStyle(look.word(.caution).color) }
            }
            if let a = term.account {
                HStack(spacing:sc(6)) {
                    KitChoice(title:"Account",options:[(true,"Signed in as","person.crop.circle.badge.checkmark"),(false,"Any but","person.crop.circle.badge.xmark")],
                               value:Binding(get:{ a.match != nil },set:{ term.account = WhenAccount(match:$0 ? a.id : nil,except:$0 ? nil : a.id,name:a.name) }))
                    let known = accounts.contains { $0.id == a.id } ? accounts : [WhenSignedIn(id:a.id,name:a.name ?? "Another account")]+accounts
                    KitChoice(title:"Account",options:known.map { ($0.id,WhenAccount.short[$0.id] ?? $0.name,"person.crop.circle") },value:Binding(get:{ a.id },set:{ id in
                        let name = known.first { $0.id == id }?.name
                        term.account = WhenAccount(match:a.match == nil ? nil : id,except:a.match == nil ? id : nil,name:name)
                    }),menu:true)
                }
            }
            if let end = term.until {
                HStack {
                    let picker = FormDate(key:key,date:Binding(get:{term.until ?? end},set:{term.until = $0}),zone:.current)
                    picker
                    picker.time
                    Button("In an hour") { term.until = now.addingTimeInterval(3600) }.buttonStyle(.borderless)
                }
                HStack {
                    let cal = Calendar.current
                    Button("Today") { term.until = cal.date(bySettingHour:23,minute:59,second:0,of:now) }
                    Button("Tomorrow") { term.until = cal.date(byAdding:.day,value:1,to:now) }
                    Menu("Reset") {
                        ForEach(WhenReading.meters,id:\.0) { id,name in
                            let next = readings[id]?.reset
                            Button(name+(next.map { " · "+whenTime($0) } ?? "")) {
                                if let next, let picked { picked(id, next) } else { term.until = next }
                            }.disabled((next ?? .distantPast) <= now)
                        }
                    }.menuStyle(.button).menuIndicator(.hidden).fixedSize()
                    Button("A week") { term.until = cal.date(byAdding:.day,value:7,to:now) }
                }.buttonStyle(.borderless)
                if bars { FormSpan(start:0,end:min(1,max(0,end.timeIntervalSince(now)/604800))) }
            }
        }.padding(.horizontal,sc(6)).padding(.vertical,sc(4))
    }
    func meter(_ id:String,_ set:@escaping (String)->Void) -> some View {
        KitChoice(title:"Meter",options:WhenReading.meters.map { ($0.0,$0.1,"gauge.with.dots.needle.33percent") },
                   value:Binding(get:{id},set:set)).footerTip("Which limit to follow")
    }
}

/// The coming week as lanes, a lane for each rule and one for the usual setting, with a band wherever that lane decides.
/// The band under the pointer lights up, the line below says what it is, and the rule it belongs to lights with it.
struct WhenWeek: View, Equatable {
    let slices: [WhenSlice]
    let ids: [String]
    let base: String
    let choices: [WhenChoice]
    var reset: Date?
    /// The rule the pointer is on above, whose lane stands out.
    var rule: String?
    /// The rules behind the bands. Two that make the same week can still differ in what the line below says.
    var rules: [WhenRule] = []
    /// What a band's times do not say about it, if anything.
    var why: (WhenAnswer) -> String? = { _ in nil }
    /// The conditions behind a band, for where its reason is too long for the line.
    var terms: (WhenSlice) -> [WhenTerm] = { _ in [] }
    var over: (String?) -> Void = { _ in }
    @State private var at: Int?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    /// A band drawn as if the pointer were on it, for a picture.
    static var preview: Int?
    static let lane: CGFloat = 18

    init(slices: [WhenSlice], ids: [String], base: String, choices: [WhenChoice], reset: Date? = nil, rule: String? = nil, rules: [WhenRule] = [],
         why: @escaping (WhenAnswer) -> String?, terms: @escaping (WhenSlice) -> [WhenTerm] = { _ in [] }, over: @escaping (String?) -> Void = { _ in }) {
        self.why = why; self.terms = terms; self.slices = slices; self.ids = ids; self.base = base; self.choices = choices; self.reset = reset; self.rule = rule; self.rules = rules; self.over = over
        _at = State(initialValue: Self.preview)
    }
    static func == (a: Self, b: Self) -> Bool {
        a.slices == b.slices && a.ids == b.ids && a.base == b.base && a.choices == b.choices && a.reset == b.reset && a.rule == b.rule && a.rules == b.rules
    }

    private func choice(_ value: String) -> WhenChoice { choices.first { $0.id == value } ?? WhenChoice(id: value, name: value.first?.isNumber == true ? value : value.capitalized, help: "", icon: "circle.fill") }
    private func light(_ i: Int?) {
        guard at != i else { return }
        at = i
        over(i.flatMap { slices.indices.contains($0) ? slices[$0].answer.winner : nil })
    }

    var body: some View {
        if let first = slices.first, let last = slices.last {
            let length = last.end.timeIntervalSince(first.start)
            let shown = at.flatMap { slices.indices.contains($0) ? slices[$0] : nil }
            VStack(alignment: .leading, spacing: sc(4)) {
                HStack(alignment: .bottom, spacing: sc(6)) {
                    VStack(spacing: 0) {
                        ForEach(ids.indices, id: \.self) { i in
                            Text("\(i + 1)").fontWeight((shown?.answer.winner ?? rule) == ids[i] ? .bold : .regular).frame(height: sc(Self.lane))
                        }
                        Image(systemName: choice(base).icon).font(.sbIcon(8)).frame(height: sc(Self.lane)).footerTip("Usual setting")
                    }
                    .font(.sb(10)).foregroundStyle(.secondary).frame(width: sc(16))
                    VStack(spacing: sc(2)) {
                        days(first.start, last.end, length).frame(height: sc(14))
                        GeometryReader { g in
                            let unit = g.size.width / length
                            WeekLanes(slices: slices, ids: ids, names: choices.map(\.name), values: choices.map(\.id), reset: reset, lit: at, rule: rule).equatable()
                                .contentShape(Rectangle())
                                .onContinuousHover { p in
                                    if case .active(let l) = p { light(slice(at: first.start.addingTimeInterval(l.x / unit))) } else { light(nil) }
                                }
                                .gesture(DragGesture(minimumDistance: 0).onChanged { light(slice(at: first.start.addingTimeInterval($0.location.x / unit))) })
                                .scrollSteps("week-" + (ids.first ?? ""), inContent: true, stepper: .slider()) { light(min(slices.count - 1, max(0, (at ?? 0) - $0))) }
                        }
                        .frame(height: sc(Self.lane) * CGFloat(ids.count + 1))
                    }
                }
                legend(shown ?? first, hovered: shown != nil)
            }
            .onChange(of: slices) { _, next in
                guard let i = at else { return }
                if next.indices.contains(i) { over(next[i].answer.winner) } else { light(nil) }
            }
        }
    }

    private func slice(at t: Date) -> Int? { slices.lastIndex { $0.start <= t } ?? 0 }

    private func days(_ start: Date, _ end: Date, _ length: TimeInterval) -> some View {
        GeometryReader { g in
            let all = weekDays(start, end)
            ForEach(all.indices, id: \.self) { i in
                let w = g.size.width * all[i].duration / length
                // a part day too narrow for its name goes without one, its neighbour names it
                if w > sw(30) {
                    Text(all[i].start.formatted(.dateTime.weekday(.abbreviated))).font(.sb(10)).fixedSize()
                        .position(x: g.size.width * (all[i].start.timeIntervalSince(start) + all[i].duration / 2) / length, y: sc(7))
                }
            }
        }.foregroundStyle(.secondary)
    }

    /// What the lit band is, or what holds now.
    private func legend(_ s: WhenSlice, hovered: Bool) -> some View {
        let c = choice(s.answer.value)
        let tone = KitLean.tone(s.answer.value, look, space).color
        return HStack(spacing: sc(5)) {
            Image(systemName: c.icon).font(.sbIcon(9, weight: .bold)).foregroundStyle(tone).frame(width: sc(16))
            Text(s.answer.said ?? c.name).fontWeight(.semibold)
            let why = why(s.answer), boxes = (why?.count ?? 0) > 26 ? terms(s) : []
            if !boxes.isEmpty { WhenChips(all: boxes, wraps: false).padding(.top, sc(4)) }
            else { if let why { Text(why).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }; Spacer(minLength: sc(6)) }
            Text(hovered ? whenTime(s.start) + " – " + whenTime(s.end) : s.answer.next.map { "until " + whenTime($0) } ?? (s.answer.checking ? "" : "All week"))
                .foregroundStyle(.secondary).fixedSize()
        }.monospacedDigit()
    }
}

private func weekDays(_ start:Date,_ end:Date) -> [DateInterval] {
    let calendar = Calendar.current
    let first = calendar.startOfDay(for:start)
    return (0...7).compactMap { n in
        guard let day = calendar.date(byAdding:.day,value:n,to:first),
              let next = calendar.date(byAdding:.day,value:n+1,to:first),
              max(day,start) < min(end,next) else { return nil }
        return DateInterval(start:max(day,start),end:min(end,next))
    }
}

/// The bands themselves, one drawing however many rules there are.
private struct WeekLanes: View, Equatable {
    let slices: [WhenSlice]
    let ids: [String]
    let names: [String]
    let values: [String]
    let reset: Date?
    let lit: Int?
    let rule: String?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space
    @Environment(\.colorScheme) private var scheme

    static func == (a: Self, b: Self) -> Bool {
        a.slices == b.slices && a.ids == b.ids && a.names == b.names && a.values == b.values && a.reset == b.reset && a.lit == b.lit && a.rule == b.rule
    }
    var body: some View {
        Canvas { ctx, size in
            guard let start = slices.first?.start, let end = slices.last?.end else { return }
            let unit = size.width / end.timeIntervalSince(start), lanes = ids.count + 1
            let h = size.height / CGFloat(lanes)
            func x(_ d: Date) -> CGFloat { d.timeIntervalSince(start) * unit }
            for day in weekDays(start, end).dropFirst() {
                ctx.fill(Path(CGRect(x: x(day.start), y: 0, width: 1, height: size.height)), with: .color(.primary.opacity(0.08)))
            }
            // the track each lane's bands stand on
            for i in 0..<lanes {
                ctx.fill(Path(CGRect(x: 0, y: (CGFloat(i) + 0.5) * h, width: size.width, height: 1)), with: .color(look.trackRail.color.opacity(0.6)))
            }
            for (i, s) in slices.enumerated() {
                let usual = s.answer.winner == nil
                let lane = s.answer.winner.flatMap { ids.firstIndex(of: $0) } ?? ids.count
                let box = CGRect(x: x(s.start) + 0.5, y: CGFloat(lane) * h + 2, width: max(2, x(s.end) - x(s.start) - 1), height: h - 4)
                let on = lit == i, dim = lit.map { $0 != i } ?? (rule != nil && s.answer.winner != rule)
                let tone = usual ? Color.secondary : KitLean.tone(s.answer.value, look, space).color
                let band = Path(roundedRect: box, cornerRadius: min(4, box.width / 2))
                // the card shows through a band, so the track is painted out first
                ctx.fill(band, with: .color(look.cardFill.color))
                ctx.fill(band, with: .color(tone.opacity(on ? 0.62 : dim ? 0.14 : usual ? 0.2 : 0.38)))
                if on { ctx.stroke(band, with: .color(tone), lineWidth: 1) }
                guard !usual, let name = s.answer.said ?? values.firstIndex(of: s.answer.value).map({ names[$0] }) else { continue }
                let word = ctx.resolve(Text(name).font(.sb(10, weight: .medium)).foregroundColor(.primary.opacity(dim ? 0.5 : 1)))
                if word.measure(in: size).width + 8 < box.width { ctx.draw(word, at: CGPoint(x: box.midX, y: box.midY)) }
            }
            if let reset, reset > start, reset < end {
                let at = x(reset), ink = look.line("around").color
                ctx.fill(Path(CGRect(x: at - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(ink))
                ctx.fill(Path { p in p.addLines([CGPoint(x: at - 4, y: 0), CGPoint(x: at + 4, y: 0), CGPoint(x: at, y: 5)]) }, with: .color(ink))
            }
        }
    }
}

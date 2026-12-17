import SwiftUI

struct WhenField: View {
    @Binding var term: WhenTerm
    let key: String
    let readings: [String:WhenReading]
    var accounts = [WhenSignedIn]()
    let now: Date
    @Environment(\.look) var look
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
                    FormChoice(title:"Usage",options:[("lt","Below","lessthan"),("gt","Above","greaterthan"),("gte","At least","greaterequal")],value:Binding(
                        get:{m.gt != nil ? "gt" : m.lt == nil ? "gte" : "lt"},
                        set:comparison))
                    FormSpan(start:m.lt == nil ? fraction : 0,end:m.lt == nil ? 1 : fraction,
                             marker:readings[m.id]?.percent.map { $0/100 },limit:fraction,
                             select:{ _,v in term.meter?.number = Int((v*100).rounded()) })
                        .scrollSteps(key+"bar",inContent:true,stepper:.slider()) {
                            term.meter?.number = min(100,max(0,m.number-$0))
                        }.help("Click, drag or scroll to adjust")
                }.padding(sc(3)).background(.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:6))
            }
            if let r = term.reset {
                HStack {
                    meter(r.id) { id in
                        var next = r
                        next.id = id
                        let maxSeconds = (id.contains("five_hour") ? 285 : 10065)*60
                        next.offset_s = max(-maxSeconds,min(maxSeconds,next.offset_s))
                        if r.bound != nil { next.bound = readings[id]?.reset }
                        term.reset = next
                    }
                    Spacer()
                    let available = (readings[r.id]?.reset ?? .distantPast) > now
                    FormChoice(title:"Repeat",options:[(true,"Each reset","repeat"),(false,"Next reset only","1.circle")],value:Binding(get:{ r.bound == nil },set:{ repeatIt in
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
                    FormChoice(title:"Test",options:[("before","Until","arrow.left"),("from","From","arrow.right")],
                        value:Binding(get:{r.test},set:{ term.reset?.test = $0 })).disabled(r.bound != nil)
                    FormDial(key:key,title:"Time from the reset",value:early,range:-limit...limit,step:step,span:true,integral:true,width:112)
                    Text(r.offset_s > 0 ? "after reset" : "before reset").foregroundStyle(.secondary).fixedSize()
                    Spacer(minLength:0)
                }
                let edge = r.bound ?? readings[r.id]?.reset
                let fraction = (minutes.wrappedValue > 0 && r.bound == nil ? 0 : 1)+minutes.wrappedValue/cycle
                let cut = min(1,max(0,fraction))
                FormSpan(start:r.test == "before" ? 0 : cut,end:r.test == "before" ? cut : 1,
                         marker:edge.map { 1-$0.timeIntervalSince(now)/(cycle*60) },limit:cut,
                         select:{ _,v in
                            let origin = resetOrigin ?? (minutes.wrappedValue > 0 && r.bound == nil ? 0.0 : 1.0)
                            resetOrigin = origin
                            minutes.wrappedValue = min(limit,max(-limit,((v-origin)*cycle/step).rounded()*step))
                         })
                    .simultaneousGesture(DragGesture(minimumDistance:0).onEnded { _ in resetOrigin = nil })
                    .scrollSteps(key+"bar",inContent:true,stepper:.slider()) { n in
                        minutes.wrappedValue = min(limit,max(-limit,minutes.wrappedValue-Double(n)*step))
                    }.help("Click, drag or scroll to adjust")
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
                    FormChoice(title:"Account",options:[(true,"Signed in as","person.crop.circle.badge.checkmark"),(false,"Any but","person.crop.circle.badge.xmark")],
                               value:Binding(get:{ a.match != nil },set:{ term.account = WhenAccount(match:$0 ? a.id : nil,except:$0 ? nil : a.id,name:a.name) }))
                    let known = accounts.contains { $0.id == a.id } ? accounts : [WhenSignedIn(id:a.id,name:a.name ?? "Another account")]+accounts
                    FormChoice(title:"Account",options:known.map { ($0.id,WhenAccount.short[$0.id] ?? $0.name,"person.crop.circle") },value:Binding(get:{ a.id },set:{ id in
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
                    let next = readings["claude.week"]?.reset
                    Button("Reset") { term.until = next }.disabled((next ?? .distantPast) <= now).help("Claude weekly reset")
                    Button("A week") { term.until = cal.date(byAdding:.day,value:7,to:now) }
                }.buttonStyle(.borderless)
                FormSpan(start:0,end:min(1,max(0,end.timeIntervalSince(now)/604800)))
            }
        }.padding(.horizontal,sc(6)).padding(.vertical,sc(4))
    }
    func meter(_ id:String,_ set:@escaping (String)->Void) -> some View {
        FormChoice(title:"Meter",options:WhenReading.meters.map { ($0.0,$0.1,"gauge.with.dots.needle.33percent") },
                   value:Binding(get:{id},set:set)).help("Which limit to follow")
    }
}

struct WhenWeek: View, Equatable {
    let slices: [WhenSlice]
    let ids: [String]
    @State var fraction: Double?
    var reset:Date?
    @Environment(\.look) var look
    static func ==(a:Self,b:Self) -> Bool { a.slices == b.slices && a.ids == b.ids && a.reset == b.reset }
    var body: some View {
        if let first = slices.first, let last = slices.last {
            let length = last.end.timeIntervalSince(first.start)
            let date = first.start.addingTimeInterval((fraction ?? 0)*length)
            let answer = slices.last { $0.start <= date }?.answer ?? first.answer
            VStack(alignment:.leading,spacing:sc(4)) {
                HStack(alignment:.bottom,spacing:sc(4)) {
                    VStack(spacing:0) {
                        ForEach(ids.indices,id:\.self) { i in Text("\(i+1)").font(.sb(10,weight:.medium)).frame(height:sc(13)) }
                    }.frame(width:sc(16))
                    VStack(spacing:sc(3)) {
                        GeometryReader { g in
                            let intervals = weekDays(first.start,last.end)
                            ForEach(intervals.indices,id:\.self) { i in
                                let interval = intervals[i]
                                let center = g.size.width*(interval.start.timeIntervalSince(first.start)+interval.duration/2)/length
                                // a part day too narrow for its name goes without one, its neighbour names it
                                if g.size.width*interval.duration/length > sw(36) {
                                    Text(interval.start.formatted(.dateTime.weekday(.abbreviated))+" "+interval.start.formatted(.dateTime.day()))
                                        .font(.sb(10)).fixedSize().position(x:center,y:sc(7))
                                }
                            }
                        }.frame(height:sc(14)).foregroundStyle(.secondary)
                        GeometryReader { g in
                            let w = g.size.width
                            ZStack(alignment:.leading) {
                                WeekLanes(slices:slices,ids:ids).equatable()
                                Rectangle().fill(.primary).frame(width:1)
                                if let reset, reset >= first.start && reset < last.end {
                                    Rectangle().fill(look.line("around").color).frame(width:1.5)
                                        .offset(x:w*reset.timeIntervalSince(first.start)/length)
                                }
                                if let fraction { Rectangle().fill(.primary).frame(width:1).offset(x:fraction*w) }
                            }.contentShape(Rectangle())
                            .onContinuousHover { p in
                                if case .active(let point) = p { fraction = min(0.99999,max(0,point.x/w)) }
                                else { fraction = nil }
                            }
                            .gesture(DragGesture(minimumDistance:0).onChanged { fraction = min(0.99999,max(0,$0.location.x/w)) })
                            .scrollSteps("week-"+(ids.first ?? ""),inContent:true,stepper:.slider()) { step in
                                fraction = min(0.99999,max(0,(fraction ?? 0)-Double(step)/168))
                            }
                        }.frame(height:sc(CGFloat(ids.count)*13))
                    }
                }
                HStack(spacing:sc(5)) {
                    Text(fraction == nil ? "Now" : whenTime(date)).fontWeight(.medium)
                    if let id = answer.winner, let i = ids.firstIndex(of:id) { Text("· \(i+1)") }
                    Text(answer.text).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8).help(answer.text)
                }.monospacedDigit()
            }.help("Tracks show which rule wins each hour")
        }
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

private struct WeekLanes: View, Equatable {
    let slices: [WhenSlice]
    let ids: [String]
    @Environment(\.look) var look
    static func ==(a:Self,b:Self) -> Bool { a.slices == b.slices && a.ids == b.ids }
    var body: some View {
        Canvas { ctx,size in
            guard let start = slices.first?.start, let end = slices.last?.end else { return }
            let unit = size.width/end.timeIntervalSince(start)
            let h = size.height/CGFloat(max(ids.count,1))
            for i in ids.indices {
                let rect = CGRect(x:0,y:CGFloat(i)*h+1,width:size.width,height:h-2)
                ctx.fill(Path(roundedRect:rect,cornerRadius:2),with:.color(look.trackRail.color.opacity(0.4)))
                for slice in slices where slice.answer.winner == ids[i] {
                    let run = CGRect(x:slice.start.timeIntervalSince(start)*unit,y:rect.minY,width:slice.end.timeIntervalSince(slice.start)*unit,height:rect.height)
                    ctx.fill(Path(roundedRect:run,cornerRadius:2),with:.color(look.line("claude").color))
                }
            }
            for day in weekDays(start,end).dropFirst() {
                ctx.fill(Path(CGRect(x:day.start.timeIntervalSince(start)*unit,y:0,width:1,height:size.height)),with:.color(look.cardFill.color))
            }
        }
    }
}

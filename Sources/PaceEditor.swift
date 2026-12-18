import SwiftUI

extension Binding {
    func defaulting<T>(_ fallback: T) -> Binding<T> where Value == T? {
        Binding<T>(get:{ wrappedValue ?? fallback },set:{ wrappedValue = $0 })
    }
}

private protocol PaceFields { var fieldID:String { get } }
private extension PaceFields {
    func field(_ label:String,_ value:Binding<Double>,_ unit:String = "",_ tip:String = "",
                       _ limits:ClosedRange<Double> = 0...100,_ step:Double = 1) -> some View {
        FormDial(key:fieldID+label,title:label,value:value,range:limits,step:step,unit:unit,
                 integral:label == "Step every",width:unit == "pt/h" ? 137 : 111,helpText:tip.isEmpty ? label : tip)
            .help(tip.isEmpty ? label : tip)
    }
}

struct PaceNumberEditor: View, PaceFields {
    @State var fieldID = UUID().uuidString
    @Binding var aim: PaceNumber
    var base = false
    var step: PaceStep?
    @State private var more = false

    var limits:ClosedRange<Double> { aim.op == "add" ? -100...100 : 0...100 }
    var operations:[(String,String,String)] {
        var list = [("set","Set","equal")]
        if aim.shape != "week" { list.append(("add","Adjust","plusminus")) }
        if aim.shape != "share" { list += [("max","At least","greaterthan"),("min","At most","lessthan")] }
        return list
    }
    var kinds:[(String,String,String)] {
        var list = [("fixed","Fixed","minus"),("line","Line","line.diagonal"),("curve","Curve","waveform.path")]
        if aim.op != "add" { list.append(("week","Follow week","calendar")) }
        if !base && ["set","add"].contains(aim.op ?? "") { list.append(("share","Share left","chart.pie")) }
        list.append(("formula","Formula","function"))
        return list
    }
    @State private var cutZero = false
    var share:Binding<Double> { Binding(get:{100*(aim.fraction ?? 0)},set:{aim.fraction = $0/100}) }
    var body: some View {
        VStack(alignment:.leading,spacing:sc(5)) {
            if !base {
                KitChoice(title:"Change aim",options:operations,value:$aim.op.defaulting("set"))
                    .footerTip("How it changes the aim")
            }
            FormLine("scope","Aim") {
                HStack(spacing:sc(6)) {
                    KitChoice(title:"Number",options:kinds,value:Binding(get:{aim.shape},set:reshape))
                        .footerTip("Where the number comes from")
                    if aim.shape == "fixed" {
                        if aim.op == "add" {
                            field("Adjustment",Binding(get:{aim.value ?? 0},set:{ n in
                                aim.value = cutZero && aim.value == 0 ? -abs(n) : n
                            }),"pt","A negative addition takes room away.",-100...100)
                        } else { field("Aim",$aim.value.defaulting(70),"%","Set aim") }
                    }
                }
            }
            if aim.shape == "fixed" && aim.op == "add" {
                FormLine("plusminus","Direction") {
                    KitChoice(title:"Direction",options:[(false,"Add room","plus"),(true,"Cut","minus")],
                        value:Binding(get:{ (aim.value ?? 0) < 0 || (aim.value == 0 && cutZero) },set:{ cut in
                            cutZero = cut
                            aim.value = abs(aim.value ?? 0)*(cut ? -1 : 1)
                        }))
                }
            }
            if aim.shape == "line" || aim.shape == "curve" {
                FormLine("clock","Span") {
                    KitChoice(title:"Span",options:base ? [("week","Whole week","calendar")] :
                        [("block","These hours","clock"),("week","Whole week","calendar")],value:$aim.basis.defaulting("week"))
                        .footerTip("Where the line runs")
                }
                line
            }
            if aim.shape == "week" {
                FormLine("calendar","Above even week") {
                    field("Above even week",$aim.offset.defaulting(0),"pt","Negative points put the aim below even.",-100...100)
                }
            }
            if aim.shape == "share" {
                FormLine("chart.pie","Share left") {
                    field("Share left",share,"%","Moves as usage changes.")
                }
            }
            if aim.shape == "formula" {
                TextField("Expression",text:$aim.text.defaulting(""),axis:.vertical)
                    .font(PT.label.monospaced()).lineLimit(2...5).textFieldStyle(.plain).padding(sc(6)).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:6))
                HStack {
                    Menu("Insert value") {
                        ForEach(["even_pct","since_reset_h","until_reset_h","block_progress","week_progress","clock_h","weekday"] +
                                (base ? [] : ["used_pct","remaining_pct","ahead_pp","lower_aim_pct"]),id:\.self) { key in
                            Button(key) { aim.text = (aim.text ?? "") + key }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().footerTip("Add a value")
                    Spacer()
                    if let step { Text("At cursor  "+paceFigure(step.before)+" → "+paceFigure(step.after)+"%") }
                }
            }
            if aim.fallback != nil {
                FormLine("arrow.uturn.left","Fallback") { field("If it can’t calculate",$aim.fallback.defaulting(45),aim.op == "add" ? "pt" : "%","Use this when a calculation fails.",limits) }
            }
        }.font(PT.caption).sbControlSize(.small)
    }
    func reshape(_ kind: String) {
        let v = aim.value ?? (aim.op == "add" ? 0 : 70)
        var n = PaceNumber(shape:kind, op:aim.op)
        switch kind {
        case "week": n.offset = 0
        case "share": n.fraction = 0.25; n.fallback = v
        case "formula": n.text = "even_pct"; n.fallback = v
        case "line","curve":
            n.basis = base ? "week" : "block"
            n.points = [[0,v],[1,v]]
        default: n.value = v
        }
        aim = n
    }
    func point(_ i: Int,_ column: Int) -> Binding<Double> {
        Binding(get:{
            guard let pts = aim.points, pts.indices.contains(i) else { return 0 }
            return pts[i][column]
        },set:{ n in
            guard var pts = aim.points, pts.indices.contains(i) else { return }
            pts[i][column] = n
            aim.points = pts
        })
    }
    @ViewBuilder var line: some View {
        if let points = aim.points {
            HStack(spacing:sc(6)) {
                let rise = points[points.count-1][1]-points[0][1]
                KitChoice(title:"Shape",options:[(0,"Flat","minus"),(1,"Rising","arrow.up.right"),(-1,"Falling","arrow.down.right")],
                           value:Binding(get:{ rise == 0 ? 0 : rise > 0 ? 1 : -1 },set:{ slope in
                    var copy = points
                    let start = copy[0][1]
                    let end = min(limits.upperBound,max(limits.lowerBound,start+Double(slope)*10))
                    for i in copy.indices { copy[i][1] = start+(end-start)*copy[i][0] }
                    aim.points = copy
                }))
                Spacer(minLength:0)
                Button(more ? "Less" : "Options") { more.toggle() }.buttonStyle(.borderless)
                    .footerTip("Rate + rounding + step")
            }
            HStack {
                field("Start",point(0,1),aim.op == "add" ? "pt" : "%","Start",limits)
                Canvas { ctx,size in
                    var path = Path()
                    let low = (points.map { $0[1] }.min() ?? 0)-2
                    let high = (points.map { $0[1] }.max() ?? 100)+2
                    for (i,p) in points.enumerated() {
                        let pt = CGPoint(x:p[0]*size.width,y:size.height*(high-p[1])/(high-low))
                        if i == 0 { path.move(to:pt) } else { path.addLine(to:pt) }
                    }
                    ctx.stroke(path,with:.color(.primary),lineWidth:1.5)
                }.frame(height:sc(26)).background(.primary.opacity(0.04))
                field("End",point(points.count-1,1),aim.op == "add" ? "pt" : "%","End",limits)
            }
            if aim.shape == "curve" {
                ForEach(1..<(points.count-1),id:\.self) { i in
                    HStack {
                        field("Position \(i)",point(i,0),"","Fraction from 0 to 1.",0...1,0.01)
                        field("Value \(i)",point(i,1),"","Value",limits)
                        Button("Remove point") {
                            var a = aim
                            a.points?.remove(at:i)
                            a.easing = nil
                            aim = a
                        }
                    }
                }
                Button("Add point") {
                    var a = aim
                    let p = points[points.count-2], q = points[points.count-1]
                    a.points?.insert([(p[0]+q[0])/2,(p[1]+q[1])/2],at:points.count-1)
                    a.easing = nil
                    aim = a
                }.disabled(points.count >= 8)
            }
        } else {
            HStack {
                field("Start",$aim.start.defaulting(0),"","Start",limits)
                field("Rate",$aim.rate_per_hour.defaulting(0),"pt/h","Change per elapsed hour.",-1000000...1000000,0.25)
            }
        }
        if more || aim.rate_per_hour != nil || aim.step_minutes != nil || aim.easing != nil {
            HStack {
                if aim.shape == "line" {
                    Button(aim.points == nil ? "Set end" : "Set rate") {
                        var a = aim
                        if let p = a.points {
                            a.start = p[0][1]; a.points = nil; a.rate_per_hour = 0; a.easing = nil
                        } else {
                            a.points = [[0,a.start ?? 0],[1,a.start ?? 0]]; a.start = nil; a.rate_per_hour = nil
                        }
                        aim = a
                    }
                }
                Text("Step every")
                field("Step every",Binding(get:{Double(aim.step_minutes ?? 0)},set:{aim.step_minutes = $0 == 0 ? nil : Int(max(-1,min(10081,$0)))}),"min","Zero keeps the line continuous.",0...10080)
            }
            if let pts = aim.points {
                ForEach(0..<(pts.count-1),id:\.self) { i in
                    FormLine("waveform.path",pts.count > 2 ? "Segment \(i+1)" : "Between values") {
                        KitChoice(title:"Easing",options:[("straight","Straight","line.diagonal"),("round","Round the bends","waveform.path")],value:easing(i,pts.count-1))
                            .footerTip("Soften both ends")
                    }
                }
            }
        }
    }
    func easing(_ i:Int,_ count:Int) -> Binding<String> {
        var values = Array(repeating:"straight",count:count)
        if case .segments(let list) = aim.easing, list.count == count { values = list }
        if case .common(let mode) = aim.easing { values = Array(repeating:mode,count:count) }
        return Binding(get:{values[i]},set:{ values[i] = $0; aim.easing = .segments(values) })
    }
}

struct PaceRuleEditor: View, PaceFields {
    var fieldID:String { rule.id }
    @Binding var rule: PaceRule
    @ObservedObject var store: PaceStore
    @Environment(\.look) var look
    @State private var more = false
    var body: some View {
        VStack(alignment:.leading,spacing:sc(7)) {
            HStack {
                FormTitle(prompt:"Rule name",value:$rule.name).frame(maxWidth:sw(161)).footerTip("The rule's name")
                Spacer()
                KitPick(key:"pace-"+rule.id,title:"Add a condition",items:conditions) { KitAddFace(words:"Condition",over:$0) }
                KitToggle(isOn:$rule.enabled).accessibilityLabel("Rule enabled").footerTip("Off keeps its settings")
            }
            ScheduleFields(when:$rule.when, id:rule.id, zone:store.zone,reset:store.output.map { Date(timeIntervalSince1970:$0.reset) })
            bounds("Before reset",$rule.when.until_reset_hours,"h")
            bounds("After reset",$rule.when.since_reset_hours,"h")
            bounds("Ahead of even week",$rule.when.ahead_pp,"pt")
            KitRule()
            if rule.aim != nil {
                PaceNumberEditor(aim:$rule.aim.defaulting(PaceNumber(op:"set",value:70)),
                                 step:store.output?.current.trace.first { $0.id == rule.id })
            }
            KitMore(title:"More Conditions",open:$more) { extras }
            actions
        }.opacity(rule.enabled ? 1 : 0.67).font(PT.caption).sbControlSize(.small).padding(.horizontal,sc(11)).padding(.vertical,sc(8))
    }
    func conditions() -> [KitPickItem] {
        let t = store.cursor ?? store.output?.current.at ?? Date().timeIntervalSince1970
        let reset = store.output.map { "Resets "+store.label($0.reset,"EEE HH:mm") }
        return [
            KitPickItem(icon:"calendar.badge.clock",title:"Dates",detail:"From "+store.label(t,"EEE d MMM")) { setDates() },
            KitPickItem(icon:"arrow.clockwise",title:"Before the reset",detail:reset ?? "Last 24h") { rule.when.until_reset_hours = PaceBounds(max_exclusive:24) },
            KitPickItem(icon:"arrow.counterclockwise",title:"After the reset",detail:reset ?? "First 8h") { rule.when.since_reset_hours = PaceBounds(max_exclusive:8) },
            KitPickItem(icon:"chart.line.uptrend.xyaxis",title:"Ahead of even week",detail:"Used more than the days gone") { rule.when.ahead_pp = PaceBounds(min:0) }
        ]
    }
    func setDates() {
        let t = store.cursor ?? store.output?.current.at ?? Date().timeIntervalSince1970
        rule.when.dates = Array(repeating:store.label(t,"yyyy-MM-dd"),count:2)
    }
    func remove(_ action:@escaping () -> Void) -> some View {
        Button(action:action) { Image(systemName:"minus.circle") }.buttonStyle(.borderless).footerTip("Remove condition")
    }
    @ViewBuilder func bounds(_ label:String,_ b:Binding<PaceBounds?>,_ unit:String) -> some View {
        if b.wrappedValue != nil {
            let range:ClosedRange<Double> = unit == "h" ? 0...168 : -100...150
            HStack {
                Text(label)
                Spacer(minLength:0)
                ForEach([true,false],id:\.self) { first in
                    let v = first ? b.defaulting(PaceBounds()).min : b.defaulting(PaceBounds()).max_exclusive
                    FormDial(key:rule.id+label+String(first),title:first ? "From" : "To",value:v.defaulting(0),
                             range:range,unit:unit,width:96,clear:{ v.wrappedValue = nil },empty:v.wrappedValue == nil)
                }
                remove { b.wrappedValue = nil }
            }.footerTip("Up to but not including")
        }
    }
    var extras: some View {
        VStack(alignment:.leading,spacing:sc(6)) {
            FormLine("scope","Change aim") {
                KitToggle(isOn:Binding(get:{rule.aim != nil},set:{
                    rule.aim = $0 ? PaceNumber(op:"set",value:70) : nil
                })).accessibilityLabel("Change aim")
            }
            FormLine("speedometer","Slow over") {
                HStack {
                    KitToggle(isOn:Binding(get:{rule.slowdown?.width != nil},set:changeWidth)).accessibilityLabel("Slow over")
                    if rule.slowdown?.width != nil {
                        field("Slow over",$rule.slowdown.defaulting(PaceSlow()).width.defaulting(5),"pt","Slow over",1...30)
                    }
                }
            }
            FormLine("gauge.with.dots.needle.50percent","Pressure") {
                KitChoice(title:"Pressure",options:[(0.0,"Inherit","arrow.down"),(1.0,"Steady","line.diagonal"),(2.0,"Gentle at first","waveform.path")],
                           value:Binding(get:{rule.slowdown?.power ?? 0},set:changePower))
                    .footerTip("How pressure builds")
            }
            FormLine("arrow.right.to.line","Blend in") {
                field("Blend in",$rule.blend.defaulting(PaceBlend()).in_minutes,"min","Ease in from lower rules.",0...10080)
            }
            FormLine("arrow.left.to.line","Blend out") {
                field("Blend out",$rule.blend.defaulting(PaceBlend()).out_minutes,"min","Ease back into lower rules.",0...10080)
            }
        }.padding(.vertical,sc(4))
    }
    var actions: some View {
        HStack(spacing:sc(2)) {
            KitIconButton(icon:"arrow.up",tip:"Move up") { move(-1) }.disabled(index == 0)
            KitIconButton(icon:"arrow.down",tip:"Move down") { move(1) }.disabled(index+1 >= (store.bank.plan.rules?.count ?? 0))
            Spacer(minLength:0)
            KitIconButton(icon:"plus.square.on.square",tip:"Duplicate") {
                var copy = rule
                copy.id = UUID().uuidString; copy.enabled = false
                let next = index+1
                store.edit { $0.rules?.insert(copy,at:next) }
                store.open = copy.id
            }
            KitIconButton(icon:"trash",tip:"Remove",tint:look.word(.stop).color) {
                let id = rule.id
                store.open = nil
                store.edit { $0.rules?.removeAll { $0.id == id } }
            }
        }
    }
    var index: Int { store.bank.plan.rules?.firstIndex { $0.id == rule.id } ?? 0 }
    func move(_ by: Int) {
        let i = index
        store.edit { $0.rules?.swapAt(i,i+by) }
    }
    func changePower(_ n: Double) {
        var slow = rule.slowdown ?? PaceSlow()
        slow.power = n == 0 ? nil : n
        rule.slowdown = slow == PaceSlow() ? nil : slow
    }
    func changeWidth(_ on: Bool) {
        var slow = rule.slowdown ?? PaceSlow()
        slow.width = on ? 5 : nil
        rule.slowdown = slow == PaceSlow() ? nil : slow
    }
}

/// Days and dates select the start of the hours, including overnight shifts.
struct ScheduleFields: View {
    @Binding var when: PaceWhen
    let id: String
    let zone: TimeZone
    @Environment(\.look) var look
    var reset:Date?
    @State private var handle:Int?
    @Environment(\.whenBars) private var bars
    var body: some View {
        VStack(spacing:sc(7)) {
            hours
            HStack(spacing:sc(6)) {
                FormDays(days:$when.weekdays,reset:reset,zone:zone)
                Spacer(minLength:0)
                Menu {
                    Button("Working days") { when.weekdays = Array(PaceWhen.days.prefix(5)) }
                    Button("Weekend") { when.weekdays = Array(PaceWhen.days.suffix(2)) }
                    Button("Every day") { when.weekdays = nil }
                } label: { Label("Days",systemImage:"calendar") }
                    .menuStyle(.borderlessButton).fixedSize().footerTip("Pick a set of days")
            }
            if when.dates != nil {
                HStack {
                    FormDate(key:id+"first",date:date(0),zone:zone)
                    Text("through")
                    FormDate(key:id+"last",date:date(1),zone:zone)
                    Button { when.dates = nil } label: { Image(systemName:"minus.circle") }.buttonStyle(.borderless).footerTip("Remove dates")
                }.footerTip("First and last day")
            }
        }
    }
    func minute(_ i:Int) -> Binding<Double> {
        Binding(get:{Double(FormDial.minute(when.hours?[i] ?? "") ?? 0)},set:{ when.hours?[i] = FormDial.time(Int($0)) })
    }
    @ViewBuilder var hours:some View {
        HStack(spacing:sc(4)) {
            KitChoice(title:"Hours",options:[(true,"Hours","clock"),(false,"All day","sun.max")],
                       value:Binding(get:{when.hours != nil},set:{when.hours = $0 ? ["08:00","20:00"] : nil}))
            if when.hours != nil {
                clock(0,"Starts")
                Image(systemName:"arrow.right").font(.sbIcon(9))
                clock(1,"Ends")
            }
            Spacer(minLength:0)
        }
        if when.hours != nil, bars {
            let a = minute(0).wrappedValue/1440, b = minute(1).wrappedValue/1440
            FormSpan(start:a,end:b,select:{ first,f in
                let i = handle ?? (abs(first-a) <= abs(first-b) ? 0 : 1)
                handle = i
                minute(i).wrappedValue = (f*48).rounded().truncatingRemainder(dividingBy:48)*30
            }).simultaneousGesture(DragGesture(minimumDistance:0).onEnded { _ in handle = nil })
                .footerTip("Drag either end")
        }
    }
    func clock(_ i:Int,_ title:String) -> some View {
        FormDial(key:id+title,title:title,value:minute(i),range:0...1439,step:30,clock:true,width:80)
            .help(i == 0 ? "Include this minute, using the start day." : "An earlier end means the next day.")
    }
    func date(_ i:Int) -> Binding<Date> {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = zone
        return Binding(get:{f.date(from:when.dates?[i] ?? "") ?? Date()}, set:{ d in
            var dates = when.dates ?? []
            guard dates.count == 2 else { return }
            if dates[0] == dates[1] && i == 0 { dates[1] = f.string(from:d) }
            dates[i] = f.string(from:d)
            when.dates = dates
        })
    }
}

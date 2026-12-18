import SwiftUI

struct WhenChoice: Equatable {
    var id: String
    var name: String
    var help: String
    var icon = "equal"
    static let appetite = [
        WhenChoice(id:"less",name:"Less",help:"Use sparingly. Still available when needed.",icon:"minus"),
        WhenChoice(id:"usual",name:"Usual",help:"Leave the choice to the agent."),
        WhenChoice(id:"more",name:"More",help:"Prefer this when it fits the job.",icon:"plus")
    ]
}

/// The numbers a rule may answer with, where the setting is a number and not one of a few words.
struct WhenNumber: Equatable {
    var range: ClosedRange<Double>
    var step: Double
    var unit: String
}

struct WhenControl: View {
    @Binding var row: WhenRow
    let key: String
    let choices: [WhenChoice]
    var number: WhenNumber?
    let engine: any WhenEngine
    let now: Date
    @State var editing: String?
    /// Opens on the ready-made rules, for a picture.
    static var startInLibrary = false
    @State var libraryOpen = Self.startInLibrary
    @State private var warning: String?
    @State private var dragging: String?
    @Environment(\.look) private var look

    @State var hoverRule:String?
    /// The rule whose band in the week the pointer is on.
    @State private var weekRule:String?
    @State private var grip:String?
    @Environment(\.panelSpace) var panel
    @FocusState private var focus:String?
    var readings: [String:WhenReading] { engine.readings }
    var body: some View {
        let projection = engine.preview(row,at:now)
        VStack(alignment:.leading,spacing:sc(7)) {
            if libraryOpen {
                WhenLibrary(row:$row,now:now,readings:readings,back:{ libraryOpen = false },edit:{ id in
                    libraryOpen = false
                    editing = id
                })
            } else {
                HStack(spacing:sc(12)) {
                    if choices == WhenChoice.appetite {
                        Button { libraryOpen = true } label: { Label("Library",systemImage:"books.vertical") }
                            .footerTip("Ready-made rules")
                    }
                    pause($row.snooze,title:"Snooze row")
                    Spacer(minLength:0)
                    Menu {
                        additions { term in insert(term) }
                        if choices == WhenChoice.appetite {
                            Divider()
                            ForEach(starters) { rule in
                                Button(title(rule.value)+" · "+rule.when.label) { row.rules.append(rule) }
                            }
                        }
                    } label: { Label("Add rule",systemImage:"plus") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(row.rules.count >= 16)
                    .footerTip("New rules start off")
                }.buttonStyle(.plain).font(PT.caption.weight(.medium)).foregroundStyle(.primary).tint(.primary)
            if row.rules.isEmpty {
                Text("Start with a rule, then switch it on.").foregroundStyle(.secondary)
            }
            let winner = row.rules.firstIndex { $0.id == projection.first?.answer.winner }
            VStack(spacing:0) {
            ForEach(Array(row.rules.enumerated()),id:\.element.id) { i, rule in
                ruleLine(i,rule,winner)
            }
            }
            if let warning { Text(warning).foregroundStyle(look.word(.caution).color) }
            if !row.rules.isEmpty {
                KitRule()
                WhenWeek(slices:projection,ids:row.rules.map(\.id),base:row.base,choices:choices,reset:readings["claude.week"]?.reset,
                         rule:hoverRule,why:{ row.why($0,at:now) },over:{ weekRule = $0 }).equatable()
            }
            }
        }.font(PT.caption).sbControlSize(.small).padding(.horizontal,sc(10)).padding(.vertical,sc(8))
            .onReceive(Reveal.shared.$key) { key in
                if key?.hasPrefix("preset-") == true { libraryOpen = true }
            }
    }

    func title(_ value:String) -> String { choices.first { $0.id == value }?.name ?? value.capitalized }
    var starters: [WhenRule] {
        let high = WhenTerm(meter:WhenMeter(id:"claude.week.fable",gte:80))
        let quiet = WhenTerm(schedule:WhenSchedule(hours:["22:00","08:00"]))
        let spare = WhenTerm(meter:WhenMeter(lt:70))
        let reset = WhenTerm(reset:WhenReset(offset_s:-10800))
        return [
            WhenRule(value:choices.last?.id ?? row.base,when:WhenTerm(all:[spare,reset])),
            WhenRule(value:choices.first?.id ?? row.base,when:WhenTerm(any:[high,quiet])),
            WhenRule(value:choices.first?.id ?? row.base,when:WhenTerm(all:[WhenTerm(meter:WhenMeter(id:"claude.five_hour",gte:85))]))
        ]
    }
    func insert(_ term:WhenTerm) {
        // a rule that answers what the row already says would change nothing, so it starts on another choice
        let other = choices == WhenChoice.appetite ? "more" : choices.first { $0.id != row.base }?.id
        let rule = WhenRule(value:other ?? row.base,when:WhenTerm(all:[term]))
        row.rules.append(rule)
        editing = rule.id+"-0"
    }
    @ViewBuilder func additions(_ add:@escaping (WhenTerm)->Void) -> some View {
        if let a = engine.accounts.first { Button("Account") { add(WhenTerm(account:WhenAccount(match:a.id,name:a.name))) } }
        Button("Meter") { add(WhenTerm(meter:WhenMeter(lt:70))) }
        Button("Reset") { add(WhenTerm(reset:WhenReset())) }
        Button("Hours and days") { add(WhenTerm(schedule:WhenSchedule(hours:["08:00","20:00"]))) }
        Button("Date") { add(WhenTerm(schedule:WhenSchedule(all_day:true,dates:today))) }
        Button("Until") { add(WhenTerm(until:now.addingTimeInterval(3600))) }
    }
    var today: [String] {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return Array(repeating:f.string(from:now),count:2)
    }
    func pause(_ binding:Binding<WhenPause?>,title:String) -> some View {
        let cal = Calendar.current
        let active = binding.wrappedValue.flatMap { $0.until > now ? $0 : nil }
        return Menu {
            if active != nil { Button("End snooze") { binding.wrappedValue = nil } }
            Button("One hour") { binding.wrappedValue = WhenPause(until:now.addingTimeInterval(3600)) }
            if let evening = cal.date(bySettingHour:18,minute:0,second:0,of:now), evening > now {
                Button("This evening · 18:00") { binding.wrappedValue = WhenPause(until:evening) }
            }
            if let tomorrow = cal.date(byAdding:.day,value:1,to:cal.startOfDay(for:now)),
               let morning = cal.date(bySettingHour:8,minute:0,second:0,of:tomorrow) {
                Button("Tomorrow · 08:00") { binding.wrappedValue = WhenPause(until:morning) }
            }
            Divider()
            ForEach(WhenReading.meters,id:\.0) { id, name in
                let reset = readings[id]?.reset
                Button(name+" reset") {
                    if let reset, reset > now { binding.wrappedValue = WhenPause(until:reset,reset:id) }
                }.disabled((reset ?? .distantPast) <= now)
            }
        } label: {
            HStack(spacing:sc(3)) {
                Image(systemName:"moon.zzz")
                if let active, title == "Snooze row" { Text("until "+whenTime(active.until,day:!Calendar.current.isDate(now,inSameDayAs:active.until))) }
                else if title == "Snooze row" { Text(title) }
            }
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().footerTip(title)
    }

    func binding(_ rule:WhenRule) -> Binding<WhenRule> {
        Binding(get:{row.rules.first { $0.id == rule.id } ?? rule},set:{ next in
            guard let i = row.rules.firstIndex(where:{ $0.id == rule.id }) else { return }
            row.rules[i] = next
        })
    }
    func enable(_ rule:WhenRule,_ on:Bool) {
        let ref = binding(rule)
        var new = ref.wrappedValue
        warning = nil
        if !new.setEnabled(on,at:now,readings:readings) {
            if let path = paths(new.when).first(where:{ ($0.1.end ?? .distantFuture) <= now }) {
                editing = token(new.id,path.0)
                warning = path.1.until != nil ? "Choose a later time, then switch on." : "Waiting for the next reset time."
            }
        }
        ref.wrappedValue = new
    }
    func ruleLine(_ i:Int,_ rule:WhenRule,_ winner:Int?) -> some View {
        let ref = binding(rule)
        let end = rule.ended(now)
        let on = end == nil && rule.enabled
        let selected = paths(rule.when).first { token(rule.id,$0.0) == editing }
        let id = key+"-"+rule.id
        let ink = look.line("claude").color
        let asleep = [rule.snooze?.until,row.snooze?.until].compactMap { $0 }.filter { $0 > now }.max()
        let fits = on && winner.map { i > $0 } == true && asleep == nil &&
            WhenPreview(readings:readings,account:engine.account).preview(WhenRow(base:row.base,rules:[rule]),at:now).first?.answer.winner == rule.id
        return HStack(alignment:.top,spacing:sc(6)) {
            ZStack {
                Circle().fill(look.cardFill.color)
                Circle().fill(i == winner ? ink : on ? look.inkPlate.color : .clear)
                Circle().strokeBorder(i == winner ? ink : Color.secondary,style:StrokeStyle(lineWidth:1,dash:on ? [] : [2,2]))
                if grip == rule.id { Image(systemName:"line.3.horizontal").font(.sbIcon(9)) }
                else { Text("\(i+1)").font(.sb(10,weight:.semibold)) }
            }.foregroundStyle(on ? Color.white : Color.secondary).frame(width:sc(16),height:sc(16)).padding(.top,sc(9))
                .contentShape(Rectangle()).onHover { grip = $0 ? rule.id : nil }
                .gesture(DragGesture(minimumDistance:4).onChanged { _ in dragging = rule.id }.onEnded { v in
                    row.move(rule.id,by:Int((v.translation.height/sc(55)).rounded()))
                    dragging = nil
                }).footerTip("First match wins + drag")
                .accessibilityLabel("Rule \(i+1). First match wins. Otherwise use the row’s usual setting. Drag to change priority.")
                .scrollSteps("order-"+rule.id,inContent:true,stepper:.slider()) { row.move(rule.id,by:-$0) }
            VStack(alignment:.leading,spacing:sc(3)) {
                HStack(spacing:sc(3)) {
                    let choice = Binding<String>(get:{ref.wrappedValue.value},set:{ref.wrappedValue.value = $0})
                    if let number {
                        FormDial(key:id+"-answer",title:"Answer",value:Binding(get:{Double(choice.wrappedValue) ?? 0},set:{choice.wrappedValue = PolicyValue.number($0).cli}),
                                 range:number.range,step:number.step,unit:number.unit,integral:number.step == number.step.rounded(),helpText:"Value when this rule wins")
                    } else if choices == WhenChoice.appetite {
                        KitLean(key:id,title:"Answer",value:choice)
                    } else {
                        KitChoice(title:"Answer",options:choices.map { ($0.id,$0.name,$0.icon) },value:choice)
                    }
                    KitToggle(isOn:Binding(get:{on},set:{enable(rule,$0)})).accessibilityLabel("Rule \(i+1)")
                        .footerTip(on ? "Rule on" : "Rule off")
                    Spacer(minLength:0)
                    FormActions(key:id,over:hoverRule == rule.id || focus == id,rows:KeyRows.forSpace(panel)) {
                        pause(ref.snooze,title:"Snooze rule")
                        Menu {
                            additions { term in
                                ref.wrappedValue.when.children.append(term)
                                editing = token(rule.id,[rule.when.children.count])
                            }.disabled(rule.when.leaves.count >= 8)
                            Divider()
                            Button("Add group") {
                                ref.wrappedValue.when.children.append(WhenTerm(any:[WhenTerm(meter:WhenMeter(lt:70)),WhenTerm(schedule:WhenSchedule(hours:["08:00","20:00"]))]))
                            }.disabled(rule.when.leaves.count > 6)
                            Button("Move up") { row.move(rule.id,by:-1) }.disabled(i == 0)
                            Button("Move down") { row.move(rule.id,by:1) }.disabled(i+1 == row.rules.count)
                            Button("Remove rule") { row.rules.removeAll { $0.id == rule.id }; warning = nil }
                        } label: { Image(systemName:"plus.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().footerTip("Add + move + remove")
                    }.focused($focus,equals:id)
                    RuleLamp(wins:i == winner,fits:fits,end:end,sleep:on ? asleep : nil)
                }.frame(minHeight:PT.hit)
                if let name = rule.name { Text(name).fontWeight(.medium) }
                pieces(rule,rule.when)

            }.opacity(on ? 1 : 0.68).padding(.vertical,sc(5))
        }.background(alignment:.leading) {
            Canvas { c,size in
                for x in [sc(6.5),sc(9.5)] {
                    let y = sc(17)
                    let run = CGRect(x:x,y:0,width:1,height:size.height)
                    c.fill(Path(run),with:.color(.secondary.opacity(0.25)))
                    if let winner, i <= winner {
                        var route = Path()
                        route.move(to:CGPoint(x:x,y:0))
                        route.addLine(to:CGPoint(x:x,y:i == winner ? y : size.height))
                        if i == winner {
                            // out of the badge and into the answer beside it
                            let out = x < sc(8) ? y+sc(1.5) : y-sc(1.5)
                            route.move(to:CGPoint(x:sc(8),y:out))
                            route.addLine(to:CGPoint(x:sc(23),y:out))
                        }
                        c.stroke(route,with:.color(ink),lineWidth:1)
                    }
                }
            }
        }
        .background(ink.opacity(weekRule == rule.id ? 0.12 : dragging == rule.id || selected != nil ? 0.055 : 0),in:RoundedRectangle(cornerRadius:sc(8)))
        .contentShape(Rectangle()).onHover { hoverRule = $0 ? rule.id : nil }
        .keyRow(id,actions(rule),name:"Rule \(i+1)")
    }
    func actions(_ rule:WhenRule) -> RowKeyActions {
        let ref = binding(rule)
        return RowKeyActions(primary:{
                if let first = paths(ref.wrappedValue.when).first {
                    let k = token(rule.id,first.0)
                    editing = editing == k ? nil : k
                }
            },toggle:{ enable(rule,!ref.wrappedValue.enabled || ref.wrappedValue.ended(now) != nil) },
                step:{ row.move(rule.id,by:$0) })
    }
    @ViewBuilder func fieldEditor(_ rule:WhenRule,_ path:[Int],_ term:WhenTerm) -> some View {
                let ref = binding(rule)
                let field = Binding<WhenTerm>(get:{
                    paths(ref.wrappedValue.when).first { $0.0 == path }?.1 ?? term
                },set:{ value in
                    var next = ref.wrappedValue
                    if next.ended(now) != nil { next.enabled = false }
                    next.when.change(path) { $0 = value }
                    ref.wrappedValue = next
                    warning = nil
                })
                WhenField(term:field,key:token(rule.id,path),readings:readings,accounts:engine.accounts,now:now)
                HStack {
                    if path.count == 2 {
                        Menu("Add to group") {
                            additions { value in ref.wrappedValue.when.change([path[0]]) { $0.children.append(value) } }
                        }.menuStyle(.borderlessButton).fixedSize().disabled(rule.when.leaves.count >= 8)
                    }
                    Spacer()
                    Button("Remove condition") {
                        ref.wrappedValue.when.remove(path)
                        editing = nil
                    }.disabled(rule.when.leaves.count <= 1)
                    Button("Close") { editing = nil; warning = nil }
                }.buttonStyle(.borderless)
    }
    func token(_ id:String,_ path:[Int]) -> String { id+"-"+path.map(String.init).joined(separator:"-") }
    func paths(_ root:WhenTerm) -> [([Int],WhenTerm)] {
        var out = [([Int],WhenTerm)]()
        for (i,t) in root.children.enumerated() {
            if t.children.isEmpty { out.append(([i],t)) }
            else { for (j,c) in t.children.enumerated() { out.append(([i,j],c)) } }
        }
        return out
    }
    func pieces(_ rule:WhenRule,_ root:WhenTerm) -> some View {
        let leaves = paths(root)
        return ForEach(leaves.indices,id:\.self) { index in
            let (path,term) = leaves[index]
            let k = token(rule.id,path)
            let group = root.children[path[0]]
            let selected = editing == k
            let color = look.line("claude").color
            HStack(spacing:sc(4)) {
                if path.count == 1 || path[1] == 0 {
                    if path[0] > 0 { joiner(rule,[],root.join) }
                    if path.count == 2 { Text("(") }
                } else { joiner(rule,[path[0]],group.join) }
                Button { editing = selected ? nil : k } label: {
                    HStack(spacing:sc(5)) {
                        TermMark(term:term)
                        Text(term.label).monospacedDigit().fixedSize(horizontal:false,vertical:true)
                    }.padding(.horizontal,sc(6)).padding(.vertical,sc(3))
                        .background(color.opacity(selected ? 0.21 : 0.085),in:RoundedRectangle(cornerRadius:sc(5)))
                        .overlay(alignment:.bottom) {
                            if selected { Rectangle().fill(color).frame(width:sc(6),height:sc(6)).rotationEffect(.degrees(45)).offset(y:sc(3)) }
                        }
                }.buttonStyle(KitPressStyle())
                if path.count == 2 && path[1]+1 == group.children.count { Text(")") }
            }.opacity(editing?.hasPrefix(rule.id+"-") == true && !selected ? 0.72 : 1)
            if selected { fieldEditor(rule,path,term) }
        }
    }
    func joiner(_ rule:WhenRule,_ path:[Int],_ word:String) -> some View {
        Button(word) { binding(rule).wrappedValue.when.change(path) { $0.flip() } }
            .buttonStyle(.borderless).footerTip("Switch and + or")
    }
}

struct FormActions<Content:View>:View {
    let key:String
    let over:Bool
    @ObservedObject var rows:KeyRows
    @ViewBuilder var content:()->Content
    @FocusState private var active:Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    var body:some View {
        // a hidden menu costs as much to build as a shown one, and an opened row has two for every rule
        if over || active || spoken || rows.focused == key { HStack(spacing:sc(5),content:content).focused($active) }
    }
}

private struct RuleLamp:View {
    let wins,fits:Bool
    let end,sleep:Date?
    @Environment(\.look) var look
    var body:some View {
        let word = end != nil ? "Ended" : sleep != nil ? "Asleep" : wins ? "Deciding" : fits ? "Fits" : "Idle"
        HStack(spacing:sc(3)) {
            if let end { Text(whenTime(end)).foregroundStyle(.secondary); Circle().fill(.secondary).frame(width:sc(7),height:sc(7)) }
            else if let sleep { Text(whenTime(sleep,day:false)); Image(systemName:"moon.fill") }
            else if wins { KitLamp(aspect:.clear) }
            else { Circle().strokeBorder(fits ? look.line("claude").color : Color.secondary.opacity(0.45),lineWidth:fits ? 2 : 1).frame(width:sc(9),height:sc(9)) }
        }.font(.sb(10)).fixedSize().frame(minWidth:sc(12),alignment:.trailing).footerTip(word).accessibilityElement(children:.combine).accessibilityLabel(word)
    }
}

struct TermMark:View {
    let term:WhenTerm
    @Environment(\.look) var look
    var body:some View {
        let ink = look.line("claude").color
        if term.account != nil {
            Image(systemName:"person.crop.circle").font(.sbIcon(11)).foregroundStyle(ink).accessibilityHidden(true)
        } else {
        Canvas { c,s in
            if let schedule = term.schedule, schedule.hours == nil {
                for i in 0..<7 {
                    let active = schedule.weekdays?.contains(PaceWhen.days[i]) ?? true
                    c.fill(Path(ellipseIn:CGRect(x:Double(i)*s.width/7,y:s.height/2-1.5,width:3,height:3)),with:.color(active ? ink : .secondary.opacity(0.3)))
                }
            } else {
                let f = term.meter.map { Double($0.number)/100 } ?? Double(term.schedule?.minute(0) ?? 1440)/1440
                let to = Double(term.schedule?.minute(1) ?? 1440)/1440
                func span(_ a:Double,_ b:Double,_ color:Color) {
                    c.fill(Path(CGRect(x:a*s.width,y:s.height*0.3,width:(b-a)*s.width,height:s.height*0.4)),with:.color(color))
                }
                span(0,1,.secondary.opacity(0.25))
                if term.schedule != nil {
                    if to < f { span(f,1,ink); span(0,to,ink) } else { span(f,to,ink) }
                } else if term.meter?.lt != nil { span(0,f,ink) }
                else if term.meter != nil { span(f,1,ink) }
                else { span(0,1,ink.opacity(0.5)) }
                c.fill(Path(CGRect(x:min(s.width-2,f*s.width),y:0,width:2,height:s.height)),with:.color(ink))
            }
        }.frame(width:sc(28),height:sc(10)).accessibilityHidden(true)
        }
    }
}

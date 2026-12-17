import SwiftUI

struct RailSwitch: ToggleStyle {
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            let ink = look.line(space).color
            Capsule().fill(c.isOn ? ink : Color.clear)
                .overlay(Capsule().strokeBorder(.secondary.opacity(c.isOn ? 0 : 0.65)))
                .overlay(alignment:c.isOn ? .trailing : .leading) {
                    Circle().fill(c.isOn ? Color.white : Color.secondary)
                        .frame(width:sc(9),height:sc(9)).padding(sc(2))
                }
                .frame(width:sc(24),height:sc(13))
                .frame(width:sc(34),height:sc(24)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(.isToggle).accessibilityValue(c.isOn ? "On" : "Off")
    }
}

struct FormLine<Content:View>: View {
    let icon, label:String
    @ViewBuilder var content: () -> Content
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space
    init(_ icon:String,_ label:String,@ViewBuilder content:@escaping ()->Content) {
        self.icon = icon
        self.label = label
        self.content = content
    }
    var body: some View {
        HStack(spacing:sc(5)) {
            Image(systemName:icon).font(.sbIcon(12)).foregroundStyle(look.line(space).color)
                .frame(width:si(17)).accessibilityHidden(true)
            Text(label).font(PT.caption).fixedSize(horizontal:false,vertical:true)
                .frame(width:sw(81),alignment:.leading)
            content().frame(maxWidth:.infinity,alignment:.leading)
        }.frame(minHeight:sc(24))
    }
}

struct FormTitle: View {
    let prompt:String
    @Binding var value:String
    @State var over = false
    @FocusState private var focus:Bool
    var body: some View {
        TextField(prompt,text:$value).textFieldStyle(.plain).font(PT.label.bold())
            .focused($focus).padding(.horizontal,sc(5)).frame(height:sc(24))
            .background(.primary.opacity(focus ? 0.09 : over ? 0.05 : 0),in:RoundedRectangle(cornerRadius:sc(6)))
            .overlay(alignment:.bottom) { Rectangle().fill(.secondary.opacity(focus ? 1 : over ? 0.4 : 0)).frame(height:1) }
            .onHover { over = $0 }
    }
}

struct FormChoice<ID:Hashable>: View {
    let title:String
    let options:[(ID,String,String)]
    @Binding var value:ID
    /// Words too long to stand side by side go in a menu however few there are.
    var menu = false
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space
    var body: some View {
        let ink = look.line(space).color
        if menu || options.count > 4 {
            Menu {
                ForEach(options,id:\.0) { item in
                    Button { value = item.0 } label: { Label(item.1,systemImage:item.0 == value ? "checkmark" : item.2) }
                }
            } label: {
                let chosen = options.first { $0.0 == value }
                HStack(spacing:sc(5)) {
                    Image(systemName:chosen?.2 ?? "list.bullet").foregroundStyle(ink)
                    Text(chosen?.1 ?? title)

                }.padding(.horizontal,sc(7)).frame(height:sc(23)).background(.primary.opacity(0.06),in:Capsule())
            }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                .padding(.horizontal,sc(4)).frame(minHeight:sc(23)).background(.primary.opacity(0.05),in:Capsule())
        } else {
            HStack(spacing:1) {
                ForEach(options,id:\.0) { item in
                    let selected = value == item.0
                    Button { if !selected { value = item.0 } } label: {
                        HStack(spacing:sc(3)) {
                            Image(systemName:item.2).font(.sbIcon(10))
                            Text(item.1).font(.sb(11,weight:.medium)).fixedSize().help(Text(item.1))
                        }.padding(.horizontal,sc(5)).frame(minHeight:sc(21))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .background(ink.opacity(selected ? 0.17 : 0),in:Capsule())
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(title+" "+item.1)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(1).background(.primary.opacity(0.045),in:Capsule()).fixedSize()
        }
    }
}

/// Keyboard, wheel, buttons and typed values share the same limits.
struct FormDial: View {
    let key:String
    let title:String
    @Binding var value:Double
    var range:ClosedRange<Double>
    var step:Double = 1
    var unit = ""
    var clock = false
    /// A length of time in minutes, shown and typed as "2d 12h". The sign is kept and left to the words beside it.
    var span = false
    var integral = false
    var width:CGFloat = 106
    var clear:(()->Void)?
    var empty = false
    var helpText:String?
    @State var over = false
    @State var input:String?
    @FocusState private var focused:Bool
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space

    static func time(_ m:Int) -> String { String(format:"%02d:%02d",m/60,m%60) }
    static func minute(_ text:String) -> Int? {
        let parts = text.split(separator:":",omittingEmptySubsequences:false)
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return h*60+m
    }
    static func length(_ minutes:Int) -> String {
        let m = abs(minutes)
        let parts = [(m/1440,"d"),(m/60%24,"h"),(m%60,"m")].filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }
        return parts.isEmpty ? "0h" : parts.joined(separator:" ")
    }
    static func lengthMinutes(_ text:String) -> Double? {
        let units = ["d":1440.0,"h":60.0,"m":1.0]
        var rest = Substring(text.lowercased().replacingOccurrences(of:",",with:".").filter { !$0.isWhitespace })
        guard !rest.isEmpty else { return nil }
        var total = 0.0
        while !rest.isEmpty {
            let digits = rest.prefix { $0.isNumber || $0 == "." }
            guard let n = Double(digits) else { return nil }
            rest = rest.dropFirst(digits.count)
            guard let unit = rest.first.map({ units[String($0)] }) ?? 60 else { return nil }
            total += n*unit
            rest = rest.drop { $0.isLetter }
        }
        return total
    }
    func limit(_ n:Double) -> Double {
        min(range.upperBound,max(range.lowerBound,integral ? n.rounded() : n))
    }
    var display:String {
        empty ? "" : clock ? Self.time(Int(value)) : span ? Self.length(Int(value)) : value.formatted(.number.grouping(.never).precision(.fractionLength(0...5)))
    }
    func commit(_ text:String) {
        let raw = text.trimmingCharacters(in:.whitespacesAndNewlines)
        if raw.isEmpty { clear?(); return }
        let n = clock ? Self.minute(raw).map(Double.init) : span ? Self.lengthMinutes(raw).map { value < 0 ? -$0 : $0 } : Double(raw.replacingOccurrences(of:",",with:"."))
        if let n, n.isFinite { value = limit(n) }
    }
    func scroll(_ by:Int) { turn(-by) }
    func turn(_ by:Int) {
        if input != nil { finish() }
        let n = value + step*Double(by)
        value = clock ? (n.truncatingRemainder(dividingBy:1440)+1440).truncatingRemainder(dividingBy:1440) : limit(n)
    }
    func scrub(_ fraction:Double) {
        let v = range.lowerBound + (range.upperBound-range.lowerBound)*fraction
        value = limit((v/step).rounded()*step)
    }
    func sign(_ delta:Int) -> some View {
        let stop = !clock && !empty && (delta < 0 ? value <= range.lowerBound : value >= range.upperBound)
        return Button { turn(delta) } label: {
            Image(systemName:delta < 0 ? "minus" : "plus").font(.sbIcon(10,weight:.semibold))
                .frame(width:sc(20),height:sc(24)).contentShape(Rectangle())
        }.buttonStyle(.plain).buttonRepeatBehavior(.enabled).disabled(stop)
            .opacity(stop ? 0.22 : over ? 1 : 0.52).help((delta < 0 ? "Decrease " : "Increase ")+title)
    }
    func finish() {
        if let input, input != display { commit(input) }
        input = nil
    }
    var body:some View {
        let w = sw(width)
        let ink = look.line(space).color
        HStack(spacing:0) {
            sign(-1)
            HStack(spacing:sc(2)) {
                if input != nil {
                    TextField(title,text:Binding(get:{input ?? ""},set:{input = $0}))
                        .textFieldStyle(.plain).multilineTextAlignment(.center).focused($focused)
                        .onAppear { focused = true }.onSubmit { finish() }
                        .onExitCommand { input = nil }
                        .onChange(of:focused) { _,on in if !on { finish() } }
                } else {
                    Text(empty ? title : display).lineLimit(1).minimumScaleFactor(0.72)
                        .foregroundStyle(empty ? Color.secondary : Color.primary)
                }
                if !unit.isEmpty { Text(unit).foregroundStyle(.secondary).fixedSize() }
            }.font(PT.caption).monospacedDigit().frame(maxWidth:.infinity,minHeight:sc(22))
                .contentShape(Rectangle()).onTapGesture { if input == nil { input = display } }
                .accessibilityAction { input = display }
            sign(1)
        }.frame(width:w).background(.primary.opacity(over || focused ? 0.095 : 0.055),in:Capsule())
            .overlay(alignment:.bottom) {
                if !clock && !empty {
                    let share = (value-range.lowerBound)/max(0.00001,range.upperBound-range.lowerBound)
                    Capsule().fill(ink.opacity(over || focused ? 0.85 : 0)).frame(width:max(1,(w-sc(25))*share),height:2)
                        .frame(width:w-sc(25),height:sc(7),alignment:.leading).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:2).onChanged { scrub($0.location.x/(w-sc(25))) })
                }
            }
            .onHover { over = $0 }
            .keyRow(key,RowKeyActions(primary:{input = display},step:turn),name:title)
            .scrollSteps(key,inContent:true,stepper:.slider()) { scroll($0) }
            .help((helpText ?? title)+" · Click to type, scroll or use arrows to step")
    }
}

struct FormDays: View {
    @Binding var days:[String]?
    let reset:Date?
    let zone:TimeZone
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space
    @State private var stroke:(Int,Bool)?
    @State var over:Int?
    static let names = ["Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"]
    static func resetIndex(_ reset:Date?,_ zone:TimeZone) -> Int? {
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = zone
        return reset.map { (cal.component(.weekday,from:$0)+5)%7 }
    }
    func paint(_ a:Int,_ b:Int,_ on:Bool) {
        let before = days ?? PaceWhen.days
        let next = PaceWhen.days.enumerated().compactMap { i,day in
            ((min(a,b)...max(a,b)).contains(i) ? on : before.contains(day)) ? day : nil
        }
        days = next.count == 7 ? nil : next
    }
    func badge(_ i:Int,_ index:Int?)->some View {
        let active = (days ?? PaceWhen.days).contains(PaceWhen.days[i])
        let color = look.line(index == i ? "around" : i > 4 ? "records" : space).color
        let help = Self.names[i]+" · Use "+PaceWhen.days[i].capitalized+" as a start day."+(i == index ? " Weekly reset." : "")
        let circle = Text(String(Self.names[i].prefix(1))).font(.sb(11,weight:.semibold))
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .frame(width:sc(24),height:sc(24))
            .background(color.opacity(active ? 0.36 : 0),in:Circle())
            .overlay(Circle().strokeBorder(color.opacity(active || over == i ? 1 : 0.52),lineWidth:over == i ? 2 : 1))
            .overlay(alignment:.bottom) {
                if index == i { Circle().fill(color).frame(width:sc(3),height:sc(3)).offset(y:sc(1)) }
            }
        return circle.help(Text(help))
            .onHover { over = $0 ? i : nil }
            .accessibilityLabel(Self.names[i]).accessibilityValue(active ? "Selected" : "Off")
            .accessibilityAction { paint(i,i,!active) }
            .focusable().onKeyPress(.space) { paint(i,i,!active); return .handled }
    }
    var body:some View {
        let current = days ?? PaceWhen.days
        let index = Self.resetIndex(reset,zone)
        HStack(spacing:sc(6)) {
            ForEach(0..<7,id:\.self) { i in
                badge(i,index)
            }
        }.overlay(alignment:.bottomTrailing) {
            Rectangle().fill(look.line("records").color).frame(width:sc(54),height:1).offset(y:sc(3))
        }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged { event in
            let i = min(6,max(0,Int((event.location.x+sc(3))/sc(30))))
            let (prior,on) = stroke ?? (i,!current.contains(PaceWhen.days[i]))
            if stroke?.0 != i { paint(prior,i,on); stroke = (i,on) }
        }.onEnded { _ in stroke = nil })
    }
}

struct FormSpan: View {
    let start,end:Double
    var marker:Double?
    var limit:Double?
    var select:((Double,Double)->Void)?
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space
    var body:some View {
        let ink = look.line(space).color
        GeometryReader { g in
            Canvas { c,s in
                let w = s.width, h = s.height
                func run(_ a:Double,_ b:Double,_ color:Color) {
                    let rect = CGRect(x:w*a,y:0,width:max(0,w*(b-a)),height:h)
                    c.fill(Path(rect),with:.color(color))
                }
                run(0,1,.primary.opacity(0.055))
                if end < start { run(start,1,ink.opacity(0.26)); run(0,end,ink.opacity(0.26)) }
                else { run(start,end,ink.opacity(0.26)) }
                for i in 1..<24 {
                    let r = CGRect(x:w*Double(i)/24,y:h*(i%6 == 0 ? 0.5 : 0.8),width:1,height:h)
                    c.fill(Path(r),with:.color(.secondary.opacity(0.45)))
                }
                for n in limit.map({[$0]}) ?? [start,end] {
                    let x = min(w-2,max(0,w*n-1))
                    c.fill(Path(CGRect(x:x,y:0,width:2,height:h)),with:.color(ink))
                }
                if let marker, (0...1).contains(marker) {
                    let x = max(2,min(w-2,w*marker))
                    c.fill(Path(CGRect(x:x-0.5,y:0,width:1,height:h)),with:.color(.primary))
                    c.fill(Path(ellipseIn:CGRect(x:x-2,y:0,width:4,height:4)),with:.color(.primary))
                }
            }.clipShape(RoundedRectangle(cornerRadius:sc(3))).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { v in
                    select?(v.startLocation.x/g.size.width,min(1,max(0,v.location.x/g.size.width)))
                }).allowsHitTesting(select != nil)
        }.frame(height:sc(limit == nil ? 13 : 20))
    }
}

struct FormDate: View {
    let key:String
    @Binding var date:Date
    var zone:TimeZone
    @State private var open = false
    var calendar:Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = zone
        return c
    }
    func move(_ by:Int) { if let d = calendar.date(byAdding:.day,value:by,to:date) { date = d } }
    var body:some View {
        HStack(spacing:sc(3)) {
            Button { move(-1) } label: { Image(systemName:"minus") }.buttonRepeatBehavior(.enabled).help("Previous day")
            Button { open = true } label: {
                HStack(spacing:sc(4)) {
                    Image(systemName:"calendar")
                    Text(date.formatted(Date.FormatStyle(date:.abbreviated,time:.omitted,timeZone:zone)))
                    Image(systemName:"chevron.down").font(.sbIcon(8))
                }.font(PT.caption).monospacedDigit()
            }.help("Choose date").popover(isPresented:$open) {
                DatePicker("Date",selection:$date,displayedComponents:.date).labelsHidden()
                    .datePickerStyle(.graphical).environment(\.timeZone,zone).padding()
                    .onChange(of:date) { _,_ in open = false }
            }
            Button { move(1) } label: { Image(systemName:"plus") }.buttonRepeatBehavior(.enabled).help("Next day")
        }.buttonStyle(.plain).padding(.horizontal,sc(6)).frame(height:sc(24))
            .background(.primary.opacity(0.055),in:Capsule())
            .keyRow(key,RowKeyActions(step:move),name:"Date")
            .scrollSteps(key,inContent:true,stepper:.slider()) { move(-$0) }
    }
    var time:some View {
        FormDial(key:key+"-time",title:"Time",value:Binding(get:{
            Double(calendar.component(.hour,from:date)*60+calendar.component(.minute,from:date))
        },set:{ n in
            if let d = calendar.date(bySettingHour:Int(n)/60,minute:Int(n)%60,second:0,of:date) { date = d }
        }),range:0...1439,step:30,clock:true)
    }
}

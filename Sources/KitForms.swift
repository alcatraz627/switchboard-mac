import SwiftUI

private struct SwitchLockedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// A switch held while a change saves: its knob carries a lock, so it never reads as a plain disabled one.
    var switchLocked: Bool {
        get { self[SwitchLockedKey.self] }
        set { self[SwitchLockedKey.self] = newValue }
    }
}

struct RailSwitch: ToggleStyle {
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space
    @Environment(\.switchLocked) var locked
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            let ink = look.line(space).color
            Capsule().fill(c.isOn ? ink : Color.clear)
                .overlay(Capsule().strokeBorder(.secondary.opacity(c.isOn ? 0 : 0.65)))
                .overlay(alignment:c.isOn ? .trailing : .leading) {
                    Circle().fill(c.isOn ? Color.white : Color.secondary)
                        .overlay { if locked { Image(systemName:"lock.fill").font(.sbIcon(7,weight:.heavy)).fixedSize().foregroundStyle(Color.black.opacity(0.8)) } }
                        .frame(width:sc(9),height:sc(9)).padding(sc(2))
                }
                .frame(width:sc(24),height:sc(13))
                .frame(width:sc(34),height:PT.hit).contentShape(Rectangle())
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
        HStack(spacing:PT.gapS) {
            Image(systemName:icon).font(.sbIcon(12)).foregroundStyle(look.line(space).color)
                .frame(width:si(17)).accessibilityHidden(true)
            Text(label).font(PT.caption).fixedSize(horizontal:false,vertical:true)
                .frame(width:sw(81),alignment:.leading)
            content().frame(maxWidth:.infinity,alignment:.leading)
        }.frame(minHeight:PT.hit)
    }
}

struct FormTitle: View {
    let prompt:String
    @Binding var value:String
    @State var over = false
    @FocusState private var focus:Bool
    var body: some View {
        TextField(prompt,text:$value).textFieldStyle(.plain).font(PT.label.bold())
            .focused($focus).padding(.horizontal,PT.gapXS).frame(height:PT.hit)
            .background(.primary.opacity(focus ? 0.09 : over ? 0.05 : 0),in:RoundedRectangle(cornerRadius:sc(6)))
            .overlay(alignment:.bottom) { Rectangle().fill(.secondary.opacity(focus ? 1 : over ? 0.4 : 0)).frame(height:1) }
            .onHover { over = $0 }
    }
}

/// A free line of the owner's own words, the last thing in an opened row. Its prompt is thin, so an empty one stays quiet.
struct KitWords: View {
    let prompt: String
    @Binding var value: String
    @Environment(\.look) private var look

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: sc(8)) {
            Image(systemName: "quote.opening").font(.sbIcon(9)).foregroundStyle(look.faint.color).frame(width: si(16)).accessibilityHidden(true)
            // a field that grows draws its own prompt in the text's weight and colour, so this one is drawn behind it
            TextField("", text: $value, axis: .vertical)
                .textFieldStyle(.plain).font(PT.caption).lineLimit(1...4).accessibilityLabel(prompt)
                .background(alignment: .leading) {
                    if value.isEmpty { Text(prompt).font(.sb(11.5, weight: .light)).foregroundStyle(look.faint.color).allowsHitTesting(false).accessibilityHidden(true) }
                }
        }
    }
}

/// The gap between a choice's track and its options; the track as a whole is one control high.
private let kitTrackInset: CGFloat = 1

/// What the widest row-form choice below needs to show every word, reported up to its card.
struct ChoiceNeed: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct ChoiceNeedKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// The track width every row-form choice in this card takes, so none shows icons while another shows words.
    var choiceNeed: CGFloat {
        get { self[ChoiceNeedKey.self] }
        set { self[ChoiceNeedKey.self] = newValue }
    }
}

/// Collects the widest choice's need and hands it back down, so one card has one track width.
struct SharedChoiceWidth: ViewModifier {
    @State private var need: CGFloat = 0
    func body(content: Content) -> some View {
        content.environment(\.choiceNeed, need)
            .onPreferenceChange(ChoiceNeed.self) { v in if abs(v - need) > 0.5 { need = v } }
    }
}

/// A choice of two or three named values, each with its icon; four or more go in a menu.
/// The chosen one takes the space's line colour and no other tone, so the control reads the
/// same whatever the words mean. With `width` it is the row form: options of equal width fill
/// that width, and when the words do not fit the unchosen ones shrink to their icons. Without
/// it, the editor form keeps the width its words need. A `menu` or more than four options
/// (unless `width` is set) draws one capsule that opens a list.
struct KitChoice<ID:Hashable>: View {
    let title:String
    let options:[(ID,String,String)]
    @Binding var value:ID
    /// Words too long to stand side by side go in a menu however few there are.
    var menu = false
    /// The width of the row form; nil draws the editor form at its natural width.
    var width:CGFloat?
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space
    @Environment(\.isEnabled) var enabled
    @Environment(\.choiceNeed) var cardNeed

    var body: some View {
        Group {
            if menu || (width == nil && options.count > 4) { menuForm }
            else if let width {
                // a column of PT.control or more is the card's shared track; a narrower one is the icons-only form
                let shared = width >= PT.control
                ViewThatFits(in:.horizontal) {
                    track(spread:true,collapsed:false)
                    track(spread:true,collapsed:true)
                }.frame(width:shared ? max(width,cardNeed) : width)
                .background(alignment:.leading) { if shared { need } }
            } else { track(spread:false,collapsed:false) }
        }.opacity(enabled ? 1 : 0.45)
    }

    /// An unseen copy of the track with every word, measured so the card can size all its choices to the widest.
    private var need: some View {
        track(spread:true,collapsed:false).fixedSize(horizontal:true,vertical:false).hidden().accessibilityHidden(true)
            .background(GeometryReader { g in Color.clear.preference(key:ChoiceNeed.self,value:g.size.width) })
    }

    private func track(spread:Bool,collapsed:Bool) -> some View {
        HStack(spacing:kitTrackInset) {
            ForEach(options,id:\.0) { item in
                KitChoiceOption(title:title,word:item.1,icon:item.2,selected:value == item.0,
                                spread:spread,roomy:!spread,wordShown:!collapsed || value == item.0) {
                    if value != item.0 { value = item.0 }
                }
            }
        }.padding(kitTrackInset).background(.primary.opacity(0.045),in:Capsule()).fixedSize(horizontal:!spread,vertical:true)
    }

    private var menuForm: some View {
        let chosen = options.first { $0.0 == value }
        return Menu {
            ForEach(options,id:\.0) { item in
                Button { value = item.0 } label: { Label(item.1,systemImage:item.0 == value ? "checkmark" : item.2) }
            }
        } label: {
            HStack(spacing:PT.gapXS) {
                Image(systemName:chosen?.2 ?? "list.bullet").font(.sbIcon(10)).foregroundStyle(look.line(space).color)
                Text(chosen?.1 ?? title).font(.sb(11.5,weight:.medium))
                Image(systemName:"chevron.up.chevron.down").font(.sbIcon(8,weight:.semibold)).foregroundStyle(.secondary)
            }.padding(.horizontal,PT.gapS).frame(height:PT.hit).background(.primary.opacity(0.06),in:Capsule())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(title)
    }
}

/// One option of a `KitChoice`: its icon and word, filled with the line colour when chosen.
private struct KitChoiceOption: View {
    let title, word, icon:String
    let selected, spread, roomy, wordShown:Bool
    let pick:()->Void
    @State private var over = false
    @Environment(\.look) var look
    @Environment(\.lineSpace) var space

    var body: some View {
        let ink = look.line(space).color
        Button(action:pick) {
            HStack(spacing:PT.gapXS) {
                Image(systemName:icon).font(.sbIcon(roomy ? 11 : 10)).foregroundStyle(selected ? ink : Color.secondary)
                if wordShown {
                    Text(word).font(.sb(roomy ? 11.5 : 11,weight:.medium)).fixedSize()
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                }
            }
            .padding(.horizontal,spread ? PT.gapXS / 2 : PT.gapXS).frame(minWidth:roomy ? sc(56) : nil,minHeight:PT.hit - 2 * kitTrackInset)
            .frame(maxWidth:spread ? .infinity : nil)
            .background(selected ? ink.opacity(0.17) : over ? look.cardHover.color : Color.clear,in:Capsule())
            .contentShape(Capsule())
        }.buttonStyle(KitPressStyle(radius:sc(12))).onHover { over = $0 }.footerTip(wordShown ? nil : word)
            .accessibilityLabel(title+" "+word).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A preference in three steps, each an icon whose word shows in the panel's foot. It looks like a `KitChoice` with no
/// words, takes a drag across it and the wheel, and is one drawing, since a page holds a dozen of them.
/// Where rules have a say, `now` is what they make of it: that step is filled and the chosen one is outlined.
struct KitLean: View {
    let key: String
    var title = "Preference"
    var now: String?
    @Binding var value: String
    @State private var over: Int?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    static let step: CGFloat = 32

    /// The tone of a preference wherever it is drawn: on its control, in the week and on the board.
    static func tone(_ value: String, _ look: Look, _ space: String) -> Tone {
        value == "less" ? look.tone(.caution) : value == "more" ? look.tone(.clear) : look.line(space)
    }

    var body: some View {
        let options = WhenChoice.appetite, answer = now ?? value
        let width = sw(Self.step), chosen = value
        Canvas { context, size in
            for (i, option) in options.enumerated() {
                let box = CGRect(x: CGFloat(i) * width, y: 0, width: width, height: size.height).insetBy(dx: 1, dy: 1)
                let pill = Path(roundedRect: box, cornerRadius: box.height / 2)
                let tone = Self.tone(option.id, look, space).color
                if answer == option.id { context.fill(pill, with: .color(tone.opacity(0.2))) }
                else if over == i { context.fill(pill, with: .color(look.cardHover.color)) }
                if chosen == option.id, chosen != answer { context.stroke(pill, with: .color(tone.opacity(0.8)), lineWidth: 1) }
                var mark = context.resolve(Image(systemName: option.icon).symbolRenderingMode(.monochrome))
                mark.shading = .color(answer == option.id ? tone : .secondary)
                let side = si(11), scale = side / max(mark.size.width, mark.size.height, 1)
                let drawn = CGSize(width: mark.size.width * scale, height: mark.size.height * scale)
                context.draw(mark, in: CGRect(x: box.midX - drawn.width / 2, y: box.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
            }
        }
        .frame(width: width * 3, height: PT.hit - 2 * kitTrackInset)
        .background(.primary.opacity(0.045), in: Capsule()).contentShape(Capsule())
        .onContinuousHover { p in
            var at: Int?
            if case .active(let l) = p { at = min(2, max(0, Int(l.x / width))) }
            if over != at { over = at }
        }
        .footerTip(over.map { i in options[i].id == chosen && chosen != answer ? "Usual: " + options[i].name : options[i].name })
        .gesture(DragGesture(minimumDistance: 0).onChanged { e in
            let next = options[min(2, max(0, Int(e.location.x / width)))].id
            if next != value { value = next }
        })
        .scrollSteps("lean-scale-" + key, inContent: true, stepper: .slider()) { by in move(-by) }
        .accessibilityElement(children: .ignore).accessibilityLabel(title)
        .accessibilityValue("Now " + answer.capitalized + ". Usual setting " + chosen.capitalized)
        .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
    }

    private func move(_ by: Int) {
        let options = WhenChoice.appetite
        value = options[min(2, max(0, (options.firstIndex { $0.id == value } ?? 1) + by))].id
    }
}

extension KitChoice where ID == String {
    /// A choice among stored words (a policy's options), each drawn with its icon from `Names.optionIcons`.
    init(title:String,words:[String],value:Binding<String>,menu:Bool = false,width:CGFloat? = nil,fallbackIcon:String = "circle") {
        self.init(title:title,options:words.map { ($0,PolicyWords.word(.text($0)),Names.optionIcon($0,fallback:fallbackIcon)) },
                  value:value,menu:menu,width:width)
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
                .frame(width:sc(20),height:PT.hit).contentShape(Rectangle())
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
            HStack(spacing:PT.gapXS) {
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
            }.font(PT.caption).monospacedDigit().frame(maxWidth:.infinity,minHeight:PT.hit)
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
            .frame(width:PT.hit,height:PT.hit)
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
        HStack(spacing:PT.gapS) {
            ForEach(0..<7,id:\.self) { i in
                badge(i,index)
            }
        }.overlay(alignment:.bottomTrailing) {
            Rectangle().fill(look.line("records").color).frame(width:sc(54),height:1).offset(y:sc(3))
        }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged { event in
            let i = min(6,max(0,Int((event.location.x+PT.gapS/2)/(PT.hit+PT.gapS))))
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
        HStack(spacing:PT.gapXS) {
            Button { move(-1) } label: { Image(systemName:"minus") }.buttonRepeatBehavior(.enabled).help("Previous day")
            Button { open = true } label: {
                HStack(spacing:PT.gapXS) {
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
        }.buttonStyle(.plain).padding(.horizontal,PT.gapS).frame(height:PT.hit)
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

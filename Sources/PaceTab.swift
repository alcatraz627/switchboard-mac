import SwiftUI

struct PaceTab: View {
    static let blocksKey = "ops.weekpace_blocks"
    static let overrideRow = "usage-pace-override"
    @ObservedObject var policy: PolicyStore
    let now: Date
    @ObservedObject var store = PaceStore.shared
    @Environment(\.look) var look
    @State private var showTrial = false
    @State private var showDates = false

    var plan: PacePlan { store.bank.plan }
    var rules: [PaceRule] { plan.rules ?? [] }
    var body: some View {
        // the chart stays in sight while the rules under it are edited
        KitBoardPage(gap:sc(9)) {
            if let warning = store.saved?.warning { notice(warning) }
            if let error = store.error {
                notice("Last preview · "+error)
                Button("Retry") { if store.saved == nil { store.resetLoad() } else { store.preview() } }
            }
            if store.saved != nil {
                board.id("pace-board")
            } else if store.error == nil { ProgressView("Reading Pace").controlSize(.small) }
        } rows: {
            if store.saved != nil {
                if let old = plan.legacy { imported(old) }
                else {
                    if rules.isEmpty { usual }
                    ruleList
                    if !rules.isEmpty { usual }
                }
                history
                timer
            }
        }.disabled(store.busy)
            .onAppear { store.refresh(now:now) }
            .onChange(of:now) { _, date in store.refresh(now:date) }
    }
    func notice(_ message:String) -> some View {
        Label(message,systemImage:"exclamationmark.circle")
            .font(PT.caption).foregroundStyle(look.word(.caution).color).fixedSize(horizontal:false,vertical:true)
    }
    var board: some View {
        KitCard(board:true) {
            VStack(spacing:0) {
                VStack(spacing:sc(8)) {
                    HStack(spacing:sc(6)) {
                        menu
                        if store.draft { Text("Draft").font(PT.caption).foregroundStyle(look.word(.changed).color) }
                        Spacer(minLength:0)
                        if let legacy = plan.legacy {
                            Text(legacy.mode == "overnight" ? "In blocks" : legacy.mode.capitalized).font(PT.label)
                        } else {
                            KitChoice(title:"Mode",options:[("off","Off","pause"),("in_blocks","In blocks","clock"),("always","Always","infinity")],
                                       value:Binding(get:{plan.mode ?? "off"},set:{ mode in store.edit { $0.mode = mode } }))
                                .footerTip("When Pace applies")
                        }
                    }
                    rangeControls
                    if let out = store.output { PacePlot(store:store,result:out) }
                }.padding(.horizontal,sc(11)).padding(.vertical,sc(10))
                if let out = store.output {
                    KitRule()
                    reading(out)
                }
            }
        }
    }
    var menu: some View {
        Menu {
            ForEach(store.bank.schedules.keys.sorted(),id:\.self) { id in
                Button(store.bank.schedules[id]?.name ?? "") {
                    store.bank.active = id; store.open = nil; store.preview()
                }
            }
            Divider()
            Button("New schedule") {
                FoldMemory.shared.reveal("pace::Usual pace")
                store.select(PacePlan())
            }
            Button("Save copy") { store.select(plan.copyForEditing()) }
            Button("Undo last apply") { store.undo() }.disabled(store.saved?.previous == nil)
            Toggle("Show saved aim",isOn:Binding(get:{store.comparing},set:{ store.comparing = $0; store.preview() }))
        } label: { Text(plan.name).font(PT.title).lineLimit(1) }
        .menuStyle(.borderlessButton).footerTip("Try another schedule")
    }
    func pan(_ delta:Int) {
        guard let out = store.output else { return }
        let n = store.zoom == "Week" ? 7 : store.zoom == "Day" ? 1 : store.days
        let t = store.calendar.date(byAdding:.day,value:delta*n,to:Date(timeIntervalSince1970:out.current.at))!.timeIntervalSince1970
        store.cursor = t
        store.preview()
    }
    var rangeControls: some View {
        HStack(spacing:sc(6)) {
            KitChoice(title:"Show",options:[("Day","Day","sun.max"),("Days","Days","square.stack"),("Week","Week","calendar")],
                       value:Binding(get:{store.zoom},set:{ store.show($0) }))
                .footerTip("How much to show")
            Spacer(minLength:0)
            if let out = store.output {
                Button { pan(-1) } label: { Image(systemName:"chevron.left") }.footerTip("Previous dates")
                Button(store.label(out.lo,"MMM d") + (store.zoom == "Day" ? "" : "–"+store.label(out.hi-1,"d"))) { showDates.toggle() }
                    .footerTip("Choose dates").popover(isPresented:$showDates) {
                        PaceWhere(store:store).environment(\.look,look)
                    }
                Button { pan(1) } label: { Image(systemName:"chevron.right") }.footerTip("Next dates")
            }
            Button("Now") { store.cursor = nil; store.trial = nil; store.preview() }
                .footerTip("Back to now")
        }.font(PT.caption).buttonStyle(.borderless)
    }
    @ViewBuilder func reading(_ out:PaceOutput) -> some View {
        let c = out.current
        let word = ["ok":"Clear","quiet":"No rules cover these hours","unknown":"No reading","slow":"Slowing","over":"Past aim","stop":"Stop","off":"Pressure paused"][c.zone] ?? ""
        VStack(spacing:sc(4)) {
            HStack(spacing:sc(5)) {
                KitLamp(aspect:c.zone == "stop" ? .stop : ["over","slow"].contains(c.zone) ? .caution : c.zone == "ok" ? .clear : .idle)
                Text(store.label(c.at,"EEE HH:mm")).font(PT.label.bold())
                Spacer(minLength:0)
                Button((store.trial != nil ? "Trial " : (out.age ?? 0) > 1800 ? "At least " : c.at > out.now ? "Projected " : "") + (c.pct.map { paceFigure($0)+"%" } ?? "Try %")) { showTrial.toggle() }
                    .buttonStyle(.borderless).footerTip("Try another reading")
                    .popover(isPresented:$showTrial) {
                        HStack {
                            FormDial(key:"trial",title:"Trial",value:Binding(get:{store.trial ?? c.pct ?? 0},set:{store.trial = $0; store.preview()}),range:0...100,unit:"%")
                            Button("Clear") { store.trial = nil; store.preview() }
                        }.padding()
                    }
                Text(word)
                if c.active, let pressure = c.pressure { Text("· "+paceFigure(100*max(0,min(1,pressure)))+"% pressure") }
            }.font(PT.caption).padding(.horizontal,sc(11)).padding(.top,sc(7))
            if c.active || c.zone == "off" {
                HStack(spacing:sc(5)) {
                    mark("Slows",c.start,nil)
                    Spacer(minLength:0)
                    mark("Aim",c.aim,.caution)
                    if c.active, let stop = c.limit {
                        Text("↔ "+paceFigure(stop-c.aim)+" pt").font(PT.caption.bold())
                            .padding(.horizontal,sc(6)).padding(.vertical,sc(3))
                            .background(look.word(.caution).color.opacity(0.14),in:Capsule())
                            .footerTip("Room before Stop")
                        mark("Stop",stop,.stop)
                    } else {
                        Spacer()
                        Text(c.active ? "Stop off" : "Preview only").font(PT.caption)
                    }
                }.padding(.horizontal,sc(11))
            }
            if c.name != plan.name { Text("Using "+c.name).font(PT.caption.bold()) }
            if store.zone.secondsFromGMT(for:Date(timeIntervalSince1970:out.lo)) != store.zone.secondsFromGMT(for:Date(timeIntervalSince1970:out.hi-1)) {
                Text(store.label(out.lo,"zzz Z")+" → "+store.label(out.hi-1,"zzz Z")).font(PT.caption)
            }
            if out.assumed { notice("No current meter. Assuming this reset week.") }
            ForEach(c.warnings,id:\.self) { notice($0) }
            if !c.trace.isEmpty {
                KitAside(icon:"function",words:c.trace.last.flatMap { c.trace.count > 1 ? $0.name : nil } ?? "Usual pace",lines:c.trace.enumerated().map { i,t in
                    .init(name:"\(i+1). "+t.name,detail:paceFigure(t.before)+" → "+paceFigure(t.after)+"%"+(t.weight < 1 ? " · "+paceFigure(t.weight*100)+"% blend" : ""))
                },figure:AnyView(moved(c))).footerTip("What each rule changed")
            } else { Text(c.name+" · "+plan.zone).font(PT.caption).foregroundStyle(.secondary) }
        }.padding(.bottom,sc(4))
    }
    /// What the last rule did to the aim, as the two figures.
    func moved(_ c:PaceReading) -> some View {
        let t = c.trace.last
        return HStack(spacing:sc(4)) {
            if let t, c.trace.count > 1, t.after != t.before {
                Text(t.before.formatted(.number.precision(.fractionLength(0...1)))).foregroundStyle(.secondary)
                Image(systemName:"arrow.right").font(.sbIcon(8.5)).foregroundStyle(.secondary)
            }
            Text(paceFigure(t?.after ?? c.aim)+"%").fontWeight(.semibold)
        }.font(PT.caption).monospacedDigit()
    }
    func mark(_ label:String,_ value:Double,_ aspect:Aspect?) -> some View {
        HStack(spacing:sc(4)) {
            Text(label).font(PT.caption).foregroundStyle(.secondary)
            Text(paceFigure(value)+"%").font(PT.figure(18)).foregroundStyle(aspect.map { look.word($0).color } ?? Color.primary)
        }.help(label == "Stop" ? "Ask agents to stop at a safe point." : label == "Aim" ? "Weekly usage to finish by." : "Reminders start here.")
    }
    func imported(_ old:LegacyPace) -> some View {
        KitCard {
            KitRow(name:"Imported pace",detail:plan.zone+" · "+old.blocks,detailLines:3,control:{
                Button("Edit a copy") { store.select(plan.copyForEditing()) }
            }).controlWidth(98)
            KitRule()
            Text("This keeps the original hours and rounding. A copy caps Stop at 100% and starts without the daily step or timers. Compare the saved aim before applying.")
                .font(PT.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(sc(10))
        }
    }
    var ruleList: some View {
        KitFoldSection(title:"Rules",icon:"list.number",count:rules.count,trailing:{
            Button {
                var rule = PaceRule()
                let at = store.output?.current.at ?? now.timeIntervalSince1970
                rule.when.hours = [store.label(at,"HH:00"), store.label(at+10800,"HH:00")]
                FoldMemory.shared.reveal("pace::Rules")
                store.open = rule.id
                store.edit { $0.rules?.insert(rule,at:0) }
            } label: { Label("Add rule",systemImage:"plus") }
            .font(PT.caption).buttonStyle(.borderless).disabled(rules.count >= 64).footerTip("Add at the cursor")
        }) {
            if !rules.isEmpty {
                KitCard {
                    ForEach(Array(rules.enumerated()),id:\.element.id) { i,rule in
                        if i > 0 { KitRule() }
                        row(rule,i).revealFlash("pace-"+rule.id).id("pace-"+rule.id)
                    }
                }
            }
        }
    }
    func row(_ rule:PaceRule,_ i:Int) -> some View {
        let expanded = store.open == rule.id
        let toggle: () -> Void = { store.open = expanded ? nil : rule.id }
        // a rule named after its hours does not say them twice
        let hours = rule.when.hours?.joined(separator:" to ") == rule.name && rule.when.weekdays == nil && rule.when.dates == nil
        let detail = [hours ? nil : rule.when.summary,rule.slowdown?.width.map { "Slow "+paceFigure($0)+" pt" }].compactMap { $0 }.joined(separator:" · ")
        return VStack(spacing:0) {
            Button(action:toggle) {
                KitRow(key:"pace-"+rule.id,keys:RowKeyActions(primary:toggle,isOpen:{expanded},setOpen:{ if $0 != expanded { toggle() } }),
                       mark:.symbol(i < 50 ? "\(i+1).circle" : "number.circle"),name:rule.name,detail:detail,detailLines:2,
                       state:KitState(rule.effect,dim:!rule.enabled))
                    .dimmedName(!rule.enabled)
                    .trailing(Image(systemName:expanded ? "chevron.down" : "chevron.right").font(.sbIcon(9)).foregroundStyle(.secondary))
            }.buttonStyle(KitPressStyle()).footerTip("Higher rules win")
            KitFold(expanded) {
                KitRule()
                PaceRuleEditor(rule:Binding(get:{store.bank.plan.rules?.first(where:{$0.id == rule.id}) ?? rule},set:{ next in
                    store.edit { if let j = $0.rules?.firstIndex(where:{$0.id == rule.id}) { $0.rules?[j] = next } }
                }),store:store)
            }
        }
    }
    func bind<T>(_ key:WritableKeyPath<PacePlan,T>) -> Binding<T> {
        Binding(get:{plan[keyPath:key]},set:{ value in store.edit { $0[keyPath:key] = value } })
    }
    var usual: some View {
        let base = plan.base ?? PaceBase()
        return KitFoldSection(title:"Usual pace",icon:"chart.line.uptrend.xyaxis",words:base.aim.summary) {
            KitCard {
                VStack(alignment:.leading,spacing:sc(8)) {
                    FormLine("textformat","Schedule name") {
                        FormTitle(prompt:"Name",value:bind(\.name)).footerTip("The schedule's name")
                    }
                    FormLine("globe","Time zone") {
                        ZoneChoice(zone:bind(\.zone)).footerTip("Hours follow this clock")
                    }
                    KitRule()
                    PaceNumberEditor(aim:Binding(get:{base.aim},set:{ a in store.edit { $0.base?.aim = a } }),base:true,step:store.output?.current.trace.first)
                    FormLine("arrow.left.and.right","Aim range") {
                        HStack(spacing:sc(4)) {
                            ForEach(0..<2,id:\.self) { i in
                                if i == 1 { Text("–") }
                                FormDial(key:"aim-\(i)",title:i == 0 ? "Min" : "Max",value:Binding(
                                    get:{store.bank.plan.aim_range?[i] ?? 1},set:{ n in store.edit { $0.aim_range?[i] = n } }),
                                    range:1...100,unit:"%",width:100)
                            }
                        }
                    }
                    if let r = plan.aim_range {
                        FormSpan(start:r[0]/100,end:r[1]/100,marker:base.aim.value.map { $0/100 })
                            .padding(.leading,sw(108))
                    }
                    KitRule()
                    FormLine("speedometer","Slow over") {
                        HStack {
                            FormDial(key:"slow",title:"Slow over",value:Binding(get:{store.bank.plan.base?.slowdown.width ?? 5},
                                set:{ n in store.edit { $0.base?.slowdown.width = n } }),range:1...30,unit:"pt")
                            Canvas { c,s in
                                let start = 1-(base.slowdown.width ?? 5)/30
                                var line = Path()
                                line.move(to:CGPoint(x:0,y:s.height))
                                for i in 0...24 {
                                    let f = Double(i)/24
                                    line.addLine(to:CGPoint(x:s.width*(start+(1-start)*f),y:s.height*(1-pow(f,base.slowdown.power ?? 1))))
                                }
                                c.stroke(line,with:.color(look.line("claude").color),lineWidth:2)
                            }.frame(height:sc(17)).padding(sc(3)).background(.primary.opacity(0.045))
                        }
                    }
                    FormLine("waveform.path","Pressure") {
                        KitChoice(title:"Pressure",options:[(1.0,"Steady","line.diagonal"),(2.0,"Gentle at first","waveform.path")],
                            value:Binding(get:{base.slowdown.power ?? 1},set:{ n in store.edit { $0.base?.slowdown.power = n } }))
                            .footerTip("How fast pressure builds")
                    }
                    FormLine("stop.circle","Stop line") {
                        KitToggle(isOn:Binding(get:{plan.stop ?? true},set:{ on in store.edit { $0.stop = on } }))
                            .accessibilityLabel("Stop line").footerTip("Agents stop at this line")
                    }
                }.font(PT.caption).sbControlSize(.small).padding(sc(11))
            }
        }.id("pace-settings")
    }
    var history: some View {
        KitFoldSection(title:"Past weeks",icon:"clock.arrow.circlepath") {
            VStack(spacing:sc(6)) {
                KitCard {
                    HStack(spacing:PT.gapS) {
                        Image(systemName:"play.circle").font(.sbIcon(12)).foregroundStyle(look.line("claude").color).frame(width:si(17))
                        Text("Replay a week").font(PT.label)
                        Spacer(minLength:0)
                        if let weeks = store.streams {
                            if weeks.isEmpty { Text("None recorded").font(PT.caption).foregroundStyle(.secondary) }
                            else {
                                KitPick(key:"pace-week",title:"Weeks this Mac recorded",items:{ weeks.prefix(12).map { w in
                                    KitPickItem(icon:"calendar",title:span(w),detail:"\(w.rows.count) readings"+(w.rows.last.map { " · ended at "+paceFigure($0.last ?? 0)+"%" } ?? "")) { store.play(w) }
                                } }) { over in
                                    HStack(spacing:sc(5)) {
                                        Text(store.replay.map(span) ?? "Choose").font(.sb(11,weight:.medium))
                                        Image(systemName:"chevron.down").font(.sbIcon(8,weight:.semibold)).foregroundStyle(.secondary)
                                    }.padding(.horizontal,sc(9)).frame(height:PT.hit).background(.primary.opacity(over ? 0.1 : 0.06),in:Capsule())
                                }
                            }
                        } else if store.streamsFailed {
                            KitStatus(aspect:.caution,word:"Not read")
                            KitIconButton(icon:"arrow.clockwise",tip:"Read again") { store.loadStreams() }
                        } else { ProgressView().controlSize(.mini) }
                    }.padding(.horizontal,sc(11)).padding(.vertical,sc(5))
                }
                if let week = store.replay { replayCard(week) }
            }
        }.onAppear { store.loadStreams() }
    }
    func span(_ w:PaceStream) -> String { store.label(w.reset-7*86400,"MMM d")+" – "+store.label(w.reset,"MMM d") }
    /// The replay, on a card of its own under the list it was picked from.
    func replayCard(_ week:PaceStream) -> some View {
        KitCard {
            VStack(alignment:.leading,spacing:sc(8)) {
                HStack(spacing:PT.gapS) {
                    Text("Replay").font(.sb(10,weight:.bold)).foregroundStyle(look.word(.changed).color)
                        .padding(.horizontal,sc(7)).padding(.vertical,sc(2)).background(look.word(.changed).color.opacity(0.14),in:Capsule())
                    Text(span(week)).font(PT.label.weight(.semibold))
                    Spacer(minLength:0)
                    KitIconButton(icon:"xmark",tip:"Close the replay") { store.play(nil) }
                }
                if let out = store.replayed {
                    PacePlot(store:store,result:out,still:true)
                    if let rows = out.history, let row = rows.first {
                        // one set of figures while the draft would have done the same as the saved schedule
                        let same = rows.dropFirst().allSatisfy { $0.first == row.first && $0.stop == row.stop && $0.left == row.left }
                        ForEach(same ? 0..<1 : rows.indices,id:\.self) { i in
                            let r = rows[i], at = { (t:Double?) in t.map { store.label($0,"EEE HH:mm") } ?? "Never" }
                            if !same { Text(i == 0 ? "Saved schedule" : "Draft").font(PT.caption.weight(.semibold)) }
                            HStack(alignment:.top,spacing:PT.gap) {
                                KitFact(label:"Slowing from",value:at(r.first))
                                KitFact(label:"Stop from",value:at(r.stop))
                                KitFact(label:"Left at Stop",value:r.left.map { paceFigure($0)+" pt" } ?? "None")
                            }
                        }
                        let incomplete = week.reset <= now.timeIntervalSince1970 && week.reset-row.last > 1800
                        HStack(alignment:.top,spacing:PT.gap) {
                            KitFact(label:incomplete ? "Unused at most" : "Unused",value:paceFigure(row.unused)+" pt")
                            KitFact(label:"Gaps in readings",value:"\(row.gaps)")
                            Color.clear.frame(maxWidth:.infinity,maxHeight:0)
                        }
                    }
                } else if store.replayError == nil { ProgressView().controlSize(.small).frame(maxWidth:.infinity,minHeight:sc(130)) }
                if let e = store.replayError { notice(e) }
            }.padding(.horizontal,sc(11)).padding(.vertical,sc(9))
        }.revealFlash("pace-replay")
    }
    var timer: some View {
        VStack(alignment:.leading) {
            if let o = store.bank.override, o.end_at > now.timeIntervalSince1970 {
                HStack {
                    Text(o.schedule.name+" until "+store.label(o.end_at,"MMM d HH:mm")+", then "+plan.name)
                    Spacer()
                    Button("End now") { store.bank.override = nil; store.preview() }
                }
            }
            HStack {
                if let out = store.output {
                    Label("Reset "+store.label(out.reset,"EEE HH:mm")+" · "+plan.zone,systemImage:"arrow.clockwise").foregroundStyle(.secondary)
                }
                Spacer()
                WhenButton(title:"Use this schedule until",presets:WhenPreset.long,extra:[],onPick:{ t,_ in store.until = t; store.preview() }) {
                    Label("Use until…",systemImage:"hourglass")
                }.footerTip("Then the saved one returns")
            }
            if let until = store.until {
                HStack {
                    Text("Until "+store.label(until.timeIntervalSince1970,"MMM d HH:mm")+" · Returns to "+(store.saved?.bank.plan.name ?? ""))
                    if let r = plan.aim_range { Text(paceFigure(r[0])+"–"+paceFigure(r[1])+"%") }
                    Button("For good") { store.until = nil; store.preview() }
                }
            }
        }.font(PT.caption).padding(.horizontal,sc(3))
    }
}

/// Where the chart looks: the day, the time, and how many days, one under the other.
struct PaceWhere:View {
    @ObservedObject var store:PaceStore
    var body:some View {
        let at = Binding(get:{Date(timeIntervalSince1970:store.cursor ?? store.output?.current.at ?? Date().timeIntervalSince1970)},set:{
            store.cursor = $0.timeIntervalSince1970; store.preview()
        })
        VStack(alignment:.leading,spacing:PT.gapS) {
            KitMonth(date:at,zone:store.zone)
            KitRule()
            FormLine("clock","Time") { FormDate(key:"cursor",date:at,zone:store.zone).time }
            if store.zoom == "Days" {
                FormLine("square.stack","Show") {
                    FormDial(key:"pace-days",title:"Days",value:Binding(get:{ Double(store.days) },set:{ store.show("Days",days:Int($0)) }),range:2...6,unit:"days",integral:true)
                }
            }
        }.padding(PT.gap)
    }
}

/// Build the long list only when the schedule’s clock is opened.
private struct ZoneChoice:View {
    @Binding var zone:String
    @State private var open = false
    @State private var query = ""
    var body:some View {
        Button { query = ""; open = true } label: {
            HStack { Text(zone.replacingOccurrences(of:"_",with:" ")); Image(systemName:"chevron.down").font(.sbIcon(9)) }
                .padding(.horizontal,sc(8)).frame(minHeight:sc(23)).background(.primary.opacity(0.055),in:Capsule())
        }.buttonStyle(.plain).popover(isPresented:$open) {
            VStack {
                TextField("Find a time zone",text:$query).textFieldStyle(.plain)
                ScrollView {
                    LazyVStack(alignment:.leading) {
                        ForEach(Array(Set(TimeZone.knownTimeZoneIdentifiers+[zone,"Asia/Kolkata","UTC"])).sorted().filter {
                            query.isEmpty || $0.localizedCaseInsensitiveContains(query.replacingOccurrences(of:" ",with:"_"))
                        },id:\.self) { z in
                            Button(z.replacingOccurrences(of:"_",with:" ")) { zone = z; open = false }.buttonStyle(KitPressStyle())
                        }
                    }
                }
            }.padding().frame(width:sw(250),height:sc(260))
        }
    }
}

import AppKit
import SwiftUI

/// Exercise the production tab before the normal app delegate or snapshot loader exists.
func runPaceFixtures() throws {
    let args = CommandLine.arguments
    let dir = URL(fileURLWithPath:args.last!)
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.appendingPathComponent("pace-"+UUID().uuidString)
    try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    let engine = URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("engine")
    PolicyCLI.script = engine.appendingPathComponent("scripts/pol/pol.sh").path
    try fm.copyItem(at:engine.appendingPathComponent("policy/registry.json"),to:scratch.appendingPathComponent("registry.json"))
    PolicyCLI.extraEnv = ["POL_ROOT":scratch.path,"HOME":scratch.path,
                          "USAGE5H_LIMITS":scratch.appendingPathComponent("limits").path,
                          "WEEKPACE_HISTORY":scratch.appendingPathComponent("history").path]
    let checks = probePace()+probeDrafts(paceOnly:true)
    checks.forEach { print($0) }
    precondition(!checks.contains { $0.hasPrefix("FAIL") })
    let store = PaceStore.shared
    let policy = PolicyStore()
    func wait(_ line: Int = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline && !condition() { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
        if !condition() {
            print("Timeout at",line,store.error as Any,policy.failures[Drafts.row] as Any,store.busy,Drafts.shared.batches)
            exit(1)
        }
    }
    store.refresh(now:Date())
    wait { store.saved != nil }
    precondition(store.bank.plan.legacy != nil)
    store.select(PacePlan())
    wait { Drafts.shared.scheduleReady }
    precondition(store.draft && store.output?.current.zone == "off")
    Drafts.shared.reset()
    wait { store.bank.plan.legacy != nil && !store.draft && Drafts.shared.scheduleReady }
    print("ok   new schedule is Off and Reset restores imported pace")

    let start = ISO8601DateFormatter().date(from:"2026-12-14T14:30:00Z")!.timeIntervalSince1970
    let end = start+604800, now = start+42*3600
    func line(_ x:Double,_ y:Double,_ op:String? = "add") -> PaceNumber {
        PaceNumber(shape:"line",op:op,basis:op == nil ? "week" : "block",points:[[0,x],[1,y]])
    }
    let wd = Array(PaceWhen.days.prefix(5))
    let day = PaceRule(id:"day",name:"Working days",when:PaceWhen(hours:["08:00","20:00"],weekdays:wd),aim:line(0,4))
    let night = PaceRule(id:"night",name:"Working nights",when:PaceWhen(hours:["20:00","08:00"],weekdays:wd),aim:line(4,0))
    let weekend = PaceRule(id:"weekend",name:"Weekend daytime",when:PaceWhen(hours:["08:00","20:00"],weekdays:["sat","sun"]),aim:PaceNumber(op:"add",value:4),blend:PaceBlend(in_minutes:120,out_minutes:120))
    let last = PaceRule(id:"last",name:"Last day",when:PaceWhen(until_reset_hours:PaceBounds(max_exclusive:24)),aim:line(0,4),slowdown:PaceSlow(width:6),blend:PaceBlend(in_minutes:120))
    let base = PaceBase(aim:line(8,92,nil),slowdown:PaceSlow(width:2,power:1))
    let plan = PacePlan(name:"Working week",zone:"Asia/Kolkata",mode:"always",base:base,rules:[last,weekend,night,day])
    store.select(plan)
    let rows = (0...168).map { i -> [Double] in [start+Double(i)*900, floor(Double(i)*30/168)] }
    store.fixture = PaceRequest(bank:store.bank,reset:end,now:now,rate:0.42,meter:["pct":30,"age_s":0,"reset":end],rows:rows)
    store.preview()
    wait { Drafts.shared.scheduleReady }
    precondition(store.output?.current.aim == 31 && store.output?.current.pressure == 0.5)
    print("ok   composed week preview")
    Drafts.shared.apply(policy)
    wait { Drafts.shared.batches == 0 }
    precondition(store.saved?.bank.revision == 1 && !store.draft,policy.failures[Drafts.row] ?? "Write failed")
    print("ok   Apply through copied writer, revision 1, aim 31%, pressure 50%")
    store.edit { $0.base?.aim = PaceNumber(shape:"formula",fallback:45,text:"week") }
    wait { store.error != nil }
    precondition(!Drafts.shared.scheduleReady)
    store.reset()
    wait { Drafts.shared.scheduleReady }
    print("ok   invalid formula prevents Apply")
    store.edit { $0.base?.aim = PaceNumber(value:60) }
    store.edit { $0.base?.aim = PaceNumber(value:61) }
    wait { Drafts.shared.scheduleReady }
    precondition(store.output?.current.aim == 63)
    store.reset()
    wait { Drafts.shared.scheduleReady }
    print("ok   later request wins, Reset discards both edits")
    let file = scratch.appendingPathComponent("policy.json")
    let original = try Data(contentsOf:file)
    try Data("{".utf8).write(to:file)
    let recovered = PolicyCLI.run(["get","ops.weekpace_schedule","Asia/Kolkata"])
    let bad = try JSONDecoder().decode(PaceLoad.self,from:Data(recovered.out.utf8))
    precondition(bad.bank.revision == 1 && bad.warning != nil)
    try original.write(to:file)
    print("ok   unreadable store uses the committed schedule")
    let saved = store.saved!
    let states = ["rest","open","overlap","one-off","draft","unreadable","stop-off","paused","many"]
    for state in states {
        store.saved = state == "unreadable" ? bad : saved
        store.bank = saved.bank
        store.open = nil
        store.trial = 30
        store.cursor = now
        switch state {
        case "open": store.open = "day"
        case "overlap":
            store.bank.plan.rules?.insert(PaceRule(id:"lunch",name:"Lunch limit",when:PaceWhen(hours:["12:00","16:00"]),aim:PaceNumber(op:"min",value:30)),at:0)
            store.open = "lunch"
        case "one-off":
            let date = "2026-12-16"
            let once = PaceWhen(hours:["22:00","02:00"],dates:[date,date])
            store.bank.plan.rules?.insert(PaceRule(id:"once",name:"One night",when:once,aim:PaceNumber(op:"set",value:48),blend:PaceBlend(in_minutes:60,out_minutes:60)),at:0)
            store.open = "once"; store.cursor = now+9*3600; store.trial = 47
        case "draft": store.bank.plan.rules?[3].aim = line(0,12)
        case "stop-off": store.bank.plan.stop = false
        case "paused": store.bank.plan = PacePlan(zone:"Asia/Kolkata")
        case "many":
            for n in 1...8 {
                store.bank.plan.rules?.insert(PaceRule(name:"Review \(n)",when:PaceWhen(hours:[PaceSpan.clock(n),PaceSpan.clock(n+1)]),aim:PaceNumber(op:"add",value:1)),at:0)
            }
        default: break
        }
        let began = CFAbsoluteTimeGetCurrent()
        store.preview()
        wait { Drafts.shared.scheduleReady }
        print(state,"preview incl debounce ms",Int((CFAbsoluteTimeGetCurrent()-began)*1000))
        let current = store.output!.current
        print(state,"cursor",current.aim,current.limit as Any)
        if state == "one-off" { precondition(current.aim == 48) }
        if state == "overlap" { precondition(current.aim == 30 && current.trace.count == 3) }
        if state == "draft" { precondition(current.aim == 35) }
        if state == "stop-off" || state == "paused" { precondition(store.output!.points.allSatisfy { $0.limit == nil }) }
        FoldMemory.shared.preview("pace::Rules",folded:false)
        FoldMemory.shared.preview("pace::Usual pace",folded:state != "paused")
        FoldMemory.shared.preview("pace::Past weeks",folded:true)
        for size in UISize.allCases {
            UIScale.override = size
            for theme in ["dark","light"] {
                try autoreleasepool {
                    let suffix = size == .sm ? "" : "-"+size.rawValue
                    let url = dir.appendingPathComponent(state+"-"+theme+suffix+".png")
                    let appearance = NSAppearance(named:theme == "dark" ? .darkAqua : .aqua)!
                    let begin = CFAbsoluteTimeGetCurrent()
                    let root = VStack(spacing:0) {
                        PaceTab(policy:policy,now:Date(timeIntervalSince1970:now))
                        if store.draft { DraftActions(policy:policy).padding(PT.gap) }
                    }.frame(width:PT.width).environment(\.foldScope,"pace").environment(\.lineSpace,"claude")
                        .background(Color(nsColor:.windowBackgroundColor)).environment(\.controlActiveState,.key)
                    let host = NSHostingView(rootView:root)
                    host.appearance = appearance
                    host.safeAreaRegions = []
                    host.frame = NSRect(origin:.zero,size:host.fittingSize)
                    let window = NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
                    window.appearance = appearance
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                    host.frame = NSRect(origin:.zero,size:host.fittingSize)
                    window.setContentSize(host.frame.size)
                    host.layoutSubtreeIfNeeded()
                    host.displayIfNeeded()
                    precondition(!window.isVisible && host.bounds.width == PT.width)
                    let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                    host.cacheDisplay(in:host.bounds,to:rep)
                    print(url.lastPathComponent,host.bounds.size,"build+draw ms",String(format:"%.2f",(CFAbsoluteTimeGetCurrent()-begin)*1000))
                    try rep.representation(using:.png,properties:[:])!.write(to:url,options:.atomic)
                    if state == "open" && size == .sm && theme == "light" {
                        var samples = [Double](), layout = [Double]()
                        let plot = PacePlot(store:store,result:store.output!)
                        store.grip.index = 0
                        for i in 1...24 {
                            let t = CFAbsoluteTimeGetCurrent()
                            let time = now-21600+Double(i)*60
                            store.grip.move(to:time) { plot.adjust(0,time) }
                            host.layoutSubtreeIfNeeded()
                            host.displayIfNeeded()
                            layout.append((CFAbsoluteTimeGetCurrent()-t)*1000)
                            host.cacheDisplay(in:host.bounds,to:rep)
                            samples.append((CFAbsoluteTimeGetCurrent()-t)*1000)
                        }
                        precondition(store.grip.position == now-21600+24*60)
                        plot.adjust(0,store.grip.position!)
                        store.grip.finish()
                        store.grip.index = nil
                        precondition(store.bank.plan.rules?[3].when.hours?[0] == "08:24")
                        print("handle update + layout + displayIfNeeded ms median", layout.sorted()[12],"p95",layout.sorted()[22])
                        print("handle update + offscreen redraw ms median",samples.sorted()[12],"p95",samples.sorted()[22])
                        plot.adjust(0,now-21600)
                    }
                }
            }
        }
    }
    print("Pace fixtures passed")
}
#if WHEN_FIXTURES

func measureBoard() {
    UIScale.override = .sm
    let policy = PolicyStore()
    for group in ["How they work","Claude models","Other models","Yours"] {
        FoldMemory.shared.preview("appetite::"+group,folded:false)
    }
    var times = [Double]()
    for i in 0..<45 {
        autoreleasepool {
            let start = CFAbsoluteTimeGetCurrent()
            let host = NSHostingView(rootView:AppetiteTab(policy:policy).frame(width:PT.width)
                .environment(\.foldScope,"appetite").environment(\.lineSpace,"claude"))
            host.safeAreaRegions = []
            host.frame = NSRect(origin:.zero,size:host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let ms = (CFAbsoluteTimeGetCurrent()-start)*1000
            if i == 0 { print("Appetite",host.frame.size,"first ms",ms) }
            if i >= 5 { times.append(ms) }
        }
    }
    print("40 mounts median ms",times.sorted()[20],"p95",times.sorted()[37])
}


func runWhenFixtures() throws {
    let dir = URL(fileURLWithPath:CommandLine.arguments.last!)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    measureBoard()
    if CommandLine.arguments.contains("--measure-only") { return }
    let fm = FileManager.default
    let file = URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("build/when-state/"+UUID().uuidString+".json")
    let now = ISO8601DateFormatter().date(from:"2026-12-17T09:30:00Z")!
    let week = ISO8601DateFormatter().date(from:"2026-12-21T18:00:00Z")!
    let readings = Dictionary(uniqueKeysWithValues:WhenReading.meters.map { meter in
        (meter.0,WhenReading(percent:meter.0 == "claude.week" ? 83 : 48,reset:meter.0.contains("five_hour") ? now+7200 : week,start:week-604800))
    })
    let engine = FixtureBoard(file:file,readings:readings,now:now)
    let store = LeansStore.shared, draft = Drafts.shared, policy = PolicyStore()
    store.board = engine
    policy.now = now
    func item(_ key:String,_ value:PolicyValue,_ kind:PolicyItem.Kind) -> PolicyItem {
        PolicyItem(key:key,label:"Fixture",group:"Test",help:"",kind:kind,value:value,defaultValue:value,source:"default",
                   globalValue:nil,projectValue:nil,projectScoped:false,snooze:nil)
    }
    policy.loadWhenItems([
        item("ops.subagent_model",.text("sonnet"),.segmented(["haiku","sonnet","opus"])),
        item("ops.workflow_size",.number(4),.slider(min:1,max:10,step:1,unit:"")),
        item("keepwarm.due_min",.number(30),.slider(min:5,max:90,step:5,unit:"min"))
    ])
    func check(_ name:String,_ ok:Bool) {
        print(ok ? "ok" : "FAIL",name)
        if !ok { exit(1) }
    }
    for line in probeAppetite() { print(line); if line.hasPrefix("FAIL") { exit(1) } }
    func apply() {
        draft.apply(policy)
        // Each write runs a script, so a busy Mac needs longer than the two it usually takes.
        let limit = Date()+30
        while draft.batches > 0 && Date() < limit { RunLoop.main.run(until:Date()+0.01) }
        let ok = draft.batches == 0 && draft.changed.isEmpty && policy.failures[Drafts.row] == nil
        if !ok { print("still out:",draft.batches,"· unsaved:",draft.changed,"· said:",policy.failures[Drafts.row] ?? "nothing") }
        check("Apply settled",ok)
    }

    var row = WhenRow(base:"usual")
    let bind = Binding(get:{row},set:{row = $0})
    func control(_ editing:String? = nil,_ library:Bool = false) -> WhenControl {
        WhenControl(row:bind,key:"fixture",choices:WhenChoice.appetite,engine:engine,now:now,editing:editing,libraryOpen:library)
    }
    func answer(_ date:Date = now) -> WhenAnswer { engine.preview(row,at:date).first!.answer }
    check("no rules keeps base and writes nothing",answer().value == "usual" && !fm.fileExists(atPath:file.path))
    control().insert(WhenTerm(meter:WhenMeter(lt:70)))
    check("insert switched off",row.rules.count == 1 && !row.rules[0].enabled && answer().winner == nil)
    let first = row.rules[0]
    control().enable(first,true)
    let second = WhenRule(enabled:true,value:"less",when:WhenTerm(all:[WhenTerm(meter:WhenMeter(gte:40))]))
    row.rules.append(second)
    check("first match wins",answer().winner == first.id)
    row.rules[0].when.children.append(WhenTerm(any:[WhenTerm(meter:WhenMeter(lt:10)),WhenTerm(meter:WhenMeter(gt:90))]))
    check("nested any fails under all",answer().winner == second.id)
    row.rules[0].when.flip()
    check("joining with or",answer().winner == first.id)
    row.move(second.id,by:-1)
    check("reorder changes winner",answer().winner == second.id)
    let keys = KeyRows()
    keys.set("rule",frame:.zero,actions:control().actions(second))
    check("keyboard Space off",keys.handle(.down) && keys.handle(.space) && answer().winner == first.id)
    check("keyboard Space on",keys.handle(.space) && answer().winner == second.id)
    check("keyboard right reorders",keys.handle(.right) && answer().winner == first.id)
    row.rules[0].snooze = WhenPause(until:now+600)
    check("snoozed rule falls through and wakes",answer().winner == second.id && answer(now+600).winner == first.id)
    row.snooze = WhenPause(until:now+300)
    check("row snooze suppresses rules",answer().value == "usual" && answer(now+300).winner == second.id)
    var expired = WhenRule(enabled:true,value:"less",when:WhenTerm(all:[WhenTerm(until:now-3600)]))
    row = WhenRow(base:"usual",rules:[expired])
    row.settle(at:now)
    expired = row.rules[0]
    check("ended stays off through rewind",expired.ended_at == now-3600 && !expired.enabled && answer(now-7200).winner == nil)
    check("fixed end needs new time",!expired.setEnabled(true,at:now,readings:readings))
    var relative = WhenRule(value:"more",when:WhenTerm(all:[WhenTerm(reset:WhenReset(bound:now-600))]))
    check("cannot rearm without reading",!relative.setEnabled(true,at:now,readings:[:]))
    check("reset rearms",relative.setEnabled(true,at:now,readings:readings) && relative.when.leaves.first?.end == week)
    let library = WhenLibrary(row:bind,now:now,readings:readings)
    let templates = WhenLibrary.shipped
    row = WhenRow(base:"usual")
    check("library starts off",templates.count == 12 && templates.allSatisfy { !$0.enabled })
    library.switchRule(templates[0],true)
    library.switchRule(templates[1],true)
    check("four conditions Thursday and Friday",answer().value == "more" && answer(now+86400).winner == row.rules[1].id)
    var exact = readings
    exact["claude.week"]?.percent = 80
    check("strictly above 80",WhenPreview(readings:exact).preview(row,at:now).first?.answer.winner == nil)
    check("strictly more than 60 hours left",answer(week-216000).winner != row.rules[0].id)
    let example = row
    library.switchRule(templates[0],false)
    check("library toggle reuses existing rule",row.rules.count == 2 && !row.rules[0].enabled)
    var changed = templates[0]
    changed.value = "less"
    library.put(changed)
    library.put(WhenLibrary.template(changed,id:"copy",name:"Copy"))
    check("clone and save back",draft.library?.count == 13 && draft.library?.first?.value == "less")
    library.put(templates[0])
    check("restore shipped",draft.library?.first == templates[0])
    var topic = Lean(about:"Codex astra")
    let active = WhenRule(enabled:true,value:"more",when:WhenTerm(all:[WhenTerm(meter:WhenMeter(lt:70))]))
    let sleeping = WhenRule(enabled:true,value:"less",when:WhenTerm(all:[WhenTerm(schedule:WhenSchedule(hours:["08:00","18:00"]))]),snooze:WhenPause(until:now+3600))
    let normal = WhenRow(base:"usual",rules:[active,expired,sleeping])
    topic.replace(normal)
    draft.leans = [topic,Lean(about:"Fable",way:"less"),Lean(about:"Long test runs",way:"more")]
    apply()
    let stored = try engine.load()
    check("saved rules, clone and ended timestamp",stored.revision == 1 && stored.rows.first?.rules == normal.rules && stored.library?.last?.name == "Copy")
    do { _ = try engine.save(WhenDocument(rows:[])); check("reject stale revision",false) }
    catch { check("reject stale revision",true) }
    draft.leans = store.leans + [Lean(about:"Gemini",way:"more")]
    draft.set("keepwarm.due_min",.number(40),stored:.number(30))
    draft.pending(policy).first { $0.id == "lean-gemini" }?.drop()
    check("drop only one pending edit",draft.leans == nil && draft.values.count == 1)
    draft.reset()
    check("Reset keeps saved rows",draft.changed.isEmpty && store.leans.count == 3)
    let allocation = AppetiteStudy.allocate([20,50,30],1,95)
    check("shares stay at 100",allocation.reduce(0,+) == 100 && allocation[1] == 95 && allocation.min()! >= 0)
    if CommandLine.arguments.contains("--with-engine") {
        let root = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let facts = root.appendingPathComponent("now")
        try fm.createDirectory(at:facts,withIntermediateDirectories:true)
        let savedScript = PolicyCLI.script, savedEnv = PolicyCLI.extraEnv
        defer { PolicyCLI.script = savedScript; PolicyCLI.extraEnv = savedEnv }
        PolicyCLI.script = fm.currentDirectoryPath+"/build/when-engine/scripts/pol/pol.sh"
        PolicyCLI.extraEnv = ["POL_ROOT":root.path,"FACTS_ROOT":root.path,"POL_NOW":String(now.timeIntervalSince1970)]
        for (key,r) in readings {
            let fact: [String:Any] = ["shape":1,"at":now.timeIntervalSince1970,"good_until":(now+1800).timeIntervalSince1970,
                                     "value":r.percent!,"state":"good","resets_at":r.reset!.timeIntervalSince1970]
            try JSONSerialization.data(withJSONObject:fact).write(to:facts.appendingPathComponent(key+".json"))
        }
        let real = EngineBoard()
        let initial = try real.load()
        var doc = stored
        doc.revision = initial.revision
        doc.legacy_stamp = initial.legacy_stamp
        var friday = Lean(about:"Second look")
        friday.replace(example)
        doc.rows.append(WhenDocument.Entry(friday))
        let result = try real.save(doc)
        real.accept(result)
        check("engine Apply and compiled winner",result.revision == 1 && real.preview(normal,at:now).first?.answer.winner == active.id)
        let read = try real.load()
        check("engine reload keeps library, ended and snoozed",read.library == doc.library && read.rows.first?.rules == normal.rules)
        let projected = real.preview(example,at:now)
        check("engine Thursday and Friday",projected.first?.answer.value == "more" &&
              projected.first(where:{ $0.start <= now+86400 && $0.end > now+86400 })?.answer.winner == example.rules[1].id)
        do { _ = try real.save(doc); check("engine stale Apply",false) }
        catch is EngineBoard.Refusal { check("engine stale Apply",true) }
        store.board = real
        store.reload()
        let loaded = Date()+4
        while store.leans.count != 4 && Date() < loaded { RunLoop.main.run(until:Date()+0.01) }
        check("Board received engine document",store.leans.count == 4)
        var changedRows = store.leans
        changedRows[1].way = "more"
        draft.leans = changedRows
        apply()
        let reread = try real.load()
        check("footer Apply through engine",reread.revision == 2 && reread.rows[1].base == "more" && reread.rows[0].rules == normal.rules)
        store.board = engine
        store.reload()
        let reset = Date()+4
        while store.leans.count != 3 && Date() < reset { RunLoop.main.run(until:Date()+0.01) }
        check("restored picture fixture",store.leans.count == 3)
        print("Engine scratch",root.path)
    }
    draft.library = nil
    print("When checks passed")
    let page = AppetiteTab(policy:policy)
    func picture<V:View>(_ name:String,@ViewBuilder _ view:()->V) throws {
        var images = [CGImage]()
        for dark in [false,true] {
            try autoreleasepool {
                let appearance = NSAppearance(named:dark ? .darkAqua : .aqua)!
                let root = view().frame(width:PT.width).environment(\.foldScope,"appetite").environment(\.lineSpace,"claude")
                    .background(Color(nsColor:.windowBackgroundColor)).environment(\.controlActiveState,.key)
                    .environment(\.colorScheme,dark ? .dark : .light)
                let host = NSHostingView(rootView:root)
                host.appearance = appearance
                host.safeAreaRegions = []
                host.frame = NSRect(origin:.zero,size:host.fittingSize)
                let window = NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
                window.appearance = appearance
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                window.setContentSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                precondition(!window.isVisible && host.bounds.width == PT.width)
                let rect = host.bounds
                let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(rect.width*2),pixelsHigh:Int(ceil(rect.height)*2),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                rep.size = rect.size
                host.cacheDisplay(in:rect,to:rep)
                images.append(rep.cgImage!)
            }
        }
        let width = images[0].width, height = images.reduce(0) { $0+$1.height }
        let ctx = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (i,img) in images.enumerated() {
            ctx.draw(img,in:CGRect(x:0,y:i == 0 ? images[1].height : 0,width:width,height:img.height))
        }
        let data = NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
        try data.write(to:dir.appendingPathComponent(name+"-"+UIScale.current.rawValue+".png"),options:.atomic)
        print(name,width,height,data.count)
    }
    let pace = PaceStore.shared
    pace.fixture = PaceRequest(bank:pace.bank)
    let reading = PaceReading(at:now.timeIntervalSince1970,start:week.timeIntervalSince1970-604800,aim:70,pct:48,active:true,name:"Lunch",zone:"ok",mode:"always",trace:[],warnings:[])
    pace.output = PaceOutput(points:[],current:reading,reset:week.timeIntervalSince1970,now:reading.at,lo:reading.start,hi:week.timeIntervalSince1970,assumed:false,errors:[])
    let tab = PaceTab(policy:policy,now:now)
    FoldMemory.shared.preview("pace::Usual pace",folded:false)
    var lunch = PaceRule(name:"Lunch limit",when:PaceWhen(hours:["12:00","14:00"],weekdays:Array(PaceWhen.days.prefix(5))),aim:PaceNumber(op:"set",value:30))
    let lunchBinding = Binding(get:{lunch},set:{lunch = $0})
    let schedule = ScheduleFields(when:lunchBinding.when,id:lunch.id,zone:.current,reset:week)
    let clock = FormDial(key:"start",title:"Starts",value:schedule.minute(0),range:0...1439,step:30,clock:true)
    clock.commit("23:47")
    check("typed minutes",lunch.when.hours == ["23:47","14:00"])
    clock.turn(1)
    check("half hour across midnight",lunch.when.hours?.first == "00:17")
    clock.scroll(1)
    clock.commit("25:00")
    check("wheel back and invalid input",lunch.when.hours?.first == "23:47")
    let night = WhenSchedule(zone:"UTC",hours:lunch.when.hours)
    check("overnight interval",night.intervals(now).contains { $0.duration == 51180 })
    let days = FormDays(days:lunchBinding.when.weekdays,reset:week,zone:.current)
    days.paint(4,2,false)
    check("backward drag removes skipped days",lunch.when.weekdays == ["mon","tue"])
    days.paint(2,6,true)
    check("all seven clear optional weekdays",lunch.when.weekdays == nil)
    check("reset follows meter and zone",FormDays.resetIndex(week+86400,TimeZone(identifier:"UTC")!) == 1)
    let number = FormDial(key:"aim",title:"Aim",value:lunchBinding.aim.defaulting(PaceNumber()).value.defaulting(0),range:0...100)
    number.commit("17.625")
    check("typed fractional aim",lunch.aim?.value == 17.625)
    number.commit("nan")
    check("nonfinite rejected",lunch.aim?.value == 17.625)
    number.scrub(0.69)
    let arrows = KeyRows()
    arrows.set("aim",frame:.zero,actions:RowKeyActions(step:number.turn))
    check("keyboard step after drag",arrows.handle(.down) && arrows.handle(.right) && lunch.aim?.value == 70)
    number.scroll(-2)
    check("scroll up",lunch.aim?.value == 72)
    number.turn(100)
    check("upper limit",lunch.aim?.value == 100)
    number.turn(-200)
    check("lower limit",lunch.aim?.value == 0)
    lunch = PaceRule(name:"Lunch limit",when:PaceWhen(hours:["12:00","14:00"],weekdays:Array(PaceWhen.days.prefix(5))),aim:PaceNumber(op:"set",value:30))
    let testRule = lunch
    let editor = PaceRuleEditor(rule:lunchBinding,store:pace)
    editor.changeWidth(true)
    editor.changePower(2)
    let aimEditor = PaceNumberEditor(aim:lunchBinding.aim.defaulting(PaceNumber()))
    aimEditor.reshape("curve")
    aimEditor.point(1,1).wrappedValue = 45
    aimEditor.easing(0,1).wrappedValue = "round"
    check("curve values and pressure stay on rule",lunch.aim?.points == [[0,30],[1,45]] && lunch.aim?.easing == .segments(["round"]) && lunch.slowdown == PaceSlow(width:5,power:2))
    func write(_ v:Binding<Double>,_ text:String,_ bounds:ClosedRange<Double>) {
        FormDial(key:"test",title:"Check",value:v,range:bounds).commit(text)
    }
    write(lunchBinding.blend.defaulting(PaceBlend()).in_minutes,"73.5",0...10080)
    write(lunchBinding.blend.defaulting(PaceBlend()).out_minutes,"8",0...10080)
    write(lunchBinding.when.ahead_pp.defaulting(PaceBounds()).min.defaulting(0),"-10",-100...150)
    write(lunchBinding.when.until_reset_hours.defaulting(PaceBounds()).max_exclusive.defaulting(0),"14",0...168)
    write(lunchBinding.when.since_reset_hours.defaulting(PaceBounds()).min.defaulting(0),"1",0...168)
    check("optional bounds and blend",lunch.blend == PaceBlend(in_minutes:73.5,out_minutes:8) && lunch.when.ahead_pp?.min == -10 && lunch.when.until_reset_hours?.max_exclusive == 14 && lunch.when.since_reset_hours?.min == 1)
    let data = try JSONEncoder().encode(lunch)
    let decoded = try JSONDecoder().decode(PaceRule.self,from:data)
    check("edited rule round trips",decoded == lunch)
    aimEditor.reshape("share")
    write(aimEditor.share,"42.5",0...100)
    write(lunchBinding.aim.defaulting(PaceNumber()).fallback.defaulting(0),"28",0...100)
    check("percent becomes fraction and keeps fallback",lunch.aim?.fraction == 0.425 && lunch.aim?.fallback == 28)
    aimEditor.reshape("week")
    write(lunchBinding.aim.defaulting(PaceNumber()).offset.defaulting(0),"-9.5",-100...100)
    check("signed week offset",lunch.aim?.offset == -9.5)
    var condition = WhenTerm(meter:WhenMeter(id:"claude.week",lt:75,truncate:true))
    let ruleField = WhenField(term:Binding(get:{condition},set:{condition = $0}),key:"test",readings:readings,now:now)
    ruleField.comparison("gt")
    write(ruleField.threshold,"87",0...100)
    check("meter comparator and identity",condition.meter == WhenMeter(id:"claude.week",gt:87,truncate:true))
    ruleField.comparison("gte")
    check("at least retains threshold",condition.meter?.gte == 87 && condition.meter?.gt == nil)
    condition = WhenTerm(reset:WhenReset(id:"claude.week",offset_s:-216000))
    let resetDial = FormDial(key:"reset",title:"Reset",value:ruleField.minutes,range:-10065...10065,step:360)
    resetDial.turn(1)
    check("week steps six hours in seconds",condition.reset?.offset_s == -194400)
    condition = WhenTerm(reset:WhenReset(id:"claude.five_hour"))
    let shortDial = FormDial(key:"short",title:"Reset",value:ruleField.minutes,range:-285...285,step:30)
    shortDial.scroll(1)
    check("five hour steps half an hour",condition.reset?.offset_s == -1800)
    let four = WhenLibrary.shipped.first { $0.when.leaves.count == 4 }!.when
    check("a long rule keeps every condition",WhenLibrary.brief(four).components(separatedBy:" · ").count == 4 && WhenLibrary.brief(four).hasSuffix("not Fri"))
    var early = 3600.0
    let length = FormDial(key:"early",title:"Early",value:Binding(get:{early},set:{early = $0}),range:-10065...10065,step:360,span:true)
    check("a length reads as days and hours",length.display == "2d 12h" && FormDial.length(-90) == "1h 30m" && FormDial.length(0) == "0h")
    length.commit("1d 6h"); check("a length is typed the way it reads",early == 1800)
    length.commit("36"); check("a bare number is hours",early == 2160)
    length.commit("soon"); length.commit("3x"); check("other words change nothing",early == 2160)
    early = -60; length.commit("2h"); check("after the reset stays after",early == -120)
    var deadline = now
    let dateControl = FormDate(key:"date",date:Binding(get:{deadline},set:{deadline = $0}),zone:TimeZone(identifier:"UTC")!)
    dateControl.move(1)
    check("end date moves one calendar day",deadline == now+86400)
    lunch.when.dates = ["2026-12-17","2026-12-17"]
    schedule.date(0).wrappedValue = deadline
    check("single date stays paired",lunch.when.dates == ["2026-12-18","2026-12-18"])
    lunch = testRule
    func usual() -> some View { tab.usual.environment(\.foldScope,"pace").padding(PT.gap) }
    func openRule() -> some View { PaceRuleEditor(rule:lunchBinding,store:pace).padding(PT.gap) }
    func measure<V:View>(_ label:String,_ make:()->V) {
        var times = [Double]()
        for i in 0..<45 {
            autoreleasepool {
                let start = CFAbsoluteTimeGetCurrent()
                let host = NSHostingView(rootView:make().frame(width:PT.width).environment(\.lineSpace,"claude"))
                host.safeAreaRegions = []
                host.frame = NSRect(origin:.zero,size:host.fittingSize)
                host.layoutSubtreeIfNeeded()
                let ms = (CFAbsoluteTimeGetCurrent()-start)*1000
                if i == 0 { print(label,host.frame.size) }
                if i >= 5 { times.append(ms) }
            }
        }
        print(label,"median ms",times.sorted()[20],"p95",times.sorted()[37])
    }
    for size in [UISize.sm,.lg] {
    UIScale.override = size
    print(size)
    measure("Open rule",openRule)
    measure("Usual pace",usual)
    try picture("parts") {
        VStack(alignment:.leading,spacing:sc(8)) {
            ForEach(0..<5,id:\.self) { i in
                VStack(alignment:.leading,spacing:sc(5)) {
                    HStack {
                        FormTitle(prompt:"Name",value:.constant("Lunch limit"),over:i == 1 || i == 2)
                        KitToggle(isOn:.constant(i != 4)).accessibilityLabel("Rule")
                        FormDial(key:"example\(i)",title:"Aim",value:.constant(i == 3 ? 100 : 30),range:0...100,unit:"%",over:i == 1,input:i == 2 ? "37.5" : nil)
                    }
                    HStack {
                        FormDays(days:.constant(i == 4 ? [] : i == 3 ? nil : Array(PaceWhen.days.prefix(5))),reset:week,zone:.current,over:i == 1 ? 3 : nil)
                        Spacer()
                        KitChoice(title:"Hours",options:[(true,"Hours","clock"),(false,"All day","sun.max")],value:.constant(i != 4))
                    }
                    HStack {
                        FormDial(key:"from\(i)",title:"From",value:.constant(i == 3 ? 0 : 1230),range:0...1439,step:30,clock:true,over:i == 1,input:i == 2 ? "22:47" : nil)
                        Image(systemName:"arrow.right")
                        FormDial(key:"to\(i)",title:"To",value:.constant(i == 3 ? 1439 : 480),range:0...1439,step:30,clock:true)
                    }
                    FormSpan(start:i == 3 ? 0 : 0.85,end:i == 3 ? 1 : 0.33)
                }.opacity(i == 4 ? 0.65 : 1)
                KitRule()
            }
        }.padding(PT.gap)
    }
    try picture("rule") { openRule() }
    try picture("usual") { usual() }
    try picture("extras") { PaceRuleEditor(rule:lunchBinding,store:pace).extras.padding(PT.gap) }
    let original = lunch
    lunch.enabled = false
    lunch.when.hours = ["22:30","06:17"]
    lunch.aim?.value = 100
    try picture("off") { openRule() }
    lunch = original
    lunch.aim = PaceNumber(shape:"line",op:"add",basis:"block",points:[[0,5],[1,22]])
    try picture("line") { openRule() }
    lunch.aim = PaceNumber(op:"add",value:-12)
    lunch.when.dates = ["2026-12-17","2026-12-18"]
    lunch.when.until_reset_hours = PaceBounds(max_exclusive:24)
    try picture("cut") { openRule() }
    lunch = original
    row = normal
    try picture("reset") { WhenField(term:.constant(WhenTerm(reset:WhenReset(id:"claude.week",offset_s:-216000))),key:"offset",readings:readings,now:now).font(PT.caption).padding(PT.gap) }
    try picture("end") { WhenField(term:.constant(WhenTerm(until:now+90000)),key:"end",readings:readings,now:now).font(PT.caption).padding(PT.gap) }
    try picture("limit") { WhenField(term:.constant(WhenTerm(meter:WhenMeter(gte:100))),key:"limit",readings:readings,now:now).font(PT.caption).padding(PT.gap) }
    try picture("plain") { page.row("Opus","Opus","music.quarternote.3").padding(PT.gap) }
    try picture("rest") { page.row("Codex astra","Codex astra","terminal.fill").padding(PT.gap) }
    try picture("open") { page.row(topic.about,topic.about,"terminal.fill",expanded:true).padding(PT.gap) }
    try picture("editing") { control(active.id+"-0").padding(PT.gap) }
    try picture("week") { WhenWeek(slices:engine.preview(row,at:now),ids:row.rules.map(\.id),base:row.base,choices:WhenChoice.appetite,reset:week,why:{ row.why($0,at:now) }).font(PT.caption).padding(PT.gap) }
    try picture("hours") { WhenField(term:.constant(WhenTerm(schedule:WhenSchedule(hours:["23:47","07:11"]))),key:"hours",readings:readings,now:now).font(PT.caption).padding(PT.gap) }
    row.rules.append(second)
    row.rules.append(WhenRule(value:"usual",when:active.when))
    try picture("lamps") { WhenControl(row:bind,key:"lamps",choices:WhenChoice.appetite,engine:engine,now:now,hoverRule:active.id).padding(PT.gap) }
    row = example
    try picture("four-parts") { control().padding(PT.gap) }
    try picture("schedule") { control(example.rules[0].id+"-3").padding(PT.gap) }
    row = WhenRow(base:"usual")
    draft.library = templates
    try picture("library") { control(nil,true).padding(PT.gap) }
    var linked = WhenLibrary.copy(templates[0])
    linked.enabled = true
    linked.value = "less"
    row.rules = [linked]
    try picture("library-hover") { WhenLibrary(row:bind,now:now,readings:readings,hover:templates[0].id).padding(PT.gap) }
    draft.library = nil
    HandedOverStore.shared.demo(HandedOver(days:(0..<7).map { now+Double($0-6)*86400 },
        counts:["fable":[1,0,2,3,0,1,0],"opus":[2,4,0,3,4,0,2],"sonnet":[8,2,7,2,9,7,3],"haiku":[0,2,3,0,1,5,2]]))
    try picture("board") { AppetiteTab(policy:policy) }
    var pending = store.leans
    pending[0].way = "more"
    pending[1].way = "usual"
    draft.leans = pending
    draft.set("keepwarm.due_min",.number(40),stored:.number(30))
    draft.set("ops.workflow_size",.number(6),stored:.number(4))
    check("latest change",draft.latest(in:draft.pending(policy))?.name == "Biggest team")
    try picture("pending") { DraftActions(policy:policy).padding(PT.gap) }
    try picture("pending-open") {
        VStack(spacing:0) {
            PendingList(items:draft.pending(policy),close:{}).fixedSize(horizontal:false,vertical:true)
            KitRule()
            DraftActions(previewOpen:true,policy:policy).padding(PT.gap)
        }
    }
    draft.reset()
    }
    print("When fixtures passed")
}
#endif

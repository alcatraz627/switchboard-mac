#if WHEN_FIXTURES
import SwiftUI

/// Policy alternatives for offscreen comparison only.
struct AppetiteStudy: View {
    let kind: String
    let policy: PolicyStore
    let engine: any WhenEngine
    @State var shares = [10,14,18,6,20,19,5,8]
    @State var dials = [70,40,85]
    @State var pins = Set(["Codex astra"])
    @State var open: String?
    @State private var showDefaults = false
    @State private var reviewOnly = true
    @State var exceptions: [String:WhenRow] = [
        "Codex astra":WhenRow(base:"usual",rules:[WhenRule(enabled:true,value:"more",when:WhenTerm(all:[WhenTerm(meter:WhenMeter(lt:75))]))]),
        "Fable":WhenRow(base:"usual",rules:[WhenRule(enabled:true,value:"less",when:WhenTerm(all:[WhenTerm(meter:WhenMeter(id:"claude.week",gt:80))]))])
    ]
    @Environment(\.look) var look
    let models = ["Fable","Opus","Sonnet","Haiku","Codex","Codex astra","Gemini","Local models"]
    let spent = [8,5,12,2,11,6,2,4]

    var body: some View {
        VStack(alignment:.leading,spacing:PT.gap) {
            if kind == "budget" {
                heading("Weekly shares","chart.pie","\(shares.reduce(0,+)) points")
                budget
            } else if kind == "dials" {
                heading("Priorities","slider.horizontal.3","\(pins.count) pinned")
                priorities
            } else {
                heading("Situations","list.number","First match per topic")
                situations
            }
            KitRule()
            DisclosureGroup("Work, models and your own entries",isExpanded:$showDefaults) {
                AppetiteTab(policy:policy)
            }.font(PT.label).help("See the weekly chart and default choices")
        }.padding(PT.gap)
    }
    func heading(_ name:String,_ icon:String,_ text:String) -> some View {
        HStack {
            Label(name,systemImage:icon).font(PT.title)
            Spacer()
            Text(text).font(PT.caption).foregroundStyle(.secondary)
        }
    }
    func slider(_ label:String,_ value:Int,_ change:@escaping (Int)->Void) -> some View {
        Slider(value:Binding(get:{Double(value)},set:{change(Int($0.rounded()))}),in:0...100,step:1)
            .tint(look.line("claude").color).sbControlSize(.mini)
            .scrollSteps("study-"+label,inContent:true,stepper:.slider()) { change(min(100,max(0,value-$0))) }
            .keyRow("study-"+label,RowKeyActions(step:{change(min(100,max(0,value+$0)))}),name:label)
    }
    static func allocate(_ input:[Int],_ i:Int,_ value:Int) -> [Int] {
        var next = input
        var diff = value-input[i]
        for j in input.indices.reversed() where j != i && diff != 0 {
            let take = diff > 0 ? min(diff,next[j]) : diff
            next[j] -= take
            next[i] += take
            diff -= take
        }
        return next
    }
    var budget: some View {
        VStack(spacing:sc(6)) {
            HStack(spacing:2) {
                ForEach(models.indices,id:\.self) { i in
                    GeometryReader { g in
                        let w = g.size.width
                        VStack(spacing:sc(3)) {
                            ZStack(alignment:.bottom) {
                                Capsule().fill(look.trackRail.color.opacity(0.3))
                                Capsule().fill(look.line("claude").color)
                                    .frame(height:sc(40)*min(1,CGFloat(spent[i])/CGFloat(max(1,shares[i]))))
                            }.frame(width:w*0.4,height:sc(40))
                            Text(models[i] == "Codex astra" ? "Astra" : models[i].components(separatedBy:" ")[0]).font(.sb(10))
                        }.frame(width:w)
                    }.frame(height:sc(60))
                }
            }.help("Filled share spent so far")
            KitCard {
                ForEach(models.indices,id:\.self) { i in
                    if i > 0 { KitRule() }
                    let model = models[i]
                    HStack {
                        Button(model) { open = open == model ? nil : model }.buttonStyle(KitPressStyle())
                            .frame(width:sw(84),alignment:.leading)
                        slider(model,shares[i]) { shares = Self.allocate(shares,i,$0) }
                        Text("\(shares[i]) pt").monospacedDigit().frame(width:sw(42))
                        Text("\(shares[i]-spent[i]) left").monospacedDigit().frame(width:sw(55),alignment:.trailing)
                    }.font(PT.label).padding(.horizontal,sc(10)).frame(height:sc(32))
                    if open == model { editor(model) }
                }
            }
            Text("Filled bars show spending. Going over is allowed.").font(PT.caption).foregroundStyle(.secondary)
        }
    }
    func editor(_ topic:String) -> some View {
        WhenControl(row:Binding(get:{exceptions[topic] ?? WhenRow(base:"usual")},set:{exceptions[topic] = $0}),
                    key:"study-"+topic,choices:WhenChoice.appetite,engine:engine,now:policy.now)
    }
    func computed(_ i:Int) -> String {
        let weights = [[-2,-1,2],[-1,-1,2],[0,1,1],[1,2,-1],[0,1,1],[-2,0,2],[1,1,0],[2,-1,0],
                       [-1,2,1],[-2,2,0],[-1,-1,2],[1,-1,2]]
        let score = zip(dials,weights[i]).reduce(0) { $0+($1.0-50)*$1.1 }
        return score > 25 ? "More" : score < -25 ? "Less" : "Usual"
    }
    var priorities: some View {
        let topics = models + ["Handing work over","Several at once","Second reviews","Long test runs"]
        return VStack(spacing:sc(8)) {
            KitCard(board:true) {
                ForEach(0..<3,id:\.self) { i in
                    let title = ["Thrift","Speed","Care"][i]
                    HStack {
                        Text(title).frame(width:sw(58),alignment:.leading)
                        slider(title,dials[i]) { dials[i] = $0 }
                        Text("\(dials[i])").font(PT.figure(18)).frame(width:sw(42))
                    }.padding(.horizontal,sc(12)).frame(height:sc(34))
                    .help(Text(["Prefer less expensive choices","Prefer shorter waits","Spend more on difficult calls"][i]))
                }
            }
            KitCard {
                ForEach(topics.indices,id:\.self) { i in
                    if i > 0 { KitRule() }
                    let model = topics[i], pin = pins.contains(model)
                    HStack {
                        Button(model) {
                            if !pin { pins.insert(model); exceptions[model] = WhenRow(base:computed(i).lowercased()) }
                            open = open == model ? nil : model
                        }.buttonStyle(KitPressStyle())
                        Spacer()
                        Text(pin ? effective(model) : computed(i)).fontWeight(.medium)
                        Button {
                            if pin { pins.remove(model) }
                            else { pins.insert(model); exceptions[model] = WhenRow(base:computed(i).lowercased()) }
                        } label: { Image(systemName:pin ? "pin.fill" : "pin") }.buttonStyle(.borderless).help("Keep this choice when priorities change")
                    }.font(PT.label).padding(.horizontal,sc(12)).frame(height:sc(29))
                    if open == model && pin { editor(model) }
                }
            }
        }
    }
    func effective(_ topic:String) -> String {
        let row = exceptions[topic] ?? WhenRow(base:"usual")
        return engine.preview(row,at:policy.now).first?.answer.value.capitalized ?? row.base.capitalized
    }
    var situations: some View {
        VStack(spacing:sc(9)) {
            ForEach(["Codex astra","Fable"],id:\.self) { topic in
                KitCard {
                    HStack {
                        if topic == "Fable" { Text("Any task").font(PT.title) }
                        else {
                            Picker("Task",selection:$reviewOnly) {
                                Text("Reviews").tag(true)
                                Text("Any task").tag(false)
                            }.labelsHidden().fixedSize().help("Choose when to prefer this model")
                        }
                        Spacer()
                        Text(effective(topic)+" "+topic).font(PT.label)
                    }.padding(sc(10))
                    KitRule()
                    editor(topic)
                }
            }
        }
    }
}
#endif

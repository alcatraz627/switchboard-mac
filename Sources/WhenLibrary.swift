import SwiftUI

/// Templates stay off. Switching one on inserts a private copy in this row.
struct WhenLibrary: View {
    @Binding var row: WhenRow
    let now: Date
    let readings: [String:WhenReading]
    var back:()->Void = {}
    var edit:(String)->Void = { _ in }
    @State var hover:String?
    @Environment(\.panelSpace) private var panel
    @ObservedObject private var drafts = Drafts.shared
    @ObservedObject private var saved = LeansStore.shared
    @State private var cloning: WhenRule?
    @State private var name = ""
    @State private var warning: String?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    static let shipped: [WhenRule] = {
        func preset(_ id:String,_ name:String,_ value:String,_ terms:WhenTerm...) -> WhenRule {
            WhenRule(id:id,name:name,value:value,when:WhenTerm(all:terms))
        }
        let mon = WhenTerm(schedule:WhenSchedule(all_day:true,weekdays:["mon"]))
        let friday = WhenTerm(schedule:WhenSchedule(all_day:true,weekdays:["fri"]))
        let other = WhenTerm(schedule:WhenSchedule(all_day:true,weekdays:PaceWhen.days.filter { $0 != "fri" }))
        let low = WhenTerm(meter:WhenMeter(lt:75))
        let high = WhenTerm(meter:WhenMeter(id:"claude.week",gt:80))
        let early = WhenTerm(reset:WhenReset(id:"claude.week",offset_s:-216000))
        return [
            preset("switch","Claude high, Codex free","more",high,low,early,other),
            preset("friday","Friday only","usual",friday),
            preset("monday","Monday reset day","usual",mon),
            preset("room","Codex has room","more",WhenTerm(meter:WhenMeter(lt:70)),WhenTerm(reset:WhenReset(offset_s:-10800))),
            preset("fable","Fable above 80%","less",WhenTerm(meter:WhenMeter(id:"claude.week.fable",gt:80))),
            preset("astra","Astra below half","more",WhenTerm(meter:WhenMeter(id:"codex.week.astra",lt:50))),
            preset("short","Claude 5h above 85%","less",WhenTerm(meter:WhenMeter(id:"claude.five_hour",gt:85))),
            preset("codex","Codex 5h below 40%","more",WhenTerm(meter:WhenMeter(id:"codex.five_hour",lt:40))),
            preset("last","Last day of Claude week","less",WhenTerm(reset:WhenReset(id:"claude.week",offset_s:-86400,test:"from"))),
            preset("night","Overnight","less",WhenTerm(schedule:WhenSchedule(hours:["22:00","08:00"]))),
            preset("weekend","Weekend","more",WhenTerm(schedule:WhenSchedule(all_day:true,weekdays:["sat","sun"]))),
            preset("day","Working hours","more",WhenTerm(schedule:WhenSchedule(hours:["09:00","18:00"],weekdays:Array(PaceWhen.days.prefix(5)))))
        ]
    }()
    /// The ONE thing about a preset that its name and its conditions do not say: what it leaves out, or what it will not follow.
    static let facts: [String:String] = [
        "switch": "Skips Fridays",
        "friday": "Must sit above other rules",
        "monday": "Fixed day: ignores real reset",
        "room": "Stops 3h before reset",
        "fable": "Meter: Fable week only",
        "astra": "Meter: Astra week only",
        "short": "Clears when 5h resets",
        "codex": "Ignores Codex week",
        "last": "Starts 24h before reset",
        "night": "Includes weekend nights",
        "weekend": "Excludes Friday night",
        "day": "Counts public holidays"
    ]
    /// A preset the owner has changed no longer has a fact anyone checked.
    static func fact(_ item:WhenRule,_ current:WhenRule) -> String? {
        shipped.first { $0.id == item.id }?.when == current.when ? facts[item.id] : nil
    }
    static func template(_ rule:WhenRule,id:String,name:String) -> WhenRule {
        WhenRule(id:id,name:name,value:rule.value,when:rule.when)
    }
    static func copy(_ preset:WhenRule) -> WhenRule {
        WhenRule(value:preset.value,when:preset.when,preset:preset.id)
    }
    var list: [WhenRule] { drafts.library ?? saved.library }
    func put(_ item:WhenRule) {
        var all = list
        if let i = all.firstIndex(where:{ $0.id == item.id }) { all[i] = item }
        else { all.append(item) }
        drafts.library = all == saved.library ? nil : all
    }
    func switchRule(_ template:WhenRule,_ enabled:Bool) {
        var next = row
        let existing = next.rules.firstIndex { $0.preset == template.id }
        if existing == nil {
            guard next.rules.count < 16 else { warning = "This row already has 16 rules."; return }
            next.rules.append(Self.copy(template))
        }
        let i = existing ?? next.rules.count-1
        warning = next.rules[i].setEnabled(enabled,at:now,readings:readings) ? nil : "Choose a new end in the rule."
        row = next
    }
    func group(_ item:WhenRule)->String {
        let first = item.when.leaves.first
        if first?.meter != nil { return "Usage" }
        return first?.schedule != nil ? "Days and hours" : "Resets"
    }
    func open(_ item:WhenRule) {
        if !row.rules.contains(where:{$0.preset == item.id}) { switchRule(item,false) }
        if let linked = row.rules.first(where:{$0.preset == item.id}) {
            edit(linked.id+(linked.when.children.first?.children.isEmpty == false ? "-0-0" : "-0"))
        }
    }
    /// Every condition in as few words as it takes, so a long rule is read whole. The tooltip has the full wording.
    static func brief(_ when:WhenTerm) -> String {
        guard when.leaves.count > 1 else { return when.label }
        return when.label.replacingOccurrences(of:" and ",with:" · ")
            .replacingOccurrences(of:" week",with:"").replacingOccurrences(of:" away",with:"")
    }
    func entry(_ item:WhenRule)->some View {
        let source = row.rules.first { $0.preset == item.id }
        let current = source ?? item
        let enabled = current.enabled && current.ended(now) == nil
        let changed = current.when != item.when || current.value != item.value
        let key = "preset-"+item.id
        return VStack(alignment:.leading,spacing:sc(3)) {
            HStack(spacing:sc(5)) {
                TermMark(term:current.when.leaves.first ?? current.when)
                VStack(alignment:.leading,spacing:sc(1)) {
                    Text(item.name ?? "Rule").fontWeight(enabled ? .semibold : .medium)
                    Text(Self.brief(current.when)).foregroundStyle(.secondary).font(.sb(10)).fixedSize(horizontal:false,vertical:true)
                }.opacity(enabled ? 1 : 0.76)
                Spacer(minLength:0)
                FormActions(key:key,over:hover == item.id,rows:KeyRows.forSpace(panel)) {
                    Button { open(item) } label: { Image(systemName:"pencil") }.footerTip("Edit on row")
                    Button { cloning = item; name = (item.name ?? "Rule")+" copy" } label: {
                        Image(systemName:"plus.square.on.square")
                    }.footerTip("Clone")
                    if changed {
                        Button { put(Self.template(current,id:item.id,name:item.name ?? "Rule")) } label: {
                            Image(systemName:"square.and.arrow.down")
                        }.footerTip("Save changes").disabled(!current.when.valid)
                    }
                    if let original = Self.shipped.first(where:{ $0.id == item.id }), original != item {
                        Button { put(original) } label: { Image(systemName:"arrow.uturn.backward") }.footerTip("Restore original")
                    }
                }.buttonStyle(.plain)
                let answer = WhenChoice.appetite.first { $0.id == current.value }
                Image(systemName:answer?.icon ?? "circle").font(.sbIcon(11,weight:.semibold))
                    .foregroundStyle(KitLean.tone(current.value,look,space).color.opacity(enabled ? 1 : 0.7))
                    .frame(width:sw(20)).accessibilityLabel(answer?.name ?? current.value)
                KitToggle(isOn:Binding(get:{enabled},set:{switchRule(item,$0)}))
                    .accessibilityLabel("Use "+(item.name ?? "preset"))
            }
            if cloning?.id == item.id {
                HStack {
                    FormTitle(prompt:"Preset name",value:$name)
                    Button("Cancel") { cloning = nil }
                    Button("Save copy") {
                        put(Self.template(current,id:UUID().uuidString,name:String(name.prefix(60))))
                        cloning = nil
                    }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !current.when.valid)
                }
            }
        }.padding(.vertical,sc(3)).contentShape(Rectangle())
            .onHover { hover = $0 ? item.id : nil }.footerTip(Self.fact(item,current))
            .keyRow(key,RowKeyActions(primary:{open(item)},toggle:{switchRule(item,!enabled)}),name:item.name ?? "Rule").id(key)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:sc(3)) {
            Button(action:back) { Label("Library",systemImage:"chevron.left").font(PT.label.bold()) }
                .buttonStyle(.plain).accessibilityHint("Back to rules")
            if let warning { Text(warning).foregroundStyle(.secondary) }
            ForEach(["Usage","Days and hours","Resets"],id:\.self) { label in
                KitSection(title:label).padding(.top,label == "Usage" ? 0 : sc(8))
                ForEach(list.filter { group($0) == label }) { item in entry(item) }
            }
        }.font(PT.caption).sbControlSize(.small)
    }
}

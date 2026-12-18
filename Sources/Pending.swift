import SwiftUI

struct PendingEdit: Identifiable {
    let id, tab, section, name, old, new: String
    /// The row a jump lands on, where that is not the change's own name.
    var row: String?
    let drop: () -> Void
    var line: String { name+": "+old+" → "+new }
    func visit() {
        if !section.isEmpty { FoldMemory.shared.reveal(FoldMemory.key(tab,section)) }
        PolicyStatusController.current?.reveal(tab:tab,key:row ?? id)
    }
}

extension Drafts {
    func pending(_ policy: PolicyStore) -> [PendingEdit] {
        var out: [PendingEdit] = []
        let stored = LeansStore.shared.leans
        if let leans {
            let removed = stored.filter { l in !leans.contains { $0.id == l.id } }
            for row in leans+removed {
                let was = stored.first { $0.id == row.id }, next = leans.first { $0.id == row.id }
                guard was != next else { continue }
                let place = AppetiteTab.destination(row.about)
                let fallback = place.section == "Yours" ? "None" : "Usual"
                func label(_ item:Lean?) -> String {
                    guard let item else { return fallback }
                    var text = item.way.capitalized
                    if was?.words != next?.words && !item.words.isEmpty { text += " “"+item.words+"”" }
                    if let sub = item.subtitle, item.when != .always { text += " "+sub }
                    if let pause = item.pause { text += " asleep until "+whenTime(pause.until) }
                    if was?.rules != next?.rules {
                        for r in item.rules {
                            text += " · "+(r.enabled ? "" : "Off ")+r.value.capitalized+" if "+r.when.label
                            if let pause = r.snooze { text += " until "+whenTime(pause.until) }
                        }
                    }
                    return text
                }
                let id = next == nil && place.section == "Yours" ? "removed-"+row.id : "lean-"+row.id
                out.append(PendingEdit(id:id,tab:"appetite",section:place.section,name:place.name,old:label(was),new:label(next)) {
                    self.restoreLean(row.id)
                })
            }
        }
        if let library {
            let saved = LeansStore.shared.library
            for item in library {
                let old = saved.first { $0.id == item.id }
                guard old != item else { continue }
                let before = old.map { $0.value.capitalized+" · "+$0.when.label } ?? "None"
                out.append(PendingEdit(id:"preset-"+item.id,tab:"appetite",section:"",name:item.name ?? "Preset",
                                       old:before,new:item.value.capitalized+" · "+item.when.label) {
                    guard var list = self.library else { return }
                    if let old, let i = list.firstIndex(where:{ $0.id == item.id }) { list[i] = old }
                    else { list.removeAll { $0.id == item.id } }
                    self.library = list == saved ? nil : list
                })
            }
        }
        for key in ruled {
            guard let next = rules(key), let saved = SettingRules.shared.settings[key] else { continue }
            func words(_ row:WhenRow) -> String {
                let each = row.rules.map { r in (r.enabled ? "" : "Off ")+SettingRules.word(r.value,key)+" if "+r.when.label+(r.snooze.map { " asleep until "+whenTime($0.until) } ?? "") }
                let all = each.isEmpty ? "No rules" : each.joined(separator:" · ")
                return all+(row.snooze.map { " asleep until "+whenTime($0.until) } ?? "")
            }
            let place = SettingRules.place(saved)
            out.append(PendingEdit(id:"rules-"+key,tab:place.tab,section:place.section,name:SettingRules.title(saved),old:words(saved.row),new:words(next),row:place.row) {
                self.discardRules(key)
            })
        }
        let labels = ["ops.subagent_model":"Usual sub-agent","ops.workflow_size":"Biggest team",
                      "keepwarm.due_min":"Keep-warm check","keepwarm.max_pings":"Keep-warm ping limit","keepwarm.friction_m":"Cold start cost",
                      "keepwarm.compact_margin_pct":"Checkpoint margin","keepwarm.band_weight_pct":"Return chance","keepwarm.band_ease_h":"Soft edges",
                      "keepwarm.band_from_hour":"Return window starts","keepwarm.band_to_hour":"Return window ends","away.finish":"Finish own work when away","away.halt_wakes":"Wakes after leaving"]
        for key in values.keys.sorted() {
            guard let v = values[key] else { continue }
            let item = policy.everywhere.first { $0.key == key }.map(SettingRules.shared.plain)
            let tab = Self.isPace(key) ? "pace" : key.hasPrefix("ops.") ? "appetite" : "keepwarm"
            let group = tab == "pace" ? "" : tab == "appetite" ? "How they work" : key.hasPrefix("away.") ? "When you leave" :
                key.hasPrefix("keepwarm.band_") ? "Chance you return" : "Pings"
            func label(_ value:PolicyValue?) -> String {
                guard let value else { return "Unknown" }
                if case .number(let n) = value, let item, case .slider(_,_,_,let unit) = item.kind {
                    if key.hasSuffix("_hour") { return PaceSpan.clock(Int(n)) }
                    let figure = PolicyItem.figure(n,unit:unit,key:key)
                    if !unit.isEmpty && figure.hasSuffix(unit) && !figure.hasSuffix(" "+unit) && unit != "%" {
                        return String(figure.dropLast(unit.count))+" "+unit
                    }
                    return figure
                }
                return PolicyWords.word(value)
            }
            let title = labels[key] ?? Names.policy(key,item?.label ?? "Pace")
            let suffix = tab == "pace" ? paceUntil.map { " until "+whenTime($0) } ?? "" : ""
            out.append(PendingEdit(id:tab == "pace" ? "pace-board" : "draft-"+key,tab:tab,section:group,name:title,
                               old:label(item?.value),new:label(v)+suffix) {
                self.finishSlide()
                self.discardValue(key)
            })
        }
        if scheduleChanged { out += PaceStore.shared.pendingChanges() }
        return out
    }

    func restoreLean(_ id:String) {
        let stored = LeansStore.shared.leans
        guard var list = leans else { return }
        list.removeAll { $0.id == id }
        if let i = stored.firstIndex(where:{ $0.id == id }) {
            let prior = Set(stored.prefix(i).map(\.id))
            let index = list.prefix { prior.contains($0.id) }.count
            list.insert(stored[i],at:index)
        }
        leans = list == stored ? nil : list
    }
}

extension PaceStore {
    func pendingChanges() -> [PendingEdit] {
        guard let old = saved?.bank else { return [] }
        var out = [PendingEdit]()
        let before = old.plan, after = bank.plan
        func summary(_ plan:PacePlan) -> String {
            let mode = plan.mode == "in_blocks" ? "In blocks" : (plan.mode ?? "Imported").capitalized
            return plan.name+" · "+mode+" · "+(plan.base?.aim.summary ?? plan.zone)
        }
        func change(_ name:String,_ a:String,_ b:String,_ body:@escaping ()->Void) {
            out.append(PendingEdit(id:"pace-board",tab:"pace",section:"",name:name,old:a,new:b,drop:body))
        }
        if old.active != bank.active || old.schedules.keys.sorted() != bank.schedules.keys.sorted() {
            change("Schedule",summary(before),summary(after)) { self.reset() }
            return out
        }
        if let until {
            change("Use schedule until","For good",whenTime(until)) { self.until = nil; self.preview() }
        }
        if old.override != bank.override {
            change("Schedule timer",old.override.map { whenTime(Date(timeIntervalSince1970:$0.end_at)) } ?? "Off",
                   bank.override.map { whenTime(Date(timeIntervalSince1970:$0.end_at)) } ?? "Off") {
                self.bank.override = old.override
                self.preview()
            }
        }
        let a = before.rules ?? [], b = after.rules ?? []
        let same = Set(a.map(\.id)).intersection(b.map(\.id))
        if a.map(\.id).filter(same.contains) != b.map(\.id).filter(same.contains) {
            change("Rule order",a.map(\.name).joined(separator:", "),b.map(\.name).joined(separator:", ")) {
                self.edit { plan in
                    var sorted = a.compactMap { r in plan.rules?.first { $0.id == r.id } }
                    plan.rules = plan.rules?.map { same.contains($0.id) && !sorted.isEmpty ? sorted.removeFirst() : $0 }
                }
            }
        }
        for r in b+a.filter({ !same.contains($0.id) }) {
            let prior = a.first { $0.id == r.id }, next = b.first { $0.id == r.id }
            guard prior != next else { continue }
            func words(_ rule:PaceRule?) -> String {
                guard let rule else { return "None" }
                return (rule.enabled ? "" : "Off · ")+rule.name+" · "+rule.when.summary+" · "+rule.effect
            }
            out.append(PendingEdit(id:next == nil ? "pace-board" : "pace-"+r.id,tab:"pace",section:"Rules",name:r.name,old:words(prior),new:words(next)) {
                self.edit { plan in
                    var rules = plan.rules ?? []
                    let index = rules.firstIndex { $0.id == r.id } ?? a.firstIndex { $0.id == r.id } ?? 0
                    rules.removeAll { $0.id == r.id }
                    if let prior { rules.insert(prior,at:min(index,rules.count)) }
                    plan.rules = rules
                }
            })
        }
        var settings = after
        settings.rules = before.rules
        if settings != before {
            func field<T:Equatable>(_ key:WritableKeyPath<PacePlan,T>,_ title:String,_ render:(T)->String) {
                let a = before[keyPath:key], b = after[keyPath:key]
                guard a != b else { return }
                let mode = title == "Pace mode"
                out.append(PendingEdit(id:mode ? "pace-board" : "pace-settings",tab:"pace",section:mode ? "" : "Usual pace",
                                       name:title,old:render(a),new:render(b)) {
                    self.edit { $0[keyPath:key] = a }
                })
            }
            field(\.name,"Schedule name") { $0 }
            field(\.zone,"Time zone") { $0 }
            field(\.stop,"Stop line") { $0 == true ? "On" : "Off" }
            field(\.aim_range,"Aim range") { $0?.map(paceFigure).joined(separator:"–") ?? "Default" }
            field(\.mode,"Pace mode") { $0 == "in_blocks" ? "In blocks" : $0?.capitalized ?? "Imported" }
            field(\.base,"Usual pace") { base in
                guard let base else { return "Imported" }
                let aim = base.aim.text ?? base.aim.summary
                let pressure = base.slowdown.power == 2 ? "Gentle at first" : "Steady"
                return aim+" · Slow "+paceFigure(base.slowdown.width ?? 0)+" pt · "+pressure
            }
        }
        if out.isEmpty { change("Schedule",summary(before),summary(after)) { self.reset() } }
        return out
    }
}

struct PendingLine: View {
    @ObservedObject var policy: PolicyStore
    @ObservedObject private var drafts = Drafts.shared
    @ObservedObject private var pace = PaceStore.shared
    @State private var open = false
    var previewOpen = false
    @State private var hover: DispatchWorkItem?
    var body: some View {
        let items = drafts.pending(policy)
        Button { hover?.cancel(); open = true } label: {
            HStack(spacing:sc(5)) {
                KitFlap(value:items.count,size:12).fixedSize()
                if open || previewOpen { Text("Changes") }
                else if let latest = drafts.latest(in:items) {
                    Text(latest.name).lineLimit(1).minimumScaleFactor(0.85)
                    Text(latest.old).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName:"arrow.right").font(.sbIcon(9))
                    Text(latest.new).fontWeight(.medium).lineLimit(1)
                }
                Image(systemName:open || previewOpen ? "chevron.down" : "chevron.up").font(.sbIcon(8))
            }.font(PT.caption).contentShape(Rectangle())
        }.buttonStyle(KitPressStyle())
            .onHover { over in
                hover?.cancel()
                if over {
                    let task = DispatchWorkItem { open = true }
                    hover = task
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.3,execute:task)
                }
            }.onDisappear { hover?.cancel() }
            .popover(isPresented:$open,arrowEdge:.top) {
                PendingList(items:items,close:{open = false}).disabled(drafts.batches > 0)
            }
    }
}

struct PendingList: View {
    let items: [PendingEdit]
    let close: () -> Void
    var body: some View {
        ViewThatFits(in:.vertical) {
            contents.fixedSize(horizontal:false,vertical:true)
            ScrollView { contents }
        }.frame(width:PT.width-2*PT.gap).frame(maxHeight:sc(310))
    }
    var contents: some View {
        VStack(spacing:0) {
            ForEach(Array(items.enumerated()),id:\.offset) { i,item in
                if i > 0 { KitRule() }
                HStack {
                    Button { close(); item.visit() } label: {
                        HStack(alignment:.firstTextBaseline,spacing:sc(6)) {
                            Text(item.name).fontWeight(.medium).frame(width:sw(104),alignment:.leading)
                            Text(item.old).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                            Image(systemName:"arrow.right").font(.sbIcon(9))
                            Text(item.new).frame(maxWidth:.infinity,alignment:.leading)
                        }.font(PT.caption).multilineTextAlignment(.leading)
                            .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(KitPressStyle()).footerTip("Go to this setting")
                    Button(action:item.drop) {
                        Image(systemName:"xmark.circle").frame(width:sc(24),height:sc(24))
                    }.buttonStyle(.borderless).footerTip("Drop this change")
                }.padding(.vertical,sc(4)).padding(.horizontal,sc(10))
            }
        }
    }
}

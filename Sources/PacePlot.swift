import SwiftUI

/// Pointer samples stay local to the grip. Only a pause or release publishes the edit.
final class PaceGrip: ObservableObject {
    @Published var position: Double?
    @Published var index: Int?
    var pending: DispatchWorkItem?
    func move(to time:Double, publish:@escaping () -> Void) {
        position = time
        pending?.cancel()
        let item = DispatchWorkItem(block:publish)
        pending = item
        DispatchQueue.main.asyncAfter(deadline:.now()+0.08,execute:item)
    }
    func finish() {
        pending?.cancel()
        pending = nil
        position = nil
    }
}

struct PacePlot: View {
    @ObservedObject var store: PaceStore
    let result: PaceOutput
    @Environment(\.look) private var look
    @ObservedObject var grip: PaceGrip
    /// A picture of a past week: it reads under the pointer and changes nothing.
    let still: Bool
    init(store:PaceStore,result:PaceOutput,still:Bool = false) {
        self.store = store
        self.result = result
        self.still = still
        self.grip = still ? PaceGrip() : store.grip
    }
    private var drag: Double? { grip.position }
    private var handle:Int? {
        get { grip.index }
        nonmutating set { grip.index = newValue }
    }
    @State private var drawing = false
    /// Where the pointer rests, as a time. Only the reading over the chart redraws with it.
    @State private var over: Double?
    private var period: Double { result.hi-result.lo }
    private var grips: [Double] {
        guard !still, let id = store.open, let rule = store.bank.plan.rules?.first(where:{$0.id == id}),
              rule.when.hours != nil, let match = result.current.trace.first(where:{$0.id == id}),
              let start = match.first, let end = match.last else { return [] }
        return [start,end]
    }
    var body: some View {
        VStack(spacing:sc(4)) {
            GeometryReader { geo in
                let axis = sw(32)
                let w = max(1,geo.size.width-axis-3)
                let x: (Double) -> CGFloat = { axis+w*($0-result.lo)/period }
                let times = grips
                ZStack(alignment:.topLeading) {
                    PaceLines(output:result, ticks:ticks).equatable()
                    ForEach(times.indices,id:\.self) { i in
                        let value = handle == i ? drag ?? times[i] : times[i]
                        if value >= result.lo && value <= result.hi {
                            Capsule().fill(look.line("claude").color)
                                .overlay(Capsule().stroke(.primary,lineWidth:1))
                                .frame(width:sc(7),height:sc(19)).position(x:x(value),y:geo.size.height-32)
                        }
                    }
                    if drag == nil, let over = over ?? PicturePoint.share.map({ result.lo+period*$0 }), let p = PacePlot.nearest(result.points,over) {
                        PaceReadingMark(sample:p,time:store.label(p.at,"EEE HH:mm"),x:x(p.at),height:geo.size.height,lo:axis,hi:geo.size.width)
                    }
                    if let drag {
                        Text(store.label(drag,"HH:mm")).font(PT.caption.monospacedDigit())
                            .padding(3).background(.regularMaterial,in:RoundedRectangle(cornerRadius:4))
                            .position(x:min(w,max(32,x(drag))),y:18)
                    }
                }.contentShape(Rectangle())
                    .onContinuousHover { p in
                        var t: Double?
                        if case .active(let l) = p, l.x >= axis { t = result.lo+period*(l.x-axis)/w }
                        if over != t { over = t }
                    }
                    .gesture(still ? nil : DragGesture(minimumDistance:0).onChanged { v in
                        if drag == nil {
                            let nearest = times.indices.min { abs(x(times[$0])-v.startLocation.x) < abs(x(times[$1])-v.startLocation.x) }
                            if let i = nearest, abs(x(times[i])-v.startLocation.x) < 10, v.startLocation.y > geo.size.height-52 { handle = i }
                            drawing = handle == nil && v.startLocation.y > geo.size.height-24
                        }
                        let t = max(result.lo,min(result.hi-1,result.lo+period*(v.location.x-axis)/w))
                        let sample = (t/60).rounded()*60
                        if let handle {
                            grip.move(to:sample) { adjust(handle,sample) }
                        } else {
                            grip.position = sample
                            if !drawing { store.cursor = t; store.preview() }
                        }
                    }.onEnded { v in
                        defer { grip.finish(); handle = nil; drawing = false }
                        if let handle, let drag { adjust(handle,drag); return }
                        if !drawing && abs(v.translation.width) < 3 {
                            store.revealAt = store.cursor
                            store.preview()
                        }
                        if drawing, let drag, abs(v.translation.width) > 4, store.bank.plan.legacy == nil {
                            let begin = max(result.lo,min(result.hi-1,result.lo+period*(v.startLocation.x-axis)/w))
                            let a = min(begin,drag), b = max(begin,drag)
                            var r = PaceRule()
                            r.when.hours = [store.label(a,"HH:mm"),store.label(b,"HH:mm")]
                            store.open = r.id
                            store.cursor = a
                            store.edit { $0.rules?.insert(r,at:0) }
                        }
                    })
                    .transaction { $0.animation = nil }
            }.frame(height:sc(still ? 130 : 178))
                .modifier(CursorKeys(store:store,result:result,on:!still))
                .footerTip(still ? nil : "Drag: cursor + hours below")
            HStack(spacing:sc(10)) {
                key("Used",.clear,[])
                if result.points.contains(where:{$0.projected && $0.pct != nil}) { key("Projected",.clear,[0.5,4]) }
                if result.points.contains(where:{$0.saved != nil}) { key("Saved",.changed,[5,3]) }
                key("Aim",.caution,[])
                if result.points.contains(where:{$0.limit != nil}) { key("Stop",.stop,[3,3]) }
            }.footerTip("Dots are projected use")
        }
    }
    static func nearest(_ points:[PaceSample],_ t:Double) -> PaceSample? {
        points.min { abs($0.at-t) < abs($1.at-t) }
    }
    func adjust(_ index:Int,_ time:Double) {
        guard let id = store.open, let i = store.bank.plan.rules?.firstIndex(where:{$0.id == id}) else { return }
        let word = store.label(time,"HH:mm")
        guard let h = store.bank.plan.rules?[i].when.hours, !h.contains(word) else { return }
        store.edit { $0.rules?[i].when.hours?[index] = word }
    }
    private var ticks: [(Double,String)] {
        if period <= 25*3600 {
            let changes = store.zone.secondsFromGMT(for:Date(timeIntervalSince1970:result.lo)) != store.zone.secondsFromGMT(for:Date(timeIntervalSince1970:result.hi-1))
            return (0..<5).map { i in
                let t = result.lo+period*(Double(i)+0.5)/5
                return (t,store.label(t,changes ? "HH Z" : "HH:mm"))
            }
        }
        return (0..<7).compactMap { i -> (Double,String)? in
            let some = !still && store.zoom == "Days"
            let count = some ? store.days : 7
            guard i < count else { return nil }
            let t = result.lo+period*(Double(i)+0.5)/Double(count)
            return (t,store.label(t,some ? "EEE d" : "EEE"))
        }
    }
    private func key(_ title:String,_ a:Aspect,_ dash:[CGFloat]) -> some View {
        HStack(spacing:4) {
            Path { p in p.move(to:CGPoint(x:0,y:4)); p.addLine(to:CGPoint(x:15,y:4)) }
                .stroke(look.tone(a).color,style:StrokeStyle(lineWidth:dash.isEmpty ? 2.5 : 1.6,lineCap:.round,dash:dash))
                .frame(width:15,height:8)
            Text(title).font(PT.caption).foregroundStyle(.secondary)
        }.fixedSize()
    }
}

private struct CursorKeys: ViewModifier {
    let store: PaceStore, result: PaceOutput, on: Bool
    func body(content: Content) -> some View {
        if on {
            content.keyRow("pace-cursor",RowKeyActions(step:{ n in
                store.cursor = min(result.hi-1,max(result.lo,result.current.at+Double(n)*900))
                store.preview()
            }),name:"Time cursor")
        } else { content }
    }
}

/// The chart's numbers at the pointer: a rule down the chart, and a chip that stays inside its edges.
private struct PaceReadingMark: View {
    let sample: PaceSample, time: String
    let x: CGFloat, height: CGFloat, lo: CGFloat, hi: CGFloat
    @Environment(\.look) private var look

    var body: some View {
        ZStack(alignment:.topLeading) {
            Rectangle().fill(.primary.opacity(0.35)).frame(width:1,height:height-22).position(x:x,y:(height-22)/2+4)
            HStack(spacing:sc(6)) {
                Text(time).foregroundStyle(.secondary)
                if let used = sample.pct { part(sample.projected ? "Projected" : "Used",used,.clear) }
                if let aim = sample.aim { part("Aim",aim,.caution) }
                if let stop = sample.limit { part("Stop",stop,.stop) }
            }
            .font(PT.caption.monospacedDigit()).lineLimit(1).fixedSize()
            .padding(.horizontal,6).padding(.vertical,3)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:look.radius.control))
            .modifier(StayInside(x:x,lo:lo,hi:hi,y:(sample.aim ?? sample.pct ?? 0) > 50 ? height-58 : 8))
        }.allowsHitTesting(false)
    }
    private func part(_ word:String,_ v:Double,_ a:Aspect) -> some View {
        HStack(spacing:3) {
            Circle().fill(look.tone(a).color).frame(width:5,height:5)
            Text("\(word) \(Int(v.rounded()))%")
        }
    }
}

/// Centres a chip on a point and slides it back in at either end.
private struct StayInside: ViewModifier {
    let x: CGFloat, lo: CGFloat, hi: CGFloat, y: CGFloat
    @State private var width: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of:g.size.width) { _,w in width = w } })
            .offset(x:max(lo,min(hi-width,x-width/2)),y:y)
    }
}

private struct PaceLines: View, Equatable {
    static func == (lhs:Self,rhs:Self) -> Bool { lhs.output.identity == rhs.output.identity && lhs.output.lo == rhs.output.lo && lhs.output.hi == rhs.output.hi && lhs.ticks.map(\.1) == rhs.ticks.map(\.1) }
    let output: PaceOutput
    let ticks: [(Double,String)]
    @Environment(\.look) var look
    @Environment(\.colorScheme) var scheme
    func color(_ t: Tone) -> Color { Color(nsColor:scheme == .dark ? t.dark : t.light) }
    var body: some View {
        Canvas { ctx,size in
            let axis = sw(32)
            let w = size.width-axis-3, h = size.height-30
            func x(_ t: Double) -> CGFloat { axis+w*(t-output.lo)/(output.hi-output.lo) }
            func y(_ v: Double) -> CGFloat { 8+h*(100-min(103,max(0,v)))/100 }
            let bed = Path(roundedRect:CGRect(x:axis,y:4,width:w,height:h+8),cornerRadius:4)
            ctx.fill(bed,with:.color(color(look.trackFill)))
            let rail = color(look.trackRail), aim = color(look.aspect.caution), meter = color(look.aspect.clear)
            func text(_ s:String, _ a:Double, _ b:Double, anchor:UnitPoint = .center) {
                ctx.draw(Text(s).font(.sb(10)).monospacedDigit().foregroundColor(.secondary),at:CGPoint(x:a,y:b),anchor:anchor)
            }
            func stroke(_ pts:[CGPoint], _ ink:Color, _ weight:Double = 1, _ dash:[CGFloat] = []) {
                var p = Path()
                p.addLines(pts)
                ctx.stroke(p,with:.color(ink),style:StrokeStyle(lineWidth:weight,lineCap:.round,lineJoin:.round,dash:dash))
            }
            for v in stride(from:0.0,through:100.0,by:20) {
                text("\(Int(v))%",axis-4,y(v),anchor:.trailing)
                stroke([CGPoint(x:axis,y:y(v)),CGPoint(x:w+axis,y:y(v))],rail.opacity(0.5),0.7)
            }
            for (t,word) in ticks {
                text(word,x(t),h+23)
                stroke([CGPoint(x:x(t),y:4),CGPoint(x:x(t),y:h+12)],rail.opacity(0.6),0.8,[2,3])
            }
            func draw(_ field:KeyPath<PaceSample,Double?>,_ ink:Color,_ weight:Double,_ dash:[CGFloat],_ projection:Bool? = nil) {
                var pts: [CGPoint] = [], lows: [CGPoint] = []
                func flush() {
                    guard !pts.isEmpty else { return }
                    if !lows.isEmpty {
                        var fill = Path()
                        fill.addLines(pts+lows.reversed())
                        fill.closeSubpath()
                        ctx.fill(fill,with:.color(aim.opacity(0.35)))
                    }
                    stroke(pts,ink,weight,dash)
                    pts = []; lows = []
                }
                for row in output.points {
                    guard let v = row[keyPath:field], projection == nil || projection == row.projected else { flush(); continue }
                    pts.append(CGPoint(x:x(row.at),y:y(v)))
                    if field == \.aim, let start = row.start { lows.append(CGPoint(x:x(row.at),y:y(start))) }
                }
                flush()
            }
            draw(\.saved,color(look.aspect.changed),1.4,[6,4])
            draw(\.aim,aim,2,[])
            draw(\.limit,color(look.aspect.stop),1.3,[3,3])
            draw(\.pct,meter,2.2,[],false)
            draw(\.pct,meter,2,[0.5,4],true)
            ctx.stroke(bed,with:.color(rail),lineWidth:1)
            let c = output.current
            stroke([CGPoint(x:x(c.at),y:4),CGPoint(x:x(c.at),y:h+12)],.primary.opacity(0.72))
            if let used = c.pct {
                let dot = Path(ellipseIn:CGRect(x:x(c.at)-4,y:y(used)-4,width:8,height:8))
                ctx.fill(dot,with:.color(meter))
                ctx.stroke(dot,with:.color(.primary),lineWidth:1.5)
            }
        }
    }
}

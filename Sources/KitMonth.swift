import SwiftUI

// ── A month to pick a day from ──────────────────────────────────────────────

/// One month as a grid of days, in the app's own sizes and colours. Every place that picks a date draws this one.
/// Days before `from` are shown faint and cannot be picked.
struct KitMonth: View {
    @Binding var date: Date
    var zone: TimeZone = .current
    var from: Date?
    /// Called after a day is clicked, for a popover that closes on a pick.
    var picked: () -> Void = {}
    @State private var ahead = 0
    @State private var over: Date?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        c.firstWeekday = 2
        return c
    }

    /// The days of the month `date` is in, Monday first, with nil for the blanks before the first.
    static func days(of date: Date, _ cal: Calendar) -> [Date?] {
        guard let month = cal.dateInterval(of: .month, for: date) else { return [] }
        let lead = (cal.component(.weekday, from: month.start) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: date)?.count ?? 0
        return Array(repeating: nil, count: lead) + (0..<count).map { cal.date(byAdding: .day, value: $0, to: month.start) }
    }

    /// `day` with the time of day `date` already has.
    static func moved(_ date: Date, to day: Date, _ cal: Calendar) -> Date {
        let t = cal.dateComponents([.hour, .minute], from: date)
        return cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: day) ?? day
    }

    var body: some View {
        let cal = Self.calendar(zone)
        let shown = cal.date(byAdding: .month, value: ahead, to: cal.dateInterval(of: .month, for: date)?.start ?? date) ?? date
        let days = Self.days(of: shown, cal), today = Date(), floor = from.map { cal.startOfDay(for: $0) }
        VStack(spacing: PT.gapXS) {
            HStack(spacing: PT.gapXS) {
                Text(shown.formatted(Date.FormatStyle(timeZone: zone).month(.wide).year())).font(PT.label.weight(.semibold))
                Spacer(minLength: 0)
                turn("chevron.left", "Previous month") { ahead -= 1 }
                turn("circle.fill", "Today") { ahead = 0; pick(today, cal) }
                turn("chevron.right", "Next month") { ahead += 1 }
            }
            .padding(.leading, PT.gapS)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: sc(2)) {
                ForEach(Array("MTWTFSS".enumerated()), id: \.offset) { _, d in
                    Text(String(d)).font(PT.caption).foregroundStyle(look.faint.color).frame(height: sc(18))
                }
                // six rows always, so the popover keeps its height from month to month
                ForEach(0..<42, id: \.self) { i in
                    if i < days.count, let d = days[i] { cell(d, cal, today, floor) } else { Color.clear.frame(height: sc(26)) }
                }
            }
        }
        .frame(width: sw(224))
        .onChange(of: date) { _, _ in ahead = 0 }
    }

    private func pick(_ d: Date, _ cal: Calendar) {
        date = Self.moved(date, to: d, cal)
        picked()
    }

    private func cell(_ d: Date, _ cal: Calendar, _ today: Date, _ floor: Date?) -> some View {
        let on = cal.isDate(d, inSameDayAs: date), now = cal.isDate(d, inSameDayAs: today), past = floor.map { d < $0 } ?? false
        let ink = look.line(space).color
        return Button { pick(d, cal) } label: {
            Text("\(cal.component(.day, from: d))").font(PT.label.weight(on || now ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(past ? look.faint.color : now && !on ? ink : Color.primary)
                .frame(maxWidth: .infinity).frame(height: sc(26))
                .background(RoundedRectangle(cornerRadius: sc(6)).fill(on ? ink.opacity(0.32) : over == d && !past ? look.cardHover.color : .clear))
                .overlay(RoundedRectangle(cornerRadius: sc(6)).strokeBorder(ink.opacity(on ? 0.8 : 0), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle(radius: sc(6))).disabled(past)
        .onHover { over = $0 ? d : over == d ? nil : over }
        .accessibilityLabel(d.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: zone))).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func turn(_ symbol: String, _ tip: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.sbIcon(symbol == "circle.fill" ? 6 : 10, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: PT.hit, height: PT.hit).contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle()).footerTip(tip).accessibilityLabel(tip)
    }
}

/// The month grid's days and a pick that keeps the time, against fixed dates.
func probeMonth() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let cal = KitMonth.calendar(TimeZone(identifier: "Asia/Kolkata")!)
    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    let feb = KitMonth.days(of: day(2026, 2, 14), cal), aug = KitMonth.days(of: day(2026, 8, 1), cal)
    check("February 2026 starts on a Sunday, the last place of the first row", feb.prefix(6).allSatisfy { $0 == nil } && feb.count == 34, "\(feb.count)")
    check("the longest month still fits six rows", aug.count == 36 && aug.count <= 42, "\(aug.count)")
    check("picking a day keeps the time", KitMonth.moved(day(2026, 12, 19, 17, 45), to: day(2027, 1, 3), cal) == day(2027, 1, 3, 17, 45))
    return lines
}

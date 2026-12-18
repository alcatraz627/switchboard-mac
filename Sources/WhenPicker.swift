// WhenPicker.swift
// The one control for picking a time, used by every snooze, timed flip, note
// expiry, reminder and timer: a menu that opens under the pointer. Its first
// line is a field that reads "in 90m", "3h", "tomorrow 9am" or "fri 5pm", with a
// calendar beside it; the usual lengths follow, each with the time it ends.

import AppKit
import SwiftUI

/// A named moment relative to now, such as "in 1 hour" or "tomorrow 9 AM".
struct WhenPreset: Identifiable {
    let label: String
    /// Names a day rather than a length, so what was shown is what is picked, even after midnight.
    var named = false
    let date: () -> Date
    var id: String { label }

    /// The time a click gives: a named day as it was shown, a length counted from the click.
    func picked(shown: Date, now: Date = Date()) -> Date { named && shown > now ? shown : date() }

    static func inMinutes(_ m: Int) -> WhenPreset {
        WhenPreset(label: m < 60 ? "\(m) min" : m % 60 == 0 ? (m == 60 ? "1 hour" : "\(m / 60) hours") : "\(m / 60) h \(m % 60) m") {
            Date().addingTimeInterval(TimeInterval(m * 60))
        }
    }
    static func inDays(_ d: Int) -> WhenPreset {
        WhenPreset(label: d == 7 ? "1 week" : d == 30 ? "1 month" : "\(d) days") { Date().addingTimeInterval(TimeInterval(d * 86400)) }
    }
    static func at(_ label: String, dayOffset: Int, hour: Int, minute: Int = 0) -> WhenPreset {
        WhenPreset(label: label, named: true) {
            let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: Date()) ?? Date()
            return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
    }
    static let endOfToday = at("End of day", dayOffset: 0, hour: 23, minute: 59)
    static let tomorrowMorning = at("Tomorrow", dayOffset: 1, hour: 9)
    static let tonight = at("Tonight", dayOffset: 0, hour: 20)

    /// For switches and snoozes: the next hours and days.
    static let short: [WhenPreset] = [inMinutes(30), inMinutes(60), inMinutes(120), inMinutes(240),
                                      endOfToday, tomorrowMorning, inDays(3), inDays(7)]
    /// For notes and reminders: further out.
    static let long: [WhenPreset] = [inMinutes(60), inMinutes(180), tonight, tomorrowMorning,
                                     inDays(3), inDays(7), inDays(30)]
    /// For timers: minutes first.
    static let timer: [WhenPreset] = [inMinutes(1), inMinutes(5), inMinutes(10), inMinutes(15),
                                      inMinutes(25), inMinutes(30), inMinutes(45), inMinutes(60)]
}

enum WhenText {
    /// Reads a typed time: "90m", "in 3h", "2d", "1h30m", or anything
    /// macOS recognises as a date ("tomorrow 9am", "fri 5pm", "2 Oct 14:00").
    static func parse(_ s: String, now: Date = Date()) -> Date? {
        let raw = s.trimmingCharacters(in: .whitespaces)
        var t = raw.lowercased()
        if t.hasPrefix("in ") { t.removeFirst(3) }
        guard !t.isEmpty else { return nil }
        if let secs = duration(t) { return secs > 0 ? now.addingTimeInterval(secs) : nil }

        // macOS reads the time of day; the day itself is worked out here from
        // `now`, because the detector resolves "tomorrow" against the real clock.
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let m = d.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)), let found = m.date else { return nil }
        let cal = Calendar.current
        let time = cal.dateComponents([.hour, .minute], from: found)
        func on(_ day: Date) -> Date? { cal.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day) }
        let today = cal.startOfDay(for: now)
        let words = t.split(whereSeparator: { !$0.isLetter }).map(String.init)
        if words.contains("today") { return on(today) }
        if words.contains("tomorrow") || words.contains("tmrw") {
            return cal.date(byAdding: .day, value: 1, to: today).flatMap(on)
        }
        let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        if let w = words.first(where: { w in days.contains { w.hasPrefix($0) } }), let idx = days.firstIndex(where: { w.hasPrefix($0) }) {
            // The next such weekday; today's own weekday counts only while its time is ahead.
            let ahead = (idx + 1 - cal.component(.weekday, from: now) + 7) % 7
            guard let candidate = cal.date(byAdding: .day, value: ahead, to: today).flatMap(on) else { return nil }
            return candidate > now ? candidate : cal.date(byAdding: .day, value: 7, to: candidate)
        }
        if t.range(of: #"^\d{1,2}(:\d{2})?\s*(am|pm)?$"#, options: .regularExpression) != nil {
            // A time alone means its next occurrence.
            guard let c = on(today) else { return nil }
            return c > now ? c : cal.date(byAdding: .day, value: 1, to: c)
        }
        return found
    }

    /// Seconds in a typed duration: "90m", "1h30m", "1d 2h", "5 min", "2 hours", "1.5h".
    static func duration(_ t: String) -> TimeInterval? {
        var s = t
        for (words, unit) in [(["minutes", "minute", "mins", "min"], "m"), (["hours", "hour", "hrs", "hr"], "h"), (["days", "day"], "d")] {
            for w in words { s = s.replacingOccurrences(of: #"(\d)\s*"# + w + #"\b"#, with: "$1" + unit, options: .regularExpression) }
        }
        let pair = #"(\d+(?:\.\d+)?)\s*([dhm])"#
        guard s.range(of: "^\\s*(" + pair + "\\s*)+$", options: .regularExpression) != nil,
              let re = try? NSRegularExpression(pattern: pair) else { return nil }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reduce(0) { total, m in
            let n = Double((s as NSString).substring(with: m.range(at: 1))) ?? 0
            let unit = (s as NSString).substring(with: m.range(at: 2))
            return total + n * (unit == "d" ? 86400 : unit == "h" ? 3600 : 60)
        }
    }

    /// When it ends, in as few words as tell it apart: "5:00 PM" today, "Thu 9:00 AM" this week, "Thu 2 Oct" beyond.
    static func end(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        let f = DateFormatter()
        f.dateFormat = days == 0 ? "h:mm a" : (1..<7).contains(days) ? "EEE h:mm a" : "EEE d MMM"
        return f.string(from: d)
    }

    /// "Thu 2 Oct, 5:00 PM · in 3h 20m".
    static func describe(_ d: Date, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "'today', h:mm a" : Calendar.current.isDateInTomorrow(d) ? "'tomorrow', h:mm a" : "EEE d MMM, h:mm a"
        let s = Int(d.timeIntervalSince(now))
        let rel = s <= 0 ? "now" : s < 3600 ? "in \(max(1, s / 60))m" : s < 86400 ? "in \(s / 3600)h \((s % 3600) / 60)m" : "in \(s / 86400)d \((s % 86400) / 3600)h"
        return f.string(from: d) + " · " + rel
    }
}

/// Typed times the picker must read, checked against a fixed "now".
func probeWhen() -> [String] {
    let now = Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 14, minute: 0))!
    func mins(_ s: String) -> Int? { WhenText.parse(s, now: now).map { Int($0.timeIntervalSince(now) / 60) } }
    func line(_ name: String, _ ok: Bool, _ got: String) -> String { "\(ok ? "ok  " : "FAIL") \(name)\(ok ? "" : " (got: \(got))")" }
    // Every relative day is judged against the injected "now" (Wed 15 Jan 2025, 14:00, far from any real today), never the real clock.
    func at(_ s: String) -> String {
        guard let d = WhenText.parse(s, now: now) else { return "nil" }
        let c = Calendar.current.dateComponents([.month, .day, .hour, .minute], from: d)
        return "\(c.month!)/\(c.day!) \(c.hour!):\(String(format: "%02d", c.minute!))"
    }
    let cases: [(String, Int)] = [("90m", 90), ("in 3h", 180), ("1h30m", 90), ("2d", 2880), ("1d30m", 1470),
                                  ("5 min", 5), ("10 mins", 10), ("45 minutes", 45), ("2 hours", 120),
                                  ("1 hr 15 min", 75), ("3 days", 4320), ("1.5h", 90)]
    return cases.map { s, want in line("\"\(s)\" is \(want) minutes", mins(s) == want, "\(mins(s) ?? -1)") } + [
        line("tomorrow 9am is the next day at 9", at("tomorrow 9am") == "1/16 9:00", at("tomorrow 9am")),
        line("9am, already past today, is tomorrow at 9", at("9am") == "1/16 9:00", at("9am")),
        line("\" 9am\" with a leading space reads the same", at(" 9am") == "1/16 9:00", at(" 9am")),
        line("5pm, still ahead today, is today", at("5pm") == "1/15 17:00", at("5pm")),
        line("today 9am stays today even though it has passed", at("today 9am") == "1/15 9:00", at("today 9am")),
        line("fri 5pm is the coming Friday", at("fri 5pm") == "1/17 17:00", at("fri 5pm")),
        line("wed 9am, today's weekday but passed, is next week", at("wed 9am") == "1/22 9:00", at("wed 9am")),
        line("an absolute date is kept as written", at("2 Oct 14:30") == "10/2 14:30", at("2 Oct 14:30")),
        line("an end today has no day, this week names it, later or past is a date", {
            [(90, "h:mm a"), (2880, "EEE h:mm a"), (10080, "EEE d MMM"), (-7200, "EEE d MMM")].allSatisfy { m, format in
                let d = now.addingTimeInterval(Double(m) * 60), f = DateFormatter()
                f.dateFormat = format
                return WhenText.end(d, now: now) == f.string(from: d)
            }
        }(), [90, 2880, 10080, -7200].map { WhenText.end(now.addingTimeInterval(Double($0) * 60), now: now) }.joined(separator: ", ")),
        line("a named day picked after midnight stays the day that was shown", {
            let shown = Date().addingTimeInterval(3600)
            return WhenPreset.tomorrowMorning.picked(shown: shown) == shown && WhenPreset.inMinutes(30).picked(shown: shown) != shown
        }(), "another day"),
        line("nonsense reads as nothing", WhenText.parse("blah", now: now) == nil, "a date"),
        line("zero is not a time", WhenText.parse("0m", now: now) == nil, "a date")]
}

/// The menu's body. `choices` adds a pick under the field (Switch to Allow / Block):
/// segmented for up to three, a menu for more; `extra` adds actions at the end such as "No expiry" or "End now".
struct WhenPanel: View {
    let title: String
    let presets: [WhenPreset]
    var choices: [String] = []
    var extra: [(String, () -> Void)] = []
    /// The timer templates every device shares, as a time from now: "10 min Pasta" sets the time ten minutes ahead.
    var templates: [WhenTemplate] = []
    var initial: Date? = nil
    var initialChoice = 0
    /// Text already in the field, for a picture of the menu while someone types.
    var typing = ""
    let onPick: (Date, Int) -> Void
    var dismiss: () -> Void = {}

    @State private var choice = 0
    @State private var typed = ""
    @State private var custom = Date().addingTimeInterval(3600)
    @State private var showCalendar = Self.calendarFirst
    /// Opens on the calendar, for a picture of it.
    static var calendarFirst = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    static var pad: CGFloat { sc(6) }
    static var fieldHeight: CGFloat { sc(34) }
    /// How far below the menu's top edge the middle of the typing field sits.
    static var fieldMiddle: CGFloat { pad + fieldHeight / 2 }
    /// Templates past this many scroll, so the menu stays short enough to open downwards.
    private static let templateRows = 4

    private var typedDate: Date? { WhenText.parse(typed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            VStack(alignment: .leading, spacing: PT.gapXS) {
                Text(title).font(PT.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if choices.count > 1 {
                    // The same rule as every other choice: up to three side by side, more in a menu.
                    KitChoice(title: title, options: choices.enumerated().map { ($0.offset, $0.element, Names.optionIcon($0.element)) },
                              value: $choice, menu: choices.count > PolicyItem.maxSegments)
                }
            }
            .padding(.horizontal, sc(8)).padding(.vertical, PT.gapS)
            if showCalendar { calendar } else { lengths }
            if !extra.isEmpty {
                KitRule().padding(.vertical, PT.gapXS)
                ForEach(Array(extra.enumerated()), id: \.offset) { _, e in
                    WhenMenuRow(title: e.0) { e.1(); dismiss() }
                }
            }
        }
        .padding(Self.pad)
        .frame(width: sw(272))
        .onAppear {
            choice = initialChoice
            typed = typing
            if let i = initial { custom = i }
            Front.activate()
            fieldFocused = true
        }
    }

    private var field: some View {
        HStack(spacing: PT.gapS) {
            TextField(title, text: $typed, prompt: Text("45m, fri 5pm").foregroundColor(look.faint.color))
                .textFieldStyle(.plain).font(PT.label)
                .focused($fieldFocused)
                .footerTip("Example: tomorrow 9am")
                .onSubmit { if let d = typedDate { pick(d) } }
                // Escape lets go of the keyboard; a second Escape closes the menu
                .onExitCommand { fieldFocused = false }
            if !typed.isEmpty {
                Text(typedDate.map { WhenText.end($0) } ?? "Not a time").font(PT.caption).monospacedDigit().lineLimit(1).fixedSize()
                    .foregroundStyle((typedDate ?? .distantPast) <= Date() ? AnyShapeStyle(look.word(.caution).color) : AnyShapeStyle(.secondary))
                    .help(typedDate.map { WhenText.describe($0) } ?? "")
            }
            Button { withAnimation(Motion.slow) { showCalendar.toggle() } } label: {
                Image(systemName: "calendar").font(.sbIcon(12))
                    .foregroundStyle(showCalendar ? AnyShapeStyle(look.line(space).color) : AnyShapeStyle(.secondary))
                    .frame(width: PT.hit, height: PT.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain).footerTip("Pick on a calendar")
        }
        .padding(.leading, sc(8)).padding(.trailing, sc(3))
        .frame(height: Self.fieldHeight)
        .background(RoundedRectangle(cornerRadius: look.radius.control).fill(Color.primary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: look.radius.control)
            .strokeBorder(look.line(space).color.opacity(fieldFocused ? 0.7 : 0), lineWidth: 1))
    }

    @ViewBuilder private var lengths: some View {
        ForEach(presets) { p in
            let shown = p.date()
            WhenMenuRow(title: p.label, date: shown) { pick(p.picked(shown: shown)) }
        }
        if !templates.isEmpty {
            KitRule().padding(.vertical, PT.gapXS)
            if templates.count > Self.templateRows {
                ScrollView { templateList }.frame(height: WhenMenuRow.height * (CGFloat(Self.templateRows) + 0.5))
            } else { templateList }
        }
    }

    private var templateList: some View {
        VStack(spacing: 0) {
            ForEach(templates) { t in WhenMenuRow(icon: "bookmark", title: t.title, date: t.date(), full: t.title) { pick(t.date()) } }
        }
    }

    private var calendar: some View {
        VStack(alignment: .leading, spacing: PT.gapS) {
            KitMonth(date: $custom, from: Date()).frame(maxWidth: .infinity)
            HStack(spacing: PT.gapS) {
                FormDate(key: "when-menu", date: $custom, zone: .current).time
                Text(custom <= Date() ? "Passed" : "in " + countdownText(to: custom, now: Date())).font(PT.caption).monospacedDigit().lineLimit(1)
                    .foregroundStyle(custom <= Date() ? AnyShapeStyle(look.word(.caution).color) : AnyShapeStyle(.secondary))
            }
            Button { pick(custom) } label: { Text("Set").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(look.line(space).color).sbControlSize(.regular)
                .keyboardShortcut(.defaultAction).disabled(custom <= Date())
        }
        .padding(.horizontal, sc(8)).padding(.bottom, PT.gapXS)
    }

    private func pick(_ d: Date) {
        onPick(d, choice)
        dismiss()
    }
}

/// One line of the time menu: a length or an action, with the time it ends at the right. As high as any other menu row.
private struct WhenMenuRow: View {
    static var height: CGFloat { sc(32) }
    var icon: String? = nil
    let title: String
    var date: Date? = nil
    /// A name that may be cut short on the row, read whole in the tooltip.
    var full: String? = nil
    let pick: () -> Void
    @State private var hover = false
    @Environment(\.look) private var look

    var body: some View {
        Button(action: pick) {
            HStack(spacing: PT.gapS) {
                if let icon { Image(systemName: icon).font(.sbIcon(11)).foregroundStyle(.secondary).frame(width: si(14)) }
                Text(title).font(PT.label).foregroundStyle(.primary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: PT.gapXS)
                if let date {
                    Text(WhenText.end(date)).font(PT.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
            }
            .padding(.horizontal, sc(8)).frame(height: Self.height)
            .background(RoundedRectangle(cornerRadius: look.radius.control).fill(hover ? look.cardHover.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help([full, date.map { WhenText.describe($0) }].compactMap { $0 }.joined(separator: " · "))
    }
}

/// One shared timer template offered as a time: its label and minutes, as the phone's list shows them.
struct WhenTemplate: Identifiable {
    let id: String
    let title: String
    let minutes: Int
    func date(from now: Date = Date()) -> Date { now.addingTimeInterval(Double(minutes) * 60) }

    /// The templates in `.reminders/templates`, newest first, with their length in the title ("10 min Pasta").
    static func shared(_ list: [RunTemplate]) -> [WhenTemplate] {
        list.map { WhenTemplate(id: $0.id, title: words($0.minutes) + " " + $0.label, minutes: $0.minutes) }
    }
    static func words(_ minutes: Int) -> String {
        minutes >= 60 && minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes) min"
    }
}

/// A small icon or label that opens the time menu over itself, so a second click, or typing, is already in its field.
struct WhenButton<Label: View>: View {
    let title: String
    let presets: [WhenPreset]
    var choices: [String] = []
    var extra: [(String, () -> Void)] = []
    var templates: [WhenTemplate] = []
    var initial: Date? = nil
    /// Which of `choices` is picked when it opens, such as a reminder's current repeat.
    var initialChoice = 0
    let onPick: (Date, Int) -> Void
    /// Lets the owner of the button open it too, as Enter in a field beside it does.
    var isOpen: Binding<Bool>? = nil
    @ViewBuilder let label: () -> Label
    @State private var open = false
    @State private var size = CGSize.zero
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    /// macOS draws a popover's arrow between its anchor and its content, this tall.
    private static var arrow: CGFloat { 13 }
    /// The anchor sits above the control by as much as puts the field's middle on the control's middle.
    private var anchor: CGRect {
        CGRect(x: 0, y: size.height / 2 - WhenPanel.fieldMiddle - Self.arrow - 1, width: max(1, size.width), height: 1)
    }

    var body: some View {
        let shown = isOpen ?? $open
        Button { shown.wrappedValue.toggle() } label: { label() }
            .buttonStyle(.plain)
            // a popover is a window of its own, which macOS pulls onto a screen; a quiet run leaves it shut
            .background(GeometryReader { g in
                Color.clear.onAppear { size = g.size }.onChange(of: g.size) { size = $0 }
            })
            .popover(isPresented: Front.quiet ? .constant(false) : shown, attachmentAnchor: .rect(.rect(anchor)), arrowEdge: .bottom) {
                WhenPanel(title: title, presets: presets, choices: choices, extra: extra, templates: templates, initial: initial,
                          initialChoice: initialChoice, onPick: onPick, dismiss: { shown.wrappedValue = false })
                    .environment(\.look, look).environment(\.lineSpace, space)
            }
    }
}

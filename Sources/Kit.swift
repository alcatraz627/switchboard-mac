import SwiftUI

// ── Kit: the parts every panel tab is built from ────────────────────────────
// One grammar for a row (a mark, a name, one control, a state word, a slot of
// icons that appear on hover or when the keyboard is on the row), one lamp for
// every state, one plate for a section, one card. Colours come from `Look` and
// nothing else, so a later look changes the values and these views stay as they are.

// ── Two type roles the look adds ─────────────────────────────────────────────
extension PT {
    /// A section's plate: condensed capitals, a little tracking.
    static var plate: Font { .sb(12, weight: .semibold).width(.condensed) }
    /// A figure that should read at a glance: condensed, bold, digits that do not jitter.
    static func figure(_ size: CGFloat) -> Font { .sb(size, weight: .bold).width(.condensed).monospacedDigit() }
}

private struct LineSpaceKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    /// The space whose line colour tints this part of the panel: a switch's on colour, a section's icon.
    /// Empty means no space, which draws in the accent colour.
    var lineSpace: String {
        get { self[LineSpaceKey.self] }
        set { self[LineSpaceKey.self] = newValue }
    }
}

/// What a group of rows wants every row inside it to wear without each row being told: a lamp in
/// the mark column, an indent under the switch above. A row's own mark and indent win.
struct KitRowDecor {
    var mark: KitMark = .none
    var indent = false
    /// A line under the name, and something at the row's end such as a chevron, for a row the group draws more under.
    var under: AnyView?
    var tail: AnyView?
    /// What a click on the row does, outside its controls, for a row the group opens.
    var click: (() -> Void)?
}

private struct KitRowDecorKey: EnvironmentKey { static let defaultValue = KitRowDecor() }
extension EnvironmentValues {
    var kitRowDecor: KitRowDecor {
        get { self[KitRowDecorKey.self] }
        set { self[KitRowDecorKey.self] = newValue }
    }
}

extension View {
    /// Rows inside this view get a mark and an indent unless they bring their own.
    func kitRowDecor(mark: KitMark = .none, indent: Bool = false, under: AnyView? = nil, tail: AnyView? = nil, click: (() -> Void)? = nil) -> some View {
        environment(\.kitRowDecor, KitRowDecor(mark: mark, indent: indent, under: under, tail: tail, click: click))
    }
}

/// What a lamp or a state word is saying: all clear, take care, stop, nothing happening, or changed.
enum Aspect { case clear, caution, stop, idle, changed }

extension Look {
    func tone(_ a: Aspect) -> Tone {
        switch a {
        case .clear: return aspect.clear
        case .caution: return aspect.caution
        case .stop: return aspect.stop
        case .idle: return aspect.idle
        case .changed: return aspect.changed
        }
    }
    /// The colour for a word in an aspect: amber is darker in light so it reads on a board.
    func word(_ a: Aspect) -> Tone { a == .caution ? cautionText : tone(a) }
}

private extension Tone {
    func alpha(_ a: CGFloat) -> Tone { Tone(dark.withAlphaComponent(a), light.withAlphaComponent(a)) }
    func mixed(with other: NSColor, _ f: CGFloat) -> Tone {
        Tone(dark.blended(withFraction: f, of: other) ?? dark, light.blended(withFraction: f, of: other) ?? light)
    }
}

// ── Lamp ────────────────────────────────────────────────────────────────────

/// A small signal lamp: lit for an active state, a ring for a state that is held back.
struct KitLamp: View {
    let aspect: Aspect
    var hold = false
    @Environment(\.look) private var look

    var body: some View {
        let t = look.tone(aspect)
        let d = si(9)
        Group {
            if hold {
                Circle().strokeBorder(t.color, lineWidth: 1.6)
            } else if aspect == .idle {
                Circle().fill(t.alpha(0.55).color)
                    .overlay(Circle().strokeBorder(t.alpha(0.7).color, lineWidth: 1))
            } else {
                Circle().fill(RadialGradient(colors: [t.mixed(with: .white, 0.55).color, t.color],
                                             center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: d * 0.6))
                    .overlay(Circle().strokeBorder(t.mixed(with: .black, 0.55).color, lineWidth: 1))
            }
        }
        .frame(width: d, height: d)
        // a lamp that changes aspect fades to its new colour instead of jumping
        .animation(Motion.fast, value: aspect)
    }
}

/// A state worth a colour: the lamp says which, the word beside it stays in plain ink.
struct KitStatus: View {
    let aspect: Aspect
    let word: String

    var body: some View {
        HStack(spacing: sc(5)) {
            KitLamp(aspect: aspect)
            Text(word).font(PT.caption.monospacedDigit()).foregroundStyle(.primary.opacity(0.85))
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
}

// ── Press, change ───────────────────────────────────────────────────────────

/// A button style that shows a press: the label dims onto the hover fill while the button is held,
/// and fades back when it lets go. It draws nothing at rest.
struct KitPressStyle: ButtonStyle {
    var radius: CGFloat = 5

    func makeBody(configuration: Configuration) -> some View {
        Pressed(label: configuration.label, pressed: configuration.isPressed, radius: radius)
    }

    private struct Pressed: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let radius: CGFloat
        @Environment(\.look) private var look

        var body: some View {
            label
                .opacity(pressed ? 0.6 : 1)
                .background(RoundedRectangle(cornerRadius: radius).fill(look.cardHover.color).opacity(pressed ? 1 : 0))
                .animation(Motion.fast, value: pressed)
        }
    }
}

/// One wake-up for the next fade, however many rows just changed.
final class ChangeClock {
    static let shared = ChangeClock()
    private var pending: [UUID: (at: TimeInterval, fade: () -> Void)] = [:]
    private var timer: Timer?
    private var due: TimeInterval?
    var idle: Bool { timer == nil && pending.isEmpty }

    static func active(_ start: TimeInterval?, at now: TimeInterval) -> Bool {
        guard let start else { return false }
        return now - start < 6
    }

    func start(_ id: UUID, at now: TimeInterval, fade: @escaping () -> Void) {
        pending[id] = (now + 3, fade)
        schedule()
    }

    func cancel(_ id: UUID) {
        pending[id] = nil
        schedule()
    }

    private func schedule() {
        let first = pending.values.map(\.at).min()
        guard first != due else { return }
        timer?.invalidate()
        timer = nil
        due = first
        guard let first else { return }
        let t = Timer(timeInterval: max(0, first - CACurrentMediaTime()), repeats: false) { [weak self] _ in
            self?.fire(at: CACurrentMediaTime())
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func fire(at now: TimeInterval) {
        timer?.invalidate()
        timer = nil
        due = nil
        for (id, entry) in pending where entry.at <= now {
            pending[id] = nil
            entry.fade()
        }
        schedule()
    }
}

private struct ChangeFlash<V: Equatable>: ViewModifier {
    let value: V
    let hover: Bool
    @State private var lit = false
    @State private var start: TimeInterval?
    @State private var id: UUID?
    @Environment(\.look) private var look

    private func light() {
        let now = CACurrentMediaTime()
        let key = id ?? UUID()
        id = key
        start = now
        var jump = Transaction()
        jump.disablesAnimations = true
        withTransaction(jump) { lit = true }
        ChangeClock.shared.start(key, at: now) {
            withAnimation(Motion.reduced ? nil : .linear(duration: 3)) { lit = false }
        }
    }

    func body(content: Content) -> some View {
        content
            .background(look.cardHover.color.opacity(lit ? 1 : 0).allowsHitTesting(false))
            .onChange(of: value) { light() }
            .onChange(of: hover) {
                if hover, ChangeClock.active(start, at: CACurrentMediaTime()) { light() }
            }
            .onDisappear {
                if let id { ChangeClock.shared.cancel(id); lit = false; start = nil }
            }
    }
}

extension View {
    func changeFlash<V: Equatable>(value: V, hover: Bool) -> some View {
        modifier(ChangeFlash(value: value, hover: hover))
    }
}

// ── Section plate ───────────────────────────────────────────────────────────

/// The heading over a group of rows: the section's icon in its line colour, the
/// name in capitals, a rule, and optionally something at the far end (an age, a refresh).
/// In light the name sits on a dark plate and the rule is double.
struct KitSection<Trailing: View>: View {
    let title: String
    var icon: String?
    let trailing: Trailing
    private var after: AnyView?
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space
    @Environment(\.colorScheme) private var scheme

    init(title: String, icon: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.icon = icon; self.trailing = trailing()
    }

    /// Something right after the name, before the rule: a count, a lamp.
    func afterTitle<V: View>(_ view: V) -> Self {
        var copy = self
        copy.after = AnyView(view)
        return copy
    }

    var body: some View {
        let symbol = icon ?? Icons.section[title]
        HStack(spacing: PT.gapS) {
            if let symbol {
                Image(systemName: symbol).font(.sbIcon(10, weight: .semibold))
                    .foregroundStyle(look.line(space).color).frame(width: si(14))
            }
            plate
            if let after { after }
            rule
            trailing
        }
        .frame(height: PT.band)
        .padding(.leading, sc(3))
    }

    @ViewBuilder private var plate: some View {
        let name = Text(title.uppercased()).font(PT.plate).tracking(1.2).lineLimit(1)
        if scheme == .light {
            name.foregroundStyle(look.inkFlapText.color)
                .padding(.horizontal, sc(8)).padding(.top, 2).padding(.bottom, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(look.inkPlate.color))
        } else {
            name.foregroundStyle(.primary)
        }
    }

    @ViewBuilder private var rule: some View {
        if scheme == .light {
            VStack(spacing: 1) {
                Rectangle().fill(look.rule.color).frame(height: 1)
                Rectangle().fill(look.rule.color).frame(height: 1)
            }
        } else {
            Rectangle().fill(look.rule.color).frame(height: 1)
        }
    }
}

extension KitSection where Trailing == EmptyView {
    init(title: String, icon: String? = nil) { self.init(title: title, icon: icon) { EmptyView() } }
}

// ── Card, rule ──────────────────────────────────────────────────────────────

/// A thin line between two rows in a card.
struct KitRule: View {
    @Environment(\.look) private var look
    var body: some View { Rectangle().fill(look.rule.color).frame(height: 1) }
}

/// The surface rows sit on. `board` is the darker well a departure board uses; a title and
/// count make it a list with a head.
struct KitCard<Content: View>: View {
    var title: String? = nil
    var count: Int? = nil
    var board = false
    @ViewBuilder let content: Content
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.radius.card)
        VStack(spacing: 0) {
            if let title { head(title) }
            content
        }
        .background(shape.fill((board ? look.boardFill : look.cardFill).color))
        .overlay(shape.strokeBorder(look.cardLine.color))
        .clipShape(shape)
        .geometryGroup()
    }

    private func head(_ title: String) -> some View {
        let light = scheme == .light
        return HStack(spacing: PT.gapS) {
            Text(title.uppercased()).font(PT.plate).tracking(1.2)
            if let count { Text("\(count)").font(PT.caption).opacity(0.7) }
            Spacer(minLength: 0)
        }
        .foregroundStyle(light ? AnyShapeStyle(look.inkFlapText.color) : AnyShapeStyle(.secondary))
        .padding(.horizontal, PT.gapS).frame(height: PT.band)
        .background(light ? look.inkPlate.color : .clear)
        .overlay(alignment: .bottom) { if !light { KitRule() } }
    }
}

// ── Row pieces ──────────────────────────────────────────────────────────────

/// What fills a row's mark column.
enum KitMark {
    case symbol(String)
    case lamp(Aspect, hold: Bool = false)
    case none
}

extension Names {
    /// A policy row's own mark, the same on every tab that draws it.
    static func policyMark(_ key: String) -> KitMark { policyIcons[key].map { .symbol($0) } ?? .none }
}

/// A row's state word. A figure is the big condensed number a level reads as.
struct KitState {
    var text: String
    /// Keep the word for help and change detection when the state is a signal.
    var signal: AnyView?
    var aspect: Aspect?
    var dim = false
    var figure = false
    /// Set when the word itself is the row's button (a state that is also the thing to click).
    var action: (() -> Void)?
    init(_ text: String, aspect: Aspect? = nil, dim: Bool = false, figure: Bool = false, action: (() -> Void)? = nil) {
        self.text = text; self.aspect = aspect; self.dim = dim; self.figure = figure; self.action = action
    }
}

extension KitState {
    /// A permission reads Allowed or Blocked and tints a block; a plain switch reads On or Off.
    static func switched(on: Bool, permission: Bool) -> KitState {
        if permission { return on ? KitState("Allowed") : KitState("Blocked", aspect: .stop) }
        return KitState(on ? "On" : "Off", dim: !on)
    }
}

/// What failed under a row, with Retry when trying again could help.
struct KitFailure {
    let message: String
    var retry: (() -> Void)?
    let dismiss: () -> Void
}

/// The one line a row may carry under its name. Each says something the row's value alone cannot.
enum RowNote {
    /// A timed change is waiting: "→ off in 2h", with a way to cancel it.
    case snoozed(text: String, cancel: () -> Void)
    /// This repo overrides the Everywhere value: "Everywhere is On", with a way back and an optional timed-change menu.
    case everywhere(text: String, reset: () -> Void, snooze: AnyView? = nil)
    /// This repo has no value of its own.
    case follows
    /// A changed value: "Default is Off", with undo and an optional timed-change menu.
    case defaultIs(text: String, undo: () -> Void, snooze: AnyView? = nil)
}

private struct RowNoteView: View {
    let note: RowNote
    @Environment(\.look) private var look

    var body: some View {
        switch note {
        case .snoozed(let text, let cancel):
            HStack(spacing: PT.gapXS) {
                Text(text).lineLimit(1)
                Button(action: cancel) { Image(systemName: "xmark.circle.fill").font(.sbIcon(10)) }
                    .buttonStyle(.borderless).footerTip("Cancel the timed change")
            }
            .font(PT.caption).foregroundStyle(look.aspect.changed.color)
        case .everywhere(let text, let reset, let snooze):
            quiet(text) {
                Button(action: reset) { Image(systemName: "arrow.uturn.backward").font(.sbIcon(9, weight: .semibold)) }
                    .buttonStyle(.borderless).footerTip("Remove this repo's override")
                if let snooze { snooze }
            }
        case .follows:
            Text("Follows Everywhere").font(PT.caption).foregroundStyle(look.faint.color)
        case .defaultIs(let text, let undo, let snooze):
            quiet(text) {
                Button(action: undo) { Image(systemName: "arrow.uturn.backward").font(.sbIcon(9, weight: .semibold)) }
                    .buttonStyle(.borderless).footerTip("Back to the default")
                if let snooze { snooze }
            }
        }
    }

    private func quiet<Extra: View>(_ text: String, @ViewBuilder _ extra: () -> Extra) -> some View {
        HStack(spacing: PT.gapXS) { Text(text).font(PT.caption); extra() }.foregroundStyle(look.faint.color)
    }
}

/// Reads whether the keyboard is on a row, so the row can show its slot.
private struct KitFocusReader<Content: View>: View {
    @ObservedObject var rows: KeyRows
    let key: String?
    let content: (Bool) -> Content
    var body: some View { content(key != nil && rows.focused == key) }
}

/// Column widths every row shares, so marks, controls, words and slots line up down a panel.
enum KitCol {
    static var mark: CGFloat { si(18) }
    static var control: CGFloat { sw(112) }
    static var state: CGFloat { sw(48) }
    static var slot: CGFloat { sw(34) }
    /// A slider between its minus and its plus.
    static var stepped: CGFloat { sw(146) }
    static var gap: CGFloat { PT.gapS }
    static var lead: CGFloat { PT.gapS }
    static var trail: CGFloat { PT.gapS }
    /// How far an opened row starts in: a mark column and its gap, so the row begins at the parent name's x.
    static var indent: CGFloat { mark + gap }
}

// ── Row ─────────────────────────────────────────────────────────────────────

/// One line of a panel tab: a mark, a name with an optional grey detail, one control,
/// a state word, and a slot of small buttons that shows when the pointer is over the row
/// or the keyboard is on it. A pending mark takes the slot while a change is saving.
/// With `below` it grows a second band (a level slider) under the name and state.
struct KitRow<Control: View, Slot: View>: View {
    var key: String?
    var keys: RowKeyActions?
    var mark: KitMark
    var name: String
    var detail: String?
    var detailLines: Int
    var state: KitState?
    var note: RowNote?
    var failure: KitFailure?
    var pending: Date?
    var indent: Bool
    var below: AnyView?
    let control: Control
    let slot: Slot

    // Fine tuning for rows that carry free text or tools. Set through the modifiers below,
    // so the plain rows (a switch, a slider) never mention them.
    private var noteBelow = false
    private var nameWraps = false
    private var struck = false
    private var nameDim = false
    private var textSelectable = false
    private var slotAlways = false
    private var changedHelp: String?
    private var tail: AnyView?
    private var controlWidth: CGFloat?
    private var controlHidden = false
    private var slotMin: CGFloat = 0
    private var slotNone = false
    private var copies: String?
    private var flashKey: String?

    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace
    @Environment(\.panelSpace) private var space
    @Environment(\.kitRowDecor) private var decor
    @State private var hover = false

    private var shownMark: KitMark { if case .none = mark { return decor.mark }; return mark }
    private var shownIndent: Bool { indent || decor.indent }
    private var hasControl: Bool { !controlHidden && !(Control.self is EmptyView.Type) }
    private var hasMark: Bool { if case .none = shownMark { return false }; return true }
    private var detailUnder: Bool { noteBelow || detailLines > 1 }

    private func with<V>(_ path: WritableKeyPath<Self, V>, _ value: V) -> Self {
        var copy = self
        copy[keyPath: path] = value
        return copy
    }
    /// Puts the grey detail under the name, wrapping to `detailLines` lines (0 for as many as it needs).
    func noteUnderName() -> Self { with(\.noteBelow, true) }
    /// Lets a long name wrap to a few lines instead of cutting its middle.
    func wrapsName(_ on: Bool = true) -> Self { with(\.nameWraps, on) }
    /// Draws a row that is turned off: the name struck through and the row dimmed.
    func struckThrough(_ on: Bool = true) -> Self { with(\.struck, on) }
    /// Greys the name, for a control that cannot be used right now.
    func dimmedName(_ on: Bool = true) -> Self { with(\.nameDim, on) }
    /// Lets the name and detail be selected and copied, for a row that only shows text.
    func selectableText(_ on: Bool = true) -> Self { with(\.textSelectable, on) }
    /// Keeps the slot's buttons visible at rest, for a button that must not hide (Approve and Deny).
    func slotAlwaysShown(_ on: Bool = true) -> Self { with(\.slotAlways, on) }
    /// A small dot after the name saying the value differs from its default.
    func changedDot(_ help: String?) -> Self { with(\.changedHelp, help) }
    /// Something always visible after the slot, such as the chevron of a row that opens.
    func trailing<V: View>(_ view: V) -> Self { with(\.tail, AnyView(view)) }
    /// A file or an address under the name; a click on it copies it.
    func copying(_ text: String?) -> Self { with(\.copies, text) }
    /// A different width for the control column, for a choice that needs more than a switch does.
    func controlWidth(_ w: CGFloat?) -> Self { with(\.controlWidth, w) }
    /// A wider slot column, so every row of a card keeps its state word in one place when a few rows hold more buttons.
    func slotMinWidth(_ w: CGFloat) -> Self { with(\.slotMin, w) }
    /// Gives up the slot column although a slot was passed, for a row that keeps nothing in it.
    func withoutSlot(_ none: Bool = true) -> Self { with(\.slotNone, none) }
    /// Draws no control column although a control was passed, so the name keeps the room.
    func withoutControl(_ none: Bool = true) -> Self { with(\.controlHidden, none) }
    /// The value the row's flash follows, for a row whose state word is not the value (a choice has none).
    func flashing(on key: String?) -> Self { with(\.flashKey, key) }

    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String,
         detail: String? = nil, detailLines: Int = 1, state: KitState? = nil, note: RowNote? = nil,
         failure: KitFailure? = nil, pending: Date? = nil, indent: Bool = false, below: AnyView? = nil,
         @ViewBuilder control: () -> Control, @ViewBuilder slot: () -> Slot) {
        self.key = key; self.keys = keys; self.mark = mark; self.name = name; self.detail = detail
        self.detailLines = detailLines; self.state = state; self.note = note; self.failure = failure
        self.pending = pending; self.indent = indent; self.below = below
        self.control = control(); self.slot = slot()
    }

    var body: some View {
        KitFocusReader(rows: KeyRows.forSpace(space), key: key) { focused in
            registered(focused)
        }
    }

    @ViewBuilder private func registered(_ focused: Bool) -> some View {
        if let key, let keys { laidOut(focused).keyRow(key, keys, name: name) } else { laidOut(focused) }
    }

    /// A row that opens does so on a click anywhere its controls are not.
    private var click: (() -> Void)? {
        guard let keys, let open = keys.isOpen, let set = keys.setOpen else { return decor.click }
        return { set(!open()) }
    }

    /// The control over a floor that keeps its clicks from the row, also while it is saving and takes none itself.
    private var guarded: some View {
        control.background { if click != nil { Color.clear.contentShape(Rectangle()).onTapGesture {} } }
    }

    /// A row with a wide control and no state word gives the state column's room to the control.
    private var reservesState: Bool { state != nil || controlWidth == nil }

    /// A row that ends in a chevron and has no buttons of its own needs no column for them.
    private var slotless: Bool { (tail ?? decor.tail) != nil && (slotNone || Slot.self is EmptyView.Type) }

    private func laidOut(_ focused: Bool) -> some View {
        let showSlot = hover || focused
        let markInset = hasMark ? KitCol.mark + KitCol.gap : 0
        return VStack(spacing: 0) {
            HStack(spacing: KitCol.gap) {
                // an opened row's mark sits on the left edge of its column, which is the parent name's x;
                // its column is only as wide as the mark, so the name keeps the room it had
                if hasMark {
                    if shownIndent { markView.frame(minWidth: si(12), alignment: .leading).padding(.trailing, PT.gapXS - KitCol.gap) }
                    else { markView.frame(width: KitCol.mark) }
                }
                nameColumn.frame(maxWidth: .infinity, alignment: .leading)
                if hasControl {
                    // a custom width is a floor: a control whose words need more takes more, and the name gives way
                    if let w = controlWidth { guarded.frame(minWidth: w, alignment: .trailing).layoutPriority(2) }
                    else { guarded.frame(width: KitCol.control, alignment: .trailing) }
                }
                if reservesState { stateView.frame(minWidth: KitCol.state, alignment: .trailing).layoutPriority(1) }
                if slotless {
                    // nothing to keep room for, so the control stands by the chevron, which makes way while a change saves
                    if let pending { PendingMark(since: pending).frame(width: sc(16)) } else if let end = tail ?? decor.tail { end }
                } else {
                    slotColumn(showSlot)
                    if let end = tail ?? decor.tail { end }
                }
            }
            .padding(.leading, KitCol.lead + (shownIndent ? KitCol.indent : 0)).padding(.trailing, KitCol.trail)
            .frame(minHeight: hasControl ? PT.hit : 0)
            .padding(.vertical, PT.rowPad)
            // a minimum alone lets a short parent squeeze the row, which runs its second line into the rule below
            .fixedSize(horizontal: false, vertical: true)
            if let below {
                below.padding(.leading, KitCol.lead + markInset)
                    .padding(.trailing, KitCol.trail + KitCol.slot + KitCol.gap).padding(.bottom, PT.gapS)
            }
            if let failure {
                RowFailure(message: failure.message, retry: failure.retry, dismiss: failure.dismiss)
            }
        }
        .background(hover && !focused ? look.cardHover.color.opacity(0.55) : .clear)
        .changeFlash(value: flashKey ?? state?.text, hover: hover)
        .overlay(alignment: .leading) {
            if shownIndent {
                Rectangle().fill(look.line(lineSpace).color.opacity(0.45)).frame(width: 2).padding(.leading, KitCol.lead + KitCol.mark / 2 - 1)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .gesture(click.map { act in TapGesture().onEnded(act) })
    }

    /// The slot's column is always reserved, even when nothing is in it, so state words line up down a card.
    /// It grows for a row with more buttons than the slot is wide.
    private func slotColumn(_ show: Bool) -> some View {
        ZStack(alignment: .trailing) {
            Color.clear.frame(width: max(KitCol.slot, slotMin), height: 0)
            if let pending { PendingMark(since: pending) }
            else { slot.fixedSize().opacity(show || slotAlways ? 1 : 0).animation(Motion.fast, value: show) }
        }
    }

    @ViewBuilder private var markView: some View {
        switch shownMark {
        case .symbol(let s):
            Image(systemName: s).font(.sbIcon(12)).foregroundStyle(look.line(lineSpace).color)
        case .lamp(let a, let hold):
            KitLamp(aspect: a, hold: hold)
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder private var nameText: some View {
        let t = Text(name).font(PT.label).strikethrough(struck)
            .foregroundStyle(struck || nameDim ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        if nameWraps || controlWidth != nil {
            // a row with a wide control (a choice showing every word) gives its name the room that is left, over two lines
            t.lineLimit(nameWraps ? nil : 2).fixedSize(horizontal: false, vertical: true).help(name).selectable(textSelectable).layoutPriority(1)
        } else {
            t.nameFit(name).selectable(textSelectable).layoutPriority(1)
        }
    }

    private var nameColumn: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 0) {
                nameText
                if let detail, !detailUnder {
                    Text(detail).font(.sb(12)).foregroundStyle(look.faint.color)
                        .lineLimit(1).truncationMode(.tail).help(detail).padding(.leading, PT.gapS)
                }
                if let changedHelp {
                    Circle().fill(look.aspect.changed.color).frame(width: si(6), height: si(6))
                        .padding(.leading, PT.gapXS).help(changedHelp)
                }
            }
            if let detail, detailUnder {
                Text(detail).font(PT.caption).foregroundStyle(look.faint.color)
                    .lineLimit(detailLines > 0 ? detailLines : nil).fixedSize(horizontal: false, vertical: true)
                    .selectable(textSelectable)
            }
            if let under = decor.under { under }
            if let copies { KitCopyLine(text: copies) }
            if let note { RowNoteView(note: note) }
        }
        .opacity(struck ? 0.55 : 1)
    }

    @ViewBuilder private var stateView: some View {
        if let s = state {
            let style: Color = s.aspect.map { look.word($0).color } ?? (s.dim ? Color.secondary : Color.primary)
            let word = Text(s.text).font(s.figure ? PT.figure(17) : PT.label.monospacedDigit())
                .foregroundStyle(style).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            if let signal = s.signal { signal.help(s.text).accessibilityLabel(s.text) }
            else if let aspect = s.aspect, !s.figure, s.action == nil { KitStatus(aspect: aspect, word: s.text) }
            else if let action = s.action { Button(action: action) { word }.buttonStyle(.plain) } else { word }
        } else {
            Color.clear.frame(width: 0, height: 0)
        }
    }
}

/// A path or an address in small type. A click copies it whole and says so for a moment.
struct KitCopyLine: View {
    let text: String
    @State private var copied = false
    @State private var hover = false
    @Environment(\.look) private var look

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            withAnimation(Motion.fast) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(Motion.fast) { copied = false } }
        } label: {
            HStack(spacing: PT.gapXS) {
                Text(copied ? "Copied" : abbreviateHome(text)).font(.sb(10.5)).lineLimit(1).truncationMode(.head)
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.sbIcon(8)).opacity(hover || copied ? 1 : 0)
            }
            .foregroundStyle(copied ? AnyShapeStyle(look.word(.clear).color) : hover ? AnyShapeStyle(.primary) : AnyShapeStyle(look.faint.color.opacity(0.85)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help("Copy " + text)
    }
}

extension KitRow where Control == EmptyView {
    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String,
         detail: String? = nil, detailLines: Int = 1, state: KitState? = nil, note: RowNote? = nil,
         failure: KitFailure? = nil, pending: Date? = nil, indent: Bool = false, below: AnyView? = nil,
         @ViewBuilder slot: () -> Slot) {
        self.init(key: key, keys: keys, mark: mark, name: name, detail: detail, detailLines: detailLines, state: state,
                  note: note, failure: failure, pending: pending, indent: indent, below: below,
                  control: { EmptyView() }, slot: slot)
    }
}

extension KitRow where Slot == EmptyView {
    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String,
         detail: String? = nil, detailLines: Int = 1, state: KitState? = nil, note: RowNote? = nil,
         failure: KitFailure? = nil, pending: Date? = nil, indent: Bool = false, below: AnyView? = nil,
         @ViewBuilder control: () -> Control) {
        self.init(key: key, keys: keys, mark: mark, name: name, detail: detail, detailLines: detailLines, state: state,
                  note: note, failure: failure, pending: pending, indent: indent, below: below,
                  control: control, slot: { EmptyView() })
    }
}

extension KitRow where Control == EmptyView, Slot == EmptyView {
    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String,
         detail: String? = nil, detailLines: Int = 1, state: KitState? = nil, note: RowNote? = nil,
         failure: KitFailure? = nil, pending: Date? = nil, indent: Bool = false, below: AnyView? = nil) {
        self.init(key: key, keys: keys, mark: mark, name: name, detail: detail, detailLines: detailLines, state: state,
                  note: note, failure: failure, pending: pending, indent: indent, below: below,
                  control: { EmptyView() }, slot: { EmptyView() })
    }
}

// ── Setting row ─────────────────────────────────────────────────────────────

/// A row for a stored setting: its name, a subtitle under the name only when there is something
/// to say that the name does not (no subtitle, no line), one control, a state word and a slot.
/// Every setting on every tab is drawn with it, so a setting reads the same wherever it sits.
/// The row's value, not a state word, drives its change flash, so a choice flashes when it is written.
struct KitSettingRow<Control: View, Slot: View>: View {
    private var row: KitRow<Control, Slot>

    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String,
         subtitle: String? = nil, subtitleLines: Int = 1, value: String? = nil, state: KitState? = nil,
         note: RowNote? = nil, failure: KitFailure? = nil, pending: Date? = nil, indent: Bool = false,
         below: AnyView? = nil, @ViewBuilder control: () -> Control, @ViewBuilder slot: () -> Slot) {
        row = KitRow(key: key, keys: keys, mark: mark, name: name, detail: subtitle, detailLines: subtitleLines,
                     state: state, note: note, failure: failure, pending: pending, indent: indent, below: below,
                     control: control, slot: slot)
            .noteUnderName().wrapsName().flashing(on: value)
    }

    /// Fine tuning that belongs to the row inside (a struck name, a copy line, a different control width).
    func tuned(_ change: (KitRow<Control, Slot>) -> KitRow<Control, Slot>) -> Self {
        var copy = self
        copy.row = change(row)
        return copy
    }
    func changedDot(_ help: String?) -> Self { tuned { $0.changedDot(help) } }
    func controlWidth(_ w: CGFloat?) -> Self { tuned { $0.controlWidth(w) } }
    func withoutSlot(_ none: Bool = true) -> Self { tuned { $0.withoutSlot(none) } }

    var body: some View { row }
}

extension KitSettingRow where Slot == EmptyView {
    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String,
         subtitle: String? = nil, subtitleLines: Int = 1, value: String? = nil, state: KitState? = nil,
         note: RowNote? = nil, failure: KitFailure? = nil, pending: Date? = nil, indent: Bool = false,
         below: AnyView? = nil, @ViewBuilder control: () -> Control) {
        self.init(key: key, keys: keys, mark: mark, name: name, subtitle: subtitle, subtitleLines: subtitleLines,
                  value: value, state: state, note: note, failure: failure, pending: pending, indent: indent,
                  below: below, control: control, slot: { EmptyView() })
    }
}

// ── Switch ──────────────────────────────────────────────────────────────────

/// The platform switch in the space's line colour. `locked` ignores clicks while a change is still saving.
struct KitToggle: View {
    let isOn: Binding<Bool>
    var disabled = false
    var locked = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    var body: some View {
        Toggle("", isOn: isOn).toggleStyle(RailSwitch()).labelsHidden().environment(\.switchLocked, locked)
            .disabled(disabled || locked).allowsHitTesting(!locked)
    }
}

// ── Switch row ──────────────────────────────────────────────────────────────

/// A row whose control is a switch in the space's line colour, with its state in words
/// ("On" or "Off", or "Allowed" or "Blocked" for a permission, a block drawn in the stop colour).
struct KitSwitchRow<Extra: View, Slot: View>: View {
    var key: String?
    var keys: RowKeyActions?
    var mark: KitMark = .none
    var name: String
    var detail: String?
    let isOn: Binding<Bool>
    var permission = false
    var pending: Date?
    var disabled = false
    var note: RowNote?
    var failure: KitFailure?
    let extra: Extra
    let slot: Slot
    private var nameWraps = false
    private var changedHelp: String?
    /// Lets a long name wrap to a few lines instead of cutting its middle.
    func wrapsName(_ on: Bool = true) -> Self { var c = self; c.nameWraps = on; return c }
    /// A small dot after the name saying the value differs from its default.
    func changedDot(_ help: String?) -> Self { var c = self; c.changedHelp = help; return c }

    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String, detail: String? = nil,
         isOn: Binding<Bool>, permission: Bool = false, pending: Date? = nil, disabled: Bool = false,
         note: RowNote? = nil, failure: KitFailure? = nil,
         @ViewBuilder extra: () -> Extra, @ViewBuilder slot: () -> Slot) {
        self.key = key; self.keys = keys; self.mark = mark; self.name = name; self.detail = detail
        self.isOn = isOn; self.permission = permission; self.pending = pending; self.disabled = disabled
        self.note = note; self.failure = failure; self.extra = extra(); self.slot = slot()
    }

    private var word: KitState { .switched(on: isOn.wrappedValue, permission: permission) }

    var body: some View {
        KitRow(key: key, keys: keys, mark: mark, name: name, detail: detail, state: word, note: note,
               failure: failure, pending: pending,
               control: {
                   HStack(spacing: PT.gapS) {
                       extra
                       KitToggle(isOn: isOn, disabled: disabled, locked: pending != nil)
                   }
               },
               slot: { slot })
            .wrapsName(nameWraps).changedDot(changedHelp)
    }
}

extension KitSwitchRow where Extra == EmptyView {
    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String, detail: String? = nil,
         isOn: Binding<Bool>, permission: Bool = false, pending: Date? = nil, disabled: Bool = false,
         note: RowNote? = nil, failure: KitFailure? = nil, @ViewBuilder slot: () -> Slot) {
        self.init(key: key, keys: keys, mark: mark, name: name, detail: detail, isOn: isOn, permission: permission,
                  pending: pending, disabled: disabled, note: note, failure: failure, extra: { EmptyView() }, slot: slot)
    }
}

extension KitSwitchRow where Slot == EmptyView {
    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String, detail: String? = nil,
         isOn: Binding<Bool>, permission: Bool = false, pending: Date? = nil, disabled: Bool = false,
         note: RowNote? = nil, failure: KitFailure? = nil, @ViewBuilder extra: () -> Extra) {
        self.init(key: key, keys: keys, mark: mark, name: name, detail: detail, isOn: isOn, permission: permission,
                  pending: pending, disabled: disabled, note: note, failure: failure, extra: extra, slot: { EmptyView() })
    }
}

extension KitSwitchRow where Extra == EmptyView, Slot == EmptyView {
    init(key: String? = nil, keys: RowKeyActions? = nil, mark: KitMark = .none, name: String, detail: String? = nil,
         isOn: Binding<Bool>, permission: Bool = false, pending: Date? = nil, disabled: Bool = false,
         note: RowNote? = nil, failure: KitFailure? = nil) {
        self.init(key: key, keys: keys, mark: mark, name: name, detail: detail, isOn: isOn, permission: permission,
                  pending: pending, disabled: disabled, note: note, failure: failure,
                  extra: { EmptyView() }, slot: { EmptyView() })
    }
}

// ── Slider ──────────────────────────────────────────────────────────────────

/// A 0 to 1 slider in the line colour; with `ruler` a row of ticks under the track, drawn once.
struct KitSlider: View {
    let value: Binding<Double>
    var ruler = false
    var onEditingChanged: (Bool) -> Void = { _ in }
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    var body: some View {
        VStack(spacing: 0) {
            Slider(value: value, in: 0...1, onEditingChanged: onEditingChanged)
                .sbControlSize(.mini).tint(look.line(lineSpace).color)
            if ruler { KitRuler().padding(.horizontal, sc(7)) }
        }
    }
}

private struct KitRuler: View {
    @Environment(\.look) private var look
    var body: some View {
        Canvas { ctx, size in
            let rail = look.trackRail.color.opacity(0.5)
            for i in 0...20 {
                let x = size.width * CGFloat(i) / 20
                ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(rail))
            }
        }
        .frame(height: sc(6)).allowsHitTesting(false)
    }
}

// ── Board row ───────────────────────────────────────────────────────────────

/// A line of a departure board: a lamp, a name with a grey small word, a state word in
/// the colour of its aspect, and a slot of buttons. The slot shows on hover, or always
/// where the row sits on a surface that is never hovered (the hover card).
/// With `action` the lamp, name and state are one button; the slot's buttons stay their own.
struct KitBoardRow<Slot: View>: View {
    let lamp: Aspect
    var hold = false
    let name: String
    var small: String?
    var state: String?
    var tint: Aspect?
    let slot: Slot

    private var action: (() -> Void)?
    private var helpText: String?
    private var markOverride: AnyView?
    private var stateOverride: AnyView?
    private var stateTappable = true
    private var pulses = false
    private var slotAlways = false
    private var slotW: CGFloat?
    @Environment(\.look) private var look
    @State private var hover = false

    init(lamp: Aspect, hold: Bool = false, name: String, small: String? = nil, state: String? = nil,
         tint: Aspect? = nil, @ViewBuilder slot: () -> Slot) {
        self.lamp = lamp; self.hold = hold; self.name = name; self.small = small
        self.state = state; self.tint = tint; self.slot = slot()
    }

    private func with<V>(_ path: WritableKeyPath<Self, V>, _ value: V) -> Self {
        var copy = self
        copy[keyPath: path] = value
        return copy
    }
    /// Makes the lamp, name and state one button.
    func onTap(_ act: @escaping () -> Void) -> Self { with(\.action, act) }
    /// What the row says when the pointer rests on it.
    func rowHelp(_ text: String?) -> Self { with(\.helpText, text) }
    /// Something other than the lamp in the mark column (a note's colour dot, a bell).
    func mark<V: View>(_ view: V) -> Self { with(\.markOverride, AnyView(view)) }
    /// Something other than the state word: a clock, a slider, a bar. `tappable` keeps it inside the row's button.
    func stateView<V: View>(_ view: V, tappable: Bool = true) -> Self {
        var c = self
        c.stateOverride = AnyView(view); c.stateTappable = tappable
        return c
    }
    /// A working row's lamp carries the hub's slow pulse.
    func pulsing(_ on: Bool = true) -> Self { with(\.pulses, on) }
    /// Keeps the slot's buttons drawn at rest, for a surface the pointer may never reach.
    func slotShown(_ on: Bool = true) -> Self { with(\.slotAlways, on) }
    /// A slot wider or narrower than the standard column; 0 draws none.
    func slotWidth(_ w: CGFloat) -> Self { with(\.slotW, w) }

    private var slotWide: CGFloat { slotW ?? KitCol.slot }

    var body: some View {
        let core = HStack(spacing: KitCol.gap) {
            if let action {
                Button(action: action) { main.contentShape(Rectangle()) }.buttonStyle(KitPressStyle())
            } else {
                main
            }
            if !stateTappable, let stateOverride { stateOverride }
            if slotWide > 0 {
                ZStack(alignment: .trailing) {
                    Color.clear.frame(width: slotWide, height: 0)
                    slot.fixedSize().opacity(hover || slotAlways ? 1 : 0).animation(Motion.fast, value: hover)
                }
                .frame(width: slotWide, alignment: .trailing)
            }
        }
        .padding(.leading, KitCol.lead).padding(.trailing, PT.gapXS)
        .padding(.vertical, PT.rowPad)
        .background(hover ? look.cardHover.color.opacity(0.55) : .clear)
        .changeFlash(value: state, hover: hover)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        if let helpText { core.help(helpText) } else { core }
    }

    private var main: some View {
        HStack(spacing: KitCol.gap) {
            Group {
                if let markOverride { markOverride } else {
                    KitLamp(aspect: lamp, hold: hold)
                        .overlay { if pulses { AlivePulse(color: look.tone(lamp).color, size: si(9)) } }
                }
            }
            .frame(width: KitCol.mark)
            HStack(spacing: 0) {
                Text(name).font(PT.label).nameFit(name).layoutPriority(1)
                if let small {
                    Text(small).font(.sb(12)).foregroundStyle(look.faint.color).lineLimit(1).padding(.leading, PT.gapS)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if stateTappable, let stateOverride { stateOverride }
            else if let state { stateWord(state) }
        }
    }

    /// A short state word keeps its whole width; a long one (a problem's sentence) gives way to the name.
    @ViewBuilder private func stateWord(_ s: String) -> some View {
        let t = Text(s).font(PT.label.monospacedDigit()).lineLimit(1)
            .foregroundStyle(tint.map { look.word($0).color } ?? Color.primary)
        if s.count > 16 { t.truncationMode(.tail) } else { t.fixedSize(horizontal: true, vertical: false) }
    }
}

extension KitBoardRow where Slot == EmptyView {
    init(lamp: Aspect, hold: Bool = false, name: String, small: String? = nil, state: String? = nil, tint: Aspect? = nil) {
        self.init(lamp: lamp, hold: hold, name: name, small: small, state: state, tint: tint, slot: { EmptyView() })
    }
}

// ── Live clock ──────────────────────────────────────────────────────────────

/// A part of a page that shows the time and must redraw as it passes: an age, a countdown.
/// Only this view redraws on each tick, so the rows around it are left alone.
struct LiveClock<Content: View>: View {
    let every: TimeInterval
    @ViewBuilder let content: (Date) -> Content
    var body: some View {
        TimelineView(.periodic(from: .now, by: every)) { t in content(t.date) }
    }
}

// ── Signal head ─────────────────────────────────────────────────────────────

/// Three lenses in a dark housing, red over amber over green, with the one for `aspect` lit.
struct KitSignalHead: View {
    let aspect: Aspect
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: PT.gapXS) {
            lens(.stop); lens(.caution); lens(.clear)
        }
        .padding(.vertical, sc(5)).frame(width: sc(22))
        .background(RoundedRectangle(cornerRadius: 7).fill(look.inkFlap.color))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }

    @ViewBuilder private func lens(_ a: Aspect) -> some View {
        if a == aspect { KitLamp(aspect: a) }
        else { Circle().fill(Color.white.opacity(0.09)).frame(width: si(9), height: si(9)) }
    }
}

// ── Focal strip ─────────────────────────────────────────────────────────────

/// What the focal strip's first mark is: a signal head or a single lamp.
enum KitFocalMark { case head(Aspect), lamp(Aspect) }

/// The strip's figure: a count on flap tiles, or a few condensed words.
enum KitFocalFigure { case flap(Int), text(String), none }

/// The one fact a tab leads with, drawn as the hover card's Now focal is: a mark, a figure, a word in
/// plate capitals, a caption under it and a control at the far end. At panel size it stays inside
/// 48 points; `tall` is the card's roomier padding.
struct KitFocal<Caption: View, Trailing: View>: View {
    let mark: KitFocalMark
    let figure: KitFocalFigure
    let word: String
    var tall = false
    let caption: Caption
    let trailing: Trailing
    @Environment(\.look) private var look

    init(mark: KitFocalMark, figure: KitFocalFigure = .none, word: String, tall: Bool = false,
         @ViewBuilder caption: () -> Caption, @ViewBuilder trailing: () -> Trailing) {
        self.mark = mark; self.figure = figure; self.word = word; self.tall = tall
        self.caption = caption(); self.trailing = trailing()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.radius.card)
        HStack(spacing: PT.gap) {
            switch mark {
            case .head(let a): KitSignalHead(aspect: a)
            case .lamp(let a): KitLamp(aspect: a)
            }
            switch figure {
            case .flap(let n): KitFlap(value: n, size: tall ? 26 : 24)
            case .text(let s): Text(s).font(PT.figure(22)).lineLimit(1)
            case .none: EmptyView()
            }
            VStack(alignment: .leading, spacing: PT.gapXS) {
                Text(word).font(PT.figure(15)).tracking(1.2).lineLimit(1)
                caption
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, PT.gap).padding(.vertical, tall ? PT.gapS : PT.gapXS)
        .background(shape.fill(look.boardFill.color))
        .overlay(shape.strokeBorder(look.cardLine.color))
    }
}

extension KitFocal where Trailing == EmptyView {
    init(mark: KitFocalMark, figure: KitFocalFigure = .none, word: String, tall: Bool = false,
         @ViewBuilder caption: () -> Caption) {
        self.init(mark: mark, figure: figure, word: word, tall: tall, caption: caption, trailing: { EmptyView() })
    }
}

extension KitFocal where Caption == EmptyView, Trailing == EmptyView {
    init(mark: KitFocalMark, figure: KitFocalFigure = .none, word: String, tall: Bool = false) {
        self.init(mark: mark, figure: figure, word: word, tall: tall, caption: { EmptyView() }, trailing: { EmptyView() })
    }
}

// ── Summary line ────────────────────────────────────────────────────────────

/// One bit of a tab's summary: a lamp, some words, and what a click on it does, if anything.
struct KitSummaryBit {
    var words: String
    var lamp: Aspect?
    var action: (() -> Void)?
    init(_ words: String, lamp: Aspect? = nil, action: (() -> Void)? = nil) {
        self.words = words; self.lamp = lamp; self.action = action
    }
}

/// The line that says what state a tab is in: up to four bits, a faint dot between them. A fifth bit is
/// dropped, never wrapped onto a second line.
struct KitSummaryLine: View {
    let bits: [KitSummaryBit]
    @Environment(\.look) private var look

    static let most = 4

    var body: some View {
        HStack(spacing: PT.gapS) {
            ForEach(Array(bits.prefix(Self.most).enumerated()), id: \.offset) { i, b in
                if i > 0 { Text("·").foregroundStyle(look.faint.color) }
                bit(b)
            }
            Spacer(minLength: 0)
        }
        .font(PT.caption).lineLimit(1)
        .padding(.horizontal, sc(3)).frame(height: PT.band)
    }

    @ViewBuilder private func bit(_ b: KitSummaryBit) -> some View {
        let content = HStack(spacing: PT.gapXS) {
            if let l = b.lamp { KitLamp(aspect: l) }
            Text(b.words).lineLimit(1)
                .foregroundStyle(b.lamp == .stop || b.lamp == .caution ? look.word(b.lamp!).color : Color.secondary)
        }
        if let act = b.action {
            Button(action: act) { content.contentShape(Rectangle()) }.buttonStyle(KitPressStyle())
        } else {
            content
        }
    }
}

// ── A gallery of every part, for a picture ──────────────────────────────────

/// Every Kit part in one view: a switch in each space's line colour, a segmented
/// choice, a slider, the second lines being retired and a board. It is drawn only by
/// `--snapshot-kit`, to check the parts against the platform controls in dark and light.
struct KitGallery: View {
    @State private var on = true
    @State private var off = false
    @State private var choice = "allow"
    @State private var level = 0.62

    var body: some View {
        VStack(alignment: .leading, spacing: PT.gapS) {
            KitSection(title: "Switches", icon: "switch.2")
            KitCard {
                VStack(spacing: 0) {
                    ForEach(Array(Visibility.spaces.enumerated()), id: \.offset) { i, s in
                        if i > 0 { KitRule() }
                        KitSwitchRow(mark: .symbol(Icons.space[s.id] ?? "circle"), name: s.title, detail: "line \(s.id)",
                                     isOn: i % 2 == 0 ? $on : $off)
                            .environment(\.lineSpace, s.id)
                    }
                    KitRule()
                    KitSwitchRow(mark: .symbol("hand.raised"), name: "Push to main", isOn: $off, permission: true)
                }
            }
            KitSection(title: "Choice and level")
            KitCard {
                VStack(spacing: 0) {
                    KitRow(mark: .symbol("lock.shield"), name: "Seats", state: nil,
                           control: { KitChoice(title: "Seats", words: ["prefer", "allow", "block"], value: $choice, width: PT.control) })
                        .controlWidth(PT.control)
                    KitRule()
                    KitRow(mark: .symbol("sun.max.fill"), name: "Built-in display", state: KitState("\(Int(level * 100))%"),
                           control: { KitSlider(value: $level) })
                    KitRule()
                    KitRow(mark: .symbol("speaker.wave.2.fill"), name: "MacBook Pro Speakers",
                           state: KitState("\(Int(level * 100))%", figure: true),
                           below: AnyView(KitSlider(value: $level, ruler: true)),
                           slot: { Image(systemName: "speaker.wave.1").font(.sbIcon(12)).foregroundStyle(.secondary) })
                }
            }
            // drawn in Around's teal, so the line colour can be told from the accent
            .environment(\.lineSpace, "around")
            KitSection(title: "Retiring")
            KitCard {
                VStack(spacing: 0) {
                    KitRow(mark: .symbol("moon"), name: "Stay awake", state: KitState("On"),
                           note: .snoozed(text: "→ off in 2h", cancel: {}))
                    KitRule()
                    KitRow(mark: .symbol("bolt"), name: "Auto-approve reads", state: KitState("Off", dim: true),
                           note: .defaultIs(text: "Default is On", undo: {}, snooze: AnyView(Image(systemName: "clock").font(.sbIcon(11)).foregroundStyle(.secondary))))
                    KitRule()
                    KitRow(mark: .symbol("folder"), name: "Block pushes", state: KitState("On"),
                           note: .everywhere(text: "Everywhere is Off", reset: {}, snooze: AnyView(Image(systemName: "clock").font(.sbIcon(11)).foregroundStyle(.secondary))))
                    KitRule()
                    KitRow(mark: .symbol("folder"), name: "Block force pushes", state: KitState("On"), note: .follows)
                }
            }
            KitSection(title: "Board")
            KitCard(title: "Now", count: 4, board: true) {
                VStack(spacing: 0) {
                    KitBoardRow(lamp: .caution, name: "Approvals", small: "2 asking", state: "Waiting", tint: .caution)
                    KitRule()
                    KitBoardRow(lamp: .stop, name: "Hosts", small: "mac-mini", state: "Down", tint: .stop)
                    KitRule()
                    KitBoardRow(lamp: .clear, name: "Lights", small: "3 on", state: "Clear", tint: .clear)
                    KitRule()
                    KitBoardRow(lamp: .idle, name: "Timers", state: "None")
                    KitRule()
                    KitBoardRow(lamp: .caution, hold: true, name: "Stand down", small: "at 95%")
                }
            }
            KitSection(title: "Focal and summary")
            KitFocal(mark: .head(.caution), figure: .flap(2), word: "Waiting",
                     caption: { Text("oldest 4m").font(.sb(12)).foregroundStyle(.secondary) },
                     trailing: { Text("Approvals ›").font(.sb(12)).foregroundStyle(.secondary) })
            KitSummaryLine(bits: [KitSummaryBit("2 changed", lamp: .caution), KitSummaryBit("1 timed", lamp: .changed),
                                  KitSummaryBit("rpi online", lamp: .clear), KitSummaryBit("45 rows")])
            KitFoldSection(title: "An open section", icon: "square.stack", count: 2, lamp: .caution) {
                KitCard {
                    VStack(spacing: 0) {
                        KitRow(mark: .lamp(.caution), name: "A row inside", state: KitState("1", aspect: .caution))
                        KitRule()
                        KitRow(mark: .lamp(.clear), name: "Another", state: KitState("On"))
                    }
                }
            }
            KitFoldSection(title: "A folded section", icon: "square.stack", count: 31, lamp: .stop, words: "3 down") {
                KitCard { KitRow(name: "Never built while folded") }
            }
        }
        .environment(\.foldScope, "kit")
    }

    init() { FoldMemory.shared.preview("kit::A folded section", folded: true) }
}

// ── Footer tip ──────────────────────────────────────────────────────────────

/// The few words the line at a panel's foot shows for what the pointer is on, in place of a tooltip that floats over
/// the next row. One panel shows one tip: the innermost thing under the pointer.
final class FooterTips: ObservableObject {
    private static var spaces: [String: FooterTips] = [:]
    static func forSpace(_ s: String) -> FooterTips {
        if let t = spaces[s] { return t }
        let t = FooterTips(); spaces[s] = t; return t
    }
    /// A tip shown with no pointer on anything, for a picture.
    static var preview: String?
    @Published private(set) var text: String? = preview
    private var over: [(id: UUID, text: String)] = []

    func enter(_ id: UUID, _ tip: String) {
        if let i = over.firstIndex(where: { $0.id == id }) { over[i].text = tip } else { over.append((id, tip)) }
        show()
    }
    func leave(_ id: UUID) {
        guard over.contains(where: { $0.id == id }) else { return }
        over.removeAll { $0.id == id }
        show()
    }
    /// A longer explanation cut to what fits the foot: its first clause when that is five words or fewer, else the button's name.
    static func brief(_ full: String, name: String = "") -> String {
        let label = name.trimmingCharacters(in: CharacterSet(charactersIn: "…"))
        if full.isEmpty || full.hasPrefix("Copy: ") { return full.isEmpty ? label : "Copy the command" }
        var s = full
        for stop in [". ", "; ", ", ", ": ", " · ", "\n"] { if let r = s.range(of: stop) { s = String(s[..<r.lowerBound]) } }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return s.split(separator: " ").count <= 5 ? s : label.isEmpty ? s : label
    }
    private func show() { if text != over.last?.text { text = over.last?.text } }
}

private struct HasFooterKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// The window has a hint line, so tips go there. Elsewhere they stay tooltips.
    var hasFooterTip: Bool {
        get { self[HasFooterKey.self] }
        set { self[HasFooterKey.self] = newValue }
    }
}

private struct FooterTip: ViewModifier {
    let text: String?
    @State private var id = UUID()
    @State private var over = false
    @Environment(\.panelSpace) private var space
    @Environment(\.hasFooterTip) private var footer

    private func follow() {
        let tips = FooterTips.forSpace(space)
        if over, let text { tips.enter(id, text) } else { tips.leave(id) }
    }
    func body(content: Content) -> some View {
        content
            .onHover { over = $0; if footer { follow() } }
            .onChange(of: text) { if over, footer { follow() } }
            .onDisappear { FooterTips.forSpace(space).leave(id) }
            .help(footer ? "" : text ?? "")
            .accessibilityHint(text ?? "")
    }
}

extension View {
    /// Says this in the panel's foot while the pointer is here. One fact the screen does not already show,
    /// in five words or fewer and no comma: `tests/ui_words.py` holds it to that. Nil says nothing.
    func footerTip(_ text: String?) -> some View { modifier(FooterTip(text: text)) }
}

// ── Hint line ───────────────────────────────────────────────────────────────

/// The permanent row above the panel's footer: it names the row the keyboard is on and shows
/// the keys that row answers to. With the keyboard on no row it shows the panel's own keys,
/// and for a moment after a key does something it says what happened. While the pointer is on
/// something with a footer tip, that takes the line. Every key it draws comes
/// from what the row registered or from `KeyTable`, so it cannot show a key that does nothing.
struct HintLine: View {
    @Environment(\.panelSpace) private var space
    var body: some View { HintLineBody(rows: KeyRows.forSpace(space), tips: FooterTips.forSpace(space)) }
}

private struct HintLineBody: View {
    @ObservedObject var rows: KeyRows
    @ObservedObject var tips: FooterTips
    @ObservedObject private var toast = Toast.shared

    private typealias Hint = (keys: [String], word: String)

    /// The keys the focused row answers to, in the order a reader reaches for them.
    private func hints(for a: RowKeyActions) -> [Hint] {
        var h: [Hint] = []
        if a.primary != nil { h.append((["↵"], "Click")) }
        else if a.setOpen != nil { h.append((["↵"], a.isOpen?() == true ? "Close" : "Open")) }
        if a.toggle != nil { h.append((["Space"], "Flip")) }
        if a.step != nil { h.append((["←", "→"], "Step")) }
        if a.isOpen?() == true {
            if a.confirm != nil { h.append((["⌘↩"], "Approve")) }
            if a.deny != nil { h.append((["⌫"], "Deny")) }
        }
        h.append((["Esc"], "Let go"))
        return h
    }

    /// The panel's own keys, read from the table so a renamed key cannot leave this line behind.
    private var panelHints: [Hint] {
        let table = KeyTable.panel
        func pick(_ id: String) -> Hint? { table.first { $0.id == id }.map { ([$0.key], $0.short) } }
        return [(["↑/↓"], "Rows")] + ["panel.space", "panel.tab.next", "panel.palette"].compactMap(pick)
    }

    var body: some View {
        let focusedKey = rows.focused
        let name = focusedKey.flatMap { rows.names[$0] } ?? ""
        let actions = focusedKey.flatMap { rows.rows[$0]?.actions }
        HStack(spacing: PT.gap) {
            if let t = toast.text {
                Text(t).font(.sb(11.5, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
            } else if let tip = tips.text {
                Text(tip).font(.sb(11.5, weight: .medium)).foregroundStyle(.primary).lineLimit(1).accessibilityHidden(true)
            } else {
                if !name.isEmpty {
                    Text(name).font(.sb(11.5, weight: .semibold)).foregroundStyle(.primary)
                        .lineLimit(1).truncationMode(.tail)
                }
                ForEach(Array((actions.map(hints(for:)) ?? panelHints).enumerated()), id: \.offset) { _, h in
                    HStack(spacing: PT.gapXS) {
                        HStack(spacing: 2) { ForEach(h.keys, id: \.self) { KeyPill(text: $0) } }
                        Text(h.word).font(.sb(11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .fixedSize().layoutPriority(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PT.gap)
        .frame(height: PT.hit)
        .accessibilityIdentifier("hint-line")
    }
}

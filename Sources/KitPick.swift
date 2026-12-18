import SwiftUI

// ── A menu of things to add or go to ────────────────────────────────────────

/// One thing a `KitPick` offers: its icon, its name, and a line on what it would be now.
struct KitPickItem: Identifiable {
    let icon: String, title: String
    var detail: String?
    let act: () -> Void
    var id: String { icon + title }
}

/// A button that opens a list of things to pick from, each a row with an icon and a line under its name.
/// The plain system menu has neither, so anything that adds a condition uses this.
struct KitPick<Face: View>: View {
    let key: String, title: String
    let items: () -> [KitPickItem]
    @ViewBuilder let face: (Bool) -> Face
    @State private var open = false
    @State private var over = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    var body: some View {
        Button { open.toggle() } label: { face(over || open).contentShape(Rectangle()) }
            .buttonStyle(KitPressStyle(radius: PT.hit / 2)).onHover { over = $0 }
            .footerTip(title).accessibilityLabel(title)
            .keyRow("pick-" + key, RowKeyActions(primary: { open.toggle() }), name: title)
            .popover(isPresented: $open, arrowEdge: .bottom) {
                KitPickList(items: items()) { $0.act(); open = false }
                    .environment(\.look, look).environment(\.lineSpace, space)
            }
    }
}

struct KitPickList: View {
    let items: [KitPickItem]
    let pick: (KitPickItem) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { i in
                KitMenuRow(icon: i.icon, title: i.title, detail: i.detail, tinted: true, checks: false) { pick(i) }
            }
        }
        .padding(sc(6)).frame(width: sw(236))
    }
}

/// The face of an add button: a plus and what it adds, in the capsule the other small controls sit in.
struct KitAddFace: View {
    let words: String
    let over: Bool

    var body: some View {
        HStack(spacing: sc(5)) {
            Image(systemName: "plus").font(.sbIcon(9, weight: .bold)).foregroundStyle(.secondary)
            Text(words).font(.sb(11, weight: .medium))
            Image(systemName: "chevron.down").font(.sbIcon(8, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, sc(9)).frame(height: PT.hit)
        .background(.primary.opacity(over ? 0.1 : 0.06), in: Capsule())
    }
}

/// A fold inside a form: the whole line opens it, not only its chevron.
struct KitMore<Content: View>: View {
    let title: String
    @Binding var open: Bool
    @ViewBuilder let content: () -> Content
    @State private var over = false
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.slow) { open.toggle() } } label: {
                HStack(spacing: PT.gapS) {
                    Image(systemName: "chevron.right").font(.sbIcon(9, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: si(17))
                    Text(title).font(PT.caption.weight(.medium))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity).frame(height: PT.hit)
                .background(RoundedRectangle(cornerRadius: look.radius.control).fill(over ? look.cardHover.color : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(KitPressStyle()).onHover { over = $0 }
            .accessibilityAddTraits(open ? .isSelected : [])
            KitFold(open) { content() }
        }
    }
}

/// A small icon button of a form, lit under the pointer, its name in the panel's foot.
struct KitIconButton: View {
    let icon: String, tip: String
    var tint: Color?
    let act: () -> Void
    @State private var over = false
    @Environment(\.look) private var look
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: act) {
            Image(systemName: icon).font(.sbIcon(11.5)).foregroundStyle(over ? AnyShapeStyle(tint ?? .primary) : AnyShapeStyle(.secondary))
                .frame(width: sc(28), height: PT.hit)
                .background(RoundedRectangle(cornerRadius: look.radius.control).fill(over && enabled ? look.cardHover.color : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(KitPressStyle()).onHover { over = $0 }.opacity(enabled ? 1 : 0.35)
        .footerTip(tip).accessibilityLabel(tip)
    }
}

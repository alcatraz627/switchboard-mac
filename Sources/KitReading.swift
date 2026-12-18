import SwiftUI

/// What an opened list row says: its text first, in reading size, then its facts as one aligned pair of columns.
/// No fact gets a row, a rule or a heading of its own, so ten open rows still scan.
struct KitReading: View {
    var text: String?
    var facts: [(String, String)] = []
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    var body: some View {
        VStack(alignment: .leading, spacing: PT.gapS) {
            if let text {
                Text(text).font(PT.label).foregroundStyle(.primary.opacity(0.88)).lineSpacing(sc(2))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !facts.isEmpty {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PT.gap, verticalSpacing: PT.gapXS) {
                    ForEach(facts.indices, id: \.self) { i in
                        GridRow {
                            Text(facts[i].0).foregroundStyle(look.faint.color).gridColumnAlignment(.leading)
                            Text(facts[i].1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(PT.caption)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, KitCol.lead + KitCol.indent).padding(.trailing, KitCol.trail + PT.gapS)
        .padding(.vertical, PT.gapS)
        .overlay(alignment: .leading) {
            Rectangle().fill(look.line(lineSpace).color.opacity(0.45)).frame(width: 2).padding(.leading, KitCol.lead + KitCol.mark / 2 - 1)
        }
    }
}

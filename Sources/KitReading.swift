import SwiftUI

/// What an opened list row says: its text first, in reading size, then its facts, each a small label over its value.
/// Two short facts share a row, so ten open rows still scan.
struct KitReading: View {
    var text: String?
    var facts: [(String, String)] = []
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var lineSpace

    static func short(_ value: String) -> Bool { value.count <= 24 && !value.contains("\n") }

    /// The facts in the order given, two to a row while both are short.
    static func rows(_ facts: [(String, String)]) -> [[(String, String)]] {
        var out: [[(String, String)]] = []
        for f in facts {
            if let last = out.last, last.count == 1, short(last[0].1), short(f.1) { out[out.count - 1].append(f) } else { out.append([f]) }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PT.gapS) {
            if let text {
                Text(text).font(PT.label).foregroundStyle(.primary.opacity(0.88)).lineSpacing(sc(2))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !facts.isEmpty {
                VStack(alignment: .leading, spacing: PT.gapS) {
                    ForEach(Array(Self.rows(facts).enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: PT.gap) {
                            ForEach(row.indices, id: \.self) { i in KitFact(label: row[i].0, value: row[i].1) }
                            if row.count == 1, Self.short(row[0].1), facts.count > 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                        }
                    }
                }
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

/// One fact: a small label, and its value under it across the full width.
struct KitFact: View {
    let label: String, value: String
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.sb(10, weight: .medium)).foregroundStyle(look.faint.color)
            Text(value).font(PT.caption).foregroundStyle(.primary.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Which facts share a row, and what the foot says for a long tip.
func probeReading() -> [String] {
    func line(_ name: String, _ ok: Bool, _ got: String) -> String { "\(ok ? "ok  " : "FAIL") \(name)\(ok ? "" : " (got: \(got))")" }
    let long = String(repeating: "word ", count: 12)
    let rows = KitReading.rows([("Check before", long), ("Times", "4"), ("Recent", "2"), ("Never again", long), ("Last", "today")]).map { $0.map(\.0) }
    let tips = [FooterTips.brief("Stop for now; keeps what arrived", name: "Pause"), FooterTips.brief("Copy: claude-ipc show msg-1", name: "Command"),
                FooterTips.brief("Show this folder in the Finder window now", name: "Finder"), FooterTips.brief("", name: "Add…")]
    return [line("two short facts share a row and a long one keeps its own", rows == [["Check before"], ["Times", "Recent"], ["Never again"], ["Last"]], "\(rows)"),
            line("a long tip is cut to its first clause or the button's name", tips == ["Stop for now", "Copy the command", "Finder", "Add"], "\(tips)")]
}

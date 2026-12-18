import SwiftUI

/// What two agents said, under the row that names them: the message, then the answers to it. Read when the row opens.
struct KitLetters: View {
    let id: String
    var sample: [IpcRecords.Letter]?
    @State private var letters: [IpcRecords.Letter]?
    @State private var failed = false
    /// Made-up letters, so a picture never holds real mail.
    static let sample = [IpcRecords.Letter(from: "north", sent: Date().addingTimeInterval(-900), body: "The build is green on my side. Can you run the suite once more before I merge, and tell me which commit you ran it on?"),
                         IpcRecords.Letter(from: "south", sent: Date().addingTimeInterval(-300), body: "Ran it on the latest commit: 144 passed. Go ahead.")]
    static var preview: [IpcRecords.Letter]?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let letters, !letters.isEmpty {
                ForEach(Array(letters.enumerated()), id: \.offset) { i, l in KitLetter(letter: l, answer: i > 0) }
            } else if failed || letters != nil {
                Text(failed ? "Could not read it" : "No longer kept").font(PT.caption).foregroundStyle(.secondary).padding(.vertical, PT.gapS)
            } else { ProgressView().controlSize(.mini).padding(.vertical, PT.gapS) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, KitCol.lead + KitCol.indent).padding(.trailing, KitCol.trail + PT.gapS)
        .onAppear {
            if let p = sample ?? Self.preview { letters = p; return }
            guard letters == nil else { return }
            let id = id
            DispatchQueue.global(qos: .userInitiated).async {
                let got = IpcRecords.thread(id)
                DispatchQueue.main.async { letters = got; failed = got == nil }
            }
        }
    }
}

private struct KitLetter: View {
    let letter: IpcRecords.Letter
    let answer: Bool
    @State private var whole = false
    @Environment(\.look) private var look
    @Environment(\.lineSpace) private var space

    private var long: Bool { letter.body.count > 420 || letter.body.filter { $0 == "\n" }.count > 7 }

    var body: some View {
        VStack(alignment: .leading, spacing: sc(3)) {
            HStack(spacing: PT.gapXS) {
                if answer { Image(systemName: "arrowshape.turn.up.left.fill").font(.sbIcon(8)).foregroundStyle(look.line(space).color) }
                Text(letter.from).font(.sb(10, weight: .semibold)).foregroundStyle(answer ? look.line(space).color : look.faint.color)
                if let d = letter.sent { Text(ageWords(Date().timeIntervalSince(d))).font(.sb(10)).foregroundStyle(look.faint.color) }
            }
            Text(letter.body.isEmpty ? "No words" : letter.body).font(PT.label).foregroundStyle(.primary.opacity(0.88)).lineSpacing(sc(2))
                .lineLimit(whole || !long ? nil : 7).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if long {
                Button(whole ? "Show less" : "Show all") { withAnimation(Motion.slow) { whole.toggle() } }
                    .buttonStyle(KitPressStyle()).font(PT.caption.weight(.medium)).foregroundStyle(look.line(space).color)
            }
        }
        .padding(.vertical, PT.gapS).padding(.leading, answer ? PT.gap : 0)
    }
}

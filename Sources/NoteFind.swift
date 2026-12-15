// NoteFind.swift
// Finding a word inside the note that is open: a line above the text with what to look for, how many there are and
// which one the text is on. The text itself is never changed by it.

import AppKit
import SwiftUI

final class NoteFind: ObservableObject {
    @Published var query: String { didSet { if query != oldValue { look(from: start) } } }
    @Published private(set) var matches: [NSRange] = []
    /// Which match the text is on, counted from 0.
    @Published private(set) var at = 0
    /// Bumped to hand the keyboard back to the find line, and to ask for it to close.
    @Published var focusTick = 0
    @Published var closeTick = 0
    private weak var view: EditorTextView?
    /// Where the cursor was when finding began: typing more of a word looks on from there, not from the last match.
    private let start: Int

    init(in view: EditorTextView) {
        self.view = view
        let sel = view.selectedRange(), word = (view.string as NSString).substring(with: sel)
        start = sel.location
        query = word.contains("\n") ? "" : word
        look(from: start)
    }

    /// Every place the words occur, letter case and accents aside.
    static func ranges(of q: String, in text: String) -> [NSRange] {
        guard !q.isEmpty else { return [] }
        let ns = text as NSString
        var out: [NSRange] = [], from = 0
        while from < ns.length {
            let r = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: ns.length - from))
            guard r.location != NSNotFound, r.length > 0 else { break }
            out.append(r)
            from = r.upperBound
        }
        return out
    }

    private func look(from: Int) {
        matches = Self.ranges(of: query, in: view?.string ?? "")
        at = matches.firstIndex { $0.location >= from } ?? 0
        mark()
        show()
    }
    /// The text changed under the search: the matches are counted again and the cursor stays where it is.
    func refresh() {
        guard let view else { return }
        matches = Self.ranges(of: query, in: view.string)
        let caret = view.selectedRange().location
        at = matches.firstIndex { $0.upperBound >= caret } ?? 0
        mark()
    }
    func step(_ by: Int) {
        guard !matches.isEmpty else { return }
        at = (at + by + matches.count) % matches.count
        mark()
        show()
    }
    private func show() {
        guard let view, matches.indices.contains(at) else { return }
        // the cursor only: a selection without the keyboard is drawn grey, over the match it is meant to point out
        view.setSelectedRange(NSRange(location: matches[at].location, length: 0))
        view.scrollRangeToVisible(matches[at])
    }
    private func mark() {
        guard let view, let lm = view.layoutManager else { return }
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (view.string as NSString).length))
        for (i, r) in matches.enumerated() {
            lm.addTemporaryAttribute(.backgroundColor, value: i == at ? NSColor.systemOrange.withAlphaComponent(0.85) : NSColor.systemYellow.withAlphaComponent(0.3), forCharacterRange: r)
        }
    }
    func clear() {
        matches = []
        mark()
    }
    /// The text takes the keyboard itself, with the match selected: handed over by the note it would start at the top.
    func giveBack() {
        guard let view else { return }
        if matches.indices.contains(at) { view.setSelectedRange(matches[at]) }
        view.window?.makeFirstResponder(view)
    }
}

/// The find line, in the formatting line's place while it shows.
struct NoteFindBar: View {
    @ObservedObject var find: NoteFind
    let close: () -> Void
    @FocusState private var typing: Bool

    private var count: String { find.query.isEmpty ? "" : find.matches.isEmpty ? "None" : "\(find.at + 1) of \(find.matches.count)" }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.sbIcon(10)).foregroundStyle(.secondary)
            TextField("Find in this note", text: $find.query).textFieldStyle(.plain).font(PT.caption).focused($typing)
            Text(count).font(PT.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            button("chevron.up", "Previous (⇧⌘G)") { find.step(-1) }.disabled(find.matches.count < 2)
            button("chevron.down", "Next (⌘G)") { find.step(1) }.disabled(find.matches.count < 2)
            button("xmark", "Close (Esc)", close)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        .padding(.horizontal, 8).padding(.top, 7)
        .onAppear { typing = true }
        .onChange(of: find.focusTick) { _ in typing = true }
        .onChange(of: find.closeTick) { _ in close() }
    }
    private func button(_ icon: String, _ help: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.sbIcon(10)).frame(width: 18, height: 18).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).help(help)
    }
}

// NotesMarkdown.swift
// A note's body laid out for reading: headings, lists, tasks, quotes, rules, code, images
// from the notes folder, and inline bold, italic, code and links. Enough for
// notes, not a markdown engine; what it does not know it shows as a line.

import AppKit
import SwiftUI

struct MarkdownBody: View {
    let text: String
    /// The notes folder, where a relative image path starts.
    let dir: String

    indirect enum Block: Equatable {
        case heading(Int, String), bullet(String), numbered(String, String), task(Bool, String)
        case code(String), image(String, String), para(String), blank
        /// A pipe table: the header row, then the body rows, each a list of cells.
        case table([String], [[String]])
        /// Lines marked `>`, read as a small note of their own, so a quote can hold a list or another quote.
        case quote([Block]), rule
        /// A list item under another: how many levels in, then the item.
        case nested(Int, Block)
    }

    /// The cells of one table line: `| a | b |` gives ["a", "b"].
    static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    static func isSeparator(_ line: String) -> Bool {
        let c = cells(line)
        return !c.isEmpty && c.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } && $0.contains("-") }
    }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var code: [String]? = nil
        var table: [String] = [], quote: [String] = []
        // the indents of the list items above this line, outermost first
        var levels: [Int] = []
        func item(_ raw: String, _ b: Block) {
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            while let last = levels.last, last >= indent { levels.removeLast() }
            out.append(levels.isEmpty ? b : .nested(levels.count, b))
            levels.append(indent)
        }
        func flush() {
            if !quote.isEmpty { out.append(.quote(blocks(quote.joined(separator: "\n")))); quote = [] }
            defer { table = [] }
            guard !table.isEmpty else { return }
            if table.count >= 2, isSeparator(table[1]) { out.append(.table(cells(table[0]), table.dropFirst(2).map(cells))) }
            else { out += table.map { .para($0) } }
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if code == nil, line.hasPrefix(">") {
                if !table.isEmpty { flush() }
                let inner = line.dropFirst()
                quote.append(String(inner.hasPrefix(" ") ? inner.dropFirst() : inner)); continue
            }
            if code == nil, line.hasPrefix("|") {
                if !quote.isEmpty { flush() }
                table.append(line); continue
            }
            if code == nil { flush() }
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { out.append(.blank); continue }
            if line.firstMatch(of: #/^([-*_])(\s*\1){2,}$/#) != nil { levels = []; out.append(.rule); continue }
            if let m = line.firstMatch(of: #/^[-*+]\s+\[([ xX])\]\s+(.*)$/#) { item(raw, .task(m.1 != " ", String(m.2))); continue }
            if let m = line.firstMatch(of: #/^[-*+]\s+(.*)$/#) { item(raw, .bullet(String(m.1))); continue }
            if let m = line.firstMatch(of: #/^(\d+)[.)]\s+(.*)$/#) { item(raw, .numbered(String(m.1), String(m.2))); continue }
            levels = []
            if let m = line.firstMatch(of: #/^(#{1,6})\s+(.*)$/#) { out.append(.heading(m.1.count, String(m.2))); continue }
            if let m = line.firstMatch(of: #/^!\[([^\]]*)\]\(([^)]+)\)$/#) { out.append(.image(String(m.1), String(m.2))); continue }
            out.append(.para(line))
        }
        flush()
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, b in block(b) }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func block(_ b: Block) -> some View {
        switch b {
        case .heading(let n, let s):
            // the last three sizes are the text's own, so grey tells them from a bold line
            inline(s, .sb(n == 1 ? 16 : n == 2 ? 14 : n == 3 ? 13 : n == 4 ? 12 : 11, weight: n < 3 ? .bold : .semibold))
                .foregroundStyle(n > 4 ? Color.secondary : Color.primary).padding(.top, 3)
        case .bullet(let s): row("•", s)
        case .numbered(let n, let s): row(n + ".", s)
        case .task(let done, let s):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: done ? "checkmark.square" : "square").font(.sbIcon(11)).foregroundStyle(.secondary).padding(.top, 2)
                inline(s).strikethrough(done).foregroundStyle(done ? Color.secondary : Color.primary)
            }
        case .code(let s):
            Text(s).font(.sb(11).monospaced()).padding(6).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
        case .image(let alt, let path): image(alt, path)
        case .table(let head, let rows): tableView(head, rows)
        case .para(let s): inline(s)
        case .quote(let inner):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(inner.enumerated()), id: \.offset) { _, b in AnyView(block(b)) }
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 10).padding(.vertical, 2)
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.25)).frame(width: 2.5) }
        case .rule: Divider().padding(.vertical, 4)
        case .nested(let level, let b): AnyView(block(b)).padding(.leading, CGFloat(min(level, 6)) * 16)
        case .blank: Color.clear.frame(height: 2)
        }
    }

    private func row(_ mark: String, _ s: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(mark).font(.sb(12)).foregroundStyle(.secondary).frame(minWidth: 10, alignment: .trailing)
            inline(s)
        }
    }

    /// A table as a grid: bold header, a rule under it, cells that wrap.
    private func tableView(_ head: [String], _ rows: [[String]]) -> some View {
        let n = head.count
        return Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow { ForEach(0..<n, id: \.self) { i in inline(head[i]).fontWeight(.semibold) } }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                GridRow { ForEach(0..<n, id: \.self) { i in inline(i < r.count ? r[i] : "") } }
            }
        }
        .padding(6).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.05)))
    }

    /// A link into `attachments/` opens the file on this Mac, whatever it is called.
    private func absolute(_ s: String) -> String {
        s.replacingOccurrences(of: "](attachments/", with: "](" + URL(fileURLWithPath: dir).absoluteString.replacingOccurrences(of: " ", with: "%20") + (dir.hasSuffix("/") ? "" : "/") + "attachments/")
    }

    /// The font is given here because a text keeps the first font it is handed; one set outside is ignored.
    private func inline(_ raw: String, _ font: Font = .sb(12)) -> Text {
        let s = absolute(raw)
        if let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(a).font(font)
        }
        return Text(s).font(font)
    }

    @ViewBuilder private func image(_ alt: String, _ path: String) -> some View {
        let full = path.hasPrefix("/") ? path : dir + "/" + path
        if let img = NSImage(contentsOfFile: full) ?? NSImage(contentsOfFile: full.removingPercentEncoding ?? full) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 220, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .help(alt.isEmpty ? path : alt)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "photo").font(.sbIcon(10))
                Text(alt.isEmpty ? path : alt).font(PT.caption)
            }
            .foregroundStyle(.tertiary)
        }
    }
}

/// The reader's parsing, checked without a window.
func probeMarkdown() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let b = MarkdownBody.blocks("# Plan\n\n- milk\n- [x] eggs\n1. first\n```\ncode here\n```\n![pic](attachments/a.png)\nplain **bold**")
    check("a heading, a bullet, a done task, a numbered line, a code block, an image and a paragraph each become their block",
          b == [.heading(1, "Plan"), .blank, .bullet("milk"), .task(true, "eggs"), .numbered("1", "first"), .code("code here"),
                .image("pic", "attachments/a.png"), .para("plain **bold**")], "\(b)")
    let nest = MarkdownBody.blocks("- a\n  - b\n    1. c\n  - d\n- e\n\ntext\n  - f")
    check("a list keeps its depth, and starts over after a paragraph",
          nest == [.bullet("a"), .nested(1, .bullet("b")), .nested(2, .numbered("1", "c")), .nested(1, .bullet("d")), .bullet("e"),
                   .blank, .para("text"), .bullet("f")], "\(nest)")
    let q = MarkdownBody.blocks("> said\n> - one\n>> deeper\nafter\n---\n* * *\n###### small")
    check("a quote holds its own list and quote; rules and small headings are read",
          q == [.quote([.para("said"), .bullet("one"), .quote([.para("deeper")])]), .para("after"), .rule, .rule, .heading(6, "small")], "\(q)")
    check("what the Quote button writes reads as a quote",
          MarkdownBody.blocks("> a\n> b") == [.quote([.para("a"), .para("b")])])
    check("an unclosed code fence still ends as code", MarkdownBody.blocks("```\nx").last == .code("x"))
    check("a line that is not markdown is a paragraph", MarkdownBody.blocks("just words").first == .para("just words"))
    return lines
}

// NotesFormat.swift
// The formatting line's edits on a note's text: wrap a selection, prefix the
// lines, make a link, drop in a picture. Plain functions on text and a
// selection, so the probe checks them without a window.

import AppKit
import Foundation

enum NoteFormat {
    enum Kind { case bold, italic, code, strike, heading, quote, olist, list, task, link, table, image }

    struct Edit: Equatable {
        let text: String
        let selection: NSRange
    }

    /// The mark around the selection, or an empty pair the cursor sits in; a selection already marked loses it.
    static func wrap(_ text: String, _ r: NSRange, _ mark: String) -> Edit {
        let s = text as NSString
        let sel = s.substring(with: r)
        let m = (mark as NSString).length
        if r.length > 0, sel.hasPrefix(mark), sel.hasSuffix(mark), (sel as NSString).length >= m * 2 {
            let inner = (sel as NSString).substring(with: NSRange(location: m, length: (sel as NSString).length - m * 2))
            return Edit(text: s.replacingCharacters(in: r, with: inner), selection: NSRange(location: r.location, length: (inner as NSString).length))
        }
        return Edit(text: s.replacingCharacters(in: r, with: mark + sel + mark), selection: NSRange(location: r.location + m, length: r.length))
    }

    /// Each line the selection touches gets the prefix; lines that all have it lose it.
    static func prefixLines(_ text: String, _ r: NSRange, _ prefix: String) -> Edit {
        let s = text as NSString
        let lines = s.lineRange(for: r)
        let block = s.substring(with: lines)
        let trailing = block.hasSuffix("\n")
        var parts = (trailing ? String(block.dropLast()) : block).components(separatedBy: "\n")
        let allHave = parts.allSatisfy { $0.hasPrefix(prefix) }
        parts = parts.map { allHave ? String($0.dropFirst(prefix.count)) : prefix + $0 }
        let out = parts.joined(separator: "\n") + (trailing ? "\n" : "")
        let kept = (out as NSString).length - (trailing ? 1 : 0)
        return Edit(text: s.replacingCharacters(in: lines, with: out), selection: NSRange(location: lines.location, length: kept))
    }

    /// The edit a formatting key or button makes to the text; nil for a picture, which needs the note to store it.
    static func edit(_ k: Kind, _ text: String, _ r: NSRange, clipboard: String?) -> Edit? {
        switch k {
        case .bold: return wrap(text, r, "**")
        case .italic: return wrap(text, r, "_")
        case .code: return wrap(text, r, "`")
        case .strike: return wrap(text, r, "~~")
        case .heading: return heading(text, r)
        case .quote: return prefixLines(text, r, "> ")
        case .olist: return orderedList(text, r)
        case .list: return prefixLines(text, r, "- ")
        case .task: return prefixLines(text, r, "- [ ] ")
        case .link: return link(text, r, clipboard: clipboard)
        case .table: return table(text, r)
        case .image: return nil
        }
    }

    /// Each press adds a level to the line the cursor is on (#, ##, ###), then takes the heading off again.
    static func heading(_ text: String, _ r: NSRange) -> Edit {
        let s = text as NSString
        let line = s.lineRange(for: NSRange(location: r.location, length: 0))
        var body = s.substring(with: line)
        if body.hasSuffix("\n") { body = String(body.dropLast()) }
        let level = body.prefix(while: { $0 == "#" }).count
        let marked = level >= 1 && level <= 6 && body.dropFirst(level).hasPrefix(" ")
        let bare = marked ? String(body.dropFirst(level + 1)) : body
        let now = marked ? level : 0
        let next = now >= 3 ? bare : String(repeating: "#", count: now + 1) + " " + bare
        return Edit(text: s.replacingCharacters(in: NSRange(location: line.location, length: (body as NSString).length), with: next),
                    selection: NSRange(location: line.location + (next as NSString).length, length: 0))
    }

    /// Numbers each line the selection touches; lines that are all numbered already lose their numbers.
    static func orderedList(_ text: String, _ r: NSRange) -> Edit {
        let s = text as NSString
        let lines = s.lineRange(for: r)
        let block = s.substring(with: lines)
        let trailing = block.hasSuffix("\n")
        let parts = (trailing ? String(block.dropLast()) : block).components(separatedBy: "\n")
        let numbered = try? NSRegularExpression(pattern: "^\\d+\\. ")
        func strip(_ l: String) -> String? {
            guard let m = numbered?.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) else { return nil }
            return (l as NSString).substring(from: m.range.length)
        }
        let all = parts.allSatisfy { strip($0) != nil }
        let out = parts.enumerated().map { all ? strip($1) ?? $1 : "\($0 + 1). " + $1 }.joined(separator: "\n") + (trailing ? "\n" : "")
        let kept = (out as NSString).length - (trailing ? 1 : 0)
        return Edit(text: s.replacingCharacters(in: lines, with: out), selection: NSRange(location: lines.location, length: kept))
    }

    /// A two-by-two table starting on a line of its own, with its first heading selected to type over.
    static func table(_ text: String, _ r: NSRange) -> Edit {
        let s = text as NSString
        // after the selection, never over it: selected words stay, and stay selected
        let at = NSRange(location: r.upperBound, length: 0)
        let midLine = at.location > 0 && s.character(at: at.location - 1) != 10
        let piece = (midLine ? "\n" : "") + "| Column 1 | Column 2 |\n| --- | --- |\n|   |   |\n|   |   |\n"
        let out = s.replacingCharacters(in: at, with: piece)
        if r.length > 0 { return Edit(text: out, selection: r) }
        return Edit(text: out, selection: NSRange(location: at.location + (midLine ? 1 : 0) + 2, length: 8))
    }

    /// `[selection](url)`: the clipboard's link when it holds one, else "url" left selected to type over.
    static func link(_ text: String, _ r: NSRange, clipboard: String?) -> Edit {
        let s = text as NSString
        let sel = r.length > 0 ? s.substring(with: r) : "link"
        let trimmed = clipboard?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let url: String? = trimmed.hasPrefix("http") && !trimmed.contains(" ") ? trimmed : nil
        let piece = "[\(sel)](\(url ?? "url"))"
        let out = s.replacingCharacters(in: r, with: piece)
        if url == nil { return Edit(text: out, selection: NSRange(location: r.location + (sel as NSString).length + 3, length: 3)) }
        return Edit(text: out, selection: NSRange(location: r.location + (piece as NSString).length, length: 0))
    }

    /// `![name](path)` on a line of its own at the cursor.
    static func image(_ text: String, _ r: NSRange, path: String, name: String) -> Edit {
        let s = text as NSString
        let midLine = r.location > 0 && s.character(at: r.location - 1) != 10
        let piece = (midLine ? "\n" : "") + "![\(name)](\(path))\n"
        return Edit(text: s.replacingCharacters(in: r, with: piece), selection: NSRange(location: r.location + (piece as NSString).length, length: 0))
    }

    /// The pasted picture as a PNG under attachments/, named after the note and the moment; the path relative to the folder.
    static func savePNG(_ data: Data, noteID: String, dir: String, now: Date = Date()) -> String? {
        guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        // several pictures pasted at once share a second, and none may land on another
        let stem = "attachments/\(noteID)-\(f.string(from: now))"
        var rel = stem + ".png", n = 2
        while FileManager.default.fileExists(atPath: dir + "/" + rel) { rel = "\(stem)-\(n).png"; n += 1 }
        try? FileManager.default.createDirectory(atPath: dir + "/attachments", withIntermediateDirectories: true)
        guard (try? png.write(to: URL(fileURLWithPath: dir + "/" + rel))) != nil else { return nil }
        return rel
    }
}

/// How a picture's size is taken before it goes into a note. What counts is the file; a copied screenshot arrives
/// uncompressed and is far smaller once saved, so it is never refused for that.
enum PictureSize {
    case fine, large, tooBig
    static func of(_ d: Data) -> PictureSize {
        if d.starts(with: [0x49, 0x49, 0x2A, 0]) || d.starts(with: [0x4D, 0x4D, 0, 0x2A]) { return .fine }
        return d.count > 20_000_000 ? .tooBig : d.count > 5_000_000 ? .large : .fine
    }
}

enum NoteMerge {
    /// One line of a comparison: shared by both sides, only in the other app's version, only in the one typed here, or a "…" for a skipped stretch.
    struct DiffRow: Equatable {
        enum Kind { case same, theirs, mine, gap }
        var kind: Kind
        var text: String
    }

    /// The words of a note as lines: its title, then its body.
    static func lines(of n: Note) -> [String] { ([n.title] + n.body.components(separatedBy: "\n")) }

    /// The draft with what the other app changed besides words carried in: reminder, tags, link, colour, expiry. A field
    /// changed only there is taken from there; changed only here, kept; changed on both sides, the reminder that rings
    /// later wins, tags are joined, and the others keep the draft's. `base` is the note as the editor last took it in.
    static func carryFields(draft: Note, base: Note?, theirs: Note) -> Note {
        guard let b = base else { return draft }
        var d = draft
        func rem(_ n: Note) -> [AnyHashable] { [n.remindAt as AnyHashable, n.remindRepeat as AnyHashable, n.remindOn as AnyHashable, n.remindPersist as AnyHashable] }
        let theirRem = rem(theirs) != rem(b), myRem = rem(draft) != rem(b)
        if theirRem {
            var takeTheirs = true
            if myRem {
                switch (draft.remindAt, theirs.remindAt) {
                case let (a?, t?): takeTheirs = t > a
                case (_?, nil): takeTheirs = false
                default: takeTheirs = true
                }
            }
            if takeTheirs {
                d.remindAt = theirs.remindAt; d.remindRepeat = theirs.remindRepeat; d.remindOn = theirs.remindOn
                d.remindPersist = theirs.remindPersist; d.reminderID = theirs.reminderID
            }
        }
        if theirs.tags != b.tags { d.tags = draft.tags != b.tags ? draft.tags + theirs.tags.filter { !draft.tags.contains($0) } : theirs.tags }
        if theirs.url != b.url, draft.url == b.url { d.url = theirs.url }
        if theirs.color != b.color, draft.color == b.color { d.color = theirs.color }
        if theirs.expires != b.expires, draft.expires == b.expires { d.expires = theirs.expires }
        return d
    }

    /// A line-by-line comparison of two versions of a note's words, the other app's against the one typed here.
    /// Only the changed lines and `context` lines around each are kept; a skipped stretch becomes one gap row.
    static func diff(mine: [String], theirs: [String], context: Int = 1) -> [DiffRow] {
        let n = mine.count, m = theirs.count
        var rows: [DiffRow] = []
        if n * m > 4_000_000 {
            rows = theirs.map { DiffRow(kind: .theirs, text: $0) } + mine.map { DiffRow(kind: .mine, text: $0) }
        } else {
            var t = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    t[i][j] = mine[i] == theirs[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
                }
            }
            var i = 0, j = 0
            while i < n || j < m {
                if i < n, j < m, mine[i] == theirs[j] { rows.append(DiffRow(kind: .same, text: mine[i])); i += 1; j += 1 }
                else if j < m, i == n || t[i][j + 1] >= t[i + 1][j] { rows.append(DiffRow(kind: .theirs, text: theirs[j])); j += 1 }
                else { rows.append(DiffRow(kind: .mine, text: mine[i])); i += 1 }
            }
        }
        var keep = Set<Int>()
        for (k, r) in rows.enumerated() where r.kind != .same {
            for c in max(0, k - context)...min(rows.count - 1, k + context) { keep.insert(c) }
        }
        var out: [DiffRow] = []
        var skipped = false
        for (k, r) in rows.enumerated() {
            if keep.contains(k) { if skipped { out.append(DiffRow(kind: .gap, text: "…")); skipped = false }; out.append(r) }
            else { skipped = true }
        }
        if skipped { out.append(DiffRow(kind: .gap, text: "…")) }
        return out
    }

    /// Whether another program changed a note's words while words typed in the editor are still unsaved, so that
    /// taking either side would drop the other's. `base` is the note as the editor last took it in.
    static func wordsClash(base: Note?, draft: Note, theirs: Note) -> Bool {
        guard let b = base else { return false }
        let theirsChanged = theirs.title != b.title || theirs.body != b.body
        let mineChanged = draft.title != b.title || draft.body != b.body
        return theirsChanged && mineChanged && (theirs.title != draft.title || theirs.body != draft.body)
    }
}

func probeFormat() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    // A screenshot copied as a file puts its path on the clipboard too; the picture must win.
    let shot = NSTemporaryDirectory() + "sb-paste-\(getpid()).png"
    let tiny = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    try? tiny?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot))
    let pb = NSPasteboard(name: NSPasteboard.Name("sb-probe-\(getpid())"))
    pb.clearContents()
    pb.writeObjects([URL(fileURLWithPath: shot) as NSURL, shot as NSString])
    check("a copied picture file pastes as the picture, not its path", EditorTextView.pastedImageFiles(pb).first.flatMap { NSBitmapImageRep(data: $0) } != nil)
    pb.clearContents()
    pb.writeObjects([URL(fileURLWithPath: shot) as NSURL, URL(fileURLWithPath: NSTemporaryDirectory() + "notes.txt") as NSURL, URL(fileURLWithPath: shot) as NSURL])
    check("every picture file copied is taken, and only the pictures", EditorTextView.pastedImageFiles(pb).count == 2, "\(EditorTextView.pastedImageFiles(pb).count)")
    pb.clearContents()
    pb.writeObjects([URL(fileURLWithPath: NSTemporaryDirectory() + "notes.txt") as NSURL])
    check("a copied text file is left to paste as text", EditorTextView.pastedImageFiles(pb).isEmpty)
    pb.releaseGlobally()
    try? FileManager.default.removeItem(atPath: shot)
    check("a picture over 20 MB is refused, over 5 MB mentioned, and a copied screenshot is neither",
          PictureSize.of(Data(count: 20_000_001)) == .tooBig && PictureSize.of(Data(count: 5_000_001)) == .large && PictureSize.of(Data(count: 10)) == .fine
          && PictureSize.of(Data([0x4D, 0x4D, 0, 0x2A]) + Data(count: 60_000_000)) == .fine)
    check("find counts every match, case and accents aside, and none of nothing",
          NoteFind.ranges(of: "cafe", in: "Café, cafe 😀 CAFE").map(\.location) == [0, 6, 14] && NoteFind.ranges(of: "", in: "a").isEmpty,
          "\(NoteFind.ranges(of: "cafe", in: "Café, cafe 😀 CAFE"))")
    let w = NoteFormat.wrap("buy milk", NSRange(location: 4, length: 4), "**")
    check("bold wraps the selection and keeps it selected", w == .init(text: "buy **milk**", selection: NSRange(location: 6, length: 4)), "\(w)")
    let u = NoteFormat.wrap("buy **milk**", NSRange(location: 4, length: 8), "**")
    check("bold on a bold selection takes it off", u.text == "buy milk" && u.selection == NSRange(location: 4, length: 4), "\(u)")
    let e = NoteFormat.wrap("buy ", NSRange(location: 4, length: 0), "_")
    check("italic with nothing selected leaves the cursor between the marks", e == .init(text: "buy __", selection: NSRange(location: 5, length: 0)), "\(e)")
    let l = NoteFormat.prefixLines("milk\neggs\nbread", NSRange(location: 2, length: 6), "- ")
    check("list dashes every line the selection touches", l.text == "- milk\n- eggs\nbread", l.text)
    let l2 = NoteFormat.prefixLines(l.text, l.selection, "- ")
    check("list again takes the dashes off", l2.text == "milk\neggs\nbread", l2.text)
    let k = NoteFormat.link("see docs", NSRange(location: 4, length: 4), clipboard: "https://x.y/z")
    check("link uses the clipboard's address", k.text == "see [docs](https://x.y/z)", k.text)
    let k2 = NoteFormat.link("see docs", NSRange(location: 4, length: 4), clipboard: "not a link")
    check("without one, url is left selected to type over", k2.text == "see [docs](url)" && k2.selection == NSRange(location: 11, length: 3), "\(k2)")
    let i = NoteFormat.image("notes", NSRange(location: 5, length: 0), path: "attachments/a.png", name: "pasted")
    check("a picture goes on its own line", i.text == "notes\n![pasted](attachments/a.png)\n", i.text)
    let dir = NSTemporaryDirectory() + "sb-format-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let img = NSImage(size: NSSize(width: 2, height: 2), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
    let tiff = img.tiffRepresentation!
    let rel = NoteFormat.savePNG(tiff, noteID: "n1", dir: dir, now: Date(timeIntervalSince1970: 0))
    check("a pasted picture is saved as PNG under attachments, named for the note", rel?.hasPrefix("attachments/n1-") == true
          && rel.map { FileManager.default.fileExists(atPath: dir + "/" + $0) } == true, rel ?? "nil")
    let twin = NoteFormat.savePNG(tiff, noteID: "n1", dir: dir, now: Date(timeIntervalSince1970: 0))
    check("a second picture in the same second gets a name of its own", twin != nil && twin != rel, twin ?? "nil")
    try? FileManager.default.removeItem(atPath: dir)

    // Many shapes, the same promises: the selection stays inside the text, a wrap adds or
    // removes exactly its marks, a prefix never changes the line count, a link keeps the words.
    var seed: UInt64 = 0x5EED
    func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(1, n))) }
    let alphabet = Array("ab cé中\n-*[]()`_ 12\n")
    var bad: [String] = []
    for _ in 0..<300 {
        let text = String((0..<rnd(40)).map { _ in alphabet[rnd(alphabet.count)] })
        let len = (text as NSString).length
        let loc = rnd(len + 1), r = NSRange(location: loc, length: rnd(len - loc + 1))
        for (name, e, promise) in [
            ("bold", NoteFormat.wrap(text, r, "**"), { (e: NoteFormat.Edit) in abs((e.text as NSString).length - len) == 4 }),
            ("code", NoteFormat.wrap(text, r, "`"), { abs(($0.text as NSString).length - len) == 2 }),
            ("list", NoteFormat.prefixLines(text, r, "- "), { $0.text.filter { $0 == "\n" }.count == text.filter { $0 == "\n" }.count }),
            ("link", NoteFormat.link(text, r, clipboard: "https://a.b"), { $0.text.contains("](https://a.b)") }),
            ("image", NoteFormat.image(text, r, path: "attachments/p.png", name: "p"), { $0.text.contains("![p](attachments/p.png)\n") }),
        ] as [(String, NoteFormat.Edit, (NoteFormat.Edit) -> Bool)] {
            let inside = e.selection.location >= 0 && e.selection.location + e.selection.length <= (e.text as NSString).length
            if !inside || !promise(e) { bad.append("\(name) on \(text.debugDescription) at \(r): \(e)") }
        }
    }
    check("300 random texts and selections keep every edit's promise", bad.isEmpty, bad.prefix(2).joined(separator: " · "))
    return lines
}

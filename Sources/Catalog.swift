// Catalog.swift
// The shared machinery behind every list tab (Library, Hooks, Ledger,
// Claude MCP): one entry shape, one row that opens to its details, a path
// that copies on click, and a section that says so when its source could not
// be read. The readers that fill it live in CatalogReaders.swift.

import AppKit
import Combine
import Foundation

/// One thing a list tab shows: a skill, a rule, a script, a mistake.
struct CatalogEntry {
    var name: String
    /// What tells it from another row of the same name (a card's number, a message's id).
    var id: String? = nil
    /// One sentence under the name; the full text goes in `details`.
    var summary: String
    /// Label and value pairs that open below the row, long text allowed.
    var details: [(String, String)] = []
    /// The file behind it; its row copies the path.
    var path: String? = nil
    /// A short word before the summary, such as "scoped" or "unwired".
    var tag: String? = nil
    /// What it is, in one line under the name after the tag, for a name that does not say (a skill, a script).
    var line: String? = nil
    /// The age or time at the right end of the row.
    var when: String? = nil
    /// An SF Symbol before the name, for a list that mixes kinds.
    var icon: String? = nil
    /// This row stands for many: its details are those rows, not facts about one.
    var folds = false
    /// A number on the right, such as how often a mistake recurred.
    var count: (Int, NSColor)? = nil
    /// Buttons on the row itself, such as copying the command that restores it.
    var actions: [RowButton] = []
    /// Turned off: drawn struck through and dimmed.
    var off = false
    /// Something is wrong with it (a hook script nothing runs, a file that is gone), so a folded
    /// section that holds it still shows a warning lamp.
    var broken = false
    /// A message between agents, whose words are read when the row opens.
    var message: String? = nil
}

/// A reader could not read its source; the message is shown to the owner.
struct CatalogError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

enum Catalog {
    /// One section: its entries as rows, or a failed status when the reader
    /// threw, so a broken source never reads as an empty one.
    static func section(_ title: String, _ read: () throws -> [CatalogEntry]) -> SystemGroup {
        Thread.current.threadDictionary[skipKey] = nil
        do {
            let entries = try read()
            let rows = entries.map { row($0, key: title) }
            // Files the reader had to leave out are said so, since a vanished row looks like one never made.
            let skipped = Thread.current.threadDictionary[skipKey] as? [String] ?? []
            return SystemGroup(title: title, rows: rows,
                               status: !skipped.isEmpty ? .stale(Date(), skippedText(skipped))
                                   : rows.isEmpty ? .unavailable("Nothing here yet.") : nil)
        } catch let e as CatalogError {
            return SystemGroup(title: title, rows: [], status: .failed(e.message))
        } catch {
            return SystemGroup(title: title, rows: [], status: .failed(error.localizedDescription))
        }
    }

    // Readers call these while a section reads; the list lives on the reading thread,
    // so tabs reading at the same time never mix their skipped files.
    private static let skipKey = "switchboard.catalog.skipped"

    /// Note something the reader had to leave out because it could not be read.
    static func skip(_ label: String) {
        let now = skippedNow
        if !now.contains(label) { Thread.current.threadDictionary[skipKey] = now + [label] }
    }

    /// What this section's reader has left out so far.
    static var skippedNow: [String] { Thread.current.threadDictionary[skipKey] as? [String] ?? [] }

    /// A file's text, or nil. A file that exists but cannot be read is noted as skipped.
    static func readText(_ path: String) -> String? {
        if let t = try? String(contentsOfFile: path, encoding: .utf8) { return t }
        if FileManager.default.fileExists(atPath: path) { skip(abbreviateHome(path)) }
        return nil
    }

    /// A JSON object file, or nil. A file that exists but is not a JSON object is noted as skipped.
    static func readObject(_ path: String) -> [String: Any]? {
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return o }
        skip(abbreviateHome(path) + " is not valid JSON")
        return nil
    }

    static func skippedText(_ labels: [String]) -> String {
        let shown = labels.prefix(3).joined(separator: ", ") + (labels.count > 3 ? " and \(labels.count - 3) more" : "")
        return "\(labels.count == 1 ? "1 item was" : "\(labels.count) items were") left out because it could not be read: \(shown)"
    }

    /// A tab's sections, skipping those hidden in Settings without reading them.
    /// A section named in `whenAny` is listed only while it has something in it, or could not be read.
    static func sections(_ tab: String, whenAny: Set<String> = [], _ readers: [(String, () throws -> [CatalogEntry])]) -> [SystemGroup] {
        let hidden = Visibility.hiddenTitles(tab)
        return readers.filter { !hidden.contains($0.0) }.map { section($0.0, $0.1) }.filter { g in
            guard whenAny.contains(g.title), g.rows.isEmpty else { return true }
            if case .unavailable = g.status { return false }
            return true
        }
    }

    /// Cut at a word, with an ellipsis, so a title never ends mid-word.
    static func clipped(_ s: String, _ limit: Int) -> String {
        guard s.count > limit else { return s }
        let cut = s.prefix(limit)
        return String(cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-")) + "…"
    }

    static func row(_ e: CatalogEntry, key: String) -> SystemRow {
        // A row is its name and, under it, one line: its state in a few words (the tag) and, where the
        // name alone does not say, what it is. The rest is read when the row opens.
        let summary = e.summary.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "\n", with: " ")
        let state: SystemRow.State = e.count.map { .count($0.0, $0.1) } ?? .off
        var r = SystemRow(label: e.name, state: state, note: [e.tag, e.line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                          tip: summary.isEmpty ? e.name : summary)
        // Name and path both: one config file can hold several entries.
        r.key = key + "::" + (e.id ?? (e.path ?? "") + "::" + e.name + "::" + (e.tag ?? ""))
        r.showsBadge = e.count != nil || e.when != nil
        r.icon = e.icon
        if let when = e.when {
            r.word = when
            // the phone has no right-hand word, so its note keeps the age
            r.phone["note"] = r.note + (r.note.isEmpty ? "" : " · ") + when
        }
        r.broken = e.broken
        r.noteLines = 1
        r.buttons = e.actions
        r.struck = e.off
        // One text leads the opened row: the detail the summary was cut from, or the summary when no detail holds it.
        let plain = { (s: String) in s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "\n", with: " ") }
        let lead = summary.isEmpty ? nil : e.details.firstIndex { plain($0.1).hasPrefix(summary) }
        var kids: [SystemRow] = []
        if !summary.isEmpty, lead == nil {
            var a = SystemRow(label: "About", state: .off, note: summary, tip: summary)
            a.key = r.key! + "-about"
            a.reading = .text
            kids.append(a)
        }
        kids += e.details.enumerated().map { i, d in
            var c = SystemRow(label: d.0, state: .off, note: d.1, tip: d.1)
            c.key = r.key! + "-d\(i)"
            c.noteLines = 0
            if !e.folds { c.reading = i == lead ? .text : .fact }
            return c
        }
        for i in kids.indices { kids[i].showsBadge = false }
        if let p = e.path {
            var file = SystemRow(label: (p as NSString).lastPathComponent, state: .off, note: abbreviateHome(p), tip: "Copy the path")
            file.key = r.key! + "-path"
            file.showsBadge = false
            file.buttons = [RowButton(label: "Copy", kind: .copy(p), help: "Copy \(p)")]
            kids.append(file)
        }
        r.children = kids
        r.message = e.message
        return r
    }

    /// Rows whose name, note or opened details contain every word of the
    /// query; sections with no match drop out while a query is typed.
    static func filter(_ groups: [SystemGroup], _ query: String) -> [SystemGroup] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return groups }
        return groups.compactMap { g in
            let rows = g.rows.filter { r in
                let hay = ([r.label, r.note] + r.children.map { $0.note }).joined(separator: " ").lowercased()
                return words.allSatisfy { hay.contains($0) }
            }
            return rows.isEmpty ? nil : SystemGroup(title: g.title, rows: rows, status: nil)
        }
    }

    /// Re-reads one list tab after a row changed what it lists (a plugin
    /// turned off). The panel sets it; headless runs leave it a no-op.
    static var reload: (String) -> Void = { _ in }

    /// How many rows a section shows before "Show all".
    static let previewRows = 6

    /// A section cut to its first few rows plus a row that shows the rest,
    /// or back to "Show fewer" once opened. Searching bypasses this.
    static func preview(_ g: SystemGroup, tab: String, store: PolicyStore) -> SystemGroup {
        guard g.rows.count > previewRows + 1 else { return g }
        let key = tab + "::" + g.title
        let open = store.shownInFull.contains(key)
        var toggle = SystemRow(label: open ? "Show fewer" : "Show all \(g.rows.count)", state: .count(g.rows.count, .systemGray),
                               note: open ? "" : "\(g.rows.count - previewRows) more; or search above",
                               action: { if open { store.shownInFull.remove(key) } else { store.shownInFull.insert(key) } })
        toggle.key = key + "::toggle"
        toggle.buttonLabel = open ? "Fewer" : "All"
        toggle.showsBadge = false
        return SystemGroup(title: g.title, rows: (open ? g.rows : Array(g.rows.prefix(previewRows))) + [toggle], status: g.status)
    }

    // ── Reading the files ───────────────────────────────────────────────────

    /// The `key: value` pairs between the opening `---` lines. Handles quoted
    /// values and `>`/`|` blocks, which some descriptions use to wrap. A list
    /// value (`key:` followed by `- item` lines) comes back comma-joined.
    static func frontmatter(_ text: String) -> [String: String] {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return [:] }
        var out: [String: String] = [:]
        var i = 1
        while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) != "---" {
            let line = lines[i]
            i += 1
            guard !line.hasPrefix(" "), !line.hasPrefix("#"), let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.isEmpty {
                var items: [String] = []
                // The closing "---" starts with "-" too; it ends the list, never joins it.
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) != "---",
                      lines[i].hasPrefix(" ") || lines[i].hasPrefix("-") {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("- ") { items.append(unquote(String(t.dropFirst(2)))) }
                    i += 1
                }
                value = items.joined(separator: ", ")
            } else if value == ">" || value == "|" || value == ">-" || value == "|-" {
                var block: [String] = []
                while i < lines.count, lines[i].hasPrefix(" ") || lines[i].isEmpty {
                    if lines[i].trimmingCharacters(in: .whitespaces) == "---" { break }
                    block.append(lines[i].trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                value = block.joined(separator: value.hasPrefix("|") ? "\n" : " ").trimmingCharacters(in: .whitespaces)
            } else {
                value = unquote(value)
            }
            out[key] = value
        }
        return out
    }

    private static func unquote(_ v: String) -> String {
        guard v.count >= 2, let q = v.first, q == "\"" || q == "'", v.last == q else { return v }
        return String(v.dropFirst().dropLast())
    }

    /// The first sentence: a period followed by a capital, so "incl." or
    /// "e.g." do not cut it short.
    static func firstSentence(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = t.range(of: #"\.\s+(?=[A-Z])"#, options: .regularExpression) else { return t }
        return String(t[..<r.lowerBound]) + "."
    }

    /// What a script says it is: the first comment line after the shebang,
    /// or the first line of a Python docstring, without a leading
    /// "name.sh — " that only repeats the file name.
    static func scriptSummary(_ path: String) -> String {
        guard let h = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? h.close() }
        let head = String(decoding: h.readData(ofLength: 4096), as: UTF8.self)
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        // The header's first paragraph: comment or docstring lines up to a
        // blank one, skipping banners made only of rule characters.
        var para: [String] = []
        var inDoc = false
        for raw in head.components(separatedBy: "\n").prefix(30) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#!") || line.hasPrefix("# -*-") { continue }
            if line.hasPrefix("\"\"\"") { inDoc = true; line = String(line.dropFirst(3)) }
            else if line.hasPrefix("#") { line = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces) }
            else if !inDoc { if para.isEmpty { continue } else { break } }
            let ends = line.contains("\"\"\"")
            line = line.replacingOccurrences(of: "\"\"\"", with: "").trimmingCharacters(in: .whitespaces)
            let decoration = !line.isEmpty && line.allSatisfy { "=-─━#*~_".contains($0) }
            if line.isEmpty || decoration { if para.isEmpty { if ends { inDoc = false }; continue } else { break } }
            para.append(line)
            if ends { break }
        }
        var text = para.joined(separator: " ")
        for sep in [" — ", " - ", ": "] where text.hasPrefix(name + sep) || text.hasPrefix(stem + sep) {
            text = String(text[text.range(of: sep)!.upperBound...])
            break
        }
        let sentence = firstSentence(text)
        return sentence
    }

    /// The mute file a hook documents in its header ("Mute: touch ~/.claude/x"),
    /// when that file is present now. A hook can be wired to an event and still
    /// do nothing, and its row has to say so, not just name the event.
    static func muteSentinel(_ path: String, root: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let head = String(decoding: h.readData(ofLength: 6144), as: UTF8.self)
        guard let re = try? NSRegularExpression(pattern: #"touch\s+~/\.claude/([\w./-]+)"#) else { return nil }
        for m in re.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
            guard let r = Range(m.range(at: 1), in: head) else { continue }
            var name = String(head[r])
            while let c = name.last, ".`'\")".contains(c) { name.removeLast() }  // sentence punctuation after the path
            if FileManager.default.fileExists(atPath: root + "/" + name) { return name }
        }
        return nil
    }

    /// The .md files directly in a folder, or a CatalogError saying the
    /// folder is missing.
    static func markdownFiles(in dir: String) throws -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
            throw CatalogError("\(abbreviateHome(dir)) could not be read")
        }
        return names.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.sorted().map { dir + "/" + $0 }
    }

    /// Days since a file last changed.
    static func ageDays(_ path: String) -> Int? {
        guard let d = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return nil }
        return Int(Date().timeIntervalSince(d) / 86400)
    }
}

// ── Headless probe ──────────────────────────────────────────────────────────

/// Checks the list machinery on planted files in a scratch folder: parsing,
/// a failing source, the first-rows preview and its toggle, and search.
func probeCatalog() -> String {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let fm = FileManager.default
    let dir = NSTemporaryDirectory() + "sb-catalog-probe-\(getpid())"
    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: dir) }

    let f = Catalog.frontmatter("---\nbrief: \"A quoted brief\"\ntriggers:\n  - topic:a\n  - \"phrase:b\"\ndesc: >\n  wrapped\n  text\n---\nbody")
    check("a quoted value loses its quotes", f["brief"] == "A quoted brief", f["brief"] ?? "nil")
    check("a list value comes back comma-joined", f["triggers"] == "topic:a, phrase:b", f["triggers"] ?? "nil")
    check("a folded block joins its lines", f["desc"] == "wrapped text", f["desc"] ?? "nil")
    let last = Catalog.frontmatter("---\nbrief: kept\ntriggers:\n  - a\n---\nsummary: this line is body text")
    check("a list as the last key stops at the closing line", last["summary"] == nil && last["triggers"] == "a",
          "summary=\(last["summary"] ?? "nil"), triggers=\(last["triggers"] ?? "nil")")
    check("the first sentence survives an abbreviation", Catalog.firstSentence("Uses e.g. files. Then more.") == "Uses e.g. files.")

    let wrapped = dir + "/wrapped.sh"
    fm.createFile(atPath: wrapped, contents: Data("#!/bin/bash\n# wrapped.sh — inject the thing into each\n# session at start. More detail here.\n#\n# Usage: x\n".utf8))
    check("a header that wraps is one sentence, without its own file name",
          Catalog.scriptSummary(wrapped) == "inject the thing into each session at start.", Catalog.scriptSummary(wrapped))
    let banner = dir + "/banner.sh"
    fm.createFile(atPath: banner, contents: Data("#!/bin/bash\n# ==========\n# ARCHIVED, do not run.\n# ==========\n".utf8))
    check("a banner line is skipped", Catalog.scriptSummary(banner) == "ARCHIVED, do not run.", Catalog.scriptSummary(banner))

    let gated = dir + "/gate.sh"
    fm.createFile(atPath: gated, contents: Data("#!/bin/bash\n# gate.sh blocks a thing.\n# Mute: touch ~/.claude/.no-thing-gate.\n".utf8))
    check("a hook whose mute file is absent is not muted", Catalog.muteSentinel(gated, root: dir) == nil)
    fm.createFile(atPath: dir + "/.no-thing-gate", contents: Data())
    check("a hook whose mute file is present names it",
          Catalog.muteSentinel(gated, root: dir) == ".no-thing-gate", Catalog.muteSentinel(gated, root: dir) ?? "nil")

    let failed = Catalog.section("Broken") { throw CatalogError("the folder is gone") }
    check("a source that fails shows why, not an empty section", failed.status == .failed("the folder is gone") && failed.rows.isEmpty)
    let empty = Catalog.section("Empty") { [] }
    check("a source with nothing says so", empty.status == .unavailable("Nothing here yet."))

    let kept = Catalog.sections("probe", whenAny: ["Idle", "Broken"], [("Idle", { [] }), ("Broken", { throw CatalogError("gone") }), ("Always", { [] })])
    check("a section listed only when it has something leaves when empty, and stays when it cannot be read",
          kept.map(\.title) == ["Broken", "Always"], kept.map(\.title).joined(separator: ","))
    let skill = Catalog.row(CatalogEntry(name: "/x", summary: "Does a thing.", details: [("Description", "Does a thing. Use it when asked."), ("Tags", "a")], path: "/x/SKILL.md"), key: "Skills")
    check("an opened row reads its text once, then facts, then the file",
          skill.children.map { $0.reading?.rawValue ?? $0.label } == ["text", "fact", "SKILL.md"], skill.children.map(\.label).joined(separator: ","))
    check("a long title is cut at a word", Catalog.clipped("allow claude-ipc across multiple devices", 24) == "allow claude-ipc across…",
          Catalog.clipped("allow claude-ipc across multiple devices", 24))

    let many = Catalog.section("Many") { (1...20).map { CatalogEntry(name: "item \($0)", summary: "thing \($0)") } }
    let store = PolicyStore()
    let cut = Catalog.preview(many, tab: "t", store: store)
    check("a long section shows its first rows and a Show all row",
          cut.rows.count == Catalog.previewRows + 1 && cut.rows.last?.label == "Show all 20", "\(cut.rows.count) \(cut.rows.last?.label ?? "")")
    cut.rows.last?.action?()
    let open = Catalog.preview(many, tab: "t", store: store)
    check("Show all opens every row, with Show fewer at the end",
          open.rows.count == 21 && open.rows.last?.label == "Show fewer", "\(open.rows.count)")
    let found = Catalog.filter([many], "item 1")
    check("search keeps every match and drops the rest", found.first?.rows.count == 11, "\(found.first?.rows.count ?? 0)")
    check("a section with no match drops out while searching", Catalog.filter([many, empty], "nothing-matches").isEmpty)

    let lists = PolicyStore()
    var job = SystemRow(label: "Backup", state: .ok, note: "Daily")
    job.phone["next_run"] = 101
    let firstRun = job.signature
    job.phone["next_run"] = 201
    check("a new time alone updates the schedule clock", job.signature != firstRun)
    var panel = 0, batches: [Set<String>] = [], progress: [Bool] = []
    let watches = [
        lists.objectWillChange.sink { panel += 1 },
        lists.catalogChanges.sink { batches.append($0) },
        lists.catalogProgress.sink { if $0 == "ledger" { progress.append(lists.catalogReading.contains($0)) } }
    ]
    withExtendedLifetime(watches) {
        lists.landCatalog("library", [many], changed: true)
        lists.landCatalog("ledger", [empty], changed: true)
        lists.landCatalog("ledger", [many], changed: true)
        check("a tab opened before the redraw can search the last list",
              Catalog.filter(lists.catalogs["ledger"] ?? [], "item 20").first?.rows.count == 1 && batches.isEmpty)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        check("nearby landings notify both lists once", batches == [["library", "ledger"]])
        progress = []
        lists.reloadCatalog("ledger") { [] }
        check("opening a fresh list skips the read", progress.isEmpty)
        lists.expireCatalog("ledger")
        lists.reloadCatalog("ledger") { [many] }
        let end = Date().addingTimeInterval(2)
        while !lists.catalogReading.isEmpty && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        check("an equal reread updates the footer alone", progress == [true, false] && lists.catalogReadAt["ledger"] != nil && batches.count == 1)
        check("reading and changing lists leave the shared panel alone", panel == 0, "\(panel)")
    }

    // A file the reader cannot read is named in the section's status instead of vanishing.
    let unreadable = dir + "/unreadable.md", readable = dir + "/readable.md", brokenJSON = dir + "/broken.json"
    fm.createFile(atPath: unreadable, contents: Data([0xFF, 0xFE, 0x00, 0xC3, 0x28]))
    fm.createFile(atPath: readable, contents: Data("fine".utf8))
    fm.createFile(atPath: brokenJSON, contents: Data("{not json".utf8))
    let mixed = Catalog.section("Mixed") {
        _ = Catalog.readObject(brokenJSON)
        return [unreadable, readable].compactMap { p in Catalog.readText(p).map { CatalogEntry(name: $0, summary: "") } }
    }
    if case .stale(_, let why)? = mixed.status {
        check("a file that cannot be read is named beside the rows that did", mixed.rows.count == 1 && why.contains("unreadable.md") && why.contains("broken.json"), why)
    } else {
        check("a file that cannot be read is named beside the rows that did", false, "\(String(describing: mixed.status))")
    }
    let clean = Catalog.section("Clean") { [readable].compactMap { p in Catalog.readText(p).map { CatalogEntry(name: $0, summary: "") } } }
    check("a section whose files all read has no skipped note", clean.status == nil, "\(String(describing: clean.status))")
    check("a file that is simply absent is not a skipped one", Catalog.readText(dir + "/absent.md") == nil && Catalog.skippedNow.isEmpty)

    lines.append(lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed")
    return lines.joined(separator: "\n")
}

/// "~/.claude/skills" for a path under the home folder.
func abbreviateHome(_ p: String) -> String {
    let home = NSHomeDirectory()
    return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
}

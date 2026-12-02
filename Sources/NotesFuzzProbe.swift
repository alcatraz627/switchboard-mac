// NotesFuzzProbe.swift
// A long random run of note changes, different every time: adds, edits, deletes, restores, pins and colours, with
// awkward words (other scripts, emoji, markdown, front-matter look-alikes, quotes, very long lines, empty parts).
// After every change the notes as the app holds them must match the notes read back from disk, and the ids must
// match a plain list kept beside the run. The seed is printed; SWITCHBOARD_SEED=<n> replays a failing run.
// Scratch folder; nothing here touches the owner's notes.

import Foundation

/// A small seeded random source, so a failing run can be replayed exactly.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func probeNotesFuzz() -> [String] {
    let seed = ProcessInfo.processInfo.environment["SWITCHBOARD_SEED"].flatMap(UInt64.init) ?? UInt64.random(in: 1...999_999)
    let steps = ProcessInfo.processInfo.environment["SWITCHBOARD_FUZZ_STEPS"].flatMap(Int.init) ?? 120
    var rng = SeededRandom(seed: seed)
    var lines: [String] = []
    let replay = "SWITCHBOARD_SEED=\(seed)"

    let fm = FileManager.default
    let root = NSTemporaryDirectory() + "sb-fuzz-\(getpid())"
    try? fm.removeItem(atPath: root)
    try? fm.createDirectory(atPath: root + "/notes", withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: root) }
    let defaults = NotesStore.defaults
    let oldFolder = defaults.string(forKey: NotesStore.folderKey)
    defaults.set(root + "/notes", forKey: NotesStore.folderKey)
    defaults.removeObject(forKey: NotesSync.remoteKey)
    defer { if let f = oldFolder { defaults.set(f, forKey: NotesStore.folderKey) } else { defaults.removeObject(forKey: NotesStore.folderKey) } }
    NotesStore.remindersOff = true
    _ = NotesSync.shared.ensureRepo()
    _ = NotesSync.runGit(["config", "user.name", "T"], cwd: root + "/notes")
    _ = NotesSync.runGit(["config", "user.email", "t@t"], cwd: root + "/notes")

    let pieces = ["note", "Café", "中文", "日本語", "한국어", "עברית", "العربية", "😀", "👩‍💻", "🇮🇳", "naïve", "—", "\"quoted\"",
                  "'single'", "---", "# heading", "- [ ] task", "- [x] done", "1. first", "`code`", "**bold**", "_it_",
                  "[link](https://example.com)", "colon: value", "a/b\\c", "<b>tag</b>", "&amp;", "Ω≈ç√", "tab\there",
                  "trailing ", " leading", "title:", "pos: 3", "attachments/x.png", String(repeating: "long", count: 60)]
    func words(_ max: Int) -> String {
        (0..<Int.random(in: 0...max, using: &rng)).map { _ in pieces.randomElement(using: &rng)! }.joined(separator: " ")
    }
    func body() -> String {
        (0..<Int.random(in: 0...5, using: &rng)).map { _ in Bool.random(using: &rng) ? words(8) : "" }.joined(separator: "\n")
    }
    let colours: [String?] = [nil, "red", "orange", "green", "blue", "purple"]

    let s = NotesStore()
    s.load()
    var ids = Set(s.live.map(\.id))
    var gone = Set<String>()
    var counts: [String: Int] = [:]

    /// What a note looks like for the comparison: every field a change here can touch.
    func shape(_ n: Note) -> String { "\(n.id)|\(n.title)|\(n.body)|\(n.color ?? "-")|\(n.pinned)" }

    func failure(_ step: Int, _ what: String, _ detail: String) -> [String] {
        lines + ["FAIL random notes, step \(step) after \(what): \(detail) (replay with \(replay))"]
    }

    for step in 1...steps {
        let roll = Int.random(in: 0..<100, using: &rng)
        var what = ""
        if roll < 40 || s.live.isEmpty {
            what = "add"
            if let n = s.add(title: words(6), body: body(), color: colours.randomElement(using: &rng)!) {
                ids.insert(n.id); gone.remove(n.id)
                // the same words again are the same note, not a second one
                if let again = s.add(title: n.title, body: n.body), again.id != n.id {
                    return failure(step, what, "saving the same words twice made a second note")
                }
            }
        } else if roll < 60 {
            what = "edit"
            var n = s.live.randomElement(using: &rng)!
            let t = InputRules.settleTitle(old: "", new: words(6), body: body().trimmingCharacters(in: .whitespacesAndNewlines))
            guard InputRules.canSave(title: t.title, body: t.body, url: n.url ?? "") else { continue }
            n.title = t.title; n.body = t.body
            s.update(n)
        } else if roll < 75 {
            what = "delete"
            let n = s.live.randomElement(using: &rng)!
            s.delete(n)
            ids.remove(n.id); gone.insert(n.id)
        } else if roll < 85 {
            what = "restore"
            guard let t = s.trashed.filter({ !$0.isSave && gone.contains($0.note.id) }).randomElement(using: &rng) else { continue }
            if let back = s.restore(t) { ids.insert(back.id); gone.remove(t.note.id) }
        } else if roll < 93 {
            what = "pin"
            var n = s.live.randomElement(using: &rng)!
            n.pinned.toggle()
            s.update(n)
        } else {
            what = "colour"
            var n = s.live.randomElement(using: &rng)!
            n.color = colours.randomElement(using: &rng)!.flatMap(NotePalette.shared.writable)
            s.update(n)
        }
        counts[what, default: 0] += 1

        if let e = s.error { return failure(step, what, "the store reported \(e)") }
        let held = Set(s.live.map(\.id))
        if held != ids { return failure(step, what, "ids held \(held.subtracting(ids)) extra, \(ids.subtracting(held)) missing") }
        let fresh = NotesStore()
        fresh.load()
        let mine = s.live.map(shape), disk = fresh.live.map(shape)
        if Set(mine) != Set(disk) {
            let a = Set(mine).subtracting(disk).first ?? "-", b = Set(disk).subtracting(mine).first ?? "-"
            return failure(step, what, "memory and disk differ: memory has \(a.prefix(160)), disk has \(b.prefix(160))")
        }
        if mine != disk { return failure(step, what, "memory and disk list the notes in a different order") }
        let files = ((try? fm.contentsOfDirectory(atPath: root + "/notes")) ?? []).filter { $0.hasSuffix(".md") }
        if files.count != ids.count { return failure(step, what, "\(files.count) note files for \(ids.count) notes") }
        let trashedIDs = Set(s.trashed.filter { !$0.isSave }.map(\.note.id))
        if !gone.isSubset(of: trashedIDs) { return failure(step, what, "deleted \(gone.subtracting(trashedIDs)) missing from Recently deleted") }
    }
    let mix = counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
    lines.append("ok   \(steps) random note changes (\(mix)), seed \(seed): memory matches disk, in order, after every one")
    return lines
}

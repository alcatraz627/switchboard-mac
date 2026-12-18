import AppKit

// Records has two tabs with one question each. Queue: what is waiting to happen,
// whether a timer, a deploy, a frontdesk card or an agent's unanswered ask. Ledger:
// what already happened and is kept, mistakes, proposals and checkpoints. Anything
// older than a day folds into one row that opens to list it.

/// One row that stands for many old ones: its name says how many, and opening it lists them.
func foldRow(_ entries: [CatalogEntry], named: String, tag: String, limit: Int = 40) -> CatalogEntry {
    var details = entries.prefix(limit).map { ($0.name, [$0.tag, $0.when].compactMap { $0 }.joined(separator: " · ")) }
    if entries.count > limit { details.append(("and \(entries.count - limit) more", "")) }
    return CatalogEntry(name: named, summary: "", details: details, tag: tag, folds: true)
}

func ageWords(_ seconds: Double) -> String {
    let s = Int(seconds)
    if s < 3600 { return "\(max(1, s / 60))m" }
    if s < 86_400 { return "\(s / 3600)h" }
    return "\(s / 86_400)d"
}

/// A claude-ipc address in words: a project mailbox reads as its folder's name.
func ipcName(_ alias: String) -> String {
    guard alias.hasPrefix("proj:") else { return alias }
    return (String(alias.dropFirst(5)) as NSString).lastPathComponent + " mailbox"
}

private func copyButton(_ label: String, _ text: String, _ help: String) -> RowButton {
    RowButton(label: label, kind: .copy(text), help: help)
}

// ── Frontdesk: the owner's cards and where each one stands ──────────────────

enum FrontdeskRecords {
    /// The desk CLI ships in the frontdesk repo and is not always on PATH.
    static var desk: String? {
        let home = NSHomeDirectory()
        return [home + "/Code/Claude/frontdesk/bin/desk", home + "/.local/bin/desk", "/opt/homebrew/bin/desk"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func read() throws -> [CatalogEntry] {
        guard let exe = desk else { throw CatalogError("frontdesk's desk command is not installed") }
        let r = Services.run(exe, ["list", "--all", "--json"], timeout: 8)
        guard r.ok else { throw CatalogError(r.failure ?? "frontdesk did not answer") }
        guard let cards = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [[String: Any]] else {
            throw CatalogError("frontdesk answered with something that is not a card list")
        }
        return rows(cards, now: Date())
    }

    /// Where a card is, in frontdesk's own words, in the order the owner acts on them. An answer the owner has
    /// and a card that is done fold; a stage this list does not know stays in view.
    private static let stages: [(id: String, word: String)] = [
        ("gated", "Waiting on you"), ("unsorted", "Unsorted"), ("working", "Working"),
        ("seen", "Seen"), ("sent", "Sent"), ("waiting", "No agent yet"),
        ("pulled", "Its session left"), ("blocked", "Cannot be sent"), ("draft", "Draft"),
    ]
    private static let kinds = ["task": "checklist", "note": "note.text", "ask": "questionmark.bubble",
                                "steer": "arrow.triangle.turn.up.right.diamond", "side": "arrow.triangle.branch"]

    static func rows(_ cards: [[String: Any]], now: Date) -> [CatalogEntry] {
        var live: [(Int, Double, CatalogEntry)] = [], answered: [CatalogEntry] = [], done: [CatalogEntry] = []
        for c in cards {
            let stage = (c["stage"] as? String) ?? (c["state"] as? String) ?? "?"
            let text = ((c["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ref = (c["ref"] as? Int).map { "FD-\($0)" } ?? ((c["id"] as? String).map { String($0.prefix(8)) } ?? "?")
            let updated = (c["updated"] as? Double) ?? (c["created"] as? Double) ?? 0
            let age = updated > 0 ? ageWords(now.timeIntervalSince1970 - updated) : nil
            // a card sent to a place is already named by that place
            let who = (c["routedTo"] as? String).flatMap { $0.hasPrefix("proj:") ? nil : $0 } ?? (c["session"] as? String)
            let project = c["project"] as? String
            var facts: [(String, String)] = [("Card", text.isEmpty ? "(empty)" : text)]
            if let project { facts.append(("Project", abbreviateHome(project))) }
            if let who { facts.append(("Agent", who)) }
            if let lane = c["lane"] as? String { facts.append(("Model", lane)) }
            facts.append(("Number", ref))
            let show = "desk show \(ref)"
            let place = project.map { ($0 as NSString).lastPathComponent }
            var e = CatalogEntry(name: title(text), id: ref, summary: text, details: facts,
                                 tag: [self.word(stage), place, who == place ? nil : who].compactMap { $0 }.joined(separator: " · "),
                                 actions: [copyButton("Copy", text, "Copy the card's text"),
                                           copyButton("Command", show, "Copy: \(show)")])
            e.when = age
            e.icon = kinds[(c["verb"] as? String) ?? ""] ?? "tray"
            switch stage {
            case "answered": answered.append(e)
            case "done", "closed", "expired": done.append(e)
            default: live.append((stages.firstIndex { $0.id == stage } ?? stages.count, -updated, e))
            }
        }
        var out = live.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
        if !answered.isEmpty { out.append(foldRow(answered, named: "\(answered.count) answered", tag: "still open on Frontdesk")) }
        if !done.isEmpty { out.append(foldRow(done, named: "\(done.count) done", tag: "")) }
        return out
    }

    static func word(_ stage: String) -> String { stages.first { $0.id == stage }?.word ?? stage.capitalized }

    /// A card's first line as a title: no list dash, heading marks, picture link or "[via …]" note, cut at a word.
    static func title(_ text: String) -> String {
        let first = text.split(separator: "\n").map(String.init).first { !$0.hasPrefix("![") } ?? (text.isEmpty ? "(empty card)" : "Picture")
        let bare = first.replacingOccurrences(of: #"^\s*(#+|[-*•])\s*|^\[via [^\]]+\]\s*"#, with: "", options: .regularExpression)
        // an address keeps its own case
        let word = bare.prefix { $0 != " " }
        return Catalog.clipped(word.contains("://") ? bare : bare.prefix(1).uppercased() + bare.dropFirst(), 62)
    }
}

// ── Between agents: claude-ipc questions still waiting for an answer ────────

enum IpcRecords {
    static var exe: String? {
        [NSHomeDirectory() + "/.local/bin/claude-ipc", "/opt/homebrew/bin/claude-ipc"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// One message as it was sent: who, when, and its words.
    struct Letter: Equatable {
        let from: String, sent: Date?, body: String
        var answers: [String] = []
    }
    /// The answer of `claude-ipc show --json`, or nil when it holds no message. A body the broker kept back is nil words.
    static func letter(_ text: String) -> Letter? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let m = o["message"] as? [String: Any],
              let body = m["body"] as? String, m["bodyHidden"] as? Bool != true else { return nil }
        let ids = (o["responses"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        return Letter(from: ipcName(m["fromAlias"] as? String ?? "?"), sent: (m["ts"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
                      body: body.trimmingCharacters(in: .whitespacesAndNewlines), answers: ids)
    }
    /// The message and the last few answers to it. Looking marks nothing as read: `show` only asks the broker's log,
    /// and `--operator` is its word for the owner reading mail between two agents.
    /// Empty when the broker no longer has the message, nil when it could not be asked.
    static func thread(_ id: String) -> [Letter]? {
        guard let exe else { return nil }
        func ask(_ id: String) -> ShellResult { Services.run(exe, ["show", id, "--operator", "--json"], timeout: 8) }
        let r = ask(id)
        guard let first = letter(r.out) else { return (r.out + r.err).contains("no message") ? [] : nil }
        return [first] + first.answers.suffix(3).compactMap { letter(ask($0).out) }
    }

    static func read() throws -> [CatalogEntry] {
        guard let exe else { throw CatalogError("claude-ipc is not installed") }
        let r = Services.run(exe, ["asks", "--all", "--json"], timeout: 8)
        guard r.ok else { throw CatalogError(r.failure ?? "claude-ipc did not answer") }
        guard let o = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
              let asks = o["asks"] as? [[String: Any]] else {
            throw CatalogError("claude-ipc answered with something that is not a list of asks")
        }
        return rows(asks)
    }

    /// Asks from the last day, newest first; older ones fold into one row per recipient.
    static func rows(_ asks: [[String: Any]]) -> [CatalogEntry] {
        var fresh: [(Double, CatalogEntry)] = [], old: [String: Int] = [:]
        for a in asks where ((a["ask_state"] as? String) ?? "open") == "open" {
            let from = ipcName((a["from_alias"] as? String) ?? "?"), to = ipcName((a["to_alias"] as? String) ?? "?")
            let age = (a["age_s"] as? Double) ?? Double((a["age_s"] as? Int) ?? 0)
            guard age < 86_400 else { old[to, default: 0] += 1; continue }
            let id = (a["corr_id"] as? String) ?? "?"
            let show = "claude-ipc show \(id)"
            let query = (a["kind"] as? String) == "query", project = a["project_cwd"] as? String
            var details: [(String, String)] = []
            if let project { details.append(("Project", abbreviateHome(project))) }
            details.append(("Message", id))
            fresh.append((age, CatalogEntry(name: "\(from) → \(to)", id: id, summary: "", details: details,
                                            tag: [query ? "Question" : "Request", project.map { ($0 as NSString).lastPathComponent }]
                                                .compactMap { $0 }.joined(separator: " · "),
                                            when: ageWords(age), icon: query ? "questionmark.bubble" : "arrow.right.circle",
                                            actions: [copyButton("Command", show, "Copy: \(show)")], message: id)))
        }
        let out = fresh.sorted { $0.0 < $1.0 }.map { $0.1 }
        guard !old.isEmpty else { return out }
        let total = old.values.reduce(0, +)
        let byRecipient = old.sorted { $0.value > $1.value }.map {
            CatalogEntry(name: $0.key, summary: "", tag: "\($0.value) unanswered")
        }
        return out + [foldRow(byRecipient, named: "\(total) older than a day", tag: "most went to sessions that have ended")]
    }
}

/// Fixed inputs for the Records readers: card order, the folds, the copy actions.
func probeRecords() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let now = Date(timeIntervalSince1970: 2_000_000)
    let cards: [[String: Any]] = [
        ["ref": 1, "text": "Draft idea\nmore", "stage": "draft", "updated": 1_999_000.0],
        ["ref": 2, "text": "Fix the build", "stage": "waiting", "routedTo": "sb", "updated": 1_990_000.0],
        ["ref": 3, "text": "Old thing", "stage": "answered", "updated": 1_000_000.0],
        ["ref": 4, "text": "- being built\nnow", "stage": "working", "updated": 1_980_000.0],
        ["ref": 5, "text": "Say yes", "stage": "gated", "updated": 1_000_000.0],
    ]
    let rows = FrontdeskRecords.rows(cards, now: now)
    check("what waits on the owner leads, then work under way, and only answers fold",
          rows.map(\.name) == ["Say yes", "Being built", "Fix the build", "Draft idea", "1 answered"],
          rows.map(\.name).joined(separator: ","))
    check("a card's row offers its text and its desk command to copy",
          rows.first?.actions.map(\.label) == ["Copy", "Command"]
          && rows.first?.actions.last.map { if case .copy(let s) = $0.kind { return s == "desk show FD-5" }; return false } == true)
    let asks: [[String: Any]] = [
        ["corr_id": "msg-a", "from_alias": "a", "to_alias": "b", "kind": "request", "age_s": 600, "ask_state": "open"],
        ["corr_id": "msg-a2", "from_alias": "a", "to_alias": "b", "kind": "request", "age_s": 610, "ask_state": "open"],
        ["corr_id": "msg-b", "from_alias": "a", "to_alias": "gone", "kind": "request", "age_s": 200_000, "ask_state": "open"],
        ["corr_id": "msg-c", "from_alias": "a", "to_alias": "gone", "kind": "request", "age_s": 300_000, "ask_state": "open"],
        ["corr_id": "msg-d", "from_alias": "a", "to_alias": "b", "kind": "request", "age_s": 60, "ask_state": "answered"],
    ]
    let ipc = IpcRecords.rows(asks)
    check("a fresh ask shows, an answered one does not, and old ones fold by recipient",
          ipc.map(\.name) == ["a → b", "a → b", "2 older than a day"] && ipc.last?.details.first?.0 == "gone",
          ipc.map(\.name).joined(separator: ","))
    let shown = IpcRecords.letter(#"{"message":{"fromAlias":"a","ts":600,"body":" Ready to merge? \n"},"responses":[{"id":"msg-r"}]}"#)
    check("an opened message gives its words, its sender and its answers",
          shown == .init(from: "a", sent: Date(timeIntervalSince1970: 600), body: "Ready to merge?", answers: ["msg-r"]) && ipc.first.map { Catalog.row($0, key: "x").message } == "msg-a")
    check("a message the broker keeps back is not shown as one", IpcRecords.letter(#"{"message":{"fromAlias":"a","body":"[hidden]","bodyHidden":true}}"#) == nil)
    check("two asks between the same two agents stay two rows",
          Set(ipc.map { Catalog.row($0, key: "Between agents").id }).count == ipc.count)
    return lines
}

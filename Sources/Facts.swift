// Facts.swift
// Reads the gcc's shared facts: small current values, such as how much of the week is used,
// that one reader keeps fresh for every tool. Switchboard only opens the finished files in
// ~/.claude/facts/now and never asks a source itself. The file's shape is documented in
// ~/.claude/features/facts.md.

import Foundation

/// One shared value and whether it can be relied on right now.
struct Fact: Equatable {
    enum State: Equatable {
        case good
        /// The source answered, and there is nothing to show (a plan with no 5-hour limit).
        case none(String)
        /// Never read, too old, or the last reads failed.
        case unknown(String)
    }
    let name: String
    let state: State
    let value: Double?
    let at: Date?
    let resetsAt: Date?
    /// Anything a source adds beside its value, such as tokens per model.
    let more: [String: Any]

    static func == (a: Fact, b: Fact) -> Bool {
        a.name == b.name && a.state == b.state && a.value == b.value && a.at == b.at && a.resetsAt == b.resetsAt
            && NSDictionary(dictionary: a.more).isEqual(to: b.more)
    }
    var isGood: Bool { state == .good }
    var pct: Int? { isGood ? value.map { Int($0.rounded()) } : nil }
}

enum Facts {
    /// SWITCHBOARD_FACTS_DIR points at a scratch folder, so checks and pictures never depend on the real readings.
    static var folder = ProcessInfo.processInfo.environment["SWITCHBOARD_FACTS_DIR"]
        ?? NSString(string: "~/.claude/facts/now").expandingTildeInPath
    /// The only file shape this reader knows.
    static let shape = 1

    static func read(_ name: String, now: Date = Date()) -> Fact {
        guard let d = FileManager.default.contents(atPath: folder + "/\(name).json"),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return Fact(name: name, state: .unknown("Nothing has read it yet"), value: nil, at: nil, resetsAt: nil, more: [:])
        }
        func date(_ k: String) -> Date? { (o[k] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } }
        let why = o["why"] as? String ?? ""
        var state: Fact.State
        switch o["state"] as? String {
        case _ where (o["shape"] as? Int) != shape: state = .unknown("It was written in a newer form")
        case "good": state = .good
        case "none": state = .none(why)
        default: state = .unknown(why)
        }
        if case .unknown = state {} else if now > (date("good_until") ?? .distantPast) { state = .unknown("Too old") }
        return Fact(name: name, state: state, value: (o["value"] as? NSNumber)?.doubleValue, at: date("at"),
                    resetsAt: date("resets_at"), more: o["more"] as? [String: Any] ?? [:])
    }

    /// Every good fact under a name, such as each model's own week under `claude.week`.
    static func under(_ prefix: String, now: Date = Date()) -> [Fact] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.filter { $0.hasPrefix(prefix + ".") }.sorted()
            .map { read($0, now: now) }.filter(\.isGood)
    }
}

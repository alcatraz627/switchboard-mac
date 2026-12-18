import Foundation

struct WhenDocument: Codable {
    var version = 1
    var revision = 0
    var rows: [Entry]
    var library: [WhenRule]?
    var readings: [String:WhenReading]?
    var previews: [[WhenSlice]]?
    var legacy_stamp: String?

    struct Entry: Codable {
        var id, target, about, words, base: String
        var scope = "global"
        var rules: [WhenRule]
        var snooze: WhenPause?
        init(_ lean:Lean) {
            id = lean.stored ?? UUID().uuidString
            about = lean.about
            words = lean.words
            let key = lean.id
            switch key {
            case "codex astra": target = "appetite.codex.astra"
            case "codex","gemini": target = "appetite."+key
            case "fable","opus","sonnet","haiku": target = "appetite.claude."+key
            default: target = "appetite.topic."+id
            }
            if let known = lean.target { target = known }
            let row = lean.plan
            base = row.base
            rules = row.rules
            snooze = row.snooze
        }
        var lean: Lean {
            var l = Lean(about:about,way:base)
            l.stored = id
            l.target = target
            l.words = words
            l.rules = rules
            l.pause = snooze
            return l
        }
    }
}

extension Lean {
    var plan: WhenRow {
        var row = WhenRow(base:way,rules:rules,snooze:pause)
        let term: WhenTerm
        switch when {
        case .always: return row
        case .above(let m,let p):
            let id = ["week":"claude.week","5h":"claude.five_hour","codex":"codex.week"][m] ?? m
            term = WhenTerm(meter:WhenMeter(id:id,gt:p,truncate:true))
        case .until(let date): term = WhenTerm(until:date)
        }
        row.base = "usual"
        row.rules = [WhenRule(id:stored ?? "legacy-"+id,enabled:true,value:way,when:WhenTerm(all:[term]))]
        return row
    }
    mutating func replace(_ plan:WhenRow) {
        way = plan.base
        rules = plan.rules
        pause = plan.rules.isEmpty ? nil : plan.snooze
        when = .always
    }
}

/// Read and commit a whole Board at a known revision. Adapters own the storage.
protocol WhenBoard: WhenEngine {
    func load() throws -> WhenDocument
    func save(_ document:WhenDocument) throws -> WhenDocument
}

/// Finished answers for rules, kept until the saved ones change. Rules being tried are asked about on a serial queue,
/// and `changed` runs when their answer is in.
final class WhenPreviews {
    private let queue = DispatchQueue(label:"when.preview",qos:.userInitiated)
    private var generation = 0
    private var results = [(String,WhenRow,[WhenSlice])]()
    private var pending = [(String,WhenRow)]()
    /// The latest rules asked about for each setting, read by the queue to pass over the ones a drag has left behind.
    private var newest = [String:WhenRow]()
    private let lock = NSLock()

    func reset(_ known:[(String,WhenRow,[WhenSlice])]) {
        generation += 1
        pending = []
        results = known
    }
    func preview(_ row:WhenRow,for key:String = "",at now:Date,changed:@escaping ()->Void,ask:@escaping ()->[WhenSlice]?) -> [WhenSlice] {
        if let value = results.first(where:{ $0.0 == key && $0.1 == row }) { return value.2 }
        // Appetite's topics share one key, and a drag keeps the rules it moves
        let line = key + row.rules.map(\.id).joined(separator:" ")
        lock.withLock { newest[line] = row }
        if !pending.contains(where:{ $0 == (key,row) }) {
            pending.append((key,row))
            let ticket = generation
            queue.async {
                let wanted = self.lock.withLock { self.newest[line] == row }
                let result = wanted ? ask() : nil
                DispatchQueue.main.async {
                    guard ticket == self.generation else { return }
                    guard wanted else { self.pending.removeAll { $0 == (key,row) }; return }
                    self.pending.removeAll { $0 == (key,row) }
                    let failure = WhenAnswer(value:row.base,reason:"Check conditions",stale:true)
                    self.results.append((key,row,result ?? [WhenSlice(start:now,end:now+604800,answer:failure)]))
                    if self.results.count > 96 { self.results.removeFirst() }
                    changed()
                }
            }
        }
        return [WhenSlice(start:now,end:now+604800,answer:WhenAnswer(value:row.base,reason:WhenAnswer.wait))]
    }
}

/// The panel draws completed answers. New drafts ask the same evaluator.
final class EngineBoard: WhenBoard {
    /// Why a save was turned down. `stale` when the saved rules moved on since they were read.
    struct Refusal: Error { let message: String; var stale = false }
    private let previews = WhenPreviews()
    var readings = [String:WhenReading]()
    private(set) var stamp: String?
    static func encode<T:Encodable>(_ input:T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(input)
    }
    static func request<T:Decodable>(_ verb:String,_ input:Data? = nil) throws -> T {
        let r = PolicyCLI.run(["when-board",verb],timeout:8,input:input)
        guard r.code == 0 else {
            let error = r.err.trimmingCharacters(in:.whitespacesAndNewlines)
            throw Refusal(message:[2,3,4].contains(r.code) && !error.isEmpty ? error : "When is unavailable. Check the engine.", stale:r.code == 3)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(T.self,from:Data(r.out.utf8))
    }
    var account: WhenSignedIn? { SettingRules.shared.account }
    var accounts: [WhenSignedIn] { SettingRules.shared.accounts }
    func load() throws -> WhenDocument { try Self.request("list") }
    func save(_ document:WhenDocument) throws -> WhenDocument { try Self.request("apply",Self.encode(document)) }
    func accept(_ doc:WhenDocument) {
        stamp = doc.legacy_stamp
        readings = doc.readings ?? [:]
        previews.reset(zip(doc.rows,doc.previews ?? []).map { ("",$0.lean.plan,$1) })
    }
    func preview(_ row:WhenRow,at now:Date) -> [WhenSlice] {
        previews.preview(row,at:now,changed:{ LeansStore.shared.objectWillChange.send() }) {
            var subject = Lean(about:"Preview")
            subject.replace(row)
            let data = try? Self.encode(WhenDocument.Entry(subject))
            return data.flatMap { try? Self.request("preview",$0) }
        }
    }
}

#if WHEN_FIXTURES
final class FixtureBoard: WhenBoard {
    let file: URL
    var readings: [String:WhenReading]
    var now: Date
    init(file:URL,readings:[String:WhenReading],now:Date) {
        self.file = file
        self.readings = readings
        self.now = now
    }
    func preview(_ row:WhenRow, at now:Date) -> [WhenSlice] {
        WhenPreview(readings:readings).preview(row,at:now)
    }
    func load() throws -> WhenDocument {
        guard FileManager.default.fileExists(atPath:file.path) else { return WhenDocument(rows:[]) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(WhenDocument.self,from:Data(contentsOf:file))
    }
    func save(_ document:WhenDocument) throws -> WhenDocument {
        let stored = try load()
        guard stored.revision == document.revision else { throw CocoaError(.fileWriteFileExists) }
        var next = document
        for i in next.rows.indices {
            var plan = next.rows[i].lean.plan
            plan.settle(at:now)
            next.rows[i].rules = plan.rules
        }
        next.revision += 1
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(next).write(to:file,options:.atomic)
        return try load()
    }
}
#endif

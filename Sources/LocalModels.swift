// LocalModels.swift
// The Local models page's live half: what lm is downloading, which models are warm, and what the model files
// take on disk. Everything comes from lm's own `--json` output and every control runs the lm verb of the
// same name, so the page and the terminal never disagree. The page reads while it is on screen and not otherwise.

import AppKit
import SwiftUI

// ── What lm says ────────────────────────────────────────────────────────────

/// One line of `lm download --json`.
struct LMDownload: Equatable {
    let name: String
    let status: String
    /// lm started it, as against another tool's pull.
    let ours: Bool
    let done: Int64
    let total: Int64
    let note: String
    /// Bytes a second, once lm has two readings to tell by.
    let speed: Double?

    var running: Bool { status == "running" }
    var fraction: Double? { total > 0 ? min(1, Double(done) / Double(total)) : nil }
}

/// One model Ollama holds in memory, from `lm warm status --json`.
struct LMWarm: Equatable {
    let name: String
    let bytes: Int64
    /// When it unloads; nil for a model kept until it is unloaded by hand.
    let until: Date?
}

/// One model file on disk, from `lm cache --json`.
struct LMDisk: Equatable {
    let name: String
    let bytes: Int64
    let inUse: Bool
    let usedBy: [String]
}

/// Where lm lives and how to ask it. A fixture folder (`SWITCHBOARD_LM_FIXTURE`) stands in for the verbs in a
/// headless picture, so states the Mac is not in can be drawn without being induced.
enum LM {
    static let bin = NSHomeDirectory() + "/Code/local-models/bin/lm"
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: bin) }
    static var fixture: String? { ProcessInfo.processInfo.environment["SWITCHBOARD_LM_FIXTURE"] }

    /// A verb's one JSON object, or the sentence for why there is none.
    static func json(_ args: [String], timeout: TimeInterval = 20) -> (value: [String: Any]?, error: String?) {
        if let dir = fixture {
            let file = "\(dir)/\(args.first ?? "").json"
            guard let data = FileManager.default.contents(atPath: file) else { return (nil, "no fixture for \(args.first ?? "")") }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any], nil)
        }
        let r = Services.run(bin, args, timeout: timeout)
        let parsed = (try? JSONSerialization.jsonObject(with: Data(r.out.utf8))) as? [String: Any]
        if let parsed, parsed["ok"] as? Bool != false { return (parsed, nil) }
        return (nil, say(parsed, r))
    }

    /// Runs a verb that changes something; nil when it worked, else what to tell the owner.
    static func act(_ args: [String], timeout: TimeInterval = 120) -> String? {
        if fixture != nil { return "This picture is a stand-in; nothing was run" }
        let r = Services.run(bin, args, timeout: timeout)
        let parsed = (try? JSONSerialization.jsonObject(with: Data(r.out.utf8))) as? [String: Any]
        if r.ok, parsed?["ok"] as? Bool != false {
            // A delete that left everything where it was says why in its notes; that is the answer, not a success.
            if parsed?["deleted"] as? Bool == false, let why = (parsed?["notes"] as? [String])?.first, !why.isEmpty { return why }
            return nil
        }
        return say(parsed, r)
    }

    /// lm's own sentence for a refusal: its remedy when it has one, else its message, else the last line it wrote.
    private static func say(_ parsed: [String: Any]?, _ r: ShellResult) -> String {
        for key in ["remedy", "message", "error"] {
            if let s = parsed?[key] as? String, !s.isEmpty { return plainErrorText(String(s.split(separator: "\n").first ?? "")) }
        }
        return r.failure ?? "lm gave no answer"
    }
}

// ── The store ───────────────────────────────────────────────────────────────

final class LocalModelsStore: ObservableObject {
    static let shared = LocalModelsStore()

    @Published private(set) var downloads: [LMDownload] = []
    @Published private(set) var resident: [LMWarm] = []
    @Published private(set) var installed: [String] = []
    /// nil until the first read; false when Ollama is not answering.
    @Published private(set) var serverUp: Bool?
    @Published private(set) var disk: [LMDisk] = []
    @Published private(set) var diskBytes: Int64 = 0
    @Published private(set) var diskUnused: Int64 = 0
    @Published private(set) var failure: String?
    @Published private(set) var loaded = false

    private var timer: Timer?
    private var busy = false
    private var lastRead = Date.distantPast

    /// Reading begins when the page appears and ends when it goes: a quick turn while a download runs, a slow one otherwise.
    func start() {
        guard timer == nil else { return }
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let quick = self.downloads.contains { $0.running }
            if quick || Date().timeIntervalSince(self.lastRead) >= 8 { self.read() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// A read now, off the main thread.
    func read() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let got = Self.fetch()
            DispatchQueue.main.async {
                self.apply(got)
                self.busy = false
            }
        }
    }

    /// A read now that waits, for a headless picture.
    func readSync() { apply(Self.fetch()) }

    private struct Got {
        var downloads: [LMDownload]?
        var warm: (up: Bool, resident: [LMWarm], installed: [String])?
        var disk: (bytes: Int64, unused: Int64, entries: [LMDisk])?
        var failure: String?
    }

    private static func fetch() -> Got {
        var g = Got()
        guard LM.installed || LM.fixture != nil else { g.failure = "lm is not installed on this Mac"; return g }
        let group = DispatchGroup()
        let lock = NSLock()
        func go(_ work: @escaping () -> Void) {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async { work(); group.leave() }
        }
        go {
            let r = LM.json(["download", "--json"])
            let rows = (r.value?["downloads"] as? [[String: Any]])?.compactMap(Self.download)
            lock.lock(); g.downloads = rows; if rows == nil { g.failure = r.error }; lock.unlock()
        }
        go {
            let r = LM.json(["warm", "status", "--json"])
            guard let v = r.value else { lock.lock(); g.failure = g.failure ?? r.error; lock.unlock(); return }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let res = (v["resident"] as? [[String: Any]] ?? []).map { m -> LMWarm in
                let until = (m["expires_at"] as? String).flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
                // Ollama reports a model kept for good as expiring in the year 2318.
                let forever = until.map { $0.timeIntervalSinceNow > 86400 * 365 } ?? true
                return LMWarm(name: m["name"] as? String ?? "?", bytes: (m["size"] as? NSNumber)?.int64Value ?? 0,
                              until: forever ? nil : until)
            }
            lock.lock(); g.warm = (v["server"] as? String == "up", res, v["installed"] as? [String] ?? []); lock.unlock()
        }
        go {
            let r = LM.json(["cache", "--json"])
            guard let v = r.value else { return }
            let entries = (v["entries"] as? [[String: Any]] ?? []).map {
                LMDisk(name: $0["name"] as? String ?? "?", bytes: ($0["bytes"] as? NSNumber)?.int64Value ?? 0,
                       inUse: $0["in_use"] as? Bool ?? false, usedBy: $0["used_by"] as? [String] ?? [])
            }
            lock.lock()
            g.disk = ((v["total_bytes"] as? NSNumber)?.int64Value ?? 0, (v["unused_bytes"] as? NSNumber)?.int64Value ?? 0, entries)
            lock.unlock()
        }
        group.wait()
        return g
    }

    private static func download(_ d: [String: Any]) -> LMDownload? {
        guard let name = d["name"] as? String, let status = d["status"] as? String else { return nil }
        return LMDownload(name: name, status: status, ours: d["ours"] as? Bool ?? false,
                          done: (d["done"] as? NSNumber)?.int64Value ?? 0, total: (d["total"] as? NSNumber)?.int64Value ?? 0,
                          note: d["note"] as? String ?? "", speed: (d["speed"] as? NSNumber)?.doubleValue)
    }

    /// Takes a read in, changing only what differs so a quiet page is not redrawn.
    private func apply(_ g: Got) {
        lastRead = Date()
        if let d = g.downloads, d != downloads { downloads = d }
        if let w = g.warm {
            if w.resident != resident { resident = w.resident }
            if w.installed != installed { installed = w.installed }
            if serverUp != w.up { serverUp = w.up }
        }
        if let d = g.disk {
            if d.entries != disk { disk = d.entries }
            if diskBytes != d.bytes { diskBytes = d.bytes }
            if diskUnused != d.unused { diskUnused = d.unused }
        }
        if failure != g.failure { failure = g.failure }
        if !loaded { loaded = true }
    }

    /// What a control does, then a read, so the page shows the result without waiting for the next turn.
    func act(_ args: [String]) -> String? {
        let err = LM.act(args)
        // lm takes a moment to see a stopped pull end, so the read waits for it
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.read() }
        return err
    }

    // ── Rows ────────────────────────────────────────────────────────────────

    static func size(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useMB, .useGB]
        f.includesUnit = true
        return f.string(fromByteCount: bytes)
    }

    /// Downloads that are not finished, each with the controls for its state.
    func downloadRows() -> [SystemRow] {
        var rows = downloads.filter { $0.status != "done" }.map { d -> SystemRow in
            let word: String, tint: NSColor?
            switch d.status {
            case "running": word = d.fraction.map { "\(Int($0 * 100))%" } ?? "Running"; tint = menuTeal
            case "paused": word = "Paused"; tint = menuYellow
            case "interrupted": word = "Cut off"; tint = menuYellow
            case "failed": word = "Failed"; tint = menuRed
            case "stopped": word = "Stopped"; tint = menuYellow
            case "unfinished": word = "Unfinished"; tint = menuYellow
            default: word = d.status.capitalized; tint = nil
            }
            var bits: [String] = []
            if d.fraction != nil { bits.append("\(Self.size(d.done)) of \(Self.size(d.total))") } else { bits.append("\(Self.size(d.done)) so far") }
            if d.running, let s = d.speed, s > 1 {
                bits.append("\(Self.size(Int64(s)))/s")
                if d.total > d.done { bits.append("\(countdownText(to: Date().addingTimeInterval(Double(d.total - d.done) / s), now: Date())) left") }
            }
            if d.running, !d.ours { bits.append("another tool's pull") }
            if !d.note.isEmpty, d.status != "running" { bits.append(d.note) }
            let leftovers = d.name == "ollama-unfinished"
            var r = SystemRow(label: leftovers ? "Ollama's unfinished files" : d.name, state: tint.map { .on($0) } ?? .off, note: bits.joined(separator: " · "),
                              tip: "Pause keeps what arrived. Cancel deletes it.")
            r.key = "lm-dl-" + d.name; r.labelIsName = !leftovers
            r.word = word
            r.icon = d.running ? "arrow.down.circle.fill" : "arrow.down.circle"
            r.progress = d.fraction
            r.progressHeld = !d.running
            r.buttonsShown = true
            let name = d.name
            if d.running {
                r.buttons = [
                    RowButton(label: "Pause", kind: .run({ [weak self] in self?.act(["download", "pause", name, "--json"]) }),
                              help: "Stop for now; keeps what arrived", icon: "pause.fill", doing: "pause \(name)"),
                    RowButton(label: "Cancel", kind: .run({ [weak self] in self?.act(["download", "stop", name, "--yes", "--json"]) }),
                              help: "Stop and delete what arrived", icon: "xmark", doing: "cancel \(name)",
                              confirm: "Cancel \(name) and delete what has arrived?"),
                ]
            } else {
                r.buttons = (leftovers ? [] : [
                    RowButton(label: "Resume", kind: .run({ [weak self] in self?.act(["download", "resume", name, "--json"]) }),
                              help: "Carry on from what arrived", icon: "play.fill", doing: "resume \(name)")]) + [
                    RowButton(label: "Discard", kind: .run({ [weak self] in self?.act(["download", "clear", name, "--yes", "--json"]) }),
                              help: "Delete what arrived", icon: "trash", doing: "discard \(name)",
                              confirm: "Delete what has arrived of \(name)?"),
                ]
            }
            return r
        }
        if rows.isEmpty {
            var none = SystemRow(label: "Nothing downloading", state: .off, note: "")
            none.key = "lm-dl-none"; none.showsBadge = false; none.icon = "arrow.down.circle"
            rows.append(none)
        }
        var get = SystemRow(label: "Get a model", state: .off, note: "Ollama tag or org/repo",
                            tip: "Starts a download in the background")
        get.key = "lm-dl-get"; get.showsBadge = false; get.icon = "plus.circle"
        get.buttons = [RowButton(label: "Download", kind: .ask(placeholder: "qwen3.8:27b or org/repo", { [weak self] name in
            let n = name.trimmingCharacters(in: .whitespaces)
            return n.isEmpty ? "Type a model name first" : self?.act(["download", "start", n, "--json"])
        }), help: "Start downloading a model", icon: "plus.circle", words: true, doing: "start the download")]
        rows.append(get)
        return rows
    }

    /// The signal on the Downloads plate: a failed one stops, a held one cautions, a moving one is clear.
    var downloadLamp: Aspect? {
        let open = downloads.filter { $0.status != "done" }
        if open.contains(where: { $0.status == "failed" }) { return .stop }
        if open.contains(where: { !$0.running }) { return .caution }
        return open.isEmpty ? nil : .clear
    }

    /// Models in memory, each with how long it stays and how to change that.
    /// `said` when the server's own row above already tells that nothing is loaded.
    func warmRows(said: Bool = false) -> [SystemRow] {
        var rows: [SystemRow] = resident.map { m in
            let name = m.name
            var r = SystemRow(label: name, state: .on(menuTeal),
                              note: Self.size(m.bytes) + " · " + (m.until.map { "unloads in \(countdownText(to: $0, now: Date()))" } ?? "stays loaded"),
                              tip: "Held in memory by Ollama")
            r.key = "lm-warm-" + name; r.labelIsName = true; r.word = "Warm"; r.icon = "memorychip"; r.buttonsShown = true
            r.buttons = [
                RowButton(label: "Keep", kind: .menu([("15 minutes", "15m"), ("1 hour", "1h"), ("4 hours", "4h"), ("Until I unload it", "forever")].map { t in
                    (title: t.0, run: { [weak self] in self?.act(["warm", "on", name, t.1, "--json"]) })
                }), help: "Choose how long it stays loaded", icon: "timer", doing: "keep \(name) loaded"),
                RowButton(label: "Unload", kind: .run({ [weak self] in self?.act(["warm", "off", name]) }),
                          help: "Free its memory now", icon: "eject", doing: "unload \(name)"),
            ]
            return r
        }
        if rows.isEmpty, !said {
            var none = SystemRow(label: "Nothing loaded", state: .off, note: serverUp == false ? "Ollama is off" : "")
            none.key = "lm-warm-none"; none.showsBadge = false; none.icon = "memorychip"
            rows.append(none)
        }
        let cold = installed.filter { name in !resident.contains { $0.name == name } }
        if !cold.isEmpty {
            var load = SystemRow(label: "Load a model", state: .off, note: "kept for an hour", tip: "Loads an installed model now")
            load.key = "lm-warm-load"; load.showsBadge = false; load.icon = "arrow.down.circle"
            load.buttons = [RowButton(label: "Load", kind: .menu(cold.map { name in
                (title: name, run: { [weak self] in self?.act(["warm", "on", name, "1h", "--json"]) })
            }), help: "Pick a model to load", icon: "arrow.down.circle", doing: "load the model")]
            rows.append(load)
        }
        return rows
    }

    /// What the model files take, unused ones first; only an unused one can be deleted from here.
    func diskRows() -> [SystemRow] {
        let order = disk.sorted { ($0.inUse ? 1 : 0, -$0.bytes) < ($1.inUse ? 1 : 0, -$1.bytes) }
        return order.map { e in
            let name = e.name
            var r = SystemRow(label: name, state: e.inUse ? .off : .on(menuYellow),
                              note: Self.size(e.bytes) + (e.inUse ? " · " + e.usedBy.joined(separator: ", ") : ""),
                              tip: e.inUse ? "Used by lm" : "Nothing uses it")
            r.key = "lm-disk-" + name; r.labelIsName = true; r.icon = "internaldrive"
            r.showsBadge = !e.inUse
            r.word = e.inUse ? nil : "Unused"
            if !e.inUse {
                r.buttons = [RowButton(label: "Delete", kind: .run({ [weak self] in self?.act(["cache", "clear", name, "--yes", "--json"]) }),
                                       help: "Delete it from this Mac", icon: "trash", doing: "delete \(name)",
                                       confirm: "Delete \(name)? This frees \(Self.size(e.bytes)) and cannot be undone.")]
            }
            return r
        }
    }
}

// ── The page's sections ─────────────────────────────────────────────────────

/// Everything about the models themselves in one section: what agents may run, then a card each for what is loaded,
/// what is arriving and what is on disk. Each card says what it is on its own first line.
struct LocalModelsLive: View {
    @ObservedObject var store: PolicyStore
    var settings: [PolicyItem] = []
    /// The server that holds them, from the Mac's own list.
    var server: [SystemRow] = []
    @ObservedObject private var lm = LocalModelsStore.shared
    @Environment(\.look) private var look
    @State private var allDisk = false
    /// In-use files shown before "Show all": the unused ones always show, they are what can be acted on.
    private static let fewInUse = 4

    var body: some View {
        KitFoldSection(title: "Models", icon: "cpu", lamp: lm.downloadLamp ?? (settings.contains { !$0.isDefault } ? .changed : nil)) {
            if !settings.isEmpty {
                Card { KitRows(items: settings) { RuledRow(item: $0, policy: store, mark: Names.policyMark($0.key)) } }
            }
            if let why = lm.failure, !lm.loaded || (lm.downloads.isEmpty && lm.resident.isEmpty && lm.disk.isEmpty) {
                ReadingStatus(state: .failed(why), retry: { lm.read() }).padding(.horizontal, 4)
                if !server.isEmpty { part("Loaded", icon: "memorychip", rows: server, words: nil) }
            } else if !lm.loaded {
                ReadingStatus(state: .loading).padding(.horizontal, 4)
                if !server.isEmpty { part("Loaded", icon: "memorychip", rows: server, words: nil) }
            } else {
                part("Loaded", icon: "memorychip", rows: serverAlone + lm.warmRows(said: !server.isEmpty),
                     words: lm.resident.isEmpty ? nil : LocalModelsStore.size(lm.resident.reduce(0) { $0 + $1.bytes }))
                let running = lm.downloads.filter(\.running).count
                part("Downloads", icon: "arrow.down.circle", rows: lm.downloadRows(), words: running > 0 ? "\(running) running" : nil)
                if !lm.disk.isEmpty {
                    let rows = lm.diskRows()
                    let few = lm.disk.filter { !$0.inUse }.count + Self.fewInUse
                    part("On disk", icon: "internaldrive", rows: allDisk ? rows : Array(rows.prefix(few)),
                         words: LocalModelsStore.size(lm.diskBytes) + (lm.diskUnused > 0 ? " · \(LocalModelsStore.size(lm.diskUnused)) unused" : ""),
                         more: rows.count > few ? (allDisk ? "Show fewer" : "Show all \(rows.count)", { withAnimation(Motion.slow) { allDisk.toggle() } }) : nil)
                }
            }
        }
        .onAppear { if LM.fixture == nil { lm.start() } }
        .onDisappear { lm.stop() }
    }

    /// The server's row without the models listed right under it.
    private var serverAlone: [SystemRow] {
        guard !lm.resident.isEmpty else { return server }
        return server.map { s in var r = s; r.children = s.children.filter { !($0.key ?? "").hasPrefix("model-") }; return r }
    }

    private func part(_ title: String, icon: String, rows: [SystemRow], words: String?,
                      more: (label: String, toggle: () -> Void)? = nil) -> some View {
        Card {
            let columns = SystemRowView.Columns(rows)
            VStack(spacing: 0) {
                HStack(spacing: PT.gapS) {
                    Image(systemName: icon).font(.sbIcon(10)).foregroundStyle(look.faint.color).frame(width: si(14))
                    Text(title).font(PT.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let words { Text(words).font(PT.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, KitCol.lead).frame(height: sc(26)).background(.primary.opacity(0.03))
                KitRule()
                KitRows(items: rows) { SystemRowView(row: $0, store: store, columns: columns).equatable() }
                if let more {
                    KitRule()
                    Button(more.label, action: more.toggle).buttonStyle(.borderless).font(PT.caption).frame(height: sc(26))
                }
            }
        }
        .padding(.top, PT.gapXS)
    }
}

// Sessions.swift
// The Sessions hover page: every Claude Code session open on this Mac at a
// glance, grouped by who has the next move (you, Claude, or nobody), with the
// one that has waited longest on top. Rows open the transcript in the hub and
// carry three small actions: focus the terminal, copy the path, copy the ipc id.
//
// The list comes from claude-instances' scanner run here directly, not from the
// hub, so it keeps working when the hub is down. The fields it reads are the
// contract in claude-instances/docs/contract.md, checked by --probe-sessions.

import AppKit
import SwiftUI

/// Who has the next move in a session. The scanner decides; every surface uses its word.
enum Attention: String {
    case needsYou = "needs_you", working, idle

    /// The signal aspect its lamp shows: waiting on you is caution, working is clear, idle is idle.
    var aspect: Aspect {
        switch self {
        case .needsYou: return .caution
        case .working: return .clear
        case .idle: return .idle
        }
    }
}

/// One open Claude Code session, as the card shows it.
struct LiveSession: Identifiable, Equatable {
    let id: String
    let pid: Int
    let name: String
    let cwd: String
    let cwdShort: String
    let attention: Attention
    /// When the session last changed between working and waiting.
    let since: Date?
    /// What it is doing now, in a word or two ("Bash", "Thinking").
    let doing: String
    /// The closing paragraph of Claude's last reply.
    let lastReply: String
    let lastPrompt: String
    let model: String
    var branch: String
    let ctxLeft: Int?
    let costUSD: Double?
    let tokens: Int
    let memoryMB: Int?
    let focusFile: String
    let ipcAlias: String
    /// It runs with no terminal of its own, so there is no tab to go to.
    let background: Bool

    var title: String { name.isEmpty ? (cwd as NSString).lastPathComponent : name }
}

/// Reads the scanner's output and puts sessions in the order the card shows them.
enum SessionScan {
    /// Every field the card reads from a live row: the contract with claude-instances.
    static let usedFields = ["session_id", "pid", "name", "cwd", "cwd_short", "attention", "status_since",
                             "session_state", "last_reply", "last_prompt", "model", "git_branch",
                             "cost_usd", "input_tokens", "output_tokens", "statusline", "ipc"]
    static let usedStatuslineFields = ["ctx_remaining", "rss_mb", "focus_file"]

    /// The used fields a scan's live rows lack, so a renamed field fails loudly instead of rendering blank.
    static func missingFields(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ["(not JSON)"] }
        guard let live = root["live"] as? [[String: Any]] else { return ["live"] }
        var missing = Set<String>()
        for row in live {
            for f in usedFields where row.index(forKey: f) == nil { missing.insert(f) }
            if let sl = row["statusline"] as? [String: Any] {
                for f in usedStatuslineFields where sl.index(forKey: f) == nil { missing.insert("statusline." + f) }
            }
        }
        return missing.sorted()
    }

    static func parse(_ data: Data) -> [LiveSession]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let live = root["live"] as? [[String: Any]] else { return nil }
        return live.compactMap(session)
    }

    private static func session(_ r: [String: Any]) -> LiveSession? {
        guard let sid = r["session_id"] as? String, !sid.isEmpty else { return nil }
        let sl = r["statusline"] as? [String: Any] ?? [:]
        let st = r["session_state"] as? [String: Any] ?? [:]
        let ipc = r["ipc"] as? [String: Any]
        func str(_ d: [String: Any], _ k: String) -> String { d[k] as? String ?? "" }
        func int(_ v: Any?) -> Int? { (v as? Int) ?? (v as? String).flatMap { Int($0) } ?? (v as? Double).map { Int($0) } }
        return LiveSession(
            id: sid, pid: int(r["pid"]) ?? 0, name: str(r, "name"), cwd: str(r, "cwd"), cwdShort: str(r, "cwd_short"),
            attention: Attention(rawValue: str(r, "attention")) ?? .working,
            since: ISO8601DateFormatter().date(from: str(r, "status_since")),
            doing: doingWord(state: str(st, "state"), detail: str(st, "detail")),
            lastReply: str(r, "last_reply"), lastPrompt: str(r, "last_prompt"),
            model: str(r, "model"), branch: str(r, "git_branch"),
            ctxLeft: int(sl["ctx_remaining"]), costUSD: r["cost_usd"] as? Double,
            tokens: (int(r["input_tokens"]) ?? 0) + (int(r["output_tokens"]) ?? 0),
            memoryMB: int(sl["rss_mb"]), focusFile: str(sl, "focus_file"),
            ipcAlias: ipc.map { str($0, "alias") } ?? "",
            background: int(r["pid"]).flatMap { SessionCount.hasTerminal(Int32($0)) } == false)
    }

    /// "Bash: git status" reads as "Bash"; the tail guesses read as verbs.
    static func doingWord(state: String, detail: String) -> String {
        switch state {
        case "tool_use": return detail.split(separator: ":").first.map(String.init) ?? "Tool"
        case "thinking": return "Thinking"
        case "responding": return "Writing"
        default: return "Working"
        }
    }

    /// Needs you first, longest wait on top; then working, longest running first; then idle, most recent first.
    static func ordered(_ s: [LiveSession]) -> [LiveSession] {
        let rank: [Attention: Int] = [.needsYou: 0, .working: 1, .idle: 2]
        return s.sorted { a, b in
            if a.attention != b.attention { return rank[a.attention]! < rank[b.attention]! }
            let ta = a.since ?? .distantFuture, tb = b.since ?? .distantFuture
            if ta != tb { return a.attention == .idle ? ta > tb : ta < tb }
            return a.title < b.title
        }
    }

    /// The session the hero card shows: the one that has waited on you longest, if any.
    static func hero(_ ordered: [LiveSession]) -> LiveSession? { ordered.first { $0.attention == .needsYou } }

    /// Claude's words with their bold, code and links drawn, and list and heading marks taken off.
    static func marked(_ s: String) -> AttributedString {
        let plain = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let l = line.drop { $0 == " " }
            if l.hasPrefix("#") { return String(l.drop { $0 == "#" || $0 == " " }) }
            return l.hasPrefix("- ") || l.hasPrefix("* ") ? "\u{2022} " + l.dropFirst(2) : String(line)
        }.joined(separator: "\n")
        return (try? AttributedString(markdown: plain, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    /// A short age: "now", "20m", "3h", "2d".
    static func age(since d: Date?, now: Date) -> String {
        guard let d else { return "" }
        let s = Int(now.timeIntervalSince(d))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h" }
        return "\(s / 86400)d"
    }
}

/// How many Claude sessions are open, for the number in the menu bar.
///
/// Claude Code keeps one small file per running session, so this reads those and asks the
/// system whether each process is still the one that wrote it. No scanner runs.
enum SessionCount {
    static var folder: String { AppPaths.home + "/.claude/sessions" }

    static func live(in dir: String = folder, startOf: (Int32) -> Date? = processStart) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return names.filter { name in
            guard name.hasSuffix(".json"), let pid = Int32(name.dropLast(5)),
                  let d = FileManager.default.contents(atPath: dir + "/" + name),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  o["kind"] as? String == "interactive", let began = startOf(pid) else { return false }
            return matches(o["procStart"] as? String, began)
        }.count
    }

    /// A process id is reused after its owner exits, so the start time has to agree as well.
    /// The file's clock has been UTC while the system's is local, so either reading counts.
    static func matches(_ text: String?, _ began: Date) -> Bool {
        guard let text else { return false }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        let one = text.split(separator: " ").joined(separator: " ")
        return [TimeZone(identifier: "UTC"), .current].contains { zone in
            f.timeZone = zone
            return f.date(from: one).map { abs($0.timeIntervalSince(began)) <= 2 } ?? false
        }
    }

    private static func process(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    /// Whether a process is attached to a terminal; nil when it is not running.
    static func hasTerminal(_ pid: Int32) -> Bool? { process(pid).map { $0.kp_eproc.e_tdev != -1 } }

    static func processStart(_ pid: Int32) -> Date? {
        guard let info = process(pid) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.kp_proc.p_starttime.tv_sec))
    }
}

/// Keeps the session list fresh: every 3 s while the card shows it and every 15 s while a
/// pinned desk panel does. A scan costs about 0.8 s of CPU, so with neither open none runs;
/// the menu bar's number comes from `SessionCount`, read every 30 s.
final class SessionsStore: ObservableObject {
    static let shared = SessionsStore()
    @Published private(set) var sessions: [LiveSession] = []
    /// Open sessions, for the menu bar; kept without a scan.
    @Published private(set) var openCount = 0
    @Published private(set) var lastScan: Date?
    @Published private(set) var failure: String?
    @Published private(set) var loaded = false
    /// The card is open on the Sessions page.
    var watching = false { didSet { if watching && !oldValue { refresh() } } }
    /// How many pinned desk panels show the list right now.
    var deskShowing = 0
    private var timer: Timer?
    private var busy = false
    /// The quick scan leaves the branch out; the last branch seen is kept until a full scan says otherwise.
    private var branches: [String: String] = [:]
    private var lastFull = Date.distantPast
    private var lastCount = Date.distantPast

    func start() {
        guard timer == nil else { return }
        recount()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.watching { self.refresh() } else if self.deskShowing > 0 { self.refreshIfOlder(than: 15) }
            if self.lastCount.timeIntervalSinceNow < -30 { self.recount() }
        }
        timer?.tolerance = 1
    }

    private func recount() {
        lastCount = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let n = SessionCount.live()
            DispatchQueue.main.async { if let self, self.openCount != n { self.openCount = n } }
        }
    }

    /// Scans only when the list in hand is too old for a screen that is about to show it.
    func refreshIfOlder(than age: TimeInterval) {
        if (lastScan?.timeIntervalSinceNow ?? -.infinity) < -age { refresh() }
    }

    func refresh() {
        guard !busy else { return }
        guard let script = Integrations.scanScript else {
            failure = "The session scanner (claude-instances) is not installed"; loaded = true; return
        }
        busy = true
        let full = watching && Date().timeIntervalSince(lastFull) > 60
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let r = Services.run("/bin/bash", full ? [script] : [script, "--quick"], timeout: full ? 15 : 8)
            let parsed = r.ok ? SessionScan.parse(Data(r.out.utf8)) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.loaded = true
                guard var list = parsed else {
                    self.failure = r.ok ? "The session scanner gave output this card cannot read" : (r.failure ?? "The session scanner failed")
                    return
                }
                if full { self.lastFull = Date() }
                for i in list.indices {
                    if !list[i].branch.isEmpty { self.branches[list[i].id] = list[i].branch }
                    else if let b = self.branches[list[i].id] { list[i].branch = b }
                }
                self.failure = nil
                self.lastScan = Date()
                let ordered = SessionScan.ordered(list)
                if ordered != self.sessions { self.sessions = ordered }
            }
        }
    }

    /// Fills the list from scan output already in hand, for snapshots.
    func show(_ data: Data) {
        loaded = true
        guard let list = SessionScan.parse(data) else { failure = "The session scanner gave output this card cannot read"; return }
        lastScan = Date()
        sessions = SessionScan.ordered(list)
    }

    var counts: (needsYou: Int, working: Int, idle: Int) {
        (sessions.filter { $0.attention == .needsYou }.count,
         sessions.filter { $0.attention == .working }.count,
         sessions.filter { $0.attention == .idle }.count)
    }
}

/// The three things a session row can do besides open its transcript.
enum SessionActions {
    /// Brings the session's own Ghostty tab forward. Tabs carry the session's name in their title; one that does not is
    /// found by its folder, when a single titled tab is in it. Nothing is opened or started: with no such tab, `done(false)`.
    static func focusTerminal(_ s: LiveSession, done: @escaping (Bool) -> Void = { _ in }) {
        func quoted(_ t: String) -> String { t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let name = quoted(s.title), folder = quoted(s.cwd)
        let script = """
        if application "Ghostty" is running then
            tell application "Ghostty"
                set hits to every terminal whose name contains " \(name) " or name ends with " \(name)"
                if (count of hits) is 0 then set hits to every terminal whose working directory is "\(folder)" and name does not start with "/" and name does not start with "~"
                if (count of hits) is 1 then
                    focus item 1 of hits
                    activate
                    return true
                end if
            end tell
        end if
        return false
        """
        DispatchQueue.global(qos: .userInitiated).async {
            var err: NSDictionary?
            let found = NSAppleScript(source: script)?.executeAndReturnError(&err).booleanValue ?? false
            if let err { dlog("focus terminal failed: \(err[NSAppleScript.errorMessage] ?? err)") }
            DispatchQueue.main.async { done(found) }
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Opens the transcript in its own window, starting the hub first when it is off.
    static func openTranscript(_ s: LiveSession, done: @escaping (String?) -> Void = { _ in }) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let err = Integrations.startHubIfDown() { DispatchQueue.main.async { done(err) }; return }
            DispatchQueue.main.async { TranscriptWindow.show(sessionID: s.id, title: s.title); done(nil) }
        }
    }

    /// Opens the hub's board in Switchboard's own window, or in the browser
    /// (`inBrowser`, a middle click), starting the hub first when it is off.
    static func openHub(inBrowser: Bool = false, done: @escaping (String?) -> Void = { _ in }) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let err = Integrations.startHubIfDown() { DispatchQueue.main.async { done(err) }; return }
            DispatchQueue.main.async {
                if inBrowser { if let u = URL(string: "http://127.0.0.1:5400/") { NSWorkspace.shared.open(u) } }
                else { TranscriptWindow.showBoard() }
                done(nil)
            }
        }
    }

    /// A session's transcript in the browser, for a middle click on its row.
    static func openTranscriptInBrowser(_ s: LiveSession, done: @escaping (String?) -> Void = { _ in }) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let err = Integrations.startHubIfDown() { DispatchQueue.main.async { done(err) }; return }
            DispatchQueue.main.async {
                if let u = TranscriptWindow.url(for: s.id) { NSWorkspace.shared.open(u) }
                done(nil)
            }
        }
    }
}

// ── The page ────────────────────────────────────────────────────────────────

/// The Sessions page of the hover card: a sum line, the session that has waited longest as a
/// bubble, every other session as a line of a board under its group's plate.
/// The hub is the card foot's Hub row; a desk panel has no foot, so it carries its own.
struct SessionsPage: View {
    @ObservedObject var store: SessionsStore
    @Environment(\.cardSpace) private var cardSpace
    @Environment(\.look) private var look
    @State private var opening: String?
    @State private var failed: String?

    var body: some View {
        let list = store.sessions
        let hero = SessionScan.hero(list)
        let rest = list.filter { $0.id != hero?.id }
        VStack(alignment: .leading, spacing: sc(6)) {
            if !store.loaded {
                ReadingStatus(state: .loading)
            } else if let f = store.failure, list.isEmpty {
                Text(f).font(.sb(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Try again") { store.refresh() }.sbControlSize(.small)
            } else if list.isEmpty {
                Text("No Claude sessions are open").font(.sb(11.5)).foregroundStyle(.secondary)
            } else {
                sumLine(list)
                if let h = hero {
                    HeroCard(session: h) { open(h) }
                        .onMiddleClick("shero-" + h.id, space: cardSpace) { openInBrowser(h) }
                }
                ForEach([Attention.needsYou, .working, .idle], id: \.self) { a in
                    let group = rest.filter { $0.attention == a }
                    if !group.isEmpty {
                        KitFoldSection(title: groupTitle(a), count: group.count) {
                            KitCard(board: true) {
                                VStack(spacing: 0) {
                                    ForEach(Array(group.enumerated()), id: \.element.id) { i, s in
                                        if i > 0 { KitRule() }
                                        SessionRow(session: s, busy: opening == s.id) { open(s) }
                                            .onMiddleClick("srow-" + s.id, space: cardSpace) { openInBrowser(s) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if let f = failed {
                Text(f).font(.sb(10.5)).foregroundStyle(look.word(.stop).color).fixedSize(horizontal: false, vertical: true)
            }
            // the hover card's footer carries Hub under every page; a desk panel has no footer
            if cardSpace != ScrollTargets.cardSpace {
                KitRule()
                HStack {
                    Button {
                        failed = nil
                        SessionActions.openHub { failed = $0 }
                    } label: { Label("Hub", systemImage: "rectangle.grid.2x2") }
                        .buttonStyle(.borderless).font(.sb(11.5))
                        .help("Every session, past ones too; middle-click for browser")
                        .onMiddleClick("shub", space: cardSpace) { failed = nil; SessionActions.openHub(inBrowser: true) { failed = $0 } }
                    Spacer()
                }
            }
        }
        // the hover card reads every 3 s while open; a desk panel stays up, so it keeps a calmer 15 s pace
        .onAppear { if cardSpace == ScrollTargets.cardSpace { store.watching = true } else { store.deskShowing += 1 } }
        .onDisappear { if cardSpace == ScrollTargets.cardSpace { store.watching = false } else { store.deskShowing = max(0, store.deskShowing - 1) } }
    }

    private func groupTitle(_ a: Attention) -> String {
        switch a { case .needsYou: return "Needs you"; case .working: return "Working"; case .idle: return "Idle" }
    }

    private func openInBrowser(_ s: LiveSession) {
        failed = nil
        SessionActions.openTranscriptInBrowser(s) { failed = $0 }
    }

    private func open(_ s: LiveSession) {
        opening = s.id; failed = nil
        SessionActions.openTranscript(s) { err in opening = nil; failed = err }
    }

    /// "1 needs you, 1 working, 2 idle", each behind its lamp, then what the open sessions have cost
    /// and the scan's age in light grey. Only the age redraws as time passes.
    private func sumLine(_ list: [LiveSession]) -> some View {
        let c = store.counts
        let spend = list.compactMap(\.costUSD).reduce(0, +)
        func item(_ a: Aspect, _ n: Int, _ words: String) -> some View {
            HStack(spacing: 5) {
                KitLamp(aspect: a)
                Text("\(n)").fontWeight(.semibold).monospacedDigit()
                Text(words).foregroundStyle(.secondary)
            }
            .lineLimit(1).fixedSize()
        }
        return HStack(spacing: sc(10)) {
            if c.needsYou > 0 { item(.caution, c.needsYou, c.needsYou == 1 ? "needs you" : "need you") }
            if c.working > 0 { item(.clear, c.working, "working") }
            if c.idle > 0 { item(.idle, c.idle, "idle") }
            Spacer(minLength: 4)
            Text(String(format: "$%.0f", spend)).fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize()
                .help("Open sessions have cost $\(String(format: "%.2f", spend))")
            if let t = store.lastScan {
                LiveClock(every: 1) { now in
                    Text(SessionScan.age(since: t, now: now) == "now" ? "\(max(0, Int(now.timeIntervalSince(t))))s ago" : SessionScan.age(since: t, now: now) + " ago")
                        .foregroundStyle(look.faint.color).lineLimit(1).fixedSize()
                }
                .help("When the list was last read")
            }
        }
        .font(.sb(11.5)).frame(minHeight: sc(24)).padding(.horizontal, 2)
    }
}

/// The three icon buttons every session carries, drawn at rest wherever the session is.
struct SessionIcons: View {
    let session: LiveSession
    @State private var copied: String?
    @State private var lost = false

    private func flash(_ name: String, lost: Bool = false) {
        copied = name; self.lost = lost
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copied == name { copied = nil } }
    }

    /// The room the three icons take, for a row that reserves it as its slot.
    static var width: CGFloat { si(14) * 3 + 6 * 2 + 4 }

    var body: some View {
        HStack(spacing: 6) {
            if session.background {
                Text("bg").font(.sb(9, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: si(16), height: si(13)).background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.12)))
                    .frame(width: si(14)).help("Runs in the background, with no tab")
            } else {
                icon("terminal", "Go to its Ghostty tab") { SessionActions.focusTerminal(session) { if !$0 { flash("terminal", lost: true) } } }
            }
            icon("folder", "Copy its folder: \(session.cwd)") { SessionActions.copy(session.cwd) }
            icon("at", session.ipcAlias.isEmpty ? "No ipc id: the session is not registered with claude-ipc"
                                                 : "Copy its ipc id: \(session.ipcAlias)") { SessionActions.copy(session.ipcAlias) }
                .disabled(session.ipcAlias.isEmpty)
        }
    }

    private func icon(_ name: String, _ help: String, act: @escaping () -> Void) -> some View {
        Button {
            act()
            if name != "terminal" { flash(name) }
        } label: {
            Image(systemName: copied == name ? (lost ? "xmark" : "checkmark") : name).font(.sbIcon(10.5, weight: .medium))
                .frame(width: si(14))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(copied == name ? (lost ? Look.signal.aspect.stop : Look.signal.aspect.clear).color : .secondary)
        .help(copied == name ? (lost ? "No open tab found" : "Copied") : help)
    }
}

/// The session that has waited longest, as a bubble: its name, how long, and Claude's last words.
struct HeroCard: View {
    let session: LiveSession
    let open: () -> Void
    @Environment(\.look) private var look

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.radius.card)
        let caution = look.aspect.caution.color
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: sc(7)) {
                KitLamp(aspect: .caution)
                Text(session.title).font(.sb(12, weight: .semibold)).lineLimit(1)
                LiveClock(every: 15) { now in
                    Text("waiting \(SessionScan.age(since: session.since, now: now))")
                        .font(.sb(11.5)).foregroundStyle(look.word(.caution).color).lineLimit(1).fixedSize()
                }
                Spacer(minLength: 4)
                SessionIcons(session: session)
            }
            Text(session.lastReply.isEmpty ? "Claude finished its turn." : SessionScan.marked(session.lastReply))
                .font(.sb(12)).foregroundStyle(.secondary).lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: open) { Label("Open transcript", systemImage: "text.bubble") }
                .sbControlSize(.small)
                .help("Read the whole session in the hub")
        }
        .padding(.horizontal, sc(10)).padding(.vertical, sc(8))
        .background(shape.fill(look.boardFill.color).overlay(shape.fill(caution.opacity(0.09))))
        .overlay(shape.strokeBorder(caution.opacity(0.55)))
        .help(SessionRow.detail(session) + (session.lastReply.isEmpty ? "" : "\n\n" + session.lastReply))
    }
}

/// One session as a line of the board: lamp, name, what it is doing in grey, for how long,
/// context left, and the three icons, always drawn. A click opens the transcript.
struct SessionRow: View {
    let session: LiveSession
    var busy = false
    let open: () -> Void
    @Environment(\.look) private var look

    var body: some View {
        // a Button inside the row, not a tap gesture: the card is not the key window, and only buttons take that first click
        KitBoardRow(lamp: session.attention.aspect, name: session.title, small: stateWord, slot: { SessionIcons(session: session) })
            .stateView(HStack(spacing: sc(6)) {
                if busy { ProgressView().sbControlSize(.mini) }
                LiveClock(every: 15) { now in
                    Text(SessionScan.age(since: session.since, now: now))
                        .font(PT.label.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
                if let c = session.ctxLeft { ctxBar(c) }
            })
            .onTap(open)
            // a working session looks alive; waiting is not activity, so needs-you stays still
            .pulsing(session.attention == .working)
            .slotShown().slotWidth(SessionIcons.width)
            .rowHelp(Self.detail(session))
    }

    private var stateWord: String {
        switch session.attention {
        case .needsYou: return "your turn"
        case .working: return session.doing
        case .idle: return "idle"
        }
    }

    private func ctxBar(_ left: Int) -> some View {
        let tint: Color = left < 25 ? look.aspect.stop.color : look.aspect.clear.color
        return ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.1))
            Capsule().fill(tint).frame(width: max(2, sc(26) * CGFloat(min(left, 100)) / 100))
        }
        .frame(width: sc(26), height: sc(4))
        .help("\(left)% of its context left")
    }

    /// The hover detail: everything the row leaves out, one fact a line.
    static func detail(_ s: LiveSession) -> String {
        var lines = [s.title, s.cwdShort.isEmpty ? s.cwd : s.cwdShort]
        if !s.branch.isEmpty { lines.append("Branch: \(s.branch)") }
        if !s.model.isEmpty { lines.append("Model: \(s.model)") }
        if let c = s.ctxLeft { lines.append("Context left: \(c)%") }
        lines.append("Tokens: \(s.tokens.formatted())")
        if let c = s.costUSD { lines.append(String(format: "Cost: $%.2f", c)) }
        if let m = s.memoryMB { lines.append("Memory: \(m) MB") }
        if !s.lastPrompt.isEmpty { lines.append("Last prompt: \(s.lastPrompt)") }
        if !s.focusFile.isEmpty { lines.append("Focus file: \(s.focusFile)") }
        return lines.joined(separator: "\n")
    }
}

// ── Checks ──────────────────────────────────────────────────────────────────

/// The card's rules without a scanner: grouping, order, the hero, a gone
/// session dropping out, and the scan fields the card relies on.
/// With a path, also checks that file (a real scan) carries every used field.
func probeSessions(scanFile: String?) -> String {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let now = Date(timeIntervalSince1970: 100_000)
    func iso(_ minutesAgo: Double) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-minutesAgo * 60))
    }
    func row(_ sid: String, _ att: String, _ ago: Double, pid: Int = 1, reply: String = "") -> [String: Any] {
        ["session_id": sid, "pid": pid, "name": sid, "cwd": "/tmp/\(sid)", "cwd_short": "/tmp/\(sid)",
         "attention": att, "status_since": iso(ago), "session_state": ["state": "tool_use", "detail": "Bash: ls"],
         "last_reply": reply, "last_prompt": "", "model": "opus", "git_branch": "", "cost_usd": 1.5,
         "input_tokens": 1, "output_tokens": 2, "statusline": ["ctx_remaining": "40", "rss_mb": "100", "focus_file": ""],
         "ipc": NSNull()]
    }
    func scan(_ rows: [[String: Any]]) -> Data { try! JSONSerialization.data(withJSONObject: ["live": rows]) }

    let rows = [row("idle-old", "idle", 300), row("work-new", "working", 2), row("you-short", "needs_you", 5),
                row("idle-new", "idle", 90), row("work-old", "working", 40), row("you-long", "needs_you", 20, reply: "Should I push?")]
    let list = SessionScan.ordered(SessionScan.parse(scan(rows)) ?? [])
    check("needs you, then working, then idle; longest wait and longest run first, newest idle first",
          list.map(\.id) == ["you-long", "you-short", "work-old", "work-new", "idle-new", "idle-old"], list.map(\.id).joined(separator: ","))
    let hero = SessionScan.hero(list)
    check("the hero is the session that has waited longest", hero?.id == "you-long" && hero?.lastReply == "Should I push?", hero?.id ?? "none")
    check("with nothing waiting there is no hero",
          SessionScan.hero(SessionScan.ordered(SessionScan.parse(scan([row("w", "working", 1)])) ?? [])) == nil)
    let next = SessionScan.parse(scan(rows.filter { ($0["session_id"] as? String) != "idle-old" })) ?? []
    check("a session whose process is gone drops out on the next scan", !next.contains { $0.id == "idle-old" } && next.count == 5)
    check("a tool in use reads as its name", SessionScan.doingWord(state: "tool_use", detail: "Bash: git status") == "Bash")
    check("ages read now, minutes, hours, days",
          ["now", "20m", "3h", "2d"] == [0.5, 20, 180, 2900].map { SessionScan.age(since: now.addingTimeInterval(-$0 * 60), now: now) })
    check("a full recorded row carries every used field", SessionScan.missingFields(scan(rows)).isEmpty)
    var broken = rows[0]; broken.removeValue(forKey: "attention")
    check("a row missing a used field is named", SessionScan.missingFields(scan([broken])) == ["attention"],
          SessionScan.missingFields(scan([broken])).joined(separator: ","))
    let dir = NSTemporaryDirectory() + "sb-sessions-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dir) }
    let began = Date(timeIntervalSince1970: 1_797_318_854)   // Tue Dec 15 07:14:14 2026 UTC
    for (pid, kind, start) in [(11, "interactive", "Tue Dec 15 07:14:14 2026"), (12, "headless", "Tue Dec 15 07:14:14 2026"),
                               (13, "interactive", "Mon Dec  7 01:00:00 2026"), (14, "interactive", "Tue Dec 15 07:14:14 2026")] {
        let d = try! JSONSerialization.data(withJSONObject: ["pid": pid, "kind": kind, "procStart": start])
        FileManager.default.createFile(atPath: dir + "/\(pid).json", contents: d)
    }
    let n = SessionCount.live(in: dir) { $0 == 14 ? nil : began }
    check("the menu bar counts a running session, and not a headless run, a reused process id or a closed one", n == 1, "\(n)")
    check("this process's own start time can be read", (SessionCount.processStart(getpid())?.timeIntervalSinceNow).map { $0 <= 1 && $0 > -600 } ?? false)
    if let path = scanFile {
        if let d = FileManager.default.contents(atPath: path) {
            let missing = SessionScan.missingFields(d)
            check("the scanner's output carries every field the card reads", missing.isEmpty, missing.joined(separator: ", "))
        } else {
            check("the scan file can be read", false, path)
        }
    }
    let failed = lines.contains { $0.hasPrefix("FAIL") }
    return (lines + [failed ? "some failed" : "all passed"]).joined(separator: "\n")
}

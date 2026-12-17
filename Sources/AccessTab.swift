import AppKit

/// The Tailscale tab: which of the owner's devices can open what on this Mac, and
/// the csync device list that decides it for the pages csync serves.
///
/// The rows come from one `access.py list` answer, so every name, port and device is
/// whatever the machine reported; nothing here knows a device or an app by name.
enum AccessTab {
    /// Runs `access.py` with these arguments and answers nil, or why it failed in words.
    typealias Run = ([String]) -> String?

    private static let good = menuGreen, caution = menuYellow, bad = menuRed
    private static let plain = NSColor.secondaryLabelColor

    private static func dict(_ x: Any?) -> [String: Any] { x as? [String: Any] ?? [:] }
    private static func list(_ x: Any?) -> [[String: Any]] { x as? [[String: Any]] ?? [] }
    private static func str(_ d: [String: Any], _ k: String) -> String { d[k] as? String ?? "" }
    private static func flag(_ d: [String: Any], _ k: String) -> Bool { d[k] as? Bool ?? false }

    static func groups(_ a: [String: Any], status: ReadingState?, demoFailure: Bool = false, rules change: @escaping Run = { _ in nil }, run: @escaping Run) -> [SystemGroup] {
        guard !a.isEmpty else {
            return status.map { [SystemGroup(title: "Checks", rows: [], status: $0)] } ?? []
        }
        let ts = dict(a["tailscale"]), cs = dict(a["csync"]), sources = dict(a["sources"])
        let running = str(ts, "state") == "running"
        let apps = list(a["apps"])
        let all = list(a["devices"])

        var checks = SystemGroup(title: "Checks", rows: [tailscaleRow(ts, all), rulesRow(a, change), csyncRow(cs)])
        var devices = SystemGroup(title: "Devices", rows: deviceRows(a, cs, apps: apps, running: running, run: run, change: change, demoFailure: demoFailure))
        if devices.rows.isEmpty, !running {
            devices.status = .unavailable("Names and presence need Tailscale running")
        }
        var mac = SystemGroup(title: "This Mac", rows: appRows(apps, all: all, unknown: list(cs["unknown"])))
        if let p = problem(sources, "ports") { mac.status = .failed(p) }
        var net = SystemGroup(title: "Open to the internet", rows: publicRows(list(a["public"])))
        if net.rows.isEmpty {
            if let p = problem(sources, "serve") {
                net.status = running ? .failed(p) : .unavailable("Needs Tailscale running")
            } else {
                net.status = .unavailable("Nothing is open to the internet")
            }
        }
        if let status { checks.status = status }
        return [checks, devices, mac, net]
    }

    private static func problem(_ sources: [String: Any], _ name: String) -> String? {
        let s = dict(sources[name])
        return s.isEmpty || str(s, "state") == "ok" ? nil : plainErrorText(str(s, "detail"), fallback: "\(name) could not be read")
    }

    private static func row(_ label: String, key: String, word: String, tint: NSColor?, note: String = "", tip: String = "") -> SystemRow {
        var r = SystemRow(label: label, state: tint.map { .on($0) } ?? .off, note: note, tip: tip)
        r.key = key
        r.word = word
        r.labelIsName = true
        return r
    }

    // Checks

    private static func tailscaleRow(_ ts: [String: Any], _ devices: [[String: Any]]) -> SystemRow {
        let state = str(ts, "state")
        let me = devices.first { flag($0, "self") }
        let word: String, tint: NSColor?
        switch state {
        case "running": (word, tint) = ("Running", good)
        case "stopped": (word, tint) = ("Stopped", caution)
        case "needs-login": (word, tint) = ("Needs login", caution)
        case "needs-approval": (word, tint) = ("Needs approval", caution)
        case "starting": (word, tint) = ("Starting", caution)
        case "missing": (word, tint) = ("Not installed", nil)
        default: (word, tint) = ("Not answering", bad)
        }
        let note = state == "running" ? me.map { str($0, "title") } ?? "" : plainErrorText(str(ts, "detail"), fallback: "")
        var r = row("Tailscale", key: "tail-state", word: word, tint: tint, note: note, tip: "Names, devices and presence come from here")
        if state == "needs-approval" { r.presence = .approval }
        return r
    }

    private static func csyncRow(_ cs: [String: Any]) -> SystemRow {
        let mode = str(cs, "mode"), state = str(cs, "state")
        let count = cs["count"] as? Int ?? 0
        let tip = "What csync checks every caller against"
        let logTip = "Unlisted devices are logged, not refused"
        if flag(cs, "lockout") {
            let why = ["unreadable", "invalid"].contains(str(cs, "list_state")) ? plainErrorText(str(cs, "list_detail")) : "The list is empty"
            return row("csync's list", key: "tail-list", word: "Refusing all", tint: bad, note: why, tip: tip)
        }
        if !["ok", "default"].contains(state) {
            return row("csync's list", key: "tail-list", word: "Only logs", tint: caution,
                       note: plainErrorText(str(cs, "detail")) + ", no device refused", tip: logTip)
        }
        if cs["in_sync"] as? Bool == false {
            return row("csync's list", key: "tail-list", word: "Out of sync", tint: caution,
                       note: "The agent loaded a different list", tip: "The running agent loaded a different list")
        }
        switch mode {
        case "enforce":
            return row("csync's list", key: "tail-list", word: "On", tint: good,
                       note: "\(count) \(count == 1 ? "device" : "devices") listed", tip: "Devices not on the list are refused")
        case "off":
            return row("csync's list", key: "tail-list", word: "Off", tint: caution, note: "No device refused", tip: "The list is not checked at all")
        default:
            return row("csync's list", key: "tail-list", word: "Only logs", tint: caution,
                       note: state == "default" ? "No mode set, no device refused" : "No device refused", tip: logTip)
        }
    }

    // Tailscale's own rules

    /// The rules Tailscale holds: when they were read, and the way back to the ones before.
    private static func rulesRow(_ a: [String: Any], _ change: @escaping Run) -> SystemRow {
        let rules = dict(a["rules"]), before = dict(rules["before"])
        let again = RowButton(label: "Read again", kind: .run { change(["read"]) }, help: "Read the rules from Tailscale",
                              icon: "arrow.clockwise", doing: "read the rules")
        guard !rules.isEmpty else {
            var r = row("Tailscale's rules", key: "tail-rules", word: "Not read", tint: nil, tip: "Which device may open what")
            r.buttons = [again]
            return r
        }
        func when(_ d: [String: Any]) -> String { (d["at"] as? Double).map { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened) } ?? "" }
        let open = flag(rules, "open")
        var r = row("Tailscale's rules", key: "tail-rules", word: open ? "Open to all" : "On", tint: open ? caution : good,
                    note: "Read " + when(rules), tip: open ? "Every device may open everything" : "Devices open only what the rules allow")
        r.buttons = [again]
        if !before.isEmpty {
            r.buttons.append(RowButton(label: "Undo", kind: .run { change(["undo", "--confirmed"]) }, help: "Put back the rules from \(when(before))",
                                       icon: "arrow.uturn.backward", words: true, doing: "put the earlier rules back",
                                       confirm: "Put back the rules from \(when(before))? " + (flag(before, "open")
                                           ? "Every device on your tailnet could then open everything on every other."
                                           : gained(rules, before, list(a["devices"])))))
        }
        return r
    }

    /// What going back would let in, named, or that it lets in nothing new.
    private static func gained(_ now: [String: Any], _ old: [String: Any], _ devices: [[String: Any]]) -> String {
        func all(_ r: [String: Any]) -> Set<String> { Set(r["everything"] as? [String] ?? []) }
        func some(_ r: [String: Any], _ ip: String) -> Set<String> {
            Set(dict(dict(r["chosen"])[ip]).flatMap { dst, ps in (ps as? [Int] ?? []).map { "\(dst):\($0)" } })
        }
        let more = all(old).union(dict(old["chosen"]).keys).filter { ip in
            !all(now).contains(ip) && (all(old).contains(ip) || !some(old, ip).isSubset(of: some(now, ip)))
        }
        guard !more.isEmpty else { return "No device gains access." }
        let names = more.sorted().map { ip in devices.first { ($0["ips"] as? [String] ?? []).contains(ip) }.map { str($0, "title") } ?? ip }
        return ListFormatter.localizedString(byJoining: names) + " could open more than now."
    }

    /// What Tailscale's rules let one device open, with the two ways to change it, and a row per app while it opens only some.
    private static func allowed(_ d: [String: Any], _ a: [String: Any], apps: [[String: Any]], _ change: @escaping Run) -> SystemRow? {
        let rules = dict(a["rules"]), node = str(d, "node"), title = str(d, "title")
        // a device shared in from another tailnet is not named by these rules
        guard !rules.isEmpty, !flag(rules, "open"), !flag(d, "shared_in"), let ip = (d["ips"] as? [String])?.first(where: { $0.contains(".") }) else { return nil }
        let everything = (rules["everything"] as? [String] ?? []).contains(ip)
        let chosen = dict(dict(rules["chosen"])[ip]).compactMapValues { $0 as? [Int] }
        let n = chosen.values.reduce(0) { $0 + $1.count }
        var r = row("Tailscale", key: "tail-dev-\(node)-rules", word: everything ? "Everything" : n > 0 ? "\(n) chosen" : "Nothing",
                    tint: everything || n > 0 ? good : nil, tip: "Tailscale's own rules, for every port")
        r.icon = "point.3.connected.trianglepath.dotted"
        if !everything {
            r.buttons.append(RowButton(label: "Everything", kind: .run { change(["device", ip, "everything", "--confirmed"]) }, help: "Let it open everything on every device",
                                       icon: "checkmark.circle", words: true, doing: "let \(title) open everything",
                                       confirm: "Let \(title) open everything? That is every port on every device in your tailnet."))
        }
        if everything || n > 0 {
            r.buttons.append(RowButton(label: "Nothing", kind: .run { change(["device", ip, "nothing", "--confirmed"]) }, help: "Let it open nothing",
                                       icon: "minus.circle", words: true, doing: "stop \(title)",
                                       confirm: "Stop \(title) from opening anything on your other devices?"))
        }
        guard !everything, let me = list(a["devices"]).first(where: { flag($0, "self") }),
              let mac = (me["ips"] as? [String])?.first(where: { $0.contains(".") }) else { return r }
        func app(_ name: String, _ dst: String, _ port: Int, on: Bool, where place: String) -> SystemRow {
            var c = row(name, key: "tail-dev-\(node)-\(dst)-\(port)", word: on ? "Open" : "Closed", tint: on ? good : nil, note: "\(place) :\(port)")
            c.buttons = [RowButton(label: on ? "Close" : "Open", kind: .run { change(["app", ip, dst, "\(port)", on ? "off" : "on", "--confirmed"]) },
                                   help: on ? "Stop \(title) opening it" : "Let \(title) open it", icon: on ? "minus.circle" : "plus.circle", words: true,
                                   doing: on ? "close \(name)" : "open \(name)", confirm: on ? nil : "Let \(title) open \(name) on \(place)?")]
            return c
        }
        let mine = Set(chosen[mac] ?? [])
        let named = Dictionary(apps.filter { flag($0, "known") }.map { ($0["port"] as? Int ?? 0, appName($0)) }, uniquingKeysWith: { x, _ in x })
        r.children = Set(named.keys).union(mine).sorted { (named[$0] ?? "~").lowercased() < (named[$1] ?? "~").lowercased() }
            .map { app(named[$0] ?? "Port \($0)", mac, $0, on: mine.contains($0), where: "This Mac") }
        for (dst, ports) in chosen.sorted(by: { $0.key < $1.key }) where dst != mac {
            let place = list(a["devices"]).first { ($0["ips"] as? [String] ?? []).contains(dst) }.map { str($0, "title") } ?? dst
            r.children += ports.map { app("Port \($0)", dst, $0, on: true, where: place) }
        }
        return r
    }

    // Devices

    private static func presence(_ d: [String: Any]) -> String {
        if d["online"] == nil { return "" }
        if flag(d, "online") { return "online" }
        if flag(d, "expired") { return "key expired" }
        return (d["last_seen"] as? Double).map { "offline " + age(Date(timeIntervalSince1970: $0)) } ?? "offline"
    }

    private static func ownerNote(_ d: [String: Any]) -> String {
        let owner = str(dict(d["owner"]), "name")
        let who = flag(d, "mine") ? "yours" : flag(d, "shared_in") ? "shared in" + (owner.isEmpty ? "" : " by \(owner)") : owner
        return [who, presence(d)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The pages csync's list guards on this Mac, named for the confirm that lets a device in.
    private static func guardedNames(_ apps: [[String: Any]]) -> String {
        let names = apps.filter { flag($0, "via_csync") && flag($0, "listening") }.map(appName)
        return ListFormatter.localizedString(byJoining: names)
    }

    private static func appName(_ app: [String: Any]) -> String {
        Names.run("mac/port:\(app["port"] as? Int ?? 0)") ?? str(app, "name")
    }

    /// What a device opens to: the csync pages it may open, its address, and when it was last here.
    private static func details(_ d: [String: Any], apps: [[String: Any]]) -> [SystemRow] {
        let node = str(d, "node")
        func line(_ name: String, _ icon: String, _ note: String = "", copies: String? = nil) -> SystemRow {
            var c = row(name, key: "tail-dev-\(node)-\(name)", word: "", tint: nil, note: note)
            c.showsBadge = false; c.icon = icon; c.copies = copies; c.noteLines = 0
            return c
        }
        let pages = apps.filter { ($0["who"] as? [String] ?? []).contains(node) }.map(appName).sorted()
        var out = [line("Opens through csync", "macwindow", pages.isEmpty ? "nothing" : pages.joined(separator: ", "))]
        if let ip = (d["ips"] as? [String])?.first { out.append(line("Address", "number", copies: ip)) }
        if !str(d, "name").isEmpty { out.append(line("Name on the tailnet", "tag", copies: str(d, "name"))) }
        if !flag(d, "online"), let t = d["last_seen"] as? Double {
            out.append(line("Last here", "clock", Date(timeIntervalSince1970: t).formatted(date: .abbreviated, time: .shortened)))
        }
        return out
    }

    private static func deviceRow(_ d: [String: Any], _ a: [String: Any], apps: [[String: Any]], run: @escaping Run, change: @escaping Run) -> SystemRow {
        let node = str(d, "node"), title = str(d, "title"), listed = flag(d, "listed")
        var r = row(title, key: "tail-dev-" + node, word: listed ? "Listed" : "Not listed", tint: listed ? good : nil,
                    note: ownerNote(d), tip: listed ? "On csync's list: can open its pages" : "Not on csync's list")
        r.phone = ["device": !flag(d, "unused"), "os": str(d, "os"), "online": flag(d, "online"), "linked": listed]
        r.presence = d["online"] == nil ? .unknown : flag(d, "online") ? .online : flag(d, "expired") ? .expired : .away
        r.children = (allowed(d, a, apps: apps, change).map { [$0] } ?? []) + details(d, apps: apps)
        if listed {
            r.buttons = [RowButton(label: "Take out", kind: .run { run(["set", node, "off"]) }, help: "Take it off csync's list",
                                   icon: "minus.circle", words: true, doing: "take \(title) off the list")]
        } else {
            let pages = guardedNames(apps)
            r.buttons = [RowButton(label: "Let in", kind: .run { run(["set", node, "on", "--confirmed"]) }, help: "Put it on csync's list",
                                   icon: "plus.circle", words: true, doing: "let \(title) in",
                                   confirm: "Let \(title) in? It can then open " + (pages.isEmpty ? "the pages csync serves" : pages) + " on this Mac.")]
        }
        return r
    }

    private static func deviceRows(_ a: [String: Any], _ cs: [String: Any], apps: [[String: Any]], running: Bool,
                                   run: @escaping Run, change: @escaping Run, demoFailure: Bool) -> [SystemRow] {
        let others = list(a["devices"]).filter { !flag($0, "self") }
        var rows = others.filter { !flag($0, "unused") }.map { deviceRow($0, a, apps: apps, run: run, change: change) }
        let unused = others.filter { flag($0, "unused") }
        if !unused.isEmpty {
            var fold = row("Unused for months", key: "tail-unused", word: "\(unused.count)", tint: plain, tip: "Offline a long time or key expired")
            fold.children = unused.map { deviceRow($0, a, apps: apps, run: run, change: change) }
            rows.append(fold)
        }
        // a device csync lists that Tailscale does not know: its saved name, with a way to take it off
        for u in list(cs["unknown"]) {
            let node = str(u, "node"), name = str(u, "name").isEmpty ? node : str(u, "name")
            var r = row(name, key: "tail-dev-" + node, word: "Listed", tint: good,
                        note: running ? "Not in this tailnet" : "Name saved in csync", tip: "On csync's list")
            r.presence = .unknown
            r.buttons = [RowButton(label: "Take out", kind: .run { run(["set", node, "off"]) }, help: "Take it off csync's list",
                                   icon: "minus.circle", words: true, doing: "take \(name) off the list")]
            rows.append(r)
        }
        let undo = dict(a["undo"])
        if flag(undo, "available") {
            let letsIn = list(undo["lets_in"]).map { str($0, "name") }
            // the answer names the devices the question named, so a list that changed meanwhile is not undone
            let ids = list(undo["lets_in"]).map { str($0, "node") }.joined(separator: ",")
            let at = (undo["at"] as? Double).map { Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) } ?? ""
            var r = row("Last change", key: "tail-undo", word: "", tint: nil, note: at, tip: "Bring back the list before it")
            r.showsBadge = false
            r.buttons = [RowButton(label: "Undo", kind: .run { run(letsIn.isEmpty ? ["undo"] : ["undo", ids, "--confirmed"]) },
                                   help: "Bring back the earlier list", icon: "arrow.uturn.backward", words: true, doing: "undo the change",
                                   confirm: letsIn.isEmpty ? nil : "Undo lets \(ListFormatter.localizedString(byJoining: letsIn)) back in. Go ahead?")]
            rows.append(r)
        }
        if demoFailure, let i = rows.firstIndex(where: { !$0.buttons.isEmpty && $0.key != "tail-undo" }) {
            rows[i].failure = "Couldn't \(rows[i].buttons[0].doing ?? "change it"): The csync agent did not answer after the restart. The old list was put back."
        }
        return rows
    }

    // This Mac

    private static func appRows(_ apps: [[String: Any]], all: [[String: Any]], unknown: [[String: Any]]) -> [SystemRow] {
        // a listed device Tailscale cannot name now still shows, under the name csync saved for it
        let saved: [[String: Any]] = unknown.map { ["node": str($0, "node"), "title": str($0, "name").isEmpty ? str($0, "node") : str($0, "name")] }
        let byNode = Dictionary((all + saved).map { (str($0, "node"), $0) }, uniquingKeysWith: { x, _ in x })
        let known = apps.filter { flag($0, "known") }.sorted { appName($0).lowercased() < appName($1).lowercased() }
        var rows = known.map { appRow($0, byNode: byNode) }
        let other = apps.filter { !flag($0, "known") }
        if !other.isEmpty {
            var fold = row("Other ports", key: "tail-other", word: "\(other.count)", tint: plain, tip: "Open to the tailnet, unnamed")
            fold.children = other.map { appRow($0, byNode: byNode) }
            rows.append(fold)
        }
        return rows
    }

    private static func appRow(_ app: [String: Any], byNode: [String: [String: Any]]) -> SystemRow {
        let port = app["port"] as? Int ?? 0
        let name = flag(app, "known") ? appName(app) : str(app, "process")
        var note = ":\(port)"
        if flag(app, "lan") { note += " · also on Wi-Fi" }
        let who = (app["who"] as? [String]) ?? []
        let word: String, tint: NSColor?, tip: String
        if !flag(app, "listening") {
            (word, tint, tip) = ("Not running", nil, "Nothing is listening on this port")
        } else if str(app, "open_to") == "listed" {
            (word, tint, tip) = who.isEmpty ? ("No device", bad, "csync's list has no other device")
                                            : ("\(who.count) \(who.count == 1 ? "device" : "devices")", good, "Only devices on csync's list")
        } else if app["guard"] as? String == "csync-serve" {
            (word, tint, tip) = ("Your rules", plain, "Serve skips csync's list; your Tailscale rules decide")
        } else if (app["guard"] as? String ?? "").hasPrefix("csync-") {
            (word, tint, tip) = ("Your rules", plain, "csync's list only logs; your Tailscale rules decide")
        } else {
            (word, tint, tip) = ("Your rules", plain, "Your Tailscale rules decide which devices reach it")
        }
        var r = row(name, key: "tail-app-\(port)", word: word, tint: tint, note: note, tip: tip)
        r.children = who.compactMap { byNode[$0] }.map { d in
            var c = row(str(d, "title"), key: "tail-app-\(port)-" + str(d, "node"), word: "", tint: nil, note: presence(d))
            c.showsBadge = false
            return c
        }
        let serve = (app["serve"] as? [[String: Any]]) ?? []
        for (title, entries) in [("Also on Tailscale Serve", serve.filter { !flag($0, "public") }),
                                 ("Open to the internet", serve.filter { flag($0, "public") })] where !entries.isEmpty {
            let ports = entries.map { e -> String in
                let path = e["path"] as? String ?? ""
                return ":\(e["port"] as? Int ?? 0)" + (path.isEmpty || path == "/" ? "" : " " + path)
            }
            var c = row(title, key: "tail-app-\(port)-" + title, word: "", tint: nil, note: ports.joined(separator: ", "))
            c.showsBadge = false
            r.children.append(c)
        }
        return r
    }

    // Open to the internet

    private static func publicRows(_ entries: [[String: Any]]) -> [SystemRow] {
        entries.map { e in
            let port = e["port"] as? Int ?? 0
            let targets = list(e["targets"])
            let to = targets.compactMap { $0["to"] as? Int }.first
            let name = targets.compactMap { $0["name"] as? String }.first.map { n in to.flatMap { Names.run("mac/port:\($0)") } ?? n } ?? ":\(port)"
            return row(name, key: "tail-public-\(port)", word: "Public", tint: caution,
                       note: ":\(port)" + (to.map { " → :\($0)" } ?? ""), tip: "Open to the whole internet")
        }
    }
}

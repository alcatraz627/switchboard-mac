// Drives the agent-policy panel's real store headlessly against a fixture
// policy directory: every write the panel can make (set, snooze, cancel,
// reset, a repo override), read back through pol.sh. Also proves the panel
// strips the agent-shell markers, by running from a shell that carries them
// against a store pol.sh would otherwise refuse to write.
// Run: bash tests/fixtures/policy-probe.sh
import AppKit
import Combine
import Foundation

var pass = 0, fail = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok { pass += 1; print("  ok    \(name)") } else { fail += 1; print("  FAIL  \(name) \(detail)") }
}

let env = ProcessInfo.processInfo.environment
let fakeHome = env["PROBE_HOME"]!
let repo = env["PROBE_REPO"]!

// pol.sh's default store under a throwaway HOME: the one it refuses to write
// from an agent shell. The probe itself runs with CLAUDECODE set.
PolicyCLI.extraEnv = ["HOME": fakeHome]
check("probe runs with an agent marker in its own env", env["CLAUDECODE"] != nil)

let store = PolicyStore()

/// Let the store's background write and reload land.
func settle(_ from: Date) {
    let deadline = Date().addingTimeInterval(8)
    while Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        if store.busyKey == nil && store.pending.isEmpty && !store.reloading && (store.loadedAt ?? .distantPast) > from { return }
    }
}
func item(_ k: String) -> PolicyItem? { store.items.first { $0.key == k } }

var t = Date(); store.reload(); settle(t)
check("store loads every registry entry", store.items.count > 15, "\(store.items.count)")
check("no load error", store.error == nil, store.error ?? "")

// A switch flip, as the Toggle binding makes it. The row shows the asked value
// at once, before pol.sh has answered.
t = Date(); store.set(item("slack.post")!, .text("block"))
check("the row shows the asked value before the save lands",
      store.pending["slack.post"]?.target == .text("block") && item("slack.post")?.value == .text("allow"))
settle(t)
check("toggle writes through pol.sh despite the agent marker", item("slack.post")?.value == .text("block"), store.error ?? "")
check("a confirmed change leaves nothing pending", store.pending["slack.post"] == nil)
check("written value reports source global", item("slack.post")?.source == "global")

// A segmented choice and a slider.
t = Date(); store.set(item("git.push_main")!, .text("allow")); settle(t)
check("segmented choice writes", item("git.push_main")?.value == .text("allow"))
t = Date(); store.set(item("ops.usage_gate_pct")!, .number(70)); settle(t)
check("slider writes a number", item("ops.usage_gate_pct")?.value == .number(70))

// An out-of-range value is refused by pol.sh and surfaces as an error.
t = Date(); store.set(item("ops.usage_gate_pct")!, .number(20)); settle(t)
check("out-of-range value refused", item("ops.usage_gate_pct")?.value == .number(70))
let refusal = store.failures["ops.usage_gate_pct"] ?? ""
check("refusal shown on that row", refusal.contains("invalid value"), refusal.isEmpty ? "nil" : refusal)
check("a row's refusal is not a load error", store.error == nil, store.error ?? "")
check("the refused row falls back to the stored value", store.pending["ops.usage_gate_pct"] == nil)
t = Date(); store.retry("ops.usage_gate_pct"); settle(t)
check("retry resends the same change and is refused again",
      (store.failures["ops.usage_gate_pct"] ?? "").contains("invalid value"))
store.failures["ops.usage_gate_pct"] = nil
check("dismiss clears the row's failure", store.failures.isEmpty)

// Snooze, then cancel.
t = Date(); store.snooze(item("github.comment")!, seconds: 3600, then: .text("block")); settle(t)
let z = item("github.comment")?.snooze
check("snooze recorded", z != nil && z!.then == .text("block") && !z!.expired)
check("snooze keeps the current value", item("github.comment")?.value == .text("allow"))
t = Date(); store.cancelSnooze(item("github.comment")!); settle(t)
check("cancel removes the snooze", item("github.comment")?.snooze == nil)

// The multi-day presets go out as "--for Nd"; the end time must land N days out.
for days in [2, 3] {
    t = Date(); store.snooze(item("github.comment")!, seconds: days * 86400, then: .text("block")); settle(t)
    let until = item("github.comment")?.snooze?.until.timeIntervalSinceNow ?? 0
    check("\(days)-day snooze ends \(days) days out", abs(until - Double(days * 86400)) < 120,
          "until in \(Int(until))s, \(store.error ?? "")")
    t = Date(); store.cancelSnooze(item("github.comment")!); settle(t)
}

// "At the end of today" snooze.
t = Date(); store.snoozeTonight(item("model.fable")!, then: .text("block")); settle(t)
check("end-of-today snooze recorded", item("model.fable")?.snooze != nil, store.error ?? "")

// The pace Override: other values until a set time, then back. Start and End now, as the two buttons press them.
let aim = "ops.weekpace_aim_pct", ramp = "ops.weekpace_ramp_pct", row = "usage-pace-override"
t = Date(); store.set(item(aim)!, .number(96)); settle(t)
t = Date(); store.set(item(ramp)!, .number(4)); settle(t)
func override(until: Date) {
    t = Date()
    store.startTimed([(key: aim, new: .number(60), usual: .number(96)), (key: ramp, new: .number(9), usual: .number(4))], until: until, failure: row)
    settle(t)
}
override(until: Date().addingTimeInterval(7200))
check("Start puts every other value in place", item(aim)?.value == .number(60) && item(ramp)?.value == .number(9), store.failures[row] ?? "")
check("each with a timed return to its usual value", item(aim)?.snooze?.then == .number(96) && item(ramp)?.snooze?.then == .number(4)
      && abs((item(aim)?.snooze?.until.timeIntervalSinceNow ?? 0) - 7200) < 120)
t = Date(); store.endTimed([item(aim)!, item(ramp)!], failure: row); settle(t)
check("End now puts the usual values back and drops the timers", item(aim)?.value == .number(96) && item(ramp)?.value == .number(4)
      && item(aim)?.snooze == nil && item(ramp)?.snooze == nil, store.failures[row] ?? "")
override(until: Date().addingTimeInterval(-60))
check("a return that cannot be timed leaves the usual value, not the temporary one", item(aim)?.value == .number(96) && item(aim)?.snooze == nil,
      "\(String(describing: item(aim)?.value))")
check("and the Override row says why", (store.failures[row] ?? "").contains("future"), store.failures[row] ?? "nil")
override(until: Date().addingTimeInterval(7200))
check("a later Start that works clears the complaint", store.failures[row] == nil && item(aim)?.value == .number(60))
t = Date(); store.endTimed([item(aim)!, item(ramp)!], failure: row); settle(t)

// Reset to default.
t = Date(); store.reset(item("slack.post")!); settle(t)
check("reset returns to the default", item("slack.post")?.value == .text("allow") && item("slack.post")?.source == "default")

// A repo override, set from the repo scope.
guard let root = PolicyCLI.root(of: repo) else { print("no repo root"); exit(1) }
store.scope = .project(root)
t = Date(); store.reload(); settle(t)
check("repo scope shows only per-repo policies", store.visibleItems.allSatisfy { $0.projectScoped })
check("repo scope hides global-only policies", !store.visibleItems.contains { $0.key == "slack.post" })
t = Date(); store.set(item("git.commit")!, .text("block")); settle(t)
check("repo override written", item("git.commit")?.source == "project" && item("git.commit")?.value == .text("block"))
store.scope = .global
t = Date(); store.reload(); settle(t)
check("global value untouched by the repo override", item("git.commit")?.value == .text("allow"))
check("scope list offers the overridden repo", store.scopes.contains(.project(root)))
store.scope = .project(root)
t = Date(); store.reload(); settle(t)
t = Date(); store.reset(item("git.commit")!); settle(t)
check("override reset falls back to Everywhere", item("git.commit")?.source != "project")

// An Everywhere snooze seen from a repo view is cancelled Everywhere (Codex P2).
store.scope = .global
t = Date(); store.reload(); settle(t)
t = Date(); store.snooze(item("git.push")!, seconds: 3600, then: .text("block")); settle(t)
store.scope = .project(root)
t = Date(); store.reload(); settle(t)
check("repo view shows the inherited snooze", item("git.push")?.snooze?.scope == "global")
t = Date(); store.cancelSnooze(item("git.push")!); settle(t)
store.scope = .global
t = Date(); store.reload(); settle(t)
check("cancelling it from the repo view removes the global snooze", item("git.push")?.snooze == nil)

// The dump used by --dump-policy renders every group.
store.scope = .global
t = Date(); store.reload(); settle(t)
let dump = policyDump(store)
check("dump names every group", ["Acting as you", "Code", "Deploy", "Models", "Machine", "Limits", "Gates"].allSatisfy { dump.contains("[\($0)]") })

// A failed read keeps the rows it already had; rows read for another scope are dropped instead.
let rowsBefore = store.items.count
store.applyLoaded((items: [], projects: [], error: "pol.sh timed out"), for: .global)
check("a failed read keeps the rows already shown", store.items.count == rowsBefore && rowsBefore > 0, "\(store.items.count) of \(rowsBefore)")
check("and says why beside them", store.error == "pol.sh timed out")
store.scope = .project(root)
store.applyLoaded((items: [], projects: [], error: "pol.sh timed out"), for: .project(root))
check("a failed read for another scope does not show the old scope's rows", store.items.isEmpty)
check("a clean read clears the error and the loading flag", {
    store.applyLoaded((items: [], projects: [], error: nil), for: .project(root))
    return store.error == nil && !store.loading && store.loadedScope == .project(root)
}())
check("a multi-line complaint reads as its first sentence",
      plainErrorText("key is read-only\n  usage: see the help\n", fallback: "x") == "key is read-only")

// Which control a registry type becomes: the rule in docs/dev/controls.md, in every order a registry may write it.
func kindOf(_ type: String, _ options: [String]) -> PolicyItem.Kind? {
    PolicyItem.from(["key": "k", "type": type, "value": options.first ?? "", "default": options.first ?? "", "options": options], now: Date())?.kind
}
check("an enum of on and off is the switch", kindOf("enum", ["on", "off"]) == .toggle(on: "on", off: "off"))
check("an enum of off and on is the same switch, whichever order it is written in", kindOf("enum", ["off", "on"]) == .toggle(on: "on", off: "off"))
check("two named choices that are not on and off stay a segmented picker", kindOf("enum", ["warn", "block"]) == .segmented(["warn", "block"]))
check("three choices are segmented", kindOf("enum", ["ask", "allow", "block"]) == .segmented(["ask", "allow", "block"]))
check("four choices are a menu", kindOf("enum", ["a", "b", "c", "d"]) == .menu(["a", "b", "c", "d"]))
check("the segment limit every picker shares is three", PolicyItem.maxSegments == 3)

check("a slider says half steps, and None where zero means not in use",
      PolicyItem.figure(3.5, unit: "M", key: "keepwarm.friction_m") == "3.5M" && PolicyItem.figure(28, unit: "%", key: "x") == "28%"
      && PolicyItem.figure(0, unit: "%", key: "ops.weekpace_day_aim_pct") == "None" && PolicyItem.figure(0, unit: "h", key: "x") == "0h")

// ── Numbers wait out a pause before they are written; permissions never do ──
store.scope = .global
t = Date(); store.reload(); settle(t)
PolicyCLI.recording = true
func pumpFor(_ s: TimeInterval) { let end = Date().addingTimeInterval(s); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
func sets(_ key: String) -> [[String]] { PolicyCLI.sent.filter { $0.first == "set" && $0.count > 1 && $0[1] == key } }

let gate = "ops.usage_gate_pct"
guard case .slider(let lo, let hi, _, _)? = item(gate)?.kind else { print("no slider"); exit(1) }
let startValue = item(gate)!.value

// many quick changes make one write, with the last value
PolicyStore.pause = 0.25
PolicyCLI.forgetSent()
let shownItem = item(gate)!     // a row keeps the item it was drawn with, so the steps use the same one
var last = lo
for i in 1...30 { last = (lo + (hi - lo) * Double(i) / 30).rounded(); store.set(shownItem, .number(last)); pumpFor(0.004) }
check("a step is shown at once, before anything is written", store.shown(shownItem) == .number(last) && sets(gate).isEmpty)
check("it waits out its pause", store.isHeld(gate))
t = Date(); pumpFor(0.6); settle(t)
check("30 quick steps make one write", sets(gate).count == 1, "\(sets(gate))")
check("holding the last value", item(gate)?.value == .number(last), "\(String(describing: item(gate)?.value)) vs \(last)")
check("nothing is left waiting or pending", !store.isHeld(gate) && store.pending[gate] == nil && store.stage(gate).value == nil)

// back at the stored value before the pause ends: nothing to write
PolicyCLI.forgetSent()
let before = item(gate)!
store.set(before, .number(before.value == .number(lo) ? hi : lo)); pumpFor(0.02)
store.set(before, before.value)
pumpFor(0.6)
check("a change put back before the pause writes nothing", sets(gate).isEmpty && !store.isHeld(gate) && item(gate)?.value == before.value)

// two settings changed together are both written
PolicyCLI.forgetSent()
let aimItem = item("ops.weekpace_aim_pct")!, rampItem = item("ops.weekpace_ramp_pct")!
store.set(aimItem, .number(81)); store.set(rampItem, .number(7))
t = Date(); pumpFor(0.5); settle(t)
check("two numbers changed together are both written",
      item("ops.weekpace_aim_pct")?.value == .number(81) && item("ops.weekpace_ramp_pct")?.value == .number(7) && sets("ops.weekpace_aim_pct").count == 1 && sets("ops.weekpace_ramp_pct").count == 1)

// closing the panel (flushHeld) writes at once, long before the pause
PolicyStore.pause = 5
PolicyCLI.forgetSent()
store.set(item(gate)!, .number(lo)); pumpFor(0.05)
check("nothing is written while the pause runs", sets(gate).isEmpty && store.isHeld(gate))
let closed = Date(); store.flushHeld(); settle(closed)
check("closing the panel writes it now", item(gate)?.value == .number(lo) && Date().timeIntervalSince(closed) < 3 && !store.isHeld(gate))

// changing scope writes it first, to the scope it was made in
PolicyCLI.forgetSent()
store.set(item(gate)!, .number(lo + 1)); pumpFor(0.05)
let moved = Date(); store.scope = .project(root); settle(moved)
check("a new scope writes the waiting number first, to the old scope, without waiting out the pause", sets(gate).count == 1 && sets(gate)[0].last == "--global" && Date().timeIntervalSince(moved) < 3, "\(sets(gate)) after \(Date().timeIntervalSince(moved)) s")
store.scope = .global
t = Date(); store.reload(); settle(t)
check("and it is what Everywhere holds", item(gate)?.value == .number(lo + 1), "\(String(describing: item(gate)?.value))")

// a timed override flushes a waiting number first, so the number cannot land after the override and undo it
t = Date(); store.set(item(aim)!, .number(96)); store.set(item(ramp)!, .number(4)); store.flushHeld(); settle(t)
PolicyStore.pause = 1
store.set(item(aim)!, .number(70)); pumpFor(0.05)
t = Date()
store.startTimed([(key: aim, new: .number(60), usual: .number(96))], until: Date().addingTimeInterval(7200), failure: "usage-pace-override")
settle(t)
// past the moment the held number's pause would have ended
pumpFor(1.4)
t = Date(); store.reload(); settle(t)
check("an override started while a number waits ends up as the override", item(aim)?.value == .number(60) && item(aim)?.snooze != nil, "\(String(describing: item(aim)?.value))")
t = Date(); store.endTimed([item(aim)!], failure: "usage-pace-override"); settle(t)

// a timer set on a row right after its number moved keeps both: the number now, the other value later
PolicyStore.pause = 1
let hold = item(gate)!
PolicyCLI.forgetSent()
store.set(hold, .number(lo + 2)); pumpFor(0.05)
t = Date(); store.snooze(hold, seconds: 7200, then: .number(lo + 3)); settle(t)
t = Date(); store.reload(); settle(t)
check("a timer started while a number waits stores the number and the timer", item(gate)?.value == .number(lo + 2) && item(gate)?.snooze != nil, "\(String(describing: item(gate)?.value)), \(String(describing: item(gate)?.snooze))")
t = Date(); store.cancelSnooze(item(gate)!); settle(t)
store.set(item(aim)!, .number(81))
check("an override goes back to the number just chosen, stored or not", store.usual(aim) == 81, "\(String(describing: store.usual(aim)))")
t = Date(); store.flushHeld(); settle(t)

// a refusal puts the old value back and says why on the row
PolicyStore.pause = 0.2
let kept = item(gate)!.value
store.set(item(gate)!, .number(lo - 1000))
check("a refused number is shown while it waits", store.shown(item(gate)!) == .number(lo - 1000))
t = Date(); pumpFor(0.5); settle(t)
check("a refused number puts the stored one back", item(gate)?.value == kept && store.shown(item(gate)!) == kept && store.stage(gate).value == nil)
check("and says why on that row", (store.failures[gate] ?? "").contains("invalid value"), store.failures[gate] ?? "nil")
store.failures[gate] = nil

// a permission is written the moment it is chosen
PolicyStore.pause = 5
PolicyCLI.forgetSent()
let perm = item("slack.post")!
let chosen = Date(); store.set(perm, .text(perm.value == .text("block") ? "allow" : "block"))
check("a permission is not held", !store.isHeld("slack.post") && store.pending["slack.post"] != nil)
settle(chosen)
check("and is stored long before any pause would end", Date().timeIntervalSince(chosen) < 3 && sets("slack.post").count == 1)

// a change made while an earlier write is still running is the one that stays
let slow = fakeHome + "/slow-pol.sh"
let realScript = PolicyCLI.script
try? "#!/bin/bash\nif [ \"$1\" = \"set\" ]; then sleep 0.5; fi\nexec bash '\(realScript)' \"$@\"\n".write(toFile: slow, atomically: true, encoding: .utf8)
PolicyCLI.script = slow
PolicyCLI.forgetSent()
let sl = item("git.push_main")!
let slowStart = item("git.push_main")!.value
store.set(sl, .text("block")); pumpFor(0.2)
check("the first write is running", store.pending["git.push_main"] != nil && sets("git.push_main").count == 1)
store.set(sl, .text("ask")); store.set(sl, slowStart)
t = Date(); pumpFor(0.2); settle(t)
PolicyCLI.script = realScript
check("the last change made while one ran is the one stored", item("git.push_main")?.value == slowStart, "\(String(describing: item("git.push_main")?.value))")
check("and the one it replaced was never sent", sets("git.push_main").count == 2, "\(sets("git.push_main"))")
check("with nothing left pending", store.pending["git.push_main"] == nil && store.busyKey == nil)

// reading again while nothing changed redraws nothing
var published = 0
let watch = store.objectWillChange.sink { published += 1 }
t = Date(); store.reload(); settle(t); pumpFor(0.1)
check("a read that found nothing new publishes nothing", published == 0, "\(published) published")
watch.cancel()

// a row that looks the same but copies something else has changed, so its button never hands over old text
func copying(_ text: String) -> [SystemGroup] {
    var r = SystemRow(label: "A session", state: .off, note: "waiting")
    r.buttons = [RowButton(label: "Copy", kind: .copy(text), help: "Copy the line")]
    return [SystemGroup(title: "Waiting", rows: [r])]
}
func copied() -> String? {
    if case .copy(let s)? = store.systemGroups.first?.rows.first?.buttons.first?.kind { return s }
    return nil
}
store.setMachineRows(system: copying("first"), remote: [], tailscale: [])
store.setMachineRows(system: copying("second"), remote: [], tailscale: [])
check("a Copy button holds the newest text even when the row looks the same", copied() == "second", "\(copied() ?? "nothing")")

PolicyStore.pause = 0.35
print("policy-probe: \(pass) passed, \(fail) failed")
exit(fail == 0 ? 0 : 1)

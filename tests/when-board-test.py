#!/usr/bin/env python3
"""The link between the app and the rules engine, for settings: what it lists, what it saves, and what agents
then read. Runs the installed engine on a scratch store and a made-up account file, never the owner's."""
import json
import os
import subprocess
import sys
import tempfile

LIB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "lib", "when_board.py")
POL = os.path.expanduser("~/.claude/scripts/pol")
HOME = tempfile.mkdtemp(prefix="when-board-")
ROOT = os.path.join(HOME, ".claude", "policy")
WHO = os.path.join(HOME, "claude.json")
AT = 1_800_000_000
WATCH = "ops.usage_watch_5h"
os.makedirs(ROOT)
os.makedirs(os.path.join(HOME, ".claude", "facts", "now"))
with open(os.path.expanduser("~/.claude/policy/registry.json")) as f, open(ROOT + "/registry.json", "w") as out:
    out.write(f.read())
with open(ROOT + "/policy.json", "w") as f:
    json.dump({"global": {WATCH: {"value": "off"}, "ops.usage5h_amber_pct": {"value": 75}}, "projects": {}}, f)
with open(ROOT + "/leans.json", "w") as f:
    f.write('{"leans":[]}')
MARKS = ("CLAUDECODE", "AI_AGENT", "CODEX_SANDBOX", "CODEX_THREAD_ID", "GCC_DISPATCH", "GCC_WHEN")
ENV = {k: v for k, v in os.environ.items() if k not in MARKS}
ENV.update(HOME=HOME, POL_ROOT=ROOT, FACTS_ROOT=HOME + "/.claude/facts", USAGE5H_CLAUDE_JSON=WHO)
fails = 0


def ok(name, good, got=""):
    global fails
    fails += not good
    print("%s  %s%s" % ("ok  " if good else "FAIL", name, "" if good else "  " + repr(got)[:300]))


def sign_in(org):
    with open(WHO, "w") as f:
        json.dump({"oauthAccount": {"organizationUuid": org, "emailAddress": org + "@example.com"} if org else None}, f)


def board(verb, data=None, at=AT):
    r = subprocess.run([sys.executable, "-B", LIB, POL, verb], input=json.dumps(data) if data else "", text=True,
                       capture_output=True, env=dict(ENV, POL_NOW=str(at)))
    return r.returncode, json.loads(r.stdout) if r.returncode == 0 else r.stderr.strip()


def agent_reads(key, at):
    """The command every hook and agent asks."""
    return subprocess.run(["bash", POL + "/pol.sh", "get", key], text=True, capture_output=True,
                          env=dict(ENV, POL_NOW=str(at))).stdout.strip()


def tick(at):
    """What the scheduler does every minute. Until it has run, an overdue answer falls back to the plain value."""
    subprocess.run([sys.executable, POL + "/when.py", "refresh"], env=dict(ENV, POL_NOW=str(at)), check=True)


def rule(id_, value, account):
    return {"id": id_, "enabled": True, "value": value, "when": {"all": [{"account": account}]}}


def saved(doc, target, rules):
    return {"version": 1, "revision": doc["revision"], "settings": [{"target": target, "rules": rules}]}


sign_in("org-work")
code, doc = board("settings")
rows = {s["target"]: s for s in doc["settings"]}
ok("it lists every setting a rule can act on with the owner's own values, and leaves out what has a clock of its own",
   rows[WATCH]["plain"] == "off" and rows["ops.usage5h_amber_pct"]["plain"] == "75"
   and {"model.fable", "ops.codex_gate_pct", "git.push_main", "keepwarm.due_min", "svc.brew_idle_hours"} <= set(rows)
   and not any(k.startswith(("ops.weekpace", "keepwarm.band_")) for k in rows), sorted(rows))
ok("and who is signed in", doc["account"] == {"id": "org-work", "name": "org-work@example.com"}, doc["account"])
ok("looking saves nothing, so every setting still reads as before", not os.path.exists(ROOT + "/when.json") and agent_reads(WATCH, AT) == "off")

work = {"is": "org-work", "name": "Work"}
trial = {"version": 1, "revision": doc["revision"], "settings": [{"target": WATCH, "base": "off", "rules": [rule("work", "on", work)]}]}
code, week = board("settings-preview", trial)
ok("trying a rule shows the week it would make and saves nothing", code == 0 and [p["answer"]["value"] for p in week] == ["on"]
   and not os.path.exists(ROOT + "/when.json") and agent_reads(WATCH, AT) == "off", week)
code, doc = board("settings-apply", saved(doc, WATCH, [rule("work", "on", work)]))
row = next(s for s in doc["settings"] if s["target"] == WATCH) if code == 0 else {}
ok("a rule on a limit is saved and reads back as it was sent", code == 0 and row["rules"][0]["when"] == {"all": [{"account": work}]}
   and row["plain"] == "off", doc)
ok("the preview holds for the week, assuming nobody switches", [p["answer"]["value"] for p in row.get("preview", [])] == ["on"], row)
ok("on that account agents read the rule's value", agent_reads(WATCH, AT + 1) == "on", agent_reads(WATCH, AT + 1))
sign_in("org-home")
ok("a minute after switching accounts they read the plain value", agent_reads(WATCH, AT + 60) == "off", agent_reads(WATCH, AT + 60))
sign_in(None)
ok("signed out, the plain value stands", agent_reads(WATCH, AT + 120) == "off")
sign_in("org-work")
tick(AT + 180)
ok("and switching back brings the rule back on the next minute", agent_reads(WATCH, AT + 181) == "on", agent_reads(WATCH, AT + 181))

code, doc = board("settings-apply", saved(doc, "ops.usage5h_amber_pct", [rule("early", "60", {"not": "org-home"})]), AT + 200)
ok("a number outside the setting's range is refused", code == 2, doc)
code, doc = board("settings")
code, doc = board("settings-apply", saved(doc, "ops.usage5h_amber_pct", [rule("early", "70", {"not": "org-home"})]), AT + 200)
kept = {r["target"]: r for r in json.load(open(ROOT + "/when.json"))["rows"]}
ok("a number is stored as a number and reads back as text", code == 0 and kept["ops.usage5h_amber_pct"]["rules"][0]["value"] == 70
   and agent_reads("ops.usage5h_amber_pct", AT + 201) == "70", doc)
code, doc = board("settings-apply", saved(doc, "svc.brew_idle_hours", [rule("short", "3", work)]), AT + 202)
ok("the database timer's own read follows a rule", code == 0 and float(agent_reads("svc.brew_idle_hours", AT + 203)) == 3, doc)
code, doc = board("settings-apply", saved(doc, "svc.brew_idle_hours", []), AT + 204)
ok("saving one setting leaves the others' rules alone", kept[WATCH]["rules"][0]["id"] == "work", kept)

ok("a save made on an old reading is refused", board("settings-apply", dict(saved(doc, WATCH, []), revision=0), AT + 210)[0] == 3)
ok("what Pace keeps cannot be given rules this way", board("settings-apply", saved(doc, "ops.weekpace", [rule("x", "off", work)]), AT + 210)[0] == 2)
before = agent_reads("git.push_main", AT + 210)
code, doc = board("settings-apply", saved(doc, "git.push_main", [rule("x", "block", work)]), AT + 211)
ok("a rule on a permission is what agents read", code == 0 and before != "block" and agent_reads("git.push_main", AT + 212) == "block", doc)
code, doc = board("settings-apply", saved(doc, "git.push_main", []), AT + 213)
ok("and taking it off gives the permission back", code == 0 and agent_reads("git.push_main", AT + 214) == before, doc)
code, doc = board("settings-apply", saved(doc, WATCH, []), AT + 220)
ok("taking the last rule off gives the setting back to its switch", code == 0 and agent_reads(WATCH, AT + 221) == "off", doc)



def by_hand(target, rules, at, base=None):
    """A row as the engine's own command writes it, outside the app."""
    doc = json.load(open(ROOT + "/when.json"))
    doc["rows"] = [r for r in doc["rows"] if r["target"] != target]
    if rules is not None:
        doc["rows"].append({"id": "hand." + target, "target": target, "scope": "global", "rules": rules, **({"base": base} if base else {})})
    doc["revision"] += 1
    with open(ROOT + "/when.json", "w") as f:
        json.dump(doc, f)
    os.remove(ROOT + "/when.answers.json")
    tick(at)


def setting(doc, target):
    return next(s for s in doc["settings"] if s["target"] == target)


by_hand("git.push", [rule("x", "allow", work)], AT + 230, "block")
code, doc = board("settings", at=AT + 231)
ok("a fallback kept with the rules is the plain value shown", code == 0 and setting(doc, "git.push")["plain"] == "block", doc)
code, doc = board("settings-apply", saved(doc, "git.push", [dict(rule("x", "allow", work), enabled=False)]), AT + 231)
ok("and turning its exception off leaves the block standing", code == 0 and agent_reads("git.push", AT + 232) == "block", agent_reads("git.push", AT + 232))
code, doc = board("settings-apply", saved(doc, "git.push", []), AT + 233)
ok("so does taking the exception away", code == 0 and agent_reads("git.push", AT + 234) == "block", agent_reads("git.push", AT + 234))

full = {"id": "full", "enabled": True, "value": "block", "when": {"all": [{"meter": {"id": "codex.week", "gt": 80}}]}}
with open(ROOT + "/policy.json", "w") as f:
    json.dump({"global": {"git.push": {"value": "block"}, WATCH: {"value": "off"}}, "projects": {}}, f)
by_hand("git.push", [full, {"id": "open", "enabled": True, "value": "allow"}], AT + 240)
code, doc = board("settings", at=AT + 240)
now = setting(doc, "git.push")["preview"][0]["answer"]["value"]
ok("with no reading for the first rule, the week shows what agents read", now == agent_reads("git.push", AT + 241) == "block", (now, agent_reads("git.push", AT + 241)))

most = {"all": [{"meter": {"id": "codex.week", "lte": 80}}]}
by_hand("git.push", [{"id": "most", "enabled": True, "value": "block", "when": most}], AT + 245)
code, doc = board("settings", at=AT + 245)
ok("a limit that takes in its own number is drawn and saved as it was", code == 0 and not setting(doc, "git.push")["locked"]
   and setting(doc, "git.push")["rules"][0]["when"] == most
   and board("settings-apply", saved(doc, "git.push", setting(doc, "git.push")["rules"]), AT + 246)[0] == 0, doc)
by_hand("git.push", [{"id": "later", "enabled": True, "value": "block", "when": {"all": [{"from": AT}]}}], AT + 250)
code, doc = board("settings", at=AT + 250)
ok("a rule the app cannot draw is marked, and every other setting still loads", code == 0 and setting(doc, "git.push")["locked"]
   and setting(doc, "git.push")["preview"][0]["answer"]["value"] == "block" and len(setting(doc, "ops.usage5h_amber_pct")["rules"]) == 1, doc)
ok("and is not written over", board("settings-apply", saved(doc, "git.push", []), AT + 251)[0] == 2)
by_hand("git.push", None, AT + 252)


def owner_sets(*words, at):
    """The owner's own switch, which writes the policy store."""
    return subprocess.run(["bash", POL + "/pol.sh", *words], text=True, capture_output=True, env=dict(ENV, POL_NOW=str(at))).returncode


def policy(**entry):
    with open(ROOT + "/policy.json", "w") as f:
        json.dump({"global": {"git.push": entry, WATCH: {"value": "off"}}, "projects": {}}, f)


def meter(id_, percent, resets, at, **more):
    with open(os.path.join(HOME, ".claude", "facts", "now", id_ + ".json"), "w") as f:
        json.dump({"shape": 1, "state": "good", "value": percent, "at": at, "good_until": at + 600, "resets_at": resets, "more": more}, f)


def week(doc, target="git.push"):
    return [p["answer"]["value"] for p in setting(doc, target)["preview"]]


away = rule("away", "allow", {"is": "org-home", "name": "Home"})
policy(value="allow")
by_hand("git.push", [away], AT + 300, "allow")
owner_sets("set", "git.push", "block", "--global", at=AT + 301)
code, doc = board("settings", at=AT + 302)
ok("blocking a setting on its own switch stands, whatever value its rules had kept", agent_reads("git.push", AT + 302) == "block"
   and setting(doc, "git.push")["plain"] == "block" and len(setting(doc, "git.push")["rules"]) == 1, agent_reads("git.push", AT + 302))
code, doc = board("settings-apply", saved(doc, "git.push", []), AT + 303)
ok("and still stands when its last rule is taken off", code == 0 and agent_reads("git.push", AT + 304) == "block")

over80 = {"id": "full", "enabled": True, "value": "block", "when": {"all": [{"meter": {"id": "claude.week", "gte": 80}}]}}
here = rule("here", "allow", work)
policy(value="allow")
by_hand("git.push", [over80, here], AT + 310, "block")
trial = {"version": 1, "revision": 0, "settings": [{"target": "git.push", "base": "block", "rules": [over80, here]}]}
code, tried = board("settings-preview", trial, AT + 311)
ok("with a reading missing, a tried rule shows what agents will read", tried[0]["answer"]["value"] == agent_reads("git.push", AT + 311), tried)

later = {"id": "hour", "enabled": True, "value": "block", "when": {"any": [{"account": {"is": "org-home", "name": "Home"}}, {"until": AT + 4000}]}}
by_hand("git.push", [later], AT + 320)
code, doc = board("settings", at=AT + 320)
ok("an end time inside an or is left to whoever wrote it", setting(doc, "git.push")["locked"] and agent_reads("git.push", AT + 321) == "block", setting(doc, "git.push"))
by_hand("git.push", None, AT + 322)
code, doc = board("settings", at=AT + 322)
ok("and the app cannot send one", board("settings-apply", saved(doc, "git.push", [later]), AT + 323)[0] == 2)

by_hand("git.push", [dict(over80, when={"all": [{"meter": {"id": "codex.week", "lte": 80.5}}]})], AT + 330)
code, doc = board("settings", at=AT + 330)
ok("a decimal limit is left to whoever wrote it, and the rest still loads", code == 0 and setting(doc, "git.push")["locked"], doc)

meter("codex.week", 40, AT + 400000, AT + 340)
policy(value="block")
opened = {"id": "opened", "enabled": True, "value": "block", "when": {"reset": {"id": "codex.week", "edge": "end", "offset_s": 3600, "test": "from"}}}
by_hand("git.push", [opened, here], AT + 340)
code, doc = board("settings", at=AT + 341)
ok("a fresh reading that lacks what a rule asks about counts as none", week(doc)[0] == agent_reads("git.push", AT + 341) == "block", week(doc))

policy(value="block", until=AT + 4000, then="allow")
by_hand("git.push", [away], AT + 350)
code, doc = board("settings", at=AT + 350)
ok("the week follows a switch that is due to change by itself", week(doc) == ["block", "allow"] and setting(doc, "git.push")["preview"][1]["start"] == AT + 4000
   and agent_reads("git.push", AT + 351) == "block" and agent_reads("git.push", AT + 4001) == "allow", setting(doc, "git.push")["preview"])
by_hand("git.push", None, AT + 360)

entry = {"id": "t1", "target": "appetite.claude.fable", "scope": "global", "about": "Fable", "words": "", "base": "usual",
         "rules": [rule("home", "less", {"is": "org-home", "name": "Home"})]}
code, whole = board("list", at=AT + 230)
code, whole = board("apply", dict(version=1, revision=whole["revision"], legacy_stamp=whole["legacy_stamp"], rows=[entry]), AT + 230)
ok("Appetite keeps an account rule too, and leaves the settings' rules alone", code == 0 and whole["rows"][0]["rules"][0]["when"] == entry["rules"][0]["when"]
   and any(r["target"] == "ops.usage5h_amber_pct" for r in json.load(open(ROOT + "/when.json"))["rows"]), whole)
topic = json.load(open(ROOT + "/when.json"))
for r in topic["rows"]:
    if r["target"] == "appetite.claude.fable":
        r["rules"] = [{"id": "odd", "enabled": True, "value": "less", "when": {"any": [{"account": {"is": "org-home", "name": "Home"}}, {"until": AT + 90000}]}}]
topic["revision"] += 1
with open(ROOT + "/when.json", "w") as f:
    json.dump(topic, f)
code, whole = board("list", at=AT + 370)
ok("one topic the app cannot draw leaves the rest of Appetite on screen, with the answer agents read", code == 0 and whole["previews"][0][0]["answer"]["value"] == "less", whole)
same = dict(version=1, revision=whole["revision"], legacy_stamp=whole["legacy_stamp"], rows=whole["rows"]) if code == 0 else {}
ok("a change to it is turned down", board("apply", dict(same, rows=[dict(whole["rows"][0], base="more")]), AT + 371)[0] == 2 if code == 0 else False)
ok("and saving the list keeps its rules", code == 0 and board("apply", same, AT + 372)[0] == 0
   and [r["id"] for r in next(r for r in json.load(open(ROOT + "/when.json"))["rows"] if r["target"] == "appetite.claude.fable")["rules"]] == ["odd"])


def until_reset(bound, **more):
    return dict({"id": "open", "enabled": True, "value": "allow",
                 "when": {"all": [{"reset": {"id": "claude.five_hour", "edge": "end", "test": "before", "offset_s": 0, "bound": bound}}]}}, **more)


policy(value="block")
by_hand("git.push", None, AT + 1000)
meter("claude.five_hour", 5, AT + 18900, AT + 1000, window_id="two")
code, doc = board("settings", at=AT + 1001)
code, doc = board("settings-apply", saved(doc, "git.push", [until_reset(AT + 900)]), AT + 1001)
ok("an exception applied after its reset has passed is over, not open until the next one", code == 0
   and agent_reads("git.push", AT + 1002) == "block" and not setting(doc, "git.push")["rules"][0]["enabled"], doc)
ok("one whose reset has moved to another window is turned down", board("settings-apply", saved(doc, "git.push", [until_reset(AT + 2000)]), AT + 1003)[0] == 2)
code, doc = board("settings-apply", saved(doc, "git.push", [until_reset(AT + 18600)]), AT + 1004)
ok("a reset that moved a few minutes is followed", code == 0 and setting(doc, "git.push")["rules"][0]["when"]["all"][0]["reset"]["bound"] == AT + 18900
   and agent_reads("git.push", AT + 1005) == "allow", doc)
by_hand("git.push", None, AT + 1005)
code, doc = board("settings-apply", saved(board("settings", at=AT + 1005)[1], "git.push", [until_reset(AT + 18900, enabled=False)]), AT + 1005)
off = setting(doc, "git.push")["rules"] if code == 0 else [{}]
code, doc = board("settings-apply", saved(doc, "git.push", [dict(off[0], enabled=True)]), AT + 1005)
ok("a rule saved while off and switched on later holds until the coming reset", code == 0 and setting(doc, "git.push")["rules"][0]["enabled"]
   and agent_reads("git.push", AT + 1006) == "allow", doc)
nap = {"until": AT + 18900, "reset": "claude.five_hour"}
code, doc = board("settings-apply", saved(doc, "git.push", [rule("here", "allow", work) | {"snooze": nap}]), AT + 1006)
ok("a sleep bound to a limit keeps that limit", code == 0 and setting(doc, "git.push")["rules"][0]["snooze"] == nap, doc)
code, doc = board("settings-apply", saved(doc, "git.push", [rule("here", "allow", work) | {"snooze": {"until": AT + 4000, "reset": "claude.five_hour"}}]), AT + 1007)
ok("a sleep never runs past the time shown for it", code == 0 and setting(doc, "git.push")["rules"][0]["snooze"] == {"until": AT + 4000}, doc)
by_hand("git.push", None, AT + 1010)

print("\n%d failed" % fails)
sys.exit(bool(fails))

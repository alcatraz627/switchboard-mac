#!/usr/bin/env python3
"""Which device may open what, written as Tailscale's own rules.

Only the lines between Switchboard's two markers are ever written; the rest of the rules file, its
comments included, stays as it was. Who gets what is read from a plan, never from this file.

  tailrules.py check PLAN.json               print the new rules and what Tailscale says about them
  tailrules.py save PLAN.json --confirmed    keep the rules as they are now, then save the new ones
  tailrules.py restore FILE --confirmed      put back rules that a save kept

For the Tailscale tab, each answering {"ok": true} or {"ok": false, "error": "..."}:

  tailrules.py read                                    read the rules and note what each device may open
  tailrules.py device IP everything|nothing --confirmed
  tailrules.py app IP MACHINE PORT on|off --confirmed  one app on one machine, for a device that opens chosen apps
  tailrules.py undo --confirmed                        put back the rules from before the last change

A save is checked by Tailscale first, refused if the rules changed since they were read, and read
back afterwards. The kept rules go in SB_TAILSCALE_KEEP (default: the Switchboard state folder).

The plan: {"everything": ["100.x", ...], "chosen": {"100.y": {"100.x": [5119, 8445]}}, "tests": [...]}
Run it with the credential in TAILSCALE_CLIENT_ID and TAILSCALE_CLIENT_SECRET.
"""
import ipaddress
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = os.environ.get("SB_TAILSCALE_API", "https://api.tailscale.com/api/v2")
START, END = "// switchboard:start", "// switchboard:end"
ALLOW_ALL = re.compile(r'^[ \t]*\{"src": \["\*"\], "dst": \["\*"\], "ip": \["\*"\]\},[ \t]*$', re.M)


class Refused(Exception):
    """The new rules cannot be made safely, with the reason in plain words."""


def device(ip):
    """A single tailnet address, or a refusal: "*" or a range here would open far more than one device."""
    try:
        a = ipaddress.IPv4Address(ip)
    except ValueError:
        raise Refused(f"{ip!r} is not a device's address.")
    if a not in ipaddress.ip_network("100.64.0.0/10"):
        raise Refused(f"{ip} is not a tailnet address.")
    return str(a)


def ports(ps):
    if not ps or not all(isinstance(p, int) and not isinstance(p, bool) and 0 < p < 65536 for p in ps):
        raise Refused("A chosen app has no usable port.")
    return [f"tcp:{p}" for p in sorted(set(ps))]


def grants(plan):
    """One rule for the devices that open everything, then one per chosen device and the machine it may reach."""
    own = sorted({device(i) for i in plan.get("everything") or []})
    if not own:
        raise Refused("No device would be able to open everything, which would cut off this Mac.")
    out = [{"src": own, "dst": ["*"], "ip": ["*"]}]
    for src, where in sorted((plan.get("chosen") or {}).items()):
        if device(src) in own:
            raise Refused(f"{src} is set to both everything and chosen.")
        out += [{"src": [src], "dst": [device(dst)], "ip": ports(ps)} for dst, ps in sorted(where.items())]
    return out


def block(rows, indent):
    lines = [START] + [json.dumps(r) + "," for r in rows] + [END]
    return "\n".join(indent + l for l in lines)


def rewrite(text, plan):
    """The rules file with Switchboard's part replaced. The first time, that part takes the place of the
    default rule that lets every device open everything, and a list of tests is added at the end."""
    if not plan.get("tests"):
        raise Refused("The rules need tests, so Tailscale can refuse a set that cuts a device off.")
    g, t = block(grants(plan), "\t\t"), block(plan["tests"], "\t\t")
    ours = re.compile(r"^[ \t]*" + re.escape(START) + r"$.*?^[ \t]*" + re.escape(END) + r"$", re.M | re.S)
    n = len(ours.findall(text))
    if n == 2:
        parts = iter((g, t))
        return ours.sub(lambda _: next(parts), text)
    if n or START in text or END in text:
        raise Refused("Switchboard's lines in the rules were changed by hand. Put them right on Tailscale's site first.")
    if len(ALLOW_ALL.findall(text)) != 1:
        raise Refused("The rules are no longer Tailscale's default, so they need a look before the first change.")
    if re.search(r'^[ \t]*"tests"\s*:', text, re.M):
        raise Refused("The rules already have tests of their own.")
    end = text.rstrip()
    if not end.endswith("}"):
        raise Refused("The rules file does not end as expected.")
    return ALLOW_ALL.sub(lambda _: g, end[:-1].rstrip(), count=1) + '\n\n\t"tests": [\n' + t + "\n\t],\n}\n"


def call(path, token=None, data=None, kind=None, match=None):
    h = {"Authorization": "Bearer " + token} if token else {}
    if match:
        h["If-Match"] = match
    if kind:
        h["Content-Type" if data else "Accept"] = kind
    try:
        with urllib.request.urlopen(urllib.request.Request(API + path, data=data, headers=h), timeout=20) as r:
            return r.read().decode(), r.headers.get("ETag")
    except urllib.error.HTTPError as e:
        if e.code == 412:
            raise Refused("The rules were changed elsewhere just now, so nothing was saved.")
        raise Refused(f"Tailscale answered {e.code} to {path.split('?')[0]}.")
    except OSError as e:
        raise Refused(f"Tailscale could not be reached: {getattr(e, 'reason', e)}.")


def sign_in():
    cid, secret = os.environ.get("TAILSCALE_CLIENT_ID"), os.environ.get("TAILSCALE_CLIENT_SECRET")
    if not cid or not secret:
        raise Refused("The Tailscale key is not set.")
    form = urllib.parse.urlencode({"client_id": cid, "client_secret": secret}).encode()
    return json.loads(call("/oauth/token", data=form)[0])["access_token"]


def validate(token, text):
    """None when Tailscale accepts the rules and every test in them passes, else what it said."""
    out = json.loads(call("/tailnet/-/acl/validate", token, text.encode(), "application/hujson")[0] or "{}")
    if not out:
        return None
    said = [f"{d.get('user') or d.get('src') or ''}: {'; '.join(d.get('errors') or [])}" for d in out.get("data") or []]
    return " ".join([out.get("message") or "Tailscale refused the rules."] + said)


def keep(text):
    """Write the rules as they are now beside the others kept, and say where."""
    os.makedirs(folder(), mode=0o700, exist_ok=True)
    stem, n = os.path.join(folder(), time.strftime("%Y%m%d-%H%M%S")), 1
    path = stem + ".hujson"
    while os.path.exists(path):   # two saves in one second each keep their own copy
        n += 1
        path = f"{stem}-{n}.hujson"
    with open(path, "x") as f:
        f.write(text)
    return path


def same(a, b):
    """Whether two rules files say the same thing. Tailscale lays a saved file out its own way, so
    spacing and a comma before a closing bracket do not count."""
    flat = [re.sub(r",(?=[\]}])", "", re.sub(r"\s+", "", x)) for x in (a, b)]
    return flat[0] == flat[1]


def save(token, old, tag, new):
    """Save checked rules over the ones that were read. Returns where the old ones are kept."""
    if not tag:
        raise Refused("Tailscale gave no version for the rules, so a newer edit could be lost.")
    problem = validate(token, new)
    if problem:
        raise Refused(problem)
    path = keep(old)
    call("/tailnet/-/acl", token, new.encode(), "application/hujson", match=tag)
    if not same(call("/tailnet/-/acl", token, kind="application/hujson")[0], new):
        raise Refused(f"The rules Tailscale holds are not the ones saved. The earlier rules are in {path}")
    return path


def plan_in(text):
    """What the rules say now: the plan between Switchboard's markers, or {"open": True} while Tailscale's
    default, which lets every device open everything, is still there."""
    ours = re.findall(r"^[ \t]*" + re.escape(START) + r"$(.*?)^[ \t]*" + re.escape(END) + r"$", text, re.M | re.S)
    if not ours and len(ALLOW_ALL.findall(text)) == 1:
        return {"open": True, "everything": [], "chosen": {}, "tests": []}
    if len(ours) != 2:
        raise Refused("The rules are not in a shape Switchboard wrote.")
    rows, tests = (json.loads("[" + re.sub(r",(?=\s*[\]}])", "", body.strip().rstrip(",")) + "]") for body in ours)
    plan = {"open": False, "everything": [], "chosen": {}, "tests": tests}
    for r in rows:
        if r["dst"] == ["*"]:
            plan["everything"] += r["src"]
        else:
            for src in r["src"]:
                for dst in r["dst"]:
                    plan["chosen"].setdefault(src, {})[dst] = [int(p.split(":")[1]) for p in r["ip"]]
    return plan


def opens(plan, src, dst, port):
    return src in plan["everything"] or port in plan["chosen"].get(src, {}).get(dst, [])


def changed(plan, src, mode=None, app=None):
    """The plan with one device changed, and its own tests turned to say what it may now open. Every other
    device keeps its tests, so a change that would cut one of them off is still refused by Tailscale."""
    if plan.get("open"):
        raise Refused("Your rules still let every device open everything. Save a first set before changing one device.")
    device(src)
    new = json.loads(json.dumps(plan))
    asked = [t.rsplit(":", 1) for x in new["tests"] if x["src"] == src for t in x.get("accept", []) + x.get("deny", [])]
    if app:
        dst, port, on = app
        if src in new["everything"]:
            raise Refused("This device opens everything. Set it to Nothing first, then let in the apps it needs.")
        held = new["chosen"].setdefault(src, {}).setdefault(device(dst), [])
        held[:] = sorted(set(held) | {port}) if on else [p for p in held if p != port]
        if not held:
            del new["chosen"][src][dst]
        asked.append([dst, str(port)])
    else:
        new["everything"] = [i for i in new["everything"] if i != src] + ([src] if mode == "everything" else [])
        new["chosen"].pop(src, None)
        if not new["everything"]:
            raise Refused("No device would be able to open everything, which would cut off this Mac.")
        other = next((i for i in new["everything"] if i != src), None)
        if not asked and other:
            asked = [[other, "22"]]
    if not new["chosen"].get(src, True):
        del new["chosen"][src]
    test = {"src": src}
    for dst, port in sorted({(d, int(p)) for d, p in asked}):
        test.setdefault("accept" if opens(new, src, dst, port) else "deny", []).append(f"{dst}:{port}")
    new["tests"] = [x for x in new["tests"] if x["src"] != src] + ([test] if len(test) > 1 else [])
    return new


def folder():
    return os.environ.get("SB_TAILSCALE_KEEP") or os.path.expanduser("~/Library/Application Support/Switchboard/tailscale-rules")


def note(text, before=None):
    """Write down what the rules say, for the tab to show without asking Tailscale. `before` is the copy Undo puts back."""
    path = os.path.join(folder(), "now.json")
    def brief(t):
        p = plan_in(t)
        return {k: p[k] for k in ("open", "everything", "chosen")}
    if before is None:
        # the copy Undo would put back: the one noted last, or the newest kept
        try:
            with open(path) as f:
                before = os.path.join(folder(), json.load(f)["before"]["file"])
        except (OSError, ValueError, KeyError, TypeError):
            kept = sorted(n for n in (os.listdir(folder()) if os.path.isdir(folder()) else []) if n.endswith(".hujson"))
            before = os.path.join(folder(), kept[-1]) if kept else None
    out = dict(brief(text), at=time.time(), before=None)
    if before and os.path.exists(before):
        with open(before) as f:
            old = f.read()
        if not same(old, text):
            out["before"] = dict(brief(old), file=os.path.basename(before), at=os.path.getmtime(before))
    os.makedirs(folder(), mode=0o700, exist_ok=True)
    with open(path + ".new", "w") as f:
        json.dump(out, f)
    os.replace(path + ".new", path)


def tab(a, sure):
    """The tab's own commands. Answers None, or raises Refused with why not."""
    verb = a[0]
    if verb != "read" and not sure:
        raise Refused("This changes who can open what, so it needs --confirmed.")
    token = sign_in()
    old, tag = call("/tailnet/-/acl", token, kind="application/hujson")
    if verb == "read":
        return note(old)
    if verb == "undo":
        try:
            with open(os.path.join(folder(), "now.json")) as f:
                noted = json.load(f)["before"]["file"]
            with open(os.path.join(folder(), os.path.basename(noted))) as f:
                new = f.read()
        except (OSError, ValueError, KeyError, TypeError):
            raise Refused("There is no earlier set of rules to put back.")
    elif verb == "device":
        new = rewrite(old, changed(plan_in(old), a[1], mode=a[2]))
    else:
        new = rewrite(old, changed(plan_in(old), a[1], app=(a[2], int(a[3]), a[4] == "on")))
    if same(old, new):
        return note(old)
    kept = save(token, old, tag, new)
    note(new, before=kept)


def tab_command(a):
    return (a in (["read"], ["undo"]) or (len(a) == 3 and a[0] == "device" and a[2] in ("everything", "nothing"))
            or (len(a) == 5 and a[0] == "app" and a[3].isdigit() and a[4] in ("on", "off")))


def main(a):
    sure = "--confirmed" in a
    a = [x for x in a if x != "--confirmed"]
    if tab_command(a):
        try:
            tab(a, sure)
            print(json.dumps({"ok": True}))
            return 0
        except (Refused, OSError, ValueError, KeyError) as e:
            print(json.dumps({"ok": False, "error": str(e)}))
            return 1
    if len(a) == 2 and a[0] in ("save", "restore"):
        if not sure:
            print("REFUSED This changes who can open what, so it needs --confirmed.")
            return 1
        try:
            with open(a[1]) as f:
                given = f.read()
            token = sign_in()
            old, tag = call("/tailnet/-/acl", token, kind="application/hujson")
            path = save(token, old, tag, given if a[0] == "restore" else rewrite(old, json.loads(given)))
            print(f"SAVED. The rules before this are in {path}")
            return 0
        except (Refused, OSError, ValueError) as e:
            print(f"REFUSED {e}")
            return 1
    if len(a) != 2 or a[0] != "check":
        print(__doc__)
        return 0 if a[:1] in ([], ["help"], ["-h"], ["--help"]) else 64
    try:
        with open(a[1]) as f:
            plan = json.load(f)
        token = sign_in()
        new = rewrite(call("/tailnet/-/acl", token, kind="application/hujson")[0], plan)
        print(new)
        problem = validate(token, new)
        print("REFUSED " + problem if problem else "ACCEPTED, nothing was saved")
        return 1 if problem else 0
    except (Refused, OSError, ValueError) as e:
        print(f"REFUSED {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

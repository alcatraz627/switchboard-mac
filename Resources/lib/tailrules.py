#!/usr/bin/env python3
"""Which device may open what, written as Tailscale's own rules.

Only the lines between Switchboard's two markers are ever written; the rest of the rules file, its
comments included, stays as it was. This file can write nothing to Tailscale: it makes the new text
and asks Tailscale to check it. Who gets what is read from a plan, never from this file.

  tailrules.py check PLAN.json    print the new rules and what Tailscale says about them

The plan: {"everything": ["100.x", ...], "chosen": {"100.y": {"100.x": [5119, 8445]}}, "tests": [...]}
Run it with the credential in TAILSCALE_CLIENT_ID and TAILSCALE_CLIENT_SECRET.
"""
import ipaddress
import json
import os
import re
import sys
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


def call(path, token=None, data=None, kind=None):
    h = {"Authorization": "Bearer " + token} if token else {}
    if kind:
        h["Content-Type" if data else "Accept"] = kind
    try:
        with urllib.request.urlopen(urllib.request.Request(API + path, data=data, headers=h), timeout=20) as r:
            return r.read().decode(), r.headers.get("ETag")
    except urllib.error.HTTPError as e:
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


def main(a):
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

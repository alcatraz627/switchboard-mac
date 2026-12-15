#!/usr/bin/env python3
"""Which of the owner's devices can open what on this Mac, and the csync device
list that decides it for the pages csync serves.

The Switchboard's Tailscale tab calls this. Names of devices, people and ports
come from the machine when it is asked, never from this file.

  access.py list                   JSON: devices, apps with who can open each and what checks
                                   that, what is published to the internet, each source's state
  access.py set <node-id> on|off   put a device on csync's list or take it off ("on" needs --confirmed)
  access.py undo [ids]             bring back the list as it was before the last change; when that lets devices
                                   back in, it needs their ids, comma separated, and --confirmed

A change is written whole, the old file is kept for Undo, the csync agent is restarted, and
the change counts only once the agent's log shows it loaded the list just written; if not, the
old list goes back. Every path, program and wait is a SB_ACCESS_* setting: docs/dev/access.md.
"""
import datetime
import fcntl
import glob
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time

LOG_TAIL = 600_000   # bytes read from the end of the agent's log to find its last start
MODES = ("off", "log", "enforce")


def settings():
    """Read at each call, so a test can change the environment between two calls."""
    env, home = os.environ, os.path.expanduser("~")

    def pick(name, default):
        return env.get(name) or default

    return {
        "config": pick("SB_ACCESS_CONFIG", os.path.join(home, ".config", "csync")),
        "tailscale": pick("SB_ACCESS_TAILSCALE", find_tailscale(home)),
        "lsof": pick("SB_ACCESS_LSOF", "lsof"),
        "ledger": pick("SB_ACCESS_LEDGER", os.path.join(home, ".claude", "scripts", "dev-servers", "ports.sh")),
        "restart": pick("SB_ACCESS_RESTART", f"launchctl kickstart -k gui/{os.getuid()}/com.csync.agent"),
        "log": pick("SB_ACCESS_LOG", os.path.join(home, "Library", "Logs", "csync-agent.log")),
        "port": int(pick("SB_ACCESS_PORT", "8790")),
        "agent": pick("SB_ACCESS_AGENT", "csync-agent"),
        "wait": float(pick("SB_ACCESS_WAIT", "25")),
        "unused_days": int(pick("SB_ACCESS_UNUSED", "60")),
    }


def find_tailscale(home):
    found = shutil.which("tailscale")
    if found:
        return found
    for p in (os.path.join(home, ".local", "bin", "tailscale"), "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale",
              "/Applications/Tailscale.app/Contents/MacOS/Tailscale"):
        if os.path.exists(p):
            return p
    return "tailscale"


def run(argv, timeout=10):
    """(code, stdout, stderr); code is None when the program could not start or ran out of time."""
    try:
        r = subprocess.run(argv, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout, r.stderr
    except subprocess.TimeoutExpired:
        return None, "", f"{os.path.basename(argv[0])} took longer than {timeout}s"
    except OSError as e:
        return None, "", f"{os.path.basename(argv[0])} could not start: {e.strerror or e}"


def first_line(text):
    return next((l.strip() for l in (text or "").splitlines() if l.strip()), "")


def read_json(path):
    """(data, state, detail): state is ok, missing, unreadable or invalid."""
    name = os.path.basename(path)
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except FileNotFoundError:
        return None, "missing", f"{name} does not exist"
    except OSError as e:
        return None, "unreadable", f"{name} could not be read: {e.strerror}"
    try:
        return json.loads(raw), "ok", ""
    except ValueError:
        return None, "invalid", f"{name} is not valid JSON"


def read_auth(cfg):
    """The mode csync's agent will use, as the agent works it out: anything it cannot
    read or does not know falls back to log, which refuses nobody."""
    data, state, detail = read_json(os.path.join(cfg["config"], "auth.json"))
    if state == "missing":
        return {"mode": "log", "state": "default", "detail": detail}
    if state != "ok":
        return {"mode": "log", "state": state, "detail": detail}
    mode = str(data.get("mode") or "").strip().lower() if isinstance(data, dict) else ""
    if mode == "":
        return {"mode": "log", "state": "default", "detail": "auth.json names no mode"}
    if mode not in MODES:
        return {"mode": "log", "state": "unknown-mode", "detail": f"auth.json names mode {mode!r}, which is not off, log or enforce"}
    return {"mode": mode, "state": "ok", "detail": ""}


def read_list(cfg):
    """(entries, state, detail) for devices.json. A file the agent cannot read is an empty list to it."""
    data, state, detail = read_json(os.path.join(cfg["config"], "devices.json"))
    if state == "missing":
        return [], "missing", detail
    if state != "ok":
        return [], state, detail
    rows = data.get("devices") if isinstance(data, dict) else None
    if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
        return [], "invalid", "devices.json has no list of devices"
    return rows, "ok", ""


def listed_nodes(entries):
    return {str(e.get("node") or "").strip() for e in entries} - {""}


def loaded_by_agent(cfg):
    """What the running agent says it loaded, from its last start line in the log."""
    try:
        size = os.path.getsize(cfg["log"])
        with open(cfg["log"], "rb") as f:
            f.seek(max(0, size - LOG_TAIL))
            tail = f.read().decode("utf-8", "replace")
    except OSError:
        return None
    hits = re.findall(r"device check: mode (\w+), (\d+) allowlisted device\(s\)", tail)
    return {"mode": hits[-1][0], "count": int(hits[-1][1])} if hits else None


BACKEND = {"running": "running", "stopped": "stopped", "needslogin": "needs-login",
           "needsmachineauth": "needs-approval", "starting": "starting", "nostate": "starting"}


def short_dns(dns):
    return (dns or "").rstrip(".").split(".")[0]


def parse_time(text):
    """Epoch seconds from Tailscale's timestamp, or None for its "never" value."""
    if not text or text.startswith("0001"):
        return None
    try:
        t = datetime.datetime.fromisoformat(re.sub(r"\.\d+", "", text).replace("Z", "+00:00"))
    except ValueError:
        return None
    return t.timestamp()


def read_tailscale(cfg):
    """(status, devices, this Mac's device or None): status["state"] is one of running, stopped,
    needs-login, needs-approval, starting, missing, unreachable, unreadable."""
    code, out, err = run([cfg["tailscale"], "status", "--json"], timeout=8)
    if code is None and not os.path.exists(cfg["tailscale"]) and shutil.which(cfg["tailscale"]) is None:
        return {"state": "missing", "detail": "Tailscale is not installed"}, [], None
    if code != 0:
        return {"state": "unreachable", "detail": first_line(err) or "Tailscale did not answer"}, [], None
    try:
        data = json.loads(out)
    except ValueError:
        return {"state": "unreadable", "detail": "Tailscale's answer could not be read"}, [], None
    state = BACKEND.get(str(data.get("BackendState") or "").lower(), str(data.get("BackendState") or "unknown").lower())
    me = data.get("Self") or {}
    users = data.get("User") or {}
    suffix = str(data.get("MagicDNSSuffix") or "")
    cutoff = time.time() - cfg["unused_days"] * 86400

    def person(uid):
        u = users.get(str(uid)) or {}
        return {"login": u.get("LoginName") or "", "name": u.get("DisplayName") or u.get("LoginName") or ""}

    def device(p, is_self):
        dns = p.get("DNSName") or ""
        host = (p.get("HostName") or "").strip()
        name = short_dns(dns) or host
        seen = parse_time(p.get("LastSeen"))
        online = bool(p.get("Online")) or is_self
        expired = bool(p.get("Expired"))
        return {
            "node": p.get("ID") or "",
            "name": name,
            "title": host if host and host.lower() != "localhost" else name,
            "os": p.get("OS") or "",
            "owner": person(p.get("UserID")),
            "mine": p.get("UserID") == me.get("UserID"),
            "shared_in": bool(suffix and dns and not dns.rstrip(".").endswith("." + suffix)),
            "self": is_self,
            "online": online,
            "last_seen": seen,
            "expired": expired,
            "unused": not online and not is_self and (expired or (seen is not None and seen < cutoff)),
            "ips": [i for i in p.get("TailscaleIPs") or [] if "." in i],
        }

    devices = [device(me, True)] if me.get("ID") else []
    # A sharee node is one Tailscale itself runs for Funnel; it is not a device of the owner's.
    devices += [device(p, False) for p in (data.get("Peer") or {}).values() if p.get("ID") and not p.get("ShareeNode")]
    devices.sort(key=lambda d: (not d["self"], not d["mine"], d["shared_in"], not d["online"], d["title"].lower()))
    status = {"state": state, "detail": "", "suffix": suffix, "ips": [i for i in me.get("TailscaleIPs") or [] if "." in i]}
    return status, devices, (devices[0] if devices and devices[0]["self"] else None)


def read_serve(cfg):
    """(state, detail, entries): what Tailscale Serve and Funnel publish, one entry per external port."""
    code, out, err = run([cfg["tailscale"], "serve", "status", "--json"], timeout=8)
    if code != 0:
        return "unreadable", first_line(err) or "Tailscale Serve did not answer", []
    try:
        data = json.loads(out or "{}")
    except ValueError:
        return "unreadable", "Tailscale Serve's answer could not be read", []
    funnel = {k for k, v in (data.get("AllowFunnel") or {}).items() if v}
    entries = {}
    for key, tcp in (data.get("TCP") or {}).items():
        target = tcp.get("TCPForward") or ""
        entries[int(key)] = {"port": int(key), "kind": "tcp", "targets": [{"path": "", "to": target_port(target)}] if target else []}
    for host_port, web in (data.get("Web") or {}).items():
        port = int(host_port.rsplit(":", 1)[1])
        e = entries.setdefault(port, {"port": port, "kind": "web", "targets": []})
        e["kind"] = "web"
        for path, h in (web.get("Handlers") or {}).items():
            e["targets"].append({"path": path, "to": target_port(h.get("Proxy") or "")})
    for host_port in funnel:
        port = int(host_port.rsplit(":", 1)[1])
        entries.setdefault(port, {"port": port, "kind": "tcp", "targets": []})
    for p, e in entries.items():
        e["public"] = any(hp.rsplit(":", 1)[1] == str(p) for hp in funnel)
    return "ok", "", sorted(entries.values(), key=lambda e: e["port"])


def target_port(text):
    m = re.search(r":(\d+)(?:/|$)", text or "")
    return int(m.group(1)) if m else None


WILDCARD = ("*", "0.0.0.0", "::")


def tailnet_address(host):
    """True for an address in Tailscale's own range (100.64.0.0/10 or fd7a:115c:a1e0::/48)."""
    if host.lower().startswith("fd7a:115c:a1e0:"):
        return True
    parts = host.split(".")
    return len(parts) == 4 and parts[0] == "100" and parts[1].isdigit() and 64 <= int(parts[1]) <= 127


def read_listeners(cfg):
    """(state, detail, listeners): each a dict of process, port and where it listens."""
    code, out, err = run([cfg["lsof"], "-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"], timeout=10)
    if code is None or (code != 0 and not out.strip()):
        return "unreadable", first_line(err) or "lsof could not list the listening ports", []
    found, proc, pid = [], "", 0
    for line in out.splitlines():
        if line.startswith("p"):
            pid = int(line[1:]) if line[1:].isdigit() else 0
        elif line.startswith("c"):
            proc = line[1:]
        elif line.startswith("n") and ":" in line:
            host, _, port = line[1:].rpartition(":")
            if port.isdigit():
                found.append({"pid": pid, "process": proc, "host": host.strip("[]"), "port": int(port)})
    return "ok", "", found


def read_apps(cfg):
    """(state, detail, names, expected): the csync app files give each port a title and say which
    ports csync is meant to serve to the tailnet."""
    names, expected, problems = {}, {}, []
    for path in sorted(glob.glob(os.path.join(cfg["config"], "apps", "*.json"))):
        data, state, detail = read_json(path)
        if state != "ok" or not isinstance(data, dict):
            problems.append(detail or f"{os.path.basename(path)} is not an app file")
            continue
        title = data.get("title") or data.get("name") or os.path.basename(path)[:-5]
        for key in ("port", "webPort"):
            if isinstance(data.get(key), int) and data[key] > 0:
                names.setdefault(data[key], title)
        if data.get("web") and isinstance(data.get("webPort"), int) and data["webPort"] > 0:
            expected[data["webPort"]] = title
    if not os.path.isdir(os.path.join(cfg["config"], "apps")):
        return "missing", "csync has no apps folder", names, expected
    return ("unreadable", "; ".join(problems), names, expected) if problems else ("ok", "", names, expected)


def read_ledger(cfg):
    """port -> name from the dev-server port ledger, when it is there."""
    if not os.path.exists(cfg["ledger"]):
        return {}
    code, out, _ = run(["bash", cfg["ledger"], "list"], timeout=10)
    names = {}
    for line in out.splitlines() if code == 0 else []:
        cols = line.split("\t")
        if len(cols) >= 4 and cols[0].isdigit() and "EXPIRED" not in cols[3]:
            names[int(cols[0])] = cols[3].split(" expires:")[0]
    return names


def build(cfg):
    ts, devices, me = read_tailscale(cfg)
    auth = read_auth(cfg)
    entries, list_state, list_detail = read_list(cfg)
    listed = listed_nodes(entries)
    enforcing = auth["mode"] == "enforce"
    loaded = loaded_by_agent(cfg)
    csync = {
        "mode": auth["mode"], "state": auth["state"], "detail": auth["detail"],
        "list_state": list_state, "list_detail": list_detail, "count": len(listed),
        # the agent refuses a caller only in enforce mode, and an unreadable list refuses everyone
        "refuses": enforcing,
        "lockout": enforcing and (list_state in ("unreadable", "invalid") or not listed),
        "loaded": loaded,
        "in_sync": None if loaded is None else (loaded["mode"] == auth["mode"] and loaded["count"] == len(listed)),
    }
    for d in devices:
        d["listed"] = d["node"] in listed
    seen = {d["node"] for d in devices}
    csync["unknown"] = [{"node": str(e.get("node")), "name": str(e.get("name") or "")}
                        for e in entries if str(e.get("node") or "").strip() and str(e.get("node")).strip() not in seen]

    l_state, l_detail, listeners = read_listeners(cfg)
    a_state, a_detail, titles, expected = read_apps(cfg)
    ledger = read_ledger(cfg)
    s_state, s_detail, serve = read_serve(cfg) if ts["state"] not in ("missing", "unreachable") else ("unreadable", ts["detail"], [])

    by_port = {}
    for l in listeners:
        reach = "lan" if l["host"] in WILDCARD else "tailnet" if tailnet_address(l["host"]) else None
        if reach is None:
            continue
        # a listener bound to the tailnet address answers before one bound to everything
        if l["port"] not in by_port or (reach == "tailnet" and by_port[l["port"]]["reach"] == "lan"):
            by_port[l["port"]] = dict(l, reach=reach)
    ports = set(by_port) | set(expected)
    serve_to = {}
    for e in serve:
        for t in e["targets"]:
            if t["to"]:
                serve_to.setdefault(t["to"], []).append({"port": e["port"], "path": t["path"], "public": e["public"]})

    # who can open a csync page is every listed device but this Mac, whether or not Tailscale can name it now
    remote = listed - ({me["node"]} if me else set())
    apps = []
    for port in sorted(ports):
        l = by_port.get(port)
        proc = l["process"] if l else ""
        # csync's list guards a port only while csync's own agent holds it
        via_csync = (proc == cfg["agent"]) if l else (port in expected)
        name = titles.get(port) or ledger.get(port) or proc or f"port {port}"
        if via_csync and enforcing and serve_to.get(port):
            # Serve reaches the agent from this Mac, and the agent never checks a caller on loopback
            who, guard = None, "csync-serve"
        elif via_csync and enforcing:
            who, guard = sorted(remote), "csync"
        else:
            who, guard = None, "csync-" + auth["mode"] if via_csync else None
        apps.append({
            "port": port, "name": name, "process": proc, "listening": l is not None,
            "known": port in titles or port in ledger or port in expected or port in serve_to or proc == cfg["agent"],
            "reach": l["reach"] if l else "tailnet",
            "lan": bool(l and l["reach"] == "lan"),
            "via_csync": via_csync,
            "guard": guard,          # csync: its list decides; csync-log or csync-off: it would, but refuses nobody; csync-serve: Serve skips it; None: nothing here
            "open_to": "listed" if who is not None else "any",
            "who": who,
            "serve": serve_to.get(port, []),
        })
    public = [{"port": e["port"], "kind": e["kind"], "targets": [dict(t, name=name_of(apps, t["to"])) for t in e["targets"]]}
              for e in serve if e["public"]]
    return {
        "ok": True, "read_at": time.time(), "tailscale": ts, "csync": csync, "devices": devices,
        "apps": apps, "public": public, "serve": [e for e in serve if not e["public"]],
        "sources": {"ports": {"state": l_state, "detail": l_detail}, "apps": {"state": a_state, "detail": a_detail},
                    "serve": {"state": s_state, "detail": s_detail}},
        "undo": undo_info(cfg, listed, devices), "rules": read_rules(),
    }


def read_rules():
    """What Tailscale's own rules let each device open, as tailrules.py last noted it; None before the first read."""
    folder = os.environ.get("SB_TAILSCALE_KEEP") or os.path.expanduser("~/Library/Application Support/Switchboard/tailscale-rules")
    try:
        with open(os.path.join(folder, "now.json")) as f:
            r = json.load(f)
        return r if isinstance(r, dict) and isinstance(r.get("chosen"), dict) else None
    except (OSError, ValueError):
        return None


def undo_info(cfg, listed, devices):
    """Whether Undo has an earlier list, and which devices it would let back in, so the tab can ask first."""
    none = {"available": False, "at": None, "lets_in": []}
    before = read_bytes(prev_path(cfg))
    if before is None:
        return none
    try:
        old = {str(e.get("node") or "").strip(): str(e.get("name") or "") for e in json.loads(before)["devices"]}
    except (ValueError, KeyError, TypeError, AttributeError):
        return none
    titles = {d["node"]: d["title"] for d in devices}
    return {"available": True, "at": os.path.getmtime(prev_path(cfg)),
            "lets_in": [{"node": n, "name": titles.get(n) or old[n] or n} for n in old if n and n not in listed]}


def name_of(apps, port):
    return next((a["name"] for a in apps if a["port"] == port), None)


def list_path(cfg):
    return os.path.join(cfg["config"], "devices.json")


def prev_path(cfg):
    return list_path(cfg) + ".prev"


def read_bytes(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None


def write_atomic(path, data):
    """Write whole or not at all: a temp file beside it, flushed to disk, then moved over it."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix="." + os.path.basename(path) + ".")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o644)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def put(path, data):
    """Make a file hold these bytes, or not exist when there are none."""
    if data is None:
        if os.path.exists(path):
            os.unlink(path)
    else:
        write_atomic(path, data)


def render(entries, extra):
    """The list as the file is kept: one device to a line, anything else the file held after it."""
    lines = ",\n".join("    " + json.dumps(e, ensure_ascii=False) for e in entries)
    body = ['  "devices": [\n' + lines + ("\n" if lines else "") + "  ]"]
    body += [f"  {json.dumps(k)}: {json.dumps(v, ensure_ascii=False)}" for k, v in extra.items()]
    return ("{\n" + ",\n".join(body) + "\n}\n").encode("utf-8")


def wait_for_agent(cfg, since, expect_mode, expect_count):
    """None once the agent answers and its log says it loaded this list; otherwise why not."""
    deadline = time.time() + cfg["wait"]
    up = False
    while True:
        if not up:
            try:
                socket.create_connection(("127.0.0.1", cfg["port"]), timeout=1).close()
                up = True
            except OSError:
                pass
        line = None
        try:
            with open(cfg["log"], "rb") as f:
                f.seek(since if os.path.getsize(cfg["log"]) >= since else 0)
                hits = re.findall(r"device check: mode (\w+), (\d+) allowlisted device\(s\)", f.read().decode("utf-8", "replace"))
                line = hits[-1] if hits else None
        except OSError:
            pass
        if up and line:
            if line[0] == expect_mode and int(line[1]) == expect_count:
                return None
            return f"The agent loaded {line[1]} device(s) in {line[0]} mode, not the {expect_count} in {expect_mode} mode that were saved."
        if time.time() >= deadline:
            break
        time.sleep(0.2)
    if not up:
        return "The csync agent did not answer after the restart."
    return "The csync agent's log did not show it loading the new list."


def restart(cfg):
    code, _, err = run(shlex.split(cfg["restart"]), timeout=30)
    return None if code == 0 else (first_line(err) or "the restart command failed")


def commit(cfg, new_bytes, prev_after, count):
    """Write the new list, keep the old one for Undo, restart the agent and check it loaded the list.
    Returns an error in words, or None. On any failure the old files are put back."""
    path, prev = list_path(cfg), prev_path(cfg)
    old, old_prev = read_bytes(path), read_bytes(prev)
    mode = read_auth(cfg)["mode"]
    try:
        put(prev, prev_after(old))
        write_atomic(path, new_bytes)
        since = os.path.getsize(cfg["log"]) if os.path.exists(cfg["log"]) else 0
        problem = restart(cfg)
        problem = f"The csync agent would not restart: {problem}." if problem else wait_for_agent(cfg, since, mode, count)
    except OSError as e:
        problem = f"The list could not be written: {e.strerror or e}."
    if problem is None:
        return None
    put(path, old)
    put(prev, old_prev)
    # the agent may be running on the list that failed, or not running at all, so start it on the old one
    again = restart(cfg)
    return problem + (" The old list was put back." if again is None else
                      f" The old list was put back, but the agent would not restart on it: {again}.")


def locked(cfg):
    os.makedirs(cfg["config"], exist_ok=True)
    f = open(os.path.join(cfg["config"], ".access.lock"), "a")
    fcntl.flock(f, fcntl.LOCK_EX)
    return f


def current(cfg):
    """(entries, extra keys, why not): the list as it is, or the reason it cannot be changed safely."""
    data, state, detail = read_json(list_path(cfg))
    if state == "missing":
        return [], {}, None
    if state != "ok":
        return None, None, f"{detail}. Fix the file first; changing it now could lose devices."
    if not isinstance(data, dict) or not isinstance(data.get("devices", []), list) or not all(isinstance(e, dict) for e in data.get("devices", [])):
        return None, None, "devices.json has no list of devices. Fix the file first."
    return data.get("devices", []), {k: v for k, v in data.items() if k != "devices"}, None


def set_device(cfg, node, action, confirmed):
    if not re.fullmatch(r"[A-Za-z0-9]+", node or "") or action not in ("on", "off"):
        return fail("That is not a device id and on or off.")
    if action == "on" and not confirmed:
        return fail("Letting a device in needs a confirmation first.")
    lock = locked(cfg)
    try:
        entries, extra, why = current(cfg)
        if why:
            return fail(why)
        ts, devices, me = read_tailscale(cfg)
        if me is None:
            return fail(f"{ts['detail'] or 'Tailscale is not running'}, so this Mac and the device cannot be told apart.")
        here = listed_nodes(entries)
        if action == "on":
            if node in here:
                return done(cfg, changed=False)
            known = next((d for d in devices if d["node"] == node), None)
            if known is None:
                return fail("That device is not in this tailnet.")
            entries = entries + [{"node": node, "name": known["name"]}]
        else:
            if node == me["node"]:
                return fail("This Mac stays on the list.")
            if node not in here:
                return done(cfg, changed=False)
            entries = [e for e in entries if str(e.get("node") or "").strip() != node]
            if not listed_nodes(entries):
                return fail("The list cannot be left empty.")
        err = commit(cfg, render(entries, extra), lambda old: old, len(listed_nodes(entries)))
        return fail(err) if err else done(cfg, changed=True)
    finally:
        lock.close()


def undo(cfg, agreed):
    """Bring the earlier list back. `agreed` is the devices the owner was told it lets in: the list can change
    between the question and the answer, and a yes about one device is never a yes about another."""
    lock = locked(cfg)
    try:
        before = read_bytes(prev_path(cfg))
        if before is None:
            return fail("There is no earlier list to bring back.")
        try:
            data = json.loads(before)
            old_entries = data["devices"]
            assert isinstance(old_entries, list)
        except (ValueError, KeyError, AssertionError):
            return fail("The earlier list could not be read, so it was not brought back.")
        entries, _, why = current(cfg)
        if why:
            return fail(why)
        lets_in = listed_nodes(old_entries) - listed_nodes(entries)
        if lets_in and not agreed:
            return fail("Undoing this lets a device back in, which needs a confirmation first.")
        if lets_in - agreed:
            return fail("The list changed since you were asked, so nothing was undone. Check it and try again.")
        if not listed_nodes(old_entries):
            return fail("The list cannot be left empty.")
        err = commit(cfg, before, lambda old: None, len(listed_nodes(old_entries)))
        return fail(err) if err else done(cfg, changed=True)
    finally:
        lock.close()


def done(cfg, changed):
    return {"ok": True, "changed": changed, "undo": os.path.exists(prev_path(cfg))}


def fail(why):
    return {"ok": False, "error": why}


def main():
    a = [x for x in sys.argv[1:] if x != "--confirmed"]
    confirmed = "--confirmed" in sys.argv[1:]
    cmd = a[0] if a else "help"
    cfg = settings()
    if cmd == "list":
        print(json.dumps(build(cfg)))
        return
    if cmd == "set" and len(a) == 3:
        out = set_device(cfg, a[1], a[2], confirmed)
    elif cmd == "undo" and len(a) <= 2:
        out = undo(cfg, {n for n in a[1].split(",") if n} if confirmed and len(a) == 2 else set())
    else:
        print(__doc__)
        sys.exit(0 if cmd in ("help", "-h", "--help") else 64)
    print(json.dumps(out))
    sys.exit(0 if out["ok"] else 1)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        # A crash answers in the helper's own shape, never a traceback.
        print(json.dumps({"ok": False, "error": f"Something went wrong reading device access: {e}"}))
        sys.exit(1)

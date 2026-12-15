"""Checks for Resources/lib/access.py against a scratch csync folder, a fake tailscale,
a fake lsof and a fake restart command. It never reads or writes the real csync files.

    python3 tests/access-test.py             run every check
    ACCESS_HELPER=/path/to/copy.py python3 tests/access-test.py   run them against another copy
"""
import json
import os
import socket
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.environ.get("ACCESS_HELPER") or os.path.join(HERE, "..", "Resources", "lib", "access.py")

FAKE_TS = '''#!/usr/bin/env python3
import os, sys
if os.environ.get("FAKE_TS_FAIL"):
    print(os.environ["FAKE_TS_FAIL"], file=sys.stderr); sys.exit(1)
which = "FAKE_TS_SERVE" if sys.argv[1:3] == ["serve", "status"] else "FAKE_TS_STATUS"
sys.stdout.write(open(os.environ[which]).read())
'''
FAKE_LSOF = '''#!/usr/bin/env python3
import os, sys
if os.environ.get("FAKE_LSOF_FAIL"):
    print("lsof: no", file=sys.stderr); sys.exit(1)
sys.stdout.write(open(os.environ["FAKE_LSOF"]).read())
'''
# A restart that writes the line the real agent logs when it starts, from the files it would read.
FAKE_RESTART = '''#!/usr/bin/env python3
import json, os, sys, time
cfg = os.environ["SB_ACCESS_CONFIG"]
open(os.environ["FAKE_CALLS"], "a").write("x\\n")
how = os.environ.get("FAKE_RESTART", "")
if how == "fail":
    print("launchctl: could not find service", file=sys.stderr); sys.exit(1)
if how == "silent":
    sys.exit(0)
time.sleep(float(os.environ.get("FAKE_RESTART_SLOW", "0")))
try:
    n = len(json.load(open(cfg + "/devices.json"))["devices"])
except Exception:
    n = 0
try:
    mode = json.load(open(cfg + "/auth.json")).get("mode", "log")
except Exception:
    mode = "log"
if how == "lie":
    n += 1
open(os.environ["SB_ACCESS_LOG"], "a").write(f"2026/12/15 10:00:00 device check: mode {mode}, {n} allowlisted device(s)\\n")
'''

SELF, PHONE, PI, OTHER, RELAY, SHARED, OLD = "nSELF1", "nPHONE1", "nPI1", "nOTHER1", "nRELAY1", "nSHARED1", "nOLD1"


def slurp(path, mode="r"):
    with open(path, mode) as f:
        return f.read()


def peer(node, host, user, **kw):
    p = {"ID": node, "HostName": host, "DNSName": f"{host.lower()}.tail1.ts.net.", "OS": "linux", "UserID": user,
         "Online": True, "LastSeen": "0001-01-01T00:00:00Z", "TailscaleIPs": ["100.64.0.9", "fd7a::1"]}
    p.update(kw)
    return p


def status(state="Running", peers=None):
    me = peer(SELF, "Mac", 1)
    return json.dumps({
        "BackendState": state, "MagicDNSSuffix": "tail1.ts.net", "Self": me,
        "User": {"1": {"LoginName": "me@x.test", "DisplayName": "Me"}, "2": {"LoginName": "pal@x.test", "DisplayName": "Pal"},
                 "3": {"LoginName": "far@x.test", "DisplayName": "Far"}},
        "Peer": {p["ID"]: p for p in (peers if peers is not None else [
            peer(PHONE, "Phone", 1, Online=False, LastSeen="2026-12-12T17:33:24.1Z"),
            peer(PI, "Pi", 1),
            peer(OTHER, "PalMac", 2),
            peer(RELAY, "funnel-ingress-node", 9, ShareeNode=True, DNSName=""),
            peer(SHARED, "Shared", 3, DNSName="shared.tail9.ts.net."),
            peer(OLD, "Oldwin", 1, Online=False, Expired=True, LastSeen="2025-03-06T19:37:06.1Z"),
        ])},
    })


# What lsof prints: the agent holds two pages and its own port, an app holds one itself, one port is loopback only.
LSOF = "\n".join([
    "p10", "ccsync-agent", "n100.64.0.1:5127", "n100.64.0.1:5000", "n127.0.0.1:5000", "n100.64.0.1:8790",
    "p11", "cPython", "n100.64.0.1:5400", "n127.0.0.1:5400",
    "p12", "csshd", "n*:5122",
    "p13", "cControlCenter", "n*:7000", "n*:5000",
    "p14", "cnode", "n127.0.0.1:3999",
]) + "\n"
SERVE = json.dumps({"TCP": {"10000": {"TCPForward": "localhost:5122"}, "443": {"HTTPS": True}},
                    "Web": {"me.tail1.ts.net:443": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:5000"}, "/hub": {"Proxy": "http://127.0.0.1:5400"}}},
                            "me.tail1.ts.net:8445": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:5400"}}}},
                    "AllowFunnel": {"me.tail1.ts.net:10000": True}})
APPS = {"frontdesk": {"name": "frontdesk", "title": "Frontdesk", "web": True, "webPort": 5127},
        "hub": {"name": "hub", "title": "Sessions", "web": True, "webPort": 5400, "port": 5400},
        "services": {"name": "services", "title": "Services", "web": True, "webPort": 3999}}


class Scratch(unittest.TestCase):
    """One scratch csync folder with a fake tailscale, lsof and restart, per test."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        self.cfg = os.path.join(self.dir, "csync")
        os.makedirs(os.path.join(self.cfg, "apps"))
        for name, body in (("tailscale", FAKE_TS), ("lsof", FAKE_LSOF), ("restart", FAKE_RESTART)):
            self.write(os.path.join(self.dir, name), body)
            os.chmod(os.path.join(self.dir, name), 0o755)
        self.write(os.path.join(self.dir, "status.json"), status())
        self.write(os.path.join(self.dir, "serve.json"), SERVE)
        self.write(os.path.join(self.dir, "lsof.txt"), LSOF)
        for name, app in APPS.items():
            self.write(os.path.join(self.cfg, "apps", name + ".json"), json.dumps(app))
        self.devices([SELF, PI])
        self.auth("enforce")
        self.log = os.path.join(self.dir, "agent.log")
        self.calls = os.path.join(self.dir, "calls")
        # a listening socket stands in for the agent's own port
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(8)
        self.env = {
            "PATH": os.environ["PATH"], "HOME": self.dir,
            "SB_ACCESS_CONFIG": self.cfg, "SB_ACCESS_TAILSCALE": os.path.join(self.dir, "tailscale"),
            "SB_ACCESS_LSOF": os.path.join(self.dir, "lsof"), "SB_ACCESS_LEDGER": os.path.join(self.dir, "no-ledger"),
            "SB_ACCESS_RESTART": os.path.join(self.dir, "restart"), "SB_ACCESS_LOG": self.log,
            "SB_ACCESS_PORT": str(self.sock.getsockname()[1]), "SB_ACCESS_WAIT": "3",
            "FAKE_TS_STATUS": os.path.join(self.dir, "status.json"), "FAKE_TS_SERVE": os.path.join(self.dir, "serve.json"),
            "FAKE_LSOF": os.path.join(self.dir, "lsof.txt"), "FAKE_CALLS": self.calls,
        }

    def tearDown(self):
        self.sock.close()
        self.tmp.cleanup()

    @staticmethod
    def write(path, text):
        with open(path, "w") as f:
            f.write(text)

    def devices(self, nodes):
        self.write(os.path.join(self.cfg, "devices.json"),
                   json.dumps({"devices": [{"node": n, "name": n.lower()} for n in nodes]}, indent=2) + "\n")

    def auth(self, mode):
        self.write(os.path.join(self.cfg, "auth.json"), json.dumps({"mode": mode}))

    def run_helper(self, *args, **env):
        e = dict(self.env, **env)
        return subprocess.run([sys.executable, HELPER, *args], capture_output=True, text=True, env=e, timeout=60)

    def read(self, *args, **env):
        r = self.run_helper("list", *args, **env)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    def listed(self):
        return [d["node"] for d in json.loads(slurp(os.path.join(self.cfg, "devices.json")))["devices"]]

    def restarts(self):
        return len(slurp(self.calls).split()) if os.path.exists(self.calls) else 0

    def file_bytes(self):
        return slurp(os.path.join(self.cfg, "devices.json"), "rb")


class ListTests(Scratch):
    def app(self, d, port):
        return next(a for a in d["apps"] if a["port"] == port)

    def test_normal_names_each_port_and_what_checks_it(self):
        d = self.read()
        self.assertEqual(d["tailscale"]["state"], "running")
        self.assertEqual(self.app(d, 5127)["name"], "Frontdesk")
        self.assertEqual((self.app(d, 5127)["open_to"], self.app(d, 5127)["who"]), ("listed", [PI]))
        # Sessions has a csync app file but its own server holds the port, so csync's list does not guard it
        self.assertEqual((self.app(d, 5400)["open_to"], self.app(d, 5400)["guard"]), ("any", None))
        self.assertTrue(self.app(d, 5122)["lan"])
        self.assertEqual(self.app(d, 5000)["process"], "csync-agent")   # the tailnet address wins over ControlCenter's wildcard
        self.assertEqual([p["port"] for p in d["public"]], [10000])
        self.assertEqual(d["public"][0]["targets"][0]["to"], 5122)
        self.assertEqual(self.app(d, 5000)["serve"], [{"port": 443, "path": "/", "public": False}])

    def test_a_csync_page_that_tailscale_serve_also_publishes_is_open_to_any_device(self):
        # Serve reaches the agent from loopback, which the agent never checks, so the list is no limit there
        d = self.read()
        home = self.app(d, 5000)
        self.assertEqual((home["open_to"], home["guard"], home["who"]), ("any", "csync-serve", None))
        # a csync page Serve does not publish keeps its limit, and a port another program holds is unchanged
        self.assertEqual((self.app(d, 5127)["open_to"], self.app(d, 5127)["guard"]), ("listed", "csync"))
        self.assertEqual((self.app(d, 5400)["open_to"], self.app(d, 5400)["guard"], len(self.app(d, 5400)["serve"])), ("any", None, 2))
        # in log mode the list only logs, which is the more basic fact
        self.auth("log")
        self.assertEqual(self.app(self.read(), 5000)["guard"], "csync-log")

    def test_a_port_only_loopback_can_reach_is_left_out_and_a_stopped_app_stays(self):
        d = self.read()
        # 3999 is loopback only here, so it cannot be opened from the tailnet, yet csync is meant to serve it
        self.assertFalse(self.app(d, 3999)["listening"])

    def test_devices_leave_out_funnel_relays_and_mark_shared_in_and_unused(self):
        by = {x["node"]: x for x in self.read()["devices"]}
        self.assertNotIn(RELAY, by)
        self.assertTrue(by[SHARED]["shared_in"] and not by[PI]["shared_in"])
        self.assertTrue(by[OLD]["unused"] and not by[PHONE]["unused"])
        self.assertEqual((by[OTHER]["owner"]["name"], by[OTHER]["mine"], by[PI]["mine"]), ("Pal", False, True))
        self.assertTrue(by[PI]["listed"] and not by[PHONE]["listed"])

    def test_tailscale_stopped_unreachable_and_missing_are_three_states(self):
        self.write(os.path.join(self.dir, "status.json"), status("Stopped", peers=[]))
        d = self.read()
        self.assertEqual(d["tailscale"]["state"], "stopped")
        # who can open a page is still the listed devices, even while Tailscale cannot name them
        self.assertEqual(self.app(d, 5127)["who"], [PI])
        d = self.read(FAKE_TS_FAIL="failed to connect to local Tailscale service")
        self.assertEqual((d["tailscale"]["state"], d["tailscale"]["detail"]), ("unreachable", "failed to connect to local Tailscale service"))
        self.assertEqual(self.read(SB_ACCESS_TAILSCALE=os.path.join(self.dir, "nope"))["tailscale"]["state"], "missing")

    def test_log_and_off_mode_say_the_list_refuses_nobody(self):
        for mode in ("log", "off"):
            self.auth(mode)
            d = self.read()
            self.assertEqual((d["csync"]["mode"], d["csync"]["refuses"]), (mode, False))
            self.assertEqual((self.app(d, 5127)["open_to"], self.app(d, 5127)["guard"]), ("any", "csync-" + mode))

    def test_an_auth_file_that_is_missing_unreadable_or_odd_is_its_own_state_and_refuses_nobody(self):
        path = os.path.join(self.cfg, "auth.json")
        os.unlink(path)
        self.assertEqual(self.read()["csync"]["state"], "default")
        self.write(path, "{nope")
        self.assertEqual(self.read()["csync"]["state"], "invalid")
        self.write(path, '{"mode": "block"}')
        d = self.read()["csync"]
        self.assertEqual((d["state"], d["mode"], d["refuses"]), ("unknown-mode", "log", False))
        self.write(path, '{"mode": "enforce"}')
        os.chmod(path, 0)
        try:
            self.assertEqual(self.read()["csync"]["state"], "unreadable")
        finally:
            os.chmod(path, 0o644)

    def test_a_device_list_the_agent_cannot_read_is_a_lockout_not_an_empty_list(self):
        path = os.path.join(self.cfg, "devices.json")
        self.write(path, "{nope")
        d = self.read()
        self.assertEqual((d["csync"]["list_state"], d["csync"]["lockout"]), ("invalid", True))
        self.assertEqual(self.app(d, 5127)["who"], [])
        os.chmod(path, 0o644)
        os.unlink(path)
        self.assertEqual(self.read()["csync"]["list_state"], "missing")

    def test_a_listed_device_tailscale_does_not_know_is_reported(self):
        self.devices([SELF, "nGONE1"])
        self.assertEqual([u["node"] for u in self.read()["csync"]["unknown"]], ["nGONE1"])

    def test_a_failed_port_read_is_its_own_state(self):
        d = self.read(FAKE_LSOF_FAIL="1")
        self.assertEqual(d["sources"]["ports"]["state"], "unreadable")

    def test_the_agents_log_says_whether_it_runs_the_list_on_disk(self):
        self.write(self.log, "2026/12/15 09:00:00 device check: mode enforce, 2 allowlisted device(s)\n")
        self.assertTrue(self.read()["csync"]["in_sync"])
        self.devices([SELF, PI, PHONE])
        self.assertFalse(self.read()["csync"]["in_sync"])


class ChangeTests(Scratch):
    def test_turning_a_device_on_then_off_changes_the_file_restarts_once_each_and_undo_brings_it_back(self):
        before = self.file_bytes()
        r = self.run_helper("set", PHONE, "on", "--confirmed")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.listed(), [SELF, PI, PHONE])
        self.assertEqual(self.restarts(), 1)
        self.assertEqual(json.loads(slurp(os.path.join(self.cfg, "devices.json")))["devices"][2], {"node": PHONE, "name": "phone"})
        self.assertEqual((self.read()["undo"]["available"], self.read()["undo"]["lets_in"]), (True, []))
        undone = self.run_helper("undo")      # takes a device out, so no confirmation is asked
        self.assertEqual(undone.returncode, 0, undone.stdout)
        self.assertEqual(self.file_bytes(), before)
        self.assertEqual(self.restarts(), 2)
        self.assertFalse(self.read()["undo"]["available"])
        self.assertEqual(self.run_helper("set", PI, "off").returncode, 0)
        self.assertEqual(self.listed(), [SELF])
        self.assertEqual(self.restarts(), 3)

    def test_letting_a_device_in_asks_first_and_taking_one_out_does_not(self):
        r = self.run_helper("set", PHONE, "on")
        self.assertEqual((r.returncode, self.restarts(), self.listed()), (1, 0, [SELF, PI]))
        self.assertIn("confirmation", json.loads(r.stdout)["error"])
        self.assertEqual(self.run_helper("set", PI, "off").returncode, 0)

    def test_undo_of_a_removal_lets_the_device_back_in_so_it_asks_first(self):
        self.assertEqual(self.run_helper("set", PI, "off").returncode, 0)
        self.assertEqual([x["node"] for x in self.read()["undo"]["lets_in"]], [PI])
        self.assertEqual(self.run_helper("undo").returncode, 1)
        self.assertEqual(self.listed(), [SELF])
        self.assertEqual(self.run_helper("undo", "--confirmed").returncode, 1)      # a yes that names no device
        self.assertEqual(self.run_helper("undo", PI, "--confirmed").returncode, 0)
        self.assertEqual(self.listed(), [SELF, PI])

    def test_a_yes_about_one_device_never_lets_another_in(self):
        self.devices([SELF, PI, PHONE])
        self.assertEqual(self.run_helper("set", PHONE, "off").returncode, 0)
        # the owner is asked about the phone; the Pi is taken out before the answer arrives
        self.assertEqual(self.run_helper("set", PI, "off").returncode, 0)
        r = self.run_helper("undo", PHONE, "--confirmed")
        self.assertEqual((r.returncode, self.listed()), (1, [SELF]), r.stdout)

    def test_a_row_with_no_id_does_not_count_as_a_device_left_on_the_list(self):
        self.devices([PI, ""])
        r = self.run_helper("set", PI, "off")
        self.assertEqual((r.returncode, self.restarts()), (1, 0), r.stdout)

    def test_this_mac_stays_on_the_list_and_the_list_is_never_emptied(self):
        r = self.run_helper("set", SELF, "off")
        self.assertEqual((r.returncode, self.listed(), self.restarts()), (1, [SELF, PI], 0))
        self.assertIn("This Mac", json.loads(r.stdout)["error"])
        self.devices([PI])
        r = self.run_helper("set", PI, "off")
        self.assertEqual((r.returncode, self.listed()), (1, [PI]))
        self.assertIn("empty", json.loads(r.stdout)["error"])

    def test_a_device_tailscale_does_not_know_is_refused_and_one_already_there_is_a_no_op(self):
        r = self.run_helper("set", "nNOBODY1", "on", "--confirmed")
        self.assertEqual((r.returncode, self.restarts()), (1, 0))
        self.assertIn("not in this tailnet", json.loads(r.stdout)["error"])
        r = self.run_helper("set", PI, "on", "--confirmed")
        self.assertEqual((r.returncode, json.loads(r.stdout)["changed"], self.restarts()), (0, False, 0))
        self.assertEqual(self.run_helper("set", "not a node", "on", "--confirmed").returncode, 1)

    def test_a_list_that_cannot_be_read_is_left_alone(self):
        self.write(os.path.join(self.cfg, "devices.json"), "{nope")
        r = self.run_helper("set", PHONE, "on", "--confirmed")
        self.assertEqual((r.returncode, slurp(os.path.join(self.cfg, "devices.json")), self.restarts()), (1, "{nope", 0))

    def test_without_tailscale_a_change_is_refused_because_this_mac_cannot_be_told_apart(self):
        r = self.run_helper("set", PI, "off", FAKE_TS_FAIL="not running")
        self.assertEqual((r.returncode, self.listed(), self.restarts()), (1, [SELF, PI], 0))

    def failed_change_puts_the_old_file_back(self, how, expect_in_error, **env):
        before = self.file_bytes()
        r = subprocess.run([sys.executable, HELPER, "set", PHONE, "on", "--confirmed"], capture_output=True, text=True,
                           env=dict(self.env, FAKE_RESTART=how, **env), timeout=60)
        out = json.loads(r.stdout)
        self.assertEqual((r.returncode, out["ok"]), (1, False), r.stdout)
        self.assertIn(expect_in_error, out["error"])
        self.assertIn("old list was put back", out["error"])
        self.assertEqual(self.file_bytes(), before)
        self.assertFalse(os.path.exists(os.path.join(self.cfg, "devices.json.prev")))   # no Undo for a change that did not happen
        return out

    def test_a_restart_that_fails_puts_the_old_file_back(self):
        self.failed_change_puts_the_old_file_back("fail", "would not restart")
        self.assertEqual(self.restarts(), 2)   # the second one starts the agent on the old list

    def test_an_agent_that_loaded_a_different_list_than_was_saved_puts_the_old_file_back(self):
        self.failed_change_puts_the_old_file_back("lie", "loaded 4 device(s)")

    def test_an_agent_that_never_logs_its_start_puts_the_old_file_back(self):
        self.failed_change_puts_the_old_file_back("silent", "did not show it loading", SB_ACCESS_WAIT="1")

    def test_an_agent_that_does_not_answer_puts_the_old_file_back(self):
        self.sock.close()
        self.failed_change_puts_the_old_file_back("", "did not answer", SB_ACCESS_WAIT="1")

    def test_a_failed_change_leaves_the_earlier_undo_in_place(self):
        self.assertEqual(self.run_helper("set", PHONE, "on", "--confirmed").returncode, 0)
        prev = slurp(os.path.join(self.cfg, "devices.json.prev"), "rb")
        r = subprocess.run([sys.executable, HELPER, "set", PI, "off"], capture_output=True, text=True,
                           env=dict(self.env, FAKE_RESTART="fail"))
        self.assertEqual(r.returncode, 1)
        self.assertEqual(slurp(os.path.join(self.cfg, "devices.json.prev"), "rb"), prev)

    def test_two_quick_changes_in_a_row_both_land_and_undo_takes_back_only_the_last(self):
        self.assertEqual(self.run_helper("set", PHONE, "on", "--confirmed").returncode, 0)
        self.assertEqual(self.run_helper("set", OTHER, "on", "--confirmed").returncode, 0)
        self.assertEqual(self.listed(), [SELF, PI, PHONE, OTHER])
        self.assertEqual(self.run_helper("undo").returncode, 0)
        self.assertEqual(self.listed(), [SELF, PI, PHONE])

    def test_two_changes_started_together_take_turns_and_both_land(self):
        env = dict(self.env, FAKE_RESTART_SLOW="0.5")
        procs = [subprocess.Popen([sys.executable, HELPER, "set", n, "on", "--confirmed"], stdout=subprocess.PIPE, text=True, env=env)
                 for n in (PHONE, OTHER)]
        outs = [json.loads(p.communicate(timeout=60)[0]) for p in procs]
        self.assertTrue(all(o["ok"] for o in outs), outs)
        self.assertEqual(sorted(self.listed()), sorted([SELF, PI, PHONE, OTHER]))
        self.assertEqual(self.restarts(), 2)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.cfg, "devices.json")).st_mode), 0o644)


if __name__ == "__main__":
    unittest.main(verbosity=1)

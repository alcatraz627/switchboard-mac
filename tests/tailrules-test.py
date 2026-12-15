"""The Tailscale rules writer, offline: only Switchboard's lines change, and an unsafe plan is refused."""
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "Resources" / "lib"))
import tailrules as t

A, B, C = "100.64.0.1", "100.64.0.2", "100.64.0.3"
TEXT = '''// a comment of the owner's
{
	"grants": [
		{"src": ["*"], "dst": ["*"], "ip": ["*"]},
		// {"src": ["group:example"]},
	],
	"ssh": [{"action": "check"}],
}
'''


def plan(**over):
    return {"everything": [A, B], "chosen": {C: {A: [5119, 22]}}, "tests": [{"src": B, "accept": [A + ":22"]}], **over}


class Rules(unittest.TestCase):
    def test_the_first_change_replaces_allow_all_and_leaves_every_other_line(self):
        new = t.rewrite(TEXT, plan())
        self.assertFalse(t.ALLOW_ALL.search(new))
        self.assertIn(f'{{"src": ["{C}"], "dst": ["{A}"], "ip": ["tcp:22", "tcp:5119"]}},', new)
        for line in TEXT.splitlines():
            if "*" not in line:
                self.assertIn(line, new)

    def test_a_later_change_touches_only_the_marked_lines(self):
        first = t.rewrite(TEXT, plan())
        self.assertEqual(t.rewrite(first, plan()), first)
        self.assertNotIn(C, t.rewrite(first, plan(chosen={})))

    def test_a_plan_that_could_lock_out_or_open_up_is_refused(self):
        for bad in (plan(everything=[]), plan(everything=["*"]), plan(everything=["8.8.8.8"]), plan(everything=["100.64.0.0/10"]),
                    plan(chosen={C: {"*": [22]}}), plan(chosen={C: {A: []}}), plan(chosen={C: {A: ["*"]}}), plan(chosen={A: {B: [22]}}), plan(tests=[])):
            with self.assertRaises(t.Refused, msg=str(bad)):
                t.rewrite(TEXT, bad)

    def test_rules_changed_by_hand_are_left_alone(self):
        first = t.rewrite(TEXT, plan())
        for text in (TEXT.replace('"dst": ["*"]', '"dst": ["tag:x"]'), first.replace(t.END, "", 1), TEXT.replace('"ssh"', '"tests": [],\n\t"ssh"')):
            with self.assertRaises(t.Refused):
                t.rewrite(text, plan())

    def saving(self, held, problem="{}"):
        """Save new rules against a stand-in Tailscale that then holds `held`. Gives the result and what was sent."""
        sent = []

        def call(path, token=None, data=None, kind=None, match=None):
            if path.endswith("/validate"):
                return problem, None
            if data:
                sent.append((data.decode(), match))
            return held, "v1"

        with tempfile.TemporaryDirectory() as d, mock.patch.dict(os.environ, SB_TAILSCALE_KEEP=d), mock.patch.object(t, "call", call):
            try:
                return Path(t.save("token", TEXT, "v1", t.rewrite(TEXT, plan()))).read_text(), sent
            except t.Refused as e:
                return e, sent

    def test_a_save_keeps_the_old_rules_and_accepts_tailscales_own_layout(self):
        new = t.rewrite(TEXT, plan())
        kept, sent = self.saving(new.replace('"dst": ["*"]', '"dst": [\n\t\t\t"*",\n\t\t]'))
        self.assertEqual((kept, sent), (TEXT, [(new, "v1")]))

    def test_a_save_that_did_not_land_or_was_not_allowed_says_so(self):
        self.assertIn("not the ones saved", str(self.saving(TEXT)[0]))
        refused, sent = self.saving(TEXT, '{"message": "test failed"}')
        self.assertIn("test failed", str(refused))
        self.assertEqual(sent, [])

    def test_one_device_changes_and_the_others_keep_their_tests(self):
        text = t.rewrite(TEXT, plan(tests=[{"src": B, "accept": [A + ":22"]}, {"src": C, "accept": [A + ":5119"], "deny": [A + ":5127"]}]))
        now = t.plan_in(text.replace('"dst": ["*"]', '"dst": [\n\t\t\t"*",\n\t\t]'))   # as Tailscale lays it out
        self.assertEqual((now["everything"], now["chosen"]), ([A, B], {C: {A: [22, 5119]}}))
        none = t.changed(now, C, mode="nothing")
        self.assertNotIn(C, none["chosen"])
        self.assertEqual(none["tests"], [{"src": B, "accept": [A + ":22"]}, {"src": C, "deny": [A + ":5119", A + ":5127"]}])
        one = t.changed(none, C, app=(A, 5127, True))
        self.assertEqual(one["chosen"], {C: {A: [5127]}})
        self.assertEqual(one["tests"][-1], {"src": C, "accept": [A + ":5127"], "deny": [A + ":5119"]})
        self.assertEqual(t.changed(one, C, app=(A, 5127, False))["chosen"], {})
        self.assertEqual(t.changed(none, C, mode="everything")["tests"][-1]["accept"], [A + ":5119", A + ":5127"])
        for bad in (lambda: t.changed(now, A, app=(B, 22, True)), lambda: t.changed(dict(now, everything=[A]), A, mode="nothing"),
                    lambda: t.changed(now, "*", mode="everything"), lambda: t.changed(t.plan_in(TEXT), C, mode="nothing")):
            self.assertRaises(t.Refused, bad)

    def test_the_tab_changes_a_device_and_undo_puts_the_rules_back(self):
        held = {"text": t.rewrite(TEXT, plan())}

        def call(path, token=None, data=None, kind=None, match=None):
            if path.endswith("/validate"):
                return "{}", None
            if data:
                held["text"] = data.decode()
            return held["text"], "v1"

        first = held["text"]
        with tempfile.TemporaryDirectory() as d, mock.patch.dict(os.environ, SB_TAILSCALE_KEEP=d), \
                mock.patch.object(t, "call", call), mock.patch.object(t, "sign_in", lambda: "token"):
            noted = lambda: __import__("json").loads((Path(d) / "now.json").read_text())
            t.tab(["read"], False)
            self.assertIsNone(noted()["before"])
            self.assertRaises(t.Refused, t.tab, ["undo"], True)
            self.assertRaises(t.Refused, t.tab, ["device", C, "nothing"], False)
            self.assertEqual(held["text"], first)
            t.tab(["device", C, "nothing"], True)
            self.assertEqual((noted()["chosen"], noted()["before"]["chosen"]), ({}, {C: {A: [22, 5119]}}))
            t.tab(["read"], False)
            self.assertEqual(noted()["before"]["chosen"], {C: {A: [22, 5119]}})
            t.tab(["undo"], True)
            self.assertEqual(held["text"], first)
            self.assertEqual((noted()["chosen"], noted()["before"]["chosen"]), ({C: {A: [22, 5119]}}, {}))


if __name__ == "__main__":
    unittest.main()

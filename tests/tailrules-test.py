"""The Tailscale rules writer, offline: only Switchboard's lines change, and an unsafe plan is refused."""
import sys
import unittest
from pathlib import Path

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


if __name__ == "__main__":
    unittest.main()

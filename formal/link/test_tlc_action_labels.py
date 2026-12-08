"""TLC 1.7.4 drops operator arguments from DOT edge labels."""
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import link


class ChatActionLabelTests(unittest.TestCase):
    def setUp(self):
        self.doc = json.loads((link.ROOT /
            "apps/task_host/test/fixtures/formal/chat_placement.sequences.json").read_text())

    def test_every_committed_edge_and_self_loop(self):
        nodes, edges, loops = set(), set(), set()
        for path in self.doc["paths"]:
            before = self.doc["init"]
            for step in path:
                after, action, args = step["state"], step["action"], step["args"]
                expected = action + ("(" + json.dumps(args[0]) + ")" if args else "")
                self.assertEqual(link.chat_action_label(action, before, after), expected)
                self.assertEqual(link.chat_action_label(expected, before, after), expected)
                a, b = (json.dumps(s, sort_keys=True) for s in (before, after))
                nodes.update((a, b))
                edges.add((a, expected, b))
                if a == b:
                    loops.add(action)
                before = after
        self.assertEqual(len(nodes), self.doc["states"])
        self.assertEqual(len(edges), self.doc["edges"])
        self.assertIn("Ask", loops)

    def test_refuse_missing_or_conflicting_transition_evidence(self):
        before = self.doc["init"]
        after = dict(before, expanded=["overdue"])
        for label, target in [
            ("Expand", before),
            ("Expand", dict(before, expanded=["overdue", "work"])),
            ('Expand("work")', after),
            ("Expand()", after),
            ("Ask", after),
            ("Dock", before),
            ("Unknown", before),
            ("Expand", dict(after, parent="overdue")),
            ("Expand", dict(after, lost=True)),
        ]:
            with self.subTest(label=label, target=target):
                with self.assertRaises(ValueError):
                    link.chat_action_label(label, before, target)


if __name__ == "__main__":
    unittest.main()

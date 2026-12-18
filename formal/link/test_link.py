"""Unit tests for formal/link/link.py: gates, selection, path cover, parsing, scaffold."""
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import link  # noqa: E402

REPO = Path(__file__).resolve().parents[2]


class Root:
    """A temporary repository root with the files gates read."""

    def __init__(self):
        self.dir = Path(tempfile.mkdtemp())
        (self.dir / "formal/link").mkdir(parents=True)
        (self.dir / ".github/workflows").mkdir(parents=True)
        (self.dir / "formal/registry.json").write_text(json.dumps({"obligations": {}}))
        (self.dir / link.MANIFEST).write_text(json.dumps({"schema": link.SCHEMA, "links": {}}))
        shutil.copy(REPO / link.HARNESS, self.dir / link.HARNESS)
        (self.dir / link.LEAN).mkdir(parents=True)
        (self.dir / link.LEAN / "lakefile.toml").write_text('defaultTargets = ["BizKitX"]\n\n[[lean_lib]]\nname = "BizKitX"\n')

    def write(self, rel, text):
        (self.dir / rel).parent.mkdir(parents=True, exist_ok=True)
        (self.dir / rel).write_text(text)

    def cleanup(self):
        shutil.rmtree(self.dir)


class GateTest(unittest.TestCase):
    def setUp(self):
        self.root = Root()
        self.addCleanup(self.root.cleanup)

    def entry(self, stage, **over):
        e = {"app": "demo", "stage": stage, "kind": "quint", "decision": "docs/d.md",
             "contract_tests": ["apps/demo/test/c_test.exs"],
             "model": {"file": "formal/quint/obligations/demo_x.qnt", "main": "demo_x", "invariant": "obligation"},
             "sequences": {"file": "apps/demo/test/fixtures/formal/x.sequences.json", "labels": ["a"]},
             "replay": {"test": "apps/demo/test/demo/formal/x_replay_test.exs", "browser": False},
             "mutants": []}
        e.update(over)
        return e

    def test_each_stage_adds_its_gate(self):
        r = self.root
        self.assertIn("I0 needs the decision document", " ".join(link.gates("demo.x", self.entry("I0"), r.dir)))
        r.write("docs/d.md", "formal/quint/obligations/demo_x.qnt")
        self.assertEqual(link.gates("demo.x", self.entry("I0"), r.dir), [])
        self.assertIn("I1 needs contract_tests", " ".join(link.gates("demo.x", self.entry("I1"), r.dir)))
        r.write("apps/demo/test/c_test.exs", "")
        self.assertEqual(link.gates("demo.x", self.entry("I1"), r.dir), [])
        i2 = " ".join(link.gates("demo.x", self.entry("I2"), r.dir))
        self.assertIn("I2 needs the model", i2)
        r.write("formal/quint/obligations/demo_x.qnt", "module m { var done: int }")
        i2 = " ".join(link.gates("demo.x", self.entry("I2"), r.dir))
        self.assertIn("registry obligation", i2)
        self.assertIn("var label: str", i2)

    def test_replay_must_read_its_sequences_and_not_be_skipped(self):
        r = self.root
        r.write("docs/d.md", "formal/quint/obligations/demo_x.qnt")
        r.write("apps/demo/test/c_test.exs", "")
        r.write("formal/quint/obligations/demo_x.qnt", "var label: str")
        r.write("formal/registry.json", json.dumps({"obligations": {"demo.x": {"quint": {"file": "formal/quint/obligations/demo_x.qnt"}}}}))
        r.write("apps/demo/test/fixtures/formal/x.sequences.json", "{}")
        r.write("apps/demo/test/demo/formal/x_replay_test.exs", '@moduletag skip: "stage I3"\n')
        problems = " ".join(link.gates("demo.x", self.entry("I3"), r.dir))
        self.assertIn("must read x.sequences.json", problems)
        self.assertIn("still skipped", problems)
        r.write("apps/demo/test/demo/formal/x_replay_test.exs", "x.sequences.json")
        self.assertEqual(link.gates("demo.x", self.entry("I3"), r.dir), [])

    def test_mutants_need_a_unique_anchor_and_a_meaning(self):
        r = self.root
        for rel, text in [("docs/d.md", "formal/quint/obligations/demo_x.qnt"), ("apps/demo/test/c_test.exs", ""),
                          ("formal/quint/obligations/demo_x.qnt", "var label: str"),
                          ("apps/demo/test/fixtures/formal/x.sequences.json", "{}"),
                          ("apps/demo/test/demo/formal/x_replay_test.exs", "x.sequences.json"),
                          ("apps/demo/lib/x.ex", "guard()\nguard()\nonce()\n")]:
            r.write(rel, text)
        r.write("formal/registry.json", json.dumps({"obligations": {"demo.x": {"quint": {"file": "formal/quint/obligations/demo_x.qnt"}}}}))
        ms = [{"id": "twice", "file": "apps/demo/lib/x.ex", "anchor": "guard()", "replacement": "", "meaning": "m"},
              {"id": "silent", "file": "apps/demo/lib/x.ex", "anchor": "once()", "replacement": ""}]
        problems = " ".join(link.gates("demo.x", self.entry("I4", mutants=ms), r.dir))
        self.assertIn("at least 3 mutants", problems)
        self.assertIn("mutant twice: anchor occurs 2 times", problems)
        self.assertIn("mutant silent: say which rule", problems)

    def test_harness_copies_must_be_identical(self):
        r = self.root
        doc = {"links": {"demo.x": self.entry("I3")}}
        self.assertTrue(link.harness_problems(doc, r.dir))
        r.write("apps/demo/test/support/formal_link.ex", (REPO / link.HARNESS).read_text())
        self.assertEqual(link.harness_problems(doc, r.dir), [])


class SequenceTest(unittest.TestCase):
    def trace(self, *labels):
        return {"steps": [{"label": l} for l in labels]}

    def test_select_covers_each_label_cover_times_in_sampled_order(self):
        sampled = [self.trace("a"), self.trace("a", "b"), self.trace("b"), self.trace("a", "b", "c")]
        kept = link.select(sampled, ["a", "b", "c"], 1)["traces"]
        self.assertEqual(kept, [sampled[3]])
        kept = link.select(sampled, ["a", "b"], 2)["traces"]
        self.assertEqual(kept, [sampled[1], sampled[3]])
        with self.assertRaises(SystemExit):
            link.select(sampled, ["d"], 1)

    def test_cover_edges_takes_every_edge_from_init(self):
        nodes = {"0": {"s": 0}, "1": {"s": 1}, "2": {"s": 2}}
        edges = [("0", "1", "Go(\\\"x\\\")"), ("1", "2", "Go(\\\"y\\\")"), ("2", "0", "Back"), ("1", "0", "Back")]
        paths = link.cover_edges(nodes, edges, "0", 3)
        taken = [(p["action"], p["args"], p["state"]) for path in paths for p in path]
        self.assertEqual(paths[0][0], {"action": "Go", "args": ["x"], "state": {"s": 1}})
        for a, b, _ in edges:
            self.assertIn(nodes[b], [t[2] for t in taken])
        self.assertTrue(all(len(p) <= 3 for p in paths))

    def test_tla_parsing(self):
        self.assertEqual(link.tla_state('/\\\\ x = {\\"b\\", \\"a\\"}\\n/\\\\ y = TRUE\\n/\\\\ z = \\"none\\"'),
                         {"x": ["a", "b"], "y": True, "z": "none"})
        self.assertEqual(link.tla_action('Ask(\\"work\\")'), ("Ask", ["work"]))
        self.assertEqual(link.tla_action("Dock"), ("Dock", []))

    def test_itf_values(self):
        self.assertEqual(link.itf({"#set": [{"#bigint": "2"}, {"#bigint": "1"}]}), [1, 2])
        self.assertEqual(link.itf({"#map": [["p", True]]}), {"p": True})
        self.assertEqual(link.itf({"tag": "Some", "value": "x"}), "x")
        self.assertEqual(link.itf([{"price": {"#bigint": "7"}, "bound": True}]), [{"price": 7, "bound": True}])


class LeanGateTest(unittest.TestCase):
    def setUp(self):
        self.root = Root()
        self.addCleanup(self.root.cleanup)

    def test_I6_needs_a_kernel_checked_twin_its_theorems_and_agreement(self):
        r, e = self.root, {"kind": "tla", "lean": {}}
        self.assertIn("lean.module", " ".join(link.lean_problems("x", e, r.dir)))
        r.write("formal/lean/BizKitY.lean", "theorem reachable_ok : True := trivial\n")
        e["lean"] = {"module": "BizKitY", "theorem": "BizKitY.reachable_ok", "witnesses": ["BizKitY.w"],
                     "controls": ["BizKitY.c"], "agreement": "formal/link/lean/YAgreement.lean"}
        problems = " ".join(link.lean_problems("x", e, r.dir))
        self.assertIn("default target", problems)
        self.assertIn("BizKitY.w is not a theorem", problems)
        self.assertIn("lean.agreement", problems)
        r.write("formal/lean/lakefile.toml", 'defaultTargets = ["BizKitY"]\n')
        r.write("formal/lean/BizKitY.lean", "theorem reachable_ok\ntheorem w\ntheorem c\n")
        r.write("formal/link/lean/YAgreement.lean", "")
        self.assertEqual(link.lean_problems("x", e, r.dir), [])
        e["kind"] = "quint"
        self.assertIn("registry obligation must hold the twin", " ".join(link.lean_problems("x", e, r.dir)))


class ScaffoldTest(unittest.TestCase):
    def setUp(self):
        self.root = Root()
        self.addCleanup(self.root.cleanup)

    def test_new_module_starts_at_I0_and_passes_its_gate(self):
        written = link.scaffold("demo_app", "rule", tla=True, root=self.root.dir)
        for rel in written:
            text = (self.root.dir / rel).read_text()
            self.assertNotIn("{{", text, rel)
        doc = link.load(self.root.dir)
        self.assertEqual(sorted(doc["links"]), ["demo_app.rule", "demo_app.rule_ui"])
        for i, e in doc["links"].items():
            self.assertEqual(e["stage"], "I0")
            self.assertEqual(link.gates(i, e, self.root.dir), [])
        replay = (self.root.dir / "apps/demo_app/test/demo_app/formal/rule_replay_test.exs").read_text()
        self.assertIn("@moduletag skip:", replay)
        self.assertIn("rule.sequences.json", replay)
        # What the scaffolded replay reads is what the manifest generates.
        for e in doc["links"].values():
            if e["kind"] == "quint":
                self.assertIn(Path(e["sequences"]["file"]).name, (self.root.dir / e["replay"]["test"]).read_text())
        self.assertIn("module demo_app_rule_spec", (self.root.dir / "formal/quint/obligations/demo_app_rule.qnt").read_text())
        self.assertIn("namespace BizKitDemoAppRule", (self.root.dir / "formal/lean/BizKitDemoAppRule.lean").read_text())
        lake = (self.root.dir / "formal/lean/lakefile.toml").read_text()
        self.assertIn('defaultTargets = ["BizKitDemoAppRule", "BizKitX"]', lake)
        self.assertIn('name = "BizKitDemoAppRule"', lake)
        self.assertEqual(doc["links"]["demo_app.rule"]["lean"]["module"], "BizKitDemoAppRule")

    def test_new_never_overwrites(self):
        link.scaffold("demo_app", "rule", tla=False, root=self.root.dir)
        with self.assertRaises(SystemExit):
            link.scaffold("demo_app", "rule", tla=False, root=self.root.dir)
        with self.assertRaises(SystemExit):
            link.scaffold("Demo", "rule", tla=False, root=self.root.dir)


class RepositoryTest(unittest.TestCase):
    def test_the_repository_manifest_holds_at_every_stage(self):
        doc = link.load()
        self.assertEqual(doc["schema"], link.SCHEMA)
        problems = [p for i, e in doc["links"].items() for p in link.gates(i, e)] + link.harness_problems(doc)
        self.assertEqual(problems, [])


if __name__ == "__main__":
    unittest.main()

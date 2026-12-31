"""check.sh, the sameness driver, against fake quint, formal_vectors and lake: it fails closed.

The fakes take their behaviour from the environment: FAKE_<SUBCOMMAND> = runs:passing:failed[:exit]
for the shard formal_vectors writes (`none`: no shard line, `refuse`: FAIL lines and exit 1,
`refuse-ok`: FAIL lines and exit 0; FAKE_FAIL = the reason they give, by default a components
mismatch), FAKE_RELATIVE=1 prints its path relative to formal/lean,
FAKE_SHARDS names the files it writes and lists, in order (default <subcommand>_000.qnt), each
with the module <subcommand> (`-` as `_`); FAKE_REPLAY and FAKE_CERTIFY =
ok|fail|fail-ok|crash|crash-fail for itf-replay and certify (fail-ok prints FAIL lines and exits
0); FAKE_TRACES = how many traces `quint run` writes short; FAKE_VERIFY = violation|ok|crash
for `quint verify`, FAKE_INIT_VERIFY = <invariant>:ok|violation|crash,… for a `--max-steps=0` one
(default initIsLean:ok,initNot0:violation, what the init lines of quint-local and quint-reach
expect), FAKE_INIT=none for no init lines; FAKE_LIST = the lines `formal_vectors list` prints
(default `toy.fence T toy toy_spec`); FAKE_CERT =
ok|refuted|sorry|sorry-quoted|broken|mismatch|mismatch-other, what `lake env lean` makes of the
certificate (sorry: Lean 4.35's warning, sorry-quoted: older Lean's, mismatch: the registered
theorem certify names states another proposition, mismatch-other: a type mismatch on another
term). They log their calls to calls.log, `quint run` the predicates its probe module records,
and itf-replay and certify the `trace` lines they read; formal_vectors fails outside formal/lean,
and its quint-local, quint-sma and quint-reach fail unless <dir>/shape.json is a clean reading of
their method.
"""
import json
import os
import shutil
import subprocess
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FIXTURES = HERE / "fixtures"

SPEC = """module toy_spec {
  const GUARDED: bool
  var xs: Set[str]
  action init = xs' = Set()
  action add(x: str): bool = all { not(GUARDED) or xs.forall(y => y != x), xs' = xs.union(Set(x)) }
  action step = nondet x = Set("a", "b").oneOf() add(x)
  val obligation = xs.forall(a => xs.forall(b => a == b or a != b))
  val w = xs.size() < 2
}
module toy { import toy_spec(GUARDED = true).* }
module toy_control { import toy_spec(GUARDED = false).* }
"""
FAKE_QUINT = r"""#!/usr/bin/env python3
import json, os, re, shutil, sys
from pathlib import Path
log = Path(os.environ["FAKE_LOG"]); log.open("a").write("quint " + " ".join(sys.argv[1:]) + "\n")
args = dict(a.split("=", 1) for a in sys.argv[2:] if a.startswith("--") and "=" in a)
if sys.argv[1] == "test":
    runs, passing, failed, *status = map(int, re.search(r"fake ([\d:]+)", Path(sys.argv[-1]).read_text())[1].split(":"))
    print(f"  {passing} passing (1ms)")
    if failed:
        print(f"  {failed} failed")
    sys.exit(status[0] if status else 1 if failed else 0)
if sys.argv[1] == "run":
    probed = re.findall(r'"(\w+)" -> ', Path(sys.argv[-1]).read_text())
    log.open("a").write(f"probes {args['--main']}: {' '.join(probed)}\n")
    for i in range(int(args["--n-traces"]) - int(os.environ.get("FAKE_TRACES", "0"))):
        shutil.copy(os.environ["FAKE_TRACE"], args["--out-itf"].replace("{seq}", str(i)))
    print("[ok] No violation found")
if sys.argv[1] == "verify" and "--max-steps=0" in sys.argv:
    outcomes = dict(o.split(":") for o in os.environ.get("FAKE_INIT_VERIFY", "initIsLean:ok,initNot0:violation").split(","))
    mode = outcomes[args["--invariant"]]
    print({"violation": "[violation] Found an issue (1s).", "ok": "[ok] No violation found (1s)."}.get(
        mode, "error: the Apalache server is unreachable"))
    sys.exit(0 if mode == "ok" else 1)
if sys.argv[1] == "verify":
    mode = os.environ.get("FAKE_VERIFY", "violation")
    if mode == "violation":
        shutil.copy(os.environ["FAKE_WITNESS"], args["--out-itf"])
    print({"violation": "[violation] Found an issue (1s).", "ok": "[ok] No violation found (1s)."}.get(
        mode, "error: the Apalache server is unreachable"))
    sys.exit(0 if mode == "ok" else 1)
"""
FAKE_VECTORS = r"""#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
log = Path(os.environ["FAKE_LOG"]); log.open("a").write("formal_vectors " + " ".join(sys.argv[1:]) + "\n")
assert Path.cwd().parts[-2:] == ("formal", "lean"), f"formal_vectors runs in formal/lean, not {Path.cwd()}"
sub = sys.argv[1]
if sub == "list":
    print(os.environ.get("FAKE_LIST", "toy.fence T toy toy_spec").replace(";", "\n"))
elif sub.startswith("quint-"):
    if sub in ("quint-local", "quint-sma", "quint-reach"):
        # The Lean side compares the classification with its own shape: shape.py's JSON is in <dir>,
        # its reading of the row's method.
        shape = json.loads((Path(sys.argv[3]) / "shape.json").read_text())
        assert shape["rejected"] == [], shape["rejected"]
        assert shape.get("method", "local") == ("reachable" if sub == "quint-reach" else "local"), shape.get("method")
    fake = os.environ.get("FAKE_" + sub[6:].upper(), "2:2:0")
    if fake.startswith("refuse"):
        print("FAIL " + os.environ.get("FAKE_FAIL", "components: Quint's state is xs ys, Lean's xs"))
        sys.exit(0 if fake == "refuse-ok" else 1)
    if fake != "none":
        for name in os.environ.get("FAKE_SHARDS", f"{sub}_000.qnt").split():
            shard = Path(sys.argv[3]) / name
            shard.write_text(f"// fake {fake}\n")
            print(os.path.relpath(shard) if os.environ.get("FAKE_RELATIVE") else shard, sub.replace("-", "_"), fake.split(":")[0])
    if sub in ("quint-local", "quint-reach") and os.environ.get("FAKE_INIT") != "none":
        init = Path(sys.argv[3]) / "local_init.qnt"
        init.write_text("// fake init\n")
        print("verify", init, "local_init", "initIsLean", "ok")
        print("verify", init, "local_init", "initNot0", "violation")
elif sub in ("itf-replay", "certify"):
    text = sys.stdin.read().splitlines()
    assert text[0] == "# biz-kit.histories.v1", text[:1]
    log.open("a").write(f"histories {sub}: " + ", ".join(l for l in text if l.startswith("trace ")) + "\n")
    mode = os.environ.get("FAKE_" + {"itf-replay": "REPLAY", "certify": "CERTIFY"}[sub], "ok")
    if mode in ("fail", "fail-ok", "crash-fail"):
        print("FAIL trace t_0 step 1: successor differs")
    if sub == "certify" and mode == "ok":
        cert = Path(sys.argv[4]) / f"Cert_{sys.argv[3]}.lean"
        cert.write_text(os.environ.get("FAKE_CERT", "ok") + "\n" + sys.argv[5])
        print(cert)
    sys.exit({"ok": 0, "fail-ok": 0, "fail": 1}.get(mode, 3))
"""
FAKE_LAKE = r"""#!/usr/bin/env python3
import os, sys
from pathlib import Path
log = Path(os.environ["FAKE_LOG"]); log.open("a").write("lake " + " ".join(sys.argv[1:]) + "\n")
assert sys.argv[1:3] == ["env", "lean"], sys.argv
cert = Path(sys.argv[3])
mode, theorem = cert.read_text().split("\n")
mismatch = "{}:5:0: error: Type mismatch\n  {}\nhas type\n  True\nbut is expected to have type\n  False"  # Lean 4.35
print({"ok": "", "sorry": f"{cert}:3:8: warning: declaration uses `sorry`",
       "sorry-quoted": f"{cert}:3:8: warning: declaration uses 'sorry'",
       "refuted": f"error: {cert}:3:2: Tactic `decide` proved that the proposition\n  reachable w\nis false",
       "broken": f"error: {cert}:1:0: unknown module prefix 'BizKitKeyFence'",
       "mismatch": mismatch.format(cert, theorem), "mismatch-other": mismatch.format(cert, "K.exists_run")}[mode])
sys.exit(1 if mode in ("refuted", "broken", "mismatch", "mismatch-other") else 0)
"""


class CheckTest(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.root = Path(self.tmp.name) / "repo"
        for path in ("scripts/formal_registry.py", "scripts/formal_registry_audit.py",
                     "scripts/formal_registry_migrate.py", "formal/sameness/check.sh", "formal/sameness/shape.py",
                     "formal/sameness/itf.py", "formal/sameness/probe_module.py"):
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / path, self.root / path)
        (self.root / "formal/lean").mkdir()
        (self.root / "formal/quint").mkdir()
        (self.root / "formal/quint/toy.qnt").write_text(SPEC)
        bin_dir = Path(self.tmp.name) / "bin"
        bin_dir.mkdir()
        for name, text in (("quint", FAKE_QUINT), ("formal_vectors", FAKE_VECTORS), ("lake", FAKE_LAKE)):
            (bin_dir / name).write_text(text)
            (bin_dir / name).chmod(0o755)
        self.log = Path(self.tmp.name) / "calls.log"
        self.env = {**os.environ, "QUINT": str(bin_dir / "quint"), "FORMAL_VECTORS": str(bin_dir / "formal_vectors"),
                    "FAKE_LOG": str(self.log), "FAKE_TRACE": str(FIXTURES / "mbt_rust.itf.json"),
                    "FAKE_WITNESS": str(FIXTURES / "apalache.itf.json"), "RUNNER_TEMP": self.tmp.name,
                    "PATH": f"{bin_dir}:{os.environ['PATH']}"}
        self.registry()

    def tearDown(self):
        self.tmp.cleanup()

    def registry(self, budgets=(), lean_names=None, vectors=None, **sameness):
        q = {"file": "formal/quint/toy.qnt", "spec": "toy_spec", "main": "toy", "control": "toy_control",
             "invariant": "obligation", "witnesses": ["w"], "max_steps": 3}
        lean = {"modules": ["Toy"], "model_theorem": {"name": "Toy.safe", "statement": "True"},
                "witnesses": {"w": "Toy.w"}, "control": "Toy.c",
                "locality": {"step": "Toy.step_shape", "obligation": "Toy.obligation_local"}}
        s = {"method": "local", "instance": "I0", "model": "T", "quotes": [{"lean": "Toy.step", "quint": "add"}],
             "edges": {"max": 10}, "itf": {"seed": 1, "traces": 2, "steps": 2, "control_traces": 1},
             "predicates": ["obligation", "w"], "certificates": ["witnesses", "control"], **sameness}
        if s["method"] != "local":
            lean.pop("locality")
        if lean_names is not None:
            lean.pop("control")
            lean.update(lean_names)
        o = {"app": "toy", "catalog_role": "additional", "statement": "toy", "level": "agreed",
             "model_fit": "abstracted", "quint": q, "lean": lean, "sameness": s, "vacuous_conjuncts": [],
             "not_established": ["refinement"]}
        if vectors:
            o["conformance"] = {"kind": "vectors", "boundary": False, "surface": ["Toy.check/2"],
                                "test": "apps/toy/test/formal/toy_vectors_test.exs", "vectors": vectors,
                                "generator": ["formal_vectors", "gen", "toy.fence"],
                                "kernel_check": {"module": "ToyCheck", "theorem": "Toy.vectors_hold"},
                                "min": {"vectors": 1, "steps": 1, "probe_states": 1, "verdict_classes": ["ok"]},
                                "mutants": "formal/mutants/toy.fence.json"}
        lib = {}
        exec(compile((ROOT / "scripts/formal_registry.py").read_text(), "formal_registry", "exec"), lib)
        registry = {"schema": lib["SCHEMA"], "meaning": lib["MEANING"], "refinement_claimed": False,
                    "budgets": {**lib["DEFAULT_BUDGETS"], **dict(budgets)}, "obligations": {"toy.fence": o},
                    "uncovered": []}
        (self.root / "formal/registry.json").write_text(json.dumps(registry))

    def check(self, *args, cwd=None, **fakes):
        return subprocess.run(["bash", str(self.root / "formal/sameness/check.sh"), *args], capture_output=True,
                              text=True, env={**self.env, **fakes}, cwd=cwd or self.tmp.name)

    def calls(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def test_local_s1_and_s2_pass_and_are_run(self):
        result = self.check("--only", "local", "toy.fence")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        for link in ("S1", "S2"):
            self.assertEqual(0, self.check("--only", link, "toy.fence").returncode)
        subcommands = [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors")]
        self.assertEqual(["list", "quint-local", "quint-sma", "list", "quint-edges", "list", "itf-replay"],
                         [c[0] for c in subcommands])
        self.assertTrue(all("--match=^r[0-9]+$" in c for c in self.calls() if c.startswith("quint test")))

    def test_s2_walks_both_modes_seeded_and_replays_them_in_one_call(self):
        """§1.7 asks every predicate to be seen true and false: the fence keeps the obligation
        true on guarded walks, so one replay sees both modes, each trace naming its own. A walk
        takes a step past itf.steps, whose probe is of the state at itf.steps."""
        result = self.check("--only", "S2", "toy.fence")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        runs = [c.split() for c in self.calls() if c.startswith("quint run")]
        self.assertEqual([["--main=probe_guarded", "--seed=1", "--max-samples=2", "--n-traces=2", "--max-steps=3"],
                          ["--main=probe_control", "--seed=1", "--max-samples=1", "--n-traces=1", "--max-steps=3"]],
                         [[a for a in c if a.startswith(("--main=", "--seed=", "--max-samples=", "--n-traces=",
                                                         "--max-steps="))] for c in runs])
        self.assertEqual([["list"], ["itf-replay", "toy.fence"]],
                         [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors")])
        self.assertEqual(["histories itf-replay: trace t_0 guarded, trace t_1 guarded, trace t_0 control"],
                         [c for c in self.calls() if c.startswith("histories")])
        self.assertEqual(["probes probe_guarded: obligation w", "probes probe_control: obligation w"],
                         [c for c in self.calls() if c.startswith("probes")], "every registered predicate")
        self.assertIn("S2: replayed 2 guarded and 1 control walks of up to 3 steps, 6 states probed, "
                      "the deepest at step 1", result.stderr, "each fixture walk has 2 steps: its last state is unprobed")

    def test_a_shard_that_runs_other_than_the_emitted_runs_is_a_tool_error(self):
        """`quint test` that matches nothing exits 0 (D1): passing must equal emitted, neither
        fewer nor more, and a failed count from a run that exits 0 is no refutation."""
        for fake in ("3:0:0", "3:2:0", "3:2:1:0", "3:4:0"):
            with self.subTest(fake):
                result = self.check("--only", "S1", "toy.fence", FAKE_EDGES=fake)
                self.assertEqual(2, result.returncode, result.stdout)
                self.assertIn(f"{fake.split(':')[1]} of 3 runs passing", result.stderr)

    def test_a_shard_listed_twice_is_a_tool_error(self):
        """Two `quint test` processes on one file race on its log and status, and its runs
        count twice: one family could go unrun while every emitted run reports passing. A file
        is one shard whatever its lines' module and runs, and wherever its lines are."""
        for link, fakes in (("local", {"FAKE_SHARDS": "shard.qnt"}),  # one line in each manifest
                            ("local", {"FAKE_SHARDS": "shard.qnt", "FAKE_SMA": "3:3:0"}),  # other module and runs
                            ("S1", {"FAKE_SHARDS": "shard.qnt shard.qnt"}),
                            ("S1", {"FAKE_SHARDS": "a.qnt b.qnt a.qnt"})):
            with self.subTest(link, **fakes):
                self.log.unlink(missing_ok=True)
                result = self.check("--only", link, "toy.fence", **fakes)
                self.assertEqual(2, result.returncode, result.stdout)
                self.assertRegex(result.stderr, rf"TOOL ERROR: {link}: shard /\S+\.qnt is listed twice")
                self.assertEqual([], [c for c in self.calls() if c.startswith("quint test")])

    def test_a_family_formal_vectors_refuses_refutes_local_and_runs_nothing(self):
        """quint-local and quint-sma refuse a spec whose components are not Lean's, which voids
        `determined`: a refutation, as a disagreeing replay is; FAIL lines that exit 0 are none."""
        for sub, fake in (("quint-local", "FAKE_LOCAL"), ("quint-sma", "FAKE_SMA")):
            with self.subTest(sub):
                self.log.unlink(missing_ok=True)
                result = self.check("--only", "local", "toy.fence", **{fake: "refuse"})
                self.assertEqual((1, "FAIL local: components: Quint's state is xs ys, Lean's xs\n"),
                                 (result.returncode, result.stdout), result.stderr)
                self.assertEqual(["list", "quint-local", "quint-sma"][:2 + (sub == "quint-sma")],
                                 [c.split()[1] for c in self.calls() if c.startswith("formal_vectors")])
                self.assertEqual([], [c for c in self.calls() if c.startswith("quint test")])
        result = self.check("--only", "local", "toy.fence", FAKE_LOCAL="refuse-ok")
        self.assertEqual((2, ""), (result.returncode, result.stdout))
        self.assertIn("TOOL ERROR: local: formal_vectors quint-local toy.fence", result.stderr)
        every = self.check("toy.fence", FAKE_SMA="refuse")
        self.assertEqual(1, every.returncode, every.stdout + every.stderr)
        self.assertIn("S1: 2 runs in 1 shards", every.stderr, "the refused family leaves no manifest to S1")

    def test_a_shard_line_must_name_an_absolute_file(self):
        """formal_vectors runs in formal/lean: a relative path is read against another directory,
        even where it happens to resolve."""
        result = self.check("--only", "S1", "toy.fence", cwd=self.root / "formal/lean", FAKE_RELATIVE="1")
        self.assertEqual(2, result.returncode, result.stdout)
        self.assertIn("printed the shard line '../", result.stderr)

    def test_a_relative_runner_temp_still_hands_formal_vectors_absolute_paths(self):
        (Path(self.tmp.name) / "runner").mkdir()
        result = self.check("--only", "S1", "toy.fence", RUNNER_TEMP="runner")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        [edges] = [c.split() for c in self.calls() if c.startswith("formal_vectors quint-edges")]
        self.assertTrue(edges[-1].startswith(self.tmp.name + "/runner/bizkit-sameness."), edges)

    def test_s1_takes_the_edges_of_the_committed_vectors_once_the_obligation_has_them(self):
        """Without a vector link, quint-edges walks the twin; with one, it reads the committed file,
        whose edges the kernel has certified as the product's."""
        self.check("--only", "S1", "toy.fence")
        [walked] = [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors quint-edges")]
        self.assertEqual(3, len(walked), walked)
        self.log.unlink()
        self.registry(vectors="apps/toy/test/fixtures/formal/toy.vec")
        committed = self.root / "apps/toy/test/fixtures/formal/toy.vec"
        committed.parent.mkdir(parents=True)
        committed.write_text("# biz-kit.vectors.v2 obligation=toy.fence\n")
        result = self.check("--only", "S1", "toy.fence")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        [edges] = [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors quint-edges")]
        self.assertEqual((["quint-edges", "toy.fence"], str(committed)), (edges[:2], edges[3]))
        committed.unlink()
        missing = self.check("--only", "S1", "toy.fence")
        self.assertEqual(2, missing.returncode, missing.stdout)
        self.assertIn("S1: no vector file apps/toy/test/fixtures/formal/toy.vec", missing.stderr)

    def test_committed_steps_that_do_not_commute_with_the_projection_refute_s1(self):
        """quint-edges checks that each committed step commutes with the codec's projection before it
        writes a shard: its `FAIL projection: …` lines and exit 1 refute S1, and no shard runs."""
        self.registry(vectors="apps/toy/test/fixtures/formal/toy.vec")
        committed = self.root / "apps/toy/test/fixtures/formal/toy.vec"
        committed.parent.mkdir(parents=True)
        committed.write_text("# biz-kit.vectors.v2 obligation=toy.fence\n")
        reason = "projection: vector v0 step 2 `claim k1 h2` (fenced): P refuses it, yet its projected state changes"
        result = self.check("--only", "S1", "toy.fence", FAKE_EDGES="refuse", FAKE_FAIL=reason)
        self.assertEqual((1, f"FAIL S1: {reason}\n"), (result.returncode, result.stdout), result.stderr)
        [edges] = [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors quint-edges")]
        self.assertEqual(str(committed), edges[3])
        self.assertEqual([], [c for c in self.calls() if c.startswith("quint test")])

    def test_a_link_with_no_shard_is_a_tool_error(self):
        """An empty manifest would pass with 0 runs."""
        for link, fake in (("S1", {"FAKE_EDGES": "none"}), ("local", {"FAKE_SMA": "none"})):
            with self.subTest(link):
                result = self.check("--only", link, "toy.fence", **fake)
                self.assertEqual(2, result.returncode, result.stdout)
                self.assertIn("wrote no shard", result.stderr)

    def test_a_failed_run_refutes_its_link(self):
        result = self.check("--only", "S1", "toy.fence", FAKE_EDGES="3:2:1")
        self.assertEqual(1, result.returncode, result.stderr)
        self.assertIn("FAIL S1: quint-edges_000.qnt: 1 of 3 runs failed", result.stdout)

    def test_runs_over_the_budget_are_a_tool_error(self):
        result = self.check("--only", "S1", "toy.fence", FAKE_EDGES="11:11:0")
        self.assertEqual(2, result.returncode)
        self.assertIn("11 runs exceed the budget of 10", result.stderr)

    def test_one_family_budget_covers_the_edge_and_obligation_families(self):
        """max_family_runs, not the S1 budget edges.max, bounds the local family."""
        self.registry(budgets={"max_family_runs": 10}, edges={"max": 100})
        self.assertEqual(0, self.check("--only", "local", "toy.fence", FAKE_LOCAL="5:5:0", FAKE_SMA="5:5:0").returncode)
        result = self.check("--only", "local", "toy.fence", FAKE_LOCAL="6:6:0", FAKE_SMA="5:5:0")
        self.assertEqual(2, result.returncode, result.stdout)
        self.assertIn("11 runs exceed the budget of 10", result.stderr)
        self.assertFalse([c for c in self.calls()[-2:] if c.startswith("quint test")])

    def test_a_spec_outside_the_grammar_refutes_local_by_its_own_marker(self):
        """No family runs, so the failure is the registered method's, not a family run's."""
        (self.root / "formal/quint/toy.qnt").write_text(SPEC.replace("var xs: Set[str]", "var xs: List[str]"))
        result = self.check("--only", "local", "toy.fence")
        self.assertEqual(1, result.returncode, result.stderr)
        self.assertIn("FAIL local-shape: shape.py rejects toy_spec: var xs: List[str] is not a Set", result.stdout)
        self.assertNotIn("FAIL local:", result.stdout)
        self.assertEqual([["list"]], [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors")])
        self.registry(method="sampled", reason="the spec is a list")
        self.assertEqual(0, self.check("--only", "local", "toy.fence").returncode)

    def test_a_reachable_row_runs_the_reachable_family_of_the_local_link(self):
        """Method reachable (D2): shape.py's reachable reading, then quint-reach's runs on Lean's
        reachable set within max_states, and its init checks; no quint-sma: the reachable runs
        check every registered predicate at every state Lean reaches, and the method claims
        sameness on those states alone."""
        self.registry(method="reachable", max_states=10)
        result = self.check("--only", "local", "toy.fence")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        [list_, reach] = [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors")]
        self.assertEqual((["list"], ["quint-reach", "toy.fence"], "10"), (list_, reach[:2], reach[3]))
        self.assertTrue(reach[2].startswith(self.tmp.name + "/bizkit-sameness."), reach)
        self.assertEqual(["quint-reach_000.qnt"], [Path(c.split()[-1]).name for c in self.calls()
                                                   if c.startswith("quint test")])
        self.assertEqual(["initIsLean", "initNot0"], [c.split()[4].split("=")[1] for c in self.calls()
                                                      if c.startswith("quint verify")])
        self.assertIn("local: 2 runs in 1 shards", result.stderr)

    def test_a_reachable_family_formal_vectors_refuses_refutes_local_and_runs_nothing(self):
        """quint-reach refuses a spec whose components or action instances are not Lean's: a
        refutation of local, as quint-local's is; FAIL lines that exit 0 are none."""
        self.registry(method="reachable", max_states=10)
        for reason in ("components: Quint's state is xs ys, Lean's xs",
                       "alphabet: Quint's step has 3 action instances, 1 of them not Lean's (add \"c\", …)"):
            with self.subTest(reason):
                self.log.unlink(missing_ok=True)
                result = self.check("--only", "local", "toy.fence", FAKE_REACH="refuse", FAKE_FAIL=reason)
                self.assertEqual((1, f"FAIL local: {reason}\n"), (result.returncode, result.stdout), result.stderr)
                self.assertEqual(["list", "quint-reach"],
                                 [c.split()[1] for c in self.calls() if c.startswith("formal_vectors")])
                self.assertEqual([], [c for c in self.calls() if c.startswith("quint ")])
        result = self.check("--only", "local", "toy.fence", FAKE_REACH="refuse-ok")
        self.assertEqual((2, ""), (result.returncode, result.stdout))
        self.assertIn("TOOL ERROR: local: formal_vectors quint-reach toy.fence", result.stderr)

    def test_a_spec_outside_the_reachable_reading_refutes_local_by_its_own_marker(self):
        """The reachable reading skips `local`'s Set vars, but refuses an assignment that is no
        conjunct of the body's `all`: no family runs."""
        self.registry(method="reachable", max_states=10)
        listed = SPEC.replace("var xs: Set[str]", "var xs: List[str]")
        (self.root / "formal/quint/toy.qnt").write_text(listed)
        self.assertEqual(0, self.check("--only", "local", "toy.fence").returncode)
        self.log.unlink()
        (self.root / "formal/quint/toy.qnt").write_text(SPEC.replace(
            "xs' = xs.union(Set(x))", "or { xs' = xs, xs' = xs.union(Set(x)) }"))
        result = self.check("--only", "local", "toy.fence")
        self.assertEqual(1, result.returncode, result.stderr)
        self.assertEqual("FAIL local-shape: shape.py rejects toy_spec: add (guarded, 2 instances): xs' is assigned "
                         "under or { … };add (control, 2 instances): xs' is assigned under or { … }\n", result.stdout)
        self.assertEqual([["list"]], [c.split()[1:] for c in self.calls() if c.startswith("formal_vectors")])

    def test_depth_has_no_family_and_is_a_tool_error(self):
        """formal_vectors has no depth-bounded family (OD2): the method is named and no family is
        asked for, so nothing is established and nothing runs."""
        self.registry(method="depth", depth=3, max_states=10)
        result = self.check("--only", "local", "toy.fence")
        self.assertEqual((2, ""), (result.returncode, result.stdout), result.stderr)
        self.assertIn("TOOL ERROR: local: sameness method depth is not implemented yet: "
                      "formal_vectors has no depth-bounded family", result.stderr)
        self.assertEqual(["formal_vectors list"], self.calls())

    def test_the_other_links_of_a_reachable_row_are_a_local_rows(self):
        """The method chooses the local link's family alone: S1, S2 and S3 run alike on a reachable
        row, and a sampled row's local link runs nothing."""
        def seen(link, **sameness):
            self.registry(**sameness)
            self.log.unlink(missing_ok=True)
            result = self.check("--only", link, "toy.fence")
            return result.returncode, result.stdout, [" ".join(w for w in c.split() if self.tmp.name not in w)
                                                      for c in self.calls()]
        for link in ("S1", "S2", "S3"):
            with self.subTest(link):
                local = seen(link)
                self.assertEqual(0, local[0], local)
                self.assertEqual(local, seen(link, method="reachable", max_states=10))
        self.registry(method="sampled", reason="the state space is too large")
        self.log.unlink()
        result = self.check("--only", "local", "toy.fence")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        self.assertIn("local: toy.fence is sampled; no exhaustive family", result.stderr)
        self.assertEqual(["formal_vectors list"], self.calls())

    def test_a_replay_that_disagrees_refutes_s2_and_one_that_crashes_is_a_tool_error(self):
        failed = self.check("--only", "S2", "toy.fence", FAKE_REPLAY="fail")
        self.assertEqual(1, failed.returncode, failed.stderr)
        self.assertIn("FAIL S2: trace t_0 step 1: successor differs", failed.stdout)
        for mode in ("crash", "crash-fail"):
            with self.subTest(mode):
                crashed = self.check("--only", "S2", "toy.fence", FAKE_REPLAY=mode)
                self.assertEqual((2, ""), (crashed.returncode, crashed.stdout))
                self.assertIn("TOOL ERROR: S2", crashed.stderr)

    def test_a_replay_that_prints_fail_lines_but_exits_0_is_a_tool_error(self):
        result = self.check("--only", "S2", "toy.fence", FAKE_REPLAY="fail-ok")
        self.assertEqual((2, ""), (result.returncode, result.stdout))
        self.assertIn("TOOL ERROR: S2", result.stderr)

    def test_s3_certifies_each_witness_and_the_control(self):
        result = self.check("--only", "S3", "toy.fence")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        verify = [[a for a in c.split()[2:] if not a.startswith("--out-itf=")]
                  for c in self.calls() if c.startswith("quint verify")]
        self.assertEqual([["--main=toy", "--invariant=w", "--max-steps=3", "toy.qnt"],
                          ["--main=toy_control", "--invariant=obligation", "--max-steps=3", "toy.qnt"]], verify)
        self.assertEqual([["certify", "toy.fence", "w", "Toy.w"], ["certify", "toy.fence", "control", "Toy.c"]],
                         [c.split()[1:4] + c.split()[5:] for c in self.calls() if c.startswith("formal_vectors certify")])
        self.assertEqual(["histories certify: trace s3_w guarded", "histories certify: trace s3_control control"],
                         [c for c in self.calls() if c.startswith("histories")])
        self.assertEqual(["Cert_w.lean", "Cert_control.lean"],
                         [Path(c.split()[-1]).name for c in self.calls() if c.startswith("lake env lean")])

    def test_a_registered_theorem_that_states_another_proposition_refutes_s3(self):
        """The certificate pins the registered witness or control theorem to the proposition it
        certifies: a weakened statement, which RegistryPins checks only for existence, is a
        type mismatch on that theorem. A mismatch on any other term is the certificate's own."""
        result = self.check("--only", "S3", "toy.fence", FAKE_CERT="mismatch")
        self.assertEqual(1, result.returncode, result.stderr)
        self.assertEqual(["FAIL S3: Toy.w does not state the proposition the w certificate proves",
                          "FAIL S3: Toy.c does not state the proposition the control certificate proves"],
                         result.stdout.splitlines())
        other = self.check("--only", "S3", "toy.fence", FAKE_CERT="mismatch-other")
        self.assertEqual((2, ""), (other.returncode, other.stdout))
        self.assertIn("TOOL ERROR: S3: lake env lean", other.stderr)

    def test_s3_needs_the_registered_theorem_of_each_certificate(self):
        for names, message in (({"witnesses": {}}, "toy.fence registers no Lean theorem for its witness w"),
                               ({}, "toy.fence certifies its control but names no control module or Lean control "
                                    "theorem")):
            with self.subTest(message):
                self.registry(lean_names=names)
                result = self.check("--only", "S3", "toy.fence")
                self.assertEqual((2, ""), (result.returncode, result.stdout))
                self.assertIn(f"TOOL ERROR: S3: {message}", result.stderr)

    def test_local_checks_the_initial_states_in_apalache(self):
        """(E1) is exhaustive in Apalache: no initial state of Quint's is outside Lean's
        (`initIsLean` holds), and each of Lean's is one of Quint's (its `initNot<j>` is violated)."""
        result = self.check("--only", "local", "toy.fence")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        self.assertEqual([["--main=local_init", "--max-steps=0", "--invariant=initIsLean", "local_init.qnt"],
                          ["--main=local_init", "--max-steps=0", "--invariant=initNot0", "local_init.qnt"]],
                         [c.split()[2:] for c in self.calls() if c.startswith("quint verify")])
        for outcomes, message in (("initIsLean:violation,initNot0:violation",
                                   "FAIL local: init: an initial state of local_init violates initIsLean"),
                                  ("initIsLean:ok,initNot0:ok",
                                   "FAIL local: init: no initial state of local_init violates initNot0")):
            with self.subTest(outcomes):
                refuted = self.check("--only", "local", "toy.fence", FAKE_INIT_VERIFY=outcomes)
                self.assertEqual((1, message + "\n"), (refuted.returncode, refuted.stdout), refuted.stderr)
        crashed = self.check("--only", "local", "toy.fence", FAKE_INIT_VERIFY="initIsLean:ok,initNot0:crash")
        self.assertEqual((2, ""), (crashed.returncode, crashed.stdout))
        self.assertIn("TOOL ERROR: local: quint verify local_init initNot0", crashed.stderr)
        self.assertEqual(0, self.check("--only", "local", "toy.fence", FAKE_INIT="none").returncode,
                         "a spec may leave its initial states to the runs")

    def test_a_malformed_init_line_is_a_tool_error(self):
        for line in ("verify {d}/local_init.qnt local_init initIsLean maybe", "verify relative.qnt local_init inv ok",
                     "verify {d}/local_init.qnt local_init"):
            with self.subTest(line):
                fake = Path(self.tmp.name) / "fake_fv"
                fake.write_text(FAKE_VECTORS.replace(
                    'print("verify", init, "local_init", "initIsLean", "ok")',
                    f'print({line!r}.format(d=sys.argv[3]))'))
                fake.chmod(0o755)
                result = self.check("--only", "local", "toy.fence", FORMAL_VECTORS=str(fake))
                self.assertEqual(2, result.returncode, result.stdout)
                self.assertIn("printed the line", result.stderr)

    def test_formal_vectors_must_list_the_registered_model_of_the_obligation(self):
        """A7: sameness.model names the codec formal_vectors uses for the obligation, which reads
        the registered Quint file and spec."""
        for listed in ("toy.fence U toy toy_spec", "toy.fence T other toy_spec", "toy.fence T toy other_spec",
                       "other.fence T toy toy_spec", ""):
            with self.subTest(listed):
                result = self.check("--only", "S1", "toy.fence", FAKE_LIST=listed)
                self.assertEqual((2, ""), (result.returncode, result.stdout))
                self.assertIn("TOOL ERROR: formal_vectors list has no line 'toy.fence T toy toy_spec'", result.stderr)
                self.assertEqual([["list"]], [c.split()[1:] for c in self.calls()[-1:]])
        self.assertEqual(0, self.check("--only", "S1", "toy.fence", FAKE_LIST="a.b X a a;toy.fence T toy toy_spec").returncode)

    def test_a_witness_apalache_cannot_violate_refutes_s3(self):
        result = self.check("--only", "S3", "toy.fence", FAKE_VERIFY="ok")
        self.assertEqual(1, result.returncode, result.stderr)
        self.assertEqual(["FAIL S3: Apalache finds no trace of toy violating w within 3 steps",
                          "FAIL S3: Apalache finds no trace of toy_control violating obligation within 3 steps"],
                         result.stdout.splitlines())

    def test_a_certificate_that_is_refuted_or_disagrees_refutes_s3(self):
        refuted = self.check("--only", "S3", "toy.fence", FAKE_CERT="refuted")
        self.assertEqual(1, refuted.returncode, refuted.stderr)
        self.assertIn("FAIL S3: the w certificate is refuted: error: ", refuted.stdout)
        self.assertIn("FAIL S3: the control certificate is refuted: error: ", refuted.stdout)
        disagrees = self.check("--only", "S3", "toy.fence", FAKE_CERTIFY="fail")
        self.assertEqual(1, disagrees.returncode, disagrees.stderr)
        self.assertIn("FAIL S3: trace t_0 step 1: successor differs", disagrees.stdout)

    def test_s3_fails_closed(self):
        """A certificate proved by `sorry` proves nothing; FAIL lines from a tool that exits 0, a
        verify that neither verifies nor violates, and a certificate Lean cannot read are no
        refutation either."""
        for name, fake, message in (("sorry", {"FAKE_CERT": "sorry"}, "uses `sorry`"),
                                    ("sorry, quoted", {"FAKE_CERT": "sorry-quoted"}, "uses 'sorry'"),
                                    ("unreadable", {"FAKE_CERT": "broken"}, "unknown module prefix"),
                                    ("verify", {"FAKE_VERIFY": "crash"}, "unreachable"),
                                    ("certify crashes", {"FAKE_CERTIFY": "crash-fail"}, "exit 3"),
                                    ("certify exits 0", {"FAKE_CERTIFY": "fail-ok"}, "FAIL")):
            with self.subTest(name):
                result = self.check("--only", "S3", "toy.fence", **fake)
                self.assertEqual((2, ""), (result.returncode, result.stdout), result.stderr)
                self.assertIn("TOOL ERROR: S3", result.stderr)
                self.assertIn(message, result.stderr)

    def test_fewer_walks_than_asked_are_a_tool_error(self):
        result = self.check("--only", "S2", "toy.fence", FAKE_TRACES="1")
        self.assertEqual(2, result.returncode, result.stdout)
        self.assertIn("S2: quint run wrote 1 of 2 traces", result.stderr)

    def test_usage_and_unknown_obligations(self):
        for args in ((), ("--only", "S9", "toy.fence"), ("--only",)):
            with self.subTest(args):
                self.assertEqual(2, self.check(*args).returncode)
        unknown = self.check("--only", "S1", "toy.missing")
        self.assertEqual(2, unknown.returncode)
        self.assertIn("toy.missing has no sameness block", unknown.stderr)


if __name__ == "__main__":
    unittest.main()

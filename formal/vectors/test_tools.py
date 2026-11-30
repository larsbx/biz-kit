"""check.sh's obligation mode and sync_reader.sh, against a fake lake: both fail closed.

The fake lake prints FAKE_GEN for `lake exe …` (FAKE_GEN_AGAIN on every second call, when set),
exits FAKE_BUILD for `lake build …` (after FAKE_BUILD_SECONDS for a module's own build,
FAKE_DEPS_SECONDS for its `+<module>:deps`), and for `lake env lean <control>.lean` copies the control and
its .vec file into FAKE_SEEN and proves it (exit 0) unless FAKE_UNREFUTED names it (`pin` too, the
kernel theorem's statement pin), or proves it with a warning (exit 0) if FAKE_WARNED names it; for
`axioms.lean` it prints FAKE_AXIOMS (default: the kernel check depends on propext). It logs every call
to calls.log. The self-test mode (`check.sh --self-test`) needs the real Lean and runs in the
Lean job.
"""
import json
import os
import shutil
import subprocess
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
FAKE_LAKE = r"""#!/usr/bin/env python3
import os, shutil, sys, time
from pathlib import Path
log = Path(os.environ["FAKE_LOG"])
log.open("a").write(f"{Path.cwd().name}: lake {' '.join(sys.argv[1:])}\n")
if sys.argv[1] == "exe":
    again = os.environ.get("FAKE_GEN_AGAIN") and log.read_text().count(": lake exe ") % 2 == 0
    sys.stdout.write(Path(os.environ["FAKE_GEN_AGAIN" if again else "FAKE_GEN"]).read_text())
if sys.argv[1:3] == ["env", "lean"]:
    control = Path(sys.argv[3])
    for path in (control, control.with_suffix(".vec")):
        if path.exists():
            shutil.copy(path, Path(os.environ["FAKE_SEEN"]) / path.name)
    if control.stem == "axioms":
        print(os.environ.get("FAKE_AXIOMS", "'B.holds' depends on axioms: [propext]"))
    elif control.stem in os.environ.get("FAKE_UNREFUTED", "").split(","):
        print(f"{control}:4:0: error: (kernel) application type mismatch")
        sys.exit(1)
    elif control.stem in os.environ.get("FAKE_WARNED", "").split(","):
        print(f"{control}:4:0: warning: declaration uses 'sorry'")
if sys.argv[1] == "build":
    time.sleep(float(os.environ.get("FAKE_DEPS_SECONDS" if sys.argv[2].startswith("+") else "FAKE_BUILD_SECONDS", "0")))
sys.exit(int(os.environ.get("FAKE_BUILD", "0")) if sys.argv[1] == "build" else 0)
"""
VECTORS = """# biz-kit.vectors.v2 obligation=b.fence spec=B.spec
# generator=formal_vectors gen b.fence
alpha I0 claim k1
code o ok
code h fence holder_key_reuse
vector v0 guarded plain I0
pre claim k1 => ok
+ b k1
step claim k1 => fence holder_key_reuse
inv true
b k1
end
vector v1 control plain I0
step claim k1 => ok
+ b k1
inv true
b k1
end
"""
CONTROLS = ("flipped", "dropped", "truncated")


class Fixture(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.root = Path(self.tmp.name) / "repo"
        for path in ("scripts/formal_registry.py", "scripts/formal_registry_audit.py",
                     "scripts/formal_registry_migrate.py", "formal/vectors/check.sh",
                     "formal/vectors/sync_reader.sh", "formal/vectors/formal_vectors.ex"):
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / path, self.root / path)
        (self.root / "formal/lean").mkdir()
        (self.root / "apps/b/test/fixtures/formal").mkdir(parents=True)
        (self.root / "apps/b/test/fixtures/formal/fence.vec").write_text(VECTORS)
        bin_dir = Path(self.tmp.name) / "bin"
        bin_dir.mkdir()
        (bin_dir / "lake").write_text(FAKE_LAKE)
        (bin_dir / "lake").chmod(0o755)
        self.log, self.gen = Path(self.tmp.name) / "calls.log", Path(self.tmp.name) / "gen.vec"
        self.gen.write_text(VECTORS)
        self.seen = Path(self.tmp.name) / "seen"
        self.seen.mkdir()
        self.env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}", "FAKE_LOG": str(self.log),
                    "FAKE_GEN": str(self.gen), "FAKE_SEEN": str(self.seen), "RUNNER_TEMP": self.tmp.name}
        self.registry({"b.fence": "BFenceCheck", "b.other": "BFenceCheck"})

    def tearDown(self):
        self.tmp.cleanup()

    def registry(self, kernels, kind="vectors", kernel_seconds=60, overrides=None):
        lib = {}
        exec(compile((ROOT / "scripts/formal_registry.py").read_text(), "formal_registry", "exec"), lib)
        conformance = {"kind": kind, "boundary": False, "surface": ["B.Fence.check/2"],
                       "test": "apps/b/test/formal/fence_vectors_test.exs", "mutants": "formal/mutants/b.fence.json",
                       "min": {"vectors": 1, "steps": 1, "probe_states": 1, "verdict_classes": ["ok"]}}

        def obligation(ob, module):
            budget = (overrides or {}).get(ob)
            c = {**conformance, "vectors": "apps/b/test/fixtures/formal/fence.vec",
                 "generator": ["formal_vectors", "gen", ob], "kernel_check": {"module": module, "theorem": "B.holds"},
                 **({"budget_override": {"reason": "slow", "max_kernel_seconds": budget}} if budget else {})}
            return {"app": "b", "catalog_role": "additional", "statement": "b", "level": "modeled",
                    "model_fit": "abstracted", "vacuous_conjuncts": [], "not_established": ["refinement"],
                    "conformance": c if kind == "vectors" else {**conformance, "static_checks": [
                        {"kind": "xref_absence", "spec": "x"}]}}
        registry = {"schema": lib["SCHEMA"], "meaning": lib["MEANING"], "refinement_claimed": False,
                    "budgets": {**lib["DEFAULT_BUDGETS"], "max_kernel_seconds": kernel_seconds}, "uncovered": [],
                    "obligations": {ob: obligation(ob, m) for ob, m in kernels.items()}}
        (self.root / "formal/registry.json").write_text(json.dumps(registry))

    def sh(self, script, *args, **env):
        return subprocess.run(["bash", str(self.root / "formal/vectors" / script), *args], capture_output=True,
                              text=True, env={**self.env, **env})

    def calls(self):
        return self.log.read_text().splitlines() if self.log.exists() else []


class CheckTest(Fixture):
    def test_fresh_vectors_are_kernel_checked_and_replayed_on_request(self):
        result = self.sh("check.sh", "b.fence", "b.other")
        self.assertEqual(0, result.returncode, result.stderr)
        gen = ["lean: lake exe formal_vectors gen b.fence"] * 2 + ["lean: lake exe formal_vectors gen b.other"] * 2
        self.assertEqual(gen + ["lean: lake build +BFenceCheck:deps", "lean: lake build BFenceCheck"],
                         self.calls()[:6], "the kernel check's imports are built before it, which is timed")
        controls = [c.split() for c in self.calls()[6:]]
        self.assertEqual([["lean:", "lake", "env", "lean"]] * 10, [c[:-1] for c in controls])
        self.assertEqual(sorted([f"{name}.lean" for name in (*CONTROLS, "axioms", "pin")] * 2),
                         sorted(Path(c[-1]).name for c in controls))
        self.log.unlink()
        self.assertEqual(0, self.sh("check.sh", "--replay", "b.fence").returncode)
        self.assertEqual(["lean: lake build BizKitConformance", "lean: lake env leanchecker --fresh --verbose BizKitConformance"],
                         self.calls()[-2:], "leanchecker replays a built root")

    def test_each_kernel_module_builds_within_the_budgets_of_the_links_it_checks(self):
        """A link's max_kernel_seconds is its budget_override's, else the registry's: a kernel module's
        build, its imports built first, may take the sum over every link it checks, requested or not,
        and over no link another module checks."""
        kernels = {"b.fence": "BFenceCheck", "b.other": "BFenceCheck", "b.third": "BThirdCheck"}
        self.registry(kernels, kernel_seconds=1)
        over = self.sh("check.sh", "b.fence", FAKE_BUILD_SECONDS="2.5")
        self.assertEqual(1, over.returncode)
        self.assertRegex(over.stderr, r"BFenceCheck: the kernel check took 2\.\d s, over its budget of 2 s "
                                      r"\(b\.fence 1 s, b\.other 1 s\)")
        self.assertFalse((self.seen / "axioms.lean").exists(), "nothing runs after an exceeded budget")
        self.registry(kernels, kernel_seconds=1, overrides={"b.other": 3})
        within = self.sh("check.sh", "b.fence", FAKE_BUILD_SECONDS="2.5", FAKE_DEPS_SECONDS="2")
        self.assertEqual(0, within.returncode, within.stderr)
        self.assertRegex(within.stdout, r"BFenceCheck: the kernel check took 2\.\d s, within its budget of 4 s "
                                        r"\(b\.fence 1 s, b\.other 3 s\)", "its imports' build is not timed")

    def test_two_regenerations_must_be_byte_identical(self):
        again = Path(self.tmp.name) / "again.vec"
        again.write_text(VECTORS + "# drift\n")
        result = self.sh("check.sh", "b.fence", FAKE_GEN_AGAIN=str(again))
        self.assertEqual(1, result.returncode)
        self.assertIn("formal_vectors gen b.fence writes other bytes on a second run", result.stderr)
        self.assertNotIn("lean: lake build BFenceCheck", self.calls())

    def test_the_kernel_refutes_each_corruption_of_the_committed_file(self):
        """A flipped fenced verdict, a dropped delta line and a truncated file: each control proves
        `checkAll <spec> <copy> = false` by decide +kernel, against the module that checks the file."""
        self.assertEqual(0, self.sh("check.sh", "b.fence").returncode)
        lines = VECTORS.splitlines(keepends=True)
        flipped = [i for i, (a, b) in enumerate(zip(lines, (self.seen / "flipped.vec").read_text().splitlines(
            keepends=True))) if a != b]
        self.assertEqual([8], flipped, "the first fenced step's verdict, and nothing else")
        self.assertEqual("step claim k1 => ok\n", (self.seen / "flipped.vec").read_text().splitlines(keepends=True)[8])
        self.assertEqual(VECTORS.replace("+ b k1\n", "", 1), (self.seen / "dropped.vec").read_text())
        self.assertEqual(VECTORS.removesuffix("end\n"), (self.seen / "truncated.vec").read_text())
        for name in CONTROLS:
            source = (self.seen / f"{name}.lean").read_text()
            self.assertIn("import BFenceCheck\n", source)
            self.assertIn(f'BizKitVectors.checkAll B.spec (vector_lines% "{name}.vec") = false := by decide +kernel',
                          source)
        for name in CONTROLS:
            with self.subTest(name=name):
                result = self.sh("check.sh", "b.fence", FAKE_UNREFUTED=name)
                self.assertEqual(1, result.returncode)
                self.assertIn(f"b.fence: the kernel does not refute the {name} copy of", result.stderr)

    def test_the_kernel_check_rests_only_on_the_allowed_axioms(self):
        """`native_decide` (Lean.ofReduceBool) or a `sorry` in a check module would pass its build, and
        a proof through `beq_self_eq_true` on strings rests on Classical.choice: the kernel checks'
        trusted base is propext and Quot.sound."""
        self.assertEqual(0, self.sh("check.sh", "b.fence").returncode)
        self.assertEqual("import BFenceCheck\n#print axioms B.holds\n", (self.seen / "axioms.lean").read_text())
        for printed in ("'B.holds' does not depend on any axioms",
                        "'B.holds' depends on axioms: [propext, Quot.sound]"):
            with self.subTest(printed=printed):
                self.assertEqual(0, self.sh("check.sh", "b.fence", FAKE_AXIOMS=printed).returncode)
        for printed, axiom in (("'B.holds' depends on axioms: [propext, Lean.ofReduceBool]", "Lean.ofReduceBool"),
                               ("'B.holds' depends on axioms: [propext, Classical.choice, Quot.sound]",
                                "Classical.choice, Quot.sound]"),
                               ("'B.holds' depends on axioms: [sorryAx]", "sorryAx"),
                               ("unknown constant 'B.holds'", "")):
            with self.subTest(printed=printed):
                result = self.sh("check.sh", "b.fence", FAKE_AXIOMS=printed)
                self.assertEqual(1, result.returncode)
                self.assertIn("b.fence: B.holds rests on axioms outside propext, Quot.sound", result.stderr)
                self.assertIn(axiom, result.stderr)

    def test_the_kernel_theorem_states_checkAll_of_the_whole_committed_file(self):
        """kernel_check.theorem must have the type `checkAll <header spec> <every vector of the file> =
        true`, the file read by vector_parts% in the parts the kernel modules use: a theorem over part of
        the file, over another spec, or of another statement (`True`) fails to compile as the pin."""
        self.assertEqual(0, self.sh("check.sh", "b.fence").returncode)
        [call] = [c.split()[-1] for c in self.calls() if c.endswith("/pin.lean") and "/b.fence/" in c]
        source = (self.seen / "pin.lean").read_text()
        path = source.split('vector_parts% "')[1].split('"')[0]
        self.assertEqual((self.root / "apps/b/test/fixtures/formal/fence.vec").resolve(),
                         (Path(call).parent / path).resolve())
        self.assertEqual(f'import BFenceCheck\n\nexample : BizKitVectors.checkAll B.spec (vector_parts% "{path}" 50)'
                         ".flatten = true := B.holds\n", source)
        result = self.sh("check.sh", "b.fence", FAKE_UNREFUTED="pin")
        self.assertEqual(1, result.returncode)
        self.assertIn("b.fence: B.holds does not state `checkAll B.spec` of every vector of "
                      "apps/b/test/fixtures/formal/fence.vec", result.stderr)

    def test_a_warning_fails_the_pin_and_each_control(self):
        """Lean exits 0 on a proof that only warns (a `sorry`): the statement pin and each control must
        compile silently."""
        for name, message in [("pin", "b.fence: B.holds does not state `checkAll B.spec`"),
                              *((c, f"b.fence: the kernel does not refute the {c} copy of") for c in CONTROLS)]:
            with self.subTest(name=name):
                result = self.sh("check.sh", "b.fence", FAKE_WARNED=name)
                self.assertEqual(1, result.returncode)
                self.assertIn(message, result.stderr)
                self.assertIn("warning: declaration uses 'sorry'", result.stderr)

    def test_a_file_whose_header_names_no_spec_or_no_second_class_fails(self):
        for old, new in [(" spec=B.spec", ""), ("code h fence holder_key_reuse\n", "")]:
            with self.subTest(old=old):
                text = VECTORS.replace(old, new)
                self.gen.write_text(text)
                (self.root / "apps/b/test/fixtures/formal/fence.vec").write_text(text)
                result = self.sh("check.sh", "b.fence")
                self.assertEqual(1, result.returncode)
                self.assertIn("b.fence: apps/b/test/fixtures/formal/fence.vec", result.stderr)

    def test_a_vector_file_that_is_not_the_generators_output_fails(self):
        self.gen.write_text(VECTORS.replace("inv true", "inv false"))
        result = self.sh("check.sh", "b.fence")
        self.assertEqual(1, result.returncode)
        self.assertIn("apps/b/test/fixtures/formal/fence.vec is not what formal_vectors gen b.fence writes",
                      result.stderr)
        self.assertNotIn("lean: lake build BFenceCheck", self.calls())

    def test_a_kernel_refutation_fails(self):
        self.assertNotEqual(0, self.sh("check.sh", "b.fence", FAKE_BUILD="1").returncode)

    def test_usage_and_obligations_without_vectors(self):
        self.assertEqual(2, self.sh("check.sh").returncode)
        self.assertEqual(2, self.sh("check.sh", "--replay").returncode)
        unknown = self.sh("check.sh", "b.missing")
        self.assertEqual(2, unknown.returncode)
        self.assertIn("b.missing has no vector conformance", unknown.stderr)


class SyncTest(Fixture):
    def test_the_reader_is_copied_into_each_app_that_replays_vectors(self):
        copy = self.root / "apps/b/test/formal/formal_vectors.ex"
        missing = self.sh("sync_reader.sh", "--check")
        self.assertEqual(1, missing.returncode)
        self.assertIn("apps/b/test/formal/formal_vectors.ex", missing.stderr)
        self.assertEqual(0, self.sh("sync_reader.sh").returncode)
        self.assertEqual((ROOT / "formal/vectors/formal_vectors.ex").read_bytes(), copy.read_bytes())
        self.assertEqual(0, self.sh("sync_reader.sh", "--check").returncode)
        copy.write_text(copy.read_text() + "# edited\n")
        self.assertEqual(1, self.sh("sync_reader.sh", "--check").returncode)

    def test_an_app_without_a_directory_or_without_vectors(self):
        shutil.rmtree(self.root / "apps/b")
        self.assertEqual(2, self.sh("sync_reader.sh").returncode)
        self.registry({"b.fence": "BFenceCheck"}, kind="static")
        result = self.sh("sync_reader.sh", "--check")
        self.assertEqual((0, ""), (result.returncode, result.stderr))
        self.assertEqual(2, self.sh("sync_reader.sh", "extra").returncode)


if __name__ == "__main__":
    unittest.main()

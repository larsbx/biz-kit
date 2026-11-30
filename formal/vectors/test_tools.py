"""check.sh's obligation mode and sync_reader.sh, against a fake lake: both fail closed.

The fake lake prints FAKE_GEN for `lake exe …`, exits FAKE_BUILD for `lake build …` and
logs every call to calls.log. The self-test mode (`check.sh --self-test`) needs the real
Lean and runs in the Lean job.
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
import os, sys
from pathlib import Path
Path(os.environ["FAKE_LOG"]).open("a").write(f"{Path.cwd().name}: lake {' '.join(sys.argv[1:])}\n")
if sys.argv[1] == "exe":
    sys.stdout.write(Path(os.environ["FAKE_GEN"]).read_text())
sys.exit(int(os.environ.get("FAKE_BUILD", "0")) if sys.argv[1] == "build" else 0)
"""
VECTORS = "# biz-kit.vectors.v2 obligation=b.fence\nvector v0 guarded plain I0\ninv true\nend\n"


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
        self.env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}", "FAKE_LOG": str(self.log),
                    "FAKE_GEN": str(self.gen), "RUNNER_TEMP": self.tmp.name}
        self.registry({"b.fence": "BFenceCheck", "b.other": "BFenceCheck"})

    def tearDown(self):
        self.tmp.cleanup()

    def registry(self, kernels, kind="vectors"):
        lib = {}
        exec(compile((ROOT / "scripts/formal_registry.py").read_text(), "formal_registry", "exec"), lib)
        conformance = {"kind": kind, "boundary": False, "surface": ["B.Fence.check/2"],
                       "test": "apps/b/test/formal/fence_vectors_test.exs", "mutants": "formal/mutants/b.fence.json",
                       "min": {"vectors": 1, "steps": 1, "probe_states": 1, "verdict_classes": ["ok"]}}

        def obligation(ob, module):
            c = {**conformance, "vectors": "apps/b/test/fixtures/formal/fence.vec",
                 "generator": ["formal_vectors", "gen", ob], "kernel_check": {"module": module, "theorem": "B.holds"}}
            return {"app": "b", "catalog_role": "additional", "statement": "b", "level": "modeled",
                    "model_fit": "abstracted", "vacuous_conjuncts": [], "not_established": ["refinement"],
                    "conformance": c if kind == "vectors" else {**conformance, "static_checks": [
                        {"kind": "xref_absence", "spec": "x"}]}}
        registry = {"schema": lib["SCHEMA"], "meaning": lib["MEANING"], "refinement_claimed": False,
                    "budgets": dict(lib["DEFAULT_BUDGETS"]), "uncovered": [],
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
        self.assertEqual(["lean: lake exe formal_vectors gen b.fence", "lean: lake exe formal_vectors gen b.other",
                          "lean: lake build BFenceCheck"], self.calls())
        self.log.unlink()
        self.assertEqual(0, self.sh("check.sh", "--replay", "b.fence").returncode)
        self.assertEqual("lean: lake env leanchecker --fresh --verbose BizKitConformance", self.calls()[-1])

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

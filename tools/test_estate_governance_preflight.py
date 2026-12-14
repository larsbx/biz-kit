"""Controls for source custody and conservative production screening."""
import copy
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from estate_governance_preflight import extract_audit_sources, screen_release_source
from verify_estate_integration_pin import ROOT, digest, load_pin


class EstatePreflightTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        base = Path(self.temp.name)
        self.repo, self.consumer, self.destination = base / "git", base / "consumer", base / "dest"
        self.repo.mkdir()
        self.destination.mkdir()
        shutil.copytree(ROOT, self.consumer)
        self.git("init", "-q")
        self.pin = load_pin(self.consumer)
        for name, row in self.pin["files"].items():
            self.write(row["path"], (self.consumer / name).read_bytes())
        self.audit = json.loads((self.consumer / "auditor-pin.json").read_text())
        for path in self.audit["files"]:
            raw = path.encode()
            self.write(path, raw)
            self.audit["files"][path] = digest(raw)
        self.git("add", ".")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.test", "commit", "-qm", "fixture")
        self.pin["commit"] = self.git("rev-parse", "HEAD")
        self.pin["tree"] = self.git("rev-parse", "HEAD^{tree}")
        (self.consumer / "source-pin.json").write_text(json.dumps(self.pin))
        self.save_audit()

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.repo), *args], text=True).strip()

    def write(self, path, raw):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(raw)

    def save_audit(self):
        (self.consumer / "auditor-pin.json").write_text(json.dumps(self.audit))

    def extract(self):
        return extract_audit_sources(self.repo, self.destination, self.consumer)

    def test_exact_bytes_not_working_tree(self):
        self.write("kernel/audit_estate_registry.py", b"tampered")
        self.extract()
        self.assertEqual((self.destination / "kernel/audit_estate_registry.py").read_bytes(),
                         b"kernel/audit_estate_registry.py")

    def test_digest_substitution_refused_before_materialization(self):
        self.audit["files"]["kernel/audit_estate_registry.py"] = "a" * 64
        self.save_audit()
        with self.assertRaisesRegex(ValueError, "source mismatch"):
            self.extract()
        self.assertEqual(list(self.destination.iterdir()), [])

    def test_missing_decision_refused(self):
        path = next(p for p in self.audit["files"] if p.startswith("docs/decisions"))
        del self.audit["files"][path]
        self.save_audit()
        with self.assertRaisesRegex(ValueError, "decision inventory"):
            self.extract()

    def test_path_injection_refused(self):
        self.audit["files"]["../elsewhere"] = "a" * 64
        self.save_audit()
        with self.assertRaisesRegex(ValueError, "unexpected audit path"):
            self.extract()

    def test_missing_auditor_refused(self):
        del self.audit["files"]["kernel/integration_programme.py"]
        self.save_audit()
        with self.assertRaisesRegex(ValueError, "incomplete audit pin"):
            self.extract()

    def test_duplicate_json_keys_refused(self):
        (self.consumer / "auditor-pin.json").write_text('{"schema":"x","schema":"y","files":{}}')
        with self.assertRaisesRegex(ValueError, "duplicate JSON key"):
            self.extract()

    def test_production_screen_mutations_never_authorize(self):
        repo, commit = "larsbx/example", "1" * 40
        base = {"slug": repo, "source_commit": commit, "decided_by": "stated", "stage": "stable"}
        cases = [
            ([], "unregistered_repository"),
            ([base, base], "unregistered_repository"),
            ([{**base, "source_commit": "2" * 40}], "source_revision_mismatch"),
            ([{**base, "decided_by": "proposed"}], "position_not_adopted"),
            ([{**base, "stage": "archived"}], "archived"),
            *[([{**base, "stage": stage}], "below_stable")
              for stage in ("candidate", "seeded", "incubating", "unknown")],
            ([base], "signed_current_stage_unavailable"),
            ([{**base, "stage": "frozen"}], "signed_current_stage_unavailable"),
        ]
        for rows, reason in cases:
            with self.subTest(reason=reason, rows=rows):
                result = screen_release_source({"member": copy.deepcopy(rows)}, repo, commit)
                self.assertEqual(result["status"], "hold")
                self.assertEqual(result["reason"], reason)
                self.assertIs(result["authority"], False)

    def test_floating_ref_refused(self):
        with self.assertRaisesRegex(ValueError, "immutable commit"):
            screen_release_source({"member": []}, "larsbx/example", "main")


if __name__ == "__main__":
    unittest.main()

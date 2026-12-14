"""Adversarial source-pin controls using disposable local Git trees."""
import copy
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from verify_estate_integration_pin import ROOT, digest, load_pin, verify_checkout


class EstatePinTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.checkout = root / "git"
        self.checkout.mkdir()
        self.local = root / "consumer"
        shutil.copytree(ROOT, self.local)
        self.pin = load_pin(self.local)
        self.git("init", "-q")
        for name, row in self.pin["files"].items():
            target = self.checkout / row["path"]
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((self.local / name).read_bytes())
        self.git("add", ".")
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.test",
                 "commit", "-qm", "fixture")
        self.pin["commit"] = self.git("rev-parse", "HEAD")
        self.pin["tree"] = self.git("rev-parse", "HEAD^{tree}")
        self.write_pin(self.pin)

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.checkout), *args], text=True).strip()

    def write_pin(self, value):
        (self.local / "source-pin.json").write_text(json.dumps(value))

    def test_valid_objects_ignore_working_tree(self):
        verify_checkout(self.checkout, self.local)
        (self.checkout / self.pin["files"]["blueprint.json"]["path"]).write_text("uncommitted")
        verify_checkout(self.checkout, self.local)

    def test_substitution_even_if_rehashed(self):
        p = self.local / "blueprint.json"
        p.write_bytes(p.read_bytes() + b" ")
        with self.assertRaises(ValueError):
            load_pin(self.local)
        self.pin["files"]["blueprint.json"]["sha256"] = digest(p.read_bytes())
        self.write_pin(self.pin)
        with self.assertRaises(ValueError):
            verify_checkout(self.checkout, self.local)

    def test_incomplete_malformed_and_wrong_tree(self):
        for change in (
            lambda pin: pin["files"].pop("SOP.md"),
            lambda pin: pin["files"]["blueprint.json"].update(path="../blueprint.json"),
            lambda pin: pin.update(repository="other/estate-governance"),
            lambda pin: pin.update(commit="main"),
            lambda pin: pin.update(tree="0"*40),
        ):
            with self.subTest(change=change):
                candidate = copy.deepcopy(self.pin)
                change(candidate)
                self.write_pin(candidate)
                with self.assertRaises(ValueError):
                    verify_checkout(self.checkout, self.local)


if __name__ == "__main__":
    unittest.main()

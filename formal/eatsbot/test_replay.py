"""Projection and artifact controls. No service observations are fabricated as evidence."""
import json
from pathlib import Path
import tempfile
import unittest

import replay
import test_controls as controls


class ReplayControls(unittest.TestCase):
    def test_missing_case_and_tampering(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "revision.txt").write_text(controls.REVISION + "\n")
            value = controls.receipt()
            for role, name in (("restaurant", "restaurant-release"), ("dispatch", "dispatch-acceptance-release")):
                archive = folder / (name + ".tar.gz")
                archive.write_bytes(name.encode())
                value[role + "_artifact_sha256"] = replay.gate.release.digest(archive)
            value["log_sha256"] = {}
            for case in replay.TRACES:
                log = folder / "run" / case / "fixture.log"
                log.parent.mkdir(parents=True)
                log.write_text(case)
                value["log_sha256"][case + "/fixture.log"] = replay.gate.release.digest(log)
            receipt = folder / "run" / "receipt.json"
            receipt.write_text(json.dumps(value))
            self.assertEqual(replay.verify(folder, controls.REVISION), value)
            self.assertEqual(len(list(replay.project(value))) - 1, 21)
            with self.assertRaises(RuntimeError):
                replay.verify(folder, "0"*40)
            receipt.write_text(json.dumps({k: v for k, v in value.items() if k != "cancellation"}))
            with self.assertRaises(RuntimeError):
                replay.verify(folder, controls.REVISION)
            receipt.write_text(json.dumps(value))
            log.write_text("altered")
            with self.assertRaises(RuntimeError):
                replay.verify(folder, controls.REVISION)
            log.write_text(case)
            archive.write_bytes(b"altered")
            with self.assertRaises(RuntimeError):
                replay.verify(folder, controls.REVISION)

    def test_sql_lag_and_host_prefix_are_observed_independently(self):
        value = controls.receipt()
        rows = list(replay.project(value))
        self.assertTrue(any("delivery / delivered\n" in row and ".delivered, [.accept, .pickup, .dropoff]" in row
                            for row in rows))
        self.assertTrue(any("delivery / delivered_reconciled\n" in row and ".completed," in row for row in rows))
        self.assertTrue(any("cancellation / before_poll\n" in row and ".cancelling, [.cancel]" in row for row in rows))
        self.assertTrue(any("cancellation / after_poll\n" in row and ".cancelled, [.cancel]" in row for row in rows))

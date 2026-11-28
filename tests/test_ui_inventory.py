import copy
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "ui_inventory", Path(__file__).resolve().parents[1] / "scripts/check-ui-inventory.py"
)
ui = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ui)


class InventoryTests(unittest.TestCase):
    def setUp(self):
        self.paths = {"apps/demo/mix.exs", "apps/demo/lib/demo.ex",
                      "apps/demo/test/demo_test.exs"}
        self.data = {"version": 1, "baseline_revision": "a" * 40,
                     "applications": [{"app": "demo", "disposition": "domain",
                                       "target": "Demo records", "mapping_status": "pending",
                                       "source_files": ["apps/demo/lib/demo.ex", "apps/demo/mix.exs"]}]}

    def test_inventory_is_not_mapping_coverage(self):
        report = ui.validate(self.data, self.paths)
        self.assertEqual(report["source_files_inventoried"], 2)
        self.assertEqual(report["applications_pending_mapping"], 1)
        self.assertEqual(report["applications_attested_mapped"], 0)

    def test_new_app(self):
        with self.assertRaisesRegex(ValueError, "missing applications"):
            ui.validate(self.data, self.paths | {"apps/new/mix.exs"})

    def test_new_source(self):
        with self.assertRaisesRegex(ValueError, "missing="):
            ui.validate(self.data, self.paths | {"apps/demo/lib/new.ex"})

    def test_deleted_source(self):
        with self.assertRaisesRegex(ValueError, "extra="):
            ui.validate(self.data, self.paths - {"apps/demo/lib/demo.ex"})

    def test_duplicate_app(self):
        self.data["applications"].append(copy.deepcopy(self.data["applications"][0]))
        with self.assertRaisesRegex(ValueError, "duplicate application"):
            ui.validate(self.data, self.paths)

    def test_duplicate_source(self):
        self.data["applications"][0]["source_files"].append("apps/demo/mix.exs")
        with self.assertRaisesRegex(ValueError, "duplicate or unsorted"):
            ui.validate(self.data, self.paths)

    def test_claimed_mapping(self):
        self.data["applications"][0]["mapping_status"] = "implemented"
        with self.assertRaisesRegex(ValueError, "cannot attest"):
            ui.validate(self.data, self.paths)

    def test_unknown_mode(self):
        self.data["applications"][0]["disposition"] = "auto_write"
        with self.assertRaisesRegex(ValueError, "invalid disposition"):
            ui.validate(self.data, self.paths)

    def test_cross_app_source(self):
        self.data["applications"][0]["source_files"].insert(0, "apps/another/lib/secret.ex")
        with self.assertRaisesRegex(ValueError, "extra="):
            ui.validate(self.data, self.paths)

    def test_unknown_version(self):
        self.data["version"] = True
        with self.assertRaisesRegex(ValueError, "unsupported"):
            ui.validate(self.data, self.paths)

    def test_duplicate_json_key(self):
        with self.assertRaisesRegex(ValueError, "duplicate JSON key"):
            ui.unique_object([("app", "demo"), ("app", "other")])

    def test_no_apps(self):
        with self.assertRaisesRegex(ValueError, "no umbrella applications"):
            ui.validate(self.data, set())


if __name__ == "__main__":
    unittest.main()

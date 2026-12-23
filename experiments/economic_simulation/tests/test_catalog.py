"""Catalog integrity: every claim is typed, licensed and consistent with code."""

import re
import tomllib
import unittest
from pathlib import Path

from experiments.economic_simulation.adapters import ADAPTERS
from experiments.economic_simulation.bridges import BRIDGES
from experiments.economic_simulation.catalog import (
    KINDS,
    LICENSE_CLASSES,
    STATUSES,
    coverage,
    find,
    load_catalog,
    select,
)
from experiments.economic_simulation.scenario import ScenarioError

PACKAGE = Path(__file__).resolve().parents[1]
CATALOG = load_catalog()
ENTRIES = CATALOG["entries"]


class CatalogTests(unittest.TestCase):
    def test_entries_use_the_controlled_vocabulary(self):
        for entry in ENTRIES:
            with self.subTest(entry=entry["id"]):
                self.assertIn(entry["kind"], KINDS)
                self.assertIn(entry["status"], STATUSES)
                self.assertIn(entry["license_class"], LICENSE_CLASSES)
                self.assertTrue(entry["dimensions"])
                self.assertLessEqual(
                    set(entry["dimensions"]), set(CATALOG["dimensions"])
                )
                self.assertTrue(entry["use"] and all(entry["limits"]))
                self.assertTrue(entry["url"].startswith("https://"))

    def test_identifiers_are_unique_and_rejected_sources_stay_out(self):
        identifiers = [e["id"] for e in ENTRIES]
        self.assertEqual(len(identifiers), len(set(identifiers)))
        rejected = CATALOG["rejected"]
        self.assertTrue(all(r["reason"] for r in rejected))
        self.assertFalse({r["id"] for r in rejected} & set(identifiers))
        self.assertFalse({r["url"] for r in rejected} & {e["url"] for e in ENTRIES})

    def test_missing_or_nonstandard_terms_are_never_called_permissive(self):
        for entry in ENTRIES:
            license_name = entry["license"]
            if license_name is None or "terms" in license_name:
                with self.subTest(entry=entry["id"]):
                    self.assertIn(entry["license_class"], ("unverified", "restricted"))
            elif "GPL" in license_name:
                with self.subTest(entry=entry["id"]):
                    self.assertIn(entry["license_class"], ("copyleft", "unverified"))

    def test_pinned_files_have_checksums_and_live_files_do_not_claim_them(self):
        for entry in select(CATALOG, kind="dataset"):
            for file in entry["files"]:
                with self.subTest(entry=entry["id"], file=file["name"]):
                    self.assertEqual(Path(file["name"]).name, file["name"])
                    if entry["status"] == "pinned":
                        self.assertRegex(file["md5"], r"\A[0-9a-f]{32}\Z")
                        self.assertGreater(file["bytes"], 0)
                    else:
                        self.assertIsNone(file["md5"])

    def test_adapter_entries_match_code_and_dependency_pins(self):
        extras = tomllib.loads((PACKAGE / "pyproject.toml").read_text())["project"][
            "optional-dependencies"
        ]
        pins = {}
        for name, (_, distribution, extra) in ADAPTERS.items():
            package, version = re.fullmatch(r"(.+)==(.+)", extras[extra][0]).groups()
            self.assertEqual(package, distribution.lower(), name)
            pins[package] = version
        cataloged = {
            entry["id"]: entry["version"] for entry in select(CATALOG, status="adapter")
        }
        self.assertEqual(cataloged, pins)

    def test_bridges_connect_real_datasets_to_real_adapters(self):
        for name, (dataset, adapter, _) in BRIDGES.items():
            with self.subTest(bridge=name):
                self.assertEqual(find(dataset)["status"], "pinned")
                self.assertIn(adapter, ADAPTERS)

    def test_empty_dimensions_are_declared_gaps(self):
        empty = {d for d, row in coverage(CATALOG).items() if not sum(row.values())}
        self.assertEqual(empty, set(CATALOG["known_gaps"]))

    def test_filters_compose_and_unknown_names_fail(self):
        chosen = select(CATALOG, "credit_clearing", kind="dataset", status="pinned")
        self.assertIn("sarafu_network", [e["id"] for e in chosen])
        with self.assertRaises(ScenarioError):
            select(CATALOG, "not_a_dimension")
        with self.assertRaises(ScenarioError):
            find("not_an_entry")


if __name__ == "__main__":
    unittest.main()

import copy
import importlib.util
import tempfile
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "ui_schema_coverage", Path(__file__).resolve().parents[1] / "scripts/ui-schema-coverage.py"
)
ui = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ui)

CONFIG = "config :coop_substrate, :domains, demo: Domain.Admission\n"
REGISTRY = """
  defp core_types do
    @builtin_types
    |> Map.merge(Demo.Admission.event_types())
    |> Map.merge(Application.get_env(:coop_substrate, :extra_event_types, %{}))
  end
"""

SOURCE = """defmodule Demo.Order do
  defstruct [:id]

  defmodule Line do
    use Ash.Resource
  end
end

defmodule Demo.Schema do
  require OpenApiSpex
  OpenApiSpex.schema(%{type: :object})
end
"""


class SchemaCoverageTests(unittest.TestCase):
    def setUp(self):
        self.apps = {"demo", "bare"}
        self.snapshot = {"version": 1, "sources": ["Demo.Admission", "Domain.Admission"], "event_types": [
            {"type": "DemoPlaced", "app": "demo", "source": "Demo.Admission", "required_roles": ["member"],
             "disclosure_class": "commons", "stream": ":chapter_scoped",
             "fields": [{"name": "id", "type": "string", "required": True},
                        {"name": "note", "type": "string", "required": False}]}]}
        self.events = ui.validate_snapshot(self.snapshot, self.apps, REGISTRY, CONFIG)
        self.modules = {"Demo.Order": {"app": "demo", "path": "apps/demo/lib/order.ex", "shapes": ["struct"]}}
        self.cov = ui.reconcile(None, self.events, self.modules, "s" * 64, self.apps)

    def check(self, cov=None):
        ui.validate_coverage(cov or self.cov, self.events, self.modules, "s" * 64, self.apps)

    def test_everything_starts_pending_and_nothing_is_mapped(self):
        self.check()
        rep = ui.report(self.cov, {"applications": [{"app": "demo", "disposition": "domain"},
                                                    {"app": "bare", "disposition": "domain"}]})
        self.assertEqual(rep["totals"]["mapped"], 0)
        self.assertEqual(rep["totals"]["pending"], 5)  # type, 2 fields, module, bare app
        self.assertEqual(rep["applications_without_discovered_schema"], ["bare"])

    def test_mapped_is_refused(self):
        self.cov["event_types"][0]["fields"][0]["status"] = "mapped"
        with self.assertRaisesRegex(ValueError, "descriptor binding"):
            self.check()

    def test_exclusion_needs_reason(self):
        self.cov["modules"][0]["status"] = "excluded"
        with self.assertRaisesRegex(ValueError, "excluded reason"):
            self.check()
        self.cov["modules"][0]["reason"] = "GenServer state, never displayed"
        self.check()

    def test_reason_only_on_exclusions(self):
        self.cov["modules"][0]["reason"] = "planned"
        with self.assertRaisesRegex(ValueError, "only for excluded"):
            self.check()

    def test_new_event_type_is_unclassified(self):
        self.events["DemoShipped"] = {"app": "demo", "fields": []}
        with self.assertRaisesRegex(ValueError, "unclassified event types"):
            self.check()

    def test_new_field_is_unclassified(self):
        self.events["DemoPlaced"]["fields"] = ["id", "note", "total"]
        with self.assertRaisesRegex(ValueError, "fields differ"):
            self.check()

    def test_removed_event_type_is_stale(self):
        del self.events["DemoPlaced"]
        with self.assertRaisesRegex(ValueError, "stale event type"):
            self.check()

    def test_new_module_is_unclassified(self):
        self.modules["Demo.Cart"] = {"app": "demo", "path": "apps/demo/lib/cart.ex", "shapes": ["struct"]}
        with self.assertRaisesRegex(ValueError, "unclassified schema modules"):
            self.check()

    def test_changed_module_shape(self):
        self.modules["Demo.Order"]["shapes"] = ["ash_resource", "struct"]
        with self.assertRaisesRegex(ValueError, "discovered"):
            self.check()

    def test_owner_change(self):
        self.events["DemoPlaced"]["app"] = "bare"
        with self.assertRaisesRegex(ValueError, "owner changed"):
            self.check()

    def test_duplicate_entry(self):
        self.cov["modules"].append(copy.deepcopy(self.cov["modules"][0]))
        with self.assertRaisesRegex(ValueError, "duplicate or unsorted"):
            self.check()

    def test_schemaless_app_must_be_listed(self):
        self.cov["applications_without_discovered_schema"] = []
        with self.assertRaisesRegex(ValueError, "without discovered schema"):
            self.check()

    def test_unknown_key_and_version(self):
        bad = copy.deepcopy(self.cov)
        bad["modules"][0]["writable"] = True
        with self.assertRaisesRegex(ValueError, "invalid keys"):
            self.check(bad)
        bad = copy.deepcopy(self.cov)
        bad["version"] = True
        with self.assertRaisesRegex(ValueError, "unsupported coverage version"):
            self.check(bad)

    def test_snapshot_binding(self):
        with self.assertRaisesRegex(ValueError, "different event schema snapshot"):
            ui.validate_coverage(self.cov, self.events, self.modules, "t" * 64, self.apps)

    def test_reconcile_keeps_exclusions_and_drops_stale(self):
        self.cov["modules"][0].update(status="excluded", reason="internal")
        self.modules = {"Demo.Order": self.modules["Demo.Order"],
                        "Demo.Cart": {"app": "demo", "path": "apps/demo/lib/cart.ex", "shapes": ["struct"]}}
        new = ui.reconcile(self.cov, self.events, self.modules, "s" * 64, self.apps)
        by = {m["module"]: m for m in new["modules"]}
        self.assertEqual(by["Demo.Order"]["reason"], "internal")
        self.assertEqual(by["Demo.Cart"]["status"], "pending")

    def test_the_configured_domains_are_a_source_after_the_registrys_own(self):
        two = "config :coop_substrate, :domains,\n  a: A.Admission,\n  b: B.Rules\n"
        self.assertEqual(ui.registry_sources(REGISTRY, two), ["Demo.Admission", "A.Admission", "B.Rules"])
        for config in ("import Config\n", CONFIG + CONFIG):
            with self.assertRaisesRegex(ValueError, ":domains"):
                ui.registry_sources(REGISTRY, config)

    def test_snapshot_sources_must_match_registry(self):
        self.snapshot["sources"] = []
        with self.assertRaisesRegex(ValueError, "core_types"):
            ui.validate_snapshot(self.snapshot, self.apps, REGISTRY, CONFIG)

    def test_snapshot_rejects_unknown_field_type_and_app(self):
        bad = copy.deepcopy(self.snapshot)
        bad["event_types"][0]["fields"][0]["type"] = "float"
        with self.assertRaisesRegex(ValueError, "unsupported field spec"):
            ui.validate_snapshot(bad, self.apps, REGISTRY, CONFIG)
        bad = copy.deepcopy(self.snapshot)
        bad["event_types"][0]["app"] = "ghost"
        with self.assertRaisesRegex(ValueError, "unknown application"):
            ui.validate_snapshot(bad, self.apps, REGISTRY, CONFIG)

    def test_duplicate_json_key(self):
        with self.assertRaisesRegex(ValueError, "duplicate JSON key"):
            ui.load_text('{"a": 1, "a": 2}')

    def test_discovery_nests_modules_and_finds_shapes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "apps/demo/lib").mkdir(parents=True)
            (root / "apps/demo/lib/order.ex").write_text(SOURCE)
            found = ui.discover_modules(root, {"apps/demo/lib/order.ex"})
        self.assertEqual(found, {
            "Demo.Order": {"app": "demo", "path": "apps/demo/lib/order.ex", "shapes": ["struct"]},
            "Demo.Order.Line": {"app": "demo", "path": "apps/demo/lib/order.ex", "shapes": ["ash_resource"]},
            "Demo.Schema": {"app": "demo", "path": "apps/demo/lib/order.ex", "shapes": ["openapi_schema"]},
        })

    def test_ash_resource_requires_complete_module_name(self):
        cases = {
            "Bare": "use Ash.Resource",
            "Options": "use Ash.Resource, data_layer: :embedded",
            "Multiline": "use Ash.Resource,\n    data_layer: :embedded",
            "Comment": "use Ash.Resource # resource",
            "Whitespace": "use Ash.Resource \t",
            "Validation": "use Ash.Resource.Validation",
            "Change": "use Ash.Resource.Change, option: true",
            "Other": "use Ash.Resource.Other",
            "Nested": "use Ash.Resource.Validation.Other",
            "Prefix": "use Ash.Resourceful",
            "SpacedDot": "use Ash.Resource .Validation",
            "Mixed": "use Ash.Resource.Change\n  defstruct [:id]",
        }
        path = "apps/demo/lib/ash.ex"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / path).parent.mkdir(parents=True)
            (root / path).write_text("\n".join(
                f"defmodule Demo.{name} do\n  {body}\nend\n"
                for name, body in cases.items()
            ), encoding="utf-8")
            found = ui.discover_modules(root, {path})
        expected = {f"Demo.{name}": {"app": "demo", "path": path,
                                       "shapes": ["ash_resource"]}
                    for name in ("Bare", "Options", "Multiline", "Comment", "Whitespace")}
        expected["Demo.Mixed"] = {"app": "demo", "path": path, "shapes": ["struct"]}
        self.assertEqual(found, expected)

    def test_callback_only_app_remains_pending_after_reconcile(self):
        path = "apps/bare/lib/callback.ex"
        callback = "Bare.Callback"
        old_modules = {**self.modules, callback: {
            "app": "bare", "path": path, "shapes": ["ash_resource"]}}
        old_modules = dict(sorted(old_modules.items()))
        old = ui.reconcile(None, self.events, old_modules, "s" * 64, self.apps)
        next(row for row in old["modules"] if row["module"] == "Demo.Order").update(
            status="excluded", reason="internal")
        ui.validate_coverage(old, self.events, old_modules, "s" * 64, self.apps)
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / path).parent.mkdir(parents=True)
            (root / path).write_text(
                "defmodule Bare.Callback do\n  use Ash.Resource.Validation\nend\n",
                encoding="utf-8")
            corrected = ui.discover_modules(root, {path})
        self.assertEqual(corrected, {})
        with self.assertRaisesRegex(ValueError, "stale schema module"):
            ui.validate_coverage(old, self.events, self.modules, "s" * 64, self.apps)
        new = ui.reconcile(old, self.events, self.modules, "s" * 64, self.apps)
        self.assertEqual(new["applications_without_discovered_schema"],
                         [{"app": "bare", "status": "pending"}])
        self.assertEqual(new["event_types"], old["event_types"])
        self.assertEqual(new["event_schema_snapshot_sha256"], old["event_schema_snapshot_sha256"])
        self.assertEqual(new["modules"], [row for row in old["modules"]
                                          if row["module"] != callback])
        self.assertEqual(new["modules"][0]["status"], "excluded")
        self.assertEqual(new["modules"][0]["reason"], "internal")
        ui.validate_coverage(new, self.events, self.modules, "s" * 64, self.apps)

    def test_discovery_refuses_module_in_two_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "apps/demo/lib").mkdir(parents=True)
            for name in ("a.ex", "b.ex"):
                (root / "apps/demo/lib" / name).write_text("defmodule Demo.X do\n  defstruct []\nend\n")
            with self.assertRaisesRegex(ValueError, "defined in"):
                ui.discover_modules(root, {"apps/demo/lib/a.ex", "apps/demo/lib/b.ex"})


if __name__ == "__main__":
    unittest.main()

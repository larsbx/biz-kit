"""The v1 -> v2 converter (§2.6) loses no check: over the last v1 coverage and fixtures."""
import json
import shutil
import subprocess
import sys
import unittest
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path, PurePosixPath
from tempfile import TemporaryDirectory
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
ROOT = SCRIPTS.parent
CONVERTER = SCRIPTS / "formal_registry_migrate.py"
AUDIT = SCRIPTS / "formal_registry_audit.py"


def load(path):
    spec = spec_from_file_location(path.stem, path)
    module = module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


migrate = load(CONVERTER)
lib = migrate.lib
# formal/coverage.json as the commit that retired v1 found it, byte for byte.
V1_FILE = Path(__file__).with_name("fixtures") / "formal_coverage_v1.json"
V1 = lib.parse(V1_FILE.read_text(encoding="utf-8"))
# The catalog as the migration saw it: the apps v1 accounted for. An app registered after the
# migration (scf_host) has its obligation written into formal/registry.json, not converted.
_V1_RAW = json.loads(V1_FILE.read_text(encoding="utf-8"))
RECORDS = {app: ob for app, ob in lib.catalog(ROOT).items() if app in {*_V1_RAW["covered"], *_V1_RAW["uncovered"]}}


def v1_checks(v1):
    """The v1 audit's quint_checks; a v1 entry without main ran Quint's default, the file's own module."""
    return {(e["quint"], e.get("main", PurePosixPath(e["quint"]).stem), e.get("control", "-"), e["invariant"],
             e["witness"], e.get("max_steps", 6)) for es in v1["covered"].values() for e in es if "quint" in e}


def v1_lean(v1):
    """v1's (module, theorem) pairs; each theorem is declared in its module's namespace."""
    return {(e["lean"], f"{e['lean']}.{e['theorem']}") for es in v1["covered"].values() for e in es if "lean" in e}


def v2_checks(registry):
    return {row[:6] for row in lib.quint_plan(registry)}


def v2_lean(registry):
    return {(module, o["lean"]["model_theorem"]["name"]) for o in registry["obligations"].values()
            if "lean" in o for module in o["lean"]["modules"]}


def only(*apps):
    return {"covered": {app: V1["covered"][app] for app in apps}, "uncovered": []}


class LastV1Test(unittest.TestCase):
    """The last v1 coverage, converted: the same checks, pairs and catalog coverage."""

    def setUp(self):
        self.v2 = migrate.convert(V1, RECORDS)

    def test_no_quint_check_is_lost(self):
        self.assertEqual(37, len(v1_checks(V1)))
        self.assertEqual(v1_checks(V1), v2_checks(self.v2))

    def test_lean_pairs_are_kept(self):
        self.assertEqual(4, len(v1_lean(V1)))
        self.assertEqual(v1_lean(V1), v2_lean(self.v2))

    def test_uncovered_and_catalog_coverage_are_kept(self):
        obligations = self.v2["obligations"]
        self.assertEqual((set(V1["covered"]), V1["uncovered"]),
                         ({o["app"] for o in obligations.values()}, self.v2["uncovered"]))
        self.assertEqual(set(RECORDS), {o["app"] for o in obligations.values()} | set(self.v2["uncovered"]))
        self.assertEqual(["agent_core"], migrate.convert({**only("keel"), "uncovered": ["agent_core"]},
                                                         RECORDS)["uncovered"])

    def test_36_schema_valid_obligations_at_modeled(self):
        obligations = self.v2["obligations"]
        self.assertEqual((36, 32, 4), (len(obligations), sum("quint" in o for o in obligations.values()),
                                       sum("lean" in o for o in obligations.values())))
        self.assertEqual([], lib.schema_problems(self.v2))
        self.assertEqual({"modeled"}, {o["level"] for o in obligations.values()})
        self.assertEqual({"modeled"}, {lib.level(o) for o in obligations.values()})

    def test_the_committed_registry_keeps_every_v1_check(self):
        committed = lib.parse((ROOT / lib.REGISTRY).read_text(encoding="utf-8"))
        self.assertLessEqual(v1_checks(V1), v2_checks(committed))
        self.assertLessEqual(v1_lean(V1), v2_lean(committed))
        self.assertLessEqual(set(V1["covered"]), {o["app"] for o in committed["obligations"].values()})
        self.assertLessEqual(set(committed["uncovered"]), set(V1["uncovered"]))

    def test_conversion_is_deterministic(self):
        runs = [subprocess.run([sys.executable, "-I", str(CONVERTER), str(V1_FILE)], capture_output=True,
                               text=True, encoding="utf-8") for _ in range(2)]
        self.assertEqual([(0, "")] * 2, [(r.returncode, r.stderr) for r in runs])
        self.assertEqual(runs[0].stdout, runs[1].stdout)
        self.assertEqual(self.v2, json.loads(runs[0].stdout))
        reordered = {**V1, "covered": dict(reversed(V1["covered"].items()))}
        self.assertEqual(json.dumps(self.v2), json.dumps(migrate.convert(reordered, RECORDS)))

    def test_the_cli_refuses_a_document_it_cannot_read_or_convert(self):
        with TemporaryDirectory() as directory:
            for text, code, message in [
                    ('{"covered": {}, "covered": {}}', 2, "duplicate JSON key: covered"),
                    ('{"covered": [], "uncovered": []}', 1, "coverage.covered: expected an object"),
                    (json.dumps({"covered": {"keel": [{**V1["covered"]["keel"][0], "main": "other"}]},
                                 "uncovered": []}), 1, "v1 group keel.other has no id in the migration table")]:
                with self.subTest(text=text):
                    path = Path(directory) / "coverage.json"
                    path.write_text(text)
                    result = subprocess.run([sys.executable, "-I", str(CONVERTER), str(path)],
                                            capture_output=True, text=True)
                    self.assertEqual((code, ""), (result.returncode, result.stdout))
                    self.assertIn(message, result.stderr)
                    self.assertNotIn("Traceback", result.stderr)


class FixtureTest(unittest.TestCase):
    def convert(self, *apps):
        return migrate.convert(only(*apps), RECORDS)["obligations"]

    def test_key_fence_entries_merge_into_one_obligation(self):
        obligations = self.convert("coop_substrate")
        log, fence = obligations["coop_substrate.log"], obligations["coop_substrate.key_fence"]
        self.assertEqual(["coop_substrate.key_fence", "coop_substrate.log"], sorted(obligations))
        self.assertEqual(["obligationWitness", "remediationWitness", "crossChapterWitness", "rotationWitness",
                          "revocationWitness"], fence["quint"]["witnesses"])
        self.assertEqual(("key_fence_spec", "key_fence", "key_fence_control"),
                         tuple(fence["quint"][k] for k in ("spec", "main", "control")))
        # v1's subject, every key the gate binds, was always wider than the fence's holders: no
        # KeyFence holder claims member keys, task grants, group-buy keys or interview consents. The
        # migration's statement keeps v1's rule for the holders holder/1 named then; the committed
        # registry's adds the SCF accountant grants (#471) and the merchant catalog grants (#81) it
        # has held since, and nothing else.
        stale, rule = V1["covered"]["coop_substrate"][1]["note"].split(": ", 1)
        subject, narrowed = fence["statement"].split(": ", 1)
        self.assertEqual(("A key the append gate binds is bound by no other holder in its chapter", rule),
                         (stale, narrowed))
        self.assertEqual("A key bound by a role declaration, a restaurant grant, a dispatcher grant, an active "
                         "procurement route or an active procurement operator grant is bound by no other of these "
                         "holders in its chapter", subject)
        committed = lib.parse((ROOT / lib.REGISTRY).read_text(encoding="utf-8"))["obligations"]
        self.assertEqual(migrate.STATEMENTS["coop_substrate.key_fence"], fence["statement"])
        self.assertEqual(
            migrate.STATEMENTS["coop_substrate.key_fence"]
            .replace("an active procurement route or an active procurement operator grant",
                     "an active procurement route, an active procurement operator grant, an active SCF "
                     "accountant grant or an active merchant catalog grant")
            .replace("and the procurement operators, who may share one key across cooperatives",
                     "the procurement operators, who may share one key across cooperatives, each SCF "
                     "accountant, who may hold one key across the chapter's entities, and each merchant's "
                     "catalog grants"),
            committed["coop_substrate.key_fence"]["statement"])
        self.assertEqual(("additional", None), (fence["catalog_role"], fence.get("catalog_obligation_sha256")))
        self.assertEqual(("first_formal_obligation", lib.digest(RECORDS["coop_substrate"])),
                         (log["catalog_role"], log["catalog_obligation_sha256"]))
        restaurant = self.convert("restaurant_core")
        self.assertEqual(["restaurant_core.admission", "restaurant_core.key_fence"], sorted(restaurant))
        self.assertEqual(["obligationWitness", "revocationWitness"],
                         restaurant["restaurant_core.key_fence"]["quint"]["witnesses"])

    def test_scf_core_stays_two_obligations_until_a_bridge_exists(self):
        obligations = self.convert("scf_core")
        quint, lean = obligations["scf_core.ledger_quint"], obligations["scf_core.ledger_lean"]
        self.assertEqual(["scf_core.ledger_lean", "scf_core.ledger_quint"], sorted(obligations))
        self.assertEqual(({"quint"}, {"lean"}), ({"quint", "lean"} & set(quint), {"quint", "lean"} & set(lean)))
        # The catalog describes both halves; only the Lean model states the projection half.
        self.assertEqual(("additional", "first_formal_obligation"), (quint["catalog_role"], lean["catalog_role"]))
        self.assertEqual(lib.digest(RECORDS["scf_core"]), lean["catalog_obligation_sha256"])

    def test_stale_notes_are_replaced(self):
        for app, stale, fact in [("biz_kit_cluster", "no fencing token exists", "expected version"),
                                 ("dispatch", "not enforced in code", "one_active_per_vehicle"),
                                 ("keel", "not enforced by can?/4", "valid_at?/2")]:
            with self.subTest(app=app):
                self.assertIn(stale, V1["covered"][app][0]["note"])
                [statement] = [o["statement"] for o in self.convert(app).values()]
                self.assertNotIn(stale, statement)
                self.assertIn(fact, statement)

    def test_entries_without_a_note_get_a_statement_of_their_model(self):
        for app in ("procurement_host", "task_host", "scf_core"):
            with self.subTest(app=app):
                quint = next(o for o in self.convert(app).values() if "quint" in o)
                self.assertNotIn("note", V1["covered"][app][0])
                self.assertNotEqual(RECORDS[app], quint["statement"])

    def test_seeds_follow_the_reviewed_tables(self):
        obligations = migrate.convert(V1, RECORDS)["obligations"]
        fit = {app: {o["model_fit"] for o in obligations.values() if o["app"] == app} for app in RECORDS}
        loose = {"keel", "hawala_capability", "school_ops", "spruce_goose", "marketing_core", "restaurant_host"}
        static = {"barter_core", "biz_kit_extension", "biz_kit_composition", "proof_bank_core"}
        self.assertEqual({app: {"loose" if app in loose else "by_construction" if app in static else "abstracted"}
                          for app in RECORDS}, fit)
        for ob, o in obligations.items():
            with self.subTest(ob=ob):
                self.assertEqual(migrate.REFINEMENT, o["not_established"][0])
                self.assertLess(1, len(o["not_established"]))  # and at least one honesty note of its own
                q = o.get("quint", {"main": "-", "spec": "-_spec"})
                single = ob == "agent_ops_store.lease_fencing"  # lease_fencing.qnt is one module
                self.assertEqual(q["main"] if single else f"{q['main']}_spec", q["spec"])
        self.assertEqual("CHECK_COMPILED_PIN", obligations["bizops_kb.manifest_pin"]["quint"]["guard_const"])
        self.assertEqual({"bizops_kb.manifest_pin"},
                         {ob for ob, o in obligations.items() if "guard_const" in o.get("quint", {})})

    def test_lean_statements_are_pinned_from_the_table(self):
        lean = {ob: o["lean"]["model_theorem"] for ob, o in migrate.convert(V1, RECORDS)["obligations"].items()
                if "lean" in o}
        self.assertEqual(["commerce_core.tax_shares", "inventory_core.stock", "research_core.release_consent",
                          "scf_core.ledger_lean"], sorted(lean))
        self.assertEqual({t["name"]: t["statement"] for t in lean.values()}, migrate.LEAN_STATEMENTS)
        self.assertEqual("∀ {s : BizKitInventory.Stock}, BizKitInventory.Reachable s → BizKitInventory.Safe s",
                         lean["inventory_core.stock"]["statement"])
        unknown = {"covered": {"inventory_core": [{"lean": "BizKitInventory", "theorem": "other_safe"}]},
                   "uncovered": []}
        with self.assertRaisesRegex(ValueError, "no id in the migration table"):
            migrate.convert(unknown, RECORDS)

    def test_a_v1_depth_survives_into_the_plan(self):
        deeper = {"covered": {"keel": [{**V1["covered"]["keel"][0], "max_steps": 8}]}, "uncovered": []}
        self.assertEqual(v1_checks(deeper), v2_checks(migrate.convert(deeper, RECORDS)))
        self.assertEqual({8}, {check[5] for check in v1_checks(deeper)})

    def test_two_v1_groups_cannot_take_one_id(self):
        keel = V1["covered"]["keel"][0]
        twin = {**keel, "main": "keel_v2", "control": "keel_v2_control"}
        with patch.dict(migrate.IDS, {"keel.keel_v2": "keel.temporal_ownership"}):
            with self.assertRaisesRegex(ValueError, "obligation id keel.temporal_ownership is taken by v1 groups "
                                                    r"\['keel.keel', 'keel.keel_v2'\]"):
                migrate.convert({"covered": {"keel": [keel, twin]}, "uncovered": []}, RECORDS)

    def test_an_entry_outside_the_tables_fails_closed(self):
        entry = {**V1["covered"]["keel"][0], "main": "keel_v2", "control": "keel_v2_control"}
        with self.assertRaisesRegex(ValueError, "v1 group keel.keel_v2 has no id in the migration table"):
            migrate.convert({"covered": {"keel": [entry]}, "uncovered": []}, RECORDS)
        for name in ("Absent.obligation", "BizKitCommerce.other"):
            with self.subTest(name=name):
                with self.assertRaisesRegex(ValueError, f"Lean theorem {name} has no statement"):
                    migrate.pinned({"modules": ["X"], "model_theorem": {"name": name}, "witnesses": {}})


class AuditBaseTest(unittest.TestCase):
    """The audit migrates a v1 ratchet base with this converter, so its ids are the registry's."""

    def test_a_v1_base_is_compared_under_the_converted_ids(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            git = lambda *args: subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True)
            model, conformance_root = "formal/quint/obligations/keel.qnt", "formal/lean/BizKitConformance.lean"
            for path in (model, conformance_root):  # the audit's project rule reads the conformance root
                (root / path).parent.mkdir(parents=True)
                shutil.copy(ROOT / path, root / path)
            (root / lib.CATALOG).parent.mkdir(parents=True)
            (root / lib.CATALOG).write_text(json.dumps(
                {"records": [{"id": "keel", "first_formal_obligation": RECORDS["keel"]}]}))
            (root / lib.COVERAGE).write_text(json.dumps(only("keel")))
            git("init", "-q")
            git("add", "-A")
            git("-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "v1")
            (root / lib.REGISTRY).write_text(json.dumps(migrate.convert(only("keel"), {"keel": RECORDS["keel"]})))
            result = subprocess.run([sys.executable, "-I", str(AUDIT), "--root", str(root), "--base-ref", "HEAD"],
                                    capture_output=True, text=True)
            report = json.loads(result.stdout)
            self.assertEqual((0, [], {"keel.temporal_ownership": "modeled"}),
                             (result.returncode, report["problems"], report["levels"]))
            self.assertEqual({"base": "HEAD", "migrated_v1": True, "mode": "enforced"}, report["ratchet"])


if __name__ == "__main__":
    unittest.main()

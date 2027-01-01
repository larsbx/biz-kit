"""Negative controls for evidence admission; these do not execute delivery."""
from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import uuid

import packaged_acceptance as gate

REVISION = "a" * 40
HOST_HASH, PEER_HASH = "b" * 64, "c" * 64
TRIP = dict(order_id="one-order", tenant_id=str(uuid.UUID(int=1)), load_id=str(uuid.UUID(int=2)),
            assignment_id=str(uuid.UUID(int=3)), courier_id=str(uuid.UUID(int=4)), status="COMPLETED",
            load_count=1, assignment_count=1)
DIGESTS = dict(picked_up="d" * 64, delivered="e" * 64)


def receipt():
    steps = []
    for version, op in enumerate(("accept", "picked_up", "delivered")):
        payload = {key: TRIP[key] for key in ("order_id", "tenant_id", "load_id", "assignment_id")}
        payload.update(op=op, merchant_id="shop", automated=True, expected_version=version)
        if version:
            digest = DIGESTS[op]
            payload.update(proof_digest=digest, proof_id=str(uuid.UUID(bytes=bytes.fromhex(digest)[:16])))
        steps.append(dict(chapter="chapter", payload=payload, signer_count=1, signature_count=1,
                          signer_key_id="acceptance-dispatch", signer_role="restaurant_dispatch"))
    actions = ["migrate", "bootstrap", "tls_probe", "tls_probe", "worker", "receipt", "receipt",
               "worker", "receipt", "receipt", "worker", "receipt", "cleanup"]
    observations = [dict(action=action, ok=True, bundled_erts=True, no_canonical_appender=True,
                         source_os_pid=str(100 + i)) for i, action in enumerate(actions)]
    for row, refusal in zip(observations[2:4], ("unknown_ca", "hostname_check_failed")):
        row.update(tls_refusal=refusal, no_http_request=True)
    for row, status in zip((row for row in observations if row["action"] == "receipt"), (422, 422, 200, 200, 200)):
        row.update(portal_status=status, unauthenticated_denied=True, missing_csrf_denied=True)
    observations[-1]["cleaned_up"] = True
    return dict(kind=gate.KIND, revision=REVISION, restaurant_artifact_sha256=HOST_HASH,
                dispatch_artifact_sha256=PEER_HASH, trust="unsigned-runner-observation",
                restaurant_profile="prod", dispatch_profile="test", live_delivery=False, browser_checkout=False,
                checks={key: True for key in gate.CHECKS}, chapter="chapter", merchant="shop", trip=dict(TRIP),
                handoff_code_sha256=dict(DIGESTS), dispatch_observations=observations,
                canonical_delivery=dict(order_id="one-order", state="completed", delivery_phase="delivered",
                    menu_revision=2, total=1325, lines=[dict(item_id="margherita"),
                    dict(item_id="special", gift=True, unit_minor=0)], stock=dict(on_hand=0, available=0),
                    verified_chains=True, host_pid="200", head=dict(global_seq=20, global_hash="f" * 64), steps=steps))


class ReceiptControls(unittest.TestCase):
    def validate(self, value):
        gate.validate_receipt(value, REVISION, HOST_HASH, PEER_HASH)

    def test_exact_complete_synthetic_observation_is_admitted(self):
        self.validate(receipt())

    def test_revision_archives_and_execution_boundary_are_required(self):
        for key, wrong in (("revision", "e" * 40), ("restaurant_artifact_sha256", PEER_HASH),
                           ("dispatch_artifact_sha256", HOST_HASH), ("kind", "source-only"),
                           ("trust", "signed"), ("live_delivery", True), ("browser_checkout", True),
                           ("dispatch_profile", "prod"), ("restaurant_profile", "test")):
            value = receipt()
            value[key] = wrong
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                self.validate(value)

    def test_each_gate_must_have_exact_boolean_success(self):
        for key in gate.CHECKS:
            for wrong in (False, None, 1, "passed"):
                value = receipt()
                value["checks"][key] = wrong
                with self.subTest(key=key, wrong=wrong), self.assertRaises(RuntimeError):
                    self.validate(value)
            value = receipt()
            del value["checks"][key]
            with self.assertRaises(RuntimeError):
                self.validate(value)

    def test_other_order_tenant_load_or_assignment_is_refused(self):
        for index in range(3):
            for key in ("order_id", "merchant_id", "tenant_id", "load_id", "assignment_id"):
                value = receipt()
                value["canonical_delivery"]["steps"][index]["payload"][key] = "other"
                with self.subTest(index=index, key=key), self.assertRaises(RuntimeError):
                    self.validate(value)

    def test_reordered_duplicate_missing_or_wrongly_signed_custody_is_refused(self):
        for indexes in ((0, 1), (0, 2, 1), (0, 1, 2, 2)):
            value = receipt()
            steps = value["canonical_delivery"]["steps"]
            value["canonical_delivery"]["steps"] = [deepcopy(steps[i]) for i in indexes]
            with self.assertRaises(RuntimeError):
                self.validate(value)
        for key, wrong in (("signer_count", 2), ("signature_count", 0),
                           ("signer_key_id", "other"), ("signer_role", "procurement_dispatch")):
            value = receipt()
            value["canonical_delivery"]["steps"][1][key] = wrong
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                self.validate(value)

    def test_wrong_proof_and_stock_or_missing_gift_is_refused(self):
        mutations = (
            lambda d: d["stock"].update(on_hand=1),
            lambda d: d["lines"][1].update(gift=False),
            lambda d: d["lines"][1].update(unit_minor=3000),
            lambda d: d.update(total=4505),
            lambda d: d.update(menu_revision=1),
            lambda d: d.update(verified_chains=False),
            lambda d: d["steps"][2]["payload"].update(proof_digest="c" * 64),
            lambda d: d["steps"][2]["payload"].update(proof_id=str(uuid.UUID(int=1))),
        )
        for mutate in mutations:
            value = receipt()
            mutate(value["canonical_delivery"])
            with self.assertRaises(RuntimeError):
                self.validate(value)

    def test_co_resident_process_skipped_refusals_and_missing_cleanup_are_refused(self):
        for mutate in (
            lambda v: v["dispatch_observations"][4].update(source_os_pid="100"),
            lambda v: v["canonical_delivery"].update(host_pid="100"),
            lambda v: v["dispatch_observations"][4].update(no_canonical_appender=False),
            lambda v: v["dispatch_observations"][2].update(no_http_request=False),
            lambda v: v["dispatch_observations"][5].update(portal_status=200),
            lambda v: v["dispatch_observations"][5].update(missing_csrf_denied=False),
            lambda v: v["dispatch_observations"][-1].update(cleaned_up=False),
            lambda v: v["trip"].update(assignment_count=2),
        ):
            value = receipt()
            mutate(value)
            with self.assertRaises(RuntimeError):
                self.validate(value)

    def test_failed_rerun_removes_previous_success_before_preflight(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            prior = root / "receipt.json"
            prior.write_text(json.dumps(receipt()))
            script = Path(gate.__file__).resolve()
            result = subprocess.run([sys.executable, str(script), "--restaurant-archive", str(root / "missing"),
                "--dispatch-archive", str(root / "missing2"), "--revision", REVISION,
                "--receipts", str(root)], env={"PATH": "/usr/bin:/bin"}, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(prior.exists())


if __name__ == "__main__":
    unittest.main()

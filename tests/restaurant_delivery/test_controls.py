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


def scenario(cancel):
    chapter = "cancel" if cancel else "chapter"
    trip = dict(TRIP)
    if cancel:
        trip.update(order_id="cancelled-order", status="CANCELLED")
        for i, key in enumerate(gate.TRIP_KEYS[1:], 10):
            trip[key] = str(uuid.UUID(int=i))
    trip["external_reference"] = f"restaurant:{chapter}:shop:{trip['order_id']}"
    plan = gate.CANCELLATION if cancel else gate.DELIVERY
    rows = [dict(action=a) for a in ("migrate", "bootstrap", "tls_probe", "tls_probe")]
    rows[1].update(tenant_id=trip["tenant_id"], courier_id=trip["courier_id"])
    for row, refusal in zip(rows[2:], ("unknown_ca", "hostname_check_failed")):
        row.update(tls_refusal=refusal, no_http_request=True)
    for action, status, *portal in plan:
        row = dict(trip, action=action, status=status)
        if portal:
            row.update(phase=portal[0], portal_status=portal[1], unauthenticated_denied=True, missing_csrf_denied=True)
        if action == "delayed_pickup":
            row.update(host_status=422, refusal="delivery_order_not_ready", proof_digest=DIGESTS["picked_up"])
        rows.append(row)
    rows.append(dict(action="cleanup", cleaned_up=True, tenant_id=trip["tenant_id"]))
    for i, row in enumerate(rows):
        row.update(ok=True, bundled_erts=True, no_canonical_appender=True, source_os_pid=str(100+i))

    snapshots = {}
    steps = []

    def snapshot(keys, pid, state, phase, seq, cancellations=None):
        for key in keys.split():
            snapshots[key] = dict(order_id=trip["order_id"], state=state, delivery_phase=phase,
                menu_revision=2, total=1325, lines=[dict(item_id="margherita"),
                dict(item_id="special", gift=True, unit_minor=0)], stock=dict(on_hand=0, available=0),
                verified_chains=True, bundled_erts=True, host_pid=str(pid),
                head=dict(global_seq=seq, global_hash=f"{seq:064x}"), steps=deepcopy(steps),
                cancellations=deepcopy(cancellations or []))

    snapshot("ready", 200, "ready", "requested", 20)
    if cancel:
        snapshot("planned", 200, "ready", "requested", 20)
        event = dict(chapter=chapter, signer_count=1, signature_count=1, signer_key_id="board-1",
                     signer_role="restaurant_device", payload=dict(action="cancel", expected_version=3,
                     order_id=trip["order_id"], merchant_id="shop"))
        for i, keys in enumerate(("cancelled", "restored before_poll", "reconciled after_poll repoll")):
            snapshot(keys, 200+i, "cancelled", None, 21, [event])
    else:
        for version, op in enumerate(("accept", "picked_up", "delivered")):
            payload = {key: trip[key] for key in ("order_id", "tenant_id", "load_id", "assignment_id")}
            payload.update(op=op, merchant_id="shop", automated=True, expected_version=version)
            if version:
                digest = DIGESTS[op]
                payload.update(proof_digest=digest, proof_id=str(uuid.UUID(bytes=bytes.fromhex(digest)[:16])))
            steps.append(dict(chapter=chapter, payload=payload, signer_count=1, signature_count=1,
                              signer_key_id="acceptance-dispatch", signer_role="restaurant_dispatch"))
            if not version:
                snapshot("accepted out_of_order", 200, "ready", "accepted", 21)
                snapshot("restored recovered", 201, "ready", "accepted", 21)
            else:
                states = ("dispatched", "in_transit") if version == 1 else ("completed", "delivered")
                snapshot(op, 200+version, *states, 21+version)
                snapshot(" ".join(op+"_"+k for k in ("restored", "reconciled", "retry", "duplicate")),
                         201+version, *states, 21+version)
    return dict(chapter=chapter, merchant="shop", trip=dict(rows[-2] if cancel else rows[-4]),
                handoff_code_sha256=dict(DIGESTS), dispatch_observations=rows, snapshots=snapshots,
                blocked_accepts=1 if cancel else 0, lost_replies=[] if cancel else ["picked_up", "delivered"])


def receipt():
    return dict(kind=gate.KIND, revision=REVISION, restaurant_artifact_sha256=HOST_HASH,
                dispatch_artifact_sha256=PEER_HASH, trust="unsigned-runner-observation",
                restaurant_profile="prod", dispatch_profile="test", live_delivery=False, browser_checkout=False,
                checks={key: True for key in gate.CHECKS}, delivery=scenario(False), cancellation=scenario(True))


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
                value["delivery"]["snapshots"]["delivered"]["steps"][index]["payload"][key] = "other"
                with self.subTest(index=index, key=key), self.assertRaises(RuntimeError):
                    self.validate(value)

    def test_reordered_duplicate_missing_or_wrongly_signed_custody_is_refused(self):
        for indexes in ((0, 1), (0, 2, 1), (0, 1, 2, 2)):
            value = receipt()
            steps = value["delivery"]["snapshots"]["delivered"]["steps"]
            value["delivery"]["snapshots"]["delivered"]["steps"] = [deepcopy(steps[i]) for i in indexes]
            with self.assertRaises(RuntimeError):
                self.validate(value)
        for key, wrong in (("signer_count", 2), ("signature_count", 0),
                           ("signer_key_id", "other"), ("signer_role", "procurement_dispatch")):
            value = receipt()
            value["delivery"]["snapshots"]["delivered"]["steps"][1][key] = wrong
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
            mutate(value["delivery"]["snapshots"]["delivered"])
            with self.assertRaises(RuntimeError):
                self.validate(value)

    def test_co_resident_process_skipped_refusals_and_missing_cleanup_are_refused(self):
        for mutate in (
            lambda v: v["delivery"]["dispatch_observations"][4].update(source_os_pid="100"),
            lambda v: v["delivery"]["snapshots"]["delivered"].update(host_pid="100"),
            lambda v: v["delivery"]["dispatch_observations"][4].update(no_canonical_appender=False),
            lambda v: v["delivery"]["dispatch_observations"][2].update(no_http_request=False),
            lambda v: v["delivery"]["dispatch_observations"][5].update(portal_status=200),
            lambda v: v["delivery"]["dispatch_observations"][5].update(missing_csrf_denied=False),
            lambda v: v["delivery"]["dispatch_observations"][-1].update(cleaned_up=False),
            lambda v: v["delivery"]["trip"].update(assignment_count=2),
        ):
            value = receipt()
            mutate(value)
            with self.assertRaises(RuntimeError):
                self.validate(value)

    def test_cancel_requires_real_planning_board_authority_refusal_and_recovery(self):
        for mutate in (
            lambda c: c.update(blocked_accepts=0),
            lambda c: c["dispatch_observations"][4].update(status="ACTIVE"),
            lambda c: c["dispatch_observations"][5].update(refusal="invalid_delivery_record"),
            lambda c: c["dispatch_observations"][7].update(host_status=200),
            lambda c: c["dispatch_observations"][7].update(proof_digest=DIGESTS["delivered"]),
            lambda c: c["dispatch_observations"][6].update(assignment_id=str(uuid.UUID(int=77))),
            lambda c: c["dispatch_observations"].pop(7),
            lambda c: c["snapshots"]["before_poll"]["head"].update(global_seq=22),
            lambda c: c["snapshots"]["after_poll"]["stock"].update(available=2),
            lambda c: c["snapshots"]["reconciled"].update(host_pid="201"),
            lambda c: c["snapshots"]["repoll"].update(steps=[{}]),
            lambda c: c["snapshots"]["cancelled"]["cancellations"][0].update(signer_key_id="storefront"),
        ):
            value = receipt()
            mutate(value["cancellation"])
            with self.assertRaises(RuntimeError):
                self.validate(value)

    def test_interrupted_delivery_must_pin_every_prefix_and_duplicate(self):
        for mutate in (
            lambda d: d.update(lost_replies=["picked_up"]),
            lambda d: d["dispatch_observations"][8].update(portal_status=200),
            lambda d: d["dispatch_observations"][10].update(phase="delivered"),
            lambda d: d["dispatch_observations"][11].update(load_count=2),
            lambda d: d["snapshots"]["picked_up_restored"].update(host_pid="201"),
            lambda d: d["snapshots"]["delivered_reconciled"]["head"].update(global_hash="0"*64),
            lambda d: d["snapshots"]["picked_up_duplicate"]["steps"].append({}),
            lambda d: d["snapshots"].pop("delivered_retry"),
        ):
            value = receipt()
            mutate(value["delivery"])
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

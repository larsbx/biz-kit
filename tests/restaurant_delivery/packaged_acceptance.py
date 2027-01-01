#!/usr/bin/env python3
"""Production restaurant archive + isolated test Dispatch archive, synthetic loopback only.

The host's Orders API drives checkout and kitchen actions in its bundled VM.
This gate does not claim browser authentication, production Dispatch configuration,
deployment, physical delivery, or a signed independent attestation.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import signal
import socket
import subprocess
import sys
import tempfile
import time
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "procurement_mvp"))
import dispatch_release_acceptance as dispatch
import packaged_dispatch_acceptance as packaged
import release_acceptance as release

KIND = "restaurant-dispatch-two-packaged-processes-v1"
CHECKS = frozenset({
    "catalog_operator_http", "gift_and_paid_stock_held", "preparation_commits_stock",
    "separate_appender", "authenticated_courier", "out_of_order_refused",
    "endpoint_outage_inert", "host_restart_replay", "worker_restart_same_assignment",
    "delivery_completed", "duplicate_receipt_inert", "ledger_chains_verified",
    "tls_unknown_ca_refused", "tls_wrong_hostname_refused", "disposable_cleanup",
})


def validate_delivery(value: dict, trip: dict, chapter: str, merchant: str,
                      proof_digests: dict[str, str]) -> None:
    require = release.require
    require(value.get("state") == "completed" and value.get("delivery_phase") == "delivered",
            "restaurant did not complete delivery")
    require(value.get("menu_revision") == 2 and value.get("total") == 1325,
            "catalog revision or paid-only tax changed")
    lines = value.get("lines", [])
    require(len(lines) == 2 and lines[0].get("item_id") == "margherita"
            and lines[1].get("item_id") == "special" and lines[1].get("gift") is True
            and lines[1].get("unit_minor") == 0, "missing exact paid and welcome-gift lines")
    require(value.get("stock") == {"on_hand": 0, "available": 0}
            and value.get("verified_chains") is True, "stock or ledger verification missing")
    head = value.get("head", {})
    require(type(head.get("global_seq")) is int and head["global_seq"] > 0
            and re.fullmatch(r"[0-9a-f]{64}", head.get("global_hash", "")) is not None,
            "missing canonical ledger head")
    steps = value.get("steps", [])
    require([row.get("payload", {}).get("op") for row in steps] == ["accept", "picked_up", "delivered"],
            "duplicate, missing or reordered custody events")
    require(value.get("order_id") == trip.get("order_id"), "wrong canonical order")
    for version, row in enumerate(steps):
        payload = row["payload"]
        require(row.get("chapter") == chapter and payload.get("merchant_id") == merchant
                and all(payload.get(key) == trip.get(key) for key in
                        ("order_id", "tenant_id", "load_id", "assignment_id"))
                and payload.get("automated") is True and row.get("signer_count") == 1
                and row.get("signature_count") == 1 and payload.get("expected_version") == version
                and row.get("signer_key_id") == "acceptance-dispatch"
                and row.get("signer_role") == "restaurant_dispatch", "custody event escaped the exact assignment")
        if payload["op"] != "accept":
            digest = proof_digests.get(payload["op"], "")
            require(re.fullmatch(r"[0-9a-f]{64}", digest) is not None
                    and payload.get("proof_digest") == digest
                    and payload.get("proof_id") == str(uuid.UUID(bytes=bytes.fromhex(digest)[:16])),
                    "handoff evidence does not bind the submitted code")


def validate_receipt(value: dict, revision: str, restaurant_hash: str, dispatch_hash: str) -> None:
    require = release.require
    require(re.fullmatch(r"[0-9a-f]{40}", revision) is not None
            and value.get("kind") == KIND and value.get("revision") == revision,
            "wrong receipt kind or revision")
    require(value.get("restaurant_artifact_sha256") == restaurant_hash
            and value.get("dispatch_artifact_sha256") == dispatch_hash
            and restaurant_hash != dispatch_hash
            and all(re.fullmatch(r"[0-9a-f]{64}", sha) for sha in (restaurant_hash, dispatch_hash)),
            "archive identity mismatch")
    require(value.get("trust") == "unsigned-runner-observation" and value.get("live_delivery") is False
            and value.get("dispatch_profile") == "test" and value.get("restaurant_profile") == "prod"
            and value.get("browser_checkout") is False, "receipt overstates execution scope")
    require(set(value.get("checks", {})) == CHECKS
            and all(result is True for result in value["checks"].values()), "missing or failed gate")
    observations = value.get("dispatch_observations", [])
    expected = ["migrate", "bootstrap", "tls_probe", "tls_probe", "worker", "receipt", "receipt",
                "worker", "receipt", "receipt", "worker", "receipt", "cleanup"]
    require([row.get("action") for row in observations] == expected
            and all(row.get("ok") is True and row.get("bundled_erts") is True
                    and row.get("no_canonical_appender") is True for row in observations),
            "missing independent bundled worker observations")
    pids = [row.get("source_os_pid") for row in observations]
    require(all(isinstance(pid, str) and pid.isdecimal() for pid in pids)
            and len(set(pids)) == len(pids), "worker process recovery was not independent")
    require(value.get("canonical_delivery", {}).get("host_pid") not in pids,
            "restaurant and Dispatch shared a runtime")
    require({row.get("tls_refusal") for row in observations if row["action"] == "tls_probe"}
            == packaged.REFUSALS and all(row.get("no_http_request") is True for row in observations
                                        if row["action"] == "tls_probe"), "incomplete TLS refusals")
    receipts = [row for row in observations if row["action"] == "receipt"]
    require([row.get("portal_status") for row in receipts] == [422, 422, 200, 200, 200]
            and all(row.get("unauthenticated_denied") is True and row.get("missing_csrf_denied") is True
                    for row in receipts), "courier refusal or authentication evidence missing")
    require(observations[-1].get("cleaned_up") is True, "Dispatch cleanup did not finish")
    trip = value.get("trip", {})
    require(all(dispatch.uuid_value(trip.get(key)) for key in
                ("tenant_id", "load_id", "assignment_id", "courier_id"))
            and trip.get("status") == "COMPLETED" and trip.get("load_count") == 1
            and trip.get("assignment_count") == 1, "missing unique completed SQL assignment")
    validate_delivery(value.get("canonical_delivery", {}), trip, value["chapter"], value["merchant"],
                      value["handoff_code_sha256"])


class Host:
    def __init__(self, harness: release.Harness, env: dict[str, str]):
        self.harness, self.env = harness, env
        self.child = None
        self.output = None
        self.counter = 0
        self.executable = str(harness.root / "bin/restaurant")

    def failure(self, message: str) -> RuntimeError:
        if self.output:
            self.output.flush()
        log_path = self.harness.receipts / f"host-{self.counter}.log"
        # These are synthetic acceptance-process logs, already uploaded as
        # diagnostics. Include their bounded tail so a replay startup error
        # can be diagnosed without unpacking the archives. Redact runtime
        # credentials and private fixture key files before emitting it.
        text = log_path.read_text()
        private_values = [value for key, value in self.env.items()
                          if any(part in key for part in ("PASSWORD", "SECRET", "SEED"))]
        private_values += [path.read_text().strip()
                           for path in self.harness.work.glob("*.seed")]
        for value in private_values:
            if value:
                text = text.replace(value, "[redacted]")
        diagnostic = text.splitlines()[-60:]
        return RuntimeError(message + "; see " + log_path.name + "\\n" + "\\n".join(diagnostic))

    def command(self, action: str, **fields) -> dict:
        token = secrets.token_hex(12)
        work = self.harness.work
        source = work / "request.tmp"
        dispatch.private_json(source, dict(fields, action=action, request_id=token))
        source.replace(work / "request.json")
        deadline = time.monotonic() + 45
        while time.monotonic() < deadline:
            release.require(self.child is not None, "restaurant peer was not started")
            if self.child.poll() is not None:
                raise self.failure("restaurant peer exited during " + action)
            response = work / "response.json"
            if response.exists():
                value = json.loads(response.read_text())
                if value.get("request_id") == token:
                    release.require(value.get("bundled_erts") is True, "host was not bundled")
                    return value
            time.sleep(0.05)
        raise RuntimeError("restaurant peer timed out")

    def eval(self, action: str):
        env = dict(self.env, RESTAURANT_ACCEPTANCE_ACTION=action)
        # The operator needs governance and its own catalog/stock keys only.
        env.pop("RESTAURANT_DEVICE_SEED_STOREFRONT", None)
        env.pop("RESTAURANT_DEVICE_SEED_BOARD_1", None)
        self.harness.run([self.executable, "eval", 'Code.eval_file("acceptance/host_peer.exs")'],
                         env=env, label="restaurant-" + action, timeout=120)

    def start(self):
        release.require(self.child is None, "restaurant is already running")
        env = dict(self.env, RESTAURANT_ACCEPTANCE_ACTION="serve")
        env.pop("HARNESS_KEYS_DIR", None)
        self.counter += 1
        self.output = (self.harness.receipts / f"host-{self.counter}.log").open("w")
        self.child = subprocess.Popen([self.executable, "eval", 'Code.eval_file("acceptance/host_peer.exs")'],
                                      cwd=self.harness.root, env=env, stdout=self.output,
                                      stderr=subprocess.STDOUT, start_new_session=True)
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline:
            if self.child.poll() is not None:
                raise self.failure("packaged restaurant exited during boot")
            connection = http.client.HTTPConnection("127.0.0.1", int(env["RESTAURANT_PORT"]), timeout=1)
            try:
                connection.request("GET", "/")
                response = connection.getresponse()
                if response.status == 200:
                    response.read()
                    return
            except (OSError, http.client.HTTPException):
                pass
            finally:
                connection.close()
            time.sleep(0.1)
        raise RuntimeError("restaurant did not become healthy")

    def stop(self):
        if self.child is None:
            return
        child, self.child = self.child, None
        try:
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
            try:
                child.wait(timeout=20)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait(timeout=5)
        finally:
            self.output.close()


def run(restaurant_archive: Path, dispatch_archive: Path, revision: str, destination: Path) -> dict:
    require = release.require
    require(os.environ.get("PROCUREMENT_DISPATCH_ACCEPTANCE") == release.MODE
            and os.environ.get("EVENTSTORE_HOST") == "127.0.0.1", "explicit disposable loopback opt-in required")
    require(bool(os.environ.get("EVENTSTORE_USERNAME")) and bool(os.environ.get("EVENTSTORE_PASSWORD")),
            "disposable PostgreSQL credentials required")
    with tempfile.TemporaryDirectory(prefix="restaurant-packaged-") as directory:
        work = Path(directory)
        work.chmod(0o700)
        root = release.unpack(restaurant_archive, work, revision, name="restaurant")
        require(not list((root / "lib").glob("dispatch-[0-9]*")), "host archive includes Dispatch")
        env = {"PATH": os.environ["PATH"], "HOME": str(work), "LANG": "C.UTF-8",
               "PGHOST": "127.0.0.1", "PGPORT": os.environ.get("EVENTSTORE_PORT", "5432"),
               "PGUSER": os.environ["EVENTSTORE_USERNAME"], "PGPASSWORD": os.environ["EVENTSTORE_PASSWORD"]}
        harness = release.Harness(root, work, destination, env)
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            port = listener.getsockname()[1]
        chapter, merchant = "restaurant-packaged-" + secrets.token_hex(6), "shop"
        env.update(PROCUREMENT_PORT=str(port), PROCUREMENT_CHAPTER=chapter, PROCUREMENT_COOPERATIVE=merchant)
        host_env = dict(env, RELEASE_DISTRIBUTION="none", PROCUREMENT_DISPATCH_ACCEPTANCE=release.MODE,
                        EVENTSTORE_HOST="127.0.0.1", EVENTSTORE_PORT=env["PGPORT"],
                        EVENTSTORE_USERNAME=env["PGUSER"], EVENTSTORE_PASSWORD=env["PGPASSWORD"],
                        EVENTSTORE_DATABASE="restaurant_acceptance_" + secrets.token_hex(6),
                        RESTAURANT_PORT=str(port), RESTAURANT_PUBLIC_BASE_URL=f"http://127.0.0.1:{port}",
                        RESTAURANT_BIND_IP="127.0.0.1", RESTAURANT_SECRET_KEY_BASE=secrets.token_hex(64),
                        RESTAURANT_DEVICE_SEED_STOREFRONT=base64.b64encode(secrets.token_bytes(32)).decode(),
                        RESTAURANT_DEVICE_SEED_BOARD_1=base64.b64encode(secrets.token_bytes(32)).decode(),
                        RESTAURANT_ACCEPTANCE_ROOT=str(root), RESTAURANT_ACCEPTANCE_WORK=str(work),
                        HARNESS_KEYS_DIR=str(work / "keys"), RESTAURANT_CONFIG_FILE=str(work / "restaurant.json"))
        dispatch.private_json(work / "restaurant.json", {
            "chapter": chapter, "merchant": merchant, "currency": "USD", "jurisdiction": "US-MI",
            "delivery_enabled": True, "delivery_site": "Synthetic north dock",
            "menu": [{"id": "margherita", "sku": "MARG", "name": "Margherita", "price_minor": 1250}],
            "storefront": {"device_id": "storefront", "key_id": "storefront"},
            "boards": {"board-1": {"device_id": "board-1", "key_id": "board-1",
                                     "pairing_sha256": hashlib.sha256(secrets.token_bytes(32)).hexdigest()}}})
        host = Host(harness, host_env)
        peer = None
        proxy = None
        result = None
        try:
            harness.create_database(host_env["EVENTSTORE_DATABASE"])
            host.eval("setup")
            harness.run([host.executable, "eval", "RestaurantHost.ReleaseTasks.migrate()"],
                        env=host_env, label="restaurant-migrate")
            host.start()
            cert, key, ca = packaged.fixture_tls(harness)
            proxy = release.proxy(port, cert, key)
            origin = f"https://127.0.0.1:{proxy.server_address[1]}"
            peer = packaged.PackagedDelivery(harness, origin, dispatch_archive, revision)
            peer.config.update(domain="restaurant")
            peer.prepare_database()
            peer.identity = peer.peer("bootstrap")
            dispatch.private_json(work / "operator.json", {"tenant_id": peer.identity["tenant_id"]})
            host.eval("operator")
            peer.probe(cert, key, "unknown_ca")
            peer.probe(work / "wrong-tls.crt", work / "wrong-tls.key", "hostname_check_failed")

            placed = host.command("place")
            order = placed["order_id"]
            require(placed["state"] == "placed" and placed["delivery_phase"] is None
                    and placed["stock"] == {"on_hand": 2, "available": 0},
                    "paid and gift lines did not reserve the complete basket")
            ready = host.command("ready", order_id=order)
            require(ready["state"] == "ready" and ready["delivery_phase"] == "requested"
                    and ready["stock"] == {"on_hand": 0, "available": 0},
                    "preparation did not commit stock")
            trip = peer.peer("worker", order_id=order)
            reference = f"restaurant:{chapter}:{merchant}:{order}"

            def same_trip(row: dict, status: str):
                require(row.get("status") == status and row.get("load_count") == 1
                        and row.get("assignment_count") == 1 and row.get("external_reference") == reference
                        and row.get("tenant_id") == peer.identity["tenant_id"]
                        and row.get("courier_id") == peer.identity["courier_id"]
                        and all(row.get(field) == trip.get(field) for field in
                                ("order_id", "load_id", "assignment_id")), "assignment changed across processes")

            same_trip(trip, "ACTIVE")
            accepted = host.command("inspect", order_id=order)
            refused = peer.peer("receipt", order_id=order, phase="delivered", handoff_token=ready["dropoff_code"])
            require(refused["portal_status"] == 422, "out-of-order dropoff was admitted")
            require(host.command("inspect", order_id=order)["head"] == accepted["head"], "refusal appended")
            host.stop()
            failed = peer.peer("receipt", order_id=order, phase="picked_up", handoff_token=ready["pickup_code"])
            require(failed["portal_status"] == 422, "pickup succeeded while the host was down")
            host.start()
            restored = host.command("inspect", order_id=order)
            require(restored["head"] == accepted["head"] and restored["host_pid"] != accepted["host_pid"],
                    "host replay changed the canonical prefix or did not restart")
            same_trip(peer.peer("worker", order_id=order), "ACTIVE")
            require(host.command("inspect", order_id=order)["head"] == accepted["head"], "worker duplicated acceptance")
            picked = peer.peer("receipt", order_id=order, phase="picked_up", handoff_token=ready["pickup_code"])
            require(picked["portal_status"] == 200, "authenticated pickup failed")
            delivered = peer.peer("receipt", order_id=order, phase="delivered", handoff_token=ready["dropoff_code"])
            require(delivered["portal_status"] == 200, "authenticated dropoff failed")
            completed = peer.peer("worker", order_id=order)
            same_trip(completed, "COMPLETED")
            final = host.command("inspect", order_id=order)
            retry = peer.peer("receipt", order_id=order, phase="delivered", handoff_token=ready["dropoff_code"])
            require(retry["portal_status"] == 200 and host.command("inspect", order_id=order)["head"] == final["head"],
                    "duplicate receipt changed canonical history")
            digests = {phase: hashlib.sha256(ready[field].encode()).hexdigest() for phase, field in
                       (("picked_up", "pickup_code"), ("delivered", "dropoff_code"))}
            final = {key: value for key, value in final.items() if key not in ("pickup_code", "dropoff_code", "request_id")}
            validate_delivery(final, completed, chapter, merchant, digests)
            result = dict(kind=KIND, revision=revision,
                          restaurant_artifact_sha256=release.digest(restaurant_archive),
                          dispatch_artifact_sha256=release.digest(dispatch_archive),
                          trust="unsigned-runner-observation", restaurant_profile="prod", dispatch_profile="test",
                          live_delivery=False, browser_checkout=False, chapter=chapter, merchant=merchant,
                          checks={key: True for key in CHECKS}, canonical_delivery=final,
                          trip=completed, handoff_code_sha256=digests)
        finally:
            try:
                if peer is not None and peer.state.exists():
                    peer.peer("cleanup")
            finally:
                if proxy is not None:
                    proxy.shutdown()
                    proxy.server_close()
                host.stop()
                harness.cleanup()
        require(result is not None and peer is not None, "acceptance did not finish")
        result["dispatch_observations"] = peer.observations
        validate_receipt(result, revision, release.digest(restaurant_archive), release.digest(dispatch_archive))
        return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--restaurant-archive", required=True, type=Path)
    parser.add_argument("--dispatch-archive", required=True, type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--receipts", required=True, type=Path)
    args = parser.parse_args()
    destination = args.receipts.resolve()
    destination.mkdir(parents=True, exist_ok=True)
    receipt = destination / "receipt.json"
    receipt.unlink(missing_ok=True)
    for path in destination.glob("*.log"):
        path.unlink()
    result = run(args.restaurant_archive.resolve(), args.dispatch_archive.resolve(), args.revision, destination)
    result["log_sha256"] = {path.name: release.digest(path) for path in sorted(destination.glob("*.log"))}
    temporary = receipt.with_suffix(".tmp")
    temporary.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    temporary.replace(receipt)
    print(f"Accepted packaged restaurant and test Dispatch at {args.revision}")


if __name__ == "__main__":
    main()

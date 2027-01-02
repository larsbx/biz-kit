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

KIND = "restaurant-dispatch-two-packaged-processes-v2"
CHECKS = frozenset({
    "catalog_operator_http", "gift_and_paid_stock_held", "preparation_commits_stock",
    "separate_appender", "authenticated_courier", "out_of_order_refused",
    "endpoint_outage_inert", "host_restart_replay", "worker_restart_same_assignment",
    "delivery_completed", "duplicate_receipt_inert", "ledger_chains_verified",
    "planned_before_custody", "board_cancelled", "delayed_pickup_refused_twice",
    "cancel_recovery_same_assignment", "pickup_reply_lost", "dropoff_reply_lost",
    "duplicate_pickup_inert", "duplicate_dropoff_inert",
    "tls_unknown_ca_refused", "tls_wrong_hostname_refused", "disposable_cleanup",
})


def validate_snapshot(value, trip, chapter, merchant, proof_digests, state, phase, count) -> None:
    require = release.require
    require(value.get("state") == state and "delivery_phase" in value and value["delivery_phase"] == phase
            and value.get("bundled_erts") is True and (state == "cancelled" or value.get("cancellations") == []),
            "wrong canonical phase or cancellation")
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
    steps = value.get("steps")
    require(isinstance(steps, list), "missing custody history")
    require([row.get("payload", {}).get("op") for row in steps] == ["accept", "picked_up", "delivered"][:count],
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
    for name in ("delivery", "cancellation"):
        require(isinstance(value.get(name), dict), "missing " + name)
        validate_case(value[name], name == "cancellation")
    a, b = value["delivery"], value["cancellation"]
    require(a["chapter"] != b["chapter"] and all(a["trip"][k] != b["trip"][k] for k in TRIP_KEYS),
            "scenarios reused identities")


TRIP_KEYS = ("order_id", "tenant_id", "load_id", "assignment_id", "courier_id")
# Action, durable SQL status, optional portal phase and status.
DELIVERY = [
    ("worker", "ACTIVE"),
    ("receipt", "ACTIVE", "delivered", 422), ("receipt", "ACTIVE", "picked_up", 422),
    ("worker", "ACTIVE"),
    ("receipt", "ACTIVE", "picked_up", 422), ("worker", "ACTIVE"),
    ("receipt", "ACTIVE", "picked_up", 200), ("receipt", "ACTIVE", "picked_up", 200),
    ("receipt", "ACTIVE", "delivered", 422), ("worker", "COMPLETED"),
    ("receipt", "COMPLETED", "delivered", 200), ("receipt", "COMPLETED", "delivered", 200),
]
CANCELLATION = [
    ("worker", "PLANNED"), ("delayed_pickup", "PLANNED"), ("worker", "CANCELLED"),
    ("delayed_pickup", "CANCELLED"), ("worker", "CANCELLED"),
]


def validate_case(case, cancelled):
    require = release.require
    rows = case.get("dispatch_observations", [])
    plan = CANCELLATION if cancelled else DELIVERY
    expected = ["migrate", "bootstrap", "tls_probe", "tls_probe", *[s[0] for s in plan], "cleanup"]
    require([r.get("action") for r in rows] == expected and all(
        r.get("ok") is True and r.get("bundled_erts") is True and r.get("no_canonical_appender") is True
        for r in rows), "missing independent bundled worker observations")
    pids = [r.get("source_os_pid") for r in rows]
    require(all(isinstance(pid, str) and pid.isdecimal() for pid in pids)
            and len(set(pids)) == len(pids), "worker process recovery was not independent")
    require({r.get("tls_refusal") for r in rows[2:4]} == packaged.REFUSALS
            and all(r.get("no_http_request") is True for r in rows[2:4]), "incomplete TLS refusals")
    trip = case.get("trip", {})
    chapter, merchant = case.get("chapter"), case.get("merchant")
    require(chapter and merchant and trip.get("order_id") and all(
        dispatch.uuid_value(trip.get(k)) for k in TRIP_KEYS[1:]), "invalid SQL identity")
    require(rows[-1].get("cleaned_up") is True and rows[-1].get("tenant_id") == trip["tenant_id"]
            and all(rows[1].get(k) == trip[k] for k in ("tenant_id", "courier_id")),
            "bootstrap or cleanup identity mismatch")
    require(trip == (rows[-2] if cancelled else rows[-4]), "wrong terminal SQL observation")
    ref = f"restaurant:{chapter}:{merchant}:{trip['order_id']}"
    digests = case.get("handoff_code_sha256", {})
    require(all(re.fullmatch(r"[0-9a-f]{64}", digests.get(k, "")) for k in ("picked_up", "delivered"))
            and digests["picked_up"] != digests["delivered"], "missing distinct handoff commitments")
    for row, (action, status, *portal) in zip(rows[4:-1], plan, strict=True):
        require(row.get("status") == status and row.get("external_reference") == ref
                and row.get("assignment_count") == 1 and row.get("load_count") == 1
                and all(row.get(k) == trip[k] for k in TRIP_KEYS), "SQL trip changed at " + action)
        if action == "receipt":
            require([row.get("phase"), row.get("portal_status")] == portal
                    and row.get("unauthenticated_denied") is True and row.get("missing_csrf_denied") is True,
                    "wrong receipt phase, outcome or authentication")
        if action == "delayed_pickup":
            require(row.get("host_status") == 422 and row.get("refusal") == "delivery_order_not_ready"
                    and row.get("proof_digest") == digests["picked_up"], "missing exact signed pickup refusal")

    snapshots = case.get("snapshots", {})
    blocked = case.get("blocked_accepts")
    require(type(blocked) is int and (blocked > 0 if cancelled else blocked == 0)
            and case.get("lost_replies") == ([] if cancelled else ["picked_up", "delivered"]),
            "missing or unexpected interruption")
    boots = ["ready", "restored", "reconciled"] if cancelled else [
        "ready", "restored", "picked_up_restored", "delivered_restored"]
    hosts = [snapshots.get(k, {}).get("host_pid") for k in boots]
    require(all(isinstance(pid, str) and pid.isdecimal() and pid not in pids for pid in hosts)
            and len(set(hosts)) == len(hosts), "missing independent cold restart")

    groups = [
        "ready planned cancelled", "restored before_poll", "reconciled after_poll repoll"
    ] if cancelled else [
        "ready accepted out_of_order", "restored recovered picked_up",
        "picked_up_restored picked_up_reconciled picked_up_retry picked_up_duplicate delivered",
        "delivered_restored delivered_reconciled delivered_retry delivered_duplicate"
    ]
    for pid, labels in zip(hosts, groups, strict=True):
        require(all(snapshots.get(key, {}).get("host_pid") == pid for key in labels.split()),
                "missing snapshot or unexpected host switch")

    def stable(first, *later):
        original = snapshots.get(first)
        require(original is not None, "missing " + first)
        for key in later:
            row = snapshots.get(key, {})
            require(row.get("host_pid") in hosts and dict(row, host_pid=original["host_pid"]) == original,
                    "canonical state changed at " + key)

    ready = snapshots["ready"]
    validate_snapshot(ready, trip, chapter, merchant, digests, "ready", "requested", 0)
    seq = ready["head"]["global_seq"]
    if cancelled:
        stable("ready", "planned")
        stable("cancelled", "restored", "before_poll", "reconciled", "after_poll", "repoll")
        final = snapshots["cancelled"]
        validate_snapshot(final, trip, chapter, merchant, digests, "cancelled", None, 0)
        events = final.get("cancellations", [])
        require(len(events) == 1 and final["head"]["global_seq"] == seq + 1,
                "expected one kitchen cancellation")
        event = events[0]
        payload = event.get("payload", {})
        require(event.get("chapter") == chapter and event.get("signer_role") == "restaurant_device"
                and event.get("signer_key_id") == "board-1" and event.get("signer_count") == 1
                and event.get("signature_count") == 1 and payload.get("merchant_id") == merchant
                and payload.get("order_id") == trip["order_id"] and payload.get("action") == "cancel"
                and payload.get("expected_version") == 3, "wrong signed kitchen event")
    else:
        stable("accepted", "out_of_order", "restored", "recovered")
        for phase in ("picked_up", "delivered"):
            stable(phase, *(phase + suffix for suffix in ("_restored", "_reconciled", "_retry", "_duplicate")))
        previous = ready
        for count, (key, state, phase) in enumerate([
            ("accepted", "ready", "accepted"), ("picked_up", "dispatched", "in_transit"),
            ("delivered", "completed", "delivered")], 1):
            current = snapshots[key]
            validate_snapshot(current, trip, chapter, merchant, digests, state, phase, count)
            require(current["head"]["global_seq"] == seq + count
                    and current["steps"][:-1] == previous["steps"], "non-contiguous custody prefix")
            previous = current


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
        return RuntimeError(message + "; see " + log_path.name + "\n" + "\n".join(diagnostic))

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


class Interruption:
    """The peer is serial. Faults apply only to the signed write endpoint."""

    def __init__(self):
        self.mode = None
        self.blocked = 0
        self.lost = []

    def __call__(self, method, path, status):
        if (method, path) != ("POST", "/api/restaurant-delivery"):
            return False
        if self.mode == "before_accept" and status is None:
            self.blocked += 1
            return True
        if self.mode in ("picked_up", "delivered") and status == 201:
            self.lost.append(self.mode)
            self.mode = None
            return True
        return False


def public_snapshot(row):
    return {key: val for key, val in row.items() if key not in ("pickup_code", "dropoff_code", "request_id")}


def exercise(host, peer, ready, fault, cancellation):
    order = ready["order_id"]
    digests = {phase: hashlib.sha256(ready[field].encode()).hexdigest() for phase, field in
               (("picked_up", "pickup_code"), ("delivered", "dropoff_code"))}
    history = {}

    def observe(label, snapshot=None):
        row = snapshot or host.command("inspect", order_id=order)
        history[label] = public_snapshot(row)

    def restart():
        host.stop()
        host.start()

    def worker():
        return peer.peer("worker", order_id=order)

    def courier(phase):
        code = ready["pickup_code" if phase == "picked_up" else "dropoff_code"]
        return peer.peer("receipt", order_id=order, phase=phase, handoff_token=code)

    observe("ready", ready)
    if cancellation:
        # Work reads still reach the host. The real worker commits PLANNED,
        # but cannot publish acceptance before the signed board cancellation.
        fault.mode = "before_accept"
        worker()
        fault.mode = None
        observe("planned")
        observe("cancelled", host.command("cancel", order_id=order))
        restart()
        observe("restored")
        for label in ("before_poll", "after_poll"):
            peer.peer("delayed_pickup", order_id=order, handoff_token=ready["pickup_code"])
            observe(label)
            if label == "before_poll":
                restart()
                worker()
                observe("reconciled")
        trip = worker()
        observe("repoll")
    else:
        worker()
        observe("accepted")
        courier("delivered")
        observe("out_of_order")
        host.stop()
        courier("picked_up")
        host.start()
        observe("restored")
        worker()
        observe("recovered")
        for phase in ("picked_up", "delivered"):
            fault.mode = phase
            courier(phase)
            release.require(fault.mode is None, "no successful write to interrupt at " + phase)
            observe(phase)
            restart()
            observe(phase + "_restored")
            trip = worker()
            observe(phase + "_reconciled")
            courier(phase)
            observe(phase + "_retry")
            courier(phase)
            observe(phase + "_duplicate")
    return dict(trip=trip, handoff_code_sha256=digests, snapshots=history,
                blocked_accepts=fault.blocked, lost_replies=fault.lost)


def run(restaurant_archive, dispatch_archive, revision, destination):
    result = dict(kind=KIND, revision=revision,
                  restaurant_artifact_sha256=release.digest(restaurant_archive),
                  dispatch_artifact_sha256=release.digest(dispatch_archive),
                  trust="unsigned-runner-observation", restaurant_profile="prod", dispatch_profile="test",
                  live_delivery=False, browser_checkout=False)
    for name in ("delivery", "cancellation"):
        folder = destination / name
        folder.mkdir(exist_ok=True)
        result[name] = run_case(restaurant_archive, dispatch_archive, revision, folder, name == "cancellation")
    result["checks"] = {key: True for key in CHECKS}
    validate_receipt(result, revision, release.digest(restaurant_archive), release.digest(dispatch_archive))
    return result


def run_case(restaurant_archive: Path, dispatch_archive: Path, revision: str, destination: Path, cancellation: bool) -> dict:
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
            fault = Interruption()
            proxy = release.proxy(port, cert, key, interrupt=fault)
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
            result = exercise(host, peer, ready, fault, cancellation)
            result.update(chapter=chapter, merchant=merchant)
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
    for path in destination.rglob("*.log"):
        path.unlink()
    result = run(args.restaurant_archive.resolve(), args.dispatch_archive.resolve(), args.revision, destination)
    result["log_sha256"] = {str(path.relative_to(destination)): release.digest(path) for path in sorted(destination.rglob("*.log"))}
    temporary = receipt.with_suffix(".tmp")
    temporary.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    temporary.replace(receipt)
    print(f"Accepted packaged restaurant and test Dispatch at {args.revision}")


if __name__ == "__main__":
    main()

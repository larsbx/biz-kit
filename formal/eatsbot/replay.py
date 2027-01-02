#!/usr/bin/env python3
"""Project validated v2 receipt checkpoints into closed Lean equalities.

The archive digests, parsing, scope validation and projection are Python's
responsibility. Only fixed model identifiers enter the generated Lean file.
"""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests" / "restaurant_delivery"))
import packaged_acceptance as gate

# Each row names a host snapshot, the index of the SQL observation after
# bootstrap and TLS probes, and the inputs since the preceding checkpoint.
# A blocked POST or a host outage contributes no durable host action.
TRACES = {
    "cancellation": [
        ("planned", 0, ()),
        ("cancelled", 0, ("cancel",)),
        ("restored", 0, ("restart",)),
        ("before_poll", 1, ("pickup",)),
        ("reconciled", 2, ("restart", "poll")),
        ("after_poll", 3, ("pickup",)),
        ("repoll", 4, ("poll",)),
    ],
    "delivery": [
        ("accepted", 0, ("accept", "poll")),
        ("out_of_order", 1, ("dropoff",)),
        ("restored", 2, ("restart",)),
        ("recovered", 3, ("poll",)),
        ("picked_up", 4, ("pickup",)),
        ("picked_up_restored", 4, ("restart",)),
        ("picked_up_reconciled", 5, ("poll",)),
        ("picked_up_retry", 6, ("pickup",)),
        ("picked_up_duplicate", 7, ("pickup",)),
        ("delivered", 8, ("dropoff",)),
        ("delivered_restored", 8, ("restart",)),
        ("delivered_reconciled", 9, ("poll",)),
        ("delivered_retry", 10, ("dropoff",)),
        ("delivered_duplicate", 11, ("dropoff",)),
    ],
}
STAGES = {
    ("requested", "PLANNED"): "planned",
    (None, "PLANNED"): "cancelling",
    (None, "CANCELLED"): "cancelled",
    ("accepted", "ACTIVE"): "active",
    ("in_transit", "ACTIVE"): "moving",
    ("delivered", "ACTIVE"): "delivered",
    ("delivered", "COMPLETED"): "completed",
}
ENTRY = {"cancel": ".cancel", "accept": ".accept", "picked_up": ".pickup", "delivered": ".dropoff"}


def project(receipt):
    yield "import BizKitRestaurantHandoff\nopen BizKitRestaurantHandoff"
    for case, checkpoints in TRACES.items():
        actions = []
        rows = receipt[case]["dispatch_observations"][4:-1]
        for label, index, inputs in checkpoints:
            snapshot = receipt[case]["snapshots"][label]
            stage = STAGES[snapshot["delivery_phase"], rows[index]["status"]]
            history = [ENTRY[e["payload"]["action"]] for e in snapshot["cancellations"]]
            history.extend(ENTRY[e["payload"]["op"]] for e in snapshot["steps"])
            actions.extend(f"(1, .{action})" for action in inputs)
            yield (f"-- {case} / {label}\n"
                   f"example : run (initial 1) [{', '.join(actions)}] = "
                   f"⟨1, .{stage}, [{', '.join(history)}]⟩ := by decide")


def verify(folder, revision):
    require = gate.release.require
    require((folder / "revision.txt").read_text() == revision + "\n", "wrong revision")
    run = folder / "run"
    value = json.loads((run / "receipt.json").read_text())
    hashes = [gate.release.digest(folder / name) for name in
              ("restaurant-release.tar.gz", "dispatch-acceptance-release.tar.gz")]
    gate.validate_receipt(value, revision, *hashes)
    logs = {str(p.relative_to(run)): gate.release.digest(p) for p in run.rglob("*.log")}
    require(all(any(k.startswith(case + "/") for k in logs) for case in TRACES)
            and logs == value.get("log_sha256"), "missing or altered run logs")
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--revision", required=True)
    args = parser.parse_args()
    value = verify(args.directory, args.revision)
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "Replay.lean"
        path.write_text("\n\n".join(project(value)) + "\n")
        lean = ROOT / "formal" / "lean"
        subprocess.run(["lake", "build", "BizKitRestaurantHandoff"], cwd=lean, check=True)
        subprocess.run(["lake", "env", "lean", str(path)], cwd=lean, check=True)
    print(f"Lean checked {sum(map(len, TRACES.values()))} projected checkpoints at {args.revision}")


if __name__ == "__main__":
    main()

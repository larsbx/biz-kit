#!/usr/bin/env python3
"""Replay finite delivery models; a parser/tool failure never counts as a witness.

No providers, credentials, network dispatch or mutable business state are used.
Quint verify uses an installed Apalache distribution (QUINT_HOME). All receipts
include commands, model hashes, bounds, complete stdout/stderr and exit status.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import time

ROOT = Path(__file__).resolve().parents[2]
QNT = ROOT / "formal/quint/obligations/delivery_safety.qnt"
TLA = ROOT / "formal/tla/DeliverySafety.tla"
CASES = [
    ("safety", "delivery_safety", "safety", "DeliverySafety", "Safety", False),
    ("consent_control", "delivery_safety_consent_control", "noPostWithdrawalBegin", "DeliverySafetyConsentControl", "NoPostWithdrawalBegin", True),
    ("fence_control", "delivery_safety_fence_control", "noStaleWrite", "DeliverySafetyFenceControl", "NoStaleWrite", True),
    ("retry_control", "delivery_safety_retry_control", "noUnknownRetry", "DeliverySafetyRetryControl", "NoUnknownRetry", True),
    ("idempotency_control", "delivery_safety_idempotency_control", "atMostOneAcceptance", "DeliverySafetyIdempotencyControl", "AtMostOneAcceptance", True),
    ("retention_control", "delivery_safety_retention_control", "atMostOneAcceptance", "DeliverySafetyRetentionControl", "AtMostOneAcceptance", True),
    ("binding_control", "delivery_safety_binding_control", "bindingSafe", "DeliverySafetyBindingControl", "BindingSafe", True),
    ("admission_witness", "delivery_safety", "noAdmissionWitness", "DeliverySafetyAdmissionWitness", "NoAdmissionWitness", True),
    ("unknown_witness", "delivery_safety", "noUnknownWitness", "DeliverySafetyUnknownWitness", "NoUnknownWitness", True),
    ("withdrawal_witness", "delivery_safety", "noAcceptedAfterWithdrawal", "DeliverySafetyWithdrawalWitness", "NoAcceptedAfterWithdrawal", True),
    ("retry_witness", "delivery_safety", "noRetryWitness", "DeliverySafetyRetryWitness", "NoRetryWitness", True),
    ("evidence_witness", "delivery_safety", "noEvidenceAfterWithdrawal", "DeliverySafetyEvidenceWitness", "NoEvidenceAfterWithdrawal", True),
]


def decode_itf(value):
    if isinstance(value, dict):
        if set(value) == {"#bigint"}:
            return int(value["#bigint"])
        if set(value) == {"#set"}:
            return frozenset(decode_itf(x) for x in value["#set"])
        if set(value) == {"#map"}:
            return {decode_itf(k): decode_itf(v) for k, v in value["#map"]}
        return {k: decode_itf(v) for k, v in value.items()}
    return value


def invariant_value(invariant, st):
    """Evaluate the selected state predicate, independently of backend wording."""
    predicates = {
        "bundleSafe": st["cursor"] != 1 or st["bundle"],
        "bindingSafe": st["binding"] == 1 and all(st["keys"][n] == 1 for n in st["requests"]),
        "noPostWithdrawalBegin": not st["badBegin"],
        "noStaleWrite": not st["badWrite"],
        "noUnknownRetry": not st["badRetry"],
        "atMostOneAcceptance": st["count"] <= 1,
        "suppressionSound": st["phase"] not in {"pending", "suppressed", "confirmed_no_effect"}
            or (st["count"] == 0 and st["fencedThrough"] >= st["attempts"]),
        "acceptedHasEvidence": st["phase"] != "provider_accepted"
            or (st["count"] > 0 and st["acknowledged"] in st["seen"]),
        "noAdmissionWitness": not (st["phase"] == "pending" and st["bundle"]),
        "noUnknownWitness": not (st["phase"] == "unknown" and st["expired"] and st["count"] == 0),
        "noAcceptedAfterWithdrawal": not st["late"],
        "noRetryWitness": st["attempts"] != 2,
        "noEvidenceAfterWithdrawal": not (st["phase"] == "provider_accepted" and not st["consent"]),
    }
    predicates["safety"] = all(predicates[key] for key in list(predicates)[:8])
    return predicates[invariant]


def valid_violation_trace(name, invariant, trace):
    selected = next((case for case in CASES if "apalache_" + case[0] == name), None)
    if selected is None or invariant != selected[2] or not isinstance(trace, dict):
        return False
    state_var = selected[1] + "::delivery_safety_spec::s"
    try:
        states = trace["states"]
        if not (trace["#meta"]["format"] == "ITF" and trace["vars"] == [state_var]
                and isinstance(states, list) and len(states) >= 2):
            return False
        bools = {"consent", "expired", "absence", "badBegin", "badWrite", "badRetry",
                 "window", "late", "bundle"}
        ints = {"version", "epoch", "holder", "attempts", "count", "fencedThrough",
                "binding", "deployment", "cursor", "acknowledged"}
        maps = {"tokenVersion", "tokenEpoch", "keys"}
        sets = {"requests", "acceptedKeys", "seen"}
        expected_fields = bools | ints | maps | sets | {"phase"}
        decoded = []
        for index, item in enumerate(states):
            if item["#meta"]["index"] != index:
                return False
            st = decode_itf(item[state_var])
            if not isinstance(st, dict) or set(st) != expected_fields:
                return False
            if not all(type(st[key]) is bool for key in bools):
                return False
            if not all(type(st[key]) is int for key in ints):
                return False
            if not all(isinstance(st[key], dict) for key in maps):
                return False
            if not all(isinstance(st[key], frozenset) for key in sets):
                return False
            if not isinstance(st["phase"], str):
                return False
            decoded.append(st)
        return (decoded[0]["phase"] == "absent" and decoded[0]["version"] == 0
                and invariant_value(invariant, decoded[-1]) is False)
    except (KeyError, TypeError, ValueError, OverflowError):
        return False


def classify(name, rc, output, invariant=None, trace=None):
    """Fail closed: only a completed tool verdict with its own trace can pass."""
    if name.startswith("tlc_"):
        violation = (rc == 12 and
            f"Error: Invariant {invariant} is violated." in output and
            "Error: The behavior up to this point is:" in output and
            "State 1: <Initial predicate>" in output)
        success = (rc == 0 and
            "Model checking completed. No error has been found." in output and
            bool(re.search(r"\d+ states generated, \d+ distinct states found, 0 states left on queue", output)))
    elif name.startswith("apalache_"):
        trace_valid = valid_violation_trace(name, invariant, trace)
        violation = (rc == 1 and trace_valid and
            bool(re.search(r"^\[violation\] Found an issue \(\d+ms\)\.$", output, re.M)))
        success = (rc == 0 and trace is None and
            bool(re.search(r"^\[ok\] No violation found \(\d+ms\)\.$", output, re.M)))
    elif name == "quint_simulation":
        violation = False
        success = rc == 0 and bool(re.search(r"^\[ok\] No violation found \([^\n]+\)\.$", output, re.M))
    else:
        violation = False
        success = rc == 0
    return success, violation


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--quint", default="quint")
    parser.add_argument("--quint-home")
    parser.add_argument("--tlc-jar", required=True)
    parser.add_argument("--evidence-dir", type=Path, required=True)
    parser.add_argument("--backend", choices=["all", "tlc", "apalache", "quint"], default="all")
    parser.add_argument("--max-steps", type=int, default=8)
    parser.add_argument("--timeout", type=int, default=180)
    args = parser.parse_args()
    execution_runner_sha256 = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
    evidence = args.evidence_dir.resolve()
    evidence.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    if args.quint_home:
        env["QUINT_HOME"] = str(Path(args.quint_home).resolve())
    results = []

    def run(name, command, expected_violation=False, invariant=None, cwd=ROOT, trace_path=None):
        started = time.monotonic()
        if trace_path is not None:
            trace_path.unlink(missing_ok=True)
        proc = subprocess.Popen(command, cwd=cwd, env=env, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        try:
            stdout, stderr = proc.communicate(timeout=args.timeout)
            output = stdout + stderr
            rc = proc.returncode
        except subprocess.TimeoutExpired:
            # Kill the whole spawned process group, including an Apalache JVM
            # that could otherwise retain pipes after its Quint parent exits.
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            stdout, stderr = proc.communicate(timeout=10)
            output = stdout + stderr + "\nCHECK TIMED OUT\n"
            rc = 124
        log = evidence / f"{name}.log"
        log.write_text(output)
        trace = None
        if trace_path is not None and trace_path.exists():
            try:
                trace = json.loads(trace_path.read_text())
            except (OSError, ValueError):
                trace = {"invalid": True}
        success, violation = classify(name, rc, output, invariant, trace)
        accepted = violation if expected_violation else success
        item = {"name": name, "command": command, "cwd": str(cwd), "exit_code": rc,
                "seconds": round(time.monotonic() - started, 3), "expected_violation": expected_violation,
                "selected_invariant": invariant,
                "observed_invariant_violation": violation, "passed": accepted, "log": log.name}
        if trace_path is not None and trace_path.exists():
            item["trace"] = trace_path.name
        if name.startswith("tlc_"):
            match = re.search(r"(\d+) states generated, (\d+) distinct states found", output)
            if match:
                item.update(generated_states=int(match[1]), distinct_states=int(match[2]))
            depth = re.search(r"depth of the complete state graph search is (\d+)", output)
            if depth:
                item["depth"] = int(depth[1])
        results.append(item)
        print(json.dumps(item), flush=True)

    if args.backend in {"all", "quint", "apalache"}:
        run("quint_typecheck", [args.quint, "typecheck", str(QNT)])
    if args.backend in {"all", "quint"}:
        run("quint_simulation", [args.quint, "run", str(QNT), "--main", "delivery_safety",
            "--backend", "typescript", "--invariant", "safety", "--max-samples", "1000",
            "--max-steps", "30", "--seed", "563", "--verbosity", "1"])
    if args.backend in {"all", "tlc"}:
        for name, _, _, cfg, invariant, expected in CASES:
            run("tlc_" + name, ["java", "-XX:+UseParallelGC", "-Xmx2g", "-cp", str(Path(args.tlc_jar).resolve()),
                "tlc2.TLC", "-workers", "2", "-metadir", str(evidence / ("tlc_states_" + name)),
                "-config", cfg + ".cfg", TLA.name], expected, invariant, TLA.parent)
    if args.backend in {"all", "apalache"}:
        for name, module, invariant, _, _, expected in CASES:
            trace_path = evidence / ("apalache_" + name + ".itf.json")
            run("apalache_" + name, [args.quint, "verify", str(QNT), "--main", module,
                "--invariant", invariant, "--max-steps", str(args.max_steps),
                "--out-itf", str(trace_path), "--verbosity", "1"], expected, invariant, trace_path=trace_path)
    sources = [QNT, TLA] + sorted(TLA.parent.glob("DeliverySafety*.cfg")) + [Path(__file__).resolve()]
    report = {"base_commit": "996ca8d7ec18641bf30164adf57675ff1e64ab52", "backend": args.backend,
              "execution_runner_sha256": execution_runner_sha256,
              "bounds": {"sources": 1, "effects": 1, "workers": 2, "attempts": 2,
                         "epoch_max": 3, "version_max": 8, "apalache_depth": args.max_steps},
              "provider_assumptions": ["Atomic idempotency per stable key and immutable payload binding",
                  "Dedup retention covers all retries and delayed in-flight requests",
                  "Final absence is authenticated and fences all earlier in-flight attempts"],
              "unproved": ["Recipient delivery", "Network/database/runtime refinement", "Liveness"],
              "sources": {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources},
              "results": results, "passed": all(x["passed"] for x in results)}
    (evidence / f"{args.backend}-results.json").write_text(json.dumps(report, indent=2) + "\n")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

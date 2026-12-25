#!/usr/bin/env python3
"""Reclassify retained backend logs without rerunning or rewriting raw evidence.

Used when the trace parser, rather than a model or backend invocation, changes.
The execution runner and current classifier hashes are recorded separately.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re

from check_models import CASES, ROOT, classify


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--evidence-dir", type=Path, required=True)
    parser.add_argument("--execution-runner-sha256", required=True)
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{64}", args.execution_runner_sha256):
        raise SystemExit("Expected the runner SHA-256 recorded at execution time")
    evidence = args.evidence_dir.resolve()
    classified = []
    source_reports = {}
    model_sources = {}
    not_run = []
    interrupted_checks = []
    for backend in ["quint", "tlc", "apalache"]:
        report_file = evidence / f"{backend}-results.json"
        raw = report_file.read_bytes()
        report = json.loads(raw)
        not_run.extend(report.get("not_run", []))
        interrupted_checks.extend(report.get("interrupted_checks", []))
        source_reports[report_file.name] = hashlib.sha256(raw).hexdigest()
        for path, digest in report["sources"].items():
            if path == "formal/delivery/check_models.py":
                continue
            if hashlib.sha256((ROOT / path).read_bytes()).hexdigest() != digest:
                raise SystemExit(f"Model or configuration changed after execution: {path}")
            model_sources[path] = digest
        for item in report["results"]:
            name = item["name"]
            command = item["command"]
            inv = item.get("selected_invariant")
            expected = item["expected_violation"]
            if name.startswith(("tlc_", "apalache_")):
                suffix = name.split("_", 1)[1]
                case = next(case for case in CASES if case[0] == suffix)
                if name.startswith("apalache_"):
                    if command[command.index("--main") + 1] != case[1] or command[command.index("--invariant") + 1] != case[2]:
                        raise SystemExit(f"Invocation does not select the recorded model/invariant: {name}")
                    expected_inv = case[2]
                else:
                    if command[command.index("-config") + 1] != case[3] + ".cfg":
                        raise SystemExit(f"Invocation does not select the recorded configuration: {name}")
                    expected_inv = case[4]
                if inv != expected_inv or expected != case[5]:
                    raise SystemExit(f"Mismatched invariant or expectation: {name}")
            trace = None
            if "trace" in item:
                trace = json.loads((evidence / item["trace"]).read_text())
            log = evidence / item["log"]
            success, violation = classify(name, item["exit_code"], log.read_text(), inv, trace)
            classified.append({**item, "previous_classification": item["passed"],
                "observed_invariant_violation": violation,
                "passed": violation if expected else success,
                "log_sha256": hashlib.sha256(log.read_bytes()).hexdigest()})
    runner = ROOT / "formal/delivery/check_models.py"
    output = {
        "base_commit": "996ca8d7ec18641bf30164adf57675ff1e64ab52",
        "reclassified_from_existing_logs": True,
        "execution_runner_sha256": args.execution_runner_sha256,
        "execution_runner_hash_source": "Recorded before the qualified-ITF trace parser correction",
        "classifier_sha256": hashlib.sha256(runner.read_bytes()).hexdigest(),
        "reclassifier_sha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "source_reports": source_reports,
        "model_sources": model_sources,
        "results": classified,
        "passed": all(item["passed"] for item in classified),
        "completion_scope": "Available completed checks; full Apalache suite was not completed",
        "full_apalache_suite_passed": not not_run and not interrupted_checks
            and all(item["passed"] for item in classified),
        "not_run": not_run,
        "interrupted_checks": interrupted_checks,
        "note": "No backend invocation was rerun or rewritten during reclassification. "
                "A fully qualified ITF variable is required and its selected invariant "
                "must evaluate false in the final state; tool failures cannot count as witnesses.",
    }
    destination = evidence / "strict-reclassified-results.json"
    destination.write_text(json.dumps(output, indent=2) + "\n")
    print(json.dumps({"report": str(destination), "checks": len(classified), "passed": output["passed"]}))
    return 0 if output["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

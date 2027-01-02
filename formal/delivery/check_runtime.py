#!/usr/bin/env python3
"""Replay the proposed delivery policy and synthetic host plus existing regressions.

No dependency installation, real provider call, database migration or publishing
occurs. The file-backed synthetic host is not a PostgreSQL refinement proof.
The runner requires Elixir/Erlang on PATH (or --elixir) and records exact source
hashes, version, deterministic seed, commands, logs, exits and parsed test counts.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import time


ROOT = Path(__file__).resolve().parents[2]
BASE = "996ca8d7ec18641bf30164adf57675ff1e64ab52"
SEED = 563
MODULES = (
    "apps/task_core/lib/task_core/dispatcher.ex",
    "apps/task_core/lib/task_core/execution_recovery.ex",
    "apps/task_core/lib/task_core/delivery.ex",
    "apps/task_core/lib/task_core/delivery_dispatcher.ex",
)
NEW_TESTS = (
    "apps/task_core/test/delivery_test.exs",
    "apps/task_core/test/delivery_dispatcher_test.exs",
)
REGRESSION_TESTS = (
    "apps/task_core/test/execution_recovery_test.exs",
    "apps/task_core/test/dispatcher_test.exs",
)
FILES = MODULES + ("apps/task_core/test/test_helper.exs",) + NEW_TESTS + REGRESSION_TESTS


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def output_text(value: str | bytes | None) -> str:
    return value.decode(errors="replace") if isinstance(value, bytes) else value or ""


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--elixir", default="elixir")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args()
    if args.timeout < 1:
        parser.error("--timeout must be positive")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    elixir = shutil.which(args.elixir)
    if elixir is None:
        raise SystemExit("Elixir is unavailable; no runtime verification was performed")
    env = os.environ.copy()
    source_sha = env.get("EXPECTED_SOURCE")
    if source_sha is not None:
        actual_source = subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True
        ).strip()
        changed_sources = subprocess.check_output(
            ["git", "status", "--porcelain", "--", *FILES], cwd=ROOT, text=True
        )
        if source_sha != actual_source or changed_sources:
            raise SystemExit("Runtime replay requires the expected source revision and clean inputs")
    logs = []

    def run(name: str, command: list[str]) -> dict:
        started = time.monotonic()
        try:
            proc = subprocess.run(command, cwd=ROOT, env=env, text=True,
                                  capture_output=True, timeout=args.timeout)
            text = proc.stdout + proc.stderr
            result = {"exit_code": proc.returncode, "timed_out": False}
        except subprocess.TimeoutExpired as exc:
            text = output_text(exc.stdout) + output_text(exc.stderr)
            text += f"\nRUNNER TIMEOUT after {args.timeout} seconds; verification failed.\n"
            result = {"exit_code": None, "timed_out": True}
        path = output / (name + ".log")
        path.write_text(text)
        result.update({"command": command, "log": path.name,
                       "log_sha256": digest(path),
                       "duration_seconds": round(time.monotonic() - started, 3)})
        logs.append(result)
        return {**result, "text": text}

    before = {name: digest(ROOT / name) for name in FILES}
    counts = {
        name: len(re.findall(r'^\s*test\s+"', (ROOT / name).read_text(), re.MULTILINE))
        for name in NEW_TESTS + REGRESSION_TESTS
    }
    expected = sum(counts.values())
    version = run("elixir-version", [elixir, "--version"])
    command = [elixir]
    for name in FILES:
        command.extend(["-r", name])
    command.extend(["-e", f"ExUnit.configure(seed: {SEED})"])
    replay = run("exunit", command)
    after = {name: digest(ROOT / name) for name in FILES}
    summaries = re.findall(r"(\d+) tests?, (\d+) failures?", replay["text"])
    observed = int(summaries[-1][0]) if summaries else None
    failures = int(summaries[-1][1]) if summaries else None
    reasons = []
    if version["exit_code"] != 0 or version["timed_out"]:
        reasons.append("Elixir version command failed")
    if replay["timed_out"]:
        reasons.append("Runtime replay timed out")
    if replay["exit_code"] != 0:
        reasons.append("Runtime replay did not exit successfully")
    if observed != expected or expected == 0:
        reasons.append(f"Expected {expected} source-declared tests; observed {observed}")
    if failures != 0:
        reasons.append(f"ExUnit failures are not zero: {failures}")
    if re.search(r"\b[1-9]\d* (excluded|skipped)\b", replay["text"]):
        reasons.append("ExUnit excluded or skipped tests")
    if f"seed: {SEED}" not in replay["text"]:
        reasons.append("Pinned ExUnit seed was not observed")
    if before != after:
        reasons.append("Verified source files changed during replay")
    receipt = {
        "schema": "bizkit-delivery-runtime-local/v1",
        "status": "failed" if reasons else "passed",
        "source_sha": source_sha,
        "base_commit": BASE,
        "scope": "Pure policy and synthetic serialized file-snapshot host/provider ports; no SQL refinement claim",
        "seed": SEED,
        "expected_tests": expected,
        "observed_tests": observed,
        "failures": failures,
        "new_tests": sum(counts[name] for name in NEW_TESTS),
        "regression_tests": sum(counts[name] for name in REGRESSION_TESTS),
        "tests_per_file": counts,
        "external_provider_calls": 0,
        "tool_version": version["text"].strip(),
        "source_sha256": after,
        "runner_sha256": digest(Path(__file__)),
        "logs": logs,
        "failure_reasons": reasons,
    }
    path = output / "runtime-result.json"
    path.write_text(json.dumps(receipt, indent=2) + "\n")
    print(replay["text"], end="")
    print(json.dumps({"status": receipt["status"], "tests": observed,
                      "new_tests": receipt["new_tests"],
                      "regression_tests": receipt["regression_tests"],
                      "receipt": str(path), "failure_reasons": reasons}))
    if reasons:
        raise SystemExit(1)


if __name__ == "__main__":
    main()

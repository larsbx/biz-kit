#!/usr/bin/env python3
"""Fresh local replay of the post-commit delivery proof and its two imports.

Needs Lean/leanchecker 4.35.0 and the existing repository-pinned axiom-audit
v0.1.2 (commit 46024e005996495c65ef609368e11ab39c4222e3), built with that
toolchain. This runner does not install dependencies, call a provider or claim
host/runtime correspondence. It is a local proposal receipt, not hosted CI.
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
import tempfile


ROOT = Path(__file__).resolve().parents[2]
MODULES = ("BizKitBundles", "BizKitLeases", "BizKitDeliverySafety")
AUDIT_COMMIT = "46024e005996495c65ef609368e11ab39c4222e3"
ALLOWED = "propext,Classical.choice,Quot.sound"


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lean", default="lean")
    parser.add_argument("--audit-checkout", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout", type=int, default=180,
                        help="Per-command timeout in seconds")
    parser.add_argument("--stock-timeout", type=int, default=60,
                        help="Stock leanchecker timeout before the direct kernel replay fallback")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    (output / "lean-result.json").unlink(missing_ok=True)
    lean = Path(shutil.which(args.lean) or args.lean).resolve()
    checker = lean.with_name("leanchecker")
    audit_checkout = args.audit_checkout.resolve()
    audit = audit_checkout / ".lake/build/bin/axiom-audit"
    actual_audit = subprocess.check_output(
        ["git", "-C", str(audit_checkout), "rev-parse", "HEAD"], text=True
    ).strip()
    if actual_audit != AUDIT_COMMIT:
        raise SystemExit("Wrong axiom-audit commit")
    # Ensure the audited implementation has not changed after checking its commit.
    dirty_audit = subprocess.check_output(
        ["git", "-C", str(audit_checkout), "diff", "--name-only"], text=True
    ).splitlines()
    if any(name != "lean-toolchain" for name in dirty_audit):
        raise SystemExit("Modified axiom-audit source")
    if not (lean.is_file() and checker.is_file() and audit.is_file()):
        raise SystemExit("Lean, leanchecker and built axiom-audit are required")
    env = os.environ.copy()
    env["PATH"] = str(lean.parent) + os.pathsep + env.get("PATH", "")
    env["LEAN_SYSROOT"] = str(lean.parent.parent)
    logs = []

    def run(name: str, command: list[str], *, timeout: int | None = None,
            allow_timeout: bool = False) -> str | None:
        print("Running " + name, flush=True)
        try:
            proc = subprocess.run(command, cwd=ROOT / "formal/lean", env=env,
                                  text=True, capture_output=True,
                                  timeout=timeout or args.timeout)
        except subprocess.TimeoutExpired as error:
            text = ""
            for part in [error.stdout, error.stderr]:
                if part:
                    text += part.decode(errors="replace") if isinstance(part, bytes) else part
            text += f"\nTIMEOUT after {timeout or args.timeout} seconds\n"
            path = output / (name + ".log")
            path.write_text(text)
            logs.append({"name": path.name, "sha256": digest(path), "command": command,
                         "status": "timeout", "timeout_seconds": timeout or args.timeout})
            if allow_timeout:
                return None
            raise SystemExit(f"{name} timed out; see {path}") from error
        text = proc.stdout + proc.stderr
        path = output / (name + ".log")
        path.write_text(text)
        logs.append({"name": path.name, "sha256": digest(path),
                     "command": command, "exit_code": proc.returncode})
        if proc.returncode:
            raise SystemExit(f"{name} failed (exit {proc.returncode}); see {path}")
        return text

    version = run("lean-version", [str(lean), "--version"]).strip()
    if "version 4.35.0," not in version:
        raise SystemExit("Expected the repository-pinned Lean 4.35.0")
    with tempfile.TemporaryDirectory(prefix="bizkit-delivery-lean-") as build_name:
        build = Path(build_name)
        # No existing project .olean is used. Both imported proof modules are rebuilt.
        env["LEAN_PATH"] = str(build)
        for module in MODULES:
            run(module + "-compile", [str(lean), "-o", str(build / (module + ".olean")),
                                      str(ROOT / "formal/lean" / (module + ".lean"))])
        audit_text = run("BizKitDeliverySafety-axioms",
                         [str(audit), "--root", "BizKitDeliverySafety", "--allow", ALLOWED,
                          "--json"])
        audit_result = json.loads(audit_text)
        if not audit_result.get("ok") or audit_result.get("audited", 0) <= 0:
            raise SystemExit("Axiom audit did not positively audit declarations")
        if audit_result.get("violations"):
            raise SystemExit("Axiom audit found violations")
        replay = run("BizKitDeliverySafety-replay",
                     [str(checker), "--fresh", "--verbose", "BizKitDeliverySafety"],
                     timeout=args.stock_timeout, allow_timeout=True)
        if replay is not None:
            if "replaying BizKitDeliverySafety with --fresh" not in replay:
                raise SystemExit("Fresh replay success marker absent")
            replay_status = "passed: stock leanchecker --fresh"
        else:
            # This uses the exact replayFromFresh body shipped in LeanChecker.lean,
            # without the CLI's recursive search for every olean on the search path.
            replay = run("BizKitDeliverySafety-direct-replay",
                         [str(lean), "--run", str(ROOT / "formal/delivery/FreshReplay.lean")],
                         allow_timeout=True)
            if replay is None:
                replay_status = "unavailable: stock and direct replay timed out"
            elif "direct fresh replay: passed" not in replay:
                raise SystemExit("Direct kernel replay success marker absent")
            else:
                replay_status = "passed: direct stock-kernel replay; stock CLI timed out"
    source = ROOT / "formal/lean/BizKitDeliverySafety.lean"
    theorems = re.findall(r"^theorem ([A-Za-z_][A-Za-z0-9_.]*)\b", source.read_text(), re.M)
    evidence = {
        "schema": "bizkit-delivery-lean-local/v1",
        "status": "passed" if replay is not None else "partial",
        "scope": "Fresh abstract-model kernel replay and recursive axiom audit; no SQL or Elixir equivalence claim",
        "lean_version": version,
        "axiom_audit_commit": AUDIT_COMMIT,
        "axiom_audit": audit_result,
        "fresh_replay": replay_status,
        "source_sha256": {str(p.relative_to(ROOT)): digest(p)
                          for p in [ROOT / "formal/lean" / (m + ".lean") for m in MODULES]},
        "runner_sha256": digest(Path(__file__)),
        "direct_replay_source_sha256": digest(ROOT / "formal/delivery/FreshReplay.lean"),
        "theorems": theorems,
        "logs": logs,
    }
    path = output / "lean-result.json"
    path.write_text(json.dumps(evidence, indent=2) + "\n")
    print(json.dumps({"status": evidence["status"], "theorems": len(theorems),
                      "declarations_audited": audit_result["audited"],
                      "axioms_used": audit_result.get("axiomsUsed", []),
                      "fresh_replay": replay_status,
                      "receipt": str(path)}))
    if evidence["status"] != "passed":
        raise SystemExit(2)


if __name__ == "__main__":
    main()

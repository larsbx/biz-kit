#!/usr/bin/env python3
"""Check the published TaskCore contract and replay it with pinned tools."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

from check_runtime import NEW_TESTS


ROOT = Path(__file__).resolve().parents[2]
CONTRACT = ROOT / "apps/task_core/contracts"
CANONICAL = ROOT / "formal/quint/obligations/delivery_safety.qnt"
ROUTER = ROOT / "apps/task_host/lib/task_host/web/router.ex"
BINDING = CONTRACT / "implementation-binding.json"
LEAN_MODEL = "formal/lean/BizKitDeliverySafety.lean"


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_publication(model, source):
    require(source.read_bytes() == CANONICAL.read_bytes(),
            "Published Quint model differs from the canonical model")
    qnt = source.read_text()
    entry = re.search(r"module " + re.escape(model["main"]) + r" \{(.*?)\n\}", qnt, re.S)
    require(entry is not None, "Configured Quint module is absent")
    expected_flags = {name: str(value).lower() for name, value in model["constants"].items()}
    flags = r"\b([A-Z_]+) = (true|false)\b"
    replay_source = (CONTRACT / "delivery_replay.qnt").read_text()
    require(dict(re.findall(flags, entry[1])) == expected_flags
            and dict(re.findall(flags, replay_source)) == expected_flags,
            "Published flags differ from the selected model or deterministic replays")
    bounds = model["bounds"]
    for name in ("maxAttempts", "maxEpoch", "maxVersion"):
        require(f"  pure val {name} = {bounds[name]}\n" in qnt, f"Stale model bound {name}")
    for name in ("workers", "attemptIds"):
        values = ", ".join(map(str, bounds[name]))
        require(f"  pure val {name} = Set({values})\n" in qnt, f"Stale model domain {name}")

    api = json.loads((CONTRACT / "openapi.json").read_text())
    require(api["x-bizkit-delivery-model"] == {
        "source": source.name, "configuration": "model.json", "replay": "delivery_replay.qnt"
    }, "OpenAPI model references differ from the publication")
    router = ROUTER.read_text()
    scope = re.search(r'scope "([^"]+/projects/:project_id)",\s+TaskHost\.Web do', router)
    require(scope is not None, "TaskHost project scope is missing")
    routes = re.findall(r'(get|post)\("([^"]+)", TaskController, :\w+\)', router[scope.end():])
    documented = set()
    for path, item in api["paths"].items():
        parameters = set(re.findall(r"\{(\w+)\}", path))
        require({p["name"] for p in item["parameters"] if p["in"] == "path" and p["required"]}
                == parameters, f"Incorrect path parameters for {path}")
        documented.update((method, path) for method in item if method in {"get", "post"})
    expected = {(method, re.sub(r":(\w+)", r"{\1}", scope[1] + path)) for method, path in routes}
    require(bool(expected) and documented == expected, "OpenAPI does not match TaskController routes")


def check_binding(model):
    binding = json.loads(BINDING.read_text())
    require(binding["schema"] == "bizkit-taskcore-delivery-implementation-binding/v1",
            "Unexpected implementation binding schema")
    require(binding["scope"] == "Elixir delivery policy and synthetic file-backed host/provider",
            "The published check only binds the synthetic delivery runtime")
    replays = binding["replays"]
    require([item["quint"] for item in replays] == model["replays"],
            "Implementation binding must cover the configured Quint replays once and in order")

    lean = binding["lean"]
    require(lean["source"] == LEAN_MODEL, "Unexpected delivery Lean source")
    theorems = re.findall(r"^theorem ([\w.]+)\b", (ROOT / LEAN_MODEL).read_text(), re.M)
    for key in ("model_theorem", "conditional_host_theorem"):
        require(lean[key] in theorems, f"Missing delivery Lean theorem: {lean[key]}")

    test_names = {
        file: re.findall(r'^\s*test\s+"([^"\n]+)"\s*(?:,|do\b)', (ROOT / file).read_text(), re.M)
        for file in NEW_TESTS
    }
    for replay in replays:
        require(replay["exunit"], f"No ExUnit coverage named for {replay['quint']}")
        for test in replay["exunit"]:
            require(test_names.get(test["file"], []).count(test["test"]) == 1,
                    f"Missing, ambiguous or out-of-suite ExUnit test: {test['file']}: {test['test']}")
    return binding


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)

    def run(name, argv, timeout):
        result = subprocess.run(argv, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=timeout, check=False)
        (output / f"{name}.log").write_text(result.stdout)
        print(result.stdout, end="", flush=True)
        if result.returncode != 0 and "--out" in argv:
            details = Path(argv[argv.index("--out") + 1])
            if details.is_file():
                data = json.loads(details.read_text())
                print({key: data[key] for key in ("errors", "failed", "ignored") if key in data},
                      flush=True)
        require(result.returncode == 0, f"{name} exited {result.returncode}")
        return result.stdout

    model = json.loads((CONTRACT / "model.json").read_text())
    source = CONTRACT / model["source"]
    check_publication(model, source)
    binding = check_binding(model)
    installed = run("quint-version", ["quint", "--version"], 20).strip()
    require(installed == model["tools"]["quint"], "Unexpected Quint version")
    tlc = model["tools"]["tlc"]
    installer = (ROOT / "tools/merchant_pilot/formal/install_apalache.sh").read_text()
    require(tlc["archiveSha256"] in installer and f'v{tlc["apalacheDistribution"]}/' in installer,
            "Published checker distribution differs from the checksum-pinned installer")
    jar = (Path(os.environ["QUINT_HOME"]) / f'apalache-dist-{tlc["apalacheDistribution"]}'
           / "apalache/lib/apalache.jar")
    require(jar.is_file(), "Install the pinned Apalache distribution before running")
    upstream_pin = (ROOT / "formal/link/link.py").read_text()
    require(f'"version": "{tlc["release"]}"' in upstream_pin,
            "Published TLC release differs from the repository pin")

    tests = output / "quint-replays.json"
    run("quint-test", ["quint", "test", str(CONTRACT / "delivery_replay.qnt"),
                       "--backend=typescript", f'--seed={model["seed"]}',
                       "--max-samples=1", "--out", str(tests)], 60)
    replay = json.loads(tests.read_text())
    require(sorted(replay["passed"]) == sorted(model["replays"]) and not replay["failed"]
            and not replay["ignored"], "Quint replay suite is incomplete")

    verification = run("quint-tlc", [
        "quint", "verify", str(source), "--backend=tlc", "--verbosity=3",
        "--apalache-version", tlc["apalacheDistribution"],
        "--tlc-config", str(CONTRACT / tlc["runtimeConfig"]),
        "--main", model["main"], "--init", model["init"], "--step", model["step"],
        "--invariant", model["invariant"],
    ], 240)
    require(re.search(r"\bTLC2 Version " + re.escape(tlc["banner"]) + r"\b", verification),
            "Unexpected or missing TLC version banner")
    states = re.search(r"(\d+) states generated, (\d+) distinct states found, 0 states left on queue",
                       verification)
    require(states is not None and int(states[2]) > 0 and "No error has been found." in verification,
            "TLC did not complete the finite state search")

    source_sha = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    require(source_sha == os.environ.get("EXPECTED_SOURCE", source_sha), "Wrong source revision")
    release = output / "contract"
    shutil.copytree(CONTRACT, release)
    receipt = {
        "source_sha": source_sha,
        "quint_version": installed,
        "tlc_release": tlc["release"],
        "tlc_banner": tlc["banner"],
        "tlc_classpath_jar_sha256": digest(jar),
        "tlc_generated_states": int(states[1]),
        "tlc_distinct_states": int(states[2]),
        "quint_replays": replay["passed"],
        "implementation_binding": {
            "scope": binding["scope"],
            "replays": [item["quint"] for item in binding["replays"]],
        },
        "sha256": {file.name: digest(file) for file in sorted(release.iterdir())},
    }
    (output / "contract-receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")


if __name__ == "__main__":
    main()

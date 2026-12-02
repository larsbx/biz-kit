#!/usr/bin/env python3
"""Quint traces of task_host_assistant for the code replay.

Runs `quint run --mbt` on the guarded model with a fixed seed, reads the ITF
traces, labels each step with the behaviour it exercises, and keeps a small
set of traces in which every label occurs in at least COVER traces (greedy,
then in sampled order). The ExUnit replay
(apps/task_host/test/task_host/formal/assistant_effects_replay_test.exs)
drives the real assistant through each kept trace and compares the code's
state with the trace's after every step.

Usage: assistant_traces.py OUT [--check]
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODEL = "formal/quint/obligations/task_host_assistant.qnt"
MAIN = "task_host_assistant"
SEED, SAMPLES, STEPS, COVER = "1", 2000, 16, 3
PREFIX = f"{MAIN}::{MAIN}_spec::"
READS = {("p", "w1"), ("q", "w2")}
LABELS = ("ask_unreadable", "tool_granted", "tool_denied_acl", "tool_denied_session",
          "finish_released", "finish_released_empty", "finish_refused_unverified",
          "finish_refused_session", "revoke_mid_answer", "prefill", "sign")
ARGS = {"ask": ("who", "w"), "tool": ("w",), "finish": ("ids",), "revoke": ("who",),
        "prefill": ("t",), "sign": ("who", "t")}


def itf(value):
    if isinstance(value, dict):
        if "#set" in value:
            return sorted(itf(v) for v in value["#set"])
        if "#bigint" in value:
            return int(value["#bigint"])
        if "#map" in value:
            return {k: itf(v) for k, v in value["#map"]}
        if "tag" in value:
            return itf(value["value"]) if value["tag"] == "Some" else None
        return {k: itf(v) for k, v in value.items()}
    return value


def label(action, args, before):
    a, live = before["answer"], before["live"]
    if action == "ask":
        return None if (args["who"], args["w"]) in READS else "ask_unreadable"
    if action == "tool":
        if not live[a["who"]]:
            return "tool_denied_session"
        return "tool_granted" if (a["who"], a["sel"]) in READS else "tool_denied_acl"
    if action == "finish":
        if not set(args["ids"]) <= set(a["seen"]):
            return "finish_refused_unverified"
        if not live[a["who"]]:
            return "finish_refused_session"
        return "finish_released" if args["ids"] else "finish_released_empty"
    if action == "revoke":
        return "revoke_mid_answer" if a["active"] and a["who"] == args["who"] else None
    return action


def traces():
    with tempfile.TemporaryDirectory() as out:
        subprocess.run(["quint", "run", f"--main={MAIN}", MODEL, "--invariant=obligation",
                        f"--max-steps={STEPS}", f"--n-traces={SAMPLES}", f"--max-samples={SAMPLES}",
                        f"--seed={SEED}", "--mbt", f"--out-itf={out}/t{{seq}}.itf.json"],
                       cwd=ROOT, check=True, capture_output=True)
        for path in sorted(Path(out).glob("t*.itf.json"), key=lambda p: int(p.stem[1:].split(".")[0])):
            states = json.loads(path.read_text())["states"]
            plain = [{k[len(PREFIX):]: itf(v) for k, v in s.items() if k.startswith(PREFIX)} for s in states]
            steps = []
            for before, raw, after in zip(plain, states[1:], plain[1:]):
                action = raw["mbt::actionTaken"]
                picks = {k: itf(v) for k, v in raw["mbt::nondetPicks"].items()}
                args = {k: picks[k] for k in ARGS[action]}
                steps.append({"action": action, "args": args, "label": label(action, args, before),
                              "state": after})
            yield {"init": plain[0], "steps": steps}


def main(argv):
    out = Path(argv[1])
    sampled = list(traces())
    # Each label in at least COVER kept traces.
    need = {label: COVER for label in LABELS}
    kept = []
    gain = lambda t: sum(1 for label in {s["label"] for s in t["steps"]} if need.get(label, 0) > 0)
    while any(need.values()):
        best = max((t for t in sampled if t not in kept), key=gain, default=None)
        if best is None or not gain(best):
            sys.exit(f"sampled traces reach too few of {sorted(k for k, v in need.items() if v)}; raise SAMPLES or STEPS")
        kept.append(best)
        for label in {s["label"] for s in best["steps"]}:
            if need.get(label, 0) > 0:
                need[label] -= 1
    kept.sort(key=sampled.index)
    doc = {"model": MODEL, "main": MAIN, "generator": "formal/quint/assistant_traces.py",
           "seed": SEED, "samples": SAMPLES, "max_steps": STEPS, "cover": COVER, "labels": list(LABELS),
           "traces": kept}
    text = json.dumps(doc, indent=1, sort_keys=True) + "\n"
    if "--check" in argv:
        if not out.exists() or out.read_text() != text:
            sys.exit(f"{out} is stale: run formal/quint/assistant_traces.py {out}")
        print(f"ok: {out}: {len(kept)} traces cover {len(LABELS)} labels")
    else:
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text)
        print(f"wrote {out}: {len(kept)} traces, {sum(len(t['steps']) for t in kept)} steps")


if __name__ == "__main__":
    main(sys.argv)

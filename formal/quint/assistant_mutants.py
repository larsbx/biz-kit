#!/usr/bin/env python3
"""Mutants of the Operations assistant that its Quint trace replay must kill.

Each mutant removes one rule task_host.assistant_effects depends on. The
replay (TaskHost.Formal.AssistantEffectsReplayTest) must pass on the
unmutated code and fail on every mutant: that is the evidence the replay
checks those rules rather than passing regardless. A mutant whose anchor
does not occur exactly once, or that does not compile, is an error, never a
kill. The file is restored after each mutant, whatever happens.

Usage (from the repository root, with the task_host test database up):
  python3 formal/quint/assistant_mutants.py
"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "apps/task_host"
TEST = "test/task_host/formal/assistant_effects_replay_test.exs"

MUTANTS = [
    ("workspace", "lib/task_host/assistant.ex",
     'args = Map.put(input, "workspace_id", state.input.workspace_id)',
     'args = Map.put_new(input, "workspace_id", state.input.workspace_id)',
     "tools run on the workspace the model names"),
    ("task_ids", "lib/task_host/assistant.ex",
     "MapSet.subset?(Lang.task_ids(tree, state.library), state.seen) or",
     "true or",
     "a program may name task ids no tool returned"),
    ("final_session", "lib/task_host/web/assistant_controller.ex",
     ":ok <- current(session, principal) do\n        stream(conn, program)",
     "true do\n        stream(conn, program)",
     "an answer is released after its session ended"),
    ("tool_session", "lib/task_host/assistant.ex",
     "state.input.reauthenticate",
     "fn -> :ok end",
     "tools keep disclosing after the session ended"),
]


def replay():
    run = subprocess.run(["mix", "test", TEST], cwd=APP, capture_output=True, text=True)
    out = run.stdout + run.stderr
    if "== Compilation error" in out or "CompileError" in out:
        return "error", out
    return ("pass" if run.returncode == 0 else "fail"), out


def main():
    status, out = replay()
    if status != "pass":
        sys.exit(f"the unmutated replay must pass:\n{out[-3000:]}")
    print("ok: unmutated replay passes")
    survivors = 0
    for name, rel, anchor, replacement, meaning in MUTANTS:
        path = APP / rel
        original = path.read_text()
        if original.count(anchor) != 1:
            sys.exit(f"mutant {name}: anchor occurs {original.count(anchor)} times in {rel}")
        try:
            path.write_text(original.replace(anchor, replacement))
            status, out = replay()
        finally:
            path.write_text(original)
        if status == "error":
            sys.exit(f"mutant {name} does not compile:\n{out[-2000:]}")
        killed = status == "fail"
        survivors += not killed
        print(f"{'ok' if killed else 'SURVIVED'}: mutant {name} ({meaning}) {'is killed' if killed else 'passes the replay'}")
    replay()  # rebuild the restored code
    sys.exit(1 if survivors else 0)


if __name__ == "__main__":
    main()

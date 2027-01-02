"""Bound the TclMesh process group even if its owning BEAM port closes."""

import os
import select
import signal
import subprocess
import sys
import time


def run(budget_ms, command):
    deadline = time.monotonic() + budget_ms / 1000
    # No learner data travels on stdin. EOF means the port owner went away.
    if select.select([0], [], [], 0)[0]:
        return 1
    child = subprocess.Popen(command, stdin=subprocess.DEVNULL, start_new_session=True,
                             stderr=subprocess.DEVNULL)
    try:
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or select.select([0], [], [], min(0.02, remaining))[0]:
                return 1
            status = child.poll()
            if status is not None:
                return status
    finally:
        if child.poll() is None:
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            child.wait()


if __name__ == "__main__":
    try:
        sys.exit(run(int(sys.argv[1]), sys.argv[2:]))
    except (OSError, ValueError):
        sys.exit(1)

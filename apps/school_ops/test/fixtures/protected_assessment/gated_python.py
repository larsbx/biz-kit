#!/usr/bin/env python3
"""Synthetic test barrier before invoking the real pinned TclMesh driver."""
import os
from pathlib import Path
import sys
import time

directory = Path(__file__).parent
gate = directory / sys.argv[9]  # grant.id
if gate.exists():
    marker = gate.with_suffix(".pid")
    marker.write_text(str(os.getpid()))
    while gate.exists():
        time.sleep(0.01)

python = (directory / "interpreter").read_text()
os.execv(python, [python, *sys.argv[1:]])

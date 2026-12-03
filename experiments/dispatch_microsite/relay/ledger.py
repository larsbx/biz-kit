"""Append-only event log and the projection (fold) that reads it.

The log is the only state. A job's status is ``fold`` over its events whose
time has come, so future-dated field events reveal themselves as the clock
moves: no background workers, no mutable job rows.
"""
from __future__ import annotations

import json
import threading
from dataclasses import asdict, dataclass
from functools import reduce
from pathlib import Path
from typing import Iterable, Optional


@dataclass(frozen=True)
class Event:
    job: str
    seq: int
    type: str
    agent: str
    at: float
    data: dict


STATUS = {
    "received": "received", "triaged": "triaged", "safety_hold": "safety_hold",
    "out_of_coverage": "out_of_coverage", "located": "triaged", "quoted": "quoted",
    "matched": "matching", "offered": "offering", "declined": "offering",
    "assigned": "assigned", "en_route": "en_route", "on_site": "on_site",
    "completed": "completed", "escalated": "escalated",
}


def _step(view: dict, e: Event) -> dict:
    d = e.data
    patch: dict = {"status": STATUS.get(e.type, view["status"]),
                   "trace": view["trace"] + [{"agent": e.agent, "type": e.type, "at": e.at, "data": d}]}
    if e.type == "received":
        patch |= {"created_at": e.at, "zip": d["zip"], "site": d.get("site")}
    elif e.type == "triaged":
        patch |= {k: d.get(k) for k in ("service", "service_name", "trade", "urgency", "hazard", "summary")}
    elif e.type == "located":
        patch |= {"metro": d["metro"], "state": d["state"]}
    elif e.type == "quoted":
        patch |= {"quote": {k: d[k] for k in ("low", "high", "currency", "basis")}}
    elif e.type == "assigned":
        patch |= {"provider": {"id": d["provider"], "name": d["name"], "rating": d["rating"]},
                  "eta_min": d["eta_min"]}
    elif e.type == "on_site":
        patch |= {"arrived_at": e.at}
    return view | patch


def fold(job: str, events: Iterable[Event], now: float) -> dict:
    seen = sorted((e for e in events if e.job == job and e.at <= now), key=lambda e: (e.at, e.seq))
    view = reduce(_step, seen, {"id": job, "status": "unknown", "trace": []})
    pending = [e for e in events if e.job == job and e.at > now]
    nxt = min(pending, key=lambda e: e.at, default=None)
    return view | {"next": None if nxt is None else {"type": nxt.type, "in_s": round(nxt.at - now, 1)}}


class Ledger:
    """Thread-safe append-only store, optionally mirrored to JSON Lines."""

    def __init__(self, path: Optional[Path] = None):
        self._lock, self._path = threading.Lock(), path
        self._events: tuple[Event, ...] = ()
        if path and path.exists():
            self._events = tuple(Event(**json.loads(line)) for line in path.read_text().splitlines() if line)

    def append(self, events: Iterable[Event]) -> None:
        new = tuple(events)
        with self._lock:
            self._events += new
            if self._path:
                with self._path.open("a") as f:
                    f.writelines(json.dumps(asdict(e)) + "\n" for e in new)

    @property
    def events(self) -> tuple[Event, ...]:
        return self._events

    def jobs(self) -> tuple[str, ...]:
        return tuple(dict.fromkeys(e.job for e in self._events))

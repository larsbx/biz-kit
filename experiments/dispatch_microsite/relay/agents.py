"""The agent pipeline, as pure functions.

    request ─► triage ─► safety ─► locate ─► quote ─► match ─► dispatch ─► field timeline

``plan`` composes them and returns the job's whole event history, including
future-dated field events (en route, on site, completed). Nothing here does
I/O; the triage step is injectable so Claude can stand in for the rules.
"""
from __future__ import annotations

import re
from dataclasses import asdict, dataclass, replace
from typing import Callable, Iterable

from .catalog import SAFETY_RULES, TRADE_PRIORITY, TRADES, URGENCY_CUES, URGENCY_MULTIPLIER
from .geo import Point, km, locate
from .ledger import Event
from .network import NETWORK, Provider, unit

HAZARD_RANK = {"none": 0, "advise": 1, "halt": 2}
VEHICLE_CUES = ("car", "truck", "vehicle", "suv", "van", "motorcycle", "rv")
MAX_OFFERS = 3
DRIVE_KMH = 45.0
PREP_MIN = 8


def _has(text: str, cue: str) -> bool:
    return re.search(rf"(?<![\w]){re.escape(cue)}(?![\w])", text) is not None


def _hits(text: str, cues: Iterable[str]) -> tuple[str, ...]:
    return tuple(c for c in cues if _has(text, c))


# ── triage ────────────────────────────────────────────────────────────────
@dataclass(frozen=True)
class Triage:
    trade: str
    urgency: str                 # emergency | urgent | scheduled
    hazard: str                  # none | advise | halt
    hazard_notes: tuple[str, ...]
    summary: str
    confidence: str              # high | medium | low
    source: str                  # rules | claude | claude→rules


def safety_screen(text: str) -> tuple[str, tuple[str, ...]]:
    """Deterministic guardrail. Always runs, whatever classified the request."""
    t = text.lower()
    fired = tuple(r for r in SAFETY_RULES if _hits(t, r.cues))
    level = max((r.action for r in fired), key=HAZARD_RANK.__getitem__, default="none")
    return level, tuple(r.note for r in fired)


def triage_rules(text: str) -> Triage:
    t = text.lower()
    score = {k: sum(1 + c.count(" ") for c in _hits(t, tr.keywords)) for k, tr in TRADES.items()}
    best = max(TRADE_PRIORITY, key=lambda k: (score[k], -TRADE_PRIORITY.index(k)))
    top = score[best]
    trade = "roadside" if best == "locksmith" and _hits(t, VEHICLE_CUES) else best
    urgency = next((u for u, cues in URGENCY_CUES.items() if _hits(t, cues)), "scheduled")
    hazard, notes = safety_screen(text)
    return Triage(
        trade=trade if top else "handyman",
        urgency="emergency" if hazard == "halt" else urgency,
        hazard=hazard, hazard_notes=notes,
        summary=" ".join(text.split())[:140],
        confidence="high" if top >= 2 else "medium" if top == 1 else "low",
        source="rules",
    )


def guarded(classify: Callable[[str], Triage]) -> Callable[[str], Triage]:
    """Wrap any classifier so the rule-based safety screen is a floor, never overridden."""
    def run(text: str) -> Triage:
        tri = classify(text)
        level, notes = safety_screen(text)
        hazard = max(tri.hazard, level, key=HAZARD_RANK.__getitem__)
        return replace(tri, hazard=hazard,
                       hazard_notes=tuple(dict.fromkeys(tri.hazard_notes + notes)),
                       urgency="emergency" if hazard == "halt" else tri.urgency)
    return run


# ── quote ─────────────────────────────────────────────────────────────────
def _r5(x: float) -> int:
    return int(5 * round(x / 5))


def quote(tri: Triage) -> dict:
    tr, m = TRADES[tri.trade], URGENCY_MULTIPLIER[tri.urgency]
    labour = tr.hourly * tr.est_hours
    lo = (tr.callout + 0.75 * labour + tr.per_mile * 5) * m
    hi = (tr.callout + 1.5 * labour + tr.per_mile * 25) * m
    hi = max(hi, 1.25 * lo)                    # flat-rate trades still quote a band
    return {"low": _r5(lo), "high": _r5(hi), "currency": "USD",
            "basis": f"{tr.label}: ${tr.callout} call-out"
                     + (f" + ${tr.hourly}/h × ~{tr.est_hours}h" if tr.hourly else "")
                     + (f" + ${tr.per_mile}/mi" if tr.per_mile else "")
                     + (f", ×{m} {tri.urgency}" if m != 1 else "")}


# ── match ─────────────────────────────────────────────────────────────────
def match(trade: str, state: str, at: Point, network: Iterable[Provider] = NETWORK):
    """Rank eligible partners; return (ranked, excluded) with reasons for the trace."""
    tr = TRADES[trade]
    ranked, excluded = [], []
    for p in (p for p in network if p.trade == trade):
        d = km(at, p.at)
        if d > tr.radius_km:
            continue                                   # other metros: not worth listing
        if tr.licensed and state not in p.licensed_states:
            excluded.append({"id": p.id, "name": p.name, "reason": f"no {state} licence"})
            continue
        score = 0.5 * (1 - d / tr.radius_km) + 0.3 * (p.rating - 4.0) + 0.2 * p.accept_rate
        ranked.append({"id": p.id, "name": p.name, "km": round(d, 1), "rating": p.rating,
                       "accept_rate": p.accept_rate, "score": round(score, 3)})
    return sorted(ranked, key=lambda c: -c["score"]), excluded


# ── plan: compose everything into an event history ────────────────────────
def plan(job_id: str, text: str, zip_code: str, now: float,
         classify: Callable[[str], Triage] = triage_rules,
         network: Iterable[Provider] = NETWORK, minute: float = 1.0) -> tuple[Event, ...]:
    """``minute`` is real seconds per simulated minute (1.0 ⇒ a 30-min ETA plays in 30 s)."""
    out: list[Event] = []

    def emit(agent: str, kind: str, offset_min: float = 0, **data) -> None:
        out.append(Event(job_id, len(out), kind, agent, now + offset_min * minute, data))

    emit("intake", "received", text=text[:500], zip=zip_code)
    tri = guarded(classify)(text)
    emit("triage", "triaged", **asdict(tri) | {"hazard_notes": list(tri.hazard_notes)})
    if tri.hazard == "halt":
        emit("safety", "safety_hold", notes=list(tri.hazard_notes))
        return tuple(out)
    if tri.hazard == "advise":
        emit("safety", "safety_advice", notes=list(tri.hazard_notes))

    where = locate(zip_code)
    if where is None:
        emit("intake", "out_of_coverage", zip=zip_code)
        return tuple(out)
    metro, at = where
    emit("intake", "located", metro=metro.name, state=metro.state, lat=round(at.lat, 3), lon=round(at.lon, 3))
    emit("quote", "quoted", **quote(tri))

    ranked, excluded = match(tri.trade, metro.state, at, network)
    emit("match", "matched", candidates=ranked, excluded=excluded)

    for t, c in enumerate(ranked[:MAX_OFFERS]):
        emit("dispatch", "offered", t * 1.0, provider=c["id"], name=c["name"])
        if unit(job_id, c["id"]) >= c["accept_rate"]:
            emit("dispatch", "declined", t + 0.5, provider=c["id"], name=c["name"])
            continue
        eta = round(PREP_MIN + c["km"] / DRIVE_KMH * 60)
        work = round(TRADES[tri.trade].est_hours * 60)
        t0 = t + 0.5
        emit("dispatch", "assigned", t0, provider=c["id"], name=c["name"], rating=c["rating"], eta_min=eta)
        emit("field", "en_route", t0 + 1, provider=c["id"])
        emit("field", "on_site", t0 + eta, provider=c["id"])
        emit("field", "completed", t0 + eta + work, provider=c["id"])
        return tuple(out)

    emit("dispatch", "escalated", len(ranked[:MAX_OFFERS]) or 0,
         reason="no partner accepted" if ranked else "no eligible partner in range")
    return tuple(out)

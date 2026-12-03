"""The agent pipeline, as pure functions.

    request ─► triage ─► safety ─► locate ─► quote ─► match ─► dispatch ─► field timeline

``plan`` composes them and returns the job's whole event history, including
future-dated field events (en route, on site, completed). Nothing here does
I/O; the triage step is injectable so Claude can stand in for the rules.
"""
from __future__ import annotations

import re
from functools import lru_cache
from dataclasses import asdict, dataclass, replace
from typing import Callable, Iterable

from .catalog import SAFETY_RULES, TRADE_PRIORITY, TRADES, URGENCY_CUES, URGENCY_MULTIPLIER
from .geo import Point, km, locate
from .ledger import Event
from .network import NETWORK, Provider, unit
from .services import FALLBACK, SERVICES, Service

HAZARD_RANK = {"none": 0, "advise": 1, "halt": 2}
URGENCY_RANK = {"scheduled": 0, "urgent": 1, "emergency": 2}
VEHICLE_CUES = ("car", "truck", "vehicle", "suv", "van", "motorcycle", "rv")
MAX_OFFERS = 3
DRIVE_KMH = 45.0
PREP_MIN = 8


@lru_cache(maxsize=None)
def _pattern(cue: str) -> re.Pattern:
    return re.compile(rf"(?<![\w]){re.escape(cue)}(?![\w])")


def _has(text: str, cue: str) -> bool:
    return _pattern(cue).search(text) is not None


def _hits(text: str, cues: Iterable[str]) -> tuple[str, ...]:
    return tuple(c for c in cues if _has(text, c))


# ── triage ────────────────────────────────────────────────────────────────
@dataclass(frozen=True)
class Triage:
    service: str                 # slug in SERVICES
    trade: str
    urgency: str                 # emergency | urgent | scheduled
    hazard: str                  # none | advise | halt
    hazard_notes: tuple[str, ...]
    summary: str
    confidence: str              # high | medium | low
    source: str                  # rules | claude | rules (claude unavailable …) | site


def safety_screen(text: str) -> tuple[str, tuple[str, ...]]:
    """Deterministic guardrail. Always runs, whatever classified the request."""
    t = text.lower()
    fired = tuple(r for r in SAFETY_RULES if _hits(t, r.cues))
    level = max((r.action for r in fired), key=HAZARD_RANK.__getitem__, default="none")
    return level, tuple(r.note for r in fired)


def _score(text: str, svc: Service) -> int:
    return sum(1 + c.count(" ") for c in _hits(text, svc.cues))


def classify_service(text: str) -> tuple[Service, int]:
    """Best service by cue weight; ties → trade priority, then catalog order."""
    t = text.lower()
    order = {slug: i for i, slug in enumerate(SERVICES)}
    best = max(SERVICES.values(),
               key=lambda s: (_score(t, s), -TRADE_PRIORITY.index(s.trade), -order[s.slug]))
    top = _score(t, best)
    if best.trade == "locksmith" and _hits(t, VEHICLE_CUES):
        best = SERVICES["car-lockout"]
    return (best, top) if top else (SERVICES[FALLBACK], 0)


def text_urgency(text: str) -> str:
    t = text.lower()
    return next((u for u, cues in URGENCY_CUES.items() if _hits(t, cues)), "scheduled")


def triage_rules(text: str) -> Triage:
    svc, top = classify_service(text)
    hazard, notes = safety_screen(text)
    return Triage(
        service=svc.slug, trade=svc.trade,
        urgency="emergency" if hazard == "halt" else max(svc.urgency, text_urgency(text), key=URGENCY_RANK.__getitem__),
        hazard=hazard, hazard_notes=notes,
        summary=" ".join(text.split())[:140],
        confidence="high" if top >= 2 else "medium" if top == 1 else "low",
        source="rules",
    )


def pin(tri: Triage, slug: str) -> Triage:
    """A service microsite fixes the service; triage still sets urgency and hazard."""
    svc = SERVICES[slug]
    return replace(tri, service=slug, trade=svc.trade, confidence="high", source=f"site ({tri.source})",
                   urgency=max(svc.urgency, tri.urgency, key=URGENCY_RANK.__getitem__))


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
    svc, tr, m = SERVICES[tri.service], TRADES[tri.trade], URGENCY_MULTIPLIER[tri.urgency]
    if svc.flat:
        lo, hi = svc.flat * m, (svc.flat * 1.25 + tr.per_mile * 25) * m
        basis = f"{svc.name}: ${svc.flat} flat" + (f" + ${tr.per_mile}/mi beyond 10 mi" if tr.per_mile else "")
    else:
        labour = tr.hourly * svc.hours
        lo, hi = (tr.callout + 0.75 * labour) * m, (tr.callout + 1.5 * labour) * m
        basis = f"{svc.name}: ${tr.callout} call-out + ${tr.hourly}/h × ~{svc.hours:g}h"
    return {"low": _r5(lo), "high": _r5(max(hi, 1.25 * lo)), "currency": "USD",
            "basis": basis + (f", ×{m} {tri.urgency}" if m != 1 else "")}


def list_price(svc: Service) -> dict:
    """The published, scheduled (no uplift) band: what a microsite advertises."""
    return quote(Triage(svc.slug, svc.trade, "scheduled", "none", (), "", "high", "site"))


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
         network: Iterable[Provider] = NETWORK, minute: float = 1.0,
         service: str | None = None) -> tuple[Event, ...]:
    """``minute`` is real seconds per simulated minute (1.0 ⇒ a 30-min ETA plays in 30 s).
    ``service`` pins the slug when the request came from that service's microsite."""
    out: list[Event] = []

    def emit(agent: str, kind: str, offset_min: float = 0, **data) -> None:
        out.append(Event(job_id, len(out), kind, agent, now + offset_min * minute, data))

    emit("intake", "received", text=text[:500], zip=zip_code, site=service)
    free = guarded(classify)(text)
    tri = pin(free, service) if service else free
    emit("triage", "triaged", **asdict(tri) | {"hazard_notes": list(tri.hazard_notes),
                                               "service_name": SERVICES[tri.service].name,
                                               "suggested": free.service if free.service != tri.service
                                               and free.confidence != "low" else None})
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
        work = round(max(SERVICES[tri.service].hours, 0.5) * 60)
        t0 = t + 0.5
        emit("dispatch", "assigned", t0, provider=c["id"], name=c["name"], rating=c["rating"], eta_min=eta)
        emit("field", "en_route", t0 + 1, provider=c["id"])
        emit("field", "on_site", t0 + eta, provider=c["id"])
        emit("field", "completed", t0 + eta + work, provider=c["id"])
        return tuple(out)

    emit("dispatch", "escalated", len(ranked[:MAX_OFFERS]) or 0,
         reason="no partner accepted" if ranked else "no eligible partner in range")
    return tuple(out)

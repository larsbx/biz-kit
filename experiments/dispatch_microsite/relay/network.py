"""Synthetic provider network: 3 partners per trade per metro, derived
deterministically from a hash so every run sees the same network.

Every provider here is fictional. In production this table is the vetted
partner roster (licences, insurance, rate card, live capacity).
"""
from __future__ import annotations

from dataclasses import dataclass
from hashlib import blake2b

from .catalog import METROS, TRADES
from .geo import Point


@dataclass(frozen=True)
class Provider:
    id: str
    name: str
    trade: str
    metro: str
    at: Point
    rating: float               # 4.0 – 5.0
    accept_rate: float          # historical offer acceptance, 0.35 – 0.95
    licensed_states: frozenset[str]


def unit(*parts: str) -> float:
    """Deterministic uniform [0, 1) from string parts."""
    digest = blake2b("|".join(parts).encode(), digest_size=8).digest()
    return int.from_bytes(digest, "big") / 2**64


def _provider(metro, trade_key: str, i: int) -> Provider:
    u = lambda tag: unit(metro.name, trade_key, str(i), tag)  # noqa: E731
    # Partner #2 in licensed trades holds no licence for the metro's state:
    # it exists so the licence filter is visibly doing work.
    licensed = TRADES[trade_key].licensed and i == 2
    return Provider(
        id=f"{metro.state}-{metro.name[:3].upper()}-{trade_key[:3].upper()}-{i}",
        name=f"{metro.name} {TRADES[trade_key].label} Partner {i + 1}",
        trade=trade_key,
        metro=metro.name,
        at=Point(metro.lat + (u("lat") - 0.5) * 0.4, metro.lon + (u("lon") - 0.5) * 0.4),
        rating=round(4.0 + u("rating"), 2),
        accept_rate=round(0.35 + 0.6 * u("accept"), 2),
        licensed_states=frozenset() if licensed else frozenset({metro.state}),
    )


NETWORK: tuple[Provider, ...] = tuple(
    _provider(m, t, i) for m in METROS for t in TRADES for i in range(3)
)

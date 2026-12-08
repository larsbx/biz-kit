"""ZIP → point, and great-circle distance. Coarse by design (ZIP3 → metro)."""
from __future__ import annotations

from math import asin, cos, radians, sin, sqrt
from typing import NamedTuple, Optional

from .catalog import METROS, Metro


class Point(NamedTuple):
    lat: float
    lon: float


def metro_for_zip(zip_code: str) -> Optional[Metro]:
    if not (len(zip_code) == 5 and zip_code.isdigit()):
        return None
    z3 = int(zip_code[:3])
    return next((m for m in METROS if any(lo <= z3 <= hi for lo, hi in m.zip3)), None)


def locate(zip_code: str) -> Optional[tuple[Metro, Point]]:
    """Metro centroid nudged by the last two ZIP digits (±~15 km), so jobs spread out."""
    metro = metro_for_zip(zip_code)
    if metro is None:
        return None
    d = int(zip_code[3:])
    return metro, Point(metro.lat + ((d % 10) - 4.5) * 0.03, metro.lon + ((d // 10) - 4.5) * 0.03)


def km(a: Point, b: Point) -> float:
    dlat, dlon = radians(b.lat - a.lat), radians(b.lon - a.lon)
    h = sin(dlat / 2) ** 2 + cos(radians(a.lat)) * cos(radians(b.lat)) * sin(dlon / 2) ** 2
    return 2 * 6371.0 * asin(sqrt(h))

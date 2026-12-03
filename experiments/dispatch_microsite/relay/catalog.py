"""Static domain data: trades, price book, safety rules, coverage metros.

Everything here is declarative and immutable; the agents in ``agents.py``
read it and never mutate it. Prices and metros are illustrative POC values.
"""
from __future__ import annotations

from dataclasses import dataclass
from types import MappingProxyType


@dataclass(frozen=True)
class Trade:
    label: str
    keywords: tuple[str, ...]
    callout: int          # USD, flat dispatch / trip fee
    hourly: int           # USD per labour hour (0 = flat-rate service)
    est_hours: float      # typical job length
    licensed: bool        # needs a state licence (plumbing, electrical, HVAC)
    radius_km: int        # max provider distance
    per_mile: int = 0     # towing only


TRADES = MappingProxyType({
    "roadside": Trade("Roadside assist",
                      ("flat tire", "flat", "jump", "jump start", "dead battery", "battery",
                       "out of gas", "fuel", "car lockout", "locked keys in car", "won't start",
                       "spare tire"),
                      callout=79, hourly=0, est_hours=0.5, licensed=False, radius_km=80),
    "towing": Trade("Towing",
                    ("tow", "towing", "accident", "stuck", "ditch", "broke down", "breakdown",
                     "winch", "won't move", "transmission"),
                    callout=99, hourly=0, est_hours=1.0, licensed=False, radius_km=100, per_mile=4),
    "plumbing": Trade("Plumbing",
                      ("leak", "leaking", "pipe", "burst", "clog", "clogged", "toilet", "drain",
                       "water heater", "sewer", "faucet", "flooding", "sump pump"),
                      callout=89, hourly=125, est_hours=1.5, licensed=True, radius_km=60),
    "electrical": Trade("Electrical",
                        ("outlet", "breaker", "sparks", "sparking", "no power", "power out",
                         "wiring", "panel", "light fixture", "shock", "gfci", "ev charger"),
                        callout=99, hourly=135, est_hours=1.5, licensed=True, radius_km=60),
    "hvac": Trade("Heating & cooling",
                  ("furnace", "no heat", "heater", "air conditioning", "a/c", "ac unit",
                   "heat pump", "thermostat", "boiler"),
                  callout=99, hourly=130, est_hours=2.0, licensed=True, radius_km=60),
    "locksmith": Trade("Locksmith",
                       ("locked out", "lockout", "lock", "rekey", "deadbolt", "lost key", "keys"),
                       callout=79, hourly=90, est_hours=0.75, licensed=False, radius_km=50),
    "handyman": Trade("Handyman",
                      ("mount", "drywall", "door", "shelf", "assemble", "patch", "fence",
                       "caulk", "install", "repair", "fix", "hang"),
                      callout=59, hourly=75, est_hours=2.0, licensed=False, radius_km=50),
})

# Tie-break order when keyword scores are equal: the more specific trade wins.
TRADE_PRIORITY = ("towing", "roadside", "electrical", "plumbing", "hvac", "locksmith", "handyman")

URGENCY_MULTIPLIER = MappingProxyType({"emergency": 1.25, "urgent": 1.1, "scheduled": 1.0})

URGENCY_CUES = MappingProxyType({
    "emergency": ("burst", "flooding", "sparks", "sparking", "stranded", "highway", "shoulder",
                  "freeway", "interstate", "no heat", "accident", "baby", "locked out"),
    "urgent": ("asap", "today", "tonight", "urgent", "right now", "immediately", "no power"),
})


@dataclass(frozen=True)
class SafetyRule:
    cues: tuple[str, ...]
    action: str           # "halt": do not dispatch, send to 911/utility; "advise": dispatch + guidance
    note: str


SAFETY_RULES = (
    SafetyRule(("smell gas", "gas smell", "gas leak", "smells like gas", "rotten egg"),
               "halt", "Possible gas leak: leave the building now and call 911 or your gas utility from outside."),
    SafetyRule(("carbon monoxide", "co alarm", "co detector"),
               "halt", "Possible carbon monoxide: get everyone outside and call 911."),
    SafetyRule(("fire", "smoke", "burning smell", "melting"),
               "halt", "Fire or smoke: get out and call 911. We dispatch once the fire service clears the site."),
    SafetyRule(("injured", "injury", "bleeding", "unconscious", "hurt"),
               "halt", "Someone may be hurt: call 911 first. We can tow once responders are on scene."),
    SafetyRule(("downed line", "power line down", "wire down"),
               "halt", "Downed line: stay 35 ft away and call 911 and the electric utility."),
    SafetyRule(("highway", "shoulder", "freeway", "interstate"),
               "advise", "On a highway: hazards on, stay belted in the vehicle unless it is unsafe, and keep off the travel lane."),
    SafetyRule(("water near", "standing water", "flooding"),
               "advise", "Keep clear of standing water near outlets or appliances. Shut the main water valve if you can do so safely."),
)


@dataclass(frozen=True)
class Metro:
    name: str
    state: str
    lat: float
    lon: float
    zip3: tuple[tuple[int, int], ...]   # inclusive ZIP3 ranges


METROS = (
    Metro("Boston", "MA", 42.36, -71.06, ((21, 24),)),
    Metro("New York", "NY", 40.71, -74.01, ((100, 104), (110, 119))),
    Metro("Philadelphia", "PA", 39.95, -75.17, ((190, 191),)),
    Metro("Washington", "DC", 38.91, -77.04, ((200, 205),)),
    Metro("Charlotte", "NC", 35.23, -80.84, ((280, 282),)),
    Metro("Atlanta", "GA", 33.75, -84.39, ((300, 303),)),
    Metro("Miami", "FL", 25.76, -80.19, ((330, 334),)),
    Metro("Nashville", "TN", 36.16, -86.78, ((370, 372),)),
    Metro("Detroit", "MI", 42.33, -83.05, ((480, 483),)),
    Metro("Minneapolis", "MN", 44.98, -93.27, ((553, 555),)),
    Metro("Chicago", "IL", 41.88, -87.63, ((600, 608),)),
    Metro("St. Louis", "MO", 38.63, -90.20, ((630, 633),)),
    Metro("Dallas", "TX", 32.78, -96.80, ((750, 753),)),
    Metro("Houston", "TX", 29.76, -95.37, ((770, 775),)),
    Metro("Denver", "CO", 39.74, -104.99, ((800, 804),)),
    Metro("Phoenix", "AZ", 33.45, -112.07, ((850, 853),)),
    Metro("Los Angeles", "CA", 34.05, -118.24, ((900, 918),)),
    Metro("San Francisco", "CA", 37.77, -122.42, ((940, 951),)),
    Metro("Portland", "OR", 45.52, -122.68, ((970, 972),)),
    Metro("Seattle", "WA", 47.61, -122.33, ((980, 984),)),
)

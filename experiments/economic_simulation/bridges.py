"""Turn a fetched dataset into adapter parameters, keeping its evidence class."""

import math
from .datasets import read_rows
from .scenario import ScenarioError

_EARTH_RADIUS_METRES = 6_371_000


def budapest_routing(path, vehicles=4, capacity=30):
    """Parcel points as metre offsets from their centroid, which stands in for a depot."""
    header, *rows = read_rows(path)
    records = [dict(zip(header, row)) for row in rows if row]
    points = [
        (math.radians(float(r["Latitude"])), math.radians(float(r["Longitude"])))
        for r in records
    ]
    latitude, longitude = (sum(axis) / len(points) for axis in zip(*points))
    return {
        "depot": [0, 0],
        "stops": [
            {
                "id": record["Name"],
                "x": round(
                    (lon - longitude) * math.cos(latitude) * _EARTH_RADIUS_METRES
                ),
                "y": round((lat - latitude) * _EARTH_RADIUS_METRES),
                "demand": int(float(record["Order Quantity"])),
            }
            for record, (lat, lon) in zip(records, points)
        ],
        "vehicles": vehicles,
        "capacity": capacity,
    }


def german_input_output(path, shocks=None):
    """Production block of the 2018 matrix: 25 sector flows and their gross output.

    Final demand is what gross output leaves after inter-industry sales, so
    households, government, investment, stocks and exports are combined.
    """
    rows = list(read_rows(path))
    header = rows[2]
    first, total = header.index("S1"), header.index("TOTAL")
    # Only production sectors carry a short code; factor and institution rows do not.
    sectors = [row for row in rows if len(row) > total and row[1]]
    names = [row[1] for row in sectors]
    if len(names) != 25:
        raise ScenarioError("expected the 25-sector DE_SAM_V02 layout")
    flows = [[float(v) for v in row[first : first + len(names)]] for row in sectors]
    return {
        "sectors": names,
        "flows": flows,
        "final_demand": [
            float(row[total]) - sum(sales) for row, sales in zip(sectors, flows)
        ],
        "demand_change": shocks or {"MOT": -0.1},
    }


BRIDGES = {
    "budapest_routing": ("budapest_parcels", "routing", budapest_routing),
    "german_input_output": ("german_sam", "input_output", german_input_output),
}

"""Capacitated vehicle routing (PyVRP)."""

import math
from .validation import integer, record, require_runtime, rows

FRAMEWORK = ("pyvrp", "0.14.1", "MIT")
EXAMPLE = [
    {"id": "north", "x": 0, "y": 100, "demand": 5},
    {"id": "north-far", "x": 0, "y": 200, "demand": 5},
    {"id": "south", "x": 0, "y": -100, "demand": 5},
    {"id": "south-far", "x": 0, "y": -200, "demand": 5},
]


def run_routing(
    depot=None, stops=None, vehicles=2, capacity=10, iterations=500, seed=0
):
    """Coordinates are planar integers; distance is Euclidean, rounded per leg."""
    depot = [0, 0] if depot is None else depot
    if not isinstance(depot, list) or len(depot) != 2:
        raise ValueError("depot must be [x, y]")
    stops = rows(
        "stops", EXAMPLE if stops is None else stops, {"id", "x", "y", "demand"}, 500
    )
    limit = 10**8
    points = [tuple(integer("depot", value, -limit, limit) for value in depot)]
    for index, stop in enumerate(stops):
        points.append(
            tuple(integer(f"stops[{index}].{k}", stop[k], -limit, limit) for k in "xy")
        )
        integer(f"stops[{index}].demand", stop["demand"], 0, 10**9)
    vehicles = integer("vehicles", vehicles, 1, 500)
    capacity = integer("capacity", capacity, 1, 10**9)
    iterations = integer("iterations", iterations, 1, 100_000)
    seed = integer("seed", seed, 0, 2**32 - 1)
    pyvrp = require_runtime("pyvrp", FRAMEWORK[1], "routing")
    from pyvrp.stop import MaxIterations

    model = pyvrp.Model()
    locations = [model.add_location(x, y) for x, y in points]
    model.add_depot(locations[0])
    for location, stop in zip(locations[1:], stops):
        model.add_client(location, delivery=stop["demand"])
    model.add_vehicle_type(vehicles, capacity=capacity)
    for origin, start in zip(locations, points):
        for target, end in zip(locations, points):
            model.add_edge(origin, target, distance=round(math.dist(start, end)))
    solved = model.solve(stop=MaxIterations(iterations), seed=seed, display=False)
    feasible = solved.is_feasible()
    return record(
        "routing",
        FRAMEWORK,
        {
            "depot": depot,
            "stops": stops,
            "vehicles": vehicles,
            "capacity": capacity,
            "iterations": iterations,
            "seed": seed,
        },
        {
            "feasible": feasible,
            "distance": solved.best.distance() if feasible else None,
            "routes": _routes(solved.best, stops) if feasible else [],
        },
        [
            "Straight-line distance, not a road network; one depot and identical vehicles.",
            "Heuristic search: a feasible plan is checked, an optimal one is not proved.",
        ],
    )


def _routes(solution, stops):
    return sorted(
        [stops[activity.idx]["id"] for activity in route if activity.is_client()]
        for route in solution.routes()
    )

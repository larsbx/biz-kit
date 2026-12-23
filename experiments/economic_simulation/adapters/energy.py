"""Least-cost electricity dispatch across connected areas (PyPSA)."""

import logging
from .validation import integers, number, record, require_runtime, rows

FRAMEWORK = ("pypsa", "1.2.4", "MIT")
GENERATORS = [
    {"id": "hydro", "area": "north", "capacity": 100, "cost": 20},
    {"id": "gas", "area": "south", "capacity": 100, "cost": 80},
]


def run_energy(generators=None, demand_area="south", demand=None, line_capacity=40):
    """Meet hourly demand in one area; unmet demand has a high explicit cost."""
    generators = rows(
        "generators",
        GENERATORS if generators is None else generators,
        {"id", "area", "capacity", "cost"},
        100,
    )
    demand = integers("demand", [30, 60, 90] if demand is None else demand, 0, 10**6)
    line_capacity = number("line_capacity", line_capacity, 0, 1e9)
    if len(demand) > 168:
        raise ValueError("demand must cover at most 168 hours")
    if len({g["id"] for g in generators}) != len(generators):
        raise ValueError("generator ids must be distinct")
    for generator in generators:
        number("capacity", generator["capacity"], 0, 1e9)
        number("cost", generator["cost"], 0, 1e4)
    require_runtime("pypsa", FRAMEWORK[1], "energy")
    for name in ("pypsa", "linopy"):
        logging.getLogger(name).setLevel(logging.ERROR)
    import pypsa

    network = pypsa.Network()
    network.set_snapshots(range(len(demand)))
    areas = sorted({g["area"] for g in generators} | {demand_area})
    for area in areas:
        network.add("Bus", area)
        if area != demand_area:
            network.add(
                "Link",
                f"{area}->{demand_area}",
                bus0=area,
                bus1=demand_area,
                p_nom=line_capacity,
            )
    for generator in generators:
        network.add(
            "Generator",
            generator["id"],
            bus=generator["area"],
            p_nom=generator["capacity"],
            marginal_cost=generator["cost"],
        )
    network.add("Load", "demand", bus=demand_area, p_set=demand)
    network.add("Generator", "unserved", bus=demand_area, p_nom=1e7, marginal_cost=1e5)
    status = network.optimize(
        solver_name="highs", log_to_console=False, output_flag=False
    )
    if status != ("ok", "optimal"):
        raise RuntimeError(f"energy dispatch did not solve: {status}")
    output = network.generators_t.p
    costs = {g["id"]: g["cost"] for g in generators}
    return record(
        "energy",
        FRAMEWORK,
        {
            "generators": generators,
            "demand_area": demand_area,
            "demand": demand,
            "line_capacity": line_capacity,
        },
        {
            "generation": {g: [float(v) + 0.0 for v in output[g]] for g in costs},
            "unserved": [float(v) + 0.0 for v in output["unserved"]],
            "price": [float(v) for v in network.buses_t.marginal_price[demand_area]],
            "generation_cost": float(sum(output[g].sum() * costs[g] for g in costs)),
        },
        [
            "One hour per step, no storage, start-up costs, losses or outages.",
            "Lines carry power only towards the demand area.",
        ],
    )

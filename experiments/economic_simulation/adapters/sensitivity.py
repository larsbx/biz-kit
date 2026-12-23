"""Morris screening of the core marketplace simulator (SALib)."""

import copy
import math
import statistics
from ..comparison import RATE_METRICS
from ..engine import simulate
from ..generator import generate_market
from .validation import integer, integers, record, require_runtime

FRAMEWORK = ("SALib", "1.6.0", "MIT")
# Each factor is applied to every supplier or lot. Hours are rounded to the core's
# integer clock, so small steps within one hour have no effect.
FACTORS = {
    "response_probability": (0.2, 1.0),
    "acceptance_probability": (0.5, 1.0),
    "fulfillment_probability": (0.5, 1.0),
    "response_delay_hours": (1, 96),
    "delivery_hours": (12, 160),
}


def _apply(base, values):
    scenario = copy.deepcopy(base)
    for business in scenario["businesses"]:
        if business["id"].startswith("supplier-"):
            for name in FACTORS.keys() - {"delivery_hours", "response_delay_hours"}:
                business[name] = float(values[name])
            business["response_delay_hours"] = round(values["response_delay_hours"])
    for offer in scenario["offers"]:
        offer["delivery_hours"] = round(values["delivery_hours"])
    return scenario


def run_sensitivity(
    metric="fulfillment_rate_7d", trajectories=8, seeds=None, requests=30, suppliers=4
):
    if metric not in RATE_METRICS:
        raise ValueError(f"metric must be one of {list(RATE_METRICS)}")
    trajectories = integer("trajectories", trajectories, 2, 100)
    seeds = integers("seeds", [0, 1, 2] if seeds is None else seeds, 0, 2**32 - 1)
    requests = integer("requests", requests, 1, 200)
    suppliers = integer("suppliers", suppliers, 2, 20)
    if trajectories * (len(FACTORS) + 1) * len(seeds) > 10_000:
        raise ValueError("sensitivity exceeds the explicit 10,000-run budget")
    require_runtime("SALib", FRAMEWORK[1], "sensitivity")
    import numpy
    from SALib.analyze import morris as analysis
    from SALib.sample import morris as sampling

    problem = {
        "num_vars": len(FACTORS),
        "names": list(FACTORS),
        "bounds": [list(bounds) for bounds in FACTORS.values()],
    }
    base = generate_market(requests=requests, suppliers=suppliers, intake_hours=168)
    samples = sampling.sample(problem, trajectories, num_levels=4, seed=seeds[0])
    outcomes = []
    for sample in samples:
        scenario = _apply(base, dict(zip(FACTORS, sample)))
        rates = [simulate(scenario, seed)["metrics"][metric]["rate"] for seed in seeds]
        if None in rates:
            raise ValueError(f"{metric} is undefined for a sampled scenario")
        outcomes.append(statistics.mean(rates))
    # Effects are per full-range step, so factors with different units compare.
    effects = analysis.analyze(
        problem, samples, numpy.array(outcomes), num_levels=4, seed=seeds[0]
    )
    ranking = [
        {
            "factor": name,
            "mean_effect": float(effects["mu"][i]),
            "mean_absolute_effect": float(effects["mu_star"][i]),
            "interaction_or_nonlinearity": float(effects["sigma"][i]),
        }
        for i, name in enumerate(FACTORS)
    ]
    if not all(math.isfinite(v) for row in ranking for v in list(row.values())[1:]):
        raise ValueError("sensitivity analysis produced a non-finite effect")
    return record(
        "sensitivity",
        FRAMEWORK,
        {
            "metric": metric,
            "trajectories": trajectories,
            "seeds": seeds,
            "requests": requests,
            "suppliers": suppliers,
            "ranges": {name: list(bounds) for name, bounds in FACTORS.items()},
        },
        {
            "simulations": len(samples) * len(seeds),
            "ranking": sorted(ranking, key=lambda r: -r["mean_absolute_effect"]),
        },
        [
            "Ranks assumptions inside the stated ranges of one generated market.",
            "The same seeds are reused for every sample to reduce comparison noise.",
        ],
        drives_core=True,
    )

"""Seeded scenario ensembles, compared with the results published in the issues."""

import random
import statistics
from dataclasses import asdict, replace
from pathlib import Path
from ..scenario import ScenarioError, load_json
from .capital_pool import CapitalPool, simulate_capital_pool
from .network import Network, simulate_network
from .shared_assets import SharedAssets, simulate_shared_assets

PLATFORM = Network(platform_margin=48.7)
ANNUAL = Network(
    wants=2_400,
    merchants=120,
    fixed_cost=18_000,
    dues=250,
    member_benefit=35,
    offer_rate=0.2,
    quote_capacity=2_400,
    accept_rate=0.56,
    competition=0.015,
)
POOL, ASSETS = CapitalPool(), SharedAssets()


def _variants(base, **changes):
    return {name: replace(base, **fields) for name, fields in changes.items()}


# Model: (simulator, unit, scenarios).
MODELS = {
    "platform": (
        simulate_network,
        "90 days of an 8% fee marketplace",
        _variants(
            PLATFORM,
            baseline={},
            four_merchants={"merchants": 4},
            sixteen_merchants={"merchants": 16},
            high_demand={"wants": 1_400},
            high_demand_sixteen={"wants": 1_400, "merchants": 16},
            required_pickup={"offer_rate": 0.029},
            low_fixed_cost={"wants": 400, "fixed_cost": 1_500},
        ),
    ),
    "annual_cooperative": (
        simulate_network,
        "one year of an at-cost cooperative with annual dues",
        _variants(
            ANNUAL,
            baseline={},
            eight_members={"wants": 400, "merchants": 8},
            low_demand={"wants": 400},
            cost_recovery={"recovery": 7, "member_benefit": 70},
            subsidy={"subsidy": 20},
            paid_acquisition={"acquisition_cost": 19},
        ),
    ),
    "capital_pool": (
        simulate_capital_pool,
        "five years of pooled dues",
        _variants(
            POOL,
            baseline={},
            no_growth={"recruitment": 0.05},
            weak_renewal={"renewal": 0.75},
            small_membership={"members": 200},
            rapid_growth={"recruitment": 0.25},
            half_used_capacity={"utilization": 0.5},
            under_recovery={"cost_recovery": 0.8},
            high_defaults={"loan_default": 0.15},
            no_loans={"loan_demand": 0.0},
            heavy_loan_demand={"loan_demand": 0.15},
            fast_expansion={"modules_per_year": 3},
            redemption_15_percent={"redemption": 0.15},
        ),
    ),
    "shared_assets": (
        simulate_shared_assets,
        "five years of member equity in shared equipment",
        _variants(
            ASSETS,
            baseline={},
            weak_profit={"profit_mean": 0.03},
            recession={"profit_mean": -0.05, "wear_mean": 0.12},
            strong_profit={"profit_mean": 0.25},
            no_buyouts={"buyout": 0.0},
            fast_buyouts={"buyout": 0.15},
            volatile_profit={"profit_common_sd": 0.15},
            fast_wear={"wear_mean": 0.16},
            low_deployment={"deployment": 0.1},
            weak_renewal={"renewal": 0.75},
        ),
    ),
}


def _spread(values):
    ordered = sorted(values)
    last = len(ordered) - 1
    return {
        "mean": statistics.fmean(ordered),
        "p5": ordered[round(0.05 * last)],
        "p95": ordered[round(0.95 * last)],
    }


def _compare(means, targets):
    return {
        metric: {
            "published": target["value"],
            "rebuilt": means[metric]["mean"],
            "difference": means[metric]["mean"] - target["value"],
            "role": target["role"],
        }
        for metric, target in targets.items()
    }


def run_cooperative(model, scenarios=None, replicates=40, seed=0):
    """Run named scenarios; each replicate has its own reproducible stream."""
    if model not in MODELS:
        raise ScenarioError(f"cooperative model must be one of {sorted(MODELS)}")
    if type(replicates) is not int or not 1 <= replicates <= 1_000:
        raise ScenarioError("replicates must be an integer in [1, 1000]")
    if type(seed) is not int or not 0 <= seed < 2**63:
        raise ScenarioError("seed must be a nonnegative 63-bit integer")
    simulator, horizon, available = MODELS[model]
    names = list(available) if scenarios is None else list(scenarios)
    unknown = [name for name in names if name not in available]
    if unknown or not names:
        raise ScenarioError(f"scenarios must be among {list(available)}")
    published = load_json(Path(__file__).with_name("published.json"))["models"][model]
    results = {}
    for name in names:
        runs = [
            simulator(available[name], random.Random(f"{model}:{seed}:{index}"))
            for index in range(replicates)
        ]
        metrics = {key: _spread([run[key] for run in runs]) for key in runs[0]}
        results[name] = {
            "parameters": asdict(available[name]),
            "metrics": metrics,
            "published_comparison": _compare(metrics, published.get(name, {})),
        }
    return {
        "schema_version": "cooperative-ensemble-v1",
        "source": "synthetic",
        "model": model,
        "horizon": horizon,
        "replicates": replicates,
        "seed": seed,
        "empirically_calibrated": False,
        "scenarios": results,
    }

"""Diminishing co-ownership of member equipment, bought back at current value."""

from dataclasses import dataclass
from .capital_pool import next_membership

OWNERS = ("cooperative", "direct", "producer")


def buy_units(shares, value, payment):
    """Producer buys at current value; investors sell in proportion to holdings.

    Works with floats or Fractions. Returns (new shares, cash paid to each investor).
    """
    outside = shares["cooperative"] + shares["direct"]
    if value <= 0 or payment <= 0 or outside <= 0:
        return dict(shares), {"cooperative": 0, "direct": 0}
    bought = min(payment / value, outside)
    sold = {name: bought * shares[name] / outside for name in ("cooperative", "direct")}
    return (
        {name: shares[name] - sold[name] for name in sold}
        | {"producer": shares["producer"] + bought},
        {name: units * value for name, units in sold.items()},
    )


@dataclass(frozen=True)
class SharedAssets:
    years: int = 5
    members: int = 1_000
    contribution: float = 250
    renewal: float = 0.95
    recruitment: float = 0.08
    project_cost: float = 50_000
    cooperative_share: float = 0.65
    direct_share: float = 0.15
    producer_share: float = 0.20
    # Cash placed in projects each year, as a share of cash held.
    deployment: float = 0.29
    # Net commercial profit and asset wear, as shares of original cost.
    profit_mean: float = 0.16
    profit_common_sd: float = 0.055
    profit_project_sd: float = 0.12
    wear_mean: float = 0.08
    wear_sd: float = 0.03
    # Producer cash offered for units each year, as a share of original cost.
    buyout: float = 0.09


def simulate_shared_assets(params: SharedAssets, rng):
    """Year order: contributions, project results, buyouts, new projects."""
    members, cash, contributed = params.members, 0.0, 0.0
    projects = []  # (shares, value)
    distributions = buyouts = 0.0
    stake = params.cooperative_share * params.project_cost
    for year in range(params.years):
        if year:
            members = next_membership(members, params.renewal, params.recruitment, rng)
        paid_in = members * params.contribution
        contributed += paid_in
        cash += paid_in
        common = rng.gauss(params.profit_mean, params.profit_common_sd)
        held = []
        for shares, value in projects:
            profit = params.project_cost * rng.gauss(common, params.profit_project_sd)
            wear = params.project_cost * max(
                0, rng.gauss(params.wear_mean, params.wear_sd)
            )
            # A loss is paid out of the asset; owners never owe more than their stake.
            value = max(0.0, value - wear + min(profit, 0.0))
            income = shares["cooperative"] * max(profit, 0.0)
            offer = params.buyout * params.project_cost if profit > 0 else 0.0
            shares, received = buy_units(shares, value, offer)
            distributions += income
            buyouts += received["cooperative"]
            cash += income + received["cooperative"]
            held.append((shares, value))
        affordable = int(params.deployment * cash // stake)
        cash -= affordable * stake
        fresh = dict(
            zip(
                OWNERS,
                (params.cooperative_share, params.direct_share, params.producer_share),
            )
        )
        projects = held + [(fresh, params.project_cost)] * affordable
    asset_value = sum(shares["cooperative"] * value for shares, value in projects)
    return {
        "contributions": contributed,
        "nav": cash + asset_value,
        "gain": cash + asset_value - contributed,
        "below_contributions": float(cash + asset_value < contributed),
        "projects": len(projects),
        "distributions": distributions,
        "buyout_cash": buyouts,
        "cash": cash,
        "producer_ownership": sum(s["producer"] for s, _ in projects) / len(projects)
        if projects
        else 0.0,
    }

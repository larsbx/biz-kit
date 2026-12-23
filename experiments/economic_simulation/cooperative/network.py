"""Merchants answering wanted-item requests: fee platform or at-cost cooperative."""

import math
from dataclasses import dataclass


@dataclass(frozen=True)
class Network:
    """One season of requests. Amounts are USD; probabilities are per event."""

    wants: int = 100
    merchants: int = 8
    fixed_cost: float = 4_500
    want_cost: float = 3
    dues: float = 0
    # Fee income less payment processing, support and returns, per kept sale.
    platform_margin: float = 0
    # Cooperative costs and optional policies, per fulfilled or kept sale.
    support_cost: float = 7
    return_cost: float = 25
    acquisition_cost: float = 0
    subsidy: float = 0
    recovery: float = 0
    member_benefit: float = 0
    # Behaviour.
    offer_rate: float = 0.08
    activity_shape: float = 1.0
    request_shape: float = 1.5
    quote_capacity: int = 125
    accept_rate: float = 0.46
    competition: float = 0.02
    fulfillment: float = 0.93
    return_rate: float = 0.055


def simulate_network(params: Network, rng):
    """Merchants differ in activity and requests in difficulty; capacity is finite."""
    activity = [
        rng.gammavariate(params.activity_shape, 1 / params.activity_shape)
        for _ in range(params.merchants)
    ]
    chance = [params.offer_rate * a for a in activity]
    capacity = [params.quote_capacity] * params.merchants
    sales = [0] * params.merchants
    matched = fulfilled = kept = 0
    for _ in range(params.wants):
        ease = rng.gammavariate(params.request_shape, 1 / params.request_shape)
        offers = [
            m for m, p in enumerate(chance) if capacity[m] and rng.random() < p * ease
        ]
        for merchant in offers:
            capacity[merchant] -= 1
        if not offers:
            continue
        matched += 1
        accept = params.accept_rate + params.competition * math.log(len(offers))
        if rng.random() < accept and rng.random() < params.fulfillment:
            fulfilled += 1
            if rng.random() >= params.return_rate:
                kept += 1
                sales[rng.choice(offers)] += 1
    return {
        "match_rate": matched / params.wants,
        "kept_sales": kept,
        "net": network_net(params, fulfilled, kept),
        "members_covering_dues": sum(
            s * params.member_benefit >= params.dues for s in sales
        )
        / params.merchants,
    }


def network_net(params: Network, fulfilled, kept):
    """Operator cash after every modelled cost. Goods value is never income."""
    income = params.dues * params.merchants + kept * (
        params.platform_margin + params.recovery - params.subsidy
    )
    return (
        income
        - params.fixed_cost
        - params.want_cost * params.wants
        - fulfilled * (params.support_cost + params.acquisition_cost)
        - (fulfilled - kept) * params.return_cost
    )


def break_even_members(params: Network):
    """Members whose dues cover fixed and intake cost before any sale."""
    return math.ceil(
        (params.fixed_cost + params.want_cost * params.wants) / params.dues
    )

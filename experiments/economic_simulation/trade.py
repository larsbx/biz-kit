"""Trade after a bilateral cost change: one-sector Armington model, exact changes.

Every place sells one distinct good. Production is fixed, and each place's imbalance
between output and spending stays a constant share of its output.
"""

import math
from .adapters.validation import number, rows
from .scenario import ScenarioError

EXAMPLE = [
    {"exporter": e, "importer": i, "value": 800 if e == i else 100}
    for e in "ABC"
    for i in "ABC"
]


def simulate_trade(
    flows=None, exporter="A", importer="B", cost_increase=0.1, elasticity=5
):
    """Flows include domestic sales. World output is the unit of account."""
    flows = rows(
        "flows",
        EXAMPLE if flows is None else flows,
        {"exporter", "importer", "value"},
        2500,
    )
    base = {
        (f["exporter"], f["importer"]): number("value", f["value"], 0, 1e15)
        for f in flows
    }
    places = sorted({place for pair in base for place in pair})
    if len(base) != len(flows) or len(base) != len(places) ** 2:
        raise ScenarioError("flows must hold each exporter-importer pair exactly once")
    if (exporter, importer) not in base or exporter == importer:
        raise ScenarioError("exporter and importer must be distinct places in flows")
    increase = number("cost_increase", cost_increase, -0.9, 10)
    elasticity = number("elasticity", elasticity, 1.1, 30)
    output = {e: sum(base[e, i] for i in places) for e in places}
    spending = {i: sum(base[e, i] for e in places) for i in places}
    if not all(output.values()) or not all(spending.values()):
        raise ScenarioError("every place must sell and buy something")
    cost = {pair: 1 + increase * (pair == (exporter, importer)) for pair in base}
    world = sum(output.values())
    price = dict.fromkeys(places, 1.0)
    for _ in range(20_000):
        weight = {
            (e, i): base[e, i]
            / spending[i]
            * (price[e] * cost[e, i]) ** (1 - elasticity)
            for e, i in base
        }
        total = {i: sum(weight[e, i] for e in places) for i in places}
        trade = {
            (e, i): weight[e, i] / total[i] * price[i] * spending[i] for e, i in base
        }
        sales = {e: sum(trade[e, i] for i in places) for e in places}
        gap = max(abs(sales[e] / (price[e] * output[e]) - 1) for e in places)
        if gap < 1e-11:
            break
        price = {
            e: price[e] * (sales[e] / (price[e] * output[e])) ** (1 / elasticity)
            for e in places
        }
        scale = world / sum(price[e] * output[e] for e in places)
        price = {e: value * scale for e, value in price.items()}
    else:
        raise ScenarioError("trade model did not converge; check the flows")
    return {
        "schema_version": "trade-result-v1",
        "source": "synthetic" if flows == EXAMPLE else "supplied_flows",
        "empirically_calibrated": False,
        "parameters": {
            "exporter": exporter,
            "importer": importer,
            "cost_increase": increase,
            "elasticity": elasticity,
        },
        "trade": [
            {"exporter": e, "importer": i, "before": base[e, i], "after": trade[e, i]}
            for e, i in sorted(base)
        ],
        "real_income_change": {
            i: price[i] * math.pow(total[i], 1 / (elasticity - 1)) - 1 for i in places
        },
        "assumptions": [
            "One sector; production is fixed and nobody moves.",
            "The cost increase uses up goods; it raises no tariff revenue.",
        ],
    }

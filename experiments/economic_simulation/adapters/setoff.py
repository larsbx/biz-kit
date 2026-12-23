"""Multilateral setoff preview as an exact integer circulation (NetworkX)."""

from collections import Counter
from .validation import integer, record, require_runtime, rows

FRAMEWORK = ("networkx", "3.7", "BSD-3-Clause")
EXAMPLE = [
    {"debtor": "a", "creditor": "b", "amount": 100},
    {"debtor": "b", "creditor": "c", "amount": 80},
    {"debtor": "c", "creditor": "a", "amount": 60},
    {"debtor": "c", "creditor": "d", "amount": 30},
]


def _net(amounts):
    net = Counter()
    for (debtor, creditor), amount in amounts.items():
        net[creditor] += amount
        net[debtor] -= amount
    return dict(sorted(net.items()))


def run_setoff(obligations=None):
    """Find the largest total reduction that leaves every net position unchanged."""
    obligations = rows(
        "obligations",
        EXAMPLE if obligations is None else obligations,
        {"debtor", "creditor", "amount"},
        10_000,
    )
    gross = Counter()
    for index, row in enumerate(obligations):
        debtor, creditor = row["debtor"], row["creditor"]
        if any(type(party) is not str or not party for party in (debtor, creditor)):
            raise ValueError(f"obligations[{index}] parties must be nonempty text")
        if debtor == creditor:
            raise ValueError(f"obligations[{index}] is owed to its own debtor")
        gross[debtor, creditor] += integer(
            f"obligations[{index}].amount", row["amount"], 1, 2**53 - 1
        )
    networkx = require_runtime("networkx", FRAMEWORK[1], "setoff")
    graph = networkx.DiGraph()
    for (debtor, creditor), amount in sorted(gross.items()):
        graph.add_edge(debtor, creditor, capacity=amount, weight=-1)
    _, flow = networkx.network_simplex(graph)
    residual = {pair: amount - flow[pair[0]][pair[1]] for pair, amount in gross.items()}
    return record(
        "setoff",
        FRAMEWORK,
        {"obligations": obligations},
        {
            "gross_before": sum(gross.values()),
            "gross_after": sum(residual.values()),
            "net_positions_before": _net(gross),
            "net_positions_after": _net(residual),
            "pairs": [
                {
                    "debtor": debtor,
                    "creditor": creditor,
                    "before": amount,
                    "set_off": amount - residual[debtor, creditor],
                    "after": residual[debtor, creditor],
                }
                for (debtor, creditor), amount in sorted(gross.items())
            ],
        },
        [
            "One currency in integer minor units; all obligations are due and undisputed.",
            "Every party consents. This preview discharges nothing.",
            "Several optimal allocations can exist; the total reduction is unique.",
        ],
    )

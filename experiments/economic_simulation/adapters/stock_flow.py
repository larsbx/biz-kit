"""Godley-Lavoie SIM, the simplest stock-flow consistent economy (pysolve)."""

import math
from .validation import integer, number, record, require_runtime

FRAMEWORK = ("pysolve", "0.2.0", "MIT")
VARIABLES = ("Y", "C", "T", "YD", "H")
EQUATIONS = (
    "Y = C + G",
    "T = theta * Y",
    "YD = Y - T",
    "C = alpha1 * YD + alpha2 * H(-1)",
    "H = H(-1) + YD - C",
)


def _converged(previous, current):
    # Pysolve's own test keeps a fixed 1e-4 absolute tolerance whatever threshold
    # it is given, which leaks money from the accounts.
    return all(
        math.isclose(a, b, rel_tol=1e-12, abs_tol=1e-10)
        for a, b in zip(previous, current)
    )


def run_stock_flow(
    periods=60, spending=20, tax_rate=0.2, consume_income=0.6, consume_wealth=0.4
):
    periods = integer("periods", periods, 1, 500)
    parameters = {
        "G": number("spending", spending, 0, 1e12),
        "theta": number("tax_rate", tax_rate, 0.01, 1),
        "alpha1": number("consume_income", consume_income, 0, 0.99),
        "alpha2": number("consume_wealth", consume_wealth, 0.01, 1),
    }
    require_runtime("pysolve", FRAMEWORK[1], "stock-flow")
    from pysolve.model import Model

    model = Model()
    model.set_var_default(0)
    for name in VARIABLES:
        model.var(name)
    for name, value in parameters.items():
        model.param(name, default=value)
    for equation in EQUATIONS:
        model.add(equation)
    for _ in range(periods):
        model.solve(iterations=5000, until=_converged)
    path = [
        {name: float(solution[name]) for name in VARIABLES}
        for solution in model.solutions[-periods:]
    ]
    return record(
        "stock_flow",
        FRAMEWORK,
        {
            "periods": periods,
            "spending": spending,
            "tax_rate": tax_rate,
            "consume_income": consume_income,
            "consume_wealth": consume_wealth,
        },
        {"path": path, "steady_state_income": parameters["G"] / parameters["theta"]},
        [
            "Closed economy, no banks, investment, prices or interest.",
            "Household money equals cumulative government deficits by construction.",
        ],
    )

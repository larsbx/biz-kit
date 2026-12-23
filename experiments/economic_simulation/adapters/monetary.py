"""Response to an interest-rate shock in a New Keynesian economy (linearsolve)."""

from .validation import integer, number, record, require_runtime

FRAMEWORK = ("linearsolve", "3.6.3", "MIT")


def run_monetary(
    shock=1.0,
    persistence=0.5,
    discount=0.99,
    risk_aversion=1.0,
    price_slope=0.1,
    inflation_response=1.5,
    output_response=0.125,
    periods=12,
):
    """A policy-rate shock in percentage points; an external condition only."""
    values = {
        "shock": number("shock", shock, -100, 100),
        "persistence": number("persistence", persistence, 0, 0.99),
        "discount": number("discount", discount, 0.5, 0.9999),
        "risk_aversion": number("risk_aversion", risk_aversion, 0.1, 20),
        "price_slope": number("price_slope", price_slope, 0.001, 10),
        "inflation_response": number("inflation_response", inflation_response, 0, 10),
        "output_response": number("output_response", output_response, 0, 10),
    }
    periods = integer("periods", periods, 1, 200)
    # Taylor condition for a unique bounded path.
    if price_slope * (inflation_response - 1) + (1 - discount) * output_response <= 0:
        raise ValueError("policy responses are too weak for a unique equilibrium")
    require_runtime("linearsolve", FRAMEWORK[1], "monetary")
    import linearsolve
    import numpy
    import pandas

    def equations(ahead, now, p):
        return numpy.array(
            [
                p.persistence * now.v - ahead.v,
                ahead.y - (now.i - ahead.pi) / p.risk_aversion - now.y,
                p.discount * ahead.pi + p.price_slope * now.y - now.pi,
                p.inflation_response * now.pi
                + p.output_response * now.y
                + now.v
                - now.i,
            ]
        )

    model = linearsolve.model(
        equations=equations,
        variables=["v", "y", "pi", "i"],
        n_states=1,
        n_exo_states=1,
        shock_names=["policy"],
        parameters=pandas.Series(values),
    )
    model.set_ss([0.0, 0.0, 0.0, 0.0])
    model.linear_approximation()
    model.solve_klein(model.a, model.b)
    model.impulse(T=periods + 1, t0=1, shocks=[values["shock"]])
    path = model.irs["policy"].iloc[1:]
    names = {"y": "output_gap", "pi": "inflation", "i": "policy_rate"}
    return record(
        "monetary",
        FRAMEWORK,
        values | {"periods": periods},
        {label: [float(x) for x in path[key]] for key, label in names.items()},
        [
            "Three linear equations around a zero-inflation steady state.",
            "No credit, banks, unemployment or exchange rate.",
        ],
    )

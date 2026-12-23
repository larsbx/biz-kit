"""Household saving under income risk (HARK)."""

from .validation import integer, number, probability, record, require_runtime

FRAMEWORK = ("econ-ark", "0.17.2", "Apache-2.0")


def run_household(
    income_risk=0.1,
    job_loss=0.05,
    discount=0.96,
    risk_aversion=2.0,
    real_return=0.0,
    households=500,
    periods=100,
    seed=0,
):
    """Infinitely lived households that cannot borrow; money is in income units."""
    values = {
        "income_risk": number("income_risk", income_risk, 0.01, 1),
        "job_loss": probability("job_loss", job_loss),
        "discount": number("discount", discount, 0.5, 0.99),
        "risk_aversion": number("risk_aversion", risk_aversion, 1.01, 10),
        "real_return": number("real_return", real_return, -0.1, 0.1),
        "households": integer("households", households, 10, 20_000),
        "periods": integer("periods", periods, 10, 1000),
        "seed": integer("seed", seed, 0, 2**31 - 1),
    }
    if discount * (1 + real_return) >= 1:
        raise ValueError("discount * (1 + real_return) must be below 1")
    require_runtime("econ-ark", FRAMEWORK[1], "household", "HARK")
    from HARK.ConsumptionSaving.ConsIndShockModel import IndShockConsumerType

    agent = IndShockConsumerType(
        cycles=0,
        verbose=0,
        CRRA=risk_aversion,
        DiscFac=discount,
        Rfree=[1 + real_return],
        LivPrb=[1.0],
        PermGroFac=[1.0],
        PermShkStd=[0.0],
        PermShkCount=1,
        TranShkStd=[income_risk],
        UnempPrb=job_loss,
        IncUnemp=0.0,
        BoroCnstArt=0.0,
        AgentCount=households,
        T_sim=periods,
        seed=seed,
    )
    agent.solve()
    agent.track_vars = ["aNrm", "cNrm", "mNrm"]
    agent.initialize_sim()
    agent.simulate()
    saved, spent = agent.history["aNrm"][-1], agent.history["cNrm"][-1]
    rule = agent.solution[0].cFunc
    cash = agent.history["mNrm"][-1]
    return record(
        "household",
        FRAMEWORK,
        values,
        {
            "mean_savings": float(saved.mean()),
            "mean_spending": float(spent.mean()),
            "mean_marginal_propensity_to_consume": float(rule.derivative(cash).mean()),
            "spending_rule": {
                str(m): float(rule(m)) for m in (0.5, 1.0, 1.5, 2.0, 3.0, 5.0)
            },
        },
        [
            "Mean income, including spells without work, is one.",
            "The default real return is zero; a positive one is an external condition.",
            "No family, housing, retirement or public support; job loss pays nothing.",
        ],
    )

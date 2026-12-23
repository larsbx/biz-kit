"""Agent-based macro-economy of firms, households and banks (BAM Engine)."""

from .validation import integer, record, require_runtime

FRAMEWORK = ("bamengine", "0.10.2", "MIT")
SERIES = ("avg_price", "inflation", "n_firm_bankruptcies", "n_bank_bankruptcies")


def run_macro(seed=0, periods=50, firms=50, households=250, banks=5):
    seed = integer("seed", seed, 0, 2**32 - 1)
    periods = integer("periods", periods, 1, 2000)
    firms = integer("firms", firms, 2, 2000)
    households = integer("households", households, 2, 20_000)
    banks = integer("banks", banks, 1, 200)
    bamengine = require_runtime("bamengine", FRAMEWORK[1], "macro")
    simulation = bamengine.Simulation.init(
        seed=seed,
        n_firms=firms,
        n_households=households,
        n_banks=banks,
        logging={"default_level": "ERROR"},
    )
    data = simulation.run(n_periods=periods, collect=True).economy_data
    series = {name: data[name].tolist() for name in SERIES}
    return record(
        "macro",
        FRAMEWORK,
        {
            "seed": seed,
            "periods": periods,
            "firms": firms,
            "households": households,
            "banks": banks,
        },
        {
            "series": series,
            "firm_bankruptcies": sum(series["n_firm_bankruptcies"]),
            "bank_bankruptcies": sum(series["n_bank_bankruptcies"]),
        },
        [
            "Closed stylised economy with the package's default behaviour.",
            "Includes interest-bearing bank credit: an external condition, not a "
            "description of cooperative finance.",
        ],
    )

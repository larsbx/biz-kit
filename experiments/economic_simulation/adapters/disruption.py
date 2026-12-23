"""Production losses after a sector is disrupted, with inventories (BoARIO)."""

import io
from contextlib import redirect_stdout
from .validation import integer, number, record, require_runtime

FRAMEWORK = ("boario", "0.7.5", "GPL-3.0-or-later")
REGIONS, SECTORS = ("home", "abroad"), ("goods", "services")
# Annual inter-industry sales and final demand; rows sell to columns.
FLOWS = ((20, 10, 5, 5), (10, 20, 2, 3), (8, 4, 15, 10), (2, 3, 8, 20))
FINAL = ((60, 20), (70, 5), (10, 60), (5, 70))


def run_disruption(
    region="home",
    sector="goods",
    capacity_loss=0.3,
    duration_days=10,
    recovery_days=30,
    inventory_days=90,
    horizon_days=180,
):
    """Remove production capacity from one sector for a period, then recover it."""
    if region not in REGIONS or sector not in SECTORS:
        raise ValueError(f"region must be in {REGIONS} and sector in {SECTORS}")
    loss = number("capacity_loss", capacity_loss, 0, 0.99)
    duration = integer("duration_days", duration_days, 1, 365)
    recovery = integer("recovery_days", recovery_days, 1, 365)
    inventory = integer("inventory_days", inventory_days, 2, 365)
    horizon = integer("horizon_days", horizon_days, 30, 1095)
    require_runtime("boario", FRAMEWORK[1], "disruption")
    import pandas
    import pymrio
    from boario import event
    from boario.extended_models import ARIOPsiModel
    from boario.simulation import Simulation

    industries = pandas.MultiIndex.from_product(
        [REGIONS, SECTORS], names=["region", "sector"]
    )
    buyers = pandas.MultiIndex.from_product(
        [REGIONS, ["final"]], names=["region", "category"]
    )
    with redirect_stdout(io.StringIO()):
        table = pymrio.IOSystem(
            Z=pandas.DataFrame(FLOWS, industries, industries, dtype=float),
            Y=pandas.DataFrame(FINAL, industries, buyers, dtype=float),
        ).calc_all()
        simulation = Simulation(
            ARIOPsiModel(table, main_inv_dur=inventory),
            n_temporal_units_to_sim=horizon,
        )
        if loss:
            impact = pandas.Series(
                [loss],
                index=pandas.MultiIndex.from_tuples(
                    [(region, sector)], names=["region", "sector"]
                ),
            )
            simulation.add_event(
                event.from_series(
                    impact,
                    event_type="arbitrary",
                    occurrence=1,
                    duration=duration,
                    recovery_tau=recovery,
                )
            )
        simulation.loop()
    output = simulation.production_realised
    normal = table.x["indout"] / 365
    change = (output - normal).sum()
    return record(
        "disruption",
        FRAMEWORK,
        {
            "region": region,
            "sector": sector,
            "capacity_loss": loss,
            "duration_days": duration,
            "recovery_days": recovery,
            "inventory_days": inventory,
            "horizon_days": horizon,
        },
        {
            "output_change": {f"{r}/{s}": float(change[(r, s)]) for r, s in industries},
            "lowest_output_share": {
                f"{r}/{s}": float((output[(r, s)] / normal[(r, s)]).min())
                for r, s in industries
            },
            "unmet_final_demand": float(simulation.final_demand_unmet.sum().sum()),
        },
        [
            "An invented two-region, two-sector table; amounts are in its units.",
            "Prices do not respond; buyers can only switch supplying region.",
        ],
    )

"""Serial multi-echelon base-stock simulation (Stockpyl)."""

from .validation import integer, integers, number, record, require_runtime

FRAMEWORK = ("stockpyl", "1.0.2", "MIT")


def run_inventory(
    seed=0,
    periods=100,
    demand_mean=10,
    base_stock_levels=None,
    lead_times=None,
    holding_costs=None,
    stockout_cost=30,
):
    """Lists run downstream to upstream; stage 1 faces Poisson customer demand."""
    seed = integer("seed", seed, 0, 2**32 - 1)
    periods = integer("periods", periods, 1, 5000)
    demand_mean = number("demand_mean", demand_mean, 0, 1e6)
    stockout_cost = number("stockout_cost", stockout_cost, 0, 1e9)
    levels = integers("base_stock_levels", base_stock_levels or [25, 12, 12], 0, 10**9)
    count = integer("stages", len(levels), 1, 20)
    lead_times = integers("lead_times", lead_times or [1] * count, 0, 365, count)
    holding_costs = integers(
        "holding_costs", holding_costs or list(range(count, 0, -1)), 0, 10**9, count
    )
    require_runtime("stockpyl", FRAMEWORK[1], "inventory")
    from stockpyl.sim import simulation
    from stockpyl.supply_chain_network import serial_system

    stages = list(range(1, count + 1))
    upstream = [None] * (count - 1)
    network = serial_system(
        count,
        node_order_in_system=stages[::-1],
        node_order_in_lists=stages,
        local_holding_cost=holding_costs,
        stockout_cost=[stockout_cost] + [0] * (count - 1),
        demand_type="P",
        mean=[demand_mean, *upstream],
        shipment_lead_time=lead_times,
        policy_type="BS",
        base_stock_level=levels,
    )
    cost = simulation(network, periods, rand_seed=seed, progress_bar=False)
    final = network.get_node_from_index(1).state_vars[periods - 1]
    # Stockpyl keys these totals by product; this network carries a single one.
    demand = float(sum(final.demand_cumul.values()))
    met = float(sum(final.demand_met_from_stock_cumul.values()))
    return record(
        "inventory",
        FRAMEWORK,
        {
            "seed": seed,
            "periods": periods,
            "demand_mean": demand_mean,
            "base_stock_levels": levels,
            "lead_times": lead_times,
            "holding_costs": holding_costs,
            "stockout_cost": stockout_cost,
        },
        {
            "total_cost": float(cost),
            "demand": demand,
            "met_from_stock": met,
            "fill_rate": met / demand if demand else None,
        },
        [
            "Independent Poisson demand each period; unmet demand is backordered.",
            "Local base-stock policy at every stage, with no capacity limit.",
        ],
    )

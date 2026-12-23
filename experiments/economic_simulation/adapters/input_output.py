"""Leontief propagation of a final-demand change (Pymrio)."""

from .validation import number, record, require_runtime

FRAMEWORK = ("pymrio", "0.8.0", "LGPL-3.0")


def run_input_output(sectors=None, flows=None, final_demand=None, demand_change=None):
    """``flows[i][j]`` is what sector i sells to j; changes are fractions of demand."""
    if sectors is None and flows is None and final_demand is None:
        sectors, final_demand = ["goods", "services"], [350, 1700]
        flows = [[150, 500], [200, 100]]
        demand_change = demand_change or {"goods": -0.1}
    if not isinstance(sectors, list) or not 1 <= len(sectors) <= 1000:
        raise ValueError("sectors must be a list of 1 to 1000 names")
    size = len(sectors)
    if len(set(sectors)) != size:
        raise ValueError("sectors must be distinct")
    if not isinstance(flows, list) or not isinstance(final_demand, list):
        raise ValueError("flows and final_demand must be lists")
    if [len(r) for r in flows] != [size] * size or len(final_demand) != size:
        raise ValueError("flows must be square and match sectors and final_demand")
    if not isinstance(demand_change, dict) or not demand_change.keys() <= set(sectors):
        raise ValueError("demand_change must map known sectors to fractions")
    flows = [[number("flows", v, 0, 1e15) for v in row] for row in flows]
    demand = [number("final_demand", v, -1e15, 1e15) for v in final_demand]
    shock = [
        demand[i] * number("demand_change", demand_change.get(name, 0), -1, 10)
        for i, name in enumerate(sectors)
    ]
    require_runtime("pymrio", FRAMEWORK[1], "input-output")
    import pandas
    from pymrio import calc_A, calc_L, calc_x

    table = pandas.DataFrame(flows, index=sectors, columns=sectors)
    output = calc_x(table, pandas.DataFrame({"final": demand}, index=sectors))
    if not (output > 0).all(axis=None):
        raise ValueError("every sector needs positive gross output")
    inverse = calc_L(calc_A(table, output))
    change = inverse.to_numpy() @ shock
    before = output.to_numpy().ravel()
    return record(
        "input_output",
        FRAMEWORK,
        {
            "sectors": sectors,
            "flows": flows,
            "final_demand": demand,
            "demand_change": demand_change,
        },
        {
            "output_before": dict(zip(sectors, before.tolist())),
            "output_change": dict(zip(sectors, change.tolist())),
            "direct_change": sum(shock),
            "total_change": float(change.sum()),
        },
        [
            "Fixed input coefficients: no substitution, price response or capacity limit.",
            "Demand-side propagation only; it does not model a supply interruption.",
        ],
    )

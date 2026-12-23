"""Pooled annual dues: shared modules, replacement reserve, interest-free loans."""

from dataclasses import dataclass


def next_membership(members, renewal, recruitment, rng):
    """Renewals are individual; recruitment is a share of the prior membership."""
    stayed = sum(rng.random() < renewal for _ in range(members))
    return stayed + round(members * recruitment)


@dataclass(frozen=True)
class CapitalPool:
    years: int = 5
    members: int = 1_000
    dues: float = 250
    renewal: float = 0.95
    recruitment: float = 0.08
    module_cost: float = 50_000
    module_life: int = 7
    modules_per_year: int = 1
    module_uses: int = 1_200
    use_cost: float = 40
    utilization: float = 1.0
    cost_recovery: float = 1.0
    loan: float = 5_000
    loan_demand: float = 0.0425
    loan_default: float = 0.02
    liquidity_floor: float = 0.25
    redemption: float = 0.0


def simulate_capital_pool(params: CapitalPool, rng):
    """Year order: dues, loan repayments, services, floor, module, loans."""
    members, cash, reserve = params.members, 0.0, 0.0
    modules, young, old = 0, 0, 0  # Loans owing two and one instalments.
    totals = dict.fromkeys(("dues", "capex", "lent", "repaid", "defaulted"), 0.0)
    totals |= {"operating": 0.0, "redeemed": 0.0}
    half = params.loan / 2
    depreciation = params.module_cost / params.module_life
    for year in range(params.years):
        if year:
            members = next_membership(members, params.renewal, params.recruitment, rng)
        dues = members * params.dues
        # Half the lifetime default risk falls on each instalment.
        paying_young, paying_old = (
            sum(rng.random() >= params.loan_default / 2 for _ in range(count))
            for count in (young, old)
        )
        repaid = (paying_young + paying_old) * half
        defaulted = (young - paying_young) * params.loan + (old - paying_old) * half
        old = paying_young
        cash += dues + repaid
        floor = params.liquidity_floor * dues
        for _ in range(params.modules_per_year):
            if cash - reserve - params.module_cost >= floor:
                cash -= params.module_cost
                totals["capex"] += params.module_cost
                modules += 1
        # Invoices recover running cost and depreciation; depreciation is reserved.
        uses = modules * params.module_uses * params.utilization
        cost = modules * (params.module_uses * params.use_cost + depreciation)
        tariff = params.use_cost + depreciation / params.module_uses
        operating = uses * tariff * params.cost_recovery - (
            cost - modules * depreciation
        )
        # Unused capacity saves half its running cost.
        operating += (
            modules
            * params.module_uses
            * (1 - params.utilization)
            * params.use_cost
            / 2
        )
        cash += operating
        reserve += min(max(operating, 0), modules * depreciation)
        available = max(0.0, cash - reserve - floor)
        young = min(round(members * params.loan_demand), int(available // params.loan))
        cash -= young * params.loan
        totals["lent"] += young * params.loan
        totals["dues"] += dues
        totals["repaid"] += repaid
        totals["defaulted"] += defaulted
        totals["operating"] += operating
    totals["redeemed"] = params.redemption * max(0.0, cash - reserve)
    cash -= totals["redeemed"]
    return totals | {
        "members": members,
        "modules": modules,
        "cash": cash,
        "reserve": reserve,
        "unrestricted_cash": cash - reserve,
        "loans_outstanding": young * params.loan + old * half,
    }

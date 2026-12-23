"""Cooperative and trade models: exact examples, conservation and published means."""

import json
import math
import random
import unittest
from dataclasses import replace
from fractions import Fraction

from experiments.economic_simulation.cooperative import MODELS, run_cooperative
from experiments.economic_simulation.cooperative.capital_pool import (
    CapitalPool,
    simulate_capital_pool,
)
from experiments.economic_simulation.cooperative.network import (
    Network,
    break_even_members,
    network_net,
    simulate_network,
)
from experiments.economic_simulation.cooperative.shared_assets import (
    SharedAssets,
    buy_units,
    simulate_shared_assets,
)
from experiments.economic_simulation.scenario import ScenarioError
from experiments.economic_simulation.trade import simulate_trade

ANNUAL = MODELS["annual_cooperative"][2]


class NetworkTests(unittest.TestCase):
    def test_published_break_even_membership(self):
        self.assertEqual(break_even_members(ANNUAL["low_demand"]), 77)
        self.assertEqual(break_even_members(ANNUAL["baseline"]), 101)

    def test_accounting_reproduces_published_net_from_published_orders(self):
        # Orders are kept sales; fulfilled orders follow from the 5.5% return rate.
        published = {
            "eight_members": (136, -18_395),
            "low_demand": (208, 8_957),
            "baseline": (1_252, -6_285),
            "cost_recovery": (1_317, 2_351),
            "subsidy": (1_303, -32_787),
            "paid_acquisition": (1_252, -31_442),
        }
        for name, (kept, net) in published.items():
            with self.subTest(scenario=name):
                modelled = network_net(ANNUAL[name], kept / 0.945, kept)
                self.assertAlmostEqual(modelled, net, delta=30)

    def test_no_wants_cost_only_the_fixed_expense(self):
        # One request nobody can answer.
        result = simulate_network(Network(wants=1, offer_rate=0), random.Random(0))
        self.assertEqual((result["kept_sales"], result["net"]), (0, -4_503))

    def test_certain_merchants_sell_until_capacity_is_spent(self):
        params = Network(
            wants=50,
            merchants=1,
            offer_rate=1e9,
            quote_capacity=20,
            accept_rate=1,
            fulfillment=1,
            return_rate=0,
        )
        result = simulate_network(params, random.Random(1))
        self.assertEqual((result["match_rate"], result["kept_sales"]), (0.4, 20))


class CapitalPoolTests(unittest.TestCase):
    def test_cash_and_loans_are_conserved_in_every_scenario(self):
        for name, params in MODELS["capital_pool"][2].items():
            for seed in range(5):
                with self.subTest(scenario=name, seed=seed):
                    r = simulate_capital_pool(params, random.Random(seed))
                    sources = r["dues"] + r["repaid"] + r["operating"]
                    uses = r["capex"] + r["lent"] + r["redeemed"]
                    self.assertAlmostEqual(r["cash"], sources - uses, places=4)
                    self.assertAlmostEqual(
                        r["loans_outstanding"],
                        r["lent"] - r["repaid"] - r["defaulted"],
                        places=4,
                    )

    def test_dues_follow_certain_membership_growth(self):
        params = CapitalPool(renewal=1, recruitment=0.1, loan_demand=0)
        result = simulate_capital_pool(params, random.Random(0))
        members = [1000, 1100, 1210, 1331, 1464]
        self.assertEqual(result["dues"], 250 * sum(members))

    def test_full_cost_recovery_reserves_exactly_the_depreciation(self):
        result = simulate_capital_pool(CapitalPool(), random.Random(0))
        # Five modules, bought one a year, each with a seven-year life.
        self.assertAlmostEqual(result["reserve"], 50_000 / 7 * (1 + 2 + 3 + 4 + 5))
        self.assertAlmostEqual(result["operating"], result["reserve"])

    def test_redemption_never_touches_the_replacement_reserve(self):
        params = CapitalPool(redemption=1.0)
        result = simulate_capital_pool(params, random.Random(0))
        self.assertAlmostEqual(result["cash"], result["reserve"], places=4)


class SharedAssetTests(unittest.TestCase):
    SHARES = {
        "cooperative": Fraction(60, 100),
        "direct": Fraction(20, 100),
        "producer": Fraction(20, 100),
    }

    def test_published_worked_example_is_exact(self):
        # A $90,000 appraisal and a $10,000 purchase at that appraisal.
        shares, paid = buy_units(self.SHARES, Fraction(90_000), Fraction(10_000))
        self.assertEqual(
            shares,
            {
                "cooperative": Fraction(31, 60),
                "direct": Fraction(31, 180),
                "producer": Fraction(14, 45),
            },
        )
        self.assertEqual(paid, {"cooperative": 7_500, "direct": 2_500})
        # $12,000 of profit, the sale proceeds and the remaining stake.
        pooled = 12_000 + paid["cooperative"] + shares["cooperative"] * 90_000
        self.assertEqual(pooled, 66_000)

    def test_buyouts_move_units_and_never_create_them(self):
        rng = random.Random(3)
        for _ in range(500):
            a, b = sorted(Fraction(rng.randrange(101), 100) for _ in range(2))
            shares = {"cooperative": a, "direct": b - a, "producer": 1 - b}
            value = Fraction(rng.randrange(0, 100_000))
            new, paid = buy_units(shares, value, Fraction(rng.randrange(0, 100_000)))
            self.assertEqual(sum(new.values()), 1)
            self.assertTrue(all(share >= 0 for share in new.values()))
            # Each investor's cash plus remaining stake is unchanged.
            for name, cash in paid.items():
                self.assertEqual(cash + new[name] * value, shares[name] * value)

    def test_certain_loss_free_world_preserves_contributions(self):
        params = SharedAssets(
            profit_mean=0,
            profit_common_sd=0,
            profit_project_sd=0,
            wear_mean=0,
            wear_sd=0,
        )
        result = simulate_shared_assets(params, random.Random(0))
        self.assertGreater(result["projects"], 0)
        self.assertAlmostEqual(result["gain"], 0, places=4)

    def test_profit_without_buyouts_or_wear_has_a_closed_form(self):
        params = SharedAssets(
            years=2,
            renewal=1,
            recruitment=0,
            profit_mean=0.1,
            profit_common_sd=0,
            profit_project_sd=0,
            wear_mean=0,
            wear_sd=0,
            buyout=0,
        )
        result = simulate_shared_assets(params, random.Random(0))
        first_year = int(0.29 * 250_000 // 32_500)
        self.assertAlmostEqual(result["gain"], first_year * 0.65 * 5_000)


class EnsembleTests(unittest.TestCase):
    def test_rebuilt_means_stay_near_published_means(self):
        # Relative tolerances; shares are compared in absolute terms.
        cases = {
            "capital_pool": (["baseline"], 40, 0.12, 0),
            "shared_assets": (["baseline", "recession"], 200, 0.20, 0.03),
            "platform": (
                ["baseline", "four_merchants", "sixteen_merchants"],
                300,
                0.08,
                0.03,
            ),
        }
        for model, (names, replicates, relative, absolute) in cases.items():
            result = run_cooperative(model, names, replicates)
            for name, scenario in result["scenarios"].items():
                for metric, row in scenario["published_comparison"].items():
                    with self.subTest(model=model, scenario=name, metric=metric):
                        size = abs(row["published"])
                        allowed = absolute if size <= 1 else relative * size
                        self.assertLessEqual(abs(row["difference"]), allowed)

    def test_every_model_runs_reproducibly_and_as_json(self):
        for model, (_, _, scenarios) in MODELS.items():
            with self.subTest(model=model):
                first = run_cooperative(model, replicates=2, seed=9)
                self.assertEqual(first, run_cooperative(model, replicates=2, seed=9))
                self.assertEqual(list(first["scenarios"]), list(scenarios))
                self.assertFalse(first["empirically_calibrated"])
                json.dumps(first, allow_nan=False)

    def test_unknown_or_excessive_requests_fail(self):
        for arguments in (
            ("missing",),
            ("platform", ["missing"]),
            ("platform", []),
            ("platform", None, 0),
            ("platform", None, 1001),
            ("platform", None, 1, -1),
        ):
            with self.subTest(arguments=arguments), self.assertRaises(ScenarioError):
                run_cooperative(*arguments)

    def test_heavier_defaults_and_wear_leave_less(self):
        def mean(model, params, metric):
            runs = [
                MODELS[model][0](params, random.Random(seed))[metric]
                for seed in range(20)
            ]
            return math.fsum(runs)

        pool, assets = CapitalPool(), SharedAssets()
        self.assertLess(
            mean("capital_pool", replace(pool, loan_default=0.3), "cash"),
            mean("capital_pool", pool, "cash"),
        )
        self.assertLess(
            mean("shared_assets", replace(assets, wear_mean=0.2), "nav"),
            mean("shared_assets", assets, "nav"),
        )


class TradeTests(unittest.TestCase):
    def totals(self, result, side, when):
        sums = {}
        for row in result["trade"]:
            sums[row[side]] = sums.get(row[side], 0) + row[when]
        return sums

    def test_two_place_result_satisfies_the_gravity_ratio(self):
        # Exact Armington implication: the double ratio moves by cost^(1 - elasticity).
        result = simulate_trade(cost_increase=0.2, elasticity=4)
        change = {
            (r["exporter"], r["importer"]): r["after"] / r["before"]
            for r in result["trade"]
        }
        ratio = change["A", "B"] * change["C", "C"]
        ratio /= change["A", "C"] * change["C", "B"]
        self.assertAlmostEqual(ratio, 1.2**-3, places=8)

    def test_markets_clear_and_the_directly_affected_places_lose(self):
        result = simulate_trade()
        sold = self.totals(result, "exporter", "after")
        bought = self.totals(result, "importer", "after")
        for place in "ABC":
            self.assertAlmostEqual(sold[place], bought[place], places=5)
        self.assertAlmostEqual(sum(sold.values()), 3000, places=6)
        self.assertLess(result["real_income_change"]["A"], 0)
        self.assertLess(result["real_income_change"]["B"], 0)

    def test_no_change_returns_the_base_period_with_imbalances(self):
        flows = [
            {"exporter": e, "importer": i, "value": v}
            for (e, i), v in {
                ("x", "x"): 50,
                ("x", "y"): 30,
                ("y", "x"): 10,
                ("y", "y"): 70,
            }.items()
        ]
        result = simulate_trade(flows, "x", "y", 0)
        for row in result["trade"]:
            self.assertAlmostEqual(row["before"], row["after"], places=7)

    def test_incomplete_or_circular_requests_fail(self):
        for arguments in (
            {"exporter": "A", "importer": "A"},
            {"flows": [{"exporter": "A", "importer": "B", "value": 1}]},
            {"elasticity": 1},
        ):
            with self.subTest(arguments=arguments), self.assertRaises(ValueError):
                simulate_trade(**arguments)


if __name__ == "__main__":
    unittest.main()

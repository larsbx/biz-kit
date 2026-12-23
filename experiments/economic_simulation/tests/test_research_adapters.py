"""Results of the optional research adapters against independently known answers."""

import importlib.metadata
import io
import json
import random
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

from experiments.economic_simulation.adapters import (
    ADAPTERS,
    AdapterDependencyError,
    sensitivity,
)
from experiments.economic_simulation.adapters.crops import run_crops
from experiments.economic_simulation.adapters.dispatch import run_dispatch
from experiments.economic_simulation.adapters.disruption import run_disruption
from experiments.economic_simulation.adapters.energy import run_energy
from experiments.economic_simulation.adapters.games import run_games
from experiments.economic_simulation.adapters.household import run_household
from experiments.economic_simulation.adapters.input_output import run_input_output
from experiments.economic_simulation.adapters.inventory import run_inventory
from experiments.economic_simulation.adapters.macro import run_macro
from experiments.economic_simulation.adapters.monetary import run_monetary
from experiments.economic_simulation.adapters.routing import run_routing
from experiments.economic_simulation.adapters.sensitivity import run_sensitivity
from experiments.economic_simulation.adapters.setoff import run_setoff
from experiments.economic_simulation.adapters.stock_flow import run_stock_flow
from experiments.economic_simulation.adapters.traffic import run_traffic
from experiments.economic_simulation.cli import main
from experiments.economic_simulation.generator import generate_market

NEW = {k: v for k, v in ADAPTERS.items() if k not in ("mesa", "negmas")}


def needs(name):
    try:
        importlib.metadata.version(ADAPTERS[name][1])
    except importlib.metadata.PackageNotFoundError:
        return unittest.skip(f"Install the {ADAPTERS[name][2]} or research extra")
    return lambda test: test


class CommandTests(unittest.TestCase):
    def test_flags_and_params_combine_but_never_override_each_other(self):
        received = []
        fake = {"mesa": (lambda seed=0, steps=1: received.append((seed, steps)),) * 3}
        with tempfile.TemporaryDirectory() as folder, patch.dict(ADAPTERS, fake):
            path = Path(folder, "params.json")
            path.write_text('{"steps": 5}')
            command = ["adapter", "mesa", "--params", str(path)]
            with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
                self.assertEqual(main([*command, "--seed", "3"]), 0)
                self.assertNotEqual(main([*command, "--steps", "2"]), 0)
                self.assertNotEqual(main([*command, "--agents", "2"]), 0)
        self.assertEqual(received, [(3, 5)])


class EnergyTests(unittest.TestCase):
    @needs("energy")
    def test_line_limit_sets_dispatch_price_and_cost(self):
        result = run_energy()["result"]
        # The 40-unit line fills first; the local plant then sets the price.
        self.assertEqual(result["generation"]["hydro"], [30, 40, 40])
        self.assertEqual(result["generation"]["gas"], [0, 20, 50])
        self.assertEqual(result["price"], [20, 80, 80])
        self.assertAlmostEqual(result["generation_cost"], 110 * 20 + 70 * 80)

    @needs("energy")
    def test_shortage_is_reported_as_unserved_demand(self):
        result = run_energy(demand=[200])["result"]
        self.assertAlmostEqual(result["unserved"][0], 60)

    def test_duplicate_generators_fail_before_import(self):
        plant = {"id": "x", "area": "a", "capacity": 1, "cost": 1}
        with self.assertRaises(ValueError):
            run_energy([plant, plant])


class TrafficTests(unittest.TestCase):
    @needs("traffic")
    def test_free_road_has_no_delay(self):
        result = run_traffic()["result"]
        self.assertEqual(result["vehicles"], result["completed"])
        self.assertAlmostEqual(result["average_travel_seconds"], 500, delta=5)

    @needs("traffic")
    def test_bottleneck_delay_matches_a_deterministic_queue(self):
        # One lane at 20 m/s passes 0.8 vehicles a second; one a second arrives for
        # 1,800 s, so delay rises from zero to 1800 / 0.8 - 1800 = 450 s.
        result = run_traffic(vehicles_per_hour=3600)["result"]
        self.assertEqual(result["vehicles"], result["completed"])
        self.assertAlmostEqual(result["average_delay_seconds"], 225, delta=15)


class DisruptionTests(unittest.TestCase):
    @needs("disruption")
    def test_no_loss_changes_nothing(self):
        result = run_disruption(capacity_loss=0, horizon_days=30)["result"]
        for change in result["output_change"].values():
            self.assertAlmostEqual(change, 0, places=6)

    @needs("disruption")
    def test_loss_hits_its_sector_and_larger_losses_cost_more(self):
        mild, severe = (
            run_disruption(capacity_loss=loss, horizon_days=90)["result"]
            for loss in (0.3, 0.6)
        )
        self.assertAlmostEqual(mild["lowest_output_share"]["home/goods"], 0.7)
        self.assertAlmostEqual(severe["lowest_output_share"]["home/goods"], 0.4)
        self.assertLess(
            severe["output_change"]["home/goods"], mild["output_change"]["home/goods"]
        )
        self.assertGreater(severe["unmet_final_demand"], mild["unmet_final_demand"])


class GameTests(unittest.TestCase):
    @needs("games")
    def test_one_off_free_riding_is_the_only_equilibrium(self):
        result = run_games()["result"]
        self.assertEqual([e["payoffs"] for e in result["equilibria"]], [[1, 1]])
        self.assertEqual(result["best_joint_payoff"], 6)

    @needs("games")
    def test_matching_pennies_mixes_evenly(self):
        (only,) = run_games([[1, -1], [-1, 1]], [[-1, 1], [1, -1]])["result"][
            "equilibria"
        ]
        self.assertEqual((only["row"], only["column"]), ([0.5, 0.5], [0.5, 0.5]))

    def test_mismatched_payoffs_fail_before_import(self):
        with self.assertRaises(ValueError):
            run_games([[1, 2]], [[1], [2]])


class MonetaryTests(unittest.TestCase):
    @needs("monetary")
    def test_response_matches_the_textbook_closed_form(self):
        b, s, k, fp, fy, r = 0.98, 2.0, 0.2, 1.7, 0.3, 0.6
        result = run_monetary(
            persistence=r,
            discount=b,
            risk_aversion=s,
            price_slope=k,
            inflation_response=fp,
            output_response=fy,
            periods=6,
        )["result"]
        scale = 1 / ((1 - b * r) * (s * (1 - r) + fy) + k * (fp - r))
        for period in range(6):
            decay = r**period
            self.assertAlmostEqual(
                result["output_gap"][period], -(1 - b * r) * scale * decay
            )
            self.assertAlmostEqual(result["inflation"][period], -k * scale * decay)

    def test_indeterminate_policy_is_rejected_before_import(self):
        with self.assertRaises(ValueError):
            run_monetary(inflation_response=0.5, output_response=0)


class HouseholdTests(unittest.TestCase):
    @needs("household")
    def test_long_run_spending_equals_income_at_zero_return(self):
        result = run_household(households=2000, periods=200)["result"]
        # With no return on savings, stationary spending equals mean income of one.
        self.assertAlmostEqual(result["mean_spending"], 1, delta=0.02)

    @needs("household")
    def test_risk_raises_saving_and_nobody_spends_more_than_they_hold(self):
        calm, risky = (
            run_household(income_risk=risk)["result"] for risk in (0.05, 0.4)
        )
        self.assertGreater(risky["mean_savings"], calm["mean_savings"])
        for cash, spent in risky["spending_rule"].items():
            self.assertLessEqual(spent, float(cash))


class CropTests(unittest.TestCase):
    @needs("crops")
    def test_yield_rises_with_water(self):
        def grow(**options):
            return run_crops(**options)["result"]

        dry, rainfed = grow(rain_mm_per_day=0.0), grow()
        irrigated = grow(irrigation_trigger=70)
        grown = [r["dry_yield_tonnes_per_hectare"] for r in (dry, rainfed, irrigated)]
        self.assertEqual(grown, sorted(grown))
        self.assertGreater(grown[2], grown[0] + 1)
        self.assertEqual(rainfed["irrigation_mm"], 0)
        self.assertGreater(irrigated["irrigation_mm"], 0)


class BoundaryTests(unittest.TestCase):
    def test_malformed_inputs_fail_before_the_runtime_loads(self):
        debt = {"debtor": "a", "creditor": "b", "amount": 1}
        stop = {"id": "s", "x": 0, "y": 0, "demand": 1}
        cases = [
            (run_setoff, {"obligations": []}),
            (run_setoff, {"obligations": [debt | {"creditor": "a"}]}),
            (run_setoff, {"obligations": [debt | {"amount": 1.5}]}),
            (run_setoff, {"obligations": [debt | {"extra": 1}]}),
            (run_dispatch, {"vehicles": 0}),
            (run_dispatch, {"jobs": [{"id": "a", "ready_at": -1, "duration": 1}]}),
            (run_routing, {"depot": [0]}),
            (run_routing, {"stops": [stop | {"x": 0.5}]}),
            (run_inventory, {"lead_times": [1]}),
            (run_inventory, {"demand_mean": float("nan")}),
            (run_macro, {"periods": 0}),
            (run_stock_flow, {"tax_rate": 0}),
            (run_sensitivity, {"metric": "unknown"}),
            (run_sensitivity, {"trajectories": 100, "seeds": list(range(50))}),
            (run_input_output, {"sectors": ["a"], "flows": [[1, 2]]}),
            (
                run_input_output,
                {
                    "sectors": ["a"],
                    "flows": [[1]],
                    "final_demand": [1],
                    "demand_change": {"b": 1},
                },
            ),
        ]
        loaded = AssertionError("runtime loaded")
        with patch("importlib.metadata.version", side_effect=loaded):
            for function, parameters in cases:
                with self.subTest(function=function.__name__, parameters=parameters):
                    with self.assertRaises(ValueError):
                        function(**parameters)

    def test_absent_or_unreviewed_runtime_names_its_extra(self):
        missing = importlib.metadata.PackageNotFoundError
        for name, (function, _, extra) in NEW.items():
            for effect in ({"side_effect": missing}, {"return_value": "999"}):
                with self.subTest(adapter=name, effect=effect):
                    with patch("importlib.metadata.version", **effect):
                        with self.assertRaisesRegex(
                            AdapterDependencyError, f"--extra {extra}"
                        ):
                            function()


class RepeatabilityTests(unittest.TestCase):
    def test_defaults_repeat_and_serialize_as_finite_json(self):
        for name, (function, distribution, _) in NEW.items():
            with self.subTest(adapter=name):
                try:
                    importlib.metadata.version(distribution)
                except importlib.metadata.PackageNotFoundError:
                    self.skipTest(f"{distribution} is not installed")
                first = function()
                random.random()
                self.assertEqual(first, function())
                self.assertEqual(first, json.loads(json.dumps(first, allow_nan=False)))
                self.assertFalse(first["evidence_boundary"]["empirically_calibrated"])


@needs("setoff")
class SetoffTests(unittest.TestCase):
    def test_ring_clears_and_chain_does_not(self):
        ring = [
            {"debtor": d, "creditor": c, "amount": 50} for d, c in ("ab", "bc", "ca")
        ]
        self.assertEqual(run_setoff(ring)["result"]["gross_after"], 0)
        self.assertEqual(run_setoff(ring[:2])["result"]["gross_after"], 100)

    def test_random_networks_keep_net_positions_and_leave_no_cycle(self):
        import networkx

        generator = random.Random(7)
        for _ in range(40):
            debts = [
                {"debtor": d, "creditor": c, "amount": generator.randint(1, 99)}
                for d, c in (generator.sample("abcdefg", 2) for _ in range(18))
            ]
            result = run_setoff(debts)["result"]
            self.assertEqual(
                result["net_positions_before"], result["net_positions_after"]
            )
            for pair in result["pairs"]:
                self.assertTrue(0 <= pair["set_off"] <= pair["before"])
            # A remaining cycle could still be reduced, so the total was not maximal.
            left = [(p["debtor"], p["creditor"]) for p in result["pairs"] if p["after"]]
            self.assertTrue(networkx.is_directed_acyclic_graph(networkx.DiGraph(left)))

    def test_overlapping_cycles_choose_the_larger_total(self):
        # Edge a-b can serve the two-party or the four-party cycle, not both.
        debts = [
            {"debtor": d, "creditor": c, "amount": 10}
            for d, c in ("ab", "ba", "bc", "cd", "da")
        ]
        self.assertEqual(run_setoff(debts)["result"]["gross_after"], 10)


@needs("dispatch")
class DispatchTests(unittest.TestCase):
    def test_queue_matches_hand_calculation_and_capacity_removes_waiting(self):
        one = run_dispatch()["result"]
        self.assertEqual([job["wait"] for job in one["jobs"]], [0, 50, 75])
        self.assertEqual((one["makespan"], one["utilization"]), (135, 1.0))
        self.assertEqual(run_dispatch(vehicles=3)["result"]["mean_wait"], 0)


@needs("routing")
class RoutingTests(unittest.TestCase):
    def test_known_optimum_serves_every_stop_within_capacity(self):
        result = run_routing()["result"]
        self.assertEqual(result["distance"], 800)
        self.assertEqual(
            sorted(stop for route in result["routes"] for stop in route),
            ["north", "north-far", "south", "south-far"],
        )

    def test_insufficient_capacity_is_reported_not_hidden(self):
        result = run_routing(vehicles=1, capacity=10)["result"]
        self.assertEqual(result, {"feasible": False, "distance": None, "routes": []})


@needs("inventory")
class InventoryTests(unittest.TestCase):
    def test_more_stock_never_lowers_the_fill_rate(self):
        rates = [
            run_inventory(base_stock_levels=[level, 12, 12])["result"]["fill_rate"]
            for level in (0, 15, 25, 60)
        ]
        self.assertEqual(rates, sorted(rates))
        self.assertEqual(rates[0], 0)
        self.assertLessEqual(rates[-1], 1)

    def test_no_demand_has_no_fill_rate(self):
        self.assertIsNone(run_inventory(demand_mean=0)["result"]["fill_rate"])


@needs("input_output")
class InputOutputTests(unittest.TestCase):
    def test_two_sector_inverse_matches_exact_arithmetic(self):
        # A = [[.15, .25], [.2, .05]]; det(I - A) = .7575.
        change = run_input_output()["result"]["output_change"]
        self.assertAlmostEqual(change["goods"], -35 * 0.95 / 0.7575)
        self.assertAlmostEqual(change["services"], -35 * 0.2 / 0.7575)


@needs("stock_flow")
class StockFlowTests(unittest.TestCase):
    def test_accounts_balance_every_period_and_reach_the_analytic_steady_state(self):
        result = run_stock_flow(periods=150)["result"]
        wealth = 0
        for period in result["path"]:
            self.assertAlmostEqual(period["H"] - wealth, 20 - period["T"], places=8)
            wealth = period["H"]
        self.assertEqual(result["steady_state_income"], 100)
        self.assertAlmostEqual(result["path"][-1]["Y"], 100, places=6)
        # The gap to the steady state closes by 1 - a2 + (1 - a1)(1 - t)a2 / (1 - a1(1 - t)).
        gaps = [100 - period["Y"] for period in result["path"][:20]]
        for previous, current in zip(gaps, gaps[1:]):
            self.assertAlmostEqual(current / previous, 0.6 + 0.128 / 0.52, places=6)


@needs("macro")
class MacroTests(unittest.TestCase):
    def test_series_cover_every_period_and_totals_agree(self):
        result = run_macro(periods=12)["result"]
        self.assertTrue(all(len(v) == 12 for v in result["series"].values()))
        self.assertEqual(
            result["firm_bankruptcies"], sum(result["series"]["n_firm_bankruptcies"])
        )


@needs("sensitivity")
class SensitivityTests(unittest.TestCase):
    def test_failures_move_quotes_only_by_releasing_scarce_stock(self):
        def effects():
            ranking = run_sensitivity("quote_rate_7d")["result"]["ranking"]
            return {row["factor"]: row for row in ranking}

        def ample_market(**options):
            market = generate_market(**options)
            for offer in market["offers"]:
                offer["quantity"] = 1000
            return market

        scarce = effects()
        with patch.object(sensitivity, "generate_market", ample_market):
            ample = effects()
        self.assertLess(scarce["fulfillment_probability"]["mean_effect"], 0)
        self.assertEqual(ample["fulfillment_probability"]["mean_absolute_effect"], 0)
        self.assertGreater(ample["response_probability"]["mean_effect"], 0)

    def test_reliability_raises_and_delay_lowers_fulfillment(self):
        effects = {
            row["factor"]: row["mean_effect"]
            for row in run_sensitivity()["result"]["ranking"]
        }
        self.assertGreater(effects["fulfillment_probability"], 0)
        self.assertLess(effects["delivery_hours"], 0)


if __name__ == "__main__":
    unittest.main()

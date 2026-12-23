"""JSON command-line boundary for scripts and a future experiment interface."""

import argparse
import importlib.metadata
import inspect
import json
import sys
from pathlib import Path
from .adapters import ADAPTERS
from .bridges import BRIDGES
from .catalog import (
    KINDS,
    LICENSE_CLASSES,
    STATUSES,
    coverage,
    find,
    load_catalog,
    select,
)
from .comparison import compare
from .cooperative import MODELS, run_cooperative
from .datasets import fetch, preview
from .engine import SimulationLimitError, simulate
from .generator import generate_market
from .matching import MatchingBudgetExceeded
from .pilot import export_pilot_snapshot
from .scenario import ScenarioError, load_json
from .trade import simulate_trade


_PACKAGE = Path(__file__).parent


def _write(value, target):
    payload = json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + "\n"
    if target:
        Path(target).write_text(payload, encoding="utf-8")
    else:
        sys.stdout.write(payload)


def _installed(distribution):
    try:
        return importlib.metadata.version(distribution)
    except importlib.metadata.PackageNotFoundError:
        return None


def _run_trade(args):
    supplied = load_json(args.params) if args.params else {}
    accepted = inspect.signature(simulate_trade).parameters
    if not isinstance(supplied, dict) or not supplied.keys() <= accepted.keys():
        raise ScenarioError(f"trade params accept {sorted(accepted)}")
    return simulate_trade(**supplied)


def _run_adapter(args):
    function = ADAPTERS[args.name][0]
    accepted = inspect.signature(function).parameters
    flags = ("seed", "steps", "agents", "buyer_limit", "seller_floor", "max_rounds")
    given = {name: getattr(args, name) for name in flags}
    given = {name: value for name, value in given.items() if value is not None}
    supplied = load_json(args.params) if args.params else {}
    if not isinstance(supplied, dict) or supplied.keys() & given.keys():
        raise ScenarioError("params must be an object that repeats no flag")
    arguments = supplied | given
    if not arguments.keys() <= accepted.keys():
        raise ScenarioError(f"{args.name} accepts {sorted(accepted)}")
    return function(**arguments)


def _parser():
    parser = argparse.ArgumentParser(
        description="Synthetic economic experiments; no live business effects"
    )
    sub = parser.add_subparsers(dest="command", required=True)
    models = sub.add_parser(
        "models", help="list models and optional runtime availability"
    )
    models.add_argument("--output")
    schema = sub.add_parser("schema", help="print a published JSON Schema")
    schema.add_argument("name", choices=("scenario", "result"))
    schema.add_argument("--output")
    run = sub.add_parser("run", help="simulate an explicit scenario")
    run.add_argument("scenario")
    run.add_argument("--seed", type=int, default=0)
    run.add_argument("--output")
    generate = sub.add_parser(
        "generate", help="generate an inspectable demand-first market"
    )
    for flag, default in (
        ("seed", 0),
        ("requests", 100),
        ("suppliers", 5),
        ("feasible-suppliers", 2),
        ("intake-hours", 672),
    ):
        generate.add_argument("--" + flag, type=int, default=default)
    generate.add_argument("--areas", default="metro-a")
    generate.add_argument("--categories", default="materials")
    generate.add_argument("--output")
    sweep = sub.add_parser(
        "sweep", help="paired policy replicates, independently evolving state"
    )
    sweep.add_argument("scenario")
    sweep.add_argument("--replicates", type=int, default=20)
    sweep.add_argument("--seed-start", type=int, default=0)
    sweep.add_argument("--policies", help="JSON map of names to policy overrides")
    sweep.add_argument("--output")
    pilot = sub.add_parser(
        "pilot", help="export a synthetic purchase result to the canonical v1 reader"
    )
    pilot.add_argument("result")
    pilot.add_argument("--output")
    adapter = sub.add_parser("adapter", help="run a pinned optional research model")
    adapter.add_argument("name", choices=sorted(ADAPTERS))
    adapter.add_argument("--params", help="JSON object of adapter arguments")
    for flag in (
        "seed",
        "steps",
        "agents",
        "buyer-limit",
        "seller-floor",
        "max-rounds",
    ):
        adapter.add_argument("--" + flag, type=int)
    adapter.add_argument("--output")
    cooperative = sub.add_parser(
        "cooperative", help="run seeded cooperative-economics scenarios"
    )
    cooperative.add_argument("name", choices=sorted(MODELS))
    cooperative.add_argument("--scenarios", help="comma-separated; default is all")
    cooperative.add_argument("--replicates", type=int, default=40)
    cooperative.add_argument("--seed", type=int, default=0)
    cooperative.add_argument("--output")
    trade = sub.add_parser("trade", help="change one bilateral trade cost")
    trade.add_argument("--params", help="JSON object of model arguments")
    trade.add_argument("--output")
    catalog = sub.add_parser("catalog", help="list reviewed frameworks and datasets")
    catalog.add_argument("--dimension")
    catalog.add_argument("--kind", choices=KINDS)
    catalog.add_argument("--status", choices=STATUSES)
    catalog.add_argument("--license-class", choices=LICENSE_CLASSES)
    catalog.add_argument("--coverage", action="store_true", help="count by dimension")
    catalog.add_argument("--output")
    download = sub.add_parser("fetch", help="download and verify one dataset")
    download.add_argument("dataset")
    download.add_argument("--destination", default=str(_PACKAGE / "out" / "data"))
    download.add_argument("--max-megabytes", type=int, default=100)
    download.add_argument("--output")
    rows = sub.add_parser("rows", help="preview rows of a CSV, XLSX, SQLite or ZIP")
    rows.add_argument("path")
    rows.add_argument("--member", help="file inside a ZIP")
    rows.add_argument("--sheet", help="XLSX sheet or SQLite table")
    rows.add_argument("--delimiter", default=",")
    rows.add_argument("--limit", type=int, default=20)
    rows.add_argument("--output")
    bridge = sub.add_parser("bridge", help="turn a dataset file into adapter params")
    bridge.add_argument("name", choices=sorted(BRIDGES))
    bridge.add_argument("path")
    bridge.add_argument("--output")
    return parser


def main(argv=None):
    args = _parser().parse_args(argv)
    try:
        if args.command == "models":
            result = {
                "schema_version": "1.0",
                "source": "synthetic",
                "models": [
                    {
                        "id": "demand_exchange_v1",
                        "available": True,
                        "mechanisms": ["purchase", "barter"],
                        "purchase_selection": [
                            "first_quote",
                            "lowest_cost",
                            "reliability_adjusted",
                        ],
                        "clearing": "immediate or explicit integer-hour batches",
                        "barter": "unrestricted exact slot cycles; optional length-bound sensitivity",
                        "calibrated": False,
                    },
                    *(
                        {
                            "id": name,
                            "available": True,
                            "scenarios": list(scenarios),
                            "calibrated": False,
                        }
                        for name, (_, _, scenarios) in MODELS.items()
                    ),
                    {"id": "trade", "available": True, "calibrated": False},
                    *(
                        {
                            "id": name,
                            "available": _installed(distribution) is not None,
                            "extra": extra,
                            "fulfillment_modeled": name == "sensitivity",
                        }
                        for name, (_, distribution, extra) in ADAPTERS.items()
                    ),
                ],
            }
        elif args.command == "schema":
            result = load_json(_PACKAGE / "schemas" / (args.name + ".schema.json"))
        elif args.command == "run":
            result = simulate(load_json(args.scenario), args.seed)
        elif args.command == "generate":
            result = generate_market(
                args.seed,
                args.requests,
                args.suppliers,
                args.feasible_suppliers,
                args.areas.split(","),
                args.categories.split(","),
                args.intake_hours,
            )
        elif args.command == "sweep":
            if not 1 <= args.replicates <= 1000:
                raise ScenarioError("replicates must be in [1, 1000]")
            policies = (
                load_json(args.policies)
                if args.policies
                else {
                    "immediate": {"cadence_hours": 0},
                    "daily": {"cadence_hours": 24},
                    "two_day": {"cadence_hours": 48},
                }
            )
            result = compare(
                load_json(args.scenario),
                policies,
                range(args.seed_start, args.seed_start + args.replicates),
            )
        elif args.command == "pilot":
            result = load_json(args.result)
            if not isinstance(result, dict):
                raise ScenarioError("pilot input must be a simulation result object")
            result = export_pilot_snapshot(result["scenario"], result)
        elif args.command == "cooperative":
            names = args.scenarios.split(",") if args.scenarios else None
            result = run_cooperative(args.name, names, args.replicates, args.seed)
        elif args.command == "trade":
            result = _run_trade(args)
        elif args.command == "catalog":
            index = load_catalog()
            filters = (args.dimension, args.kind, args.status, args.license_class)
            result = (
                {"coverage": coverage(index), "known_gaps": index["known_gaps"]}
                if args.coverage
                else {"entries": select(index, *filters)}
            )
        elif args.command == "fetch":
            limit = args.max_megabytes * 1_000_000
            result = fetch(find(args.dataset), args.destination, limit)
        elif args.command == "rows":
            options = {k: getattr(args, k) for k in ("member", "sheet", "delimiter")}
            result = {"rows": preview(args.path, args.limit, **options)}
        elif args.command == "bridge":
            result = BRIDGES[args.name][2](args.path)
        else:
            result = _run_adapter(args)
        _write(result, args.output)
        return 0
    except (
        ScenarioError,
        SimulationLimitError,
        MatchingBudgetExceeded,
        ValueError,
        OSError,
        KeyError,
        ImportError,
    ) as error:
        sys.stderr.write(
            json.dumps(
                {
                    "schema_version": "1.0",
                    "status": "error",
                    "error_type": type(error).__name__,
                    "message": str(error),
                }
            )
            + "\n"
        )
        return 2

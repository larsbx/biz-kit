"""Opt-in research adapters with lazy third-party imports.

These demonstrations return independent JSON records. They do not choose the
core simulator's policies or claim that an agreement was physically fulfilled.
"""

from .dispatch import run_dispatch
from .input_output import run_input_output
from .inventory import run_inventory
from .macro import run_macro
from .mesa import run_mesa_demo
from .negmas import run_negotiation
from .routing import run_routing
from .sensitivity import run_sensitivity
from .setoff import run_setoff
from .stock_flow import run_stock_flow
from .validation import AdapterDependencyError

# Name: (function, distribution, optional-dependency extra).
ADAPTERS = {
    "mesa": (run_mesa_demo, "mesa", "mesa"),
    "negmas": (run_negotiation, "negmas", "negmas"),
    "dispatch": (run_dispatch, "simpy", "dispatch"),
    "input_output": (run_input_output, "pymrio", "input-output"),
    "inventory": (run_inventory, "stockpyl", "inventory"),
    "macro": (run_macro, "bamengine", "macro"),
    "routing": (run_routing, "pyvrp", "routing"),
    "sensitivity": (run_sensitivity, "SALib", "sensitivity"),
    "setoff": (run_setoff, "networkx", "setoff"),
    "stock_flow": (run_stock_flow, "pysolve", "stock-flow"),
}

__all__ = ["ADAPTERS", "AdapterDependencyError", "run_mesa_demo", "run_negotiation"]

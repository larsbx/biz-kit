"""Equilibria of a two-party incentive problem (Nashpy)."""

from .validation import number, record, require_runtime

FRAMEWORK = ("nashpy", "0.0.43", "MIT")


def _matrix(name, value):
    if not isinstance(value, list) or not 1 <= len(value) <= 8:
        raise ValueError(f"{name} must be a list of 1 to 8 rows")
    if any(
        not isinstance(row, list) or not row or len(row) != len(value[0])
        for row in value
    ):
        raise ValueError(f"{name} rows must be nonempty and equally long")
    if len(value[0]) > 8:
        raise ValueError(f"{name} must have at most 8 columns")
    return [[number(name, cell, -1e9, 1e9) for cell in row] for row in value]


def run_games(row_payoffs=None, column_payoffs=None):
    """Default: contribute or free-ride on a shared asset, once, without rules."""
    row = _matrix(
        "row_payoffs", [[3, 0], [5, 1]] if row_payoffs is None else row_payoffs
    )
    column = _matrix(
        "column_payoffs", [[3, 5], [0, 1]] if column_payoffs is None else column_payoffs
    )
    if (len(row), len(row[0])) != (len(column), len(column[0])):
        raise ValueError("payoff matrices must have the same shape")
    require_runtime("nashpy", FRAMEWORK[1], "games")
    import numpy
    from nashpy import Game

    game = Game(numpy.array(row), numpy.array(column))
    equilibria = [
        {
            "row": [float(p) for p in x],
            "column": [float(p) for p in y],
            "payoffs": [float(v) for v in game[x, y]],
        }
        for x, y in game.support_enumeration()
    ]
    joint = max(a + b for r, c in zip(row, column) for a, b in zip(r, c))
    return record(
        "games",
        FRAMEWORK,
        {"row_payoffs": row, "column_payoffs": column},
        {"equilibria": equilibria, "best_joint_payoff": joint},
        [
            "Both parties know every payoff and choose once, simultaneously.",
            "Degenerate games may have equilibria that support enumeration omits.",
        ],
    )

"""Small stdlib-only validation boundary for opt-in research runtimes."""

import importlib
import importlib.metadata
import math


class AdapterDependencyError(RuntimeError):
    """The optional adapter runtime is absent or differs from the reviewed pin."""


def integer(name: str, value, minimum: int, maximum: int) -> int:
    if type(value) is not int or not minimum <= value <= maximum:
        raise ValueError(f"{name} must be an integer in [{minimum}, {maximum}]")
    return value


def probability(name: str, value) -> float:
    if (
        type(value) not in (int, float)
        or not math.isfinite(value)
        or not 0 <= value <= 1
    ):
        raise ValueError(f"{name} must be a finite probability in [0, 1]")
    return float(value)


def integers(name: str, values, minimum: int, maximum: int, size: int | None = None):
    if not isinstance(values, list) or not values or size not in (None, len(values)):
        expected = "a nonempty list" if size is None else f"a list of {size} values"
        raise ValueError(f"{name} must be {expected}")
    return [
        integer(f"{name}[{index}]", value, minimum, maximum)
        for index, value in enumerate(values)
    ]


def number(name: str, value, minimum: float, maximum: float) -> float:
    if (
        type(value) not in (int, float)
        or not math.isfinite(value)
        or not minimum <= value <= maximum
    ):
        raise ValueError(f"{name} must be a finite number in [{minimum}, {maximum}]")
    return float(value)


def rows(name: str, values, fields: set, maximum: int = 1000) -> list:
    """Require a bounded list of objects with exactly the documented fields."""
    if not isinstance(values, list) or not 1 <= len(values) <= maximum:
        raise ValueError(f"{name} must be a list of 1 to {maximum} objects")
    for index, row in enumerate(values):
        if not isinstance(row, dict) or set(row) != fields:
            raise ValueError(f"{name}[{index}] must have fields {sorted(fields)}")
    return values


def record(adapter, framework, parameters, result, assumptions, drives_core=False):
    """Common result envelope; ``framework`` is (package, version, license)."""
    return {
        "schema_version": "economic-adapter-result-v1",
        "source": "synthetic",
        "adapter": adapter,
        "model_version": "1",
        "framework": dict(zip(("name", "version", "license"), framework)),
        "parameters": parameters,
        "status": "completed",
        "result": result,
        "assumptions": assumptions,
        "evidence_boundary": {
            "empirically_calibrated": False,
            "drives_core_engine": drives_core,
            "fulfillment": "not_modeled",
        },
    }


def require_runtime(module: str, expected: str, extra: str, import_name=None):
    install = f"uv sync --frozen --extra {extra} --python 3.12"
    try:
        installed = importlib.metadata.version(module)
    except importlib.metadata.PackageNotFoundError as error:
        raise AdapterDependencyError(
            f"Optional runtime {module}=={expected} is missing. Run `{install}` "
            "from experiments/economic_simulation."
        ) from error
    if installed != expected:
        raise AdapterDependencyError(
            f"Expected reviewed runtime {module}=={expected}; found {installed}. "
            f"Run `{install}` from experiments/economic_simulation."
        )
    return importlib.import_module(import_name or module)

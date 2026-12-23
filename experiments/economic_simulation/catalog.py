"""Query the reviewed index of open frameworks and datasets; grants no licence."""

from pathlib import Path
from .scenario import ScenarioError, load_json

PACKAGE = Path(__file__).parent
KINDS = ("framework", "dataset")
STATUSES = ("adapter", "reference", "pinned", "live")
LICENSE_CLASSES = ("permissive", "copyleft", "share_alike", "restricted", "unverified")
_COPYLEFT = "GPL"


def _from_source_record(software, dimensions):
    """Present a sources.json software record as a catalog entry, without copying it."""
    adapted = software["implementation_status"] == "integrated_optional_adapter"
    return {
        "id": software["id"],
        "kind": "framework",
        "name": software["name"],
        "dimensions": dimensions,
        "license": software["license"],
        "license_class": "copyleft"
        if _COPYLEFT in software["license"]
        else "permissive",
        "version": software.get("version") or software.get("reviewed_version"),
        "released": software.get("release_date"),
        "url": software["repository_url"],
        "status": "adapter" if adapted else "reference",
        "use": software["scope"],
        "limits": software["limits"],
    }


def load_catalog():
    catalog = load_json(PACKAGE / "catalog.json")
    software = {s["id"]: s for s in load_json(PACKAGE / "sources.json")["software"]}
    tracked = [
        _from_source_record(software[identifier], dimensions)
        for identifier, dimensions in catalog["source_record_dimensions"].items()
    ]
    return {**catalog, "entries": catalog["entries"] + tracked}


def find(identifier, catalog=None):
    entries = (catalog or load_catalog())["entries"]
    match = next((e for e in entries if e["id"] == identifier), None)
    if match is None:
        raise ScenarioError(f"unknown catalog entry: {identifier}")
    return match


def select(catalog, dimension=None, kind=None, status=None, license_class=None):
    if dimension is not None and dimension not in catalog["dimensions"]:
        raise ScenarioError(f"unknown dimension: {dimension}")
    wanted = {"kind": kind, "status": status, "license_class": license_class}
    return [
        entry
        for entry in catalog["entries"]
        if (dimension is None or dimension in entry["dimensions"])
        and all(value is None or entry[key] == value for key, value in wanted.items())
    ]


def coverage(catalog):
    """Entries per dimension and status; zero rows are gaps, not omissions."""
    return {
        dimension: {
            status: len(select(catalog, dimension, status=status))
            for status in STATUSES
        }
        for dimension in catalog["dimensions"]
    }

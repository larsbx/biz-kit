#!/usr/bin/env python3
"""Write the S2 probe module: the spec's own init and step, recording Quint's predicate values.

`quint run --mbt --main=probe_<mode> --init=probeInit --step=probeStep` walks the spec with
its guard constant true (guarded) or false (control), and records on each state after the
first Quint's own value of every registered predicate at the state before it. itf.py moves
each record back to the state it is about, and Lean compares it with its own value (S2).
The record is a map, empty at init, because init cannot read the state it assigns; a walk's
last state has no record, so check.sh walks one step past the depth it probes.

Usage: probe_module.py IMPORT SPEC GUARD guarded|control PREDICATE… prints the module.
IMPORT is the spec file's path from the module's directory, without `.qnt`.
"""
import argparse
import re
import sys

NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
MODES = {"guarded": "true", "control": "false"}
VAR = "probe"


def text(source, spec, guard, mode, predicates):
    if mode not in MODES or not re.fullmatch(r"[\w./-]+", source):
        raise ValueError(f"mode {mode!r} or import path {source!r} is not one a probe module takes")
    if not predicates or len(set(predicates)) != len(predicates) or VAR in predicates or not all(
            NAME.fullmatch(n) for n in (spec, guard, *predicates)):
        raise ValueError("the predicates must be distinct Quint names, at least one, none of them "
                         f"{VAR!r}, and the spec and guard names Quint names")
    record = ", ".join(f'"{p}" -> {p}' for p in predicates)
    return (f"// Written by formal/sameness/probe_module.py for the S2 sameness link.\n"
            f"module probe_{mode} {{\n"
            f'  import {spec}({guard} = {MODES[mode]}).* from "{source}"\n'
            f"  // Quint's value of each predicate at the state before this one; empty at init,\n"
            f"  // which cannot read the state it assigns.\n"
            f"  var {VAR}: str -> bool\n"
            f"  action probeInit = all {{ init, {VAR}' = Map() }}\n"
            f"  action probeStep = all {{ step, {VAR}' = Map({record}) }}\n"
            "}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source")
    parser.add_argument("spec")
    parser.add_argument("guard")
    parser.add_argument("mode", choices=MODES)
    parser.add_argument("predicates", nargs="+")
    args = parser.parse_args()
    try:
        sys.stdout.write(text(args.source, args.spec, args.guard, args.mode, args.predicates))
    except ValueError as error:
        parser.error(str(error))
    return 0


if __name__ == "__main__":
    sys.exit(main())

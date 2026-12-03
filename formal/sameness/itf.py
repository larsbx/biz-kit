#!/usr/bin/env python3
"""ITF traces (`quint run --mbt`, `quint verify --out-itf`) as token histories for Lean.

The S2 and S3 sameness links (formal_layer §1.7) replay Quint's traces in Lean: S2 compares
every successor and predicate value of `quint run` walks, S3 certifies Apalache's witness
and control traces. `formal_vectors itf-replay` and `certify` read them in this format
(`biz-kit.histories.v1`), with the tokenizer rules of the vector files (single spaces, a
final newline, `#` comments):

    # biz-kit.histories.v1
    trace <name> guarded|control    one per ITF file: the guarded ones, then the control
                                    ones, each in name order; the mode Lean replays it in
    init [<pick>=<v> …]             the initial state and its nondet picks
    state <var> [<token> …]         one line per element of <var>, lines in sorted order
    probe <predicate>=<bool> …      Quint's predicate values here, recorded by the probe
                                    module (probe_module.py) on the next state: the
                                    last state has none
    step <action>|? [<pick>=<v> …]  the action Quint reports and the nondet picks it made;
                                    `?` where the trace does not say (Apalache): Lean infers it
    …
    end

A set var has a line per element, a map one per (key, value) pair, a list one per (index,
element) pair, and any other value one line. An element is flattened to `path=value` tokens:
a path names fields (`chapter`), tuple positions (`_1`) and variants (`slot=Some
slot.Some=k1`), joined by `.`; a scalar element is its bare value. Strings are written as
they are (`""` for the empty string), so they hold no whitespace and no `=`; integers in
decimal; booleans `true` and `false`. A collection inside an element has no tokens.

The codec never reads the ITF `status`: Quint reports `violation` when i64 arithmetic
overflows (U2), and the replay re-evaluates every predicate itself. It strips `#meta` and
the `module::instance::` prefixes, reads the rust backend's repeated `vars` and a key
repeated with one value once, and refuses everything else it does not understand.

Usage: itf.py [--probe NAME] [--guarded FILE…] [--control FILE…] prints the histories of
the files, at least one; exit 2 with a message on a refusal. S2 passes both modes' walks to
one replay: the fence keeps the obligation true on guarded walks, and every predicate must
be seen both true and false.
"""
import argparse
import json
import re
import sys
from pathlib import Path

HEADER = "# biz-kit.histories.v1"
MBT = {"mbt::actionTaken", "mbt::nondetPicks"}
MODES = ("guarded", "control")
TRACE_KEYS = {"#meta", "vars", "states", "loop"}


class ItfError(Exception):
    pass


def load(text):
    """JSON with floats refused and a key repeated with two values refused."""
    def unique(pairs):
        obj = {}
        for key, v in pairs:
            if key in obj and obj[key] != v:
                raise ItfError(f"key {key} is given twice with two values")
            obj[key] = v
        return obj

    def no_float(text):
        raise ItfError(f"a float {text} is no Quint value")
    try:
        return json.loads(text, object_pairs_hook=unique, parse_float=no_float)
    except json.JSONDecodeError as error:
        raise ItfError(f"not JSON: {error}") from None


def value(v):
    """An ITF value as ("set"|"map"|"list"|"tup"|"record"|"variant", …) or a scalar."""
    match v:
        case bool() | int() | str():
            return v
        case {"#bigint": str(n)} if len(v) == 1 and re.fullmatch(r"-?\d+", n):
            return int(n)
        case {"#set": list(xs)} if len(v) == 1:
            return ("set", [value(x) for x in xs])
        case {"#tup": list(xs)} if len(v) == 1:
            return ("tup", [value(x) for x in xs])
        case {"#map": list(pairs)} if len(v) == 1 and all(isinstance(p, list) and len(p) == 2 for p in pairs):
            return ("map", [(value(k), value(x)) for k, x in pairs])
        case {"tag": str(tag), "value": x} if len(v) == 2:
            return ("variant", tag, value(x))
        case list(xs):
            return ("list", [value(x) for x in xs])
        case dict() if not any(k.startswith("#") for k in v):
            return ("record", sorted((k, value(x)) for k, x in v.items()))
    raise ItfError(f"unknown value {json.dumps(v)}")


def scalar(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if v == "":
        return '""'
    if re.search(r"[\s=]", v):
        raise ItfError(f"the string {v!r} cannot be a token")
    return v


def flat(v, path):
    """[(path, token)] of a value holding no collection."""
    match v:
        case ("tup", xs):
            return [p for i, x in enumerate(xs, 1) for p in flat(x, f"{path}._{i}")]
        case ("record", fields):
            return [p for k, x in fields for p in flat(x, f"{path}.{k}")]
        case ("variant", tag, x):
            return [(path, scalar(tag)), *flat(x, f"{path}.{tag}")]
        case ("set" | "map" | "list", _):
            raise ItfError(f"a nested collection at {path or 'an element'} has no tokens")
    return [(path, scalar(v))]


def tokens(v, path=""):
    return [f"{p.lstrip('.')}={t}" if p else t for p, t in flat(v, path)]


def elements(v):
    match v:
        case ("set", xs):
            return xs
        case ("map", pairs):
            return [("tup", [k, x]) for k, x in pairs]
        case ("list", xs):
            return [("tup", [i, x]) for i, x in enumerate(xs)]
    return [v]


def picks(state):
    raw = state["mbt::nondetPicks"]
    if not isinstance(raw, dict):
        raise ItfError("mbt::nondetPicks is not a record of picks")
    found = []
    for name, pick in sorted(raw.items()):
        match pick:
            case {"tag": "Some", "value": v} if len(pick) == 2:
                found += tokens(value(v), name)
            case {"tag": "None", "value": _} if len(pick) == 2:
                pass
            case _:
                raise ItfError(f"pick {name} is not Some or None")
    return found


def action(state, index):
    taken = state["mbt::actionTaken"]
    if not isinstance(taken, str):
        raise ItfError(f"the action of state {index} is not a name")
    return " ".join(["init" if index == 0 else f"step {scalar(taken)}", *picks(state)])


def probes(raw, index):
    """The probe line Quint recorded on state `index` (about the state before it), or None."""
    v = value(raw)
    if v[0] != "map" or any(not isinstance(k, str) or not isinstance(b, bool) for k, b in v[1]):
        raise ItfError(f"the probe of state {index} is not a map from predicate names to booleans")
    if bool(v[1]) != (index > 0):
        raise ItfError(f"the probe of state {index} is {'set at init' if index == 0 else 'empty'}: "
                       "is the trace from the probe module?")
    return " ".join(["probe", *(f"{k}={scalar(b)}" for k, b in sorted(v[1]))]) if v[1] else None


def history(name, mode, doc, probe="probe"):
    if not isinstance(doc, dict) or set(doc) - TRACE_KEYS:
        raise ItfError(f"{sorted(set(doc) - TRACE_KEYS) if isinstance(doc, dict) else doc} are not ITF trace keys")
    states, declared = doc.get("states") or [], set(doc.get("vars") or [])
    if not states:
        raise ItfError("the trace has no states: empty")
    if declared & MBT and declared & MBT != MBT:
        raise ItfError("a trace needs both mbt::actionTaken and mbt::nondetPicks, or neither")
    bare = {}
    for full in sorted(declared - MBT):
        if full.startswith("mbt::"):
            raise ItfError(f"unexpected var {full}")
        short = full.rsplit("::", 1)[-1]
        if short in bare:
            raise ItfError(f"two vars have the same name {short}")
        bare[short] = full
    for i, state in enumerate(states):
        if not isinstance(state, dict) or not isinstance(state.get("#meta", {}), dict) or \
                state.get("#meta", {}).get("index", i) != i:
            raise ItfError(f"state {i} is out of order (its #meta index)")
        if set(state) - {"#meta"} != declared:
            raise ItfError(f"state {i} does not hold exactly the declared vars")
    probe_var = bare.pop(probe, None)
    recorded = [probes(s[probe_var], i) if probe_var else None for i, s in enumerate(states)] + [None]
    lines = [f"trace {name} {mode}"]
    for i, state in enumerate(states):
        lines.append(action(state, i) if declared & MBT else "init" if i == 0 else "step ?")
        lines += [" ".join(t) for t in sorted(["state", var, *tokens(e)] for var, full in sorted(bare.items())
                                              for e in elements(value(state[full])))]
        lines += [recorded[i + 1]] if recorded[i + 1] else []
    return lines + ["end"]


def histories(named, probe="probe"):
    """The histories text of [(trace name, mode, ITF text)], in that order."""
    return "\n".join([HEADER, *(line for name, mode, text in named
                                for line in history(name, mode, load(text), probe))]) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--probe", default="probe", help="the probe module's var (default: probe)")
    for mode in MODES:
        parser.add_argument(f"--{mode}", nargs="+", type=Path, default=[], metavar="FILE")
    args = parser.parse_args()
    files = [(mode, path) for mode in MODES for path in sorted(getattr(args, mode), key=lambda p: p.name)]
    if not files:
        parser.error("no ITF file")
    out = [HEADER]
    for mode, path in files:
        try:
            out += history(path.name.removesuffix(".json").removesuffix(".itf"), mode,
                           load(path.read_text(encoding="utf-8")), args.probe)
        except (OSError, ItfError) as error:
            print(f"{path}: {error}", file=sys.stderr)
            return 2
    sys.stdout.write("\n".join(out) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())

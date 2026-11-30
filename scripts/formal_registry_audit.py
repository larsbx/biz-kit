#!/usr/bin/env python3
"""Formal registry v2 audit and ratchet.

Every Proof Bank catalog app has at least one obligation in
formal/registry.json or is listed uncovered. Each obligation names its Quint,
Lean, sameness and conformance evidence; its stated level must equal the level
that evidence supports (formal_registry.level), and against a base ref no
evidence quantity may shrink. The audit is static: the CI jobs run the
artifacts it checks are wired. It never claims that the Elixir implementation
refines a model.
"""
import argparse
import json
import re
import runpy
import subprocess
import sys
from functools import cache, partial, total_ordering
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
from typing import NamedTuple

# `python3 -I` puts no script directory on sys.path: load the v1 converter by path,
# and with it the library.
_spec = spec_from_file_location("formal_registry_migrate", Path(__file__).with_name("formal_registry_migrate.py"))
migrate = module_from_spec(_spec)
_spec.loader.exec_module(migrate)
lib = migrate.lib


class Snapshot(NamedTuple):
    """A registry and its parsed mutant files, {obligation id: file}."""
    registry: dict
    mutants: dict
    migrated: bool = False


class Report(NamedTuple):
    problems: list
    warnings: list
    restated: list
    levels: dict
    covered: frozenset


def text_of(path):
    return path.read_text(encoding="utf-8") if path.is_file() else ""


# A5: Quint names, scoped to their module.

_NOISE = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:[^"\\\n]|\\.)*"', re.S)


def quint_modules(source):
    """{name: body} of the top-level `module name { … }` blocks, braces matched
    with comments and strings blanked."""
    code = _NOISE.sub(lambda m: re.sub(r"\S", " ", m.group()), source)
    modules, depth, name, start = {}, 0, None, 0
    for m in re.finditer(r"\bmodule\s+(\w+)\s*\{|[{}]", code):
        if m.group() == "}":
            depth -= 1
            if depth == 0 and name:
                modules[name] = code[start:m.start()]
        else:
            if depth == 0:
                name, start = m.group(1), m.end()
            depth += 1
    return modules


def declares_val(body, name):
    """`val name` among a module body's top-level declarations: outside every `{ … }` block,
    and indented no deeper than the body's least indented line, so the local `val` of a
    brace-less def body is not one."""
    nested = re.compile(r"\{[^{}]*\}")
    while nested.search(body):
        body = nested.sub(" ", body)
    lines = [(len(line) - len(line.lstrip()), line.lstrip()) for line in body.splitlines() if line.strip()]
    top = min((indent for indent, _ in lines), default=0)
    declaration = re.compile(rf"(?:private\s+)?val\s+{re.escape(name)}\b")
    return any(indent == top and declaration.match(code) for indent, code in lines)


def imports(body, spec, guard, flag):
    return re.search(rf"\bimport\s+{re.escape(spec)}\s*\(\s*{re.escape(guard)}\s*=\s*{flag}\s*\)\s*\.\s*\*",
                     body) is not None


def quint_problems(root, ob, q):
    file = q["file"]
    if not (root / file).is_file():
        return []
    modules, guard = quint_modules(text_of(root / file)), q.get("guard_const", lib.DEFAULT_GUARD)
    names = dict.fromkeys([q["spec"], q["main"], *([q["control"]] if "control" in q else [])])
    instances = ([(q["main"], "true")] if q["main"] != q["spec"] else []) + (
        [(q["control"], "false")] if "control" in q else [])
    spec = modules.get(q["spec"])
    return ([f"{ob}: module {n} not declared in {file}" for n in names if n not in modules]
            + [f"{ob}: module {n} does not import {q['spec']}({guard} = {flag}).*"
               for n, flag in instances if n in modules and not imports(modules[n], q["spec"], guard, flag)]
            + [f"{ob}: val {v} not declared in module {q['spec']} of {file}"
               for v in (q["invariant"], *q["witnesses"]) if spec is not None and not declares_val(spec, v)]
            + ([f"{ob}: an obligation model needs a negative control module"]
               if file.startswith(lib.OBLIGATIONS) and "control" not in q else []))


# A6: Lean, static. RegistryPins is the authoritative name and statement check.

LEAN_DIR = "formal/lean"
PROOF_CI = Path(__file__).resolve().parents[1] / LEAN_DIR / "proof_ci.py"


@cache
def proof_ci():
    """The globals of formal/lean/proof_ci.py, the CI shards' runner, read without writing bytecode."""
    return runpy.run_path(str(PROOF_CI))


def lean_inventory(root):
    """(The Lean proof inventory: the default targets each CI shard builds, replays with leanchecker
    --fresh and axiom-audits, with receipts the coverage job verifies; the problem when proof_ci
    rejects the project.) Planned coverage, not its execution."""
    try:
        return proof_ci()["inventory"](root / LEAN_DIR), None
    except (OSError, ValueError, KeyError, TypeError) as error:
        return [], f"invalid Lean proof inventory: {error}"


def lean_declares(source, name):
    short = re.escape(name.rsplit(".", 1)[-1])
    return re.search(r"^\s*(?:@\[[^\]]*\]\s*)?(?:(?:private|protected|noncomputable|partial|nonrec)\s+)*"
                     r"(?:theorem|lemma|def|abbrev|instance|opaque|structure|inductive|class)\s+"
                     rf"(?:[\w.']+\.)?{short}(?![\w'.])", source, re.M) is not None


def lean_names(lean):
    """Every name the lean block registers, each once."""
    names = [lean["model_theorem"]["name"], lean.get("bridge_theorem", {}).get("name"), *lean.get("also", []),
             *lean["witnesses"].values(), lean.get("control"), *lean.get("locality", {}).values(),
             lean.get("strengthens", {}).get("bridge")]
    return dict.fromkeys(n for n in names if n)


def lean_problems(root, ob, lean):
    """A registered module is in the Lean proof inventory, and declares every registered name."""
    inventory, invalid = lean_inventory(root)
    problems, sources = [f"{ob}: {invalid}"] if invalid else [], {}
    for module in lean["modules"]:
        path = root / LEAN_DIR / f"{module}.lean"
        if not path.is_file():
            problems.append(f"{ob}: missing Lean module {module}")
            continue
        sources[f"{LEAN_DIR}/{module}.lean"] = text_of(path)
        if not invalid and module not in inventory:
            problems.append(f"{ob}: module {module} is not in the Lean proof inventory")
    return problems + [f"{ob}: Lean name {n} not declared in {', '.join(sources)}" for n in lean_names(lean)
                       if sources and not any(lean_declares(s, n) for s in sources.values())]


# A9: mutant files.

def mutant_file(root, ob, o):
    """(the parsed mutant file if it is schema-valid, else None; its problems)."""
    path = o.get("conformance", {}).get("mutants")
    if not path or not (root / path).is_file():
        return None, []
    try:
        mutants = lib.parse(text_of(root / path))
    except ValueError as error:
        return None, [f"{ob}: unreadable mutant file {path}: {error}"]
    invalid = lib.MUTANT_FILE(mutants, ob)
    return (None, invalid) if invalid else (mutants, mutant_problems(root, ob, o, path, mutants))


def mutant_problems(root, ob, o, path, mutants):
    ids = [m["id"] for m in mutants["mutants"]]
    problems = [f"{ob}: mutant file {path} is for {mutants['obligation']}"] if mutants["obligation"] != ob else []
    problems += [f"{ob}: mutant id {i} occurs twice" for i in sorted({i for i in ids if ids.count(i) > 1})]
    for m in mutants["mutants"]:
        count = text_of(root / m["target"]).count(m["anchor"])
        if count != 1:  # a moved or renamed anchor fails closed
            problems.append(f"{ob}: mutant {m['id']} anchor occurs {count} times in {m['target']}")
        if "guard" in m and not (m["kind"] in ("code", "conjunct") and m["guard"] < len(mutants["guards"])):
            problems.append(f"{ob}: mutant {m['id']} guard {m['guard']} is not an index into guards")
        gap = m["expect"].get("model_gap")
        if gap and not any(item in gap for item in o["not_established"]):
            problems.append(f"{ob}: mutant {m['id']} model_gap quotes no not_established item")
    return problems


# A3, A5–A7, A9 per obligation; A10 levels.

def named_paths(o):
    q, c = o.get("quint", {}), o.get("conformance", {})
    return [p for p in (q.get("file"), c.get("test"), c.get("vectors"), c.get("mutants")) if p]


def obligation_problems(root, ob, o, obligations, mutants):
    q, lean, successor = o.get("quint"), o.get("lean"), o.get("superseded_by")
    method = o.get("sameness", {}).get("method")
    known = {m["id"] for m in mutants["mutants"]} if mutants else set()
    rules = [
        (ob.split(".", 1)[0] != o["app"], f"{ob}: app {o['app']} does not match the id"),
        (successor and (successor == ob or successor not in obligations),
         f"{ob}: superseded_by names no other obligation {successor}"),
        (o["model_fit"] == "by_construction" and o.get("conformance", {}).get("kind", "static") != "static",
         f"{ob}: model_fit by_construction requires static conformance"),
        (method in lib.UNIMPLEMENTED_METHODS,
         f"{ob}: sameness method {method} is not implemented yet: formal_vectors has no quint-reach")]
    return ([message for broken, message in rules if broken]
            + [f"{ob}: missing file {p}" for p in named_paths(o) if not (root / p).is_file()]
            + (quint_problems(root, ob, q) if q else []) + (lean_problems(root, ob, lean) if lean else [])
            + [f"{ob}: vacuous conjunct {v['conjunct']} names unknown mutant {name}"
               for v in o["vacuous_conjuncts"] for name in (v["mutant"], v["enforced_by"]) if name not in known])


def claim(ob, stated, computed):
    """(problems, warnings) of a stated level against the computed one."""
    if computed is None:
        return [f"{ob}: an obligation needs a quint or lean block"], []
    over = lib.LEVELS.index(stated) - lib.LEVELS.index(computed)
    if over > 0:
        return [f"{ob}: level {stated} over-claims; the evidence supports {computed}"], []
    return [], [f"{ob}: level {stated} under-claims; the evidence supports {computed}; raise it"] if over else []


def catalog_problems(obligations, uncovered, records):
    """A3 and A4: ids name catalog apps, each covered app has one first entry whose
    hash pins the catalog text, and every catalog app is accounted for once."""
    covered, uncovered, ids = {o["app"] for o in obligations.values()}, set(uncovered), set(records)
    first = {ob: o["app"] for ob, o in obligations.items() if o["catalog_role"] == "first_formal_obligation"}
    firsts = {app: sorted(ob for ob, owner in first.items() if owner == app) for app in covered}
    stale = [ob for ob, o in obligations.items() if o["app"] in records
             and o.get("catalog_obligation_sha256", lib.digest(records[o["app"]])) != lib.digest(records[o["app"]])]
    return ([f"{label}: {sorted(names)}" for label, names in [
                ("unaccounted", ids - covered - uncovered), ("both covered and uncovered", covered & uncovered),
                ("not in the catalog", (covered | uncovered) - ids)] if names]
            + [f"{app}: {len(obs)} first_formal_obligation entries {obs}"
               for app, obs in sorted(firsts.items()) if len(obs) != 1]
            + [f"{ob}: catalog_obligation_sha256 does not match the catalog's first_formal_obligation of "
               f"{obligations[ob]['app']}" for ob in stale])


def audit(root, registry, records, base=None):
    """The report of a parsed registry under root against the catalog records and,
    when given, the base Snapshot. Deeper checks run only on schema-valid parts."""
    header = lib.REGISTRY_SCHEMA(registry, "registry")
    if header:
        return Report(header, [], [], {}, frozenset())
    problems, warnings, levels, valid, files = [], [], {}, {}, {}
    for ob, o in registry["obligations"].items():
        found = lib.OBLIGATION(o, ob)
        if not found:
            valid[ob] = o
            files[ob], found = mutant_file(root, ob, o)
            computed = lib.level(o, files[ob])
            over, under = claim(ob, o["level"], computed)
            found += obligation_problems(root, ob, o, registry["obligations"], files[ob]) + over
            warnings += under
            levels[ob] = lib.label(o, computed)
        problems += found
    problems += catalog_problems(valid, registry["uncovered"], records)
    complete = base is not None and len(valid) == len(registry["obligations"])
    changes, restated = ratchet(base, registry, files) if complete else ([], [])
    return Report(problems + changes, warnings, restated, levels, frozenset(o["app"] for o in valid.values()))


# Ratchet (§2.5).

@total_ordering
class Rank:
    """An evidence value ordered by key and shown by name (levels, sameness methods)."""

    def __init__(self, key=(-1,), name="none"):
        self.key, self.name = key, name

    def __eq__(self, other):
        return self.key == other.key

    def __lt__(self, other):
        return self.key < other.key

    def __hash__(self):
        return hash(self.key)

    def __str__(self):
        return self.name


def method_rank(s):
    depth = s.get("depth", 0)
    return Rank((lib.METHOD_RANK[s["method"]], depth), f"depth {depth}" if s["method"] == "depth" else s["method"])


def evidence(o, mutants):
    """Each R3–R7 quantity of an obligation, ordered so that the head may only be >= the base."""
    q, s, c = o.get("quint"), o.get("sameness"), o.get("conformance")
    e = {"level": Rank((lib.LEVELS.index(o["level"]),), o["level"])}
    if q:
        run = {**lib.DEFAULT_RUN, **q.get("run", {})}
        e |= {"quint.witnesses": frozenset(q["witnesses"]), "quint.control": "control" in q,
              "quint.max_steps": q["max_steps"],
              "quint.witness_max_steps": q.get("witness_max_steps", q["max_steps"]),
              "quint.run.samples": run["samples"], "quint.run.steps": run["steps"]}
    if s:
        e |= {"sameness.method": method_rank(s), "sameness.edges.max": s["edges"]["max"],
              "sameness.quotes": frozenset((x["lean"], x["quint"]) for x in s["quotes"]),
              "sameness.predicates": frozenset(s["predicates"])}
        e |= {f"sameness.itf.{k}": v for k, v in s["itf"].items()}
    if c:
        e |= {f"conformance.min.{k}": c["min"][k] for k in ("vectors", "steps", "probe_states")}
        e |= {f"conformance.{k}": frozenset(c.get(k, ())) for k in ("instances", "frame_types", "surface")}
        e |= {"conformance.min.verdict_classes": frozenset(c["min"]["verdict_classes"]),
              "conformance.boundary": c["boundary"]}
    if mutants:
        e |= {"mutants": frozenset(m["id"] for m in mutants["mutants"]),
              "mutants.killed": frozenset(lib.killed(mutants))}
    return e


RULES = {"level": "R3", "quint": "R4", "sameness": "R5", "conformance": "R6", "mutants": "R7"}


def losses(ob, old, new):
    """Every quantity of the old evidence that the new evidence does not match or exceed."""
    for key, was in old.items():
        now = new.get(key, type(was)())
        if not now >= was:
            change = f"lost {sorted(was - now)}" if isinstance(was, frozenset) else f"fell from {was} to {now}"
            yield f"ratchet {RULES[key.split('.')[0]]}: {ob} {key} {change}"


def raised(old, new):
    return any(now > old.get(key, type(now)()) for key, now in new.items())


PINNED = ("model_theorem", "bridge_theorem")


def statement_changes(ob, old, new):
    """R8: (problems, RESTATED notices) for pinned Lean statements that changed."""
    problems, restated = [], []
    for role in PINNED:
        was = old.get("lean", {}).get(role, {}).get("statement")
        if was is None or was == new.get("lean", {}).get(role, {}).get("statement"):
            continue
        if new.get("lean", {}).get("strengthens", {}).get("old_sha256") == lib.digest(was):
            continue  # RegistryPins pins the bridge NEW → OLD
        if new.get("restated", {}).get("from_sha256") == lib.digest(was):
            restated.append(f"RESTATED {ob} lean.{role}.statement: {new['restated']['reason']}")
        else:
            problems.append(f"ratchet R8: {ob} lean.{role}.statement changed without strengthens or restated")
    return problems, restated


def ratchet(base, head, files):
    """R1–R9 of a schema-valid head registry (with its mutant files) against the base Snapshot."""
    old, new = base.registry["obligations"], head["obligations"]
    apps = lambda obligations: {o["app"] for o in obligations.values()}
    lost, grown = apps(old) - apps(new), set(head["uncovered"]) - set(base.registry["uncovered"])
    problems = ([f"ratchet R1: no longer covered {sorted(lost)}"] if lost else []) + (
        [f"ratchet R1: newly uncovered {sorted(grown)}"] if grown else [])
    restated = []
    for ob, o in old.items():
        was = evidence(o, base.mutants.get(ob))
        if ob not in new:
            successor = o.get("superseded_by")
            if not (successor in new and not any(losses(ob, was, evidence(new[successor], files.get(successor))))):
                problems.append(f"ratchet R2: obligation {ob} removed" + (
                    f"; its successor {successor} does not carry its level and evidence" if successor else ""))
            continue
        now = evidence(new[ob], files.get(ob))
        problems += losses(ob, was, now)
        dropped = set(o["not_established"]) - set(new[ob]["not_established"])
        if dropped and not raised(was, now):
            problems.append(f"ratchet R9: {ob} not_established lost {sorted(dropped)} "
                            "without stronger level or evidence")
        changed, notices = statement_changes(ob, o, new[ob])
        problems, restated = problems + changed, restated + notices
    return problems, restated


class BaseProblem(Exception):
    pass


def load_base(root, ref, migrate):
    """(Snapshot of the base, problem). Fails closed: an unresolvable ref, or a base
    file that is present but unreadable or fails its schema (a null document
    included), is a problem. A base with only v1 formal/coverage.json is migrated
    in memory once it has the v1 shape, and the full ratchet applies once the
    migration meets the header and Quint schema; only a commit with neither file
    is the bootstrap case (no ratchet). `migrate` raises ValueError on a v1
    document of that shape that it cannot convert."""
    git = lambda *a: subprocess.run(["git", "-C", str(root), *a], capture_output=True, text=True, encoding="utf-8")
    if git("rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}").returncode != 0:
        return None, f"cannot resolve ratchet base {ref}"
    present = lambda path: git("cat-file", "-e", f"{ref}:{path}").returncode == 0

    def checked(path, value, schema):
        invalid = schema(value)
        if invalid:
            raise BaseProblem(f"invalid ratchet base {ref}:{path}: {'; '.join(invalid)}")
        return value

    def parsed(path, schema):
        """The base's file at path, which is present, parsed and schema-checked."""
        try:
            value = lib.parse(git("show", f"{ref}:{path}").stdout)
        except ValueError as error:
            raise BaseProblem(f"unreadable ratchet base {ref}:{path}: {error}") from None
        return checked(path, value, schema)

    def migrated(v1):
        try:
            registry = migrate(v1)
        except ValueError as error:
            raise BaseProblem(f"cannot migrate ratchet base {ref}:{lib.COVERAGE}: {error}") from None
        return checked(lib.COVERAGE, registry, lib.migrated_problems)

    v1 = not present(lib.REGISTRY)
    if v1 and not present(lib.COVERAGE):
        return None, None
    try:
        registry = (migrated(parsed(lib.COVERAGE, lambda value: lib.V1_COVERAGE(value, "coverage"))) if v1
                    else parsed(lib.REGISTRY, lib.schema_problems))
        paths = {ob: o.get("conformance", {}).get("mutants") for ob, o in registry["obligations"].items()}
        mutants = {ob: parsed(path, lambda value: lib.MUTANT_FILE(value, ob))
                   for ob, path in paths.items() if path and present(path)}
    except BaseProblem as error:
        return None, str(error)
    return Snapshot(registry, mutants, v1), None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[1]))
    parser.add_argument("--base-ref", help="git ref whose registry (or v1 coverage, converted in memory) "
                                           "no evidence may fall below")
    parser.add_argument("--plan", choices=["quint", "sameness", "vectors"],
                        help="quint: one line per Quint check (file main control invariant witness max_steps "
                             "witness_max_steps run_samples run_steps); sameness, vectors: one line of key=value "
                             "fields per obligation that has the block (formal/sameness/check.sh, "
                             "formal/vectors/check.sh)")
    args = parser.parse_args()
    root = Path(args.root).resolve()
    try:
        registry = lib.parse((root / lib.REGISTRY).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        parser.error(f"unreadable {lib.REGISTRY}: {error}")
    if args.plan:
        problems = lib.schema_problems(registry)
        if problems:  # a plan from a malformed registry could silently skip checks
            sys.exit("\n".join(problems))
        if args.plan == "quint":
            for row in lib.quint_plan(registry):
                print(*row)
            return 0
        rows = (lib.sameness_plan if args.plan == "sameness" else lib.vectors_plan)(registry)
        spaced = [f"{row['ob']}: {k} {v!r} holds whitespace" for row in rows for k, v in row.items()
                  if re.search(r"\s", str(v))]
        if spaced:  # a key=value line cannot carry it
            sys.exit("\n".join(spaced))
        for row in rows:
            print(" ".join(f"{k}={v}" for k, v in row.items()))
        return 0
    records = lib.catalog(root)
    base, base_problem = (load_base(root, args.base_ref, partial(migrate.convert, records=records))
                          if args.base_ref else (None, None))
    report = audit(root, registry, records, base)
    problems = ([base_problem] if base_problem else []) + report.problems
    for notice in report.restated:  # a restatement is always visible, never silent
        print(notice, file=sys.stderr)
    covered = report.covered & set(records)
    print(json.dumps({"covered": len(covered), "catalog": len(records),
                      "percent": round(100 * len(covered) / len(records), 1) if records else 0.0,
                      "not_covered": sorted(set(records) - covered), "levels": report.levels,
                      "ratchet": {"base": args.base_ref, "migrated_v1": bool(base and base.migrated),
                                  "mode": "enforced" if base else
                                  ("bootstrap" if args.base_ref and not base_problem else "off")},
                      "refinement_claimed": False, "warnings": report.warnings, "restated": report.restated,
                      "problems": problems}, indent=2))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())

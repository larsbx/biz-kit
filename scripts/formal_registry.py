#!/usr/bin/env python3
"""Formal registry v2 library: parse, schema, catalog, levels, v1 migration, plans.

`formal/registry.json` names, per formal obligation of a Proof Bank catalog
app, the artifacts that check it. This module computes the level the named
evidence supports; `formal_registry_audit.py` compares it with the stated
level and enforces the ratchet. A level says the artifacts exist and are
wired; the CI jobs re-run them. No level claims that the Elixir
implementation refines its model. stdlib only; run with `python3 -I`.
"""
import hashlib
import json
import re
from itertools import takewhile
from pathlib import PurePosixPath

SCHEMA = "biz-kit.formal-registry.v2"
MEANING = ("Per obligation: lean = unbounded proof over a generic model; quint = bounded check at one "
           "instance; sameness = Lean/Quint agreement at that instance (method says exhaustive or sampled); "
           "conformance = the named Elixir surface replays finitely many committed, kernel-certified vectors. "
           "No artifact proves refinement for all histories.")
REGISTRY = "formal/registry.json"
COVERAGE = "formal/coverage.json"
CATALOG = "proof_bank/characterizations/v1/catalog.json"
OBLIGATIONS = "formal/quint/obligations/"
DEFAULT_BUDGETS = {"max_vectors": 400, "max_kernel_seconds": 60, "max_quint_edges": 2000,
                   "max_probe_states": 64, "max_family_runs": 12000}
DEFAULT_STEPS = 6
DEFAULT_RUN = {"samples": 3000, "steps": 25}
DEFAULT_GUARD = "GUARDED"
LEVELS = ("modeled", "dual", "agreed", "conformant", "boundary")
CAPS = {"loose": "agreed", "by_construction": "agreed"}
METHOD_RANK = {"sampled": 0, "depth": 1, "reachable": 2, "local": 2}
# Ranked, but no check runs it: formal_vectors has no depth-bounded family (F2's OD2).
UNIMPLEMENTED_METHODS = frozenset({"depth"})
# A production admission boundary is a judge together with its fold.
BOUNDARIES = (frozenset({"CoopSubstrate.Protocol.Validity.check/2",
                         "CoopSubstrate.Projections.AdmissionGate.handle_event/2"}),)
KILLERS = ("VC_T", "VC_P", "ST", "SEC", "FR", "kernel", "S1", "S2", "S3", "local",
           "quint_verify", "quint_control")
VECTOR_FIELDS = ("vectors", "generator", "kernel_check")
V1_GAP = ("refinement: v1 coverage means the model states and checks the obligation, "
          "not that the Elixir implementation refines the model")


def parse(text):
    """JSON with a duplicate key at any depth rejected. A text merge can add one
    key twice without conflicts (#387/#442); last-key-wins parsing would then
    silently drop an artifact."""
    def unique_object(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"duplicate JSON key: {key}")
            result[key] = value
        return result

    return json.loads(text, object_pairs_hook=unique_object)


def digest(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def catalog(root):
    """{app id: its catalogued first_formal_obligation}."""
    records = json.loads((root / CATALOG).read_text(encoding="utf-8"))["records"]
    return {r["id"]: r["first_formal_obligation"] for r in records}


# Schema (§2.1). A validator maps (value, path) to problems; unknown keys,
# empty strings, non-integers and integers below the minimum are rejected.

def _check(test, expected):
    return lambda value, at: [] if test(value) else [f"{at}: expected {expected}"]


def _regex(pattern, expected):
    compiled = re.compile(pattern)
    return _check(lambda v: isinstance(v, str) and compiled.fullmatch(v) is not None, expected)


def integer(low=1):
    return _check(lambda v: type(v) is int and v >= low, f"an integer >= {low}")


def const(value):
    return _check(lambda v: type(v) is type(value) and v == value, json.dumps(value))


def choice(*values):
    return _check(lambda v: isinstance(v, str) and v in values, "one of " + ", ".join(values))


def path(suffix=""):
    def safe(v):
        return (isinstance(v, str) and v.endswith(suffix) and v != suffix
                and not PurePosixPath(v).is_absolute() and ".." not in PurePosixPath(v).parts)
    return _check(safe, f"a relative {suffix + ' ' if suffix else ''}path")


def array(item, nonempty=True, unique=True):
    def check(value, at):
        if not isinstance(value, list):
            return [f"{at}: expected an array"]
        if nonempty and not value:
            return [f"{at}: expected a non-empty array"]
        seen = [json.dumps(x, sort_keys=True) for x in value]
        dupes = sorted({s for s in seen if seen.count(s) > 1}) if unique else []
        return ([f"{at}: duplicate item {d}" for d in dupes]
                + [p for i, x in enumerate(value) for p in item(x, f"{at}[{i}]")])
    return check


def mapping(key, item):
    def check(value, at):
        if not isinstance(value, dict):
            return [f"{at}: expected an object"]
        return [p for k, v in value.items() for p in key(k, f"{at} key {k}") + item(v, f"{at}.{k}")]
    return check


def record(required, optional=None, rules=(), closed=True):
    """An object with these keys, and only these unless open; `rules` relate its fields once they are valid."""
    fields = {**required, **(optional or {})}

    def check(value, at):
        if not isinstance(value, dict):
            return [f"{at}: expected an object"]
        problems = ([f"{at}: unknown key {k}" for k in value if closed and k not in fields]
                    + [f"{at}: missing key {k}" for k in required if k not in value]
                    + [p for k, v in value.items() if k in fields for p in fields[k](v, f"{at}.{k}")])
        return problems or [f"{at}: {p}" for rule in rules for p in rule(value)]
    return check


def variant(**alternatives):
    def check(value, at):
        if not (isinstance(value, dict) and len(value) == 1 and set(value) <= set(alternatives)):
            return [f"{at}: expected exactly one of {', '.join(alternatives)}"]
        [(key, v)] = value.items()
        return alternatives[key](v, f"{at}.{key}")
    return check


def anything(value, at):
    return []


text = _check(lambda v: isinstance(v, str) and v != "", "a non-empty string")
boolean = _check(lambda v: type(v) is bool, "a boolean")
ident = _regex(r"[A-Za-z_][A-Za-z0-9_]*", "an identifier")
qualname = _regex(r"[A-Za-z_][\w'!?]*(?:\.[A-Za-z_][\w'!?]*)*", "a qualified Lean name")
module_name = _regex(r"[A-Z][A-Za-z0-9]*", "a Lean module name")
hex64 = _regex(r"[0-9a-f]{64}", "a sha256 hex digest")
obligation_id = _regex(r"[a-z0-9][a-z0-9_-]*\.[a-z0-9_]+", "an obligation id <app>.<name>")
mutant_id = _regex(r"[A-Za-z0-9][A-Za-z0-9_.-]*", "a mutant id")
surface_entry = _regex(r"(?:[A-Z]\w*\.)+[a-z_]\w*[?!]?/\d+", "<Elixir.Module>.<fun>/<arity>")
instance = _regex(r"I\d+", "an instance name I0, I1, ...")


def _method_field(key, method):
    def rule(s):
        if s["method"] == method and key not in s:
            return [f"method {method} needs {key}"]
        return [f"{key} belongs only to method {method}"] if s["method"] != method and key in s else []
    return rule


def _kind_fields(c):
    kind = "vector" if c["kind"] == "vectors" else "static"
    wanted, foreign = ((VECTOR_FIELDS, ("static_checks",)) if kind == "vector"
                       else (("static_checks",), VECTOR_FIELDS))
    return ([f"{kind} conformance needs {k}" for k in wanted if k not in c]
            + [f"{kind} conformance takes no {k}" for k in foreign if k in c])


def names_boundary(surface):
    return any(boundary <= set(surface) for boundary in BOUNDARIES)


def _boundary_flag(c):
    names = names_boundary(c["surface"])
    return ([] if c["boundary"] == names else
            [f"boundary is {json.dumps(c['boundary'])} but the surface names {'a' if names else 'no'} "
             "registered boundary"])


def _catalog_role(o):
    first, pinned = o["catalog_role"] == "first_formal_obligation", "catalog_obligation_sha256" in o
    return (["a first_formal_obligation entry needs catalog_obligation_sha256"] if first and not pinned else
            ["catalog_obligation_sha256 belongs only to a first_formal_obligation entry"] if pinned and not first
            else [])


def _lean_mirrors(o):
    """The 'only if' half of §2.1's 'required iff' rules: lean.witnesses and
    lean.control name Quint artifacts, lean.locality serves the local method.
    The 'if' half is a level prerequisite (§2.2)."""
    lean, q = o.get("lean"), o.get("quint", {})
    if not lean:
        return []
    return ([f"lean.witnesses names {w}, which is not a Quint witness"
             for w in sorted(set(lean["witnesses"]) - set(q.get("witnesses", ())))]
            + (["lean.control needs quint.control"] if "control" in lean and "control" not in q else [])
            + (["lean.locality belongs only to sameness method local"]
               if "locality" in lean and o.get("sameness", {}).get("method") != "local" else []))


THEOREM = record({"name": qualname, "statement": text})
QUINT = record(
    {"file": path(".qnt"), "spec": ident, "main": ident, "invariant": ident, "witnesses": array(ident),
     "max_steps": integer()},
    {"control": ident, "guard_const": ident, "witness_max_steps": integer(),
     "run": record({"samples": integer(), "steps": integer()})})
LEAN = record(
    {"modules": array(module_name), "model_theorem": THEOREM, "witnesses": mapping(ident, qualname)},
    {"bridge_theorem": THEOREM, "also": array(qualname, nonempty=False), "control": qualname,
     "locality": record({"step": qualname, "obligation": qualname}),
     "strengthens": record({"old_sha256": hex64, "bridge": qualname})})
SAMENESS = record(
    {"method": choice(*METHOD_RANK), "instance": const("I0"), "model": ident,
     "quotes": array(record({"lean": qualname, "quint": ident})), "edges": record({"max": integer()}),
     "itf": record({k: integer() for k in ("seed", "traces", "steps", "control_traces")}),
     "predicates": array(ident), "certificates": array(choice("witnesses", "control"))},
    {"depth": integer(), "max_states": integer(), "reason": text},
    rules=(_method_field("depth", "depth"), _method_field("reason", "sampled")))
CONFORMANCE = record(
    {"kind": choice("vectors", "static"), "boundary": boolean, "surface": array(surface_entry),
     "test": path("_test.exs"), "mutants": path(".json"),
     "min": record({"vectors": integer(), "steps": integer(), "probe_states": integer(),
                    "verdict_classes": array(text)})},
    {"vectors": path(".vec"), "generator": array(text, unique=False),
     "kernel_check": record({"module": module_name, "theorem": qualname}), "instances": array(instance),
     "ghosts": array(text, nonempty=False), "frame_types": array(text, nonempty=False),
     "types_reviewed_sha256": hex64,
     "budget_override": record({"reason": text}, {"max_vectors": integer(), "max_kernel_seconds": integer()}),
     "static_checks": array(record({"kind": choice("xref_absence", "constant_output"), "spec": text}))},
    rules=(_kind_fields, _boundary_flag))
OBLIGATION = record(
    {"app": text, "catalog_role": choice("first_formal_obligation", "additional"), "statement": text,
     "level": choice(*LEVELS), "model_fit": choice("faithful", "abstracted", "loose", "by_construction"),
     "vacuous_conjuncts": array(record({"model": choice("quint", "lean"), "conjunct": text,
                                        "mutant": mutant_id, "enforced_by": mutant_id}), nonempty=False),
     "not_established": array(text)},
    {"catalog_obligation_sha256": hex64, "quint": QUINT, "lean": LEAN, "sameness": SAMENESS,
     "conformance": CONFORMANCE, "superseded_by": obligation_id,
     "restated": record({"from_sha256": hex64, "reason": text})},
    rules=(_catalog_role, _lean_mirrors))
REGISTRY_SCHEMA = record(
    {"schema": const(SCHEMA), "meaning": const(MEANING), "refinement_claimed": const(False),
     "budgets": record({k: integer() for k in DEFAULT_BUDGETS}),
     "obligations": mapping(obligation_id, anything), "uncovered": array(text, nonempty=False)})
MUTANT_FILE = record(
    {"obligation": obligation_id,
     "guards": array(record({"model": choice("quint", "lean"), "conjunct": text}, {"sites": array(text)}),
                     nonempty=False),
     "mutants": array(record(
         {"id": mutant_id, "kind": choice("code", "adapter", "quint", "lean", "conjunct"), "target": path(),
          "anchor": text, "replacement": text,
          "expect": variant(killed_by=choice(*KILLERS), equivalent=text, model_gap=text)},
         {"guard": integer(0)}))})


def schema_problems(registry):
    """The registry's header problems, or else every obligation's schema problems."""
    return (REGISTRY_SCHEMA(registry, "registry")
            or [p for ob, o in registry["obligations"].items() for p in OBLIGATION(o, ob)])


# Levels (§2.2), computed from a schema-valid obligation and its mutant file.

def killed(mutants):
    return {m["id"]: m for m in mutants["mutants"] if "killed_by" in m["expect"]} if mutants else {}


def _modeled(o, mutants):
    return "quint" in o or "lean" in o


def _dual(o, mutants):
    q, lean = o.get("quint"), o.get("lean")
    return (bool(q and lean) and set(lean["witnesses"]) >= set(q["witnesses"])
            and ("control" in lean or "control" not in q))


METHOD_NEEDS = {"local": lambda o: "locality" in o["lean"],
                "reachable": lambda o: "max_states" in o["sameness"],
                "depth": lambda o: "max_states" in o["sameness"],
                "sampled": lambda o: "reason" in o["sameness"]}


def _agreed(o, mutants):
    q, s = o["quint"], o.get("sameness")
    return (bool(s) and set(s["predicates"]) >= {q["invariant"], *q["witnesses"]}
            and set(s["certificates"]) >= {"witnesses", *(["control"] if "control" in q else [])}
            and METHOD_NEEDS[s["method"]](o))


def _enforces(m):
    """A code mutant that VC_T kills: the evidence that a vacuous conjunct's rule is enforced."""
    return m is not None and m["kind"] == "code" and m["expect"].get("killed_by") == "VC_T"


def _conformant(o, mutants):
    c, dead = o.get("conformance"), killed(mutants)
    multi_type = bool(c and (c.get("frame_types") or names_boundary(c["surface"])))
    return (bool(c) and c["kind"] == "vectors" and mutants is not None
            and all(any(m["kind"] == "code" and m.get("guard") == i for m in dead.values())
                    for i in range(len(mutants["guards"])))
            and sum(m["kind"] == "adapter" for m in dead.values()) >= 3
            and all(_enforces(dead.get(v["enforced_by"])) for v in o["vacuous_conjuncts"])
            and ("types_reviewed_sha256" in c or not multi_type))


def _boundary(o, mutants):
    return names_boundary(o["conformance"]["surface"])


RUNGS = (_modeled, _dual, _agreed, _conformant, _boundary)


def level(o, mutants=None):
    """The highest level whose rung and every rung below it hold (None without an
    artifact), capped last by model_fit. The dynamic part of each rung (checks
    pass, classifier, fresh and kernel-checked vectors, receipts, pins) is
    enforced by the CI job that runs it."""
    reached = sum(1 for _ in takewhile(lambda rung: rung(o, mutants), RUNGS))
    if not reached:
        return None
    supported = LEVELS[reached - 1]
    return min(supported, CAPS.get(o["model_fit"], supported), key=LEVELS.index)


def label(o, computed):
    static = computed == "agreed" and o.get("conformance", {}).get("kind") == "static"
    return f"{computed} (static conformance)" if static else computed


# v1 migration (§2.6): the grouping that formal_registry_migrate.convert names and seeds,
# used in memory while a ratchet base still carries v1.

# The v1 shape migrate_v1 reads: required keys and types only, other keys ignored as v1
# did. The v2 rules of the result (identifiers, max_steps >= 1) are migrated_problems.
string = _check(lambda v: isinstance(v, str), "a string")
V1_LEAN = record({"lean": string, "theorem": string}, closed=False)
V1_QUINT = record({"quint": string, "invariant": string, "witness": string},
                  {"main": string, "control": string}, closed=False)


def _v1_entry(entry, at):
    """A Lean entry (it names `lean`, as for v1) or a Quint entry."""
    return (V1_LEAN if isinstance(entry, dict) and "lean" in entry else V1_QUINT)(entry, at)


V1_COVERAGE = record({"covered": mapping(anything, array(_v1_entry, nonempty=False, unique=False)),
                      "uncovered": array(string, nonempty=False, unique=False)}, closed=False)


def _v1_artifact(app, entry):
    if "lean" in entry:
        return (f"{app}.{entry['theorem'].rsplit('.', 1)[-1]}", "lean",
                {"modules": [entry["lean"]], "model_theorem": {"name": f"{entry['lean']}.{entry['theorem']}"},
                 "witnesses": {}})
    main = entry.get("main") or PurePosixPath(entry["quint"]).stem
    quint = {"file": entry["quint"], "spec": f"{main}_spec" if "main" in entry else main, "main": main,
             **({"control": entry["control"]} if "control" in entry else {}),
             "invariant": entry["invariant"], "witnesses": [], "max_steps": entry.get("max_steps", DEFAULT_STEPS)}
    return f"{app}.{main}", "quint", quint


def _v1_obligation(app, entry, first, records):
    o = {"app": app, "catalog_role": "first_formal_obligation" if first else "additional",
         "statement": entry.get("note") or records.get(app) or f"{app}: v1 coverage entry",
         "level": "modeled", "model_fit": "abstracted", "vacuous_conjuncts": [], "not_established": [V1_GAP]}
    return o | {"catalog_obligation_sha256": digest(records[app])} if first and app in records else o


def migrate_v1(v1, records):
    """The v1 coverage document, of the V1_COVERAGE shape, as a v2 registry, every
    obligation at `modeled`.

    Quint entries sharing (file, main, control, invariant) become one obligation
    whose witnesses are their union; each Lean entry becomes a lean block (its
    statement is not pinned in v1). An app's first v1 entry is its
    first_formal_obligation. Ids are <app>.<main, file stem or theorem>. Two
    entries that would share an id but not a check raise ValueError, the only
    exception a document of that shape raises."""
    obligations = {}
    for app, entries in v1["covered"].items():
        for index, entry in enumerate(entries):
            ob, kind, block = _v1_artifact(app, entry)
            o = obligations.setdefault(ob, _v1_obligation(app, entry, index == 0, records) | {kind: block})
            if kind not in o or {**o[kind], "witnesses": None} != {**block, "witnesses": None}:
                raise ValueError(f"v1 entries of {ob} differ in more than their witness")
            if kind == "quint" and entry["witness"] not in o["quint"]["witnesses"]:
                o["quint"]["witnesses"].append(entry["witness"])
    return {"schema": SCHEMA, "meaning": MEANING, "refinement_claimed": False,
            "budgets": dict(DEFAULT_BUDGETS), "obligations": obligations, "uncovered": list(v1["uncovered"])}


def migrated_problems(registry):
    """The header and Quint schema problems of a migrated registry: what the ratchet reads
    of a v1 base, whose holes (U2) the v1 audit accepted. v1 pins no Lean statement, so a
    migrated lean block cannot meet the full schema."""
    return (REGISTRY_SCHEMA(registry, "registry")
            or [p for ob, o in registry["obligations"].items() if "quint" in o
                for p in QUINT(o["quint"], f"{ob}.quint")])


# Plans (§2.4 A14).

def quint_plan(registry):
    """One row per distinct Quint check: the v1 tuple (file, main, control or -,
    invariant, witness, max_steps), then the witness's Apalache depth and the
    `quint run` samples and steps."""
    rows = set()
    for q in (o["quint"] for o in registry["obligations"].values() if "quint" in o):
        run = {**DEFAULT_RUN, **q.get("run", {})}
        rows |= {(q["file"], q["main"], q.get("control", "-"), q["invariant"], witness, q["max_steps"],
                  q.get("witness_max_steps", q["max_steps"]), run["samples"], run["steps"])
                 for witness in q["witnesses"]}
    return sorted(rows)


def sameness_plan(registry):
    """One row per obligation with a sameness block: what formal/sameness/check.sh runs. S3 pins
    each witness's and the control's registered Lean theorem to the proposition it certifies; S1
    reads the edges of the committed vector file, once vector conformance names one."""
    return [{"ob": ob, "file": q["file"], "spec": q["spec"], "main": q["main"], "control": q.get("control", "-"),
             "guard": q.get("guard_const", DEFAULT_GUARD), "invariant": q["invariant"],
             "witnesses": ",".join(q["witnesses"]), "witness_max_steps": q.get("witness_max_steps", q["max_steps"]),
             "method": s["method"], "depth": s.get("depth", "-"), "max_states": s.get("max_states", "-"),
             "model": s["model"], "edges": s["edges"]["max"], "family_runs": registry["budgets"]["max_family_runs"],
             **{k: s["itf"][k] for k in ("seed", "traces", "steps", "control_traces")},
             "predicates": ",".join(s["predicates"]), "certificates": ",".join(s["certificates"]),
             "lean_witnesses": ",".join(f"{w}:{name}" for w, name in lean["witnesses"].items()),
             "lean_control": lean.get("control", "-"), "vectors": c["vectors"] if c.get("kind") == "vectors" else "-"}
            for ob, o in sorted(registry["obligations"].items())
            for q, s, lean, c in [(o.get("quint"), o.get("sameness"), o.get("lean", {"witnesses": {}}),
                                   o.get("conformance", {}))] if q and s]


def vectors_plan(registry):
    """One row per obligation with vector conformance: what formal/vectors/check.sh and
    sync_reader.sh read. kernel_seconds is the link's max_kernel_seconds, its budget_override's
    else the registry's: a kernel module's build may take the sum over the links it checks."""
    return [{"ob": ob, "app": o["app"], "vectors": c["vectors"], "test": c["test"],
             "kernel_module": c["kernel_check"]["module"], "kernel_theorem": c["kernel_check"]["theorem"],
             "generator": ",".join(c["generator"]),
             "kernel_seconds": c.get("budget_override", {}).get("max_kernel_seconds",
                                                                registry["budgets"]["max_kernel_seconds"])}
            for ob, o in sorted(registry["obligations"].items())
            for c in [o.get("conformance")] if c and c["kind"] == "vectors"]


def conformance_plan(registry):
    """One row per obligation with a conformance link: the test the conformance job runs in its app."""
    return [{"ob": ob, "app": o["app"], "kind": o["conformance"]["kind"], "test": o["conformance"]["test"]}
            for ob, o in sorted(registry["obligations"].items()) if "conformance" in o]

"""Registry v2: the ported v1 audit tests, then schema, scoping, levels and ratchet."""
import hashlib
import json
import subprocess
import sys
import unittest
from copy import deepcopy
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
from tempfile import TemporaryDirectory

source = Path(__file__).resolve().parents[1] / "formal_registry_audit.py"
spec = spec_from_file_location("formal_registry_audit", source)
module = module_from_spec(spec)
spec.loader.exec_module(module)
lib = module.lib
ci = module.proof_ci()


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


RECORDS = {"a": "A keeps its books", "b": "B keeps its keys apart", "c": "C is not modelled"}
LEAN = """namespace Good
theorem good_safe : True := trivial
theorem bridge_safe : True := trivial
theorem witness_reachable : True := trivial
theorem control_violates : True := trivial
/-- Quint `step`, reindented:
```quint
action step = all {
      not(GUARDED) or x >= 0,
      val y = x
      x' = y
    }
``` -/
def step_shape : Nat := 0
theorem obligation_local : True := trivial
theorem stronger : True := trivial
end Good
"""
QUINT = """// A brace in a comment must not end the module: {
module m_spec {
  const GUARDED: bool
  var x: int
  action init = x' = 0
  action step = all {
    not(GUARDED) or x >= 0,
    val y = x
    x' = y
  }
  action deep = all {
    any {
      val z = x
      all { x' = z }
    }
  }
  pure def twice(a: int): int =
    val sum = a + a
    sum
  val label = "}"
  val obligation = x >= 0
  val obligationWitness = x != 0
  val otherWitness = x != 1
  // val lineCommentWitness = x != 2
  /* retired:
  val blockCommentWitness = x != 3 */
}
module m { import m_spec(GUARDED = true).* }
module m_control { import m_spec(GUARDED = false).* }
module m_retired {
  // import m_spec(GUARDED = true).*
}
module m_qualified { import m_spec(GUARDED = true) as S }
module other {
  val elsewhere = x == 2
}
"""
# Unindented: only the braces tell the val two blocks deep from a declaration.
SINGLE = ("module single {\nvar n: int\nval safe = n >= 0\nval launchWitness = n == 0\n"
          "action step = all {\nany {\nval deep = n\nall { n' = deep }\n}\n}\n}\n")
BOUNDARY = ["CoopSubstrate.Protocol.Validity.check/2",
            "CoopSubstrate.Projections.AdmissionGate.handle_event/2"]
# Two vectors whose fenced steps take both of FULL's verdict classes: v1's `pre` step is unfenced.
VECTORS = """# biz-kit.vectors.v2 obligation=b.full spec=Good.spec
# generator=formal_vectors gen b.full
# regenerate with `lake exe formal_vectors gen b.full`; never edit
alpha I0 claim k1
code o ok
code h fence holder_key_reuse
vector v0 guarded plain I0
step claim k1 => ok
+ b k1
probe h
inv true
b k1
end
vector v1 guarded plain I0
pre claim k1 => ok
+ b k1
step claim k1 => fence holder_key_reuse
inv false
b k1
end
"""
READER = "defmodule FormalVectors do\nend\n"
# A link's test: it replays its file through FormalVectors.replay/2; the comment holds the adapter mutants' anchors.
REPLAY_TEST = ('defmodule B.VectorsTest do\n  @vectors Path.expand("../fixtures/formal/b.vec", __DIR__)\n'
               "  FormalVectors.replay(@vectors, __MODULE__)\n  # gamma_one alpha_one rho_one rho_two\nend\n")
# A Lean project formal/lean/proof_ci.py's inventory accepts: one proof module, the vector
# libraries and the helpers.
VECTOR_LIBS, EXE_ROOTS = sorted(ci["VECTOR_LIBS"]), sorted(ci["EXE_ROOTS"])
FILES = {
    "formal/lean/BizKitGood.lean": LEAN,
    "formal/lean/lakefile.toml": 'defaultTargets = ["BizKitGood"]\n' + "".join(
        f'\n[[lean_lib]]\nname = "{m}"\n' for m in ["BizKitGood", *VECTOR_LIBS]) + "".join(
        f'\n[[lean_exe]]\nname = "tool"\nroot = "{r}"\n' for r in EXE_ROOTS),
    **{f"formal/lean/{name}": "" for name in sorted(ci["HELPERS"]) + [f"{m}.lean" for m in VECTOR_LIBS + EXE_ROOTS]},
    f"formal/lean/{module.CONFORMANCE_ROOT}.lean": "".join(
        f"import {m}\n" for m in VECTOR_LIBS if m != module.CONFORMANCE_ROOT),
    "formal/quint/m.qnt": QUINT,
    "formal/quint/single.qnt": SINGLE,
    "formal/vectors/formal_vectors.ex": READER,
    "apps/b/lib/b.ex": ("defmodule B do\n  def rule_one, do: :one\n  def rule_two, do: :two\n\n"
                        "  def check(%{type: type} = env, {gate, _}) when is_binary(type) do\n    {env, gate}\n"
                        "  end\nend\n"),
    "apps/coop/lib/coop/validity.ex": ("defmodule CoopSubstrate.Protocol.Validity do\n"
                                       "  def check(env, gate, opts \\\\ []) do\n    {env, gate, opts}\n  end\nend\n"),
    "apps/coop/lib/coop/gate.ex": ("defmodule CoopSubstrate.Projections.AdmissionGate do\n"
                                   "  def handle_event(\n        env,\n        gate\n      ) do\n"
                                   "    {env, gate}\n  end\nend\n"),
    "apps/b/test/formal/b_vectors_test.exs": REPLAY_TEST,
    "apps/b/test/formal/formal_vectors.ex": READER,
    "apps/b/test/fixtures/formal/b.vec": VECTORS,
}

QUINT_BLOCK = {"file": "formal/quint/m.qnt", "spec": "m_spec", "main": "m", "control": "m_control",
               "invariant": "obligation", "witnesses": ["obligationWitness"], "max_steps": 6}
LEAN_BLOCK = {"modules": ["BizKitGood"], "model_theorem": {"name": "Good.good_safe", "statement": "True"},
              "witnesses": {}}
DUAL_LEAN = {**LEAN_BLOCK, "bridge_theorem": {"name": "Good.bridge_safe", "statement": "True ∧ True"},
             "witnesses": {"obligationWitness": "Good.witness_reachable"},
             "control": "Good.control_violates",
             "locality": {"step": "Good.step_shape", "obligation": "Good.obligation_local"}}
SAMENESS = {"method": "local", "instance": "I0", "model": "M",
            "quotes": [{"lean": "Good.step_shape", "quint": "step"}], "edges": {"max": 10},
            "itf": {"seed": 1, "traces": 10, "steps": 5, "control_traces": 2},
            "predicates": ["obligation", "obligationWitness"], "certificates": ["witnesses", "control"]}
CONFORMANCE = {"kind": "vectors", "boundary": True, "surface": [*BOUNDARY, "B.check/2"],
               "test": "apps/b/test/formal/b_vectors_test.exs",
               "vectors": "apps/b/test/fixtures/formal/b.vec",
               "generator": ["formal_vectors", "gen", "b.full"],
               "kernel_check": {"module": "BizKitKeyFenceCheck", "theorem": "Good.vectors_hold"},
               "instances": ["I0", "I1"], "frame_types": ["noted"], "types_reviewed_sha256": "0" * 64,
               "min": {"vectors": 10, "steps": 50, "probe_states": 4,
                       "verdict_classes": ["ok", "fence holder_key_reuse"]},
               "mutants": "formal/mutants/b.full.json"}


def mutant(id, kind, anchor, expect, **extra):
    target = "apps/b/lib/b.ex" if kind == "code" else "apps/b/test/formal/b_vectors_test.exs"
    return {"id": id, "kind": kind, "target": target, "anchor": anchor, "replacement": "nil",
            "expect": expect, **extra}


MUTANTS = {"obligation": "b.full", "guards": [{"model": "quint", "conjunct": "free"}],
           "mutants": [mutant("E1", "code", "rule_one", {"killed_by": "VC_T"}, guard=0),
                       mutant("E2", "code", "rule_two", {"equivalent": "rule two is never reached"}),
                       mutant("A1", "adapter", "gamma_one", {"killed_by": "SEC"}),
                       mutant("A2", "adapter", "alpha_one", {"killed_by": "ST"}),
                       mutant("A3", "adapter", "rho_one", {"killed_by": "VC_T"})]}


def obligation(app="b", first=False, level="modeled", **blocks):
    o = {"app": app, "catalog_role": "first_formal_obligation" if first else "additional",
         "statement": f"{app} obligation", "level": level, "model_fit": "abstracted",
         "vacuous_conjuncts": [], "not_established": ["refinement for all histories"], **blocks}
    return {**o, "catalog_obligation_sha256": sha(RECORDS[app])} if first else o


def registry(**obligations):
    return {"schema": lib.SCHEMA, "meaning": lib.MEANING, "refinement_claimed": False,
            "budgets": dict(lib.DEFAULT_BUDGETS), "obligations": obligations, "uncovered": ["c"]}


BASIC = {"a.good": obligation("a", first=True, lean=LEAN_BLOCK),
         "b.m": obligation("b", first=True, quint=QUINT_BLOCK)}
FULL = obligation(level="boundary", quint=QUINT_BLOCK, lean=DUAL_LEAN, sameness=SAMENESS,
                  conformance=CONFORMANCE)
# FULL with method reachable or depth: formal_vectors has no quint-reach, their family, before F2.
REFUSED_METHOD = "b.full: sameness method {} is not implemented yet: formal_vectors has no quint-reach"


class Fixture(unittest.TestCase):
    def setUp(self):
        self.dir = TemporaryDirectory()
        self.root = Path(self.dir.name)
        for path, text in FILES.items():
            self.write(path, text)
        self.write("formal/mutants/b.full.json", json.dumps(MUTANTS))
        self.registry = registry(**deepcopy(BASIC))

    def tearDown(self):
        self.dir.cleanup()

    def write(self, path, text):
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).write_text(text)

    def audit(self, reg=None, base=None):
        return module.audit(self.root, reg or self.registry, RECORDS, base)

    def problems(self, reg=None, base=None):
        return str(self.audit(reg, base).problems)

    def with_ob(self, ob, o):
        return {**self.registry, "obligations": {**self.registry["obligations"], ob: o}}

    def edit(self, ob, change, reg=None):
        reg = deepcopy(reg or self.registry)
        change(reg["obligations"][ob])
        return reg


class AuditTest(Fixture):
    """The nine v1 AuditTest cases on v2 fields."""

    def test_consistent_registry_passes(self):
        report = self.audit()
        self.assertEqual(([], []), (report.problems, report.warnings))
        self.assertEqual({"a", "b"}, report.covered)
        self.assertEqual({"a.good": "modeled", "b.m": "modeled"}, report.levels)

    def test_every_catalog_app_is_accounted_for_exactly_once(self):
        self.assertIn("unaccounted: ['c']", self.problems({**self.registry, "uncovered": []}))
        both = {**self.registry, "uncovered": ["a", "c"]}
        self.assertIn("both covered and uncovered: ['a']", self.problems(both))
        extra = {**self.registry, "uncovered": ["c", "zz"]}
        self.assertIn("not in the catalog: ['zz']", self.problems(extra))

    def test_lean_theorem_must_exist_in_a_module_of_the_proof_inventory(self):
        missing = self.edit("a.good", lambda o: o["lean"]["model_theorem"].update(name="Good.absent"))
        self.assertIn("a.good: Lean name Good.absent not declared in formal/lean/BizKitGood.lean",
                      self.problems(missing))
        self.write("formal/lean/lakefile.toml", FILES["formal/lean/lakefile.toml"].replace('["BizKitGood"]', "[]", 1))
        self.assertEqual(["a.good: invalid Lean proof inventory: Lake targets, libraries and proof sources "
                          "must agree exactly"], self.audit().problems)
        gone = self.edit("a.good", lambda o: o["lean"].update(modules=["Gone"]))
        self.assertIn("a.good: missing Lean module Gone", self.problems(gone))

    def test_quint_invariant_and_witness_must_be_declared(self):
        absent = self.edit("b.m", lambda o: o["quint"].update(invariant="absent"))
        self.assertIn("b.m: val absent not declared in module m_spec of formal/quint/m.qnt",
                      self.problems(absent))
        none = self.edit("b.m", lambda o: o["quint"].update(witnesses=[]))
        self.assertIn("b.m.quint.witnesses: expected a non-empty array", self.problems(none))
        for file in ("../m.qnt", "formal/../m.qnt", str(self.root / "formal/quint/m.qnt"), ".qnt"):
            with self.subTest(file=file):
                unsafe = self.edit("b.m", lambda o: o["quint"].update(file=file))
                self.assertIn("b.m.quint.file: expected a relative .qnt path", self.problems(unsafe))
        gone = self.edit("b.m", lambda o: o["quint"].update(file="formal/quint/gone.qnt"))
        self.assertIn("b.m: missing file formal/quint/gone.qnt", self.problems(gone))

    def test_obligation_needs_an_artifact(self):
        empty = self.edit("a.good", lambda o: o.pop("lean"))
        self.assertIn("a.good: an obligation needs a quint or lean block", self.problems(empty))

    def test_ratchet_uncovered_may_only_shrink(self):
        base = {**self.registry, "obligations": {"a.good": self.registry["obligations"]["a.good"]},
                "uncovered": ["b", "c"]}
        self.assertEqual([], self.audit(base=module.Snapshot(base, {})).problems)
        regressed = {**base, "uncovered": ["a", "c"], "obligations": {"b.m": BASIC["b.m"]}}
        problems = self.problems(regressed, base=module.Snapshot(self.registry, {}))
        self.assertIn("ratchet R1: newly uncovered ['a']", problems)
        self.assertIn("ratchet R1: no longer covered ['a']", problems)

    def test_quint_main_and_control_modules_must_exist(self):
        bad = self.edit("b.m", lambda o: o["quint"].update(main="nope", control="gone"))
        problems = self.problems(bad)
        self.assertIn("b.m: module nope not declared in formal/quint/m.qnt", problems)
        self.assertIn("b.m: module gone not declared in formal/quint/m.qnt", problems)
        swapped = self.edit("b.m", lambda o: o["quint"].update(main="m_control", control="m"))
        problems = self.problems(swapped)
        self.assertIn("b.m: module m_control does not import m_spec(GUARDED = true).*", problems)
        self.assertIn("b.m: module m does not import m_spec(GUARDED = false).*", problems)
        for main in ("m_retired", "m_qualified"):  # a commented import; a qualified one brings no names
            with self.subTest(main=main):
                unimported = self.edit("b.m", lambda o: o["quint"].update(main=main))
                self.assertIn(f"b.m: module {main} does not import m_spec(GUARDED = true).*",
                              self.problems(unimported))
        single = {"file": "formal/quint/single.qnt", "spec": "single", "main": "single",
                  "invariant": "safe", "witnesses": ["launchWitness"], "max_steps": 6}
        self.assertEqual([], self.audit(self.edit("b.m", lambda o: o.update(quint=single))).problems)

    def test_obligation_models_require_a_negative_control(self):
        self.write("formal/quint/obligations/m.qnt", QUINT)
        moved = self.edit("b.m", lambda o: o["quint"].update(file="formal/quint/obligations/m.qnt"))
        self.assertEqual([], self.audit(moved).problems)
        moved["obligations"]["b.m"]["quint"].pop("control")
        self.assertIn("b.m: an obligation model needs a negative control module", self.problems(moved))

    def test_quint_plan_lists_each_check_once(self):
        twice = self.with_ob("b.twin", obligation(quint=QUINT_BLOCK))
        self.assertEqual([("formal/quint/m.qnt", "m", "m_control", "obligation", "obligationWitness",
                           6, 6, 3000, 25)], lib.quint_plan(twice))
        deeper = self.edit("b.m", lambda o: o["quint"].update(max_steps=8))
        self.assertEqual([("formal/quint/m.qnt", "m", "m_control", "obligation", "obligationWitness",
                           8, 8, 3000, 25)], lib.quint_plan(deeper))
        wide = self.edit("b.m", lambda o: o["quint"].update(
            witnesses=["obligationWitness", "otherWitness"], witness_max_steps=9,
            run={"samples": 10, "steps": 4}))
        wide["obligations"]["b.m"]["quint"].pop("control")
        self.assertEqual([("formal/quint/m.qnt", "m", "-", "obligation", w, 6, 9, 10, 4)
                          for w in ("obligationWitness", "otherWitness")], lib.quint_plan(wide))

    def test_sameness_and_vectors_plans_list_each_linked_obligation(self):
        full = self.with_ob("b.full", deepcopy(FULL))
        self.assertEqual([{
            "ob": "b.full", "file": "formal/quint/m.qnt", "spec": "m_spec", "main": "m", "control": "m_control",
            "guard": "GUARDED", "invariant": "obligation", "witnesses": "obligationWitness",
            "witness_max_steps": 6, "method": "local", "depth": "-", "max_states": "-", "model": "M",
            "edges": 10, "family_runs": 12000, "seed": 1, "traces": 10, "steps": 5, "control_traces": 2,
            "predicates": "obligation,obligationWitness", "certificates": "witnesses,control",
            "lean_witnesses": "obligationWitness:Good.witness_reachable", "lean_control": "Good.control_violates",
            "vectors": "apps/b/test/fixtures/formal/b.vec"}],
            lib.sameness_plan(full))
        self.assertEqual([{
            "ob": "b.full", "app": "b", "vectors": "apps/b/test/fixtures/formal/b.vec",
            "test": "apps/b/test/formal/b_vectors_test.exs", "kernel_module": "BizKitKeyFenceCheck",
            "kernel_theorem": "Good.vectors_hold", "generator": "formal_vectors,gen,b.full"}],
            lib.vectors_plan(full))
        deep = self.edit("b.full", lambda o: (o["quint"].update(guard_const="FENCED", witness_max_steps=9),
                                              o["quint"].pop("control"),
                                              o["sameness"].update(method="depth", depth=4, max_states=50)),
                         full)
        deep["obligations"]["b.full"]["lean"].pop("control")
        [row] = lib.sameness_plan(deep)
        self.assertEqual(("FENCED", "-", 9, "depth", 4, 50, "-"), tuple(row[k] for k in (
            "guard", "control", "witness_max_steps", "method", "depth", "max_states", "lean_control")))
        static = self.edit("b.full", lambda o: o.update(conformance={**CONFORMANCE, "kind": "static"}), full)
        self.assertEqual(([], []), (lib.sameness_plan(self.registry), lib.vectors_plan(static)))
        unlinked = self.edit("b.full", lambda o: o.pop("conformance"), full)
        self.assertEqual(["-", "-"], [row["vectors"] for reg in (static, unlinked) for row in lib.sameness_plan(reg)])


class QuotesTest(Fixture):
    """A7: each sameness quote pairs a ```quint block of a Lean declaration's doc comment with the
    Quint definition it transliterates, equal but for whitespace and Quint comments: a tripwire
    that forces re-review when either side changes, never evidence of sameness."""

    def setUp(self):
        super().setUp()
        self.registry = self.with_ob("b.full", deepcopy(FULL))

    def quoting(self, *pairs):
        return self.edit("b.full", lambda o: o["sameness"].update(
            quotes=[{"lean": lean, "quint": quint} for lean, quint in pairs]))

    def quote_problems(self, reg):
        return [p for p in self.audit(reg).problems if ": quote " in p]

    def test_a_quote_matches_its_definition_whatever_the_whitespace_and_quint_comments(self):
        self.assertEqual([], self.audit().problems)
        self.write("formal/quint/m.qnt", QUINT.replace("    val y = x\n", "    val y = x  // the old x\n\n"))
        self.assertEqual([], self.quote_problems(self.registry))

    def test_a_quote_whose_texts_differ_is_a_problem(self):
        self.write("formal/quint/m.qnt", QUINT.replace("not(GUARDED) or x >= 0", "not(GUARDED) or x > 0"))
        self.assertEqual(["b.full: quote Good.step_shape ↔ step: no ```quint block in the doc comment of "
                          "Good.step_shape is m_spec's step, whitespace aside"], self.quote_problems(self.registry))

    def test_any_block_of_the_doc_comment_may_match_and_a_def_is_quoted_whole(self):
        self.write("formal/lean/BizKitGood.lean", LEAN.replace("theorem stronger : True := trivial", (
            "/-- Two blocks:\n```quint\nval obligation = x > 0\n```\nand\n```quint\npure def twice(a: int): int =\n"
            "  val sum = a + a\n  sum\n```\n-/\ntheorem stronger : True := trivial")))
        self.assertEqual([], self.quote_problems(self.quoting(("Good.stronger", "twice"))))
        self.assertEqual(["b.full: quote Good.stronger ↔ obligation: no ```quint block in the doc comment of "
                          "Good.stronger is m_spec's obligation, whitespace aside"],
                         self.quote_problems(self.quoting(("Good.stronger", "obligation"))))

    def test_a_doc_comment_ends_where_lean_ends_it(self):
        # Block comments nest, so a comment inside the doc comment does not end it.
        self.write("formal/lean/BizKitGood.lean", LEAN.replace("theorem stronger : True := trivial", (
            "/-- Nested /- a remark -/ text.\n```quint\nval obligation = x >= 0\n```\n-/\n"
            "theorem stronger : True := trivial")))
        self.assertEqual([], self.quote_problems(self.quoting(("Good.stronger", "obligation"))))

    def test_each_side_must_resolve(self):
        self.write("formal/lean/BizKitGood.lean", LEAN.replace("theorem good_safe", "/-- No Quint here. -/\ntheorem good_safe"))
        cases = [(("Good.good_safe", "step"), "the doc comment of Good.good_safe holds no ```quint block"),
                 (("Good.bridge_safe", "step"), "no declaration Good.bridge_safe with a doc comment in "
                                                "formal/lean/BizKitGood.lean"),
                 (("Good.absent", "step"), "no declaration Good.absent with a doc comment in formal/lean/BizKitGood.lean"),
                 (("step_shape", "step"), "no declaration step_shape with a doc comment in formal/lean/BizKitGood.lean"),
                 (("Good.step_shape", "absent"), "module m_spec of formal/quint/m.qnt declares no absent"),
                 (("Good.step_shape", "y"), "module m_spec of formal/quint/m.qnt declares no y"),
                 (("Good.step_shape", "elsewhere"), "module m_spec of formal/quint/m.qnt declares no elsewhere")]
        for (lean, quint), message in cases:
            with self.subTest(lean=lean, quint=quint):
                self.assertEqual([f"b.full: quote {lean} ↔ {quint}: {message}"],
                                 self.quote_problems(self.quoting((lean, quint))))

    def test_a_declaration_is_named_by_its_namespaces(self):
        self.write("formal/lean/BizKitGood.lean", LEAN + (
            "namespace Other\n/-- ```quint\nval obligation = x >= 0\n``` -/\ndef step_shape : Nat := 1\n"
            "end Other\n"))
        self.assertEqual([], self.quote_problems(self.quoting(("Other.step_shape", "obligation"))))
        self.assertEqual(["b.full: quote Good.step_shape ↔ obligation: no ```quint block in the doc comment of "
                          "Good.step_shape is m_spec's obligation, whitespace aside"],
                         self.quote_problems(self.quoting(("Good.step_shape", "obligation"))))


class VectorsTest(Fixture):
    """A8: a link's committed vector file, kernel check, surface and reader copy, read statically. The
    vectors job regenerates and kernel-checks the file; the audit reads what it says of itself."""

    def setUp(self):
        super().setUp()
        self.registry = self.with_ob("b.full", deepcopy(FULL))

    def vectors(self, text):
        self.write("apps/b/test/fixtures/formal/b.vec", text)
        return [p for p in self.audit().problems if p.startswith("b.full: ")]

    def test_the_fixture_link_passes(self):
        self.assertEqual([], self.audit().problems)

    def test_the_header_names_the_obligation_and_its_generator(self):
        named = "b.full: apps/b/test/fixtures/formal/b.vec does not start with `# biz-kit.vectors.v2 obligation=b.full`"
        generated = ("b.full: the second line of apps/b/test/fixtures/formal/b.vec is not "
                     "`# generator=formal_vectors gen b.full`")
        for old, new, problem in [("obligation=b.full", "obligation=b.fully", named),
                                  ("# biz-kit.vectors.v2 ", "# biz-kit.vectors.v1 ", named),
                                  ("# biz-kit.vectors.v2 obligation=b.full spec=Good.spec\n", "", named),
                                  ("gen b.full\n", "gen b.other\n", generated),
                                  ("gen b.full\n", "gen b.full --seed 2\n", generated),
                                  ("# generator=formal_vectors gen b.full\n", "", generated)]:
            with self.subTest(new=new):
                self.assertIn(problem, self.vectors(VECTORS.replace(old, new, 1)))
        self.assertIn(named, self.vectors(""))
        gen = self.edit("b.full", lambda o: o["conformance"].update(generator=["formal_vectors", "gen", "b.other"]))
        self.assertIn(generated.replace("b.full`", "b.other`"), self.problems(gen))

    def test_the_header_names_the_spec_registry_pins_reads(self):
        nameless = "b.full: the first line of apps/b/test/fixtures/formal/b.vec names no `spec=<Lean name>`"
        for spec in ("", " spec=", " spec=Good.spec:=sorry", " Good.spec", " spec=Good.spec spec=Good.other"):
            with self.subTest(spec=spec):
                self.assertEqual([nameless], self.vectors(VECTORS.replace(" spec=Good.spec", spec, 1)))

    def test_the_file_is_within_its_budgets(self):
        tight = lambda **budgets: {**self.registry, "budgets": {**self.registry["budgets"], **budgets}}
        over = "b.full: apps/b/test/fixtures/formal/b.vec holds 2 vectors, over the budget of 1"
        self.assertIn(over, self.problems(tight(max_vectors=1)))
        override = lambda **o: self.edit("b.full", lambda ob: ob["conformance"].update(
            budget_override={"reason": "pilot", **o}), tight(max_vectors=1))
        self.assertEqual([], self.audit(override(max_vectors=2)).problems)
        self.assertIn(over, self.problems(override(max_kernel_seconds=90)))  # no vector budget of its own
        self.assertEqual([], self.audit(tight(max_probe_states=1)).problems)
        self.write("apps/b/test/fixtures/formal/b.vec", VECTORS.replace(
            "step claim k1 => fence holder_key_reuse\n", "step claim k1 => fence holder_key_reuse\nprobe h\n"))
        self.assertIn("b.full: apps/b/test/fixtures/formal/b.vec probes 2 states, over the budget of 1",
                      self.problems(tight(max_probe_states=1)))

    def test_every_verdict_class_occurs_on_a_fenced_step(self):
        missing = "b.full: verdict class fence holder_key_reuse occurs on no fenced step of apps/b/test/fixtures/formal/b.vec"
        for old, new in [("step claim k1 => fence holder_key_reuse", "step claim k1 => ok"),
                         ("pre claim k1 => ok\n+ b k1\nstep claim k1 => fence holder_key_reuse",
                          "pre claim k1 => fence holder_key_reuse\nstep claim k1 => ok\n+ b k1"),
                         ("vector v1 guarded plain I0", "vector v1 control plain I0")]:
            with self.subTest(new=new):
                self.assertIn(missing, self.vectors(VECTORS.replace(old, new, 1)))
        self.assertIn(missing, self.vectors(VECTORS.replace("=> fence holder_key_reuse", "=> fence holder")))

    def test_the_kernel_check_is_a_vector_library_other_than_the_conformance_root(self):
        # proof_ci's vector libraries stay out of the default targets and the shards: the vectors job
        # builds them and checks each kernel theorem's axioms.
        for other in ("BizKitGood", module.CONFORMANCE_ROOT, "BizKitMissingCheck"):
            with self.subTest(other=other):
                reg = self.edit("b.full", lambda o: o["conformance"]["kernel_check"].update(module=other))
                self.assertEqual([f"b.full: kernel check module {other} is not a vector library of "
                                  f"formal/lean/proof_ci.py other than {module.CONFORMANCE_ROOT}"],
                                 self.audit(reg).problems)

    def test_the_conformance_root_imports_exactly_the_other_vector_libraries(self):
        # `check.sh --replay` replays the conformance root fresh, which must import every other vector
        # library, so that none goes unreplayed. A rule of the Lean project, not of a link: reported
        # once, with one link or none, with no lean block or no quint block, and with no obligation.
        conformance_root = f"formal/lean/{module.CONFORMANCE_ROOT}.lean"
        others = [m for m in VECTOR_LIBS if m != module.CONFORMANCE_ROOT]
        imports = "".join(f"import {m}\n" for m in others)
        unreplayed = [f"{conformance_root} does not import exactly the other vector libraries {others}"]
        unlinked = registry(**deepcopy(BASIC))
        leanless = {**unlinked, "obligations": {"b.m": unlinked["obligations"]["b.m"]}, "uncovered": ["a", "c"]}
        quintless = {**unlinked, "obligations": {"a.good": unlinked["obligations"]["a.good"]}, "uncovered": ["b", "c"]}
        empty = {**unlinked, "obligations": {}, "uncovered": ["a", "b", "c"]}
        for text in (imports.replace("import BizKitKeyFenceCheck\n", ""),  # the kernel check unreplayed
                     imports.replace("import BizKitVectorsSelfTest\n", ""),  # another vector library
                     imports + "import BizKitGood\n",
                     imports.replace("import BizKitKeyFenceCheck", "-- import BizKitKeyFenceCheck"),
                     imports.replace("BizKitKeyFenceCheck", "BizKitKeyFenceChecks"),
                     imports.replace("import BizKitKeyFenceCheck\n", "") + "import BizKitKeyFenceCheck'\n",
                     imports + "import «BizKitGood»\n",  # Lean imports BizKitGood, escaped
                     imports + "import all BizKitGood\n",
                     # Lean nests block comments, and a doc comment, like any other command, ends the
                     # header: an import after it is not performed (`lean --deps` agrees on each case).
                     "/-\n" + imports + "-/\n",
                     "/- disabled /- pending review -/\n" + imports + "-/\n",
                     "/-! The replay root. -/\n" + imports,
                     "open Lean\n" + imports):
            for linked, reg in (("one link", self.registry), ("no link", unlinked), ("no lean", leanless),
                                ("no quint", quintless), ("no obligation", empty)):
                with self.subTest(text=text, registry=linked):
                    self.write(conformance_root, text)
                    self.assertEqual(unreplayed, self.audit(reg).problems)
        # Lean's block-comment opener takes the character after `/-`: `/-/-` opens one level. A line
        # comment, on a line of its own or ending an import, leaves the header going on.
        for text in ("/- a /- b -/ c -/\n" + imports + "-- the kernel checks\n",
                     "/-/- one level -/\n" + imports.replace("import ", "import /- inline -/ ", 1)
                     + "/-!\nimport BizKitGood\n-/\n",
                     "-- the conformance root\n" + imports,
                     imports.replace("\nimport ", "\n-- the next library\nimport ", 1),
                     imports.replace("\n", " -- replayed\n", 1)):
            with self.subTest(text=text):
                self.write(conformance_root, text)
                self.assertEqual([], self.audit().problems)
        (self.root / conformance_root).unlink()
        self.assertIn(unreplayed[0], self.audit(unlinked).problems)  # beside proof_ci's missing source

    def test_each_surface_entry_is_a_def_of_its_module(self):
        unresolved = "b.full: surface {} is no def of its defmodule under apps/*/lib"
        for entry in ("B.check/1", "B.check/3", "B.rule_three/0", "C.check/2", "CoopSubstrate.Protocol.Validity.check/4",
                      "CoopSubstrate.Projections.AdmissionGate.handle_event/1", "B.check?/2"):
            with self.subTest(entry=entry):
                reg = self.edit("b.full", lambda o: o["conformance"]["surface"].append(entry))
                self.assertIn(unresolved.format(entry), self.problems(reg))
        for entry in ("B.rule_one/0", "CoopSubstrate.Protocol.Validity.check/3"):  # a default argument
            with self.subTest(entry=entry):
                reg = self.edit("b.full", lambda o: o["conformance"]["surface"].append(entry))
                self.assertEqual([], self.audit(reg).problems)
        self.write("apps/b/lib/b.ex", "defmodule B.Other do\n  def check(env, gate), do: {env, gate}\nend\n"
                                      "# defmodule B do\n#   def check(env, gate)\n" +
                   FILES["apps/b/lib/b.ex"].replace("def check(", "def checked("))
        self.assertIn(unresolved.format("B.check/2"), self.problems())
        self.write("apps/b/test/b_test.exs", FILES["apps/b/lib/b.ex"])  # tests define no surface
        self.assertIn(unresolved.format("B.check/2"), self.problems())

    def test_the_apps_reader_is_a_copy_of_the_canonical_one(self):
        copy = "b.full: apps/b/test/formal/formal_vectors.ex is not a copy of formal/vectors/formal_vectors.ex"
        for edited in (READER + "# edited\n", READER.replace("do", "dO")):
            with self.subTest(edited=edited):
                self.write("apps/b/test/formal/formal_vectors.ex", edited)
                self.assertIn(copy, self.problems())
        (self.root / "apps/b/test/formal/formal_vectors.ex").unlink()
        self.assertIn(copy, self.problems())
        static = self.edit("b.full", lambda o: o.update(level="agreed", conformance={
            **{k: v for k, v in CONFORMANCE.items() if k not in lib.VECTOR_FIELDS}, "kind": "static",
            "static_checks": [{"kind": "xref_absence", "spec": "x"}]}))
        self.assertEqual([], self.audit(static).problems)

    def test_the_committed_links_pass(self):
        """The real registry's vector links, as the audit of the checkout reads them."""
        root = source.parents[1]
        registry = lib.parse((root / lib.REGISTRY).read_text(encoding="utf-8"))
        linked = [ob for ob, o in registry["obligations"].items() if o.get("conformance", {}).get("kind") == "vectors"]
        self.assertEqual(["coop_substrate.key_fence", "restaurant_core.key_fence"], sorted(linked))
        report = module.audit(root, registry, lib.catalog(root))
        self.assertEqual([], [p for p in report.problems if p.split(":")[0] in linked])


class RegistryJsonTest(unittest.TestCase):
    """The two v1 CoverageJsonTest cases."""
    quint = {**QUINT_BLOCK, "file": "formal/quint/obligations/scf_core.qnt", "spec": "scf_core_spec",
             "main": "scf_core", "control": "scf_core_control"}
    lean = {**LEAN_BLOCK, "modules": ["BizKitScf"],
            "model_theorem": {"name": "BizKitScf.obligation", "statement": "True"}}

    def test_text_merge_duplicate_obligation_fails_audit_and_quint_plan(self):
        # The #387/#442 merge hazard: one id twice, each with a valid artifact.
        # Ordinary JSON parsing keeps the last and silently loses Quint.
        text = ('{"schema": "' + lib.SCHEMA + '", "obligations": {"scf_core.ledger": '
                + json.dumps(obligation("scf_core", quint=self.quint)) + ', "scf_core.ledger": '
                + json.dumps(obligation("scf_core", lean=self.lean)) + '}, "uncovered": []}')
        self.assertNotIn("quint", json.loads(text)["obligations"]["scf_core.ledger"])
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "formal").mkdir()
            (root / lib.REGISTRY).write_text(text)
            for args in ([], ["--plan", "quint"]):
                with self.subTest(args=args):
                    result = subprocess.run(
                        [sys.executable, "-I", str(source), "--root", str(root), *args],
                        capture_output=True, text=True)
                    self.assertEqual(2, result.returncode)
                    self.assertIn("duplicate JSON key: scf_core.ledger", result.stderr)
                    self.assertEqual("", result.stdout)

    def test_split_scf_obligations_preserve_quint_execution(self):
        reg = lib.parse(json.dumps(registry(**{"scf_core.ledger_quint": obligation("scf_core", quint=self.quint),
                                               "scf_core.ledger_lean": obligation("scf_core", lean=self.lean)})))
        self.assertEqual(self.lean, reg["obligations"]["scf_core.ledger_lean"]["lean"])
        self.assertEqual([(self.quint["file"], "scf_core", "scf_core_control", "obligation",
                           "obligationWitness", 6, 6, 3000, 25)], lib.quint_plan(reg))


class SchemaTest(Fixture):
    def test_empty_or_missing_invariant_and_empty_main_are_rejected(self):
        for change, expected in [
                (lambda q: q.pop("invariant"), "b.m.quint: missing key invariant"),
                (lambda q: q.update(invariant=""), "b.m.quint.invariant: expected an identifier"),
                (lambda q: q.update(main=""), "b.m.quint.main: expected an identifier")]:
            with self.subTest(expected=expected):
                self.assertIn(expected, self.problems(self.edit("b.m", lambda o: change(o["quint"]))))

    def test_non_integer_steps_are_rejected(self):
        for steps in ("x", True, 0, 2.5):
            with self.subTest(steps=steps):
                bad = self.edit("b.m", lambda o: o["quint"].update(max_steps=steps))
                self.assertIn("b.m.quint.max_steps: expected an integer >= 1", self.problems(bad))

    def test_unknown_keys_are_rejected_at_every_depth(self):
        self.assertIn("registry: unknown key extra", self.problems({**self.registry, "extra": 1}))
        deep = self.edit("b.m", lambda o: o["quint"].update(bogus="x"))
        self.assertIn("b.m.quint: unknown key bogus", self.problems(deep))
        full = self.with_ob("b.full", deepcopy(FULL))
        full["obligations"]["b.full"]["conformance"]["min"]["bogus"] = 1
        self.assertIn("b.full.conformance.min: unknown key bogus", self.problems(full))

    def test_fixed_header_is_exact(self):
        for key, value in [("schema", "biz-kit.formal-coverage.v1"), ("meaning", "proof"),
                           ("refinement_claimed", True), ("refinement_claimed", 0)]:
            with self.subTest(key=key, value=value):
                self.assertIn(f"registry.{key}: expected", self.problems({**self.registry, key: value}))

    def test_empty_text_and_repeated_items_are_rejected(self):
        for change, expected in [
                (lambda o: o.update(statement=""), "b.m.statement: expected a non-empty string"),
                (lambda o: o.update(not_established=[""]), "b.m.not_established[0]: expected a non-empty string"),
                (lambda o: o["quint"]["witnesses"].append("obligationWitness"),
                 'b.m.quint.witnesses: duplicate item "obligationWitness"')]:
            with self.subTest(expected=expected):
                self.assertIn(expected, self.problems(self.edit("b.m", change)))

    def test_duplicate_key_at_depth_three_is_rejected(self):
        text = '{"obligations": {"b.m": {"quint": {"main": "m", "main": "n"}}}}'
        with self.assertRaisesRegex(ValueError, "duplicate JSON key: main"):
            lib.parse(text)

    def test_catalog_hash_must_match(self):
        bad = self.edit("b.m", lambda o: o.update(catalog_obligation_sha256=sha("something else")))
        self.assertIn("b.m: catalog_obligation_sha256 does not match the catalog's "
                      "first_formal_obligation of b", self.problems(bad))
        for digest in (sha(RECORDS["b"]).upper(), sha(RECORDS["b"]) + "0"):
            with self.subTest(digest=digest):
                malformed = self.edit("b.m", lambda o: o.update(catalog_obligation_sha256=digest))
                self.assertIn("b.m.catalog_obligation_sha256: expected a sha256 hex digest",
                              self.problems(malformed))
        extra = self.with_ob("b.x", {**obligation(quint=QUINT_BLOCK), "catalog_obligation_sha256": sha("x")})
        self.assertIn("b.x: catalog_obligation_sha256 belongs only to a first_formal_obligation entry",
                      self.problems(extra))
        bare = self.edit("b.m", lambda o: o.pop("catalog_obligation_sha256"))
        self.assertIn("b.m: a first_formal_obligation entry needs catalog_obligation_sha256",
                      self.problems(bare))

    def test_each_app_has_exactly_one_first_formal_obligation(self):
        second = self.with_ob("b.again", obligation("b", first=True, quint=QUINT_BLOCK))
        self.assertIn("b: 2 first_formal_obligation entries ['b.again', 'b.m']", self.problems(second))
        none = self.edit("b.m", lambda o: (o.update(catalog_role="additional"),
                                           o.pop("catalog_obligation_sha256")))
        self.assertIn("b: 0 first_formal_obligation entries []", self.problems(none))

    def test_ids_name_their_app(self):
        for ob in ("B.M", "b.M", "b.m.x"):  # <app>.<name>, name ~ [a-z0-9_]+
            with self.subTest(ob=ob):
                self.assertIn(f"{ob}: expected an obligation id <app>.<name>",
                              self.problems(self.with_ob(ob, obligation(quint=QUINT_BLOCK))))
        self.assertIn("a.m: app b does not match the id",
                      self.problems(self.with_ob("a.m", obligation(quint=QUINT_BLOCK))))

    def test_witness_declared_in_another_module_or_locally_is_rejected(self):
        for witness, where in [("elsewhere", "another module"), ("y", "an action body"),
                               ("z", "a block two deep"), ("sum", "a def body without braces"),
                               ("lineCommentWitness", "a line comment"),
                               ("blockCommentWitness", "a block comment")]:
            with self.subTest(where=where):
                bad = self.edit("b.m", lambda o: o["quint"]["witnesses"].append(witness))
                self.assertIn(f"b.m: val {witness} not declared in module m_spec of formal/quint/m.qnt",
                              self.problems(bad))
        single = {"file": "formal/quint/single.qnt", "spec": "single", "main": "single",
                  "invariant": "safe", "witnesses": ["launchWitness", "deep"], "max_steps": 6}
        self.assertIn("b.m: val deep not declared in module single of formal/quint/single.qnt",
                      self.problems(self.edit("b.m", lambda o: o.update(quint=single))))
        labelled = self.edit("b.m", lambda o: o["quint"]["witnesses"].append("label"))
        self.assertEqual([], self.audit(labelled).problems)  # a brace in a string ends no module

    def test_the_guard_constant_names_the_flag_main_and_control_set(self):
        self.write("formal/quint/pinned.qnt", "module s {\n  const PIN: bool\n  var p: int\n"
                                              "  val safe = p >= 0\n  val pinWitness = p == 0\n}\n"
                                              "module s_main { import s(PIN = true).* }\n"
                                              "module s_control { import s(PIN = false).* }\n")
        pinned = {"file": "formal/quint/pinned.qnt", "spec": "s", "main": "s_main", "control": "s_control",
                  "invariant": "safe", "witnesses": ["pinWitness"], "max_steps": 6}
        guarded = self.edit("b.m", lambda o: o.update(quint={**pinned, "guard_const": "PIN"}))
        self.assertEqual([], self.audit(guarded).problems)
        problems = self.problems(self.edit("b.m", lambda o: o.update(quint=pinned)))
        self.assertIn("b.m: module s_main does not import s(GUARDED = true).*", problems)
        self.assertIn("b.m: module s_control does not import s(GUARDED = false).*", problems)

    def test_lean_names_only_the_quint_artifacts_and_method_it_mirrors(self):
        def full(change):
            o = deepcopy(FULL)
            change(o)
            return self.with_ob("b.full", o)
        for reg, expected in [
                (full(lambda o: o["lean"]["witnesses"].update(otherWitness="Good.witness_reachable")),
                 "b.full: lean.witnesses names otherWitness, which is not a Quint witness"),
                (self.edit("a.good", lambda o: o["lean"]["witnesses"].update(w="Good.witness_reachable")),
                 "a.good: lean.witnesses names w, which is not a Quint witness"),
                (full(lambda o: o["quint"].pop("control")), "b.full: lean.control needs quint.control"),
                (full(lambda o: o["sameness"].update(method="depth", depth=6, max_states=10)),
                 "b.full: lean.locality belongs only to sameness method local"),
                (full(lambda o: (o.update(level="dual"), o.pop("sameness"), o.pop("conformance"))),
                 "b.full: lean.locality belongs only to sameness method local")]:
            with self.subTest(expected=expected):
                self.assertIn(expected, self.problems(reg))

    def test_a_module_is_replayed_and_audited_only_through_the_proof_inventory(self):
        # The CI shards replay and axiom-audit proof_ci's inventory, the lake default targets: a
        # helper source, a vector library or a tool's root is none of them.
        for other in (min(ci["HELPERS"]).removesuffix(".lean"), VECTOR_LIBS[0], EXE_ROOTS[0]):
            with self.subTest(other=other):
                self.write(f"formal/lean/{other}.lean", LEAN)
                self.assertEqual([f"a.good: module {other} is not in the Lean proof inventory"],
                                 module.lean_problems(self.root, "a.good", {**LEAN_BLOCK, "modules": [other]}))
        # proof_ci fails closed on the whole project, as the shards' plan does.
        for source in ("BizKitMissing.lean", "Other.lean", "lakefile.toml"):
            with self.subTest(source=source):
                path = self.root / "formal/lean" / source
                kept = path.read_text() if path.is_file() else None
                path.unlink() if kept is not None else path.touch()
                [problem] = module.lean_problems(self.root, "a.good", LEAN_BLOCK)
                self.assertTrue(problem.startswith("a.good: invalid Lean proof inventory: "), problem)
                path.write_text(kept) if kept is not None else path.unlink()
        self.assertEqual([], module.lean_problems(self.root, "a.good", LEAN_BLOCK))

    def test_superseded_by_names_another_obligation(self):
        for target in ("b.gone", "b.m"):
            with self.subTest(target=target):
                bad = self.edit("b.m", lambda o: o.update(superseded_by=target))
                self.assertIn(f"b.m: superseded_by names no other obligation {target}", self.problems(bad))


class ReplayTest(Fixture):
    """A8: a vector link's test replays its committed file, `FormalVectors.replay(<path>, <adapter>)` (a
    macro of arity 2, one test per vector), read statically; the receipt is the dynamic evidence. A link
    whose test does not supports no level above agreed."""

    MISSING = ("b.full: apps/b/test/formal/b_vectors_test.exs does not replay apps/b/test/fixtures/formal/b.vec "
               "by FormalVectors.replay(<path>, <adapter>), so the link supports no level above agreed")
    ATTRIBUTE = '  @vectors Path.expand("../fixtures/formal/b.vec", __DIR__)\n'

    def setUp(self):
        super().setUp()
        self.registry = self.with_ob("b.full", deepcopy(FULL))

    def replaying(self, body, level="boundary"):
        self.write("apps/b/test/formal/b_vectors_test.exs",
                   f"defmodule B.VectorsTest do\n{body}\n  # gamma_one alpha_one rho_one rho_two\nend\n")
        return self.audit(self.edit("b.full", lambda o: o.update(level=level)))

    def test_the_test_replays_its_vector_file(self):
        for body in (self.ATTRIBUTE + "  FormalVectors.replay(@vectors, __MODULE__)",
                     self.ATTRIBUTE + "  FormalVectors.replay(\n    @vectors,\n    B.Adapter\n  )",
                     '  FormalVectors.replay(Path.expand("../fixtures/formal/b.vec", __DIR__), __MODULE__)',
                     self.ATTRIBUTE + '  @moduledoc "A link (FormalVectors.replay/2)."\n'
                     "  FormalVectors.replay(@vectors, __MODULE__) # one test per vector",
                     # Inert text read as such: a sigil, a character literal, a doc naming the attribute.
                     self.ATTRIBUTE + "  @quote ~s(\")\n  FormalVectors.replay(@vectors, __MODULE__)\n"
                     "  @quotes ~w(\" \")",
                     self.ATTRIBUTE + "  @quote ?'\n  FormalVectors.replay(@vectors, __MODULE__)\n"
                     "  @marks [?', ?\", ?#, ?\\', ?a]",
                     # Inert text that ends before the call: an escaped character literal, each heredoc.
                     self.ATTRIBUTE + "  @quote ?\\'\n  FormalVectors.replay(@vectors, __MODULE__)\n  @x 'y'",
                     *(self.ATTRIBUTE + f"  @a {q}\n  x\n  {q}\n  FormalVectors.replay(@vectors, __MODULE__)\n"
                       f"  @b {q}\n  y\n  {q}" for q in ('"""', "'''")),
                     self.ATTRIBUTE + "  FormalVectors.replay(@vectors, if(Code.ensure_loaded?(B), do: B, else: B.A))",
                     self.ATTRIBUTE + '  @moduledoc """\n  @vectors "other.vec" is not this file.\n  """\n'
                     "  FormalVectors.replay(@vectors, __MODULE__)",
                     # A heredoc ends at its first line-start terminator: escapes in it end nothing, and a
                     # line ending in `\` before the terminator does not hide it.
                     *(self.ATTRIBUTE + f"  @a {q}\n  It\\{other}s 5{q[0]} tall\n  {q}\n"
                       f"  FormalVectors.replay(@vectors, __MODULE__)\n  @b {q[0]}x{q[0]}"
                       for q, other in (('"""', "'"), ("'''", '"'))),
                     *(self.ATTRIBUTE + f"  @a {q}\n  x \\\n  {q}\n  FormalVectors.replay(@vectors, __MODULE__)\n"
                       f"  @c {q}\n  y\n  {q}" for q in ('"""', "'''")),
                     # A terminator opening a line ends the heredoc whatever follows it on the line.
                     *(self.ATTRIBUTE + f"  @a {q}\n  x\n  {q} {op} {q[0]}y{q[0]}\n"
                       f"  FormalVectors.replay(@vectors, __MODULE__)\n  @b {q}\n  z\n  {q}"
                       for q, op in (('"""', "<>"), ("'''", "++")))):
            with self.subTest(body=body):
                report = self.replaying(body)
                self.assertEqual(([], [], "boundary"), (report.problems, report.warnings, report.levels["b.full"]))

    def test_a_test_that_does_not_replay_its_file_supports_agreed_at_most(self):
        other = '  @other Path.expand("../fixtures/formal/other.vec", __DIR__)\n'
        for name, body in [
                ("no call", self.ATTRIBUTE + "  FormalVectors.read!(@vectors)"),
                ("replay/3", self.ATTRIBUTE + "  FormalVectors.replay(@vectors, __MODULE__, %{})"),
                ("replay/1", self.ATTRIBUTE + "  FormalVectors.replay(@vectors)"),
                ("an empty argument", self.ATTRIBUTE + "  FormalVectors.replay(@vectors, )"),
                ("another file", self.ATTRIBUTE + other + "  FormalVectors.replay(@other, __MODULE__)"),
                ("the file by another path",
                 '  FormalVectors.replay(Path.expand("fixtures/formal/b.vec", __DIR__), B)'),
                ("an attribute set to no path", '  @vectors "b.vec"\n  FormalVectors.replay(@vectors, __MODULE__)'),
                ("an attribute defined nowhere", "  FormalVectors.replay(@vectors, __MODULE__)"),
                ("an attribute set again to another file", self.ATTRIBUTE + other.replace("@other", "@vectors")
                 + "  FormalVectors.replay(@vectors, __MODULE__)"),
                ("the path second", self.ATTRIBUTE + "  FormalVectors.replay(__MODULE__, @vectors)"),
                ("another module's replay", self.ATTRIBUTE + "  MyFormalVectors.replay(@vectors, __MODULE__)"),
                ("a nested module's replay", self.ATTRIBUTE + "  Other.FormalVectors.replay(@vectors, __MODULE__)"),
                ("two calls", self.ATTRIBUTE + "  FormalVectors.replay(@vectors, __MODULE__)\n"
                              "  FormalVectors.replay(@vectors, B.Adapter)"),
                ("a commented call", self.ATTRIBUTE + "  # FormalVectors.replay(@vectors, __MODULE__)"),
                ("a call in a heredoc",
                 self.ATTRIBUTE + '  @moduledoc """\n  FormalVectors.replay(@vectors, __MODULE__)\n  """'),
                ("a call in a string", self.ATTRIBUTE + '  @call "FormalVectors.replay(@vectors, __MODULE__)"'),
                *((f"a call in the sigil {sigil}",
                   self.ATTRIBUTE + f"  @call {sigil}FormalVectors.replay(@vectors, B){end}")
                  for sigil, end in (("~s(", ")"), ("~s[", "]"), ("~s{", "}"), ("~s<", ">"), ("~s/", "/"), ("~s|", "|"),
                                     ("~s'", "'"), ('~s"', '"'), ("~HTML(", ")"), ("~X1[", "]"), ("~X1Y[", "]"),
                                     ("~s(\\)", ")"),
                                     ("~S'''\n  It's ", "\n  '''"), ('~S"""\n  "', '\n  """'))),
                ("a call in a charlist", self.ATTRIBUTE + "  @call 'FormalVectors.replay(@vectors, __MODULE__)'"),
                ("a call in a charlist heredoc",
                 self.ATTRIBUTE + "  @call '''\n  It's FormalVectors.replay(@vectors, __MODULE__)\n  '''"),
                # A heredoc's terminator escaped inside it ends nothing.
                *((f"a call after an escaped terminator in a {q} heredoc",
                   self.ATTRIBUTE + f"  @call {q}\n  a \\{q} FormalVectors.replay(@vectors, __MODULE__)\n  {q}")
                  for q in ("'''", '"""')),
                # A heredoc ends only at a line whose text after spaces and tabs starts with its
                # terminator, even below a line ending in `\`.
                *((f"a call after a mid-line terminator in a {q} heredoc",
                   self.ATTRIBUTE + f"  @call {q}\n  a {q} FormalVectors.replay(@vectors, __MODULE__)\n  {q}")
                  for q in ("'''", '"""')),
                *((f"a call after an escaped terminator opening a line in a {q} heredoc",
                   self.ATTRIBUTE + f"  @call {q}\n  \\{q} FormalVectors.replay(@vectors, __MODULE__)\n  {q}")
                  for q in ("'''", '"""')),
                *((f"a call in a {q} heredoc after one with a line ending in \\",
                   self.ATTRIBUTE + f"  @a {q}\n  x \\\n  {q}\n  @b [\n  {q}\n"
                   f"  FormalVectors.replay(@vectors, __MODULE__)\n  {q}\n  ]")
                  for q in ("'''", '"""')),
                # Only a heredoc's own terminator ends it, and a sigil's heredoc ends as a heredoc does.
                *((f"a call after a line opening with {other} in a {q} heredoc",
                   self.ATTRIBUTE + f"  @call {q}\n  {other}\n  FormalVectors.replay(@vectors, __MODULE__)\n  {q}")
                  for q, other in (('"""', "'''"), ("'''", '"""'))),
                *((f"a call after a mid-line terminator in a ~S{q} heredoc",
                   self.ATTRIBUTE + f"  @call ~S{q}\n  a {q} FormalVectors.replay(@vectors, __MODULE__)\n  {q}")
                  for q in ("'''", '"""')),
                ("a call in a heredoc closed by a tab-indented terminator",
                 self.ATTRIBUTE + '  @call """\n\t"\n\tFormalVectors.replay(@vectors, __MODULE__)\n\t"""'),
                ("an attribute set again to a string", self.ATTRIBUTE + '  @vectors "../fixtures/formal/other.vec"\n'
                 "  FormalVectors.replay(@vectors, __MODULE__)"),
                ("an attribute set again by a sigil", self.ATTRIBUTE + "  @vectors ~s(../fixtures/formal/other.vec)\n"
                 "  FormalVectors.replay(@vectors, __MODULE__)")]:
            with self.subTest(name=name):
                report = self.replaying(body)
                self.assertIn(self.MISSING, report.problems)
                self.assertIn("b.full: level boundary over-claims; the evidence supports agreed", report.problems)
                self.assertEqual("agreed", report.levels["b.full"])

    def test_below_conformant_a_test_that_does_not_replay_is_a_warning(self):
        report = self.replaying(self.ATTRIBUTE + "  FormalVectors.read!(@vectors)", level="agreed")
        self.assertEqual(([], [self.MISSING], "agreed"), (report.problems, report.warnings, report.levels["b.full"]))
        static = self.edit("b.full", lambda o: o.update(level="agreed", conformance={
            **{k: v for k, v in CONFORMANCE.items() if k not in lib.VECTOR_FIELDS}, "kind": "static",
            "static_checks": [{"kind": "xref_absence", "spec": "x"}]}))
        self.assertEqual(([], []), (self.audit(static).problems, self.audit(static).warnings))


HEAD = "c" * 40


class ReceiptsTest(Fixture):
    """--check-receipts: the conformance job's receipt of each vector link (formal/vectors/formal_vectors.ex)
    was written at the head, on the committed file, and meets the registry's minimums and type review."""

    def setUp(self):
        super().setUp()
        self.registry = self.with_ob("b.full", deepcopy(FULL))
        self.receipts = self.root / "receipts"
        self.receipts.mkdir()

    def receipt(self, ob="b.full", drop=(), extra="", **fields):
        rows = {"obligation": ob, "head": HEAD, "vectors_sha256": sha(VECTORS), "vectors": 10, "steps": 50,
                "probe_states": 4, "verdict\tok": 3, "verdict\tfence holder_key_reuse": 1, "frames": 2,
                "frame_type\tnoted": 2, "types_sha256": "0" * 64, **fields}
        text = "".join(f"{k}\t{v}\n" for k, v in rows.items() if k not in drop)
        (self.receipts / f"{ob}.tsv").write_text(text + extra)

    def check(self, obligations=None, reg=None):
        return module.check_receipts(self.root, reg or self.registry, self.receipts, HEAD, obligations)

    def test_a_receipt_meeting_the_registry_passes(self):
        self.receipt()
        self.assertEqual([], self.check())
        self.assertEqual([], self.check(["b.full"]))

    def test_the_receipt_is_of_the_head_the_file_and_the_minimums(self):
        dir = self.receipts
        for fields, drop, problem in [
                ({"head": "d" * 40}, (), f"b.full: {dir}/b.full.tsv was written at {'d' * 40}, not at the head {HEAD}"),
                *(({"head": head}, (), f"b.full: {dir}/b.full.tsv was written at {head}, not at the head {HEAD}")
                  for head in (HEAD[:7] + "d" * 33, HEAD[:7], HEAD[:39])),
                ({"obligation": "b.m"}, (), f"b.full: {dir}/b.full.tsv is the receipt of b.m"),
                ({"vectors_sha256": "0" * 64}, (),
                 f"b.full: {dir}/b.full.tsv replayed a file other than apps/b/test/fixtures/formal/b.vec"),
                ({"vectors": 9}, (), f"b.full: {dir}/b.full.tsv replayed 9 vectors, below the minimum 10"),
                ({"steps": 49}, (), f"b.full: {dir}/b.full.tsv replayed 49 steps, below the minimum 50"),
                ({"probe_states": 3}, (), f"b.full: {dir}/b.full.tsv replayed 3 probe_states, below the minimum 4"),
                ({"verdict\tfence holder_key_reuse": 0}, (),
                 f"b.full: {dir}/b.full.tsv has no fenced step of verdict fence holder_key_reuse"),
                ({}, ("verdict\tfence holder_key_reuse",),
                 f"b.full: {dir}/b.full.tsv has no fenced step of verdict fence holder_key_reuse"),
                ({"frames": 1, "frame_type\tnoted": 1}, (),
                 f"b.full: {dir}/b.full.tsv replayed 1 frame events of noted, fewer than two"),
                ({"frames": 3}, (), f"b.full: {dir}/b.full.tsv replayed 3 frame events, 2 of them of a frame type"),
                ({"frames": 0}, ("frame_type\tnoted",),
                 f"b.full: {dir}/b.full.tsv replayed the frame types [], not the registry's ['noted']"),
                ({"frame_type\tother": 2}, ("frame_type\tnoted",),
                 f"b.full: {dir}/b.full.tsv replayed the frame types ['other'], not the registry's ['noted']"),
                ({"types_sha256": "1" * 64}, (),
                 f"b.full: {dir}/b.full.tsv has the type inventory {'1' * 64}, not the reviewed {'0' * 64}")]:
            with self.subTest(problem=problem):
                self.receipt(drop=drop, **fields)
                self.assertEqual([problem], self.check())

    def test_a_malformed_receipt_is_a_problem(self):
        dir = self.receipts
        for drop, extra, fields, problem in [
                (("frames",), "", {}, f"b.full: {dir}/b.full.tsv has no frames"),
                ((), "frames\t2\n", {}, f"b.full: {dir}/b.full.tsv has frames twice"),
                ((), "verdict\tok\t1\n", {}, f"b.full: {dir}/b.full.tsv has verdict ok twice"),
                ((), "frame_type\tnoted\t2\n", {}, f"b.full: {dir}/b.full.tsv has frame_type noted twice"),
                ((), "seed\t1\n", {}, f"b.full: {dir}/b.full.tsv has an unknown line: seed\t1"),
                ((), "frames 2\n", {}, f"b.full: {dir}/b.full.tsv has an unknown line: frames 2"),
                ((), "", {"steps": "50.0"}, f"b.full: {dir}/b.full.tsv has steps 50.0, not a count"),
                ((), "", {"verdict\tok": "-1"}, f"b.full: {dir}/b.full.tsv has verdict ok -1, not a count"),
                ((), "", {"frame_type\tnoted": "two"}, f"b.full: {dir}/b.full.tsv has frame_type noted two, not a count"),
                ((), "frame_type\tnoted\n", {}, f"b.full: {dir}/b.full.tsv has an unknown line: frame_type\tnoted")]:
            with self.subTest(problem=problem):
                self.receipt(drop=drop, extra=extra, **fields)
                self.assertEqual([problem], self.check())

    def test_frames_and_types_are_checked_where_the_registry_reviews_them(self):
        unreviewed = self.edit("b.full", lambda o: [o["conformance"].pop(k)
                                                     for k in ("frame_types", "types_reviewed_sha256")])
        self.receipt(frames=0, drop=("frame_type\tnoted",), types_sha256="1" * 64)
        self.assertEqual([], self.check(reg=unreviewed))
        self.receipt(types_sha256="1" * 64)
        self.assertEqual([f"b.full: {self.receipts}/b.full.tsv replayed the frame types ['noted'], not the registry's []"],
                         self.check(reg=unreviewed))

    def test_each_frame_type_replays_two_frame_events_in_the_registry_order(self):
        dir, two = self.receipts, self.edit("b.full", lambda o: o["conformance"].update(frame_types=["noted", "logged"]))
        for fields, extra, problems in [
                ({"frames": 4, "frame_type\tlogged": 2}, "", []),
                ({"frames": 4, "frame_type\tnoted": 4, "frame_type\tlogged": 0}, "",
                 [f"b.full: {dir}/b.full.tsv replayed 0 frame events of logged, fewer than two"]),
                ({"frames": 4}, "",
                 [f"b.full: {dir}/b.full.tsv replayed the frame types ['noted'], not the registry's ['noted', 'logged']",
                  f"b.full: {dir}/b.full.tsv replayed 4 frame events, 2 of them of a frame type"]),
                ({"frames": 4, "frame_type\tlogged": 2}, "frame_type\tnoted\t2\n",
                 [f"b.full: {dir}/b.full.tsv replayed the frame types ['logged', 'noted'], "
                  "not the registry's ['noted', 'logged']"])]:
            with self.subTest(fields=fields, extra=extra):
                self.receipt(drop=("frame_type\tnoted",) if extra else (), extra=extra, **fields)
                self.assertEqual(problems, self.check(reg=two))

    def test_each_expected_link_has_its_receipt_and_no_other(self):
        dir = self.receipts
        self.assertEqual([f"b.full: no receipt {dir}/b.full.tsv"], self.check())
        self.receipt()
        self.receipt("b.m")
        self.receipt("x.y")
        self.assertEqual([f"b.m: {dir}/b.m.tsv is a receipt of no expected vector link",
                          f"x.y: {dir}/x.y.tsv is a receipt of no expected vector link"], self.check())
        self.assertEqual(["b.m: names no vector link to check a receipt of"] + [
                          f"{ob}: {dir}/{ob}.tsv is a receipt of no expected vector link" for ob in ("b.full", "x.y")],
                         self.check(["b.m"]))
        for path in dir.iterdir():
            path.unlink()
        self.assertEqual(["no vector link to check a receipt of"], self.check(reg=registry(**deepcopy(BASIC))))


class LevelTest(Fixture):
    def level(self, change=lambda o: None, mutants=MUTANTS):
        """The computed level of FULL after change, which must leave it and its mutant file schema-valid."""
        o = deepcopy(FULL)
        change(o)
        self.assertEqual([], lib.OBLIGATION(o, "b.full") + (lib.MUTANT_FILE(mutants, "b.full") if mutants else []))
        return lib.level(o, mutants)

    def test_each_level_needs_the_evidence_of_its_rung(self):
        conformance = lambda o: o["conformance"]
        static = {k: v for k, v in CONFORMANCE.items() if k not in lib.VECTOR_FIELDS} | {
            "kind": "static", "static_checks": [{"kind": "xref_absence", "spec": "x"}]}
        depth = lambda **fields: lambda o: (o["sameness"].update(method="depth", depth=6, **fields),
                                            o["lean"].pop("locality"))
        cases = [
            (lambda o: None, "boundary"),
            (lambda o: (conformance(o).update(surface=["B.check/2", BOUNDARY[0]], boundary=False)), "conformant"),
            (lambda o: o.pop("conformance"), "agreed"),
            (lambda o: o.update(conformance=static), "agreed"),
            (lambda o: o["sameness"]["predicates"].remove("obligationWitness"), "dual"),
            (lambda o: o["sameness"]["predicates"].remove("obligation"), "dual"),
            (lambda o: o["sameness"]["certificates"].remove("control"), "dual"),
            (lambda o: o["sameness"]["certificates"].remove("witnesses"), "dual"),
            (lambda o: o["lean"].pop("locality"), "dual"),
            (depth(), "dual"),
            (depth(max_states=100), "boundary"),
            (lambda o: (o.pop("sameness"), o["lean"].pop("locality")), "dual"),
            (lambda o: o["lean"]["witnesses"].clear(), "modeled"),
            (lambda o: (o["quint"]["witnesses"].append("otherWitness"),  # a Quint witness without a Lean twin
                        o["sameness"]["predicates"].append("otherWitness")), "modeled"),
            (lambda o: o["lean"].pop("control"), "modeled"),
            (lambda o: o.pop("lean"), "modeled"),
            (lambda o: (o.pop("quint"), o.pop("sameness"), o.update(lean=deepcopy(LEAN_BLOCK))), "modeled"),
            (lambda o: (o.pop("quint"), o.pop("lean")), None),
        ]
        for change, expected in cases:
            with self.subTest(expected=expected):
                self.assertEqual(expected, self.level(change))

    def test_conformant_needs_killed_mutants_and_a_reviewed_type_inventory(self):
        def mutants(change):
            m = deepcopy(MUTANTS)
            change(m)
            return m
        survivor = {"equivalent": "renamed only"}
        vacuous = lambda by: lambda o: o.update(vacuous_conjuncts=[
            {"model": "quint", "conjunct": "once", "mutant": "E2", "enforced_by": by}])
        for name, m, change in [
                ("adapter kill missing", mutants(lambda m: m["mutants"][4].update(expect=survivor)), None),
                ("guard without a killed code mutant", mutants(lambda m: m["guards"].append(
                    {"model": "lean", "conjunct": "once"})), None),
                ("guard killed only through a conjunct mutant", mutants(lambda m: (
                    m["mutants"][0].pop("guard"),
                    m["mutants"].append(mutant("N1", "conjunct", "rho_two", {"killed_by": "quint_verify"},
                                               guard=0)))), None),
                ("no mutant file", None, None),
                ("types not reviewed", MUTANTS, lambda o: o["conformance"].pop("types_reviewed_sha256")),
                ("vacuous conjunct not enforced", MUTANTS, vacuous("E2")),
                ("vacuous conjunct enforced by an adapter mutant", MUTANTS, vacuous("A1")),
                ("vacuous conjunct enforced by an adapter mutant VC_T kills", MUTANTS, vacuous("A3")),
                ("vacuous conjunct enforced by a code mutant another check kills",
                 mutants(lambda m: m["mutants"][0].update(expect={"killed_by": "ST"})), vacuous("E1"))]:
            with self.subTest(name=name):
                self.assertEqual("agreed", self.level(change or (lambda o: None), m))
        self.assertEqual("boundary", self.level(vacuous("E1")))

    def test_over_claiming_fails_and_under_claiming_warns(self):
        over = self.edit("b.m", lambda o: o.update(level="dual"))
        self.assertIn("b.m: level dual over-claims; the evidence supports modeled", self.problems(over))
        under = self.with_ob("b.full", {**deepcopy(FULL), "level": "dual"})
        report = self.audit(under)
        self.assertEqual([], report.problems)
        self.assertIn("b.full: level dual under-claims; the evidence supports boundary; raise it",
                      report.warnings)
        self.assertEqual("boundary", self.audit(self.with_ob("b.full", deepcopy(FULL))).levels["b.full"])

    def test_loose_caps_the_level_at_agreed(self):
        self.assertEqual("agreed", self.level(lambda o: o.update(model_fit="loose")))
        loose = self.with_ob("b.full", {**deepcopy(FULL), "model_fit": "loose"})
        self.assertIn("b.full: level boundary over-claims; the evidence supports agreed", self.problems(loose))

    def test_by_construction_requires_static_conformance(self):
        vectors = self.with_ob("b.full", {**deepcopy(FULL), "model_fit": "by_construction", "level": "agreed"})
        self.assertIn("b.full: model_fit by_construction requires static conformance", self.problems(vectors))
        static = deepcopy(vectors)
        conformance = static["obligations"]["b.full"]["conformance"]
        for key in ("vectors", "generator", "kernel_check"):
            conformance.pop(key)
        conformance.update(kind="static", static_checks=[{"kind": "xref_absence", "spec": "no writes"}])
        report = self.audit(static)
        self.assertEqual([], report.problems)
        self.assertEqual("agreed (static conformance)", report.levels["b.full"])
        self.assertEqual("agreed", self.level(lambda o: o.update(model_fit="by_construction")))

    def test_conformance_fields_follow_its_kind(self):
        static = self.with_ob("b.full", {**deepcopy(FULL), "level": "agreed"})
        static["obligations"]["b.full"]["conformance"]["kind"] = "static"
        problems = self.problems(static)
        self.assertIn("b.full.conformance: static conformance needs static_checks", problems)
        self.assertIn("b.full.conformance: static conformance takes no vectors", problems)
        vectors = self.with_ob("b.full", deepcopy(FULL))
        vectors["obligations"]["b.full"]["conformance"].pop("kernel_check")
        self.assertIn("b.full.conformance: vector conformance needs kernel_check", self.problems(vectors))
        flag = self.with_ob("b.full", deepcopy(FULL))
        flag["obligations"]["b.full"]["conformance"]["boundary"] = False
        self.assertIn("b.full.conformance: boundary is false but the surface names a registered boundary",
                      self.problems(flag))

    def test_sameness_fields_follow_its_method(self):
        bad = self.with_ob("b.full", deepcopy(FULL))
        bad["obligations"]["b.full"]["sameness"].update(depth=3, reason="slow")
        problems = self.problems(bad)
        self.assertIn("b.full.sameness: depth belongs only to method depth", problems)
        self.assertIn("b.full.sameness: reason belongs only to method sampled", problems)
        sampled = self.with_ob("b.full", deepcopy(FULL))
        sampled["obligations"]["b.full"]["sameness"]["method"] = "sampled"
        self.assertIn("b.full.sameness: method sampled needs reason", self.problems(sampled))
        depth = self.with_ob("b.full", deepcopy(FULL))
        depth["obligations"]["b.full"]["sameness"]["method"] = "depth"
        self.assertIn("b.full.sameness: method depth needs depth", self.problems(depth))
        other = self.with_ob("b.full", deepcopy(FULL))
        other["obligations"]["b.full"]["sameness"]["instance"] = "I1"  # Quint has one instance, its constants
        self.assertIn('b.full.sameness.instance: expected "I0"', self.problems(other))

    def test_a_method_formal_vectors_has_no_family_for_is_refused(self):
        """reachable and depth are schema-valid, levelled and ranked (R5), but formal_vectors has no
        quint-reach, their family: the audit refuses them until F2 adds it, at any stated level (an
        under-claim only warns) and on a superseded obligation too."""
        for method, fields in (("reachable", {"max_states": 10}), ("depth", {"depth": 6, "max_states": 10})):
            change = lambda o: (o["sameness"].update(method=method, **fields), o["lean"].pop("locality"))
            self.assertEqual("boundary", self.level(change))
            for stated in ({}, {"level": "modeled"}, {"superseded_by": "b.m"}):
                with self.subTest(method=method, **stated):
                    full = self.edit("b.full", lambda o: (change(o), o.update(stated)),
                                     self.with_ob("b.full", deepcopy(FULL)))
                    self.assertEqual([REFUSED_METHOD.format(method)], self.audit(full).problems)

    def test_every_other_method_is_accepted(self):
        """The refusal holds reachable and depth alone: every other method, local and sampled, is no
        problem at the level it supports, at any stated level and on a superseded obligation too."""
        accepted = {"local": lambda o: None,
                    "sampled": lambda o: (o["sameness"].update(method="sampled", reason="the state space is too large"),
                                          o["lean"].pop("locality"))}
        self.assertEqual(sorted(lib.METHOD_RANK), sorted([*accepted, "reachable", "depth"]))
        for method, change in accepted.items():
            self.assertEqual("boundary", self.level(change))
            for stated in ({}, {"level": "modeled"}, {"superseded_by": "b.m"}):
                with self.subTest(method=method, **stated):
                    full = self.edit("b.full", lambda o: (change(o), o.update(stated)),
                                     self.with_ob("b.full", deepcopy(FULL)))
                    self.assertEqual([], self.audit(full).problems)

    def test_mutant_files_fail_closed(self):
        full = self.with_ob("b.full", deepcopy(FULL))
        self.assertEqual([], self.audit(full).problems)
        anchored = "b.full: mutant E1 anchor occurs {} times in apps/b/lib/b.ex"
        for change, expected in [
                (lambda m: m["mutants"][0].update(anchor="do:"), anchored.format(2)),
                (lambda m: m["mutants"][0].update(anchor="absent"), anchored.format(0)),
                (lambda m: m["mutants"][0].update(target="../b.ex"),
                 "b.full.mutants[0].target: expected a relative path"),
                (lambda m: m["mutants"][0].update(guard=1), "b.full: mutant E1 guard 1 is not an index into guards"),
                (lambda m: m["mutants"][2].update(guard=0), "b.full: mutant A1 guard 0 is not an index into guards"),
                (lambda m: m["mutants"][1].update(expect={"model_gap": "not listed"}),
                 "b.full: mutant E2 model_gap quotes no not_established item"),
                (lambda m: m["mutants"][1].update(id="E1"), "b.full: mutant id E1 occurs twice"),
                (lambda m: m.update(obligation="b.m"), "b.full: mutant file formal/mutants/b.full.json is for b.m"),
                (lambda m: m["mutants"][1].update(expect={"killed_by": "VC_T", "equivalent": "x"}),
                 "b.full.mutants[1].expect: expected exactly one of"),
        ]:
            with self.subTest(expected=expected):
                m = deepcopy(MUTANTS)
                change(m)
                self.write("formal/mutants/b.full.json", json.dumps(m))
                self.assertIn(expected, self.problems(full))
        quoted = deepcopy(MUTANTS)
        quoted["mutants"][1]["expect"] = {"model_gap": "the model omits it: refinement for all histories"}
        quoted["mutants"].append(mutant("N1", "conjunct", "rho_two", {"killed_by": "quint_verify"}, guard=0))
        self.write("formal/mutants/b.full.json", json.dumps(quoted))
        self.assertEqual([], self.audit(full).problems)
        self.write("formal/mutants/b.full.json", '{"obligation": "b.full", "obligation": "b.m"}')
        self.assertIn("b.full: unreadable mutant file formal/mutants/b.full.json: duplicate JSON key: obligation",
                      self.problems(full))
        (self.root / "formal/mutants/b.full.json").unlink()
        self.assertIn("b.full: missing file formal/mutants/b.full.json", self.problems(full))

    def test_vacuous_conjuncts_name_mutants_of_the_file(self):
        bad = self.with_ob("b.full", {**deepcopy(FULL), "vacuous_conjuncts": [
            {"model": "quint", "conjunct": "once", "mutant": "N-once", "enforced_by": "E1"}]})
        self.assertIn("b.full: vacuous conjunct once names unknown mutant N-once", self.problems(bad))


def guarded(*models):
    """MUTANTS with guards of these models, each guard with a killed code mutant."""
    m = deepcopy(MUTANTS)
    m["guards"] = [{"model": model, "conjunct": f"conjunct {i}"} for i, model in enumerate(models)]
    killers = [mutant(f"G{i}", "code", "rule_one", {"killed_by": "VC_T"}, guard=i) for i in range(len(models))]
    m["mutants"] = killers + [x for x in m["mutants"] if x["id"] != "E1"]
    return m


# m_spec's step as two actions: one fence conjunct in first, two in second.
TWO_ACTIONS = """  action step = any { first, second }
  action second = all { not(GUARDED) or x <= 9, not(GUARDED) or x != 5, x' = x }
  action first = all {"""


class GuardsTest(Fixture):
    """A9: a mutant file's guards list every fence conjunct of the Quint spec (shape.py counts them);
    RegistryPins counts the Lean twin's."""

    def setUp(self):
        super().setUp()
        self.registry = self.with_ob("b.full", deepcopy(FULL))

    def guarded(self, *models):
        """The audit's problems once the guards are of these models, each with its killed code mutant."""
        self.write("formal/mutants/b.full.json", json.dumps(guarded(*models)))
        return self.problems()

    def test_quint_guards_number_the_specs_fence_conjuncts(self):
        self.assertEqual("[]", self.guarded("quint"))
        self.assertEqual("[]", self.guarded("quint", "lean", "lean"))  # the twin's count is RegistryPins'
        expected = "b.full: guards list {} Quint conjuncts; shape.py counts 1 fence conjuncts in m_spec"
        self.assertIn(expected.format(0), self.guarded())
        self.assertIn(expected.format(2), self.guarded("quint", "quint"))
        self.assertIn(expected.format(0), self.guarded("lean"))

    def test_the_count_sums_the_fence_conjuncts_of_every_action(self):
        self.write("formal/quint/m.qnt", QUINT.replace("  action step = all {", TWO_ACTIONS, 1))
        self.registry["obligations"]["b.full"]["sameness"]["quotes"] = [{"lean": "Good.step_shape", "quint": "first"}]
        self.write("formal/lean/BizKitGood.lean", LEAN.replace("action step = all {", "action first = all {"))
        self.assertEqual("[]", self.guarded("quint", "quint", "quint"))
        self.assertIn("b.full: guards list 2 Quint conjuncts; shape.py counts 3 fence conjuncts in m_spec",
                      self.guarded("quint", "quint"))

    def test_the_count_reads_the_registered_guard_constant(self):
        """A spec guarded by FENCED, registered as its guard_const: its fence conjuncts are counted under
        FENCED, never under the default constant, which the spec does not declare."""
        self.write("formal/quint/fenced.qnt", QUINT.replace("GUARDED", "FENCED"))
        fenced = self.edit("b.full", lambda o: o["quint"].update(file="formal/quint/fenced.qnt", guard_const="FENCED"))
        counted = lambda: [p for p in self.audit(fenced).problems if "fence conjuncts" in p]  # A9's alone
        self.write("formal/mutants/b.full.json", json.dumps(guarded("quint")))
        self.assertEqual([], counted())
        self.write("formal/mutants/b.full.json", json.dumps(guarded("quint", "quint")))
        self.assertEqual(["b.full: guards list 2 Quint conjuncts; shape.py counts 1 fence conjuncts in m_spec"],
                         counted())

    def test_a_spec_shape_py_cannot_read_fails_closed(self):
        self.write("formal/quint/m.qnt", QUINT.replace("  val label", "  val tilde = ~x\n  val label", 1))
        self.assertIn("b.full: shape.py cannot count the fence conjuncts of m_spec", self.problems())
        valueless = QUINT.replace("x >= 0,", "x >= LIMIT,", 1).replace("  var x", "  const LIMIT: int\n  var x", 1)
        self.write("formal/quint/m.qnt", valueless)  # step reads; its action reads a valueless constant
        self.assertIn("b.full: shape.py cannot count the fence conjuncts of m_spec", self.problems())
        self.write("formal/quint/m.qnt", QUINT)
        stepless = self.edit("b.full", lambda o: o["quint"].update(spec="other"))  # no action step to read
        self.assertIn("b.full: shape.py cannot count the fence conjuncts of other", self.problems(stepless))


# RegistryPins' last command once modules Base and Good are registered: every declaration of each,
# and an error for each axiom outside the allowlist.
AXIOM_AUDIT = """
open Lean Elab Command in
run_cmd do
  let env ← getEnv
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  for m in [`Base, `BizKitGood] do
    let some i := env.getModuleIdx? m | throwError "RegistryPins: module {m} is not imported"
    let names := env.header.moduleData[i.toNat]!.constNames
    for n in names do
      for a in ← liftCoreM (collectAxioms n) do
        unless allowed.contains a do throwError "RegistryPins: {n} of {m} depends on axiom {a}"
    logInfo m!"{m}: {names.size} declarations within propext, Classical.choice, Quot.sound"
"""


class PinsTest(Fixture):
    """A12: RegistryPins.lean pins each statement, checks each registered name, counts the Lean
    twin's fence conjuncts, and audits the registered modules' axioms."""

    def setUp(self):
        super().setUp()
        self.registry = self.with_ob("b.full", deepcopy(FULL))

    def pins(self, reg=None, base=None):
        text, problems = module.pins(self.root, reg or self.registry, base)
        self.assertEqual([], problems)
        return text

    def test_pins_pin_statements_check_names_and_audit_axioms(self):
        text = self.pins()
        self.assertTrue(text.startswith("import Lean\nimport BizKitGood\n"), text)
        for line in ["-- b.full", 'run_cmd RegistryPins.pin ``Good.good_safe "True"',
                     'run_cmd RegistryPins.pin ``Good.bridge_safe "True ∧ True"', "#check @Good.witness_reachable",
                     "#check @Good.control_violates", "#check @Good.step_shape",
                     "#check @Good.obligation_local", "#guard Good.fenceConjuncts = 1",
                     "set_option linter.unusedVariables false"]:
            self.assertIn(line + "\n", text)
        self.assertEqual(2, text.count('run_cmd RegistryPins.pin ``Good.good_safe "True"\n'))  # a.good, b.full
        self.assertNotIn(":= @Good.", text)
        self.assertEqual(1, text.count("\n#guard "))  # a.good has no mutant file
        self.assertNotIn("#check @Good.good_safe", text)

    def test_the_axiom_audit_covers_every_registered_module_and_refuses_other_axioms(self):
        text = self.pins(self.edit("b.full", lambda o: o["lean"].update(modules=["BizKitGood", "Base"])))
        self.assertTrue(text.startswith("import Lean\nimport Base\nimport BizKitGood\n"), text)
        self.assertTrue(text.endswith(AXIOM_AUDIT), text)

    def test_the_twins_fence_count_is_its_lean_guards_else_the_quint_guards_it_transliterates(self):
        for models, count in [((), 0), (("quint",), 1), (("quint", "lean", "lean"), 2), (("lean",), 1)]:
            with self.subTest(models=models):
                self.write("formal/mutants/b.full.json", json.dumps(guarded(*models)))
                self.assertIn(f"#guard Good.fenceConjuncts = {count}\n", self.pins())
        self.write("formal/mutants/b.full.json", json.dumps(MUTANTS))
        nested = self.edit("b.full", lambda o: o["lean"]["model_theorem"].update(name="Good.K.safe"))
        self.assertIn("#guard Good.K.fenceConjuncts = 1\n", self.pins(nested))  # the model theorem's namespace

    def test_a_strengthened_statement_pins_its_bridge_against_the_base_statement(self):
        base = deepcopy(self.registry)
        head = self.edit("b.full", lambda o: (
            o["lean"]["model_theorem"].update(statement="True ∨ False"),
            o["lean"].update(strengthens={"old_sha256": sha("True"), "bridge": "Good.stronger"})))
        self.assertIn('run_cmd RegistryPins.bridge ``Good.stronger "True ∨ False" "True"\n',
                      self.pins(head, module.Snapshot(base, {})))
        for base_statement, old, why in [("True ∨ False", "True", "the base already states it"),
                                         ("True ∨ False", "True ∨ False", "it names the unchanged statement"),
                                         ("False", "True", "no base statement has the hash (R8 reports it)")]:
            with self.subTest(why=why):
                stated = self.edit("b.full", lambda o: o["lean"]["model_theorem"].update(statement=base_statement),
                                   base)
                named = self.edit("b.full", lambda o: o["lean"]["strengthens"].update(old_sha256=sha(old)), head)
                text = self.pins(named, module.Snapshot(stated, {}))
                self.assertIn("#check @Good.stronger\n", text)
                self.assertNotIn("RegistryPins.bridge ``Good.stronger", text)
        self.assertEqual(["b.full: lean.strengthens needs --base-ref, which holds the statement it strengthens"],
                         module.pins(self.root, head)[1])

    def test_statements_reach_lean_only_as_string_literals(self):
        """Pasted into `example : <statement> := @<name>`, "True := trivial --" proves True and comments
        out the pin. RegistryPins elaborates each statement from a string literal instead, as exactly
        one term with no hole left, and checks it against the constant's type."""
        for statement, literal in [("True := trivial --", '"True := trivial --"'),
                                   ('a "b" \\ c\nd\te\x01\U000e0001', '"a \\"b\\" \\\\ c\\nd\\te\\u0001\U000e0001"')]:
            with self.subTest(statement=statement):
                text = self.pins(self.edit("b.full", lambda o: o["lean"]["model_theorem"].update(statement=statement)))
                self.assertIn(f"run_cmd RegistryPins.pin ``Good.good_safe {literal}\n", text)
                self.assertNotIn("True := trivial", text.replace(literal, ""))
        for line in ["  let stx ← match Parser.runParserCategory (← getEnv) `term text with",
                     "    | .ok stx => pure (stx.rewriteBottomUp (·.setInfo .none))",
                     "  if type.hasMVar || type.hasSorry then",
                     "  let type := (← getConstInfo name).type\n"
                     "  unless ← isDefEq (← RegistryPins.stated statement) type do",
                     "  let type := (← getConstInfo name).type\n"
                     "  unless ← isDefEq (← mkArrow (← RegistryPins.stated new) (← RegistryPins.stated old)) "
                     "type do"]:
            self.assertIn(line + "\n", self.pins())

    def test_pin_and_bridge_refuse_a_statement_other_than_the_constants_type(self):
        """A `pin` or `bridge` that compared the statement with itself, not with the constant's type,
        would pass every pin. Controls compiled with the pins fail the compile (#guard_msgs) unless each
        refuses a wrong statement of True.intro with exactly its error."""
        for control in ['/-- error: RegistryPins: True.intro states True, not the pinned False -/\n#guard_msgs in\n'
                        'run_cmd RegistryPins.pin ``True.intro "False"\n',
                        '/-- error: RegistryPins: True.intro states True, not (True) → (True) -/\n#guard_msgs in\n'
                        'run_cmd RegistryPins.bridge ``True.intro "True" "True"\n']:
            self.assertIn(control, self.pins())

    def test_ci_compiles_the_pins_with_warnings_as_errors(self):
        """A `sorry` is only a warning: the Lean job's compile of RegistryPins must make it an error."""
        workflow = (source.parents[1] / ".github/workflows/formal-coverage.yml").read_text(encoding="utf-8")
        compiles = [line for line in workflow.splitlines() if "lake env lean" in line and "RegistryPins.lean" in line]
        self.assertEqual(1, len(compiles), compiles)
        self.assertIn("lake env lean -DwarningAsError=true ", compiles[0])

    def test_a_vector_specs_inv_is_decide_of_what_its_products_theorems_prove(self):
        def product(o, name, claim, vectors):
            o["lean"]["bridge_theorem"] = {"name": f"Good.P.{name}",
                                           "statement": f"∀ {{σ : Good.P.State}}, Good.P.Reachable σ → {claim}"}
            o["conformance"]["vectors"] = vectors
        restaurant = "apps/b/test/fixtures/formal/r.vec"
        self.write(restaurant, VECTORS.replace("b.full spec=Good.spec", "b.r spec=Good.rSpec", 1))
        reg = self.edit("b.full", lambda o: product(o, "k_safe", "Good.K.Safe σ.k", CONFORMANCE["vectors"]))
        reg["obligations"]["b.r"] = deepcopy(reg["obligations"]["b.full"])
        product(reg["obligations"]["b.r"], "r_safe", "Good.R.Safe σ.r", restaurant)
        text = self.pins(reg)  # a.good's model theorem is Good's, not Good.P's
        for spec in ("Good.spec", "Good.rSpec"):
            self.assertIn(f'run_cmd RegistryPins.inv ``{spec} ["Good.K.Safe σ.k", "Good.R.Safe σ.r"]\n', text)
        self.assertIn('run_cmd RegistryPins.inv ``Good.spec ["True", "True ∧ True"]\n',
                      self.pins())  # a.good's model theorem and b.full's bridge, in id order
        self.assertEqual(1, self.pins().count("run_cmd RegistryPins.inv "))  # a.good has no vectors
        self.assertIn("  elabCommand (← `(example : ∀ $σ:ident, $(mkIdent (spec ++ `inv)) $σ = [$decides,*] := "
                      "fun _ => rfl))\n", text)

    def test_inv_claims_reach_lean_only_as_string_literals(self):
        """Each claim is parsed as exactly one term inside RegistryPins.inv, never pasted between
        `decide (` and `)`, where a claim's unbalanced bracket or comment could change the pin."""
        claim = 'Good.K.Safe σ.k), decide (True "x"'
        reg = self.edit("b.full", lambda o: o["lean"]["bridge_theorem"].update(
            statement=f"∀ {{σ : Good.P.State}}, Good.P.Reachable σ → {claim}"))
        self.assertIn('run_cmd RegistryPins.inv ``Good.spec ["True", "Good.K.Safe σ.k), decide (True \\"x\\""]\n',
                      self.pins(reg))
        for line in ["def RegistryPins.inv (spec : Name) (claims : List String) : CommandElabM Unit := do",
                     "    match Parser.runParserCategory (← getEnv) `term claim with",
                     "    | .ok stx => `(decide ($(⟨stx.rewriteBottomUp (·.setInfo .none)⟩)))",
                     "  let σ := mkIdent `σ"]:
            self.assertIn(line + "\n", self.pins(reg))

    def test_a_vector_file_that_names_no_spec_has_no_inv_pin(self):
        self.write("apps/b/test/fixtures/formal/b.vec", VECTORS.replace(" spec=Good.spec", "", 1))
        text, problems = module.pins(self.root, self.registry)
        self.assertEqual(["b.full: the first line of apps/b/test/fixtures/formal/b.vec names no `spec=<Lean name>`"],
                         problems)
        self.assertNotIn("RegistryPins.inv ``", text)

    def test_unreadable_mutant_files_are_problems(self):
        self.write("formal/mutants/b.full.json", '{"obligation": "b.full", "obligation": "b.m"}')
        _, problems = module.pins(self.root, self.registry)
        self.assertIn("b.full: unreadable mutant file formal/mutants/b.full.json: duplicate JSON key: obligation",
                      problems)


class RatchetTest(Fixture):
    def setUp(self):
        super().setUp()
        self.base = self.with_ob("b.full", deepcopy(FULL))
        self.registry = deepcopy(self.base)

    def ratchet(self, change=lambda o: None, mutants=None):
        head = self.edit("b.full", change)
        if mutants:
            self.write("formal/mutants/b.full.json", json.dumps(mutants))
        return self.audit(head, base=module.Snapshot(self.base, {"b.full": MUTANTS}))

    def assertRatchet(self, expected, change=lambda o: None, mutants=None):
        self.assertIn(expected, str(self.ratchet(change, mutants).problems))

    def test_unchanged_head_passes(self):
        self.assertEqual([], self.ratchet().problems)

    def test_a_schema_invalid_head_reports_its_schema_problem_not_a_traceback(self):
        self.assertEqual(["b.full: missing key level"], self.ratchet(lambda o: o.pop("level")).problems)

    def test_dropping_a_witness_fails(self):
        self.base["obligations"]["b.full"]["quint"]["witnesses"].append("otherWitness")
        self.assertRatchet("ratchet R4: b.full quint.witnesses lost ['otherWitness']")

    def test_lowering_quint_bounds_fails(self):
        self.assertRatchet("ratchet R4: b.full quint.max_steps fell from 6 to 4",
                           lambda o: o["quint"].update(max_steps=4, witness_max_steps=6))
        self.assertRatchet("ratchet R4: b.full quint.witness_max_steps fell from 6 to 4",
                           lambda o: o["quint"].update(witness_max_steps=4))
        self.assertRatchet("ratchet R4: b.full quint.run.samples fell from 3000 to 100",
                           lambda o: o["quint"].update(run={"samples": 100, "steps": 25}))
        self.assertRatchet("ratchet R4: b.full quint.run.steps fell from 25 to 5",
                           lambda o: o["quint"].update(run={"samples": 3000, "steps": 5}))
        self.assertRatchet("ratchet R4: b.full quint.control fell from True to False",
                           lambda o: (o["quint"].pop("control"), o["lean"].pop("control")))

    def test_downgrading_the_sameness_method_fails(self):
        """The method rank sampled < depth < reachable = local (§2.5 R5). An equal rank adds no
        problem: the audit's refusal of reachable and depth (before F2) is the only one."""
        method = lambda **fields: lambda o: (o["sameness"].update(fields), o["lean"].pop("locality"))
        depth = lambda k: method(method="depth", depth=k, max_states=10)
        sampled = method(method="sampled", reason="the state space is too large")
        self.assertRatchet("ratchet R5: b.full sameness.method fell from local to depth 6", depth(6))
        self.assertRatchet("ratchet R5: b.full sameness.method fell from local to sampled", sampled)
        self.assertEqual([REFUSED_METHOD.format("reachable")],
                         self.ratchet(method(method="reachable", max_states=10)).problems)
        self.assertRatchet("ratchet R5: b.full sameness.quotes lost [('Good.step_shape', 'step')]",
                           lambda o: o["sameness"].update(quotes=[{"lean": "Good.step_shape", "quint": "init"}]))
        self.base["obligations"]["b.full"]["sameness"].update(method="depth", depth=6, max_states=10)
        self.base["obligations"]["b.full"]["lean"].pop("locality")
        self.assertEqual([], self.ratchet().problems)
        self.assertRatchet("ratchet R5: b.full sameness.method fell from depth 6 to depth 4", depth(4))
        self.assertRatchet("ratchet R5: b.full sameness.method fell from depth 6 to sampled", sampled)

    def test_shrinking_sameness_evidence_fails(self):
        self.assertRatchet("ratchet R5: b.full sameness.itf.traces fell from 10 to 5",
                           lambda o: o["sameness"]["itf"].update(traces=5))
        self.assertRatchet("ratchet R5: b.full sameness.edges.max fell from 10 to 9",
                           lambda o: o["sameness"]["edges"].update(max=9))
        self.base["obligations"]["b.full"]["sameness"]["predicates"].append("otherWitness")
        self.assertRatchet("ratchet R5: b.full sameness.predicates lost ['otherWitness']")

    def test_lowering_conformance_minimums_fails(self):
        self.assertRatchet("ratchet R6: b.full conformance.min.vectors fell from 10 to 9",
                           lambda o: o["conformance"]["min"].update(vectors=9))
        self.assertRatchet("ratchet R6: b.full conformance.min.steps fell from 50 to 49",
                           lambda o: o["conformance"]["min"].update(steps=49))
        self.assertRatchet("ratchet R6: b.full conformance.min.probe_states fell from 4 to 3",
                           lambda o: o["conformance"]["min"].update(probe_states=3))
        self.assertRatchet("ratchet R6: b.full conformance.min.verdict_classes lost ['ok']",
                           lambda o: o["conformance"]["min"]["verdict_classes"].remove("ok"))
        self.assertRatchet("ratchet R6: b.full conformance.boundary fell from True to False",
                           lambda o: o["conformance"].update(boundary=False, surface=["B.check/2"]))

    def test_shrinking_the_conformance_scope_fails(self):
        self.assertRatchet("ratchet R6: b.full conformance.surface lost ['B.check/2']",
                           lambda o: o["conformance"].update(surface=BOUNDARY))
        self.assertRatchet("ratchet R6: b.full conformance.frame_types lost ['noted']",
                           lambda o: o["conformance"].update(frame_types=[]))
        self.assertRatchet("ratchet R6: b.full conformance.instances lost ['I1']",
                           lambda o: o["conformance"].update(instances=["I0"]))

    def test_removing_or_reviving_a_killed_mutant_fails(self):
        dropped = deepcopy(MUTANTS)
        dropped["mutants"].pop(0)
        dropped["guards"] = []
        self.assertRatchet("ratchet R7: b.full mutants lost ['E1']", mutants=dropped)
        survived = deepcopy(MUTANTS)
        survived["mutants"][2]["expect"] = {"equivalent": "now harmless"}
        self.assertRatchet("ratchet R7: b.full mutants.killed lost ['A1']", mutants=survived)
        relinked = deepcopy(MUTANTS)
        relinked["mutants"][2]["expect"] = {"killed_by": "VC_T"}
        self.assertEqual([], self.ratchet(mutants=relinked).problems)

    def test_lowering_the_level_or_removing_an_obligation_fails(self):
        self.assertRatchet("ratchet R3: b.full level fell from boundary to dual",
                           lambda o: (o.update(level="dual"), o.pop("sameness"), o.pop("conformance"),
                                      o["lean"].pop("locality")))
        head = deepcopy(self.base)
        head["obligations"].pop("b.full")
        self.assertIn("ratchet R2: obligation b.full removed",
                      str(self.audit(head, base=module.Snapshot(self.base, {"b.full": MUTANTS})).problems))

    def test_a_superseded_obligation_may_go_once_its_successor_carries_its_evidence(self):
        self.base["obligations"]["b.full"]["superseded_by"] = "b.next"
        head = deepcopy(self.base)
        head["obligations"]["b.next"] = head["obligations"].pop("b.full")
        head["obligations"]["b.next"].pop("superseded_by")
        head["obligations"]["b.next"]["conformance"].update(
            mutants="formal/mutants/b.next.json", vectors="apps/b/test/fixtures/formal/b_next.vec",
            generator=["formal_vectors", "gen", "b.next"], test="apps/b/test/formal/b_next_vectors_test.exs")
        self.write("formal/mutants/b.next.json", json.dumps({**MUTANTS, "obligation": "b.next"}))
        self.write("apps/b/test/formal/b_next_vectors_test.exs", REPLAY_TEST.replace("b.vec", "b_next.vec"))
        self.write("apps/b/test/fixtures/formal/b_next.vec", VECTORS.replace("b.full", "b.next"))
        base = module.Snapshot(self.base, {"b.full": MUTANTS})
        self.assertEqual([], self.audit(head, base=base).problems)
        head["obligations"]["b.next"]["quint"]["max_steps"] = 4
        self.assertIn("ratchet R2: obligation b.full removed; its successor b.next does not carry its "
                      "level and evidence", str(self.audit(head, base=base).problems))

    def test_shrinking_not_established_needs_stronger_evidence(self):
        self.base["obligations"]["b.full"]["not_established"].append("histories beyond I1")
        self.assertRatchet("ratchet R9: b.full not_established lost ['histories beyond I1'] "
                           "without stronger level or evidence")
        self.assertEqual([], self.ratchet(lambda o: o["conformance"]["instances"].append("I2")).problems)

    def test_changing_a_pinned_statement_needs_strengthens_or_restated(self):
        changed = lambda o: o["lean"]["model_theorem"].update(statement="True ∨ False")
        self.assertRatchet("ratchet R8: b.full lean.model_theorem.statement changed without "
                           "strengthens or restated", changed)
        strengthened = lambda o: (changed(o), o["lean"].update(
            strengthens={"old_sha256": sha("True"), "bridge": "Good.stronger"}))
        self.assertEqual([], self.ratchet(strengthened).problems)
        weakly = lambda o: (changed(o), o["lean"].update(
            strengthens={"old_sha256": sha("False"), "bridge": "Good.stronger"}))
        self.assertRatchet("ratchet R8: b.full lean.model_theorem.statement changed without "
                           "strengthens or restated", weakly)
        stale = lambda o: (changed(o), o.update(restated={"from_sha256": sha("False"), "reason": "typo"}))
        self.assertRatchet("ratchet R8: b.full lean.model_theorem.statement changed", stale)
        restated = lambda o: (changed(o), o.update(restated={"from_sha256": sha("True"), "reason": "rename"}))
        report = self.ratchet(restated)
        self.assertEqual([], report.problems)
        self.assertEqual(["RESTATED b.full lean.model_theorem.statement: rename"], report.restated)
        self.assertRatchet("ratchet R8: b.full lean.bridge_theorem.statement changed",
                           lambda o: o["lean"].pop("bridge_theorem"))


class BaseRefTest(unittest.TestCase):
    """The four v1 BaseRefTest cases, now above `__main__`, and v1 bases migrated in memory."""

    def setUp(self):
        self.dir = TemporaryDirectory()
        self.root = Path(self.dir.name)
        self.git("init", "-q")
        self.commit("bootstrap", "--allow-empty")

    def tearDown(self):
        self.dir.cleanup()

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.root), *args], check=True, capture_output=True, text=True)

    def commit(self, message, *args):
        self.git("add", "-A")
        self.git("-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", *args, "-m", message)

    def write(self, path, text):
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).write_text(text)

    def load(self, ref="HEAD"):
        return module.load_base(self.root, ref, lambda v1: lib.migrate_v1(v1, RECORDS))

    def test_invalid_ref_fails_closed(self):
        base, problem = self.load("refs/does-not-exist")
        self.assertIsNone(base)
        self.assertIn("cannot resolve ratchet base refs/does-not-exist", problem)

    def test_existing_commit_without_registry_or_coverage_is_bootstrap(self):
        self.assertEqual((None, None), self.load())

    def test_existing_registry_is_loaded_and_bad_json_fails(self):
        reg = registry(**{"b.full": FULL})
        self.write(lib.REGISTRY, json.dumps(reg))
        self.commit("registry without its mutant file")  # no mutant evidence to ratchet, not a problem
        self.assertEqual((module.Snapshot(reg, {}, False), None), self.load())
        self.write("formal/mutants/b.full.json", json.dumps(MUTANTS))
        self.commit("registry")
        self.assertEqual((module.Snapshot(reg, {"b.full": MUTANTS}, False), None), self.load())
        self.write(lib.REGISTRY, "{not json")
        self.commit("bad")
        base, problem = self.load()
        self.assertIsNone(base)
        self.assertIn(f"unreadable ratchet base HEAD:{lib.REGISTRY}", problem)

    def test_a_base_with_both_files_is_its_registry(self):
        reg = registry(**{"b.full": FULL})
        self.write(lib.REGISTRY, json.dumps(reg))
        self.write(lib.COVERAGE, json.dumps({"covered": {}, "uncovered": ["a", "b", "c"]}))
        self.commit("registry beside the retired v1 file")
        self.assertEqual((module.Snapshot(reg, {}, False), None), self.load())

    def test_duplicate_base_key_fails_closed(self):
        self.write(lib.REGISTRY, '{"obligations": {"scf_core.ledger": {"quint": {}}, '
                                 '"scf_core.ledger": {"lean": {}}}, "uncovered": []}')
        self.commit("ambiguous")
        base, problem = self.load()
        self.assertIsNone(base)
        self.assertIn("unreadable ratchet base", problem)
        self.assertIn("duplicate JSON key: scf_core.ledger", problem)

    def test_bad_base_mutant_file_fails_closed(self):
        self.write(lib.REGISTRY, json.dumps(registry(**{"b.full": FULL})))
        self.write("formal/mutants/b.full.json", '{"obligation": 1, "obligation": 2}')
        self.commit("mutants")
        base, problem = self.load()
        self.assertIsNone(base)
        self.assertIn("unreadable ratchet base HEAD:formal/mutants/b.full.json: duplicate JSON key", problem)

    def test_schema_invalid_base_registry_or_mutant_file_fails_closed(self):
        self.write(lib.REGISTRY, "null")  # present, so not the bootstrap case
        self.commit("null registry")
        self.assertEqual((None, f"invalid ratchet base HEAD:{lib.REGISTRY}: registry: expected an object"),
                         self.load())
        partial_quint = {"app": "b", "quint": {"file": "formal/quint/m.qnt"}}
        self.write(lib.REGISTRY, json.dumps(registry(**{"b.m": partial_quint})))
        self.commit("invalid registry")
        base, problem = self.load()
        self.assertIsNone(base)
        self.assertIn(f"invalid ratchet base HEAD:{lib.REGISTRY}: b.m: missing key", problem)
        self.assertIn("b.m: missing key level", problem)
        self.assertNotIn("migrate", problem)
        self.write(lib.REGISTRY, json.dumps(registry(**{"b.full": FULL})))
        self.write("formal/mutants/b.full.json", json.dumps({**MUTANTS, "mutants": []}))
        self.commit("invalid mutants")
        base, problem = self.load()
        self.assertIsNone(base)
        self.assertIn("invalid ratchet base HEAD:formal/mutants/b.full.json: "
                      "b.full.mutants: expected a non-empty array", problem)

    def test_v1_base_is_migrated_in_memory_so_the_ratchet_is_enforced(self):
        entry = {"quint": "formal/quint/m.qnt", "main": "m", "control": "m_control",
                 "invariant": "obligation", "max_steps": 6}
        v1 = {"schema": "biz-kit.formal-coverage.v1", "covered": {
            "a": [{"lean": "Good", "theorem": "good_safe", "note": "A's ledger stays balanced."}],
            "b": [{**entry, "witness": "obligationWitness", "note": "B keeps keys apart."},
                  {**entry, "witness": "otherWitness", "note": "B may rotate."}]},
            "uncovered": ["c"]}
        self.write(lib.COVERAGE, json.dumps(v1))
        self.commit("v1")
        base, problem = self.load()
        self.assertIsNone(problem)
        self.assertTrue(base.migrated)
        migrated = base.registry["obligations"]
        self.assertEqual(["a.good_safe", "b.m"], sorted(migrated))
        self.assertEqual({"file": "formal/quint/m.qnt", "spec": "m_spec", "main": "m", "control": "m_control",
                          "invariant": "obligation", "witnesses": ["obligationWitness", "otherWitness"],
                          "max_steps": 6}, migrated["b.m"]["quint"])
        self.assertEqual(("first_formal_obligation", sha(RECORDS["b"]), "B keeps keys apart.", "modeled"),
                         tuple(migrated["b.m"][k] for k in
                               ("catalog_role", "catalog_obligation_sha256", "statement", "level")))
        self.assertEqual({"modules": ["Good"], "model_theorem": {"name": "Good.good_safe"}, "witnesses": {}},
                         migrated["a.good_safe"]["lean"])
        self.assertEqual(["c"], base.registry["uncovered"])
        with TemporaryDirectory() as directory:
            root = Path(directory)
            for path, text in FILES.items():
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_text(text)
            head = registry(**{"a.good_safe": obligation("a", first=True, lean=LEAN_BLOCK),
                               "b.m": obligation("b", first=True, quint=QUINT_BLOCK)})
            self.assertIn("ratchet R4: b.m quint.witnesses lost ['otherWitness']",
                          str(module.audit(root, head, RECORDS, base).problems))

    def test_v1_base_whose_migration_fails_the_v2_quint_schema_fails_closed(self):
        # v1 accepts these holes (U2); the ratchet would compare a string with an integer.
        entry = {"quint": "formal/quint/m.qnt", "main": "m", "invariant": "obligation",
                 "witness": "obligationWitness", "max_steps": 6}
        for hole, expected in [({"max_steps": "x"}, "b.m.quint.max_steps: expected an integer >= 1"),
                               ({"invariant": ""}, "b.m.quint.invariant: expected an identifier")]:
            with self.subTest(hole=hole):
                v1 = {"covered": {"b": [{**entry, **hole}]}, "uncovered": ["a", "c"]}
                self.write(lib.COVERAGE, json.dumps(v1))
                self.commit(f"v1 hole {hole}")
                base, problem = self.load()
                self.assertIsNone(base)
                self.assertEqual(f"invalid ratchet base HEAD:{lib.COVERAGE}: {expected}", problem)

    def test_v1_base_without_the_v1_shape_fails_closed(self):
        """A problem, never a traceback; a null document is present, so not the bootstrap case."""
        b = lambda entry: {"covered": {"b": [entry]}, "uncovered": []}
        quint = {"quint": "formal/quint/m.qnt", "main": "m", "invariant": "obligation"}
        for v1, expected in [({"covered": [], "uncovered": []}, "coverage.covered: expected an object"),
                             (b(["x"]), "coverage.covered.b[0]: expected an object"),
                             (b({"lean": "Good", "theorem": 5}), "coverage.covered.b[0].theorem: expected a string"),
                             (b(quint), "coverage.covered.b[0]: missing key witness"),
                             ({"covered": {}, "uncovered": "abc"}, "coverage.uncovered: expected an array"),
                             (None, "coverage: expected an object")]:
            with self.subTest(v1=v1):
                self.write(lib.COVERAGE, json.dumps(v1))
                self.commit(f"v1 {v1}")
                self.assertEqual((None, f"invalid ratchet base HEAD:{lib.COVERAGE}: {expected}"), self.load())

    def test_unmigratable_v1_base_fails_closed(self):
        entry = {"quint": "formal/quint/m.qnt", "main": "m", "invariant": "obligation", "witness": "w"}
        self.write(lib.COVERAGE, json.dumps({"covered": {"b": [entry, {**entry, "invariant": "other"}]},
                                             "uncovered": []}))
        self.commit("clash")
        base, problem = self.load()
        self.assertIsNone(base)
        self.assertIn(f"cannot migrate ratchet base HEAD:{lib.COVERAGE}: v1 entries of b.m differ", problem)

    def test_v1_entries_that_cannot_share_an_id_fail_closed(self):
        entry = {"quint": "formal/quint/m.qnt", "main": "m", "invariant": "obligation",
                 "witness": "obligationWitness"}
        for clash in ({**entry, "invariant": "other"}, {**entry, "max_steps": 9}):
            with self.subTest(clash=clash):
                with self.assertRaisesRegex(ValueError, "b.m"):
                    lib.migrate_v1({"covered": {"b": [entry, clash]}, "uncovered": []}, RECORDS)

    def test_a_repeated_v1_entry_adds_its_witness_once(self):
        entry = {"quint": "formal/quint/m.qnt", "main": "m", "invariant": "obligation", "witness": "w"}
        migrated = lib.migrate_v1({"covered": {"b": [entry, entry]}, "uncovered": []}, RECORDS)
        self.assertEqual(["w"], migrated["obligations"]["b.m"]["quint"]["witnesses"])

    def test_only_an_apps_first_v1_entry_is_its_first_formal_obligation(self):
        quint = {"quint": "formal/quint/m.qnt", "main": "m", "invariant": "obligation", "witness": "w"}
        v1 = {"covered": {"b": [quint, {"lean": "Good", "theorem": "good_safe"}]}, "uncovered": []}
        migrated = lib.migrate_v1(v1, RECORDS)["obligations"]
        self.assertEqual([("first_formal_obligation", sha(RECORDS["b"])), ("additional", None)],
                         [(migrated[ob]["catalog_role"], migrated[ob].get("catalog_obligation_sha256"))
                          for ob in ("b.m", "b.good_safe")])


class CliTest(Fixture):
    def run_audit(self, *args, full=FULL):
        self.write(lib.REGISTRY, json.dumps(self.with_ob("b.full", deepcopy(full))))
        self.write(lib.CATALOG, json.dumps({"records": [
            {"id": app, "first_formal_obligation": text} for app, text in RECORDS.items()]}))
        return subprocess.run([sys.executable, "-I", str(source), "--root", str(self.root), *args],
                              capture_output=True, text=True)

    def git(self, *args):
        subprocess.run(["git", "-C", str(self.root), "-c", "user.email=t@t", "-c", "user.name=t", *args],
                       check=True, capture_output=True)

    def test_audit_reports_levels_and_never_claims_refinement(self):
        result = self.run_audit()
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual({"a.good": "modeled", "b.m": "modeled", "b.full": "boundary"}, report["levels"])
        self.assertEqual((False, [], "off"), (report["refinement_claimed"], report["problems"],
                                               report["ratchet"]["mode"]))

    def test_plan_quint_prints_one_line_per_witness(self):
        result = self.run_audit("--plan", "quint")
        self.assertEqual((0, "formal/quint/m.qnt m m_control obligation obligationWitness 6 6 3000 25\n"),
                         (result.returncode, result.stdout))

    def test_plan_sameness_and_vectors_print_one_line_of_fields_per_obligation(self):
        sameness = self.run_audit("--plan", "sameness")
        self.assertEqual((0, "ob=b.full file=formal/quint/m.qnt spec=m_spec main=m control=m_control guard=GUARDED "
                             "invariant=obligation witnesses=obligationWitness witness_max_steps=6 method=local "
                             "depth=- max_states=- model=M edges=10 family_runs=12000 seed=1 traces=10 steps=5 "
                             "control_traces=2 predicates=obligation,obligationWitness "
                             "certificates=witnesses,control lean_witnesses=obligationWitness:Good.witness_reachable "
                             "lean_control=Good.control_violates vectors=apps/b/test/fixtures/formal/b.vec\n"),
                         (sameness.returncode, sameness.stdout))
        vectors = self.run_audit("--plan", "vectors")
        self.assertEqual((0, "ob=b.full app=b vectors=apps/b/test/fixtures/formal/b.vec "
                             "test=apps/b/test/formal/b_vectors_test.exs kernel_module=BizKitKeyFenceCheck "
                             "kernel_theorem=Good.vectors_hold generator=formal_vectors,gen,b.full\n"),
                         (vectors.returncode, vectors.stdout))
        spaced = self.run_audit("--plan", "vectors", full={**FULL, "conformance": {
            **CONFORMANCE, "vectors": "apps/b/test/fixtures/formal/b c.vec"}})
        self.assertEqual((1, ""), (spaced.returncode, spaced.stdout))
        self.assertIn("b.full: vectors 'apps/b/test/fixtures/formal/b c.vec' holds whitespace", spaced.stderr)

    def test_plan_refuses_a_registry_that_fails_its_schema(self):
        self.write(lib.REGISTRY, json.dumps({**self.registry, "obligations": {
            "b.m": {**BASIC["b.m"], "quint": {**QUINT_BLOCK, "max_steps": "x"}}}}))
        result = subprocess.run([sys.executable, "-I", str(source), "--root", str(self.root), "--plan", "quint"],
                                capture_output=True, text=True)
        self.assertEqual((1, ""), (result.returncode, result.stdout))
        self.assertIn("b.m.quint.max_steps: expected an integer >= 1", result.stderr)

    def test_emit_pins_writes_registry_pins(self):
        out = self.root / "RegistryPins.lean"
        result = self.run_audit("--emit-pins", str(out))
        self.assertEqual((0, ""), (result.returncode, result.stderr))
        self.assertIn('run_cmd RegistryPins.pin ``Good.bridge_safe "True ∧ True"\n', out.read_text(encoding="utf-8"))

    def test_emit_pins_refuses_an_unresolvable_base(self):
        out = self.root / "RegistryPins.lean"
        result = self.run_audit("--base-ref", "refs/does-not-exist", "--emit-pins", str(out))
        self.assertEqual(1, result.returncode)
        self.assertIn("cannot resolve ratchet base refs/does-not-exist", result.stderr)
        self.assertFalse(out.exists())

    def test_emit_pins_refuses_a_registry_that_fails_its_schema(self):
        out = self.root / "RegistryPins.lean"
        result = self.run_audit("--emit-pins", str(out), full={**FULL, "level": "best"})
        self.assertEqual(1, result.returncode)
        self.assertIn("b.full.level: expected one of", result.stderr)
        self.assertFalse(out.exists())

    def test_check_receipts_compares_each_receipt_with_the_registry(self):
        receipts = self.root / "receipts"
        receipts.mkdir()
        rows = {"obligation": "b.full", "head": HEAD, "vectors_sha256": sha(VECTORS), "vectors": 10, "steps": 50,
                "probe_states": 4, "verdict\tok": 3, "verdict\tfence holder_key_reuse": 1, "frames": 2,
                "frame_type\tnoted": 2, "types_sha256": "0" * 64}
        (receipts / "b.full.tsv").write_text("".join(f"{k}\t{v}\n" for k, v in rows.items()))
        passed = self.run_audit("--check-receipts", str(receipts), "--head", HEAD)
        self.assertEqual((0, ""), (passed.returncode, passed.stderr))
        self.assertEqual({"head": HEAD, "receipts": ["b.full"], "problems": []}, json.loads(passed.stdout))
        failed = self.run_audit("--check-receipts", str(receipts), "--head", "d" * 40)
        self.assertEqual(1, failed.returncode)
        self.assertEqual([f"b.full: {receipts}/b.full.tsv was written at {HEAD}, not at the head {'d' * 40}"],
                         json.loads(failed.stdout)["problems"])
        narrowed = self.run_audit("--check-receipts", str(receipts), "--head", HEAD, "--obligations", "b.m")
        self.assertEqual(1, narrowed.returncode)
        self.assertIn("b.m: names no vector link to check a receipt of", json.loads(narrowed.stdout)["problems"])
        headless = self.run_audit("--check-receipts", str(receipts))
        self.assertEqual(2, headless.returncode)
        self.assertIn("--check-receipts needs --head", headless.stderr)
        stray = self.run_audit("--obligations", "b.full")
        self.assertEqual(2, stray.returncode)
        self.assertIn("--obligations needs --check-receipts", stray.stderr)

    def test_check_receipts_refuses_a_registry_that_fails_its_schema(self):
        receipts = self.root / "receipts"
        receipts.mkdir()
        result = self.run_audit("--check-receipts", str(receipts), "--head", HEAD, full={**FULL, "level": "best"})
        self.assertEqual((1, ""), (result.returncode, result.stdout))
        self.assertIn("b.full.level: expected one of", result.stderr)

    def test_unresolvable_base_fails_closed(self):
        result = self.run_audit("--base-ref", "refs/does-not-exist")
        self.assertEqual(1, result.returncode)
        self.assertIn("cannot resolve ratchet base refs/does-not-exist", result.stdout)

    def test_a_restatement_is_printed_never_silent(self):
        self.run_audit()
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "base")
        restated = deepcopy(FULL)
        restated["lean"]["model_theorem"]["statement"] = "True ∨ False"
        restated["restated"] = {"from_sha256": sha("True"), "reason": "rename"}
        result = self.run_audit("--base-ref", "HEAD", full=restated)
        notice = "RESTATED b.full lean.model_theorem.statement: rename"
        self.assertEqual((0, notice + "\n"), (result.returncode, result.stderr))
        report = json.loads(result.stdout)
        self.assertEqual(("enforced", [notice]), (report["ratchet"]["mode"], report["restated"]))

    def test_a_v1_base_without_the_v1_shape_is_a_reported_problem(self):
        self.git("init", "-q")
        for v1, expected in [({"covered": [], "uncovered": []}, "coverage.covered: expected an object"),
                             (None, "coverage: expected an object")]:
            with self.subTest(v1=v1):
                self.write(lib.COVERAGE, json.dumps(v1))
                self.git("add", lib.COVERAGE)
                self.git("commit", "-q", "-m", f"v1 {v1}")
                result = self.run_audit("--base-ref", "HEAD")
                self.assertEqual("", result.stderr)
                report = json.loads(result.stdout)
                self.assertEqual((1, "off", [f"invalid ratchet base HEAD:{lib.COVERAGE}: {expected}"]),
                                 (result.returncode, report["ratchet"]["mode"], report["problems"]))


if __name__ == "__main__":
    unittest.main()

"""The shape classifier (§1.8): the pilot specs at HEAD, and what it must reject."""
import json
import re
import subprocess
import sys
import unittest
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

import shape

ROOT = Path(__file__).resolve().parents[2]
OBLIGATIONS = ROOT / "formal/quint/obligations"
SCRIPT = Path(__file__).with_name("shape.py")


def form(forall=(), exists=None, **updates):
    return {"forall": list(forall), "exists": exists, "updates": updates}


def classify(text, spec="m"):
    return shape.classify(text, spec)


def reasons(result):
    return [(r["action"], r["mode"], r["reason"]) for r in result["rejected"]]


class PilotTest(unittest.TestCase):
    def test_key_fence_spec_classifies_every_action_and_its_invariant(self):
        result = shape.classify((OBLIGATIONS / "coop_substrate.qnt").read_text(), "key_fence_spec")
        keep = {"deactivated": "keep", "revoked": "keep"}
        self.assertEqual({
            "bind": {"instances": 32, "fence_conjuncts": 1,
                     "guarded": [form(["binds"], binds="add", **keep)],
                     "control": [form(binds="add", **keep)]},
            "revokeRole": {"instances": 4, "fence_conjuncts": 0,
                           "guarded": [form(exists="binds", binds="filter", deactivated="keep", revoked="add")],
                           "control": [form(exists="binds", binds="filter", deactivated="keep", revoked="add")]},
            "deactivate": {"instances": 8, "fence_conjuncts": 0,
                           "guarded": [form(exists="binds", binds="keep", deactivated="add", revoked="keep")],
                           "control": [form(exists="binds", binds="keep", deactivated="add", revoked="keep")]},
        }, result["actions"])
        self.assertEqual((["binds", "deactivated", "revoked"], ["deactivated", "revoked"], 44, []),
                         (result["vars"], result["unread"], result["instances"], result["rejected"]))
        self.assertEqual({"name": "obligation", "width": 2, "clauses": [["binds", "binds"]]}, result["invariant"])
        places = [("core", "role"), ("core", "grant"), ("dispatcher:t1:x1", "dispatcher:t1:x1"),
                  ("dispatcher:t2:x2", "dispatcher:t2:x2"), ("route:c1", "route:c1"), ("route:c2", "route:c2"),
                  ("operator", "operator:c1"), ("operator", "operator:c2")]
        chapters, keys = ['"a"', '"b"'], ['"k1"', '"k2"']
        slots = ['"route:c1"', '"route:c2"', '"operator:c1"', '"operator:c2"']
        self.assertEqual(sorted([["bind", c, k, f'"{h}"', f'"{s}"'] for c in chapters for k in keys for h, s in places]
                                + [["revokeRole", c, k] for c in chapters for k in keys]
                                + [["deactivate", c, s] for c in chapters for s in slots]),
                         sorted(result["alphabet"]))
        self.assertEqual(44, len(result["alphabet"]))

    def test_restaurant_key_fence_spec_classifies_with_its_ghost_revocation(self):
        """revokeRole adds to `revoked` a set computed from roleKeys, which is no `{x ∈ X | keep x}
        ∪ constants` update; no guard and not the invariant reads `revoked`, so it is a ghost: no
        component's step depends on it. A grant's unused key id is a ∀ over grants in both modes,
        outside the fence (PF1)."""
        result = shape.classify((OBLIGATIONS / "restaurant_core.qnt").read_text(), "restaurant_key_fence_spec")
        same = {"roleKeys": "keep", "revoked": "keep"}
        revoke = form(exists="roleKeys", grants="keep", roleKeys="filter", revoked="ghost")
        self.assertEqual({
            "grant": {"instances": 96, "fence_conjuncts": 3,
                      "guarded": [form(["grants", "roleKeys"], grants="add", **same)],
                      "control": [form(["grants"], grants="add", **same)]},
            "declareRole": {"instances": 12, "fence_conjuncts": 1,
                            "guarded": [form(["grants", "roleKeys"], grants="keep", roleKeys="add", revoked="keep")],
                            "control": [form(["roleKeys"], grants="keep", roleKeys="add", revoked="keep")]},
            "revokeRole": {"instances": 4, "fence_conjuncts": 0, "guarded": [revoke], "control": [revoke]},
        }, result["actions"])
        self.assertEqual(([], ["revoked"]), (reasons(result), result["unread"]))
        self.assertEqual({"name": "obligation", "width": 2, "clauses": [["grants", "grants"], ["grants", "roleKeys"]]},
                         result["invariant"])
        chapters, merchants, ids, keys = ['"a"', '"b"'], ['"m1"', '"m2"'], ['"i1"', '"i2"'], ['"k1"', '"k2"', '"k3"']
        tenants, slots = ['"t1"', '"t2"'], ['"governance"', '"steward"']
        self.assertEqual(sorted([["grant", c, m, i, k, d, t] for c in chapters for m in merchants for i in ids
                                 for k in keys for d in ("true", "false") for t in tenants]
                                + [["declareRole", c, s, k] for c in chapters for s in slots for k in keys]
                                + [["revokeRole", c, s] for c in chapters for s in slots]),
                         sorted(result["alphabet"]))


SETS = """module m {
  const GUARDED: bool
  var xs: Set[int]
  var ys: Set[str]
  action init = all { xs' = Set(), ys' = Set() }
%s
  val obligation = xs.forall(x => x > 0)
}
"""


def actions(*bodies):
    names = [f"a{i}" for i in range(len(bodies))]
    decls = "\n".join(f"  action {n} = all {{ {b} }}" for n, b in zip(names, bodies))
    return SETS % (decls + f"\n  action step = any {{ {', '.join(names)} }}")


class RejectTest(unittest.TestCase):
    def test_a_counter_action_is_rejected(self):
        result = classify("module m {\n  var x: int\n  action init = x' = 0\n  action inc = x' = x + 1\n"
                          "  action step = inc\n  val obligation = x >= 0\n}\n")
        self.assertIn(("inc", "guarded", "x' is not {x ∈ x | keep x} ∪ constants"), reasons(result))
        self.assertIn("var x: int is not a Set", result["problems"])

    def test_a_guard_with_two_exists_is_rejected(self):
        """Ex is one ∃: ∃x∈X. q₁ x ∧ ∃x∈X. q₂ x is outside the grammar even over one component."""
        for name, guard in {"over two components": 'xs.exists(x => x > 0), ys.exists(y => y == "a")',
                            "over one component": "xs.exists(x => x > 0), xs.exists(x => x < 9)"}.items():
            with self.subTest(name):
                result = classify(actions(f"{guard}, xs' = xs, ys' = ys"))
                self.assertEqual([("a0", mode, "a guard has at most one ∃ conjunct")
                                  for mode in ("guarded", "control")], reasons(result))

    def test_every_inline_branch_of_step_is_classified(self):
        """An inline branch of step's `any` is an action of its own, named by its place there:
        one outside the grammar is rejected, never shadowed by an earlier branch."""
        text = SETS % ("  action step = nondet n = Set(1, 2).oneOf()\n    any {\n"
                       "      all { xs.forall(x => x != n), xs' = xs.union(Set(n)), ys' = ys },\n"
                       "      all { xs' = xs.map(x => x + n), ys' = ys },\n    }")
        result = classify(text)
        self.assertEqual((4, {"step[0]": 2, "step[1]": 2}),
                         (result["instances"], {a: e["instances"] for a, e in result["actions"].items()}))
        self.assertEqual([form(["xs"], xs="add", ys="keep")], result["actions"]["step[0]"]["guarded"])
        self.assertEqual([("step[1]", mode, 2, "xs' is not {x ∈ xs | keep x} ∪ constants")
                          for mode in ("guarded", "control")],
                         [(r["action"], r["mode"], r["instances"], r["reason"]) for r in result["rejected"]])

    def test_step_must_pass_an_action_all_its_parameters(self):
        text = SETS % ("  action put(n: int) = all { xs' = xs.union(Set(n)), ys' = ys }\n"
                       "  action step = put(1, 2)")
        self.assertIn("step: step passes put 2 arguments for 1 parameters", classify(text)["problems"])

    def test_a_list_var_is_rejected(self):
        result = classify("module m {\n  var log: List[int]\n  action init = log' = List()\n"
                          "  action step = log' = log.append(1)\n  val obligation = log.length() >= 0\n}\n")
        self.assertIn("var log: List[int] is not a Set", result["problems"])
        self.assertIn(("step", "guarded", "log' is not {x ∈ log | keep x} ∪ constants"), reasons(result))

    def test_guards_outside_the_grammar_are_rejected(self):
        cases = {
            "a disjunction": 'xs.exists(x => x > 0) or ys.exists(y => y == "a")',
            "a guard reading another component": 'xs.forall(x => ys.contains("a"))',
            "a guard on a set that is not a component": 'xs.union(Set(1)).forall(x => x > 0)',
            "a negated ∀ (the grammar spells it ∃)": "not(xs.forall(x => x > 0))",
        }
        for name, guard in cases.items():
            with self.subTest(name):
                result = classify(actions(f"{guard}, xs' = xs, ys' = ys"))
                self.assertEqual(["a0", "a0"], [r["action"] for r in result["rejected"]], result)

    def test_a_constant_other_than_the_guard_is_rejected(self):
        """Only the guard constant has a value at an instance; any other is no constant to fold."""
        result = classify(actions("xs.forall(x => x != N), xs' = xs, ys' = ys").replace(
            "const GUARDED: bool", "const GUARDED: bool\n  const N: int"))
        self.assertEqual([("a0", mode, "constant N has no value at the instance") for mode in ("guarded", "control")],
                         reasons(result))

    def test_updates_outside_the_grammar_are_rejected(self):
        for update in ("xs.map(x => x + 1)", "xs.union(ys.map(y => 1))", "xs.filter(x => ys.contains(\"a\"))",
                       "xs.union(Set(1)).filter(x => x > 1)"):
            with self.subTest(update):
                result = classify(actions(f"xs' = {update}, ys' = ys"))
                self.assertEqual(("a0", "xs' is not {x ∈ xs | keep x} ∪ constants"),
                                 (result["rejected"][0]["action"], result["rejected"][0]["reason"]))

    def test_every_component_is_assigned_exactly_once(self):
        result = classify(actions("xs' = xs", "xs' = xs, xs' = xs, ys' = ys", "xs' = xs, ys' = ys, zs' = xs"))
        self.assertEqual([("a0", "guarded", "ys is not assigned"), ("a0", "control", "ys is not assigned"),
                          ("a1", "guarded", "xs is assigned twice"), ("a1", "control", "xs is assigned twice"),
                          ("a2", "guarded", "zs is assigned but is not a var"),
                          ("a2", "control", "zs is assigned but is not a var")],
                         reasons(result))

    def test_a_field_name_or_lambda_id_is_no_expression_in_either_reading(self):
        """A record's field names and a lambda's ids are no expressions, in either reading: whatever
        they are called (`lit`, `bound`, `param` and `dot` are the normal form's node kinds, `assign`,
        `name`, `prime` and `app` the parsed text's; `var` is a Quint keyword), a guard reading
        another component through a field reads state, and an assignment in a field's value is one.
        `local` refuses such a guard; `reachable` reads it, and refuses the assignment."""
        modes = ("guarded", "control")
        for name in ("v", "lit", "bound", "param", "dot", "assign", "name", "prime", "app"):
            for value, read in (("ys", f"contains({name})"), ("ys.size()", "size() > 0")):
                with self.subTest(name=name, value=value):
                    guard = f"xs.forall({name} => {{ {name}: {value}, w: {name} }}.{name}" + \
                        (f".{read})" if value == "ys" else f" > {name})")
                    text = actions(f"{guard}, xs' = xs, ys' = ys")
                    local, reachable = shape.classify(text, "m"), shape.reachable(text, "m")
                    self.assertEqual([("a0", mode, "a guard conjunct reads another component inside its quantifier")
                                      for mode in modes], reasons(local))
                    self.assertEqual(([], [], [{"guards": 1}]),
                                     (reasons(reachable), reachable["unread"], reachable["actions"]["a0"]["guarded"]))
                    self.assertEqual([0, 0], [r["actions"]["a0"]["fence_conjuncts"] for r in (local, reachable)])
            with self.subTest(name=name, value="an assignment"):
                text = actions(f"{{ {name}: ys' = ys }}.{name}, xs' = xs")
                self.assertEqual([("a0", mode, "ys' is assigned under a guard conjunct") for mode in modes],
                                 reasons(shape.reachable(text, "m")))

    def test_a_record_of_bound_values_is_state_free(self):
        result = classify(actions('xs.forall(x => { lit: x, bound: "a" }.lit > 0), xs\' = xs, ys\' = ys'))
        self.assertEqual([form(["xs"], xs="keep", ys="keep")], result["actions"]["a0"]["guarded"])

    def test_an_action_alphabet_that_depends_on_the_guard_constant_is_rejected(self):
        """Lean's control step ranges over the guarded spec's action instances (§1.1: δ° is the
        same structure under GUARDED = false): an alphabet that moves with the guard is outside,
        in either reading."""
        domain = "nondet n = (if (GUARDED) Set(1) else Set(1, 2)).oneOf()\n    put(n)"
        for name, step, counts in (("a nondet domain", domain, "1 guarded, 2"),
                                   ("an argument", "put(if (GUARDED) 1 else 2)", "1 guarded, 1")):
            for read in (shape.classify, shape.reachable):
                with self.subTest(name, reading=read.__name__):
                    result = read(SETS % ("  action put(n: int): bool = all { xs' = xs.union(Set(n)), ys' = ys }\n"
                                          f"  action step = {step}"), "m")
                    self.assertEqual((0, {}, [], []), (result["instances"], result["actions"], result["alphabet"],
                                                       result["rejected"]))
                    self.assertEqual([f"step: its action instances differ with GUARDED: {counts} control"],
                                     result["problems"])

    def test_an_invariant_wider_than_two_is_rejected(self):
        text = actions("xs' = xs, ys' = ys").replace(
            "val obligation = xs.forall(x => x > 0)",
            "val obligation = xs.forall(a => xs.forall(b => xs.forall(c => a + b != c)))")
        result = classify(text)
        self.assertEqual("the invariant obligation is not a conjunction of ∀∀ clauses of width ≤ 2",
                         result["invariant"]["rejected"])

    def test_an_invariant_reading_state_outside_its_bound_elements_is_rejected(self):
        """ψ and an antecedent read their bound elements only, and a constant without a value at
        the instance is none of them."""
        for name, inv in {"a matrix reading another component": 'xs.forall(x => ys.contains("a"))',
                          "an antecedent reading another component":
                              'xs.forall(x => ys.exists(y => y == "a") implies x > 0)',
                          "a constant other than the guard": "xs.forall(x => x != N)"}.items():
            with self.subTest(name):
                text = actions("xs' = xs, ys' = ys").replace("val obligation = xs.forall(x => x > 0)",
                                                             f"val obligation = {inv}").replace(
                    "const GUARDED: bool", "const GUARDED: bool\n  const N: int")
                self.assertEqual({"name": "obligation", "rejected": "the invariant obligation is not a conjunction "
                                  "of ∀∀ clauses of width ≤ 2"}, classify(text)["invariant"])

    def test_an_invariant_with_an_exists_is_rejected(self):
        """∀x∈X. ∃y∈Y. ψ is no ∀∀ clause, however it is spelled: `local` (E3) would compare it
        with Lean's as a ∀∀ one. ¬∃x∈X. ¬∀y∈Y. ψ is ∀x∈X. ∀y∈Y. ψ."""
        def invariant(inv):
            return classify(actions("xs' = xs, ys' = ys").replace("val obligation = xs.forall(x => x > 0)",
                                                                  f"val obligation = {inv}"))["invariant"]
        for inv in ('xs.forall(x => ys.exists(y => y == "a"))',
                    'not(xs.exists(x => not(ys.exists(y => y == "a"))))', "xs.exists(x => x > 0)"):
            with self.subTest(inv):
                self.assertEqual({"name": "obligation", "rejected": "the invariant obligation is not a conjunction "
                                  "of ∀∀ clauses of width ≤ 2"}, invariant(inv))
        self.assertEqual({"name": "obligation", "width": 2, "clauses": [["xs", "ys"]]},
                         invariant('not(xs.exists(x => not(ys.forall(y => y == "a"))))'))

    def test_an_invariant_that_reads_the_guard_constant_is_rejected(self):
        """The control checks the invariant under GUARDED = false: one that reads the guard
        would be another invariant there, which (E3) does not compare with Lean's."""
        for inv in ("GUARDED implies xs.forall(x => x > 0)", "xs.forall(x => GUARDED or x > 0)",
                    "xs.forall(x => not(GUARDED) or x > 0)"):
            with self.subTest(inv):
                text = actions("xs' = xs, ys' = ys").replace("val obligation = xs.forall(x => x > 0)",
                                                             f"val obligation = {inv}")
                self.assertEqual({"name": "obligation", "rejected": "the invariant obligation reads GUARDED: "
                                  "the control would check another invariant"}, classify(text)["invariant"])
        self.assertEqual({"name": "obligation", "width": 1, "clauses": [["xs"]]},
                         classify(actions("xs' = xs, ys' = ys"))["invariant"])

    def test_a_spec_that_is_not_parsed_is_an_error(self):
        for text, message in (("module m {\n  var x: Set[int]\n  action init = x' = (\n}\n", "line 4"),
                              ("module other {}\n", "no module m"),
                              ("module m {\n  var xs: Set[int]\n  temporal live = always(true)\n}\n",
                               "temporal")):
            with self.subTest(message), self.assertRaisesRegex(shape.QuintError, message):
                classify(text)


class GhostTest(unittest.TestCase):
    """A var no guard and not the invariant reads is `unread`: no component's step depends on
    it, so `local` may leave it to Lean as a ghost, and its update may be any expression the
    classifier reads (`ghost`). A var a guard or the invariant reads keeps the grammar."""

    GHOST = SETS.replace("  var ys: Set[str]\n", "  var ys: Set[str]\n  var zs: Set[int]\n").replace(
        "ys' = Set() }", "ys' = Set(), zs' = Set() }")

    def ghost(self, guard="true", invariant="xs.forall(x => x > 0)", update="zs.union(xs.map(x => x + 1))"):
        text = self.GHOST % (f"  action a0 = all {{ {guard}, xs' = xs.union(Set(1)), ys' = ys, zs' = {update} }}\n"
                             "  action step = a0")
        return classify(text.replace("val obligation = xs.forall(x => x > 0)", f"val obligation = {invariant}"))

    def test_an_unread_var_takes_any_update_as_a_ghost(self):
        result = self.ghost()
        self.assertEqual(([], ["ys", "zs"]), (reasons(result), result["unread"]))
        self.assertEqual([form(xs="add", ys="keep", zs="ghost")], result["actions"]["a0"]["guarded"])
        self.assertEqual([form(xs="add", ys="keep", zs="keep")], self.ghost(update="zs")["actions"]["a0"]["guarded"])

    def test_a_var_a_guard_or_the_invariant_reads_keeps_the_grammar(self):
        for name, fields in {"a guard": {"guard": "zs.forall(z => z > 0)"},
                             "a guard of the fence": {"guard": "not(GUARDED) or zs.forall(z => z > 0)"},
                             "a guard of the control only": {"guard": "GUARDED or zs.forall(z => z > 0)"},
                             "the invariant": {"invariant": "xs.forall(x => x > 0) and zs.forall(z => z > 0)"}}.items():
            with self.subTest(name):
                result = self.ghost(**fields)
                self.assertEqual(["ys"], result["unread"])
                self.assertIn(("a0", "guarded", "zs' is not {x ∈ zs | keep x} ∪ constants"), reasons(result))

    def test_a_ghost_update_that_can_disable_its_action_is_rejected(self):
        """`oneOf` of an empty set disables the action: a ghost's update may not decide whether
        a component steps. Only operators that always yield a value keep the instance's guard."""
        for update in ("zs.union(Set(xs.oneOf()))", "xs.powerset().oneOf()"):
            with self.subTest(update):
                self.assertEqual([("a0", mode, "zs' is not {x ∈ zs | keep x} ∪ constants, and a ghost's update "
                                   "uses only operators that always yield a value") for mode in ("guarded", "control")],
                                 reasons(self.ghost(update=update)))

    def test_a_ghost_update_with_a_partial_operator_is_rejected(self):
        """`/` and `%` fail on a zero divisor, `^` on a negative or 0^0 power: a ghost's update
        divides only by a nonzero constant and raises only to a positive constant."""
        rejected = [("a0", mode, "zs' is not {x ∈ zs | keep x} ∪ constants, and a ghost's update uses only "
                     "operators that always yield a value") for mode in ("guarded", "control")]
        for update in ("zs.union(Set(10 / xs.size()))", "zs.union(Set(xs.size() % 0))",
                       "zs.union(xs.map(x => 10 / x))", "zs.union(xs.map(x => x % (x - 1)))",
                       "zs.union(xs.map(x => 2 ^ x))", "zs.union(Set(xs.size() ^ 0))"):
            with self.subTest(update):
                self.assertEqual(rejected, reasons(self.ghost(update=update)))
        for update in ("zs.union(xs.map(x => x / 2))", "zs.union(Set(xs.size() % 3))",
                       "zs.union(xs.map(x => x ^ 2))", "zs.union(xs.map(x => x / (1 + 1)))"):
            with self.subTest(update):
                result = self.ghost(update=update)
                self.assertEqual([], reasons(result))
                self.assertEqual([form(xs="add", ys="keep", zs="ghost")], result["actions"]["a0"]["guarded"])

    def test_an_unreadable_invariant_leaves_no_var_unread(self):
        result = self.ghost(invariant="zs.size() > 0 or xs.exists(x => x > 0)")
        self.assertIn("rejected", result["invariant"])
        self.assertEqual([], result["unread"])

    def test_the_alphabet_lists_each_instance_with_its_arguments_as_quint_literals(self):
        text = SETS % (
            "  action put(n: int, on: bool, s: str, p: (int, str)): bool = all { xs' = xs.union(Set(n)), ys' = ys }\n"
            '  action step = nondet n = 1.to(2).oneOf()\n    nondet on = Set(true, false).oneOf()\n'
            '    put(n, on, "a", (n, "b"))')
        self.assertEqual([["put", "1", "false", '"a"', '(1, "b")'], ["put", "1", "true", '"a"', '(1, "b")'],
                          ["put", "2", "false", '"a"', '(2, "b")'], ["put", "2", "true", '"a"', '(2, "b")']],
                         classify(text)["alphabet"])


class FormTest(unittest.TestCase):
    def test_the_guard_constant_is_folded_per_mode(self):
        result = classify(actions("not(GUARDED) or xs.forall(x => x > 0), xs' = xs.union(Set(1)), ys' = ys"))
        self.assertEqual({"instances": 1, "fence_conjuncts": 1,
                          "guarded": [form(["xs"], xs="add", ys="keep")],
                          "control": [form(xs="add", ys="keep")]}, result["actions"]["a0"])

    def test_equivalent_forms_of_a_component_quantifier(self):
        result = classify(actions('not(ys.exists(y => y == "a")), xs.filter(x => x > 1).forall(x => x < 9), '
                                  'xs.filter(x => x > 1).exists(x => x < 9), '
                                  "xs' = xs.filter(x => x > 2).union(Set(5)), ys' = Set(\"b\")"))
        self.assertEqual([form(["xs", "ys"], "xs", xs="filter+add", ys="replace")],
                         result["actions"]["a0"]["guarded"])

    def test_action_instances_follow_the_nondet_choices_of_step(self):
        text = SETS % (
            "  action put(n: int, on: bool) = all { if (on) xs.forall(x => x != n) else true,"
            " xs' = xs.union(Set(n)), ys' = ys }\n"
            "  action step = nondet n = 1.to(3).oneOf()\n    nondet on = Set(true, false).oneOf()\n"
            "    put(n, on)")
        result = classify(text)
        self.assertEqual({"instances": 6, "fence_conjuncts": 0,
                          "guarded": [form(xs="add", ys="keep"), form(["xs"], xs="add", ys="keep")],
                          "control": [form(xs="add", ys="keep"), form(["xs"], xs="add", ys="keep")]},
                         result["actions"]["put"])

    def test_definitions_and_local_values_are_inlined(self):
        text = SETS % (
            "  pure val LIMIT = 3\n  def small(n: int): bool = xs.forall(x => x < n + LIMIT)\n"
            "  action a0 = { val bound = 2\n    all { small(bound), xs' = xs, ys' = ys } }\n"
            "  action step = a0")
        self.assertEqual([form(["xs"], xs="keep", ys="keep")], classify(text)["actions"]["a0"]["guarded"])

    def test_a_disabled_instance_is_reported_as_never(self):
        result = classify(actions("false, xs' = xs, ys' = ys"))
        self.assertEqual([{"never": True}], result["actions"]["a0"]["guarded"])

    def test_integer_constants_fold_as_quint_computes_them(self):
        """Quint's `/` truncates toward zero and its `%` takes the dividend's sign, where Python
        floors: a folded guard is ⊤ or ⊥ by Quint's value. A fold Quint refuses is rejected."""
        for guard in ("-7 / 2 == -3", "7 / -2 == -3", "-7 / -2 == 3", "-7 % 2 == -1", "7 % -2 == 1",
                      "-7 % -2 == -1", "(-2) ^ 3 == -8"):
            with self.subTest(guard):
                result = classify(actions(f"{guard}, xs' = xs, ys' = ys"))
                self.assertEqual([form(xs="keep", ys="keep")], result["actions"]["a0"]["guarded"])
        for guard, reason in (("1 / 0 == 0", "a division by zero"), ("-1 % 0 == 0", "a division by zero"),
                              ("2 ^ (0 - 1) == 0", "2 ^ -1 is undefined"), ("0 ^ 0 == 1", "0 ^ 0 is undefined")):
            with self.subTest(guard):
                self.assertEqual([("a0", mode, reason) for mode in ("guarded", "control")],
                                 reasons(classify(actions(f"{guard}, xs' = xs, ys' = ys"))))


REACH = """module m {
  const GUARDED: bool
  var n: int
  var on: bool
  var xs: Set[str]
  var ticks: int
  action init = all { n' = 0, on' = false, xs' = Set(), ticks' = 0 }
%s
  action step = nondet x = Set("a", "b").oneOf()
    any { flip, add(x) }
  val obligation = n == xs.size()
}
"""
FLIP = "  action flip = all { not(on), n' = n, on' = true, xs' = xs, ticks' = ticks + 1 }"
ADD = ("  action add(x: str): bool = all { on, not(GUARDED) or not(xs.contains(x)), n' = n + 1, on' = false,"
       " xs' = xs.union(Set(x)), ticks' = ticks + 1 }")

# Each body outside the reachable reading: (its actions, the action refused, the reason).
REFUSALS = {
    "helper action": (FLIP.replace("n' = n, on' = true, xs' = xs, ticks' = ticks + 1", "move")
                      + "\n  action move = all { n' = n, on' = true, xs' = xs, ticks' = ticks + 1 }\n" + ADD,
                      "flip", "action move is used inside an action"),
    "in-action nondet": (FLIP + "\n" + ADD.replace("action add(x: str): bool = all",
                                                   "action add(x: str): bool = nondet y = Set(1, 2).oneOf() all")
                         .replace("n' = n + 1", "n' = n + y"), "add", "a nondet choice inside an action"),
    "assignment under or": (FLIP.replace("n' = n,", "or { n' = n, n' = n + 1 },") + "\n" + ADD,
                            "flip", "n' is assigned under or { … }"),
    "assignment under if": (FLIP.replace("n' = n,", "if (on) n' = n else n' = n + 1,") + "\n" + ADD,
                            "flip", "n' is assigned under if … else"),
    "var assigned twice": (FLIP.replace("n' = n,", "n' = n, n' = n + 1,") + "\n" + ADD,
                           "flip", "n is assigned twice"),
    "var not assigned": (FLIP.replace(", ticks' = ticks + 1", "") + "\n" + ADD, "flip", "ticks is not assigned"),
    "non-all body": (FLIP.replace("= all { not(on), n' = n, on' = true, xs' = xs, ticks' = ticks + 1 }",
                                  "= or { all { not(on), n' = n, on' = true, xs' = xs, ticks' = ticks },"
                                  " all { on, n' = n, on' = false, xs' = xs, ticks' = ticks } }") + "\n" + ADD,
                     "flip", "the body is not one all { … }"),
    "assignment under a nested all": (FLIP.replace("n' = n, on' = true,", "all { n' = n, on' = true },") + "\n"
                                      + ADD, "flip", "n' is assigned under a nested all { … }"),
    "assignment under a val conjunct": (FLIP.replace("n' = n,", "{ val w = n\n n' = w },") + "\n" + ADD,
                                        "flip", "n' is assigned under a val"),
    "assignment under a leading val": (FLIP.replace("= all { not(on), n' = n,", "= { val v = n' = n\n"
                                                    "    all { not(on), v,") + " }\n" + ADD,
                                       "flip", "n' is assigned under a val"),
    "assignment inside an assignment": (FLIP.replace("n' = n,", "n' = (on' = true),") + "\n" + ADD,
                                        "flip", "on' is assigned under an assignment"),
}

# Each invariant: (its declaration, the reachable reading's rejection).
INVARIANTS = {
    "no val": ("val safe = n >= 0", "no val obligation"),
    "reads the guard": ("val obligation = GUARDED implies n == xs.size()",
                        "the invariant obligation reads GUARDED: the control would check another invariant"),
    "not read": ("val obligation = n == xs.size() and lost(n)",
                 "the invariant obligation is not read: unknown operator lost"),
}

# Every text ReachTest reads, by name: its fence test compares the two readings' counts on each, so
# a ReachTest fixture belongs here, never inline in a test.
FIXTURES = {
    "deterministic": REACH % (FLIP + "\n" + ADD),
    "never": REACH % (FLIP.replace("not(on)", "not(on), not(GUARDED)") + "\n" + ADD),
    "leading vals": REACH % (FLIP + "\n" + ADD.replace("= all { on,", "= { val ready = on\n    val bumped = n + 1\n"
                                                       "    all { ready,").replace("n' = n + 1", "n' = bumped") + " }"),
    "helper def": REACH % ("  pure def bump(k: int): int = k + 1\n" + FLIP + "\n"
                           + ADD.replace("n' = n + 1", "n' = bump(n)")),
    "one assignment": "module m {\n  var n: int\n  action init = n' = 0\n  action inc = n' = n + 1\n"
                      "  action step = inc\n  val obligation = n >= 0\n}\n",
    **{f"refusal: {name}": REACH % actions_ for name, (actions_, _, _) in REFUSALS.items()},
    **{f"invariant: {name}": (REACH % (FLIP + "\n" + ADD)).replace("val obligation = n == xs.size()", decl)
       for name, (decl, _) in INVARIANTS.items()},
}


def reach(name, spec="m"):
    return shape.reachable(FIXTURES[name], spec)


# The kinds of node the parser builds, each with its children: a template per child, `{}` where
# an assignment goes. `lit`, `name` and `prime` have none.
PARSED_SLOTS = {
    "lambda": ["xs.forall(x => {})"],
    "let": ["{{ val p = {}\n    p }}", "{{ val p = 1\n    {} }}"],
    "record": ["{{ f: {}, g: 1 }}", "{{ f: 1, g: {} }}"],
    "dot": ["({}).f", "xs.g({})", "xs.g(1, {})"],
    "app": ["g({})", "g(1, {})"],
    "and": ["all {{ {}, true }}", "all {{ true, {} }}"],
    "or": ["or {{ {}, false }}", "or {{ false, {} }}"],
    "any": ["any {{ {}, false }}", "any {{ false, {} }}"],
    "tuple": ["({}, 1)", "(1, {})"],
    "list": ["[{}, 1]", "[1, {}]"],
    "bin": ["({}) == true", "true == ({})"],
    "index": ["({})[0]", "xs[{}]"],
    "assign": ["xs' = ({})"],
    "not": ["not({})"],
    "if": ["if ({}) 1 else 2", "if (true) {} else 2", "if (true) 1 else {}"],
}


class ReachTest(unittest.TestCase):
    """The reachable reading (D7): every action body one `all { … }` of guard conjuncts and an
    assignment to each var, exactly once; nothing else of `local`'s grammar."""

    def test_a_deterministic_spec_reads_with_its_alphabet_and_fences(self):
        """Ints, a bool guard and an invariant that is no ∀∀ clause are no rejection here; `flip`
        under each choice of `x` is one instance; `ticks`, which no guard and not the invariant
        reads, is unread."""
        result = reach("deterministic")
        self.assertEqual({"spec": "m", "guard": "GUARDED", "method": "reachable", "vars": ["n", "on", "xs", "ticks"],
                          "unread": ["ticks"], "problems": [], "instances": 3,
                          "actions": {"flip": {"instances": 1, "fence_conjuncts": 0,
                                               "guarded": [{"guards": 1}], "control": [{"guards": 1}]},
                                      "add": {"instances": 2, "fence_conjuncts": 1,
                                              "guarded": [{"guards": 2}], "control": [{"guards": 1}]}},
                          "invariant": {"name": "obligation"},
                          "alphabet": [["flip"], ["add", '"a"'], ["add", '"b"']], "rejected": []}, result)

    def test_an_instance_disabled_in_a_mode_reads_as_never(self):
        result = reach("never")
        self.assertEqual(([{"never": True}], [{"guards": 1}], 1),
                         tuple(result["actions"]["flip"][k] for k in ("guarded", "control", "fence_conjuncts")))
        self.assertEqual([], result["rejected"])

    def test_val_definitions_before_the_body_are_inlined(self):
        """Every leading `val`, however many, is inlined before the body is read."""
        result = reach("leading vals")
        self.assertEqual(([], [{"guards": 2}]), (result["rejected"], result["actions"]["add"]["guarded"]))

    def test_each_body_outside_the_reading_is_refused_with_its_reason(self):
        for name, (_, action, reason) in REFUSALS.items():
            with self.subTest(name):
                self.assertEqual([(action, mode, reason) for mode in ("guarded", "control")],
                                 reasons(reach(f"refusal: {name}")))

    def test_a_body_that_is_one_assignment_is_refused(self):
        self.assertEqual([("inc", mode, "the body is not one all { … }") for mode in ("guarded", "control")],
                         reasons(reach("one assignment")))

    def test_the_fence_count_is_classifys_on_every_fixture(self):
        """A9's count (`fence_count`) reads `local`'s grammar: the reachable reading counts the
        same conjuncts with the same code, whatever else either rejects, on every fixture."""
        for name, text in FIXTURES.items():
            with self.subTest(name):
                counts = [{a: e["fence_conjuncts"] for a, e in read(text, "m")["actions"].items()}
                          for read in (shape.classify, shape.reachable)]
                self.assertEqual(counts[0], counts[1])
                self.assertTrue(counts[0])

    def test_the_parsed_walker_has_a_case_for_every_node_the_parser_builds(self):
        """The reading walks a parsed body through `parsed_children` alone, one case per node kind
        (a kind without one is a classifier bug, exit 2): it walks every declaration of every
        obligation module shape.py parses."""
        kinds = set()
        for path in sorted(OBLIGATIONS.glob("*.qnt")):
            text = path.read_text()
            for module in re.findall(r"\bmodule\s+(\w+)\s*\{", text):
                try:
                    decls = shape.read(text, module)
                except shape.QuintError:
                    continue
                for decl in [*decls["def"].values(), *decls["action"].values()]:
                    kinds.update(n[0] for n in shape.raw_nodes(decl.body))
        self.assertLessEqual({*PARSED_SLOTS, "lit", "name"}, kinds)

    def test_the_parsed_walker_walks_every_child_of_every_node_kind(self):
        """`parsed_children` gives each kind of node all its children: an assignment in any child
        of any kind, here in a leading `val`'s value, is under that node in the walk."""
        for kind, templates in PARSED_SLOTS.items():
            for template in templates:
                with self.subTest(kind=kind, child=template):
                    text = SETS % ("  action a0 = {\n    val q = " + template.format("ys' = ys") +
                                   "\n    all { xs' = xs, ys' = ys }\n  }\n  action step = a0")
                    value = shape.read(text, "m")["action"]["a0"].body[3]
                    node = next(n for n in shape.raw_nodes(value) if n[0] == kind)
                    self.assertIn("assign", [n[0] for n in list(shape.raw_nodes(node))[1:]])

    def test_the_invariant_must_be_a_val_read_alike_in_both_modes(self):
        for name, (_, rejected) in INVARIANTS.items():
            with self.subTest(name):
                result = reach(f"invariant: {name}")
                self.assertEqual(({"name": "obligation", "rejected": rejected}, []),
                                 (result["invariant"], result["unread"]))


# Each obligation whose committed model F2 fitted to the reachable reading (plan F2, D7, its X1
# step): the fence conjuncts and the action instances that reading gives it.
FITTED = {
    "dispatch_core.last_mile": {"fences": 1, "instances": 6},
    "fulfillment_core.cancellation": {"fences": 2, "instances": 8},
    "group_buy_core.binding": {"fences": 2, "instances": 9},
    "sales_core.consent": {"fences": 3, "instances": 10},
}


def _inside(read):
    """`read`, a reading of shape.Parser, counted as inside a declaration while it runs."""
    def reading(self, *args):
        self.inside += 1
        try:
            return read(self, *args)
        finally:
            self.inside -= 1
    return reading


class Opening(shape.Parser):
    """shape.py's parser, noting the token that opens each declaration of the module it reads: a
    name read outside a type, the parameters and an expression is a declaration's, so a `val`
    let-bound in an action's body, in braces or not, opens nothing."""

    def __init__(self, toks, end_line):
        super().__init__(toks, end_line)
        self.opens, self.inside = [], 0

    def ident(self):
        if not self.inside:
            self.opens.append(self.i - 2 if self.i >= 2 and self.toks[self.i - 2].text == "pure" else self.i - 1)
        return super().ident()

    type_, sum_type, params, expr = (_inside(read) for read in (shape.Parser.type_, shape.Parser.sum_type,
                                                              shape.Parser.params, shape.Parser.expr))


def declarations(text, module):
    """[(kind, start, end)] of each declaration at the top level of `module` in `text`, in order.
    The module's body lies between its braces, matched outside comments and strings as
    shape.module_text matches them: the text is read with shape.py's lexer, which skips a comment
    and takes a string as one token. Its declarations are those shape.py's parser reads there
    (Opening); a `val` let-bound in an action's body is part of the action. Each declaration ends
    where the next one opens; the last, at the module's closing brace."""
    toks, at = [], 0
    while at < len(text):
        m = shape.TOKEN.match(text, at)
        if m is None:
            raise shape.QuintError(f"offset {at}: unexpected {text[at]!r}")
        if m["tok"]:
            toks.append((m["tok"], m.start("tok")))
        at = m.end()
    words = [word for word, _ in toks]
    opened = next((i for i in range(len(words)) if words[i:i + 3] == ["module", module, "{"]), None)
    if opened is None:
        raise shape.QuintError(f"no module {module}")
    depth = 0
    for close in range(opened + 2, len(toks)):
        depth += {"{": 1, "}": -1}.get(words[close], 0)
        if depth == 0:
            break
    else:
        raise shape.QuintError(f"module {module} is not closed")
    body = toks[opened + 3:close]
    parser = Opening([shape.Tok(word, text.count("\n", 0, offset) + 1) for word, offset in body],
                     text.count("\n", 0, toks[close][1]) + 1)
    parser.module()
    found = [(body[i + (body[i][0] == "pure")][0], body[i][1]) for i in parser.opens]
    return [(kind, lo, hi) for (kind, lo), (_, hi) in zip(found, [*found[1:], (None, toks[close][1])])]


class FittedModelTest(unittest.TestCase):
    """Each fitted model, as the registry names it and check.sh reads it, is in the reachable
    reading; the audit's A9 count (`fence_count`, which keeps the `local` reading) agrees. Its
    recorded mutants (formal/mutants/<ob>.json) change what each action it steps assigns."""

    @classmethod
    def setUpClass(cls):
        cls.obligations = json.loads((ROOT / "formal/registry.json").read_text(encoding="utf-8"))["obligations"]
        loader = spec_from_file_location("formal_registry_audit", ROOT / "scripts/formal_registry_audit.py")
        cls.audit = module_from_spec(loader)
        loader.loader.exec_module(cls.audit)

    def model(self, ob):
        """(the registry's quint block of ob, its guard constant as check.sh and the audit read it)."""
        q = self.obligations[ob]["quint"]
        return q, q.get("guard_const", self.audit.lib.DEFAULT_GUARD)

    def test_each_fitted_model_reads_with_its_fences_and_instances(self):
        for ob, expected in FITTED.items():
            with self.subTest(ob):
                q, guard = self.model(ob)
                done = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), str(ROOT / q["file"]), q["spec"],
                                       "--guard", guard, "--invariant", q["invariant"],
                                       "--method", "reachable"], capture_output=True, text=True)
                report = json.loads(done.stdout) if done.stdout else {"actions": {}}
                counts = [a["fence_conjuncts"] for a in report["actions"].values()]
                self.assertEqual((0, "", expected["fences"], expected["instances"], expected["fences"]),
                                 (done.returncode, done.stderr, None if None in counts else sum(counts),
                                  report.get("instances"), self.audit.fence_count(ROOT, q)))

    @staticmethod
    def normal_forms(text, q, guard):
        """{(action, args, guarded): normal form} of each instance step takes, where shape.py
        reads `text` in the reachable reading's form (one all { … }, each var assigned once);
        else None."""
        try:
            spec = shape.Spec(shape.read(text, q["spec"]), guard)
            found, problems = shape.both_modes(spec, "step")
            for _, _, decl in found:
                shape.conjunction(spec, decl.body)
            return None if problems else {(name, args, mode): shape.normal_form(spec, decl, args, mode)
                                          for name, args, decl in found for mode in (True, False)}
        except (shape.QuintError, shape.Reject):
            return None

    def unmutated(self, text, q, guard, mutants):
        """The actions the step of `text` takes that no mutant of `mutants` updates, by the rule
        below, sorted; None where shape.py does not read `text` in the reachable reading."""
        def split(body):
            items = shape.parts(body)
            return [i for i in items if i[0] != "assign"], {i[1]: i[2] for i in items if i[0] == "assign"}

        before = self.normal_forms(text, q, guard)
        if before is None:
            return None
        actions = [(lo, hi) for kind, lo, hi in declarations(text, q["spec"]) if kind == "action"]
        updated, uncounted = set(), {None, *self.audit.runner().NO_BASELINE}
        for m in mutants:
            anchor = m["anchor"]
            if m["kind"] != "quint" or m["target"] != q["file"] or m["expect"].get("killed_by") in uncounted \
                    or text.count(anchor) != 1:
                continue
            at = text.index(anchor)
            after = self.normal_forms(text.replace(anchor, m["replacement"]), q, guard)
            if not any(lo <= at and at + len(anchor) <= hi for lo, hi in actions) or after is None \
                    or after.keys() != before.keys():
                continue
            changed = [k for k in before if before[k] != after[k]]
            if len({k[0] for k in changed}) == 1 and all(
                    split(before[k])[0] == split(after[k])[0] and split(before[k])[1] != split(after[k])[1]
                    for k in changed):
                updated.add(changed[0][0])
        return sorted({k[0] for k in before} - updated)

    def test_each_action_of_a_fitted_model_has_a_recorded_update_mutant(self):
        """Every action the step takes has a recorded `quint` mutant, expected killed by a link
        with a baseline, that changes only a value the action assigns. A link with a baseline
        must pass the unmutated model, so its kill tells the mutant apart from the model;
        run.py's NO_BASELINE names the links without one (quint_control: the control violates
        the invariant by design). The mutant's anchor lies in an action's own declaration, one
        at the module's top level (`declarations`); applied, the model stays in the reachable
        reading, and in shape.py's normal form (both modes) the instances it changes are of that
        one action, each with the same guard conjuncts and another value assigned to some var.
        Re-running the recorded mutants of a model then exercises each action its fit wrote
        out, not only the lines it kept."""
        for ob in FITTED:
            with self.subTest(ob):
                q, guard = self.model(ob)
                text = (ROOT / q["file"]).read_text(encoding="utf-8")
                mutants = json.loads((ROOT / "formal/mutants" / f"{ob}.json").read_text(encoding="utf-8"))
                missing = self.unmutated(text, q, guard, mutants["mutants"])
                self.assertIsNotNone(missing, f"shape.py does not read {q['file']} in the reachable reading")
                self.assertEqual([], missing)

    def test_a_declaration_runs_to_the_next_one_at_the_top_level_of_its_module(self):
        """A `val` let-bound in an action's body, in braces as group_buy_core's pledge had one or
        not, is part of the action; a brace or a keyword in a comment or a string opens nothing;
        the last declaration ends at its module's closing brace, not at the next module; the
        module read is the one named, not the file's first."""
        text = ("module m {\n"
                "  const GUARDED: bool  /* }\nval hidden = { */\n"
                "  pure val S = \"} val x {\"\n"
                "  var xs: Set[str]\n"
                "  type Phase = Open | Shut(int)\n"
                "  action add(x: str): bool = {\n"
                "    val joined = xs.union(Set(x))  // } def y\n"
                "    all { not(xs.contains(x)), xs' = joined }\n"
                "  }\n"
                "  action keep = val same = xs\n"
                "    all { xs' = same }\n"
                "  pure def f(n: int): int = n\n"
                "}\n"
                "module n { const K: int }\n")
        self.assertEqual([("const", "const GUARDED: bool  /* }\nval hidden = { */\n  "),
                          ("val", "pure val S = \"} val x {\"\n  "),
                          ("var", "var xs: Set[str]\n  "),
                          ("type", "type Phase = Open | Shut(int)\n  "),
                          ("action", "action add(x: str): bool = {\n    val joined = xs.union(Set(x))  // } def y\n"
                                     "    all { not(xs.contains(x)), xs' = joined }\n  }\n  "),
                          ("action", "action keep = val same = xs\n    all { xs' = same }\n  "),
                          ("def", "pure def f(n: int): int = n\n")],
                         [(kind, text[lo:hi]) for kind, lo, hi in declarations(text, "m")])
        self.assertEqual([("const", "const K: int ")],
                         [(kind, text[lo:hi]) for kind, lo, hi in declarations(text, "n")])

    def test_an_update_past_a_nested_val_counts_for_its_action(self):
        """The rule credits an action with a mutant anchored past a `val` nested in its body: the
        `leading vals` fixture's add binds `bumped` before its all { … }, in braces and, with
        them taken away (shape.py reads both), without. Without a mutant of its own, add is
        named."""
        q = {"file": "m.qnt", "spec": "m"}
        mutants = [{"kind": "quint", "target": "m.qnt", "anchor": anchor, "replacement": replacement,
                    "expect": {"killed_by": "quint_verify"}}
                   for anchor, replacement in (("on' = true", "on' = false"), ("n' = bumped", "n' = bumped + 1"))]
        braced = FIXTURES["leading vals"]
        bare = braced.replace("bool = { val ready", "bool = val ready").replace("ticks' = ticks + 1 } }",
                                                                                "ticks' = ticks + 1 }")
        self.assertEqual((1, 1), (braced.count("bool = { val ready"), braced.count("ticks' = ticks + 1 } }")))
        self.assertEqual([([], ["add"])] * 2, [tuple(self.unmutated(text, q, "GUARDED", chosen)
                                                      for chosen in (mutants, mutants[:1])) for text in (braced, bare)])

    def test_an_update_anchored_outside_every_action_counts_for_none(self):
        """The rule credits an action only with a mutant anchored in that action's own declaration:
        the `helper def` fixture's add assigns n' = bump(n), bump a `pure def` of the module, and a
        mutant of bump's body changes add's update alone, in every instance and mode, yet add is
        named until a mutant in add's own declaration changes it."""
        q, text = {"file": "m.qnt", "spec": "m"}, FIXTURES["helper def"]
        flip, helper, own = ({"kind": "quint", "target": "m.qnt", "anchor": anchor, "replacement": replacement,
                              "expect": {"killed_by": "quint_verify"}}
                             for anchor, replacement in (("on' = true", "on' = false"), ("k + 1", "k + 2"),
                                                         ("n' = bump(n)", "n' = n")))
        before = self.normal_forms(text, q, "GUARDED")
        after = self.normal_forms(text.replace(helper["anchor"], helper["replacement"]), q, "GUARDED")
        self.assertEqual(([1, 1, 1], {"add"}), ([text.count(m["anchor"]) for m in (flip, helper, own)],
                                                {k[0] for k in before if before[k] != after[k]}))
        self.assertEqual((["add"], []), (self.unmutated(text, q, "GUARDED", [flip, helper]),
                                         self.unmutated(text, q, "GUARDED", [flip, helper, own])))


class CliTest(unittest.TestCase):
    def run_shape(self, text, *args):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "m.qnt"
            path.write_text(text)
            return subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), str(path), "m", *args],
                                  capture_output=True, text=True)

    def test_exit_status_says_whether_everything_classified(self):
        ok = self.run_shape(actions("xs' = xs, ys' = ys"))
        self.assertEqual((0, []), (ok.returncode, json.loads(ok.stdout)["rejected"]))
        rejected = self.run_shape(actions("xs.exists(x => x > 0) or true, xs' = xs.map(x => x), ys' = ys"))
        self.assertEqual(1, rejected.returncode)
        self.assertTrue(json.loads(rejected.stdout)["rejected"])
        self.assertEqual(["a0 (guarded, 1 instances): xs' is not {x ∈ xs | keep x} ∪ constants",
                          "a0 (control, 1 instances): xs' is not {x ∈ xs | keep x} ∪ constants"],
                         rejected.stderr.splitlines())
        listed = self.run_shape(actions("xs' = xs, ys' = ys").replace("var xs: Set[int]", "var xs: List[int]"))
        self.assertEqual((1, ["var xs: List[int] is not a Set"]), (listed.returncode, listed.stderr.splitlines()))
        broken = self.run_shape("module m {\n  var x: Set[int]\n  action init = x' = (\n}\n")
        self.assertEqual((2, ""), (broken.returncode, broken.stdout))
        self.assertIn("line 4", broken.stderr)

    def test_a_crash_is_a_tool_error_not_a_rejection(self):
        """check.sh reads exit 1 as `FAIL local-shape`: a classifier bug must exit 2."""
        with TemporaryDirectory() as tmp, mock.patch.object(sys, "argv", ["shape.py", f"{tmp}/m.qnt", "m"]), \
                mock.patch.object(shape, "classify", side_effect=TypeError("unhashable type: 'list'")), \
                mock.patch("sys.stderr") as stderr:
            Path(tmp, "m.qnt").write_text(actions("xs' = xs, ys' = ys"))
            self.assertEqual(2, shape.main())
        self.assertIn("unhashable", "".join(c.args[0] for c in stderr.write.call_args_list))

    def test_the_guard_constant_and_invariant_are_named_on_the_command_line(self):
        text = actions("not(FENCED) or xs.forall(x => x > 0), xs' = xs, ys' = ys").replace(
            "GUARDED", "FENCED").replace("val obligation", "val safe")
        result = self.run_shape(text, "--guard", "FENCED", "--invariant", "safe")
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual((1, "safe"), (report["actions"]["a0"]["fence_conjuncts"], report["invariant"]["name"]))

    def test_the_method_selects_the_reading(self):
        """`--method reachable` reads the spec as the reachable family needs it; `local`, the
        default, prints what it always did; no other method has a reading."""
        text = FIXTURES["deterministic"]
        reachable = self.run_shape(text, "--method", "reachable", "--guard", "GUARDED", "--invariant", "obligation")
        self.assertEqual((0, ""), (reachable.returncode, reachable.stderr))
        self.assertEqual(shape.reachable(text, "m"), json.loads(reachable.stdout))
        default, local = self.run_shape(text), self.run_shape(text, "--method", "local")
        self.assertEqual((1, 1, default.stdout, default.stderr), (default.returncode, local.returncode, local.stdout,
                                                                 local.stderr))
        self.assertEqual(shape.classify(text, "m"), json.loads(local.stdout))
        refused = self.run_shape(FIXTURES["refusal: var not assigned"], "--method", "reachable")
        self.assertEqual((1, ["flip (guarded, 1 instances): ticks is not assigned",
                              "flip (control, 1 instances): ticks is not assigned"]),
                         (refused.returncode, refused.stderr.splitlines()))
        for method in ("depth", "sampled"):
            with self.subTest(method):
                self.assertEqual(2, self.run_shape(text, "--method", method).returncode)


if __name__ == "__main__":
    unittest.main()

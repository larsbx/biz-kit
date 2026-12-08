"""The shape classifier (§1.8): the pilot specs at HEAD, and what it must reject."""
import json
import subprocess
import sys
import unittest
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

    def test_a_record_field_never_hides_a_state_read(self):
        """A record's field names are no expressions: whatever a field is called (`lit`, `bound`,
        `param` and `dot` are the classifier's own node kinds; `var` is a Quint keyword), a guard
        reading another component through it reads state."""
        for field in ("v", "lit", "bound", "param", "dot"):
            for value, read in (("ys", "contains(x)"), ("ys.size()", "size() > 0")):
                with self.subTest(field=field, value=value):
                    guard = f"xs.forall(x => {{ {field}: {value}, w: x }}.{field}.{read})" if value == "ys" else \
                        f"xs.forall(x => {{ {field}: {value}, w: x }}.{field} > x)"
                    result = classify(actions(f"{guard}, xs' = xs, ys' = ys"))
                    self.assertEqual([("a0", mode, "a guard conjunct reads another component inside its quantifier")
                                      for mode in ("guarded", "control")], reasons(result))
                    self.assertEqual(0, result["actions"]["a0"]["fence_conjuncts"])

    def test_a_record_of_bound_values_is_state_free(self):
        result = classify(actions('xs.forall(x => { lit: x, bound: "a" }.lit > 0), xs\' = xs, ys\' = ys'))
        self.assertEqual([form(["xs"], xs="keep", ys="keep")], result["actions"]["a0"]["guarded"])

    def test_an_action_alphabet_that_depends_on_the_guard_constant_is_rejected(self):
        """Lean's control step ranges over the guarded spec's action instances (§1.1: δ° is the
        same structure under GUARDED = false): an alphabet that moves with the guard is outside."""
        for name, step in {"a nondet domain": "nondet n = (if (GUARDED) Set(1) else Set(1, 2)).oneOf()\n    put(n)",
                           "an argument": "put(if (GUARDED) 1 else 2)"}.items():
            with self.subTest(name):
                text = SETS % ("  action put(n: int): bool = all { xs' = xs.union(Set(n)), ys' = ys }\n"
                               f"  action step = {step}")
                result = classify(text)
                self.assertEqual((0, {}), (result["instances"], result["actions"]))
                self.assertEqual([p for p in result["problems"] if p.startswith("step: ")],
                                 [p for p in result["problems"] if "differ with GUARDED" in p])
                self.assertTrue(result["problems"], result)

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


if __name__ == "__main__":
    unittest.main()

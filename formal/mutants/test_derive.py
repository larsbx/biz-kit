"""derive.py: an obligation's code-mutant candidates from the code its registry surface reaches, by one rule
table that fails closed. The engine runs on committed syntax-tree dumps (fixtures/derive/ast.jsonl), which carry
Elixir's marks (operators, special forms, resolved calls), so these tests need no Elixir; DeriveHelperMixTest
checks the Elixir helper's dump, and the operators Elixir knows, where CI has Elixir."""
import json
import os
import shutil
import subprocess
import sys
import unittest
from contextlib import ExitStack, redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

import derive

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = Path(__file__).with_name("derive.py")
FIX = Path(__file__).with_name("fixtures") / "derive"
DUMPS = FIX / "ast.jsonl"
FX, RULES_EX, BAD, FY = "apps/fx/lib/fx.ex", "apps/fx/lib/fx/rules.ex", "apps/fx/lib/fx/bad.ex", "apps/fy/lib/fy.ex"


def dumps():
    out = {}
    for line in DUMPS.read_text(encoding="utf-8").splitlines():
        d = json.loads(line)
        out[d["file"]] = d
    return out


def fixture(surface=("Fx.apply/2",), given=None, app="fx"):
    return derive.derive(derive.load_sources(FIX, app, given or dumps()), list(surface))


def mutated(c):
    text = (FIX / c["target"]).read_text(encoding="utf-8")
    assert text.count(c["anchor"]) == 1, c["id"]
    return text.replace(c["anchor"], c["replacement"], 1)


def site_statement(test, report):
    """Each named node has one site; a site yields one candidate, or for int and sigil two when above 0."""
    for rule, n in report["rules"].items():
        with test.subTest(rule=rule):
            if rule in ("int", "sigil"):
                test.assertTrue(n["nodes"] <= n["candidates"] <= 2 * n["nodes"], n)
            else:
                test.assertEqual(n["candidates"], n["nodes"], n)
            test.assertLessEqual(n["distinct"], n["candidates"])


def cli(*args):
    out, err = StringIO(), StringIO()
    with redirect_stdout(out), redirect_stderr(err):
        code = derive.main(list(args))
    return code, out.getvalue(), err.getvalue()


# One (rule, file, text, its mutation) per node kind the rules name: applying the mutation to the file's one
# occurrence of the text must give a candidate of that rule.
EXPECTED = [
    ("rel", FX, "n > 10 ->", "n >= 10 ->"),
    ("rel", FX, "n === 7", "n !== 7"),
    ("rel", RULES_EX, 'value != "x"', 'value == "x"'),
    ("rel", RULES_EX, "byte_size(s) < 4", "byte_size(s) <= 4"),  # reached through an import
    ("drop", FX, "when is_map(state) and not is_nil(command)", "when not is_nil(command)"),
    ("drop", FX, "n == 0 or !state.open ->", "n == 0 ->"),
    ("drop", FX, "state.open && n < 5 || n === 7", "n < 5 || n === 7"),
    ("drop", FX, "state.open && n < 5 || n === 7", "state.open && n < 5"),
    ("drop", RULES_EX, 'value != "x" and\n', 'true and\n'),
    ("drop", FX, "!is_nil(state.last) or\n", "false or\n"),  # an `or` chain over several lines: its unit false
    # a parenthesized operand is dropped whole, and is a chain of its own
    ("drop", FX, "(state.open and short?(state.tag)) and state.count < 9", "state.count < 9"),
    ("drop", FX, "(state.open and short?(state.tag)) and", "(short?(state.tag)) and"),
    ("arith", FX, "state.total + n * 2 - 1", "state.total - n * 2 - 1"),
    ("arith", FX, "state.total + n * 2 - 1", "state.total + n + 2 - 1"),
    ("arith", FX, "state.total + n * 2 - 1", "state.total + n * 2 + 1"),
    ("arith", FX, "&(&1 * 3)", "&(&1 + 3)"),  # a capture's body is an expression
    ("not", FX, "!state.open", "state.open"),
    ("not", RULES_EX, 'not String.contains?(value, "..")', 'String.contains?(value, "..")'),
    ("int", FX, "@limit 9_007_199_254_740_991", "@limit 9007199254740992"),
    ("int", FX, "n >= 0 and", "n >= 1 and"),
    ("int", RULES_EX, "in 1..8", "in 0..8"),
    ("int", FX, "&(&1 * 3)", "&(&1 * 4)"),
    ("int", FX, "&(&1 * 3)", "&(&1 * 2)"),
    ("int", FX, "[else: 0]", "[else: 1]"),
    ("sigil", RULES_EX, r"~r/\A[a-z0-9][a-z0-9.]*\z/", r"~r/\A[a-z1-9][a-z0-9.]*\z/"),
    ("sigil", RULES_EX, r"~r/\A[a-z0-9][a-z0-9.]*\z/", r"~r/\A[a-z0-9][a-z1-9.]*\z/"),
    ("sigil", RULES_EX, r"~r/\A[a-z0-9][a-z0-9.]*\z/", r"~r/\A[a-z0-8][a-z0-9.]*\z/"),
    ("sigil", FX, "~w(a1 b2)a", "~w(a1 b3)a"),
    ("str", RULES_EX, 'value != "x"', 'value != "xx"'),
    ("str", FX, 'item.tag <> ""', 'item.tag <> "x"'),
    ("atom", FX, "%{op: :add, n: n}", "%{mutated: :add, n: n}"),
    ("atom", FX, "%{op: :add, n: n}", "%{op: :mutated, n: n}"),
    ("atom", FX, "Map.fetch(state, :items)", "Map.fetch(state, :mutated)"),
    ("atom", FX, "|> :lists.reverse()", "|> :mutated.reverse()"),  # a remote call's module that is a literal
    ("atom", FX, "[else: 0]", "[mutated: 0]"),  # a block key's name in a keyword list literal, not a call's
    ("atom", FX, "@kind :item", "@kind :mutated"),
    ("atom", FX, "&:string.trim/1", "&:mutated.trim/1"),  # a captured function's module that is a literal
    ("nil", FX, "last: nil", "last: :mutated"),
    ("nil", RULES_EX, "defp reason(nil)", "defp reason(:mutated)"),
    ("bool", FX, "open: false}}", "open: true}}"),
    ("bool", FX, "with true <- R.token?(id)", "with false <- R.token?(id)"),
    ("bool", RULES_EX, "def token?(_), do: false", "def token?(_), do: true"),
    ("is_nil", FX, "do: is_nil(item) or", "do: not is_nil(item) or"),
    ("not", FX, "not is_nil(command)", "is_nil(command)"),  # is_nil's own candidate there: the same file
    ("filter", FX, "Enum.reject(items, &check/1)", "Enum.filter(items, &check/1)"),
    ("filter", FX, "|> Enum.reject(&is_nil/1)", "|> Enum.filter(&is_nil/1)"),  # a pipe's left is its first argument
    ("filter", FX, "ys = filter(xs, &is_nil/1)", "ys = Enum.reject(xs, &is_nil/1)"),  # imported: Elixir resolves it
    ("filter", FX, "E.filter(ys, &is_nil/1)", "Enum.reject(ys, &is_nil/1)"),  # through `alias Enum, as: E`
    ("last", FX, "seen: hd(items).id", "seen: List.last(items).id"),  # a field access's left that is a call
    ("last", FX, "<- List.last(items) do", "<- hd(items) do"),
    ("last", FX, "Kernel.hd(ys)", "List.last(ys)"),  # Kernel written out
    ("not", FX, "!is_nil(state.last)", "is_nil(state.last)"),  # is_nil's own candidate there: the same file
    ("with", FX, "true <- R.token?(id),", "true <- true,"),
    # an attribute binds nothing; `_` and `_last` are made nil
    ("with", FX, "%{id: ^id, tag: _, kind: @kind, last: _last} <- List.last(items) do",
     "%{id: ^id, tag: _, kind: @kind, last: _last} <- %{id: id, tag: nil, kind: @kind, last: nil} do"),
    ("cond", FX, "n > 10 -> {:error, :too_many}", "false -> {:error, :too_many}"),
    ("cond", FX, "n == 0 or !state.open ->", "false ->"),
    ("refusal", FX, "{:error, :invalid_command}", "{:error, :too_many}"),
    ("refusal", FX, "{:error, :too_many}", "{:error, :invalid_command}"),
    ("refusal", FX, "{:error, :unknown}", "{:error, :invalid_command}"),
    # another file's refusal atoms are not the ones in scope in this file
    ("refusal", RULES_EX, "{:error, :no_token}", "{:error, :bad_token}"),
    ("refusal", RULES_EX, "{:error, :bad_token}", "{:error, :no_token}"),
    ("update", FX, "total: state.total + n * 2 - 1,", "total: state.total,"),
    ("update", FX, "last: nil, open: false}", "last: state.last, open: false}"),
    ("update", FX, "items: Enum.reject(items, &check/1),", "items: state.items,"),
    ("update", FX, "open: state.last}", "open: state.open}"),  # another field of the map is no kept field
]


class RuleTableTest(unittest.TestCase):
    """Every node kind a rule names gets its candidate; the exclusion classes are counted; nothing outside the
    surface's call scope is mutated."""

    @classmethod
    def setUpClass(cls):
        cls.report, cls.candidates = fixture()
        cls.by_text = {}
        for c in cls.candidates:
            cls.by_text.setdefault((c["target"], mutated(c)), []).append(c["rule"])

    def test_each_node_kind_gets_its_candidate(self):
        for rule, rel, old, new in EXPECTED:
            with self.subTest(rule=rule, old=old, new=new):
                text = (FIX / rel).read_text(encoding="utf-8")
                self.assertEqual(text.count(old), 1)
                self.assertIn(rule, self.by_text.get((rel, text.replace(old, new, 1)), []))

    def test_every_rule_of_the_table_is_exercised(self):
        self.assertEqual({r for r, _, _, _ in EXPECTED}, {r for r, _, _ in derive.RULES})
        self.assertEqual({r: n["nodes"] > 0 for r, n in self.report["rules"].items()},
                         {r: True for r, _, _ in derive.RULES})

    def test_counts(self):
        self.assertEqual(self.report["rules"], {
            "rel": {"nodes": 11, "candidates": 11, "distinct": 11},
            "drop": {"nodes": 24, "candidates": 24, "distinct": 24},
            "arith": {"nodes": 4, "candidates": 4, "distinct": 4},
            "not": {"nodes": 4, "candidates": 4, "distinct": 4},
            "int": {"nodes": 17, "candidates": 31, "distinct": 31},
            "sigil": {"nodes": 6, "candidates": 10, "distinct": 10},
            "str": {"nodes": 4, "candidates": 4, "distinct": 4},
            "atom": {"nodes": 47, "candidates": 47, "distinct": 47},
            "nil": {"nodes": 4, "candidates": 4, "distinct": 4},
            "bool": {"nodes": 4, "candidates": 4, "distinct": 4},
            "is_nil": {"nodes": 3, "candidates": 3, "distinct": 1},
            "filter": {"nodes": 4, "candidates": 4, "distinct": 4},
            "last": {"nodes": 3, "candidates": 3, "distinct": 3},
            "with": {"nodes": 2, "candidates": 2, "distinct": 2},
            "cond": {"nodes": 3, "candidates": 3, "distinct": 3},
            "refusal": {"nodes": 5, "candidates": 5, "distinct": 5},
            "update": {"nodes": 7, "candidates": 7, "distinct": 7}})
        self.assertEqual(self.report["exclusions"], {"block key": 18, "capture": 7, "binding with": 1,
                                                     "literal cond": 1, "kept field": 1})
        self.assertEqual(len(self.candidates), sum(n["distinct"] for n in self.report["rules"].values()))

    def test_a_swapped_callee_keeps_the_module_part_written_the_same(self):
        """Rules filter and last rewrite a callee from the first segment that differs: `Enum.reject` made
        `Enum.filter` at `reject`, `E.filter` made `Enum.reject` at `E`; each id names that column."""
        self.assertEqual(sorted(c["id"] for c in self.candidates if c["rule"] in ("filter", "last")), [
            "filter-fx-35-35-0", "filter-fx-47-15-0", "filter-fx-66-10-0", "filter-fx-69-28-0",
            "last-fx-34-58-0", "last-fx-35-66-0", "last-fx-69-13-0"])

    def test_each_site_yields_one_candidate_or_two_for_int_and_sigil(self):
        """What the docs state: each named node gets one site of its rule, which yields one candidate, or two for
        rules int and sigil when the number is above 0; the merge can leave fewer distinct."""
        site_statement(self, self.report)

    def test_is_nil_under_not_or_bang_loses_the_operator(self):
        """`not is_nil(x)` and `!is_nil(x)` are negated by dropping the operator, never by another `not`."""
        texts = [mutated(c) for c in self.candidates if c["target"] == FX]
        for old in ("not is_nil(command)", "!is_nil(state.last)"):
            with self.subTest(old=old):
                self.assertFalse([t for t in texts if old.replace("is_nil", "not is_nil") in t])

    def test_exclusions_get_no_candidate(self):
        text = (FIX / FX).read_text(encoding="utf-8")
        for old in ("{:ok, items} <- Map.fetch(state, :items)", "count: state.count", "&check/1", "true ->",
                    "&Integer.to_string/1", "&is_nil/1"):
            with self.subTest(old=old):
                at = text.index(old)
                touched = [c["id"] for c in self.candidates if c["target"] == FX and self.span(c, text) is not None
                           and self.span(c, text)[0] >= at and self.span(c, text)[1] <= at + len(old)]
                allowed = {"{:ok, items} <- Map.fetch(state, :items)": {"atom"}, "count: state.count": {"atom"},
                           "&check/1": set(), "true ->": {"bool"}, "&Integer.to_string/1": set(),
                           "&is_nil/1": set()}[old]
                self.assertTrue({c.split("-")[0] for c in touched} <= allowed, touched)

    @staticmethod
    def span(c, text):
        """The [start, end) in text of the one edit c makes, or None."""
        new = mutated(c)
        a = 0
        while a < min(len(text), len(new)) and text[a] == new[a]:
            a += 1
        b = 0
        while b < min(len(text), len(new)) - a and text[-1 - b] == new[-1 - b]:
            b += 1
        return a, len(text) - b

    def test_scope_is_the_surface_call_tree(self):
        self.assertEqual(self.report["scope"], {
            FX: {"functions": ["Fx.Pick.pick/2", "Fx.add/2", "Fx.apply/2", "Fx.check/1", "Fx.scale/1", "Fx.take/2"],
                 "attributes": ["Fx @kind", "Fx @limit", "Fx @words"]},
            RULES_EX: {"functions": ["Fx.Rules.reason/1", "Fx.Rules.short?/1", "Fx.Rules.token?/1"],
                       "attributes": []}})
        fx, rules = (FIX / FX).read_text(encoding="utf-8"), (FIX / RULES_EX).read_text(encoding="utf-8")
        outside = [(FX, fx.index("  def unreached")), (FX, fx.index("  @unread")),
                   (RULES_EX, rules.index("  def filtered"))]
        for c in self.candidates:
            text = fx if c["target"] == FX else rules
            a, b = self.span(c, text)
            for rel, at in outside:
                if rel == c["target"]:
                    line_end = text.index("\n", at)
                    self.assertFalse(at <= a < line_end, c["id"])
        self.assertNotIn("apps/fx/lib/fx/bad.ex", {c["target"] for c in self.candidates})

    def test_an_attribute_definition_however_written_puts_its_value_in_scope(self):
        """A definition is Kernel.@/1 with `name(value)`, however `@` is written (`Kernel.@(lim(3))`); a read's
        definitions are in scope, and so are those of the attributes their values read (`@pair [@base, 2]`) and
        the functions their values call (`@calc Fx.Inc.inc(5)`)."""
        text = (FIX / BAD).read_text(encoding="utf-8")
        for surface, edits in {
                "Fx.Attrs.over/1": [("Kernel.@(lim(3))", "Kernel.@(lim(4))"), ("Kernel.@(lim(3))", "Kernel.@(lim(2))")],
                "Fx.Attrs.pair/0": [("@base 1", "@base 2"), ("@base 1", "@base 0"),
                                    ("@pair [@base, 2]", "@pair [@base, 3]"), ("@pair [@base, 2]", "@pair [@base, 1]")],
                "Fx.Calc.calc/0": [("@calc Fx.Inc.inc(5)", "@calc Fx.Inc.inc(6)"),
                                   ("def inc(n), do: n + 1", "def inc(n), do: n - 1")]
        }.items():
            with self.subTest(surface=surface):
                _, candidates = fixture([surface])
                got = {mutated(c) for c in candidates}
                for old, new in edits:
                    self.assertEqual(text.count(old), 1)
                    self.assertIn(text.replace(old, new, 1), got)

    def test_candidates_are_distinct_files(self):
        texts = [(c["target"], mutated(c)) for c in self.candidates]
        self.assertEqual(len(texts), len(set(texts)))
        self.assertEqual(len({c["id"] for c in self.candidates}), len(self.candidates))


class ScopeTest(unittest.TestCase):
    """What a call and an attribute read reach, as Elixir compiles them."""

    def test_a_call_at_an_arity_defaults_cover_reaches_every_clause_of_the_full_one(self):
        """Elixir defines f/1 of `defp f(a, b \\\\ 1)` as a call to f/2: each clause of f/2 is in scope."""
        report, candidates = fixture(["Fx.Dflt.run/1"])
        self.assertEqual(report["scope"][BAD]["functions"], ["Fx.Dflt.f/1..2", "Fx.Dflt.f/2", "Fx.Dflt.run/1"])
        text = (FIX / BAD).read_text(encoding="utf-8")
        got = {mutated(c) for c in candidates}
        for old, new in (("a > 0, do: a + b", "a >= 0, do: a + b"), ("do: a + b", "do: a - b"),
                         ("do: a - b", "do: a + b"), ("b \\\\ 1", "b \\\\ 2")):
            with self.subTest(old=old):
                self.assertEqual(text.count(old), 1)
                self.assertIn(text.replace(old, new, 1), got)

    def test_a_read_sees_the_last_definition_before_it_in_its_file(self):
        text = (FIX / BAD).read_text(encoding="utf-8")
        one, two = ("@twice 1", "@twice 0"), ("@twice 2", "@twice 3")
        for surface, seen, unseen in (("Fx.Order.first/0", one, two), ("Fx.Order.second/0", two, one)):
            with self.subTest(surface=surface):
                _, candidates = fixture([surface])
                got = {mutated(c) for c in candidates}
                self.assertEqual((text.count(seen[0]), text.count(unseen[0])), (1, 1))
                self.assertIn(text.replace(*seen, 1), got)
                self.assertNotIn(text.replace(*unseen, 1), got)


class FailClosedTest(unittest.TestCase):
    """A node in scope that no rule, exclusion or structure covers stops the tool, naming it."""

    def test_the_lib_holds_modules_of_definitions_only(self):
        """Anywhere in the lib, whatever the surface: a statement outside a module but `defmodule`, one in a module's
        body but a def or defp clause, an attribute definition (bar a compile callback), alias, import, require or
        a nested `defmodule`, and any reference to Module (an alias or a call's target), each stop the tool, listed
        together; `require` (line 39) does not."""
        expected = {
            3: "fy.ex:3:3: a call to Kernel.defmacro/2 in a module's body",
            8: "fy.ex:8:19: a reference to Module, which changes modules as they compile",
            13: "fy.ex:13:3: the attribute @before_compile, which has Elixir call code, in a module's body",
            14: "fy.ex:14:9: the special form `=` in a module's body",
            16: "fy.ex:16:3: the special form `for` in a module's body",
            17: "fy.ex:17:3: a call to Kernel.defstruct/1 in a module's body",
            18: "fy.ex:18:3: a call to Kernel.defdelegate/2 in a module's body",
            19: "fy.ex:19:3: a call to Kernel.use/1 in a module's body",
            20: "fy.ex:20:10: a call to Module.put_attribute/3 in a module's body",
            23: "fy.ex:23:12: a call to Module.put_attribute/3 in a module's body",
            29: "fy.ex:29:1: a call to Kernel.defimpl/3 outside a module, where the tool reads `defmodule` only",
            34: "fy.ex:34:3: a call to Kernel.defexception/1 in a module's body",
            41: "fy.ex:41:39: a reference to Module",  # through a quoted atom: no alias names it
        }
        with self.assertRaises(derive.FailClosed) as e:
            fixture(["Fy.run/1"], app="fy")
        problems = e.exception.problems
        for line, problem in expected.items():
            with self.subTest(line=line):
                self.assertTrue(any(problem in p for p in problems), problems)
        self.assertEqual({int(p.split(":")[1]) for p in problems}, set(expected), problems)

    def test_each_unhandled_kind_stops_the_tool(self):
        cases = {
            "Fx.Bad.float/1": "apps/fx/lib/fx/bad.ex:4:25: a Float literal",
            "Fx.Bad.divide/1": "apps/fx/lib/fx/bad.ex:5:24: operator / with 2 operand(s)",
            "Fx.Bad.negative/0": "apps/fx/lib/fx/bad.ex:6:21: operator - with 1 operand(s)",
            "Fx.Bad.quoted/0": "apps/fx/lib/fx/bad.ex:7:19:",
            "Fx.Bad.heredoc/0": "apps/fx/lib/fx/bad.ex:8:20: a string delimited by '\"\"\"'",
            "Fx.Bad.interpolated/1": "apps/fx/lib/fx/bad.ex:11:28: a heredoc or interpolated sigil",
            "Fx.Bad.guarded/1": "apps/fx/lib/fx/bad.ex:13:19: a `with` clause with a guard",
            "Fx.Bad.dynamic/1": "apps/fx/lib/fx/bad.ex:16:35: a call module.run/1 that Elixir does not resolve",
            # a capture whose body is not `name/arity`: its `/` is an operator the table does not name
            "Fx.Bad.halve/1": "apps/fx/lib/fx/bad.ex:17:40: operator / with 2 operand(s)",
            "Fx.Bad.greet/1": "apps/fx/lib/fx/bad.ex:18:21: a bare Bin where the tool expects a node",
            # `/` under `&` with a variable left: not `name/arity`, as its arity is no integer literal
            "Fx.Bad.share/2": "apps/fx/lib/fx/bad.ex:19:42: operator / with 2 operand(s)",
            # operators Elixir parses that the table does not name (the review's `~~~n` and `n ^^^ 5`)
            "Fx.Bits.flip/1": "apps/fx/lib/fx/bad.ex:33:20: operator ~~~ with 1 operand(s)",
            "Fx.Bits.xor/1": "apps/fx/lib/fx/bad.ex:34:21: operator ^^^ with 2 operand(s)",
            "Fx.Bad.anon/1": "apps/fx/lib/fx/bad.ex:20:21: a call of an anonymous function",
            "Fx.Bad.comp/1": "apps/fx/lib/fx/bad.ex:21:21: the special form for",
            # a function of the app's modules that no clause defines
            "Fx.Bad.nope/1": "apps/fx/lib/fx/bad.ex:22:27: a call to Fx.Inc.nope/1, which no def or defp",
            # a special form Elixir marks on a node without args: not a variable
            "Fx.Bad.me/0": "apps/fx/lib/fx/bad.ex:24:15: the special form __MODULE__",
            # `/` under `&` that Elixir resolves as a division: no capture `&f/n`, though `div` has arity 2
            "Fx.Bad.halves/1": "apps/fx/lib/fx/bad.ex:25:49: operator / with 2 operand(s)",
            "Fx.Bad.applied/1": "apps/fx/lib/fx/bad.ex:26:23: a call through Kernel.apply/2",
            # operators Elixir resolves at a node not written as an operator: a call, a pipe into one, a capture
            "Fx.Calls.plus/1": "apps/fx/lib/fx/bad.ex:40:32: the operator Kernel.+/2 not written as an operator",
            "Fx.Calls.less/1": "apps/fx/lib/fx/bad.ex:41:27: the operator Kernel.</2 not written as an operator",
            "Fx.Calls.both/2": "apps/fx/lib/fx/bad.ex:42:30: the operator Kernel.and/2 not written as an operator",
            "Fx.Calls.inv/1": "apps/fx/lib/fx/bad.ex:43:26: the operator Kernel.not/1 not written as an operator",
            "Fx.Calls.half/1": "apps/fx/lib/fx/bad.ex:44:27: the operator Kernel.//2 not written as an operator",
            "Fx.Calls.sum/1": "apps/fx/lib/fx/bad.ex:45:40: the operator Kernel.+/2 not written as an operator",
            "Fx.Calls.sum2/1": "apps/fx/lib/fx/bad.ex:46:48: the operator Kernel.+/2 not written as an operator",
            # `@` captured: no attribute, and the scope's attribute reader must not take it for one
            "Fx.Calls.at/0": "apps/fx/lib/fx/bad.ex:47:16: the operator Kernel.@/1 not written as an operator",
            "Fx.Calls.at2/0": "apps/fx/lib/fx/bad.ex:48:24: the operator Kernel.@/1 not written as an operator",
            # a call through an attribute holding a module, captured or piped into with no parentheses: Elixir
            # resolves it, so it is no field access
            "Fx.Calls.capk/1": "apps/fx/lib/fx/bad.ex:50:44: the operator Kernel.+/2 not written as an operator",
            "Fx.Calls.pipek/1": "apps/fx/lib/fx/bad.ex:51:29: the operator Kernel.not/1 not written as an operator",
            # what an operator compiles to (Elixir's inlining), written as a call or captured
            "Fx.Calls.le/1": "apps/fx/lib/fx/bad.ex:52:26: the operator Kernel.<=/2 not written as an operator, as "
                             ":erlang.=</2",
            "Fx.Calls.same/1": "apps/fx/lib/fx/bad.ex:53:44: the operator Kernel.===/2 not written as an operator, "
                               "as :erlang.=:=/2",
            "Fx.Calls.bits/2": "apps/fx/lib/fx/bad.ex:54:31: the operator Bitwise.&&&/2 not written as an operator, "
                               "as Bitwise.band/2",
            "Fx.Piped.piped/2": "apps/fx/lib/fx/bad.ex:70:31: a call m.f/1 that Elixir does not resolve",
            # an attribute read that no definition before it in its module's file defines: there it is nil
            "Fx.Attrs.none/0": "apps/fx/lib/fx/bad.ex:65:17: @none is read, but no definition of it in Fx.Attrs comes "
                               "before the read (there it is nil)",
            "Fx.Order.early/0": "apps/fx/lib/fx/bad.ex:108:18: @late is read, but no definition of it in Fx.Order "
                                "comes before the read",
            # what Elixir compiles its operators, guards and inlined functions to, written as such
            "Fx.Erl.both/2": "apps/fx/lib/fx/bad.ex:87:31: a call to :erlang.andalso/2, the module Elixir compiles its "
                             "operators, guards and inlined functions to",
            "Fx.Erl.first/1": "apps/fx/lib/fx/bad.ex:88:30: a call to :erlang.hd/1, the module Elixir compiles",
            # a module of the lib as a value, directly or held by an attribute: code runs through it unfollowed
            "Fx.Val.capture/1": "apps/fx/lib/fx/bad.ex:102:54: the module Fx.Inc of the app's lib as a value",
            "Fx.Val.held/1": "apps/fx/lib/fx/bad.ex:101:6: the module Fx.Inc of the app's lib as a value",
        }
        for surface, problem in cases.items():
            with self.subTest(surface=surface):
                with self.assertRaises(derive.FailClosed) as e:
                    fixture([surface])
                self.assertTrue(any(problem in p for p in e.exception.problems), e.exception.problems)
                if "not written as an operator" in problem:  # the whole message: ", as ..." only for an image
                    self.assertTrue(any(p.endswith(problem) for p in e.exception.problems), e.exception.problems)

    def test_a_call_elixir_resolves_to_two_targets_stops_the_tool(self):
        """The helper lists each target the compiler reported at a call; a call with two stops the tool."""
        given = dumps()

        def widen(j):
            if isinstance(j, dict):
                if j.get("to") == [["Fx.Rules", "token?", 1]]:
                    j["to"] = [["Fx.Rules", "short?", 1], ["Fx.Rules", "token?", 1]]
                for v in j.values():
                    widen(v)
            elif isinstance(j, list):
                for v in j:
                    widen(v)

        widen(given[FX]["ast"])
        with self.assertRaises(derive.FailClosed) as e:
            fixture(given=given)
        self.assertTrue(any("fx.ex:32:20: a call token?/1 that Elixir resolves to 2 targets" in p
                            for p in e.exception.problems), e.exception.problems)

    def test_a_mark_elixir_did_not_give_stops_the_tool(self):
        """Without the target Elixir resolves for `check` in `&check/1`, the `/` is no capture's; without the one it
        resolves for a remote call written with no parentheses and no arguments, the call is no field access."""
        def edit(j, change):
            if isinstance(j, dict):
                change(j)
                for v in j.values():
                    edit(v, change)
            elif isinstance(j, list):
                for v in j:
                    edit(v, change)

        def unresolve_check(j):
            if j.get("n") == "check" and j.get("a") is None:
                j.pop("to", None)

        def bare_token(j):  # `R.token?(id)` as if written `R.token?`, with no target
            if j.get("to") == [["Fx.Rules", "token?", 1]]:
                j.pop("to")
                j["m"]["no_parens"] = True
                j["a"] = []

        for change, problem in ((unresolve_check, "fx.ex:35:55: operator / with 2 operand(s)"),
                                (bare_token, "fx.ex:32:20: a call token?/0 that Elixir does not resolve")):
            with self.subTest(change=change.__name__):
                given = dumps()
                edit(given[FX]["ast"], change)
                with self.assertRaises(derive.FailClosed) as e:
                    fixture(given=given)
                self.assertTrue(any(problem in p for p in e.exception.problems), e.exception.problems)

    def test_cli_exit_1_lists_every_problem(self):
        code, out, err = cli("--root", str(FIX), "--obligation", "fx.bad", "--ast", str(DUMPS))
        self.assertEqual((code, out), (1, ""))
        self.assertIn("FAIL CLOSED", err)
        self.assertIn("bad.ex:4:25: a Float literal", err)
        self.assertIn("bad.ex:5:24: operator / with 2 operand(s)", err)

    def test_a_surface_function_the_lib_lacks_is_a_usage_error(self):
        with self.assertRaises(derive.UsageError) as e:
            fixture(["Fx.missing/3"])
        self.assertIn("surface Fx.missing/3: no such function", str(e.exception))

    def test_usage_errors_exit_2(self):
        for args in (("--obligation", "fx.unsurfaced"), ("--obligation", "fx.none"), ()):
            with self.subTest(args=args):
                code, out, err = cli("--root", str(FIX), "--ast", str(DUMPS), *args)
                self.assertEqual((code, out), (2, ""))
                self.assertIn("derive.py:", err)

    def test_a_dump_another_helper_made_is_refused(self):
        """A dump carries the sha256 of the helper that made it: one another version of derive_ast.exs made (fix round
        8's, whose "top" fix round 9 reads the same), or one without it, is refused, not read with other marks."""
        fr8 = "28dfc5134d525fe3e17ab68992f48c08ce4440ef14ecd42b4d6eb25f9eecd839"  # sha256 of fix round 8's helper
        for helper in (fr8, "", None):
            with self.subTest(helper=helper):
                given = {rel: {**d, "helper": helper} for rel, d in dumps().items()}
                if helper is None:
                    given = {rel: {k: v for k, v in d.items() if k != "helper"} for rel, d in given.items()}
                with self.assertRaises(derive.UsageError) as e:
                    fixture(given=given)
                self.assertIn("was not dumped by derive_ast.exs as it is", str(e.exception))

    def test_a_dump_of_other_text_is_refused(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp) / "fx"
            shutil.copytree(FIX, root)
            path = root / FX
            path.write_text(path.read_text(encoding="utf-8").replace("n > 10", "n > 11"), encoding="utf-8")
            code, out, err = cli("--root", str(root), "--obligation", "fx.rules", "--ast", str(root / "ast.jsonl"))
        self.assertEqual((code, out), (2, ""))
        self.assertIn(f"the syntax tree given for {FX} is not of its current text", err)


class IndependentCheckTest(unittest.TestCase):
    """Whether every node a rule names carries a candidate is checked by a walk over the syntax tree apart from
    the rules' visitor (Census): a hole in the visitor, a rule's candidates lost, a candidate for an excluded node
    or a node the visitor reaches twice stops the tool, naming the node."""

    def problems(self, **patches):
        with ExitStack() as stack:
            for name, new in patches.items():
                stack.enter_context(mock.patch.object(derive.Deriver, name, new))
            with self.assertRaises(derive.FailClosed) as e:
                fixture()
        return e.exception.problems

    def test_a_dot_left_the_visitor_skips_stops_the_tool(self):
        visit = derive.Deriver.visit

        def holed(d, src, x, parent, role):
            if role != "left":
                return visit(d, src, x, parent, role)

        problems = self.problems(visit=holed)
        self.assertTrue(any("fx.ex:35:" in p and "(rule last)" in p for p in problems), problems)  # hd(items).id
        self.assertTrue(any("fx.ex:50:" in p and "(rule atom)" in p for p in problems), problems)  # :lists.reverse()

    def test_the_census_alone_stops_on_a_kind_the_table_does_not_know(self):
        """With a visitor that visits nothing, each node of a kind the table lacks still stops the tool."""
        cases = {
            "Fx.Bad.float/1": "bad.ex:4:25: a Float literal",
            "Fx.Bad.divide/1": "bad.ex:5:24: operator / with 2 operand(s)",
            "Fx.Bad.negative/0": "bad.ex:6:21: operator - with 1 operand(s)",
            "Fx.Bad.quoted/0": "bad.ex:7:19: atom 'an atom' is written with quotes",
            "Fx.Bad.heredoc/0": "bad.ex:8:20: a string delimited by '\"\"\"'",
            "Fx.Bad.interpolated/1": "bad.ex:11:28: a heredoc or interpolated sigil",
            "Fx.Bad.guarded/1": "bad.ex:13:33: a guarded `<-` clause of a `with` (rule with) gets no candidate",
            "Fx.Bad.halve/1": "bad.ex:17:40: operator / with 2 operand(s)",
            "Fx.Bad.greet/1": "bad.ex:18:21: a bare Bin where the tool expects a node",
            "Fx.Bad.share/2": "bad.ex:19:42: operator / with 2 operand(s)",
            "Fx.Bits.flip/1": "bad.ex:33:20: operator ~~~ with 1 operand(s)",
            "Fx.Bits.xor/1": "bad.ex:34:21: operator ^^^ with 2 operand(s)",
            "Fx.Bad.anon/1": "bad.ex:20:21: a call of an anonymous function",
            "Fx.Bad.comp/1": "bad.ex:21:21: the special form for",
            "Fx.Bad.dynamic/1": "bad.ex:16:35: a call module.run/1 that Elixir does not resolve",
            "Fx.Bad.me/0": "bad.ex:24:15: the special form __MODULE__",
            "Fx.Bad.halves/1": "bad.ex:25:49: operator / with 2 operand(s)",
            "Fx.Calls.plus/1": "bad.ex:40:32: the operator Kernel.+/2 not written as an operator",
            "Fx.Calls.less/1": "bad.ex:41:27: the operator Kernel.</2 not written as an operator",
            "Fx.Calls.both/2": "bad.ex:42:30: the operator Kernel.and/2 not written as an operator",
            "Fx.Calls.inv/1": "bad.ex:43:26: the operator Kernel.not/1 not written as an operator",
            "Fx.Calls.half/1": "bad.ex:44:27: the operator Kernel.//2 not written as an operator",
            "Fx.Calls.sum/1": "bad.ex:45:40: the operator Kernel.+/2 not written as an operator",
            "Fx.Calls.sum2/1": "bad.ex:46:48: the operator Kernel.+/2 not written as an operator",
            "Fx.Calls.at/0": "bad.ex:47:16: the operator Kernel.@/1 not written as an operator",
            "Fx.Calls.at2/0": "bad.ex:48:24: the operator Kernel.@/1 not written as an operator",
            "Fx.Calls.capk/1": "bad.ex:50:44: the operator Kernel.+/2 not written as an operator",
            "Fx.Calls.pipek/1": "bad.ex:51:29: the operator Kernel.not/1 not written as an operator",
            "Fx.Calls.le/1": "bad.ex:52:26: the operator Kernel.<=/2 not written as an operator, as :erlang.=</2",
            "Fx.Calls.same/1": "bad.ex:53:44: the operator Kernel.===/2 not written as an operator, as :erlang.=:=/2",
            "Fx.Calls.bits/2": "bad.ex:54:31: the operator Bitwise.&&&/2 not written as an operator, as Bitwise.band/2",
            "Fx.Piped.piped/2": "bad.ex:70:31: a call m.f/1 that Elixir does not resolve",
            "Fx.Erl.both/2": "bad.ex:87:31: a call to :erlang.andalso/2",
            "Fx.Erl.first/1": "bad.ex:88:30: a call to :erlang.hd/1",
            "Fx.Val.capture/1": "bad.ex:102:54: the module Fx.Inc of the app's lib as a value",
            "Fx.Val.held/1": "bad.ex:101:6: the module Fx.Inc of the app's lib as a value",
        }
        for surface, problem in cases.items():
            with self.subTest(surface=surface):
                with mock.patch.object(derive.Deriver, "visit_root", lambda d, src, x: None):
                    with self.assertRaises(derive.FailClosed) as e:
                        fixture([surface])
                self.assertTrue(any(problem in p for p in e.exception.problems), e.exception.problems)

    def test_no_visitor_hole_passes_silently(self):
        """Skipping what the visitor reaches in any one role stops the tool or changes nothing."""
        visit, roles = derive.Deriver.visit, set()

        def spy(d, src, x, parent, role):
            roles.add(role)
            return visit(d, src, x, parent, role)

        with mock.patch.object(derive.Deriver, "visit", spy):
            base = json.dumps(fixture())
        self.assertLessEqual({"left", "arg", "elem", "key", "value", "piped"}, roles)
        stopped = set()
        for role in sorted(roles, key=str):
            def holed(d, src, x, parent, role_, skip=role):
                if role_ != skip:
                    return visit(d, src, x, parent, role_)

            with self.subTest(role=role):
                try:
                    with mock.patch.object(derive.Deriver, "visit", holed):
                        got = json.dumps(fixture())
                except derive.FailClosed:
                    stopped.add(role)
                    continue
                self.assertEqual(got, base)
        self.assertLessEqual({"left", "arg", "elem", "key", "value", "piped"}, stopped)

    def test_each_rule_is_checked_apart_from_the_visitor(self):
        site = derive.Deriver.site
        for rule, _, _ in derive.RULES:
            with self.subTest(rule=rule):
                if rule == "drop":
                    problems = self.problems(chains=lambda d: [])
                else:
                    def lossy(d, src, r, *args, lost=rule, **kw):
                        if r != lost:
                            return site(d, src, r, *args, **kw)

                    problems = self.problems(site=lossy)
                self.assertTrue(any(f"(rule {rule}) gets no candidate" in p for p in problems), problems)

    def test_a_candidate_for_an_excluded_node_stops_the_tool(self):
        literal = derive.Deriver.literal

        def keyed(d, src, x, role):
            v = derive.lit_value(x)
            if isinstance(v, derive.Atom) and v.name in derive.BLOCK_KEYS:
                return d.site(src, "atom", x, v.name)
            return literal(d, src, x, role)

        problems = self.problems(literal=keyed)
        self.assertTrue(any("a rule atom candidate for a node excluded as block key" in p for p in problems),
                        problems)

    def test_a_node_the_visitor_reaches_twice_stops_the_tool(self):
        operator = derive.Deriver.operator

        def twice(d, src, x):
            if x.form in derive.REL and len(x.args) == 2:
                d.site(src, "rel", x, x.form, at=src.off(x.meta))
            return operator(d, src, x)

        problems = self.problems(operator=twice)
        self.assertTrue(any("fx.ex:24:" in p and "rule rel applied 2 times to one node" in p for p in problems),
                        problems)


class DeterminismTest(unittest.TestCase):
    def test_same_output_whatever_the_order_of_the_dumps(self):
        given = dumps()
        first = fixture()
        second = fixture(given=dict(reversed(list(given.items()))))
        self.assertEqual(json.dumps(first), json.dumps(second))

    def test_cli_output_is_byte_identical_and_marks_recorded_mutants(self):
        with TemporaryDirectory() as tmp:
            outs = []
            for k in (1, 2):
                out = Path(tmp) / f"{k}.json"
                code, _, err = cli("--root", str(FIX), "--obligation", "fx.rules", "--ast", str(DUMPS),
                                   "--out", str(out))
                self.assertEqual(code, 0, err)
                outs.append(out.read_bytes())
        self.assertEqual(outs[0], outs[1])
        report = json.loads(outs[0])
        self.assertEqual((report["obligation"], report["surface"]), ("fx.rules", ["Fx.apply/2"]))
        recorded = {c["id"]: c["recorded"] for c in report["candidates"] if c["recorded"]}
        self.assertEqual(list(recorded.values()), ["FX-too-many-at-ten"])
        [rid] = recorded
        self.assertTrue(rid.startswith("rel-fx-24-"), rid)
        self.assertEqual([c["id"] for c in report["candidates"]], [c["id"] for c in fixture()[1]])


class TableTest(unittest.TestCase):
    def test_readme_states_the_rule_table_one_to_one(self):
        code, out, _ = cli("--table")
        self.assertEqual(code, 0)
        readme = (ROOT / "formal/README.md").read_text(encoding="utf-8")
        self.assertIn(out, readme)
        rows = [line for line in out.splitlines() if line.startswith("| `")]
        self.assertEqual([r.split("`")[1] for r in rows], [r for r, _, _ in derive.RULES])
        for cls, _, why in derive.EXCLUSIONS:
            self.assertIn(f"| {cls} |", out)
            self.assertTrue(why)


MIX_REQUIRED = os.environ.get("BIZKIT_REQUIRE_MIX") == "1"

# Given the table's operators ([[name, arity], ...]), prints one JSON line per operator Elixir knows outside it:
# {op, arity, module, source}, source null when no way of writing it compiles.
OPS_SCRIPT = r"""
[table] = System.argv()
table = MapSet.new(JSON.decode!(table), fn [f, n] -> {f, n} end)
chars = String.codepoints("!%&*+-./:<=>@\\^|~")
names = Enum.flat_map(1..4, fn k -> Enum.reduce(1..k, [""], fn _, acc -> for w <- acc, c <- chars, do: w <> c end) end)
ops = for w <- Enum.uniq(names ++ ~w(and or not in when)), n <- 0..3, Macro.operator?(String.to_atom(w), n),
          not MapSet.member?(table, {w, n}), do: {w, n}

for {{w, n}, i} <- Enum.with_index(Enum.sort(ops)) do
  op = String.to_atom(w)
  vars = Enum.take([:a, :b, :c], n)
  expr = Macro.to_string({op, [], Enum.map(vars, &Macro.var(&1, nil))})
  head = if n == 0, do: "run", else: "run(" <> Enum.join(vars, ", ") <> ")"
  module = "FxOp.M#{i}"
  used? = match?({^op, _, args} when is_list(args) and length(args) == n, Code.string_to_quoted!(expr))
  variants = [
    "  def #{head}, do: #{expr}\n",
    "  import Bitwise\n  def #{head}, do: #{expr}\n",
    "  def #{head}, do: #{expr}\n  def #{expr}, do: :ok\n"
  ]
  compiles? = fn body ->
    {ok, _} = Code.with_diagnostics(fn ->
      try do
        Code.compile_string("defmodule #{module}.Try#{:erlang.unique_integer([:positive])} do\n#{body}end\n")
        true
      rescue
        _ -> false
      end
    end)
    ok
  end
  body = if used?, do: Enum.find(variants, compiles?)
  source = if body, do: "defmodule #{module} do\n#{body}end\n"
  IO.puts(JSON.encode!(%{"op" => w, "arity" => n, "module" => module, "source" => source}))
end
"""


OPCALL_SCRIPT = r"""
# Every target that is an operator or compiles as one: each function or macro of Kernel and Bitwise that
# Macro.operator?/2 admits, each of theirs that Elixir's inlining (:elixir_rewrite.inline/3) compiles to the
# same function as one of those, and each such image in :erlang. Each is written in every form Elixir accepts
# that is not the operator itself, in a module that defines @k (the target's module) and @a (so that a read of
# @a written as a call is one whose definition the tool finds); expect names the operator derive.py must report.
mods = [Kernel, Bitwise]
fa = fn m -> Enum.uniq(m.__info__(:functions) ++ m.__info__(:macros)) end
canon = fn {m, f, n} ->
  case :elixir_rewrite.inline(m, f, n) do
    {m2, f2} -> {m2, f2, n}
    false -> {m, f, n}
  end
end
ops = for m <- mods, {f, n} <- fa.(m), Macro.operator?(f, n), do: {m, f, n}
image = ops |> Enum.sort() |> Enum.reverse() |> Map.new(&{canon.(&1), &1})
named = for m <- mods, {f, n} <- fa.(m), not Macro.operator?(f, n), Map.has_key?(image, canon.({m, f, n})),
          do: {m, f, n}
erl = for {{:erlang, _, _} = t, _} <- image, do: t
expect = fn {_, f, n} = t -> if Macro.operator?(f, n), do: t, else: image[canon.(t)] end
var = &Macro.var(&1, nil)
at_k = {:@, [], [{:k, [], nil}]}

for {{m, f, n} = t, i} <- Enum.with_index(Enum.sort(Enum.uniq(ops ++ named ++ erl))) do
  vars = Enum.take([:a, :b, :c], n)
  mod = if m == :erlang, do: :erlang, else: {:__aliases__, [], [m |> Module.split() |> hd() |> String.to_atom()]}
  remote = fn left, args -> {{:., [], [left, f]}, [], args} end
  cap = fn left -> {:&, [], [{:/, [], [{{:., [], [left, f]}, [no_parens: true], []}, n]}]} end
  piped = fn left -> {:|>, [], [var.(hd(vars)), remote.(left, Enum.map(tl(vars), var))]} end
  forms =
    [{"call", vars, remote.(mod, Enum.map(vars, var))}, {"capture", [], cap.(mod)},
     {"attribute call", vars, remote.(at_k, Enum.map(vars, var))}, {"attribute capture", [], cap.(at_k)}] ++
      if(m == Kernel, do: [{"local capture", [], {:&, [], [{:/, [], [{f, [], nil}, n]}]}}], else: []) ++
      if(n > 0, do: [{"pipe", vars, piped.(mod)}, {"attribute pipe", vars, piped.(at_k)}], else: []) ++
      if(n == 1,
        do: [{"attribute pipe, no parentheses", vars,
              {:|>, [], [var.(hd(vars)), {{:., [], [at_k, f]}, [no_parens: true], []}]}}],
        else: [])

  for {{form, vs, ast}, k} <- Enum.with_index(forms) do
    module = "FxOpCall.M#{i}F#{k}"
    head = if vs == [], do: "run", else: "run(" <> Enum.map_join(vs, ", ", &Atom.to_string/1) <> ")"
    body = "  @k #{inspect(m)}\n  @a 1\n  def #{head}, do: #{Macro.to_string(ast)}\n"
    {ok, _} = Code.with_diagnostics(fn ->
      try do
        Code.compile_string("defmodule #{module}.Try#{:erlang.unique_integer([:positive])} do\n#{body}end\n")
        true
      rescue
        _ -> false
      end
    end)
    {em, ef, en} = expect.(t)
    IO.puts(JSON.encode!(%{"target" => "#{inspect(m)}.#{f}/#{n}", "expect" => "#{inspect(em)}.#{ef}/#{en}",
                           "form" => form, "module" => module, "run" => length(vs),
                           "source" => if(ok, do: "defmodule #{module} do\n#{body}end\n")}))
  end
end
"""


@unittest.skipUnless(shutil.which("elixir") or MIX_REQUIRED,
                     "no elixir on PATH; lean-obligations runs this with BIZKIT_REQUIRE_MIX=1")
class DeriveHelperMixTest(unittest.TestCase):
    """The Elixir helper: its dump of the fixture is the committed one, every fixture candidate still parses,
    and group_buy_core.binding's derivation covers its code (exit 0) with the reviewers' cases among them."""

    def test_helper_dump_is_the_committed_one(self):
        files = sorted(str(p.relative_to(FIX)) for p in (FIX / "apps").rglob("*.ex"))
        out = subprocess.run(["elixir", str(derive.HELPER), *files], cwd=FIX, capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr)
        got = {d["file"]: d for d in map(json.loads, out.stdout.splitlines())}
        self.assertEqual(got, dumps())

    def test_every_fixture_candidate_parses(self):
        _, candidates = fixture()
        script = ("for f <- System.argv(), do: {:ok, _} = Code.string_to_quoted(File.read!(f))\n")
        with TemporaryDirectory() as tmp:
            paths = []
            for k, c in enumerate(candidates):
                p = Path(tmp) / f"{k}.ex"
                p.write_text(mutated(c), encoding="utf-8")
                paths.append(str(p))
            out = subprocess.run(["elixir", "-e", script, *paths], capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr[-2000:])

    def test_group_buy_binding_derivation(self):
        with TemporaryDirectory() as tmp:
            out = Path(tmp) / "gb.json"
            p = subprocess.run([sys.executable, "-I", str(SCRIPT), "--obligation", "group_buy_core.binding",
                                "--out", str(out)], capture_output=True, text=True)
            self.assertEqual(p.returncode, 0, p.stderr)
            report = json.loads(out.read_text(encoding="utf-8"))
        core = "apps/group_buy_core/lib/group_buy_core.ex"
        round_ = "apps/group_buy_core/lib/group_buy_core/binding_round.ex"
        texts = {rel: (ROOT / rel).read_text(encoding="utf-8") for rel in (core, round_)}
        got = {(c["target"], texts[c["target"]].replace(c["anchor"], c["replacement"], 1)): c
               for c in report["candidates"]}
        for rel, old, new in [
                (core, r"~r/\A[a-z0-9][a-z0-9._:-]*\z/", r"~r/\A[a-z1-9][a-z0-9._:-]*\z/"),
                (core, r"~r/\A[a-z0-9][a-z0-9._:-]*\z/", r"~r/\A[a-z0-9][a-z1-9._:-]*\z/"),
                (core, r"~r/\A[a-z0-9.-]+\z/", r"~r/\A[a-z1-9.-]+\z/"),
                (round_, "%{id: ^pledge_id} <- Map.get(state.pledges, buyer) do",
                 "%{id: ^pledge_id} <- %{id: pledge_id} do"),
                # a remote call's module that is a literal, and a field access's left that is a call
                (core, ":crypto.hash(:sha256, payload)", ":mutated.hash(:sha256, payload)"),
                (core, ":inet.parse_address(", ":mutated.parse_address("),
                (round_, "first_threshold: hd(state.offer.tiers)", "first_threshold: List.last(state.offer.tiers)"),
                (round_, "if cap >= hd(offer.tiers).unit_minor", "if cap >= List.last(offer.tiers).unit_minor")]:
            with self.subTest(old=old, new=new):
                self.assertEqual(texts[rel].count(old), 1)
                self.assertIn((rel, texts[rel].replace(old, new, 1)), got)
        self.assertEqual(report["surface"], ["GroupBuyCore.BindingRound.apply/4"])
        self.assertIn("GroupBuyCore.quote/3", report["scope"][core]["functions"])
        site_statement(self, report)

    def test_an_operator_elixir_knows_outside_the_table_stops_the_tool(self):
        """Every operator Elixir's Macro.operator?/2 admits (asked of each name of up to four operator
        characters, and of its word operators) that neither a rule nor the structure table names stops the tool
        when a function in scope uses it: code for each is written, the first that compiles (as written, under
        `import Bitwise`, or with the operator defined beside it) is dumped by the helper and derived."""
        table = sorted([f, n] for f, n in set(derive.RULE_OPS) | derive.STRUCT_OPS)
        out = subprocess.run(["elixir", "-e", OPS_SCRIPT, json.dumps(table)], capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr[-2000:])
        ops = [json.loads(line) for line in out.stdout.splitlines()]
        usable = [o for o in ops if o["source"]]
        self.assertTrue(usable, ops)
        with TemporaryDirectory() as tmp:
            lib = Path(tmp) / "apps" / "fxop" / "lib"
            lib.mkdir(parents=True)
            for k, o in enumerate(usable):
                (lib / f"op{k}.ex").write_text(o["source"], encoding="utf-8")
            sources = derive.load_sources(tmp, "fxop")
            for o in usable:
                with self.subTest(op=o["op"], arity=o["arity"]):
                    with self.assertRaises(derive.FailClosed) as e:
                        derive.derive(sources, [f"{o['module']}.run/{o['arity']}"])
                    self.assertTrue(any(f"operator {o['op']} with {o['arity']} operand(s)" in p
                                        for p in e.exception.problems), e.exception.problems)

    def test_an_operator_not_written_as_one_stops_the_tool(self):
        """Every target that is an operator, or that Elixir compiles to the same function as one (Kernel's and
        Bitwise's, and their images in :erlang), written as a remote call, captured, piped into, or called,
        captured or piped into through an attribute holding its module, in each form that compiles, stops the
        tool naming the operator: the rules mutate operators as written only."""
        out = subprocess.run(["elixir", "-e", OPCALL_SCRIPT], capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr[-2000:])
        usable = [o for o in map(json.loads, out.stdout.splitlines()) if o["source"]]
        got = {(o["target"], o["form"]): o["expect"] for o in usable}
        for key, expect in {(":erlang.=</2", "call"): "Kernel.<=/2", (":erlang.=:=/2", "capture"): "Kernel.===/2",
                            ("Bitwise.band/2", "call"): "Bitwise.&&&/2", ("Kernel.+/2", "pipe"): "Kernel.+/2",
                            ("Kernel.not/1", "attribute pipe, no parentheses"): "Kernel.not/1",
                            ("Kernel.+/2", "attribute capture"): "Kernel.+/2",
                            ("Kernel.+/2", "local capture"): "Kernel.+/2"}.items():
            self.assertEqual(got.get(key), expect, key)
        with TemporaryDirectory() as tmp:
            lib = Path(tmp) / "apps" / "fxopcall" / "lib"
            lib.mkdir(parents=True)
            for k, o in enumerate(usable):
                (lib / f"op{k}.ex").write_text(o["source"], encoding="utf-8")
            sources = derive.load_sources(tmp, "fxopcall")
            for o in usable:
                with self.subTest(target=o["target"], form=o["form"]):
                    with self.assertRaises(derive.FailClosed) as e:
                        derive.derive(sources, [f"{o['module']}.run/{o['run']}"])
                    via = "" if o["expect"] == o["target"] else f", as {o['target']}"
                    self.assertTrue(any(p.endswith(f"the operator {o['expect']} not written as an operator{via}")
                                        for p in e.exception.problems), e.exception.problems)

if __name__ == "__main__":
    unittest.main()

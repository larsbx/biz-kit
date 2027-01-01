"""The mutation runner: each mutant in a worktree, judged only by the link its expectation names."""
import json
import os
import shutil
import subprocess
import sys
import time
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

import run

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = Path(__file__).with_name("run.py")
CODE = "apps/b/lib/b.ex"
CODE2 = "apps/b/lib/c.ex"
DEP = "deps/tiny/lib/tiny.ex"
LEAN = "formal/lean/Good.lean"
LEAN_TEXT = """/-! A module doc with a theorem word at column 0:
theorem not_a_declaration : False := sorry
-/
namespace Good

def rule (n : Nat) : Nat := n + 1

/-- A doc comment. -/
@[simp] theorem rule_pos (n : Nat) : 0 < rule n := by
  unfold rule
  omega

private theorem by_cases : ∀ n : Nat, rule n ≠ 0
  | 0 => by decide
  | n + 1 => by simp [rule]

example : rule 1 = 2 := rfl

#guard rule 2 == 3

#eval rule 3

theorem stated_with_binders {f : Nat → Nat} (h : ∀ n, f n = n := by intro n; rfl) :
    f 0 = 0 := h 0

end Good
"""
CHECK_TEXT = """/-! theorem not_a_declaration : True := trivial -/
namespace BizKitKeyFence.Conformance
noncomputable def coopParts : List Nat := [1]
set_option maxHeartbeats 0 in
theorem coop_vectors_hold : coopParts = [1] :=
  by decide
noncomputable section
def restaurantParts : List Nat := [2]
end
set_option maxHeartbeats 0 in
theorem restaurant_vectors_hold :
    restaurantParts = [2] := by
  decide
theorem _root_.root_vectors_hold : True := by decide
section
end
theorem later_vectors_hold : True := by decide
end BizKitKeyFence.Conformance
"""
SORRIED = """/-! A module doc with a theorem word at column 0:
theorem not_a_declaration : False := sorry
-/
namespace Good

def rule (n : Nat) : Nat := n + 1

/-- A doc comment. -/
@[simp] theorem rule_pos (n : Nat) : 0 < rule n := sorry

private theorem by_cases : ∀ n : Nat, rule n ≠ 0 := sorry

example : rule 1 = 2 := sorry

theorem stated_with_binders {f : Nat → Nat} (h : ∀ n, f n = n := by intro n; rfl) :
    f 0 = 0 := sorry

end Good
"""


def mutant(id, kind="code", anchor="rule_one", replacement="nil", expect=None, target=CODE, **extra):
    return {"id": id, "kind": kind, "target": target, "anchor": anchor, "replacement": replacement,
            "expect": expect or {"killed_by": "VC_T"}, **extra}


class Fake:
    """Builds unless the target says BROKEN; on the unmutated tree a link refutes `baseline`, on a
    mutant what `kills` says for the code's text."""

    def __init__(self, kills=lambda group, text: set(), error=None, baseline=frozenset()):
        self.kills, self.error, self.baseline, self.builds, self.links = kills, error, baseline, [], []

    def write(self, path, data):
        path.write_bytes(data)

    def build(self, kind, ob, o, tree, target):
        text = (tree / target).read_text()
        self.builds.append(text)
        return "syntax error" if "BROKEN" in text else None

    def link(self, group, ob, o, tree, mutant):
        self.links.append((group, mutant))
        if self.error:
            raise run.LinkError(self.error)
        return set(self.baseline) if mutant is None else self.kills(group, (tree / CODE).read_text())


class Fixture(unittest.TestCase):
    """A checkout as biz-kit's: committed sources, and ignored deps/ that `mix deps.get` wrote."""

    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.repo, self.scratch = Path(self.tmp.name) / "repo", Path(self.tmp.name) / "scratch"
        self.scratch.mkdir()
        for path, text in {CODE: "defmodule B do\n  def one, do: :rule_one\n  def two, do: :rule_two\nend\n",
                           CODE2: "defmodule C do\n  def three, do: :rule_three\nend\n", LEAN: LEAN_TEXT, ".gitignore": "/deps/\n", DEP: "defmodule Tiny do\nend\n"}.items():
            (self.repo / path).parent.mkdir(parents=True, exist_ok=True)
            (self.repo / path).write_text(text)
        self.git("init", "-q")
        self.git("add", ".")
        self.git("commit", "-q", "-m", "fixture")

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.repo), "-c", "user.email=t@t", "-c", "user.name=t", *args],
                              check=True, capture_output=True, text=True).stdout

    def run_mutants(self, mutants, tools, kinds=None, o=None):
        return run.run_mutants(self.repo, "b.full", o or {"app": "b"}, {"obligation": "b.full", "guards": [],
                                                                          "mutants": mutants},
                               tools, kinds=kinds, scratch=self.scratch)


def outcome(results):
    return [(r["id"], r["status"], r["ok"]) for r in results]


class RunnerTest(Fixture):
    def test_an_anchor_that_occurs_twice_is_an_error(self):
        tools = Fake()
        [result] = self.run_mutants([mutant("E1", anchor="def ")], tools)
        self.assertEqual(("error", False), (result["status"], result["ok"]))
        self.assertIn("anchor occurs 2 times", result["message"])
        self.assertEqual(([], []), (tools.builds, tools.links))

    def test_a_mutant_that_fails_to_compile_is_an_error_not_a_kill(self):
        tools = Fake(kills=lambda group, text: {"VC_T"})
        [result] = self.run_mutants([mutant("E1", replacement="BROKEN")], tools)
        self.assertEqual(("error", False), (result["status"], result["ok"]))
        self.assertIn("does not compile: syntax error", result["message"])
        self.assertEqual([("conformance", None)], tools.links)

    def test_an_equivalent_mutant_that_is_killed_is_an_error(self):
        tools = Fake(kills=lambda group, text: {"VC_T"})
        [result] = self.run_mutants([mutant("E2", expect={"equivalent": "rule one is never reached"})], tools)
        self.assertEqual(("killed", ["VC_T"], False), (result["status"], result["by"], result["ok"]))
        self.assertIn("equivalent", result["message"])

    def test_each_expectation_is_enforced(self):
        cases = [({"killed_by": "VC_T"}, {"VC_T", "ST"}, "killed", True),
                 ({"killed_by": "ST"}, {"VC_T"}, "killed", False),
                 ({"killed_by": "VC_T"}, set(), "survived", False),
                 ({"equivalent": "unreachable"}, set(), "survived", True),
                 ({"model_gap": "procurement domain refusals"}, set(), "survived", True),
                 ({"model_gap": "procurement domain refusals"}, {"VC_P"}, "killed", False)]
        for expect, refuted, status, ok in cases:
            with self.subTest(expect=expect, refuted=refuted):
                [result] = self.run_mutants([mutant("E1", expect=expect)], Fake(kills=lambda g, t: refuted))
                self.assertEqual((status, ok), (result["status"], result["ok"]), result["message"])

    def test_a_tool_error_is_never_a_kill(self):
        [result] = self.run_mutants([mutant("E1")], Fake(error="mix test crashed: no tags"))
        self.assertEqual(("error", False), (result["status"], result["ok"]))
        self.assertIn("mix test crashed", result["message"])

    def test_a_kill_is_read_only_from_the_named_link_or_every_link_of_the_kind(self):
        tools = Fake()
        self.run_mutants([mutant("E1"), mutant("A1", kind="adapter", expect={"killed_by": "SEC"}),
                          mutant("Q1", kind="quint", expect={"killed_by": "local"}),
                          mutant("Q2", kind="quint", expect={"equivalent": "x"}),
                          mutant("N1", kind="conjunct", expect={"equivalent": "redundant guard"}, guard=0),
                          mutant("N2", kind="conjunct", expect={"equivalent": "redundant invariant conjunct"}),
                          mutant("L1", kind="lean", target=LEAN, anchor=":= n + 1", expect={"equivalent": "x"})],
                         tools)
        self.assertEqual([("conformance", "E1"), ("conformance", "A1"), ("local", "Q1"),
                          *[(g, "Q2") for g in ("quint_verify", "S1", "S2", "S3", "local")],
                          ("quint_verify", "N1"), ("quint_control", "N2"),
                          *[(g, "L1") for g in ("kernel", "S1", "S2", "S3", "local")]],
                         [link for link in tools.links if link[1]])

    def test_a_kind_runs_the_same_links_whatever_the_sameness_method(self):
        """The method chooses the local link's family, not the links: an equivalent quint mutant
        of a reachable row runs S1, S2, S3 and local, as one of a local row does (D2)."""
        seen = {}
        for method in ("local", "reachable"):
            tools = Fake()
            sameness = {"method": method, **({"max_states": 10} if method == "reachable" else {})}
            [result] = self.run_mutants([mutant("Q2", kind="quint", expect={"equivalent": "x"})], tools,
                                        o={"app": "b", "sameness": sameness})
            self.assertEqual(("survived", True), (result["status"], result["ok"]), result["message"])
            seen[method] = [group for group, m in tools.links if m]
        self.assertEqual(["quint_verify", "S1", "S2", "S3", "local"], seen["local"])
        self.assertEqual(seen["local"], seen["reachable"])

    def test_each_link_must_pass_on_the_unmutated_tree_first(self):
        """The control violates the invariant by design, so quint_control has no baseline."""
        tools = Fake()
        self.run_mutants([mutant("E1"), mutant("E2"), mutant("N2", kind="conjunct", expect={"killed_by": "quint_control"}),
                          mutant("Q1", kind="quint", expect={"killed_by": "quint_verify"})], tools)
        self.assertEqual(["conformance", "quint_verify"], [g for g, m in tools.links if m is None])
        [result] = self.run_mutants([mutant("E1")], Fake(baseline={"VC_T"}))
        self.assertEqual(("error", False), (result["status"], result["ok"]))
        self.assertIn("conformance refutes the unmutated tree", result["message"])

    def test_a_lean_mutant_that_changes_only_a_proof_is_an_error(self):
        [result] = self.run_mutants([mutant("L1", kind="lean", target=LEAN, anchor="omega", replacement="simp",
                                            expect={"killed_by": "kernel"})], Fake())
        self.assertEqual(("error", False), (result["status"], result["ok"]))
        self.assertIn("changes only proofs", result["message"])

    def test_mutants_run_in_a_worktree_restored_after_each(self):
        seen = []
        tools = Fake(kills=lambda group, text: seen.append(text) or set())
        before = (self.repo / CODE).read_bytes()
        results = self.run_mutants([mutant("E1", anchor=":rule_one", replacement=":one"),
                                    mutant("E2", anchor=":rule_two", replacement=":two")], tools)
        self.assertEqual([("E1", "survived", False), ("E2", "survived", False)], outcome(results))
        self.assertEqual(["  def one, do: :one\n  def two, do: :rule_two\n",
                          "  def one, do: :rule_one\n  def two, do: :two\n"],
                         [t.split("do\n", 1)[1].rsplit("end", 1)[0] for t in seen])
        self.assertEqual(before, (self.repo / CODE).read_bytes())
        self.assertEqual("", self.git("status", "--porcelain"))
        self.assertEqual(1, len(self.git("worktree", "list").splitlines()))
        self.assertEqual([], list(self.scratch.iterdir()))

    def test_each_write_of_a_target_has_a_later_whole_second_mtime(self):
        """mix sees a source change by its size or by an mtime in a later whole second than at
        its last compile: a same-size mutant, or a restore, written in that second would be
        judged on the previous binary. Every build and link must see each file that changed
        since the last one with a later second."""
        seen = []

        class Clock(Fake):
            write = staticmethod(run.Tools.write)

            def observe(self, tree):
                seen.append({path: ((tree / path).read_text(), int((tree / path).stat().st_mtime))
                             for path in (CODE, CODE2)})

            def build(self, kind, ob, o, tree, target):
                self.observe(tree)
                return super().build(kind, ob, o, tree, target)

            def link(self, group, ob, o, tree, mutant):
                self.observe(tree)
                return super().link(group, ob, o, tree, mutant)

        self.run_mutants([mutant("E1", anchor=":rule_one", replacement=":rule_1ne"),
                          mutant("E2", anchor=":rule_one", replacement=":rule_0ne"),
                          mutant("E3", target=CODE2, anchor=":rule_three", replacement=":rule_thr3e"),
                          mutant("E4", anchor=":rule_two", replacement=":rule_tw0")], Clock())
        changes = [(path, before[path][1], after[path][1]) for before, after in zip(seen, seen[1:])
                   for path in (CODE, CODE2) if before[path][0] != after[path][0]]
        self.assertEqual(6, len(changes), seen)
        self.assertEqual([], [c for c in changes if c[2] <= c[1]], changes)

    def test_a_tree_a_build_leaves_dirty_stops_the_run(self):
        """A build or link that changes a tracked file would have every later mutant judged on a
        tree that is not HEAD's."""
        class Dirty(Fake):
            def build(self, kind, ob, o, tree, target):
                (tree / CODE2).write_text("changed by the build\n")
                return super().build(kind, ob, o, tree, target)

        with self.assertRaisesRegex(run.RunnerError, "the worktree is not clean after mutant E1"):
            self.run_mutants([mutant("E1"), mutant("E2", anchor="rule_two")], Dirty())
        self.assertEqual((1, []), (len(self.git("worktree", "list").splitlines()), list(self.scratch.iterdir())))

    def test_kinds_select_mutants(self):
        results = self.run_mutants([mutant("E1"), mutant("A1", kind="adapter")], Fake(), kinds={"adapter"})
        self.assertEqual(["A1"], [r["id"] for r in results])

    def test_lean_mutants_are_built_with_their_proofs_replaced_by_sorry(self):
        tools = Fake()
        self.run_mutants([mutant("L1", kind="lean", target=LEAN, anchor=":= n + 1", replacement=":= n + 2",
                                 expect={"killed_by": "kernel"})], tools)
        self.assertEqual([SORRIED.replace(":= n + 1", ":= n + 2")], tools.builds)

    def test_a_modified_checkout_is_refused(self):
        (self.repo / CODE).write_text("changed\n")
        with self.assertRaisesRegex(run.RunnerError, "uncommitted"):
            self.run_mutants([mutant("E1")], Fake())

    def test_code_and_adapter_mutants_build_against_a_copy_of_the_checkouts_deps(self):
        """deps/ is ignored, so a worktree has none: every `mix compile` there would fail."""
        seen = []

        class Deps(Fake):
            def build(self, kind, ob, o, tree, target):
                seen.append((tree / DEP).read_text())
                return super().build(kind, ob, o, tree, target)

        self.run_mutants([mutant("E1"), mutant("A1", kind="adapter", expect={"killed_by": "SEC"})], Deps())
        self.assertEqual(["defmodule Tiny do\nend\n"] * 2, seen)
        self.assertEqual(([], ""), (list(self.scratch.iterdir()), self.git("status", "--porcelain")))
        shutil.rmtree(self.repo / "deps")
        with self.assertRaisesRegex(run.RunnerError, "mix deps.get"):
            self.run_mutants([mutant("A1", kind="adapter")], Fake())
        quint = mutant("Q1", kind="quint", expect={"equivalent": "x"})
        self.assertEqual("survived", self.run_mutants([quint], Fake())[0]["status"])

    def test_a_mutant_of_any_kind_the_conformance_test_judges_runs_against_a_copy_of_the_checkouts_deps(self):
        """The conformance test is `mix test` in the worktree, whatever the mutant's kind (run.py toolchains)."""
        seen = []

        class Deps(Fake):
            def link(self, group, ob, o, tree, mutant):
                seen.append((group, mutant, (tree / DEP).is_file()))
                return super().link(group, ob, o, tree, mutant)

        lean = mutant("L1", kind="lean", target=LEAN, anchor=":= n + 1", replacement=":= n + 2",
                      expect={"killed_by": "VC_T"})
        self.run_mutants([lean], Deps())
        self.assertEqual([("conformance", None, True), ("conformance", "L1", True)], seen)
        shutil.rmtree(self.repo / "deps")
        with self.assertRaisesRegex(run.RunnerError, "mix deps.get"):
            self.run_mutants([lean], Fake())


class ToolsTest(unittest.TestCase):
    def test_mix_runs_in_the_worktree_app_with_the_worktrees_own_deps_and_build(self):
        """An inherited MIX_BUILD_PATH, MIX_BUILD_ROOT or MIX_DEPS_PATH would point the build at
        the checkout's deps or _build, or at neither."""
        calls, tree = [], Path("/w/tree")
        tools = run.Tools(60)
        tools.sh = lambda cmd, cwd, env=None: calls.append((cmd, cwd, env)) or (0, "")
        inherited = {"MIX_BUILD_PATH": "/x/_build/test", "MIX_BUILD_ROOT": "/x/_build", "MIX_DEPS_PATH": "/x/deps"}
        with mock.patch.dict(os.environ, inherited):
            self.assertIsNone(tools.build("code", "b.full", {"app": "b"}, tree, CODE))
            self.assertEqual(set(), tools.link("conformance", "b.full", {"app": "b", "conformance": {
                "test": "apps/b/test/formal/b_test.exs"}}, tree, "E1"))
        self.assertEqual([(["mix", "compile"], tree / "apps/b"),
                          (["mix", "test", "test/formal/b_test.exs"], tree / "apps/b")],
                         [(cmd, cwd) for cmd, cwd, _ in calls])
        for _, _, env in calls:
            self.assertEqual(("test", set()), (env["MIX_ENV"], set(inherited) & set(env)))

    def test_the_sameness_links_build_the_worktrees_own_formal_vectors(self):
        """check.sh takes an inherited FORMAL_VECTORS binary instead of building the tree's:
        a Lean mutant would be judged by the checkout's unmutated exe."""
        calls, tree = [], Path("/w/tree")
        tools = run.Tools(60)
        tools.sh = lambda cmd, cwd, env=None: calls.append((cmd, cwd, env)) or (0, "")
        with mock.patch.dict(os.environ, {"FORMAL_VECTORS": "/x/formal_vectors", "QUINT": "/q/quint"}):
            for link in run.SAMENESS:
                self.assertEqual(set(), tools.link(link, "b.full", {"app": "b"}, tree, "L1"))
        self.assertEqual([(["bash", "formal/sameness/check.sh", "--only", link, "b.full"], tree)
                          for link in run.SAMENESS], [(cmd, cwd) for cmd, cwd, _ in calls])
        for _, _, env in calls:
            self.assertEqual(("/q/quint", False), (env.get("QUINT"), "FORMAL_VECTORS" in env))

    def test_the_quint_and_lean_command_lines(self):
        """quint_verify checks the main module and quint_control the control, each under Apalache
        within witness_max_steps (§1.9 N1, N2), not the verify depth max_steps; the kernel link
        builds the check module."""
        calls, tree = [], Path("/w/tree")
        q = {"file": "formal/quint/b.qnt", "main": "b", "control": "b_control", "invariant": "obligation",
             "max_steps": 3, "witness_max_steps": 7}
        o = {"app": "b", "quint": q, "conformance": {"kernel_check": {"module": "BizKitBCheck", "theorem": "B.holds"}}}
        with mock.patch.dict(os.environ, {"QUINT": "/q/quint"}):
            tools = run.Tools(60)
        tools.sh = lambda cmd, cwd, env=None: calls.append((cmd, cwd)) or (0, "[ok] No violation found (1s).\n")
        for group in ("quint_verify", "quint_control", "kernel"):
            self.assertEqual(set(), tools.link(group, "b.full", o, tree, "N1"))
        self.assertIsNone(tools.build("lean", "b.full", o, tree, "formal/lean/BizKitB.lean"))
        self.assertIsNone(tools.build("quint", "b.full", o, tree, "formal/quint/b.qnt"))
        verify = ["/q/quint", "verify", "--invariant=obligation", "--max-steps=7", "/w/tree/formal/quint/b.qnt"]
        self.assertEqual([(verify[:2] + ["--main=b"] + verify[2:], Path("/w/work")),
                          (verify[:2] + ["--main=b_control"] + verify[2:], Path("/w/work")),
                          (["lake", "build", "BizKitBCheck"], tree / "formal/lean"),
                          (["lake", "build", "BizKitB"], tree / "formal/lean"),
                          (["/q/quint", "typecheck", "/w/tree/formal/quint/b.qnt"], Path("/w/work"))], calls)


    def test_the_kernel_link_reads_the_obligations_theorem_in_the_trees_check_module(self):
        """A failed build is judged against the module's source in the worktree, the mutant's."""
        refuted = "error: BizKitKeyFenceCheck.lean:12:2: Tactic `decide` proved that the proposition\n  p\nis false\n"
        with TemporaryDirectory() as tmp:
            tree = Path(tmp)
            (tree / "formal/lean").mkdir(parents=True)
            (tree / "formal/lean/BizKitKeyFenceCheck.lean").write_text(CHECK_TEXT)
            tools = run.Tools(60)
            tools.sh = lambda cmd, cwd, env=None: (1, refuted)
            outcome = {theorem: tools.link("kernel", "b.full", {"app": "b", "conformance": {"kernel_check": {
                "module": "BizKitKeyFenceCheck", "theorem": f"BizKitKeyFence.Conformance.{theorem}"}}}, tree, "L1")
                for theorem in ("coop_vectors_hold", "restaurant_vectors_hold")}
        self.assertEqual({"coop_vectors_hold": set(), "restaurant_vectors_hold": {"kernel"}}, outcome)

    def test_mutants_need_the_toolchains_of_their_builds_and_of_the_links_that_judge_them(self):
        """What the CI mutation job installs for a shard: each mutant's build, and the link its
        expectation names or, if it names none, every link of its kind."""
        cases = [([mutant("E1"), mutant("A1", kind="adapter", expect={"killed_by": "SEC"})], {"beam"}),
                 ([mutant("L1", kind="lean", expect={"killed_by": "kernel"})], {"lean"}),
                 ([mutant("N1", kind="conjunct", expect={"killed_by": "quint_verify"}, guard=0),
                   mutant("N2", kind="conjunct", expect={"equivalent": "redundant invariant conjunct"})], {"quint"}),
                 ([mutant("Q1", kind="quint", expect={"killed_by": "local"})], {"lean", "quint"}),
                 ([mutant("Q2", kind="quint", expect={"equivalent": "x"})], {"lean", "quint"}),
                 ([mutant("L2", kind="lean", expect={"model_gap": "x"})], {"lean", "quint"}),
                 ([mutant("L3", kind="lean", expect={"killed_by": "VC_T"})], {"beam", "lean"}),
                 ([mutant("E2", expect={"killed_by": "S1"})], {"beam", "lean", "quint"}), ([], set())]
        for mutants, toolchains in cases:
            with self.subTest(mutants=[m["id"] for m in mutants]):
                self.assertEqual(toolchains, run.toolchains(mutants))

    def test_each_build_and_link_runs_on_its_listed_toolchain(self):
        """mix for code and adapter builds and the conformance test, lake for Lean builds and the
        kernel check, quint for Quint builds and quint verify; the sameness links' check.sh builds
        formal_vectors with lake and runs quint."""
        calls, tree, programs = [], Path("/w/tree"), {"mix": "beam", "lake": "lean", "/q/quint": "quint"}
        q = {"file": "formal/quint/b.qnt", "main": "b", "control": "b_control", "invariant": "obligation", "max_steps": 3}
        o = {"app": "b", "quint": q, "conformance": {"test": "apps/b/test/formal/b_test.exs",
                                                     "kernel_check": {"module": "BizKitBCheck", "theorem": "B.holds"}}}
        with mock.patch.dict(os.environ, {"QUINT": "/q/quint"}):
            tools = run.Tools(60)
        tools.sh = lambda cmd, cwd, env=None: calls.append(cmd[0]) or (0, "[ok] No violation found (1s).\n")
        for kind, toolchain in run.BUILD_TOOLCHAIN.items():
            self.assertIsNone(tools.build(kind, "b.full", o, tree, "formal/lean/BizKitB.lean"))
            self.assertEqual((kind, toolchain), (kind, programs[calls.pop()]))
        for link in ("conformance", "kernel", "quint_verify", "quint_control"):
            self.assertEqual(set(), tools.link(link, "b.full", o, tree, "M1"))
            self.assertEqual((link, {programs[calls.pop()]}), (link, run.LINK_TOOLCHAINS[link]))
        check = (ROOT / "formal/sameness/check.sh").read_text(encoding="utf-8")
        self.assertIn("lake build formal_vectors", check)
        self.assertIn('"$QUINT" run --backend=rust', check)
        self.assertEqual({link: {"lean", "quint"} for link in run.SAMENESS},
                         {link: run.LINK_TOOLCHAINS[link] for link in run.SAMENESS})
        self.assertEqual(set(run.GROUP.values()), set(run.LINK_TOOLCHAINS))
        self.assertEqual(set(run.TOOLCHAINS), set(programs.values()))


MIX_REQUIRED = os.environ.get("BIZKIT_REQUIRE_MIX") == "1"


@unittest.skipUnless(shutil.which("mix") or MIX_REQUIRED,
                     "no mix on PATH; lean-obligations runs this with BIZKIT_REQUIRE_MIX=1")
class MixTest(unittest.TestCase):
    """Code mutants through the real `mix compile` and `mix test`, on an umbrella-shaped app
    whose dependency the checkout holds in its ignored deps/, as biz-kit's apps do."""

    def setUp(self):
        self.tmp = TemporaryDirectory()
        tmp = Path(self.tmp.name)
        self.repo, self.scratch, tiny = tmp / "repo", tmp / "scratch", tmp / "tiny"
        self.scratch.mkdir()
        files = {
            tiny / "mix.exs": 'defmodule Tiny.MixProject do\n  use Mix.Project\n'
                              '  def project, do: [app: :tiny, version: "0.1.0"]\nend\n',
            tiny / "lib/tiny.ex": "defmodule Tiny do\n  def one, do: 1\nend\n",
            self.repo / ".gitignore": "/deps/\n/_build/\n",
            self.repo / "apps/b/mix.exs": 'defmodule B.MixProject do\n  use Mix.Project\n\n  def project do\n'
                                          '    [app: :b, version: "0.1.0", build_path: "../../_build", '
                                          'deps_path: "../../deps",\n     lockfile: "../../mix.lock", '
                                          f'deps: [{{:tiny, git: "{tiny}"}}]]\n  end\nend\n',
            self.repo / "apps/b/lib/b.ex": "defmodule B do\n  def value, do: Tiny.one()\nend\n",
            self.repo / "apps/b/test/test_helper.exs": "ExUnit.start()\n",
            self.repo / "apps/b/test/formal/b_test.exs":
                'defmodule BTest do\n  use ExUnit.Case\n\n  test "vector v0" do\n'
                '    if B.value() != 1, do: flunk("[VC_T] vector v0 step 1 (value): #{B.value()}")\n  end\nend\n',
        }
        for path, text in files.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        for repo in (tiny, self.repo):
            if repo == self.repo:
                self.sh(["mix", "deps.get"], repo / "apps/b")
            self.sh(["git", "init", "-q"], repo)
            self.sh(["git", "add", "."], repo)
            self.sh(["git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "fixture"], repo)

    def tearDown(self):
        self.tmp.cleanup()

    def sh(self, cmd, cwd):
        subprocess.run(cmd, cwd=cwd, check=True, capture_output=True, text=True)

    def test_a_code_mutant_is_built_and_judged_by_the_real_toolchain(self):
        mutants = [mutant("E1", target="apps/b/lib/b.ex", anchor="Tiny.one()", replacement="Tiny.one() + 1"),
                   mutant("E2", target="apps/b/lib/b.ex", anchor="Tiny.one()", replacement="Tiny.one() * 1",
                          expect={"equivalent": "times one"}),
                   mutant("E3", target="apps/b/lib/b.ex", anchor="Tiny.one()", replacement="Tiny.one(")]
        o = {"app": "b", "conformance": {"test": "apps/b/test/formal/b_test.exs"}}
        results = run.run_mutants(self.repo, "b.full", o, {"obligation": "b.full", "guards": [], "mutants": mutants},
                                  run.Tools(600), scratch=self.scratch)
        self.assertEqual([("E1", "killed", True), ("E2", "survived", True), ("E3", "error", False)], outcome(results),
                         [r["message"] for r in results])
        self.assertEqual(["VC_T"], results[0]["by"])
        self.assertIn("does not compile", results[2]["message"])

    def test_a_same_size_mutant_written_in_the_second_of_the_last_build_is_rebuilt(self):
        """E1's link answers at once and E1 starts just after a second boundary, so E1's write,
        build and restore and E2's write, all of one size, fall in one second: mix must still
        judge E2 on its own code, not on E1's binary."""
        class Fast(run.Tools):
            def link(self, group, ob, o, tree, mutant):
                if mutant == "E1":
                    return {"VC_T"}
                out = super().link(group, ob, o, tree, mutant)
                if mutant is None:
                    time.sleep(1.02 - time.time() % 1)
                return out

        mutants = [mutant("E1", target="apps/b/lib/b.ex", anchor="Tiny.one()", replacement="Tiny.one() + 1"),
                   mutant("E2", target="apps/b/lib/b.ex", anchor="Tiny.one()", replacement="Tiny.one() * 1",
                          expect={"equivalent": "times one"})]
        o = {"app": "b", "conformance": {"test": "apps/b/test/formal/b_test.exs"}}
        results = run.run_mutants(self.repo, "b.full", o, {"obligation": "b.full", "guards": [], "mutants": mutants},
                                  Fast(600), scratch=self.scratch)
        self.assertEqual([("E1", "killed", True), ("E2", "survived", True)], outcome(results),
                         [r["message"] for r in results])


class SorryTest(unittest.TestCase):
    def test_theorem_lemma_and_example_bodies_become_sorry_and_checks_go(self):
        self.assertEqual(SORRIED, run.sorry_proofs(LEAN_TEXT))

    def test_where_proofs_and_lets_in_statements(self):
        """Both forms occur in formal/lean (BizKitSetModel.family_supports, BizKitScf)."""
        text = ("theorem built (n : Nat) : P n where\n  left := rfl\n  right x := by simp\n\n"
                "theorem stated :\n    let x := 1\n    have h : x = 1 := rfl\n    x + 1 = 2 := by decide\n\n"
                "def wherever : Nat := 1\n")
        self.assertEqual("theorem built (n : Nat) : P n := sorry\n\n"
                         "theorem stated :\n    let x := 1\n    have h : x = 1 := rfl\n    x + 1 = 2 := sorry\n\n"
                         "def wherever : Nat := 1\n", run.sorry_proofs(text))

    def test_definitions_and_comments_are_kept(self):
        text = "/-- `theorem` in a doc. -/\ndef f : Nat := 1 -- theorem t : True := trivial\n"
        self.assertEqual(text, run.sorry_proofs(text))


class OutputTest(unittest.TestCase):
    def test_the_conformance_link_reads_the_drivers_tags(self):
        out = ("  1) test vector v3 (KeyFenceVectorsTest)\n     [VC_T] vector v3 step 2 (declare a k1): ...\n"
               "  2) test vector v9\n     [ST] vector v9 step 0 (genesis): ...\n")
        self.assertEqual({"VC_T", "ST"}, run.conformance_refutes(1, out))
        self.assertEqual(set(), run.conformance_refutes(0, "12 tests, 0 failures\n"))
        with self.assertRaisesRegex(run.LinkError, "CompileError"):
            run.conformance_refutes(1, "** (CompileError) test/formal/x_test.exs:3: undefined function\n")

    def test_the_kernel_link_counts_only_a_refutation_in_the_check_module(self):
        """`lake build <module>` also builds the module's imports, whose proofs are not sorried:
        their refutations, and any other error, are no evidence about the vectors (§1.9)."""
        def refutation(file, prop="checkAll coopSpec coopVectors = true", line=5):
            return f"error: {file}:{line}:2: Tactic `decide` proved that the proposition\n  {prop}\nis false\n"
        done = "Some required targets logged failures:\n- BizKitKeyFenceCheck\nerror: build failed\n"
        coop = ("BizKitKeyFenceCheck", "BizKitKeyFence.Conformance.coop_vectors_hold", CHECK_TEXT)
        for out in (refutation("BizKitKeyFenceCheck.lean") + done, refutation("././BizKitKeyFenceCheck.lean")):
            self.assertEqual({"kernel"}, run.kernel_refutes(*coop, 1, out))
        self.assertEqual({"kernel"}, run.kernel_refutes("Conformance.KeyFence", "BizKitKeyFence.Conformance.coop_vectors_hold",
                                                        CHECK_TEXT, 1, refutation("Conformance/KeyFence.lean")))
        self.assertEqual(set(), run.kernel_refutes(*coop, 0, "Build completed successfully.\n"))
        unknown = "error: BizKitKeyFenceCheck.lean:9:0: unknown identifier 'BizKitKeyFence.P.pstep'\n"
        check = refutation("BizKitKeyFenceCheck.lean")
        for name, out in {
            "an import's proof": refutation("././BizKitKeyFenceVectors.lean", "gen_covers_every_class") + done,
            "another module named alike": refutation("Old/BizKitKeyFenceCheck.lean"),
            "an elaboration error": unknown + done,
            "a refutation beside another error": check + unknown,
            "the decide marker without `is false`": check.replace("is false", "is stuck"),
            "`is false` without the decide marker": "error: BizKitKeyFenceCheck.lean:5:2: the proposition is false\n",
            "an unlocated refutation": check.replace("BizKitKeyFenceCheck.lean:5:2: ", ""),
        }.items():
            with self.subTest(name), self.assertRaises(run.LinkError):
                run.kernel_refutes(*coop, 1, out)

    def test_the_kernel_link_counts_only_a_refutation_of_the_obligations_own_theorem(self):
        """A check module may hold several obligations' theorems: refuting another's is not a
        kill of this one, which still holds; a theorem the module does not declare is an error."""
        def refutation(line):
            return f"error: BizKitKeyFenceCheck.lean:{line}:2: Tactic `decide` proved that the proposition\n  p\nis false\n"
        ns = "BizKitKeyFence.Conformance."
        kernel = lambda theorem, out: run.kernel_refutes("BizKitKeyFenceCheck", ns + theorem, CHECK_TEXT, 1, out)
        self.assertEqual({"kernel"}, kernel("coop_vectors_hold", refutation(5)))
        self.assertEqual(set(), kernel("restaurant_vectors_hold", refutation(5)))
        self.assertEqual({"kernel"}, kernel("restaurant_vectors_hold", refutation(12)))
        self.assertEqual(set(), kernel("coop_vectors_hold", refutation(12)))
        both = refutation(6) + refutation(11)
        self.assertEqual(({"kernel"}, {"kernel"}), (kernel("coop_vectors_hold", both), kernel("restaurant_vectors_hold", both)))
        self.assertEqual(set(), kernel("coop_vectors_hold", refutation(14)), "`_root_.` names no namespace")
        self.assertEqual({"kernel"}, run.kernel_refutes("BizKitKeyFenceCheck", "root_vectors_hold", CHECK_TEXT, 1,
                                                        refutation(14)))
        self.assertEqual({"kernel"}, kernel("later_vectors_hold", refutation(17)), "a section's `end` closes the section")
        for theorem in ("coop_vectors_hold", "BizKitKeyFence.coop_vectors_hold", "BizKitKeyFence.Conformance.coopParts"):
            with self.subTest(theorem), self.assertRaisesRegex(run.LinkError, f"declares no theorem {theorem}"):
                run.kernel_refutes("BizKitKeyFenceCheck", theorem, CHECK_TEXT, 1, refutation(5))
        with self.assertRaisesRegex(run.LinkError, "declares no theorem"):
            kernel("not_a_declaration", refutation(5))

    def test_quint_verify_counts_only_a_violation(self):
        self.assertEqual({"quint_verify"}, run.verify_refutes("quint_verify", 1, "[violation] Found an issue (5s).\n"))
        self.assertEqual(set(), run.verify_refutes("quint_verify", 0, "[ok] No violation found (3s).\n"))
        for status, out in ((1, "error: [QNT404] Name 'x' not found\n"), (0, "[violation] Found an issue (5s).\n"),
                            (1, "[ok] No violation found (3s).\n")):
            with self.subTest(out), self.assertRaises(run.LinkError):
                run.verify_refutes("quint_control", status, out)

    def test_the_sameness_driver_exit_status(self):
        self.assertEqual({"S2"}, run.driver_refutes("S2", 1, "FAIL S2: ...\n"))
        self.assertEqual({"local"}, run.driver_refutes("local", 1, "FAIL local: quint-local_000.qnt: 1 of 9 failed\n"))
        self.assertEqual(set(), run.driver_refutes("S2", 0, ""))
        for status, out in ((1, "no FAIL line\n"), (2, "FAIL S2: tool\n"), (1, "FAIL S2x: other link\n")):
            with self.subTest(status), self.assertRaises(run.LinkError):
                run.driver_refutes("S2", status, out)

    def test_a_mutant_that_leaves_the_shape_grammar_is_no_local_kill(self):
        """shape.py's rejection runs no family: it says the method no longer applies, not that
        the family tells the mutant apart."""
        with self.assertRaisesRegex(run.LinkError, "shape grammar"):
            run.driver_refutes("local", 1, "FAIL local-shape: shape.py rejects key_fence_spec (2 rejections)\n")


class CliTest(Fixture):
    def cli(self, *args):
        return subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "--root", str(self.repo), *args],
                              capture_output=True, text=True)

    def setUp(self):
        super().setUp()
        (self.repo / "formal").mkdir(exist_ok=True)
        shutil.copy(ROOT / "formal/registry.json", self.repo / "formal/registry.json")
        self.git("add", ".")
        self.git("commit", "-q", "-m", "registry")

    def test_an_obligation_needs_a_registry_entry_and_a_valid_mutant_file(self):
        unknown = self.cli("--obligations", "b.nothing")
        self.assertEqual(2, unknown.returncode)
        self.assertIn("b.nothing is not in formal/registry.json", unknown.stderr)
        missing = self.cli("--obligations", "coop_substrate.key_fence")
        self.assertEqual(2, missing.returncode)
        self.assertIn("formal/mutants/coop_substrate.key_fence.json", missing.stderr)
        (self.repo / "formal/mutants").mkdir()
        (self.repo / "formal/mutants/coop_substrate.key_fence.json").write_text(json.dumps(
            {"obligation": "coop_substrate.key_fence", "guards": [], "mutants": [mutant("E1", kind="bogus")]}))
        self.git("add", ".")
        self.git("commit", "-q", "-m", "mutants")
        invalid = self.cli("--obligations", "coop_substrate.key_fence")
        self.assertEqual(2, invalid.returncode)
        self.assertIn("kind", invalid.stderr)
        (self.repo / "formal/mutants/coop_substrate.key_fence.json").write_text(json.dumps(
            {"obligation": "restaurant_core.key_fence", "guards": [], "mutants": [mutant("E1")]}))
        other = self.cli("--obligations", "coop_substrate.key_fence", "--kinds", "conjunct")
        self.assertEqual(2, other.returncode)
        self.assertIn("formal/mutants/coop_substrate.key_fence.json is for restaurant_core.key_fence", other.stderr)

    def test_a_mutant_that_ends_in_a_runner_error_exits_2(self):
        """An error establishes nothing about its mutant: it is no mismatch (exit 1)."""
        (self.repo / "formal/mutants").mkdir()
        (self.repo / "formal/mutants/coop_substrate.key_fence.json").write_text(json.dumps(
            {"obligation": "coop_substrate.key_fence", "guards": [],
             "mutants": [mutant("Q1", kind="quint", anchor="no such text", expect={"killed_by": "quint_verify"})]}))
        self.git("add", ".")
        self.git("commit", "-q", "-m", "mutants")
        errored = self.cli("--obligations", "coop_substrate.key_fence")
        self.assertEqual(2, errored.returncode, errored.stdout + errored.stderr)
        self.assertIn("MISMATCH coop_substrate.key_fence Q1 quint expect killed_by quint_verify: error", errored.stdout)

    def test_the_exit_status_ranks_errors_over_mismatches(self):
        ok, mismatch, error = ({"status": s, "ok": s == "killed"} for s in ("killed", "survived", "error"))
        self.assertEqual([0, 1, 2, 2, 0], [run.exit_status(rs) for rs in
                                           ([ok], [ok, mismatch], [ok, error], [mismatch, error], [])])


if __name__ == "__main__":
    unittest.main()

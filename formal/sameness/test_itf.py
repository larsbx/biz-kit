"""The ITF codec: Quint and Apalache traces as token histories, failing closed.

The fixtures are Quint 0.32.0's output for fixtures/tiny.qnt, written in fixtures/ by

    python3 -I probe_module.py ./tiny tiny_spec GUARDED guarded obligation pairWitness > probe.qnt
    quint run --backend=rust --main=probe_guarded --init=probeInit --step=probeStep --mbt \\
      --seed=7 --max-samples=1 --n-traces=1 --max-steps=2 --out-itf=mbt_rust.itf.json probe.qnt
    quint verify --main=tiny --invariant=pairWitness --max-steps=3 --out-itf=apalache.itf.json tiny.qnt
"""
import json
import subprocess
import sys
import unittest
from copy import deepcopy
from pathlib import Path

import itf

FIXTURES = Path(__file__).with_name("fixtures")
SCRIPT = Path(__file__).with_name("itf.py")


def fixture(name):
    return json.loads((FIXTURES / f"{name}.itf.json").read_text())


def lines(doc, name="t", mode="guarded"):
    return itf.histories([(name, mode, json.dumps(doc))]).splitlines()


def doc(*states, names=None, **meta):
    """An ITF document whose vars are the keys of its states (or `names`)."""
    names = names or sorted({k for s in states for k in s})
    return {"#meta": {"format": "ITF", **meta}, "vars": names,
            "states": [{"#meta": {"index": i}, **s} for i, s in enumerate(states)]}


class FixtureTest(unittest.TestCase):
    def test_a_quint_run_with_mbt_and_probes(self):
        self.assertEqual([
            "# biz-kit.histories.v1",
            "trace mbt_rust guarded",
            "init",
            "probe obligation=true pairWitness=true",
            "step probeStep c=a t=t1",
            "state grants chapter=a n=0 tenant=t1",
            "state last _1=a _2=Once _2.Once=t1",
            "state pairs _1=a _2=0",
            "probe obligation=true pairWitness=true",
            "step probeStep c=b t=t1",
            "state grants chapter=a n=0 tenant=t1",
            "state grants chapter=b n=1 tenant=t1",
            "state last _1=a _2=Once _2.Once=t1",
            "state last _1=b _2=Once _2.Once=t1",
            "state pairs _1=a _2=0",
            "state pairs _1=b _2=1",
            "end"], lines(fixture("mbt_rust"), "mbt_rust"))

    def test_an_apalache_counterexample_has_no_actions_to_trust(self):
        self.assertEqual([
            "# biz-kit.histories.v1",
            "trace apalache guarded",
            "init",
            "step ?",
            "state grants chapter=a n=0 tenant=t1",
            "state last _1=a _2=Once _2.Once=t1",
            "state pairs _1=a _2=0",
            "step ?",
            "state grants chapter=a n=0 tenant=t1",
            'state grants chapter=b n=1 tenant=""',
            "state last _1=a _2=Once _2.Once=t1",
            'state last _1=b _2=Once _2.Once=""',
            "state pairs _1=a _2=0",
            "state pairs _1=b _2=1",
            "end"], lines(fixture("apalache"), "apalache"))

    def test_the_rust_backends_duplicated_vars_are_deduplicated(self):
        rust = fixture("mbt_rust")
        self.assertGreater(len(rust["vars"]), len(set(rust["vars"])))
        once = {**rust, "vars": sorted(set(rust["vars"]))}
        self.assertEqual(lines(once), lines(rust))

    def test_an_overflowed_violation_status_is_ignored(self):
        """Quint reports `violation` when i64 arithmetic overflows (U2): the codec never reads
        `status`; the replay re-evaluates every predicate."""
        overflowed = deepcopy(fixture("mbt_rust"))
        overflowed["#meta"]["status"] = "violation"
        self.assertEqual(lines(fixture("mbt_rust")), lines(overflowed))

    def test_the_command_line_reads_guarded_then_control_files_each_in_name_order(self):
        """One history file holds the walks of both modes (S2 replays them in one call), each
        trace naming its own mode."""
        mbt, apalache = str(FIXTURES / "mbt_rust.itf.json"), str(FIXTURES / "apalache.itf.json")
        result = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "--control", mbt, apalache,
                                 "--guarded", apalache], capture_output=True, text=True)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(["# biz-kit.histories.v1"], [l for l in result.stdout.splitlines() if l.startswith("#")])
        self.assertEqual(["trace apalache guarded", "trace apalache control", "trace mbt_rust control"],
                         [line for line in result.stdout.splitlines() if line.startswith("trace ")])
        for args in ((), (mbt,), ("--both", mbt)):
            with self.subTest(args):
                usage = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), *args], capture_output=True, text=True)
                self.assertEqual((2, ""), (usage.returncode, usage.stdout))


class ValueTest(unittest.TestCase):
    def test_bigint_set_tup_map_and_sum_types(self):
        state = {"m::spec::n": {"#bigint": "-123456789012345678901234567890"}, "m::spec::flag": False,
                 "m::spec::xs": {"#set": [{"#tup": ["k", {"#bigint": "2"}, True]}, {"#tup": ["j", 7, False]}]},
                 "m::spec::owner": {"#map": [[{"#tup": ["a", "k1"]}, {"chapter": "a", "slot": {"tag": "None",
                                                                                              "value": {"#tup": []}}}]]},
                 "m::spec::seen": [{"tag": "Some", "value": {"key": "k1"}}, {"tag": "None", "value": {"#tup": []}}]}
        self.assertEqual([
            "init",
            "state flag false",
            "state n -123456789012345678901234567890",
            "state owner _1._1=a _1._2=k1 _2.chapter=a _2.slot=None",
            "state seen _1=0 _2=Some _2.Some.key=k1",
            "state seen _1=1 _2=None",
            "state xs _1=j _2=7 _3=false",
            "state xs _1=k _2=2 _3=true",
            "end"], lines(doc(state))[2:])

    def test_nondet_picks_name_the_action_instance(self):
        picks = {"c": {"tag": "Some", "value": "a"}, "p": {"tag": "Some", "value": {"#tup": ["core", "role"]}},
                 "s": {"tag": "None", "value": {"#tup": []}}}
        trace = doc({"mbt::actionTaken": "init", "mbt::nondetPicks": {}, "x": {"#set": []}},
                    {"mbt::actionTaken": "bind", "mbt::nondetPicks": picks, "x": {"#set": ["k1"]}})
        self.assertEqual(["init", "step bind c=a p._1=core p._2=role", "state x k1", "end"], lines(trace)[2:])

    def test_namespaces_are_stripped(self):
        self.assertEqual("state x 1", lines(doc({"a::b::x": 1}))[3])


class FailClosedTest(unittest.TestCase):
    def assertRefused(self, document, message):
        text = document if isinstance(document, str) else json.dumps(document)
        with self.assertRaisesRegex(itf.ItfError, message):
            itf.histories([("t", "guarded", text)])

    def test_values_the_tokens_cannot_carry(self):
        cases = [("#unserializable", {"#unserializable": "Nat"}), ("float", 1.5), ("token", "a b"),
                 ("token", "a=b"), ("nested collection", {"#set": [{"#set": [1]}]}),
                 ("unknown value", {"#weird": 1})]
        for message, value in cases:
            with self.subTest(message):
                self.assertRefused(doc({"x": value}), message)

    def test_traces_whose_shape_is_not_itf(self):
        good = {"x": 1}
        cases = {
            "vars": doc({"x": 1, "y": 2}, names=["x"]),
            "index": {**doc(good, good), "states": [{"#meta": {"index": 1}, **good}, {"#meta": {"index": 0}, **good}]},
            "both mbt": doc({"mbt::actionTaken": "init", "x": 1}),
            "params": {**doc(good), "params": ["N"]},
            "same name": doc({"a::x": 1, "b::x": 2}),
            "pick": doc({"mbt::actionTaken": "init", "mbt::nondetPicks": {"c": "a"}, "x": 1}),
            "empty": doc(),
        }
        for message, document in cases.items():
            with self.subTest(message):
                self.assertRefused(document, message)

    def test_a_key_given_twice_with_two_values(self):
        self.assertRefused('{"vars": ["x"], "states": [{"#meta": {"index": 0}, "x": 1, "x": 2}]}', "twice")
        same = '{"vars": ["x"], "states": [{"#meta": {"index": 0}, "x": 1, "x": 1}]}'
        self.assertEqual(["init", "state x 1", "end"], itf.histories([("t", "control", same)]).splitlines()[2:])

    def test_probes_must_come_from_the_probe_module(self):
        probe = {"#map": [["obligation", True]]}
        self.assertRefused(doc({"probe": probe, "x": 1}), "probe")
        self.assertRefused(doc({"probe": {"#map": []}, "x": 1}, {"probe": {"#map": [["obligation", 1]]}, "x": 1}),
                           "probe")
        self.assertRefused(doc({"probe": {"#map": []}, "x": 1}, {"probe": {"#map": []}, "x": 1}),
                           "the probe of state 1 is empty")

    def test_the_command_line_reports_a_refusal(self):
        result = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "--guarded", str(FIXTURES / "tiny.qnt")],
                                capture_output=True, text=True)
        self.assertEqual((2, ""), (result.returncode, result.stdout))
        self.assertIn("tiny.qnt", result.stderr)


if __name__ == "__main__":
    unittest.main()

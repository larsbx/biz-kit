"""The S2 probe module: the spec's own step, recording Quint's value of each predicate."""
import subprocess
import sys
import unittest
from pathlib import Path

import probe_module

FIXTURES = Path(__file__).with_name("fixtures")
SCRIPT = Path(__file__).with_name("probe_module.py")


class ProbeModuleTest(unittest.TestCase):
    def test_the_module_wraps_init_and_step_and_records_every_predicate(self):
        text = probe_module.text("./tiny", "tiny_spec", "GUARDED", "guarded", ["obligation", "pairWitness"])
        self.assertEqual((FIXTURES / "probe.qnt").read_text(), text)
        self.assertIn('  import tiny_spec(GUARDED = true).* from "./tiny"\n', text)
        self.assertIn("  action probeInit = all { init, probe' = Map() }\n", text)
        self.assertIn("  action probeStep = all { step, probe' = Map(\"obligation\" -> obligation, "
                      "\"pairWitness\" -> pairWitness) }\n", text)

    def test_the_control_module_switches_the_guard_off(self):
        text = probe_module.text("../m", "m_spec", "FENCED", "control", ["safe"])
        self.assertIn("module probe_control {\n", text)
        self.assertIn('  import m_spec(FENCED = false).* from "../m"\n', text)

    def test_names_that_would_not_be_quint_are_refused(self):
        for args in (("./m", "m_spec", "GUARDED", "guarded", []),
                     ("./m", "m_spec", "GUARDED", "guarded", ["a", "a"]),
                     ("./m", "m_spec", "GUARDED", "guarded", ['x") }']),
                     ("./m", "m spec", "GUARDED", "guarded", ["a"]),
                     ("./m", "m_spec", "GUARDED", "fenced", ["a"]),
                     ('./m"', "m_spec", "GUARDED", "guarded", ["a"]),
                     ("./m", "m_spec", "GUARDED", "guarded", ["probe"])):
            with self.subTest(args), self.assertRaises(ValueError):
                probe_module.text(*args)

    def test_the_command_line_prints_the_module(self):
        result = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "./tiny", "tiny_spec", "GUARDED",
                                 "guarded", "obligation", "pairWitness"], capture_output=True, text=True)
        self.assertEqual((0, (FIXTURES / "probe.qnt").read_text()), (result.returncode, result.stdout))
        refused = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "./tiny", "tiny_spec", "GUARDED",
                                  "guarded"], capture_output=True, text=True)
        self.assertEqual((2, ""), (refused.returncode, refused.stdout))


if __name__ == "__main__":
    unittest.main()

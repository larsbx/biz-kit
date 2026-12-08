import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import subprocess
import proof_ci as ci


class ProofCI(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.modules = [f'BizKitTest{i}' for i in range(9)]
        self.vectors = sorted(ci.VECTOR_LIBS)  # libraries, no default targets
        self.exes = sorted(ci.EXE_ROOTS)  # lean_exe roots, no libraries
        for m in self.modules + self.vectors + self.exes:
            (self.root / (m + '.lean')).touch()
        for f in ['CheckCommercialSourceFence.lean', 'CheckDispatchSpatial.lean',
                  'CommercialLineageFixtures.lean', 'InventoryFixtures.lean', 'UIFieldFixtures.lean']:
            (self.root / f).touch()
        self.config(self.modules)

    def config(self, targets, libs=None, exes=None):
        (self.root / 'lakefile.toml').write_text('defaultTargets = ' + json.dumps(targets) + '\n' +
            ''.join(f'[[lean_lib]]\nname = "{m}"\n' for m in libs or self.modules + self.vectors) +
            ''.join(f'[[lean_exe]]\nname = "tool{i}"\n{root}' for i, root in enumerate(
                [f'root = "{r}"\n' for r in self.exes] if exes is None else exes)))

    def test_partition_complete(self):
        groups = ci.plan(self.root)
        self.assertEqual(sorted(m for group in groups for m in group), sorted(self.modules))
        self.assertTrue(all(0 < len(g) <= ci.MAX_MODULES for g in groups))

    def test_inventory_is_the_default_targets(self):
        # The vector libraries build outside `lake build`: no shard replays them.
        self.assertEqual(sorted(self.modules), ci.inventory(self.root))

    def test_libraries_are_the_default_targets_and_the_vector_libraries(self):
        # (default targets, libraries, sources removed): the vector libraries are exactly VECTOR_LIBS.
        cases = {'a vector library is a default target': (self.modules + self.vectors[:1], None, []),
                 'no vector library': (self.modules, self.modules, self.vectors),
                 'a vector library is missing': (self.modules, self.modules + self.vectors[1:], self.vectors[:1]),
                 'an unclassified library': (self.modules[:-1], None, [])}
        for case, (targets, libs, removed) in cases.items():
            with self.subTest(case=case):
                self.config(targets, libs)
                for m in removed:
                    (self.root / (m + '.lean')).unlink()
                try:
                    with self.assertRaises(ValueError): ci.plan(self.root)
                finally:  # a failing case leaves the next one its sources
                    for m in removed:
                        (self.root / (m + '.lean')).touch()

    def test_lean_exe_roots_are_classified(self):
        # A tool's root holds no proof: it is classified by name, and no other source may hide there.
        helper = min(ci.HELPERS).removesuffix('.lean')
        for case, exes in {'no lean_exe': [],
                           'a helper as the root': [f'root = "{helper}"\n'],
                           'a library as the root': [f'root = "{self.modules[0]}"\n'],
                           'one more tool': [f'root = "{self.exes[0]}"\n', f'root = "{helper}"\n'],
                           'a root twice': [f'root = "{self.exes[0]}"\n'] * 2}.items():
            with self.subTest(case=case):
                self.config(self.modules, exes=exes)
                with self.assertRaises(ValueError): ci.plan(self.root)
        # Lake's default root is the tool's name.
        self.config(self.modules, exes=[''])
        with self.assertRaises(ValueError): ci.plan(self.root)
        (self.root / 'lakefile.toml').write_text((self.root / 'lakefile.toml').read_text().replace(
            'name = "tool0"\n', f'name = "{self.exes[0]}"\n'))
        self.assertEqual(sorted(self.modules), ci.inventory(self.root))
        self.config(self.modules)
        (self.root / (self.exes[0] + '.lean')).unlink()
        with self.assertRaises(ValueError): ci.plan(self.root)

    def test_unregistered_module(self):
        (self.root / 'BizKitForgotten.lean').touch()
        with self.assertRaises(ValueError): ci.plan(self.root)

    def test_unclassified_module(self):
        (self.root / 'Other.lean').touch()
        with self.assertRaises(ValueError): ci.plan(self.root)

    def test_duplicate_target(self):
        self.config(self.modules + self.modules[:1])
        with self.assertRaises(ValueError): ci.plan(self.root)

    def test_missing_target(self):
        self.config(self.modules[:-1])
        with self.assertRaises(ValueError): ci.plan(self.root)

    def test_nested_module(self):
        (self.root / 'nested').mkdir()
        (self.root / 'nested/BizKitNew.lean').touch()
        with self.assertRaises(ValueError): ci.plan(self.root)

    def test_library_is_the_one_module_it_names(self):
        # A shard replays and audits the module a library names, and the vectors job checks a vector
        # library's; roots or globs would build other modules, a helper's among them, that neither checks.
        lakefile = (self.root / 'lakefile.toml').read_text()
        for lib in (self.modules[0], self.vectors[0]):
            for key, value in (('roots', f'["{lib}", "UIFieldFixtures"]'), ('globs', f'["{lib}.*"]')):
                with self.subTest(lib=lib, key=key):
                    (self.root / 'lakefile.toml').write_text(
                        lakefile.replace(f'name = "{lib}"\n', f'name = "{lib}"\n{key} = {value}\n'))
                    with self.assertRaisesRegex(ValueError, 'sets roots or globs'): ci.plan(self.root)

    def log_text(self, name, modules):
        if name == 'lean-version.log':
            return 'Lean (version 4.35.0, x86_64, commit abc, Release)\n'
        if name == 'lake-version.log':
            return 'Lake version 5.0.0-src+abc (Lean version 4.35.0)\n'
        if name in ('build.log', 'audit-build.log'):
            return 'Build completed successfully (5 jobs).\n'
        if name == 'dispatch-spatial.log':
            return 'Audited 490 compiled spatial declarations; all 27 executable checks passed\n'
        if name == 'inventory-fixtures.log':
            return 'Lean fixture equality: 24064 command outcomes\n'
        if name == 'lineage-fixtures.log':
            return ''
        for module in modules:
            if name == module + '-replay.log':
                return f'replaying {module} with --fresh\n'
            if name == module + '-axioms.log':
                return f"axiom-audit: audited 5 declaration(s) under '{module}'; all within the allowlist [propext, Classical.choice, Quot.sound].\n"
        raise AssertionError(name)

    def artifacts(self):
        out = self.root / 'artifacts'
        out.mkdir()
        groups = ci.plan(self.root)
        provenance = {'source_sha': 'abc', 'github_run_attempt': '1', 'lean_pin': 'leanprover/lean4:v4.35.0'}
        for i, modules in enumerate(groups):
            folder = out / ci.artifact_name(i, provenance)
            folder.mkdir()
            logs = {}
            for name in ci.expected_logs(modules, i == 0):
                path = folder / name
                path.write_text(self.log_text(name, modules))
                logs[name] = ci.digest(path)
            (folder / 'receipt.json').write_text(json.dumps(ci.receipt(provenance, i, groups, logs)))
        return out, provenance, groups

    def test_receipts_complete(self):
        ci.verify(*self.artifacts())

    def test_wrong_attempt(self):
        out, provenance, groups = self.artifacts()
        with self.assertRaises(ValueError): ci.verify(out, dict(provenance, github_run_attempt='2'), groups)

    def test_wrong_source(self):
        out, provenance, groups = self.artifacts()
        with self.assertRaises(ValueError): ci.verify(out, dict(provenance, source_sha='different'), groups)

    def test_missing_shard(self):
        out, p, g = self.artifacts()
        (out / 'lean-attempt-1-shard-0').rename(out / 'wrong')
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_tampered_log(self):
        out, p, g = self.artifacts()
        (out / 'lean-attempt-1-shard-0/build.log').write_text('changed')
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_missing_audit(self):
        out, p, g = self.artifacts()
        (out / 'lean-attempt-1-shard-0' / (g[0][0] + '-axioms.log')).unlink()
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_wrong_module_receipt(self):
        out, p, g = self.artifacts()
        path = out / 'lean-attempt-1-shard-0/receipt.json'
        data = json.loads(path.read_text())
        data['modules'] = g[1]
        path.write_text(json.dumps(data))
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_missing_fixture(self):
        out, p, g = self.artifacts()
        (out / 'lean-attempt-1-shard-0/lineage-fixtures.log').unlink()
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def rewrite_log(self, folder, name, contents):
        path = folder / name
        path.write_text(contents)
        receipt_path = folder / 'receipt.json'
        data = json.loads(receipt_path.read_text())
        data['logs'][name] = ci.digest(path)
        receipt_path.write_text(json.dumps(data))

    def test_rehashed_false_logs(self):
        out, p, g = self.artifacts()
        folder = out / ci.artifact_name(0, p)
        m = g[0][0]
        audit = m + '-axioms.log'
        replay = m + '-replay.log'
        controls = [(audit, self.log_text(audit, g[0]).replace('audited 5', 'audited 0')),
                    (audit, self.log_text(audit, g[0]).replace(m, 'WrongModule')),
                    (audit, self.log_text(audit, g[0]).replace('Quot.sound', 'sorryAx')),
                    (audit, self.log_text(audit, g[0]) * 2),
                    (replay, self.log_text(replay, g[0]).replace('--fresh', '--cached')),
                    ('lean-version.log', 'Lean (version 4.34.0, x86_64, commit abc, Release)\n'),
                    ('build.log', 'not built\n'),
                    ('inventory-fixtures.log', 'Lean fixture equality: 0 command outcomes\n')]
        for name, content in controls:
            with self.subTest(name=name, content=content):
                self.rewrite_log(folder, name, content)
                with self.assertRaises(ValueError): ci.verify(out, p, g)
                self.rewrite_log(folder, name, self.log_text(name, g[0]))
        ci.verify(out, p, g)

    def test_duplicate_receipt_key(self):
        out, p, g = self.artifacts()
        path = out / ci.artifact_name(0, p) / 'receipt.json'
        path.write_text(path.read_text().replace('{', '{"schema":"ignored",', 1))
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_symlink_log(self):
        out, p, g = self.artifacts()
        path = out / ci.artifact_name(0, p) / 'build.log'
        copy = self.root / 'external.log'
        path.rename(copy)
        path.symlink_to(copy)
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_failed_execution(self):
        def failing(args, **kwargs):
            raise subprocess.CalledProcessError(1, args)
        out = self.root / 'failed'
        with self.assertRaises(subprocess.CalledProcessError):
            ci.execute(self.modules, True, out, run=failing)
        self.assertFalse((out / 'receipt.json').exists())

    def test_audit_policy_and_fresh_commands(self):
        commands = []
        def mock(args, cwd=ci.ROOT, log=None):
            commands.append(args)
            if args[:2] == ['git', 'clone']:
                Path(args[-1]).mkdir()
            if log:
                log.write_text('mock result')
        out = self.root / 'successful'
        (self.root / 'lean-toolchain').write_text('mock')
        with patch.object(ci, 'ROOT', self.root), patch.object(ci.subprocess, 'check_output', return_value=ci.AUDIT_SHA):
            logs = ci.execute(self.modules, True, out, run=mock)
        self.assertEqual(set(logs), ci.expected_logs(self.modules, True))
        for module in self.modules:
            self.assertIn(['lake', 'env', 'leanchecker', '--fresh', '--verbose', module], commands)
            self.assertEqual(sum(c[-4:] == ['--root', module, '--allow', ci.ALLOW] for c in commands), 1)
        self.assertLess(commands.index(['lake', 'clean']), commands.index(['lake', 'build']))


if __name__ == '__main__':
    unittest.main()

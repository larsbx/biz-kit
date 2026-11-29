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
        for m in self.modules:
            (self.root / (m + '.lean')).touch()
        for f in ['CheckCommercialSourceFence.lean', 'CheckDispatchSpatial.lean',
                  'CommercialLineageFixtures.lean', 'InventoryFixtures.lean', 'UIFieldFixtures.lean']:
            (self.root / f).touch()
        self.config(self.modules)

    def config(self, targets):
        (self.root / 'lakefile.toml').write_text('defaultTargets = ' + json.dumps(targets) + '\n' +
            ''.join(f'[[lean_lib]]\nname = "{m}"\n' for m in self.modules))

    def test_partition_complete(self):
        groups = ci.plan(self.root)
        self.assertEqual(sorted(m for group in groups for m in group), sorted(self.modules))
        self.assertTrue(all(0 < len(g) <= ci.MAX_MODULES for g in groups))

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

    def artifacts(self):
        out = self.root / 'artifacts'
        out.mkdir()
        groups = ci.plan(self.root)
        provenance = {'source_sha': 'abc', 'github_run_attempt': '1'}
        for i, modules in enumerate(groups):
            folder = out / f'lean-shard-{i}'
            folder.mkdir()
            logs = {}
            for name in ci.expected_logs(modules, i == 0):
                path = folder / name
                path.write_text('mock execution: ' + name)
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
        (out / 'lean-shard-0').rename(out / 'wrong')
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_tampered_log(self):
        out, p, g = self.artifacts()
        (out / 'lean-shard-0/build.log').write_text('changed')
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_missing_audit(self):
        out, p, g = self.artifacts()
        (out / 'lean-shard-0' / (g[0][0] + '-axioms.log')).unlink()
        with self.assertRaises(FileNotFoundError): ci.verify(out, p, g)

    def test_wrong_module_receipt(self):
        out, p, g = self.artifacts()
        path = out / 'lean-shard-0/receipt.json'
        data = json.loads(path.read_text())
        data['modules'] = g[1]
        path.write_text(json.dumps(data))
        with self.assertRaises(ValueError): ci.verify(out, p, g)

    def test_missing_fixture(self):
        out, p, g = self.artifacts()
        (out / 'lean-shard-0/lineage-fixtures.log').unlink()
        with self.assertRaises(FileNotFoundError): ci.verify(out, p, g)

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

import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from datetime import datetime, timezone
import complete_lock_audit as audit
import complete_lock_freshness as fresh

NOW = datetime(2026, 12, 15, 5, 47, tzinfo=timezone.utc)
A, B = 'a'*40, 'b'*40


def finding():
    return {'ruleId':'CVE-example', 'message':{'text':'synthetic'},
            'locations':[{'physicalLocation':{'artifactLocation':{'uri':'mix.lock'}}}]}


def report(results):
    return {'version':'2.1.0','runs':[{'tool':{'driver':{'name':'mix hex.audit','version':'2.6.0'}},'results':results}]}


def run():
    return dict(event='schedule', head_branch='main', head_sha=A, status='completed',
                conclusion='success', created_at='2026-12-15T03:23:00Z',
                run_started_at='2026-12-15T03:24:00Z',updated_at='2026-12-15T03:25:00Z', id=1, run_attempt=1)


class AuditTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name)/'test.sarif'

    def classify(self, doc, status):
        self.path.write_text(json.dumps(doc))
        return audit.classify(self.path,status)

    def test_clean(self): self.assertEqual(self.classify(report([]),0),('clean',0))
    def test_findings(self): self.assertEqual(self.classify(report([finding()]),1),('findings',1))
    def test_missing(self): self.assertEqual(audit.classify(self.path,0),('unknown',None))
    def test_malformed(self):
        self.path.write_text('{'); self.assertEqual(audit.classify(self.path,0),('unknown',None))
    def test_invalid_envelope(self):
        for doc in [{}, [], {'version':'2.1.0','runs':[]}]:
            with self.subTest(doc=doc): self.assertEqual(self.classify(doc,0),('unknown',None))
    def test_wrong_version(self):
        d=report([]); d['runs'][0]['tool']['driver']['version']='2.5.1'
        self.assertEqual(self.classify(d,0),('unknown',None))
    def test_exit_disagreement(self):
        for findings, status in [([],1),([finding()],0),([],2),([finding()],-9)]:
            with self.subTest(status=status): self.assertEqual(self.classify(report(findings),status),('unknown',None))
    def test_suppressed(self):
        f=finding(); f['suppressions']=[{'kind':'external'}]
        self.assertEqual(self.classify(report([f]),1),('unknown',None))
    def test_wrong_lock(self):
        f=finding(); f['locations'][0]['physicalLocation']['artifactLocation']['uri']='other.lock'
        self.assertEqual(self.classify(report([f]),1),('unknown',None))
    def test_environment(self):
        with patch.dict(os.environ, {'HEX_OFFLINE':'1','HEX_IGNORE_ADVISORIES':'X','HEX_MIRROR':'example','MIX_HOME':'bad'}):
            e=audit.isolated_env(Path(self.tmp.name)); self.assertEqual(e['HEX_OFFLINE'],'0')
            self.assertNotIn('HEX_IGNORE_ADVISORIES',e); self.assertNotIn('HEX_MIRROR',e); self.assertNotEqual(e['MIX_HOME'],'bad')
    def test_wrong_head_receipt(self):
        out=Path(self.tmp.name)/'out'
        with patch.object(audit,'git',return_value=B.encode()):
            self.assertEqual(audit.audit(Path(self.tmp.name),A,out),2)
        receipt=json.loads((out/'receipt.json').read_text()); d=receipt.pop('receipt_sha256')
        self.assertEqual(d,audit.digest(receipt)); self.assertEqual(receipt['result'],'unknown')
    def test_changed_lock(self):
        root=Path(self.tmp.name); (root/'mix.lock').write_text('changed')
        with patch.object(audit,'git',side_effect=[A.encode(),b'original']):
            self.assertEqual(audit.audit(root,A,root/'out'),2)
    def test_existing_output_refused(self):
        with self.assertRaises(FileExistsError): audit.audit(Path(self.tmp.name),A,Path(self.tmp.name))
    def test_registry_or_setup_failure(self):
        root=Path(self.tmp.name); (root/'mix.lock').write_bytes(b'lock')
        with patch.object(audit,'git',side_effect=[A.encode(),b'lock',B.encode()]), patch.object(audit.subprocess,'run',side_effect=audit.subprocess.TimeoutExpired('mix',1)):
            self.assertEqual(audit.audit(root,A,root/'out'),2)
        self.assertEqual(json.loads((root/'out'/'receipt.json').read_text())['result'],'unknown')

    def test_real_git_and_synthetic_scanner(self):
        import subprocess
        root=Path(self.tmp.name)/'repo'; root.mkdir()
        subprocess.run(['git','init','-q',str(root)],check=True)
        lock=b'%{"synthetic": {:hex, :synthetic, "1.0.0"}}\n'
        (root/'mix.lock').write_bytes(lock)
        subprocess.run(['git','-C',str(root),'add','mix.lock'],check=True)
        subprocess.run(['git','-C',str(root),'-c','user.name=Fixture','-c','user.email=fixture@example.invalid','commit','-qm','fixture'],check=True)
        head=audit.git(root,'rev-parse','HEAD').decode().strip()
        binary=Path(self.tmp.name)/'bin'; binary.mkdir()
        scanner=binary/'mix'
        scanner.write_text("#!/usr/bin/env python3\nimport os,sys,json,pathlib\n"
            "assert pathlib.Path('mix.lock').read_bytes() == "+repr(lock)+"\n"
            "assert os.environ['HEX_OFFLINE']=='0' and 'HEX_IGNORE_ADVISORIES' not in os.environ\n"
            "assert pathlib.Path('mix.exs').read_text().count('deps: []')==1\n"
            "if sys.argv[1]=='hex.audit':\n"
            " pathlib.Path(sys.argv[-1]).write_text("+repr(json.dumps(report([])))+")\n")
        scanner.chmod(0o755)
        with patch.dict(os.environ,{'PATH':str(binary)+os.pathsep+os.environ['PATH'],'HEX_IGNORE_ADVISORIES':'bad'}):
            self.assertEqual(audit.audit(root,head,root/'out'),0)
        rec=json.loads((root/'out'/'receipt.json').read_text())
        self.assertEqual(rec['lock_sha256'],audit.sha(lock))
        self.assertEqual(rec['head_sha'],head)
        self.assertEqual(rec['sarif_sha256'],audit.sha((root/'out'/'full-lock-audit.sarif').read_bytes()))


class FreshnessTests(unittest.TestCase):
    def test_fresh(self): self.assertTrue(fresh.check(run(),B,B,NOW))
    def test_bad_scope(self):
        for k,v in [('event','workflow_dispatch'),('head_branch','dev'),('head_sha','bad')]:
            with self.subTest(k=k), self.assertRaises(ValueError): fresh.check(run()|{k:v},B,B,NOW)
    def test_not_success(self):
        for c in ['failure','cancelled','skipped','timed_out',None]:
            with self.subTest(c=c), self.assertRaises(ValueError): fresh.check(run()|{'conclusion':c},B,B,NOW)
    def test_pending(self):
        with self.assertRaises(ValueError): fresh.check(run()|{'status':'queued'},B,B,NOW)
    def test_stale_and_future(self):
        for created in ['2026-12-13T03:23:00Z','2026-12-16T03:23:00Z']:
            with self.subTest(created=created), self.assertRaises(ValueError): fresh.check(run()|{'created_at':created},B,B,NOW)
    def test_changed_lock(self):
        with self.assertRaises(ValueError): fresh.check(run(),A,B,NOW)
    def test_disabled(self):
        with self.assertRaises(ValueError): fresh.observe(lambda p:{'state':'disabled_inactivity'},NOW)
    def test_no_runs(self):
        with self.assertRaises(ValueError): fresh.observe(lambda p:{'state':'active'} if '?' not in p else {'workflow_runs':[]},NOW)
    def test_latest_not_previous_success(self):
        def api(p):
            if p.endswith('/'+fresh.WORKFLOW): return {'state':'active'}
            if '/runs?' in p: return {'workflow_runs':[run()|{'conclusion':'failure'},run()]}
            if '/git/ref/' in p: return {'object':{'sha':A}}
            return {'sha':B}
        with self.assertRaises(ValueError): fresh.observe(api,NOW)
    def test_api_error(self):
        def api(p): raise OSError('unavailable')
        with self.assertRaises(OSError): fresh.observe(api,NOW)
    def test_artifact_missing(self):
        def api(p):
            if p.endswith('/'+fresh.WORKFLOW): return {'state':'active'}
            if '/runs?' in p: return {'workflow_runs':[run()]}
            if '/git/ref/' in p: return {'object':{'sha':A}}
            if '/artifacts?' in p: return {'artifacts':[]}
            return {'sha':B}
        with self.assertRaises(ValueError): fresh.observe(api,NOW)
    def test_observe_success_and_moving_main(self):
        for moving in (False,True):
            refs=iter([A,B if moving else A])
            def api(p):
                if p.endswith('/'+fresh.WORKFLOW): return {'state':'active'}
                if '/runs?' in p: return {'workflow_runs':[run()]}
                if '/git/ref/' in p: return {'object':{'sha':next(refs)}}
                if '/artifacts?' in p: return {'artifacts':[{'name':'full-lock-audit','expired':False,'size_in_bytes':5}]}
                return {'sha':B}
            if moving:
                with self.assertRaises(ValueError): fresh.observe(api,NOW)
            else: self.assertEqual(fresh.observe(api,NOW)['audit_head'],A)

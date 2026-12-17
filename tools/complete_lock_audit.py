#!/usr/bin/env python3
"""Strict online shared Hex-lock observation; never resolve dependencies."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
from datetime import datetime, timezone
from ci_impact_selector import digest, valid_sha

HEX_VERSION = '2.6.0'
PROJECT = 'defmodule Audit.MixProject do\n use Mix.Project\n def project, do: [app: :audit, version: "0.0.0", deps: []]\nend\n'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def now():
    return datetime.now(timezone.utc).isoformat()


def classify(path, status):
    """Validate the pinned emitter's shape, not a generic SARIF schema."""
    try:
        doc = json.loads(path.read_bytes())
        runs = doc['runs']
        if doc['version'] != '2.1.0' or not isinstance(runs, list) or len(runs) != 1:
            raise ValueError('unexpected SARIF envelope')
        run = runs[0]
        driver = run['tool']['driver']
        if driver['name'] != 'mix hex.audit' or driver['version'] != HEX_VERSION:
            raise ValueError('unexpected scanner identity')
        findings = run['results']
        if not isinstance(findings, list):
            raise ValueError('invalid results')
        for f in findings:
            if (not isinstance(f['ruleId'], str) or not f['ruleId'] or
                not isinstance(f['message']['text'], str) or not f['message']['text'] or
                f.get('suppressions') or not f['locations'] or
                any(loc['physicalLocation']['artifactLocation']['uri'] != 'mix.lock'
                    for loc in f['locations'])):
                raise ValueError('invalid or suppressed finding')
        if status == 0 and not findings:
            return 'clean', 0
        if status == 1 and findings:
            return 'findings', len(findings)
        raise ValueError('exit/SARIF disagreement')
    except (OSError, ValueError, TypeError, KeyError, IndexError):
        return 'unknown', None


def git(root, *args):
    return subprocess.check_output(['git', '-C', str(root), *args], timeout=20)


def isolated_env(tmp):
    # A fresh public Hex configuration, no offline mode, overrides, mirrors,
    # inherited archive settings, or cache restoration.
    env = {k: v for k, v in os.environ.items() if not k.startswith(('HEX_', 'MIX_'))}
    env.update(HEX_HOME=str(tmp / 'hex'), MIX_HOME=str(tmp / 'mix'), HEX_OFFLINE='0')
    return env


def audit(root, expected, out):
    out.mkdir(parents=True, exist_ok=False)
    sarif = out / 'full-lock-audit.sarif'
    receipt = {'schema': 'biz-kit-complete-lock-audit-v1', 'expected_sha': expected,
               'repository': os.environ.get('GITHUB_REPOSITORY'),
               'event': os.environ.get('GITHUB_EVENT_NAME'),
               'run_id': os.environ.get('GITHUB_RUN_ID'),
               'run_attempt': os.environ.get('GITHUB_RUN_ATTEMPT'),
               'started_at': now(), 'hex_version': HEX_VERSION,
               'result': 'unknown', 'scanner_exit': None, 'findings': None}
    try:
        valid_sha(expected)
        actual = git(root, 'rev-parse', 'HEAD').decode().strip()
        if actual != expected:
            raise ValueError('checkout mismatch')
        lock = git(root, 'show', 'HEAD:mix.lock')
        if not lock or lock != (root / 'mix.lock').read_bytes():
            raise ValueError('missing or changed lock')
        receipt.update(head_sha=actual, lock_sha256=sha(lock),
                       lock_git_blob=git(root, 'rev-parse', 'HEAD:mix.lock').decode().strip())
        # A new isolated directory prevents stale reports and project ignores.
        with tempfile.TemporaryDirectory(prefix='bizkit-audit-') as temp:
            tmp = Path(temp)
            (tmp / 'mix.lock').write_bytes(lock)
            (tmp / 'mix.exs').write_text(PROJECT)
            env = isolated_env(tmp)
            with (out / 'audit.log').open('wb') as log:
                subprocess.run(['mix', 'local.hex', HEX_VERSION, '--force'], cwd=tmp,
                               env=env, stdout=log, stderr=subprocess.STDOUT,
                               timeout=120, check=True)
                # Reject an empty/non-Hex lock rather than certify a vacuous scan.
                subprocess.run(['mix', 'run', '--no-deps-check', '--no-compile', '--no-start', '-e',
                                'unless Enum.any?(Mix.Dep.Lock.read(), fn {_, v} -> is_tuple(v) and elem(v, 0) == :hex end), do: raise("no Hex lock entries")'],
                               cwd=tmp, env=env, stdout=log, stderr=subprocess.STDOUT,
                               timeout=45, check=True)
                status = subprocess.run(['mix', 'hex.audit', '--format', 'sarif', '--output', str(sarif)],
                                        cwd=tmp, env=env, stdout=log, stderr=subprocess.STDOUT,
                                        timeout=240).returncode
            receipt['scanner_exit'] = status
            if (tmp / 'mix.lock').read_bytes() != lock or (root / 'mix.lock').read_bytes() != lock:
                raise ValueError('lock changed during scan')
            receipt['result'], receipt['findings'] = classify(sarif, status)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        receipt['error_type'] = type(exc).__name__
        receipt['result'] = 'unknown'
    finally:
        receipt['finished_at'] = now()
        receipt['sarif_sha256'] = sha(sarif.read_bytes()) if sarif.is_file() else None
        receipt['receipt_sha256'] = digest(receipt)
        (out / 'receipt.json').write_text(json.dumps(receipt, indent=2, sort_keys=True) + '\n')
        print(json.dumps(receipt, sort_keys=True))
    return {'clean': 0, 'findings': 1, 'unknown': 2}[receipt['result']]


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser()
    p.add_argument('--root', type=Path, required=True)
    p.add_argument('--expected', required=True)
    p.add_argument('--output', type=Path, required=True)
    a = p.parse_args()
    raise SystemExit(audit(a.root.resolve(), a.expected, a.output.resolve()))

#!/usr/bin/env python3
"""Source-bound, fail-closed Lean proof inventory and shard evidence (Python 3.11+)."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import tomllib

ROOT = Path(__file__).resolve().parent
AUDIT_SHA = '46024e005996495c65ef609368e11ab39c4222e3'
ALLOW = 'propext,Classical.choice,Quot.sound'
MAX_MODULES = 4
FIXTURES = ('dispatch-spatial', 'lineage-fixtures', 'inventory-fixtures')
SCHEMA = 'bizkit-lean-shard/v1'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def inventory(root=ROOT):
    config = tomllib.loads((root / 'lakefile.toml').read_text())
    targets = config['defaultTargets']
    libs = [lib['name'] for lib in config['lean_lib']]
    require(all(re.fullmatch(r'BizKit[A-Za-z0-9_]+', x) for x in targets + libs),
            'unsupported library name')
    require(len(targets) == len(set(targets)) and len(libs) == len(set(libs)),
            'duplicate target/library')
    lean_sources = [p for p in root.rglob('*.lean') if '.lake' not in p.relative_to(root).parts]
    require(all(p.parent == root for p in lean_sources), 'nested Lean sources need explicit inventory policy')
    sources = [p for p in lean_sources if p.name.startswith('BizKit')]
    require(bool(targets) and set(targets) == set(libs) == {p.stem for p in sources},
            'Lake targets, libraries and proof sources must agree exactly')
    # Reject newly added Lean roots that evade the BizKit naming convention.
    helpers = {'CheckCommercialSourceFence.lean', 'CheckDispatchSpatial.lean',
               'CommercialLineageFixtures.lean', 'InventoryFixtures.lean', 'UIFieldFixtures.lean'}
    require({p.name for p in root.glob('*.lean')} == {p.name for p in sources} | helpers,
            'unclassified or missing Lean source; review proof/fixture policy')
    return sorted(targets)


def plan(root=ROOT):
    modules = inventory(root)
    # Round robin bounds the module count while spreading adjacent families.
    count = (len(modules) + MAX_MODULES - 1) // MAX_MODULES
    require(0 < count <= 256, 'matrix exceeds GitHub job limit')
    return [modules[i::count] for i in range(count)]


def git(*args):
    return subprocess.check_output(['git', '-C', str(ROOT), *args], text=True).strip()


def identity(expected):
    sha = git('rev-parse', 'HEAD')
    require(sha == expected, 'wrong source revision')
    require(not git('status', '--porcelain', '--untracked-files=no'), 'tracked source is dirty')
    # In CI reject untracked non-ignored source files as well.
    require(not git('ls-files', '--others', '--exclude-standard'), 'unexpected untracked source')
    result = {'source_sha': sha, 'source_tree': git('rev-parse', 'HEAD^{tree}'),
              'inventory_sha256': digest(ROOT / 'lakefile.toml'),
              'toolchain_sha256': digest(ROOT / 'lean-toolchain'),
              'runner_sha256': digest(Path(__file__)), 'audit_commit': AUDIT_SHA,
              'allow': ALLOW}
    for env in ('GITHUB_RUN_ID', 'GITHUB_RUN_ATTEMPT', 'GITHUB_WORKFLOW_SHA', 'GITHUB_REPOSITORY'):
        require(bool(os.environ.get(env)), 'missing CI provenance: ' + env)
        result[env.lower()] = os.environ[env]
    return result


def command(args, cwd=ROOT, log=None):
    print('+', ' '.join(map(str, args)), flush=True)
    if log is None:
        subprocess.run(args, cwd=cwd, check=True)
        return
    with log.open('xb') as output:
        proc = subprocess.Popen(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        for line in proc.stdout:
            output.write(line)
            print(line.decode(errors='replace').rstrip(), flush=True)
        if proc.wait():
            raise subprocess.CalledProcessError(proc.returncode, args)


def execute(modules, fixtures, out, run=command):
    """No receipt is returned until every assigned operation has succeeded."""
    out.mkdir(parents=True, exist_ok=False)
    logs = {}

    def logged(name, args, cwd=ROOT):
        path = out / (name + '.log')
        run(args, cwd=cwd, log=path)
        logs[path.name] = digest(path)

    logged('lean-version', ['lean', '--version'])
    logged('lake-version', ['lake', '--version'])
    run(['lake', 'clean'])
    logged('build', ['lake', 'build'])
    with tempfile.TemporaryDirectory(prefix='bizkit-audit-') as tmp:
        audit = Path(tmp) / 'audit'
        run(['git', 'clone', '--quiet', '--depth', '1', '--branch', 'v0.1.2',
             'https://github.com/leanprover-community/axiom-audit.git', str(audit)])
        actual = subprocess.check_output(['git', '-C', str(audit), 'rev-parse', 'HEAD'], text=True).strip()
        require(actual == AUDIT_SHA, 'wrong axiom-audit commit')
        (audit / 'lean-toolchain').write_bytes((ROOT / 'lean-toolchain').read_bytes())
        logged('audit-build', ['lake', 'build'], cwd=audit)
        for module in modules:
            logged(module + '-replay', ['lake', 'env', 'leanchecker', '--fresh', '--verbose', module])
            logged(module + '-axioms', ['lake', 'env', str(audit / '.lake/build/bin/axiom-audit'),
                                       '--root', module, '--allow', ALLOW])
    if fixtures:
        logged('dispatch-spatial', ['lake', 'env', 'lean', 'CheckDispatchSpatial.lean'])
        logged('lineage-fixtures', ['bash', 'check_lineage_fixtures.sh'])
        logged('inventory-fixtures', ['bash', 'check_inventory_fixtures.sh'])
    return logs


def expected_logs(modules, fixtures):
    names = {'lean-version', 'lake-version', 'build', 'audit-build'}
    names |= {m + suffix for m in modules for suffix in ('-replay', '-axioms')}
    if fixtures:
        names |= set(FIXTURES)
    return {n + '.log' for n in names}


def receipt(provenance, shard, groups, logs):
    modules = groups[shard]
    require(set(logs) == expected_logs(modules, shard == 0), 'incomplete log set')
    return {'schema': SCHEMA, 'provenance': provenance, 'shard': shard,
            'modules': modules, 'fixtures': list(FIXTURES) if shard == 0 else [],
            'logs': logs}


def verify(directory, provenance, groups):
    require({p.name for p in directory.iterdir()} == {f'lean-shard-{i}' for i in range(len(groups))},
            'missing, extra or duplicate shard artifact')
    for i, modules in enumerate(groups):
        folder = directory / f'lean-shard-{i}'
        data = json.loads((folder / 'receipt.json').read_text())
        logs = {name: digest(folder / name) for name in expected_logs(modules, i == 0)}
        require(set(p.name for p in folder.iterdir()) == set(logs) | {'receipt.json'}, 'unexpected artifact content')
        require(data == receipt(provenance, i, groups, logs), 'receipt identity, coverage or log digest mismatch')
    print(f'PASS: {sum(map(len, groups))} fresh replays and all-module audits; {len(groups)} shards; all fixtures')


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest='mode', required=True)
    sub.add_parser('plan')
    local = sub.add_parser('local')
    local.add_argument('--output', type=Path, required=True)
    for mode in ('run', 'verify'):
        p = sub.add_parser(mode)
        p.add_argument('--source', required=True)
        p.add_argument('--output', type=Path, required=True)
        if mode == 'run':
            p.add_argument('--shard', type=int, required=True)
    args = parser.parse_args()
    groups = plan()
    if args.mode == 'plan':
        print(json.dumps({'shard': list(range(len(groups)))}, separators=(',', ':')))
    elif args.mode == 'local':
        execute(inventory(), True, args.output.resolve())
    elif args.mode == 'verify':
        verify(args.output, identity(args.source), groups)
    else:
        require(0 <= args.shard < len(groups), 'unknown shard')
        provenance = identity(args.source)
        logs = execute(groups[args.shard], args.shard == 0, args.output.resolve())
        require(identity(args.source) == provenance, 'source changed during proof execution')
        data = receipt(provenance, args.shard, groups, logs)
        (args.output / 'receipt.json').write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')


if __name__ == '__main__':
    main()

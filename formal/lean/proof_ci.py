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
SCHEMA = 'bizkit-lean-shard/v2'
# Lean sources that are no proof library: fixtures and their checks.
HELPERS = {'CheckCommercialSourceFence.lean', 'CheckDispatchSpatial.lean',
           'CommercialLineageFixtures.lean', 'InventoryFixtures.lean', 'UIFieldFixtures.lean'}
# The libraries are the default targets and these, which import Lean or kernel-check vector files and
# so stay out of `lake build` and the shards. The vectors job (formal/vectors/check.sh) covers them:
# it builds them (--self-test the toy's), checks each registered kernel theorem against propext and
# Quot.sound, and with --replay replays BizKitConformance fresh, which imports every other one (the
# registry audit's conformance_root_problems requires it).
VECTOR_LIBS = {'BizKitVectorFile', 'BizKitVectorsSelfTest', 'BizKitKeyFenceCheck', 'BizKitDispatchCoreLastMileCheck',
               'BizKitGroupBuyCoreBindingCheck', 'BizKitConformance'}
# The roots of the lean_exe tools, which hold no proof: formal_vectors, which formal/sameness/check.sh
# and formal/vectors/check.sh build and run, and whose output Quint or the kernel checks.
EXE_ROOTS = {'FormalVectorsMain'}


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
    # A shard replays and audits the module a library names, so a library is that one module.
    require(not any(key in lib for lib in config['lean_lib'] for key in ('roots', 'globs')),
            'a library that sets roots or globs is not the one module it names')
    exes = [exe.get('root', exe['name']) for exe in config.get('lean_exe', [])]  # Lake's default root
    require(len(exes) == len(set(exes)) and set(exes) == EXE_ROOTS, 'lean_exe roots must be EXE_ROOTS')
    lean_sources = [p for p in root.rglob('*.lean') if '.lake' not in p.relative_to(root).parts]
    require(all(p.parent == root for p in lean_sources), 'nested Lean sources need explicit inventory policy')
    sources = [p for p in lean_sources if p.name.startswith('BizKit')]
    require(set(targets).isdisjoint(VECTOR_LIBS), 'a vector library is a default target')
    require(bool(targets) and set(targets) | VECTOR_LIBS == set(libs) == {p.stem for p in sources},
            'Lake targets, libraries and proof sources must agree exactly')
    # Reject newly added Lean roots that evade the BizKit naming convention.
    require({p.name for p in root.glob('*.lean')} == {p.name for p in sources} | HELPERS
            | {exe + '.lean' for exe in EXE_ROOTS},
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
              'lean_pin': (ROOT / 'lean-toolchain').read_text().strip(),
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


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, 'duplicate receipt key: ' + key)
        result[key] = value
    return result


def artifact_name(shard, provenance):
    attempt = provenance['github_run_attempt']
    require(re.fullmatch(r'[1-9][0-9]*', attempt), 'invalid run attempt')
    return f'lean-attempt-{attempt}-shard-{shard}'


def positive_log(path, pattern):
    # Exact full-line markers from the pinned tools, not loose substring checks.
    matches = [m for line in path.read_text().splitlines()
               if (m := re.fullmatch(pattern, line))]
    require(len(matches) == 1, 'missing or ambiguous success marker: ' + path.name)
    return matches[0]


def verify_logs(folder, provenance, modules, fixtures):
    pin = re.fullmatch(r'leanprover/lean4:v([0-9]+\.[0-9]+\.[0-9]+)', provenance['lean_pin'])
    require(pin is not None, 'unsupported Lean version pin')
    version = re.escape(pin[1])
    positive_log(folder / 'lean-version.log', rf'Lean \(version {version}, .+\)')
    positive_log(folder / 'lake-version.log', rf'Lake version .+ \(Lean version {version}\)')
    for name in ('build', 'audit-build'):
        positive_log(folder / (name + '.log'), r'Build completed successfully \([1-9][0-9]* jobs\)\.')
    counts = {}
    for module in modules:
        positive_log(folder / (module + '-replay.log'), re.escape(f'replaying {module} with --fresh'))
        marker = (r"axiom-audit: audited ([1-9][0-9]*) declaration\(s\) under '" + re.escape(module)
                  + r"'; all within the allowlist \[" + re.escape(ALLOW.replace(',', ', ')) + r'\]\.')
        counts[module] = int(positive_log(folder / (module + '-axioms.log'), marker)[1])
    if fixtures:
        positive_log(folder / 'dispatch-spatial.log', r'Audited [1-9][0-9]* compiled spatial declarations; all [1-9][0-9]* executable checks passed')
        positive_log(folder / 'inventory-fixtures.log', r'Lean fixture equality: [1-9][0-9]* command outcomes')
        # The lineage diff emits no success marker. Its exit status remains
        # enforced by the producing job; an empty log is normal.
    return counts


def verify(directory, provenance, groups):
    require(not directory.is_symlink() and directory.is_dir(), 'invalid artifact directory')
    require({p.name for p in directory.iterdir()} == {artifact_name(i, provenance) for i in range(len(groups))},
            'missing, extra or stale shard artifact')
    counts = {}
    for i, modules in enumerate(groups):
        folder = directory / artifact_name(i, provenance)
        require(folder.is_dir() and not folder.is_symlink(), 'invalid shard directory')
        names = expected_logs(modules, i == 0)
        require(set(p.name for p in folder.iterdir()) == names | {'receipt.json'}, 'unexpected artifact content')
        require(all(p.is_file() and not p.is_symlink() for p in folder.iterdir()), 'non-regular artifact content')
        data = json.loads((folder / 'receipt.json').read_text(), object_pairs_hook=unique_object)
        logs = {name: digest(folder / name) for name in names}
        require(json.dumps(data, sort_keys=True) == json.dumps(receipt(provenance, i, groups, logs), sort_keys=True),
                'receipt identity, coverage or log digest mismatch')
        counts.update(verify_logs(folder, provenance, modules, i == 0))
    print(f'PASS: {sum(map(len, groups))} fresh replays and all-module audits; {len(groups)} shards; all fixtures')
    print(f'Compiled declarations audited: {sum(counts.values())}')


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

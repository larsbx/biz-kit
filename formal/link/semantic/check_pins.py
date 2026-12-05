#!/usr/bin/env python3
"""Fail closed on drift of the reviewed source transcription inputs."""
import hashlib
import json
from pathlib import Path
import re
import sys
import tempfile

HERE = Path(__file__).resolve().parent
REQUIRED = {
    'formal/tla/OperationsChat.tla', 'formal/tla/OperationsChat.cfg',
    'formal/tla/OperationsChatUnfair.cfg', 'formal/quint/obligations/task_host_assistant.qnt',
    'formal/lean/BizKitOperationsChat.lean', 'formal/lean/BizKitAssistantEffects.lean',
    'formal/lean/lean-toolchain', 'formal/link/lean/OperationsChatAgreement.lean',
    'formal/link/lean/AssistantEffectsAgreement.lean',
}


def blob(b):
    return hashlib.sha1(b'blob ' + str(len(b)).encode('ascii') + b'\0' + b).hexdigest()


def check(root, pins, required):
    if set(pins) != required:
        raise ValueError('missing or unexpected pin')
    for name, expected in sorted(pins.items()):
        if not re.fullmatch('[0-9a-f]{40}', expected):
            raise ValueError('malformed pin: ' + name)
        path = root / name
        if path.resolve() != root.resolve() / name or not path.is_file():
            raise ValueError('missing or symlinked source: ' + name)
        if blob(path.read_bytes()) != expected:
            raise ValueError('source substitution or drift: ' + name)


def self_test():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        name = 'model.tla'
        path = root / name
        path.write_bytes(b'original')
        pins = {name: blob(path.read_bytes())}
        check(root, pins, {name})
        def refuse(test_pins):
            try:
                check(root, test_pins, {name})
            except ValueError:
                return
            raise AssertionError('invalid source accepted')
        path.write_bytes(b'changed')
        refuse(pins)
        path.unlink()
        refuse(pins)
        refuse({})
        target = root / 'other'
        target.write_bytes(b'original')
        path.symlink_to(target)
        refuse(pins)
    print('PASS: source substitution, absent file, absent pin and symlink refused')


def unique(pairs):
    out = {}
    for key, value in pairs:
        if key in out:
            raise ValueError('duplicate manifest key: ' + key)
        out[key] = value
    return out


if __name__ == '__main__':
    if sys.argv[1:] == ['--self-test']:
        self_test()
    elif not sys.argv[1:]:
        doc = json.loads((HERE / 'source_pins.json').read_text(), object_pairs_hook=unique)
        if doc['schema'] != 'bizkit-restricted-correspondence-source-pins/v1':
            raise ValueError('schema')
        check(HERE.parents[2], doc['git_blob_sha1'], REQUIRED)
        print('PASS: reviewed source blobs unchanged')
    else:
        raise SystemExit('usage: check_pins.py [--self-test]')

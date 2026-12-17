#!/usr/bin/env python3
"""Read-only watchdog: newest scheduled attempt, never last successful fallback."""
from datetime import datetime, timezone, timedelta
import json
import os
import re
import urllib.request
from ci_impact_selector import valid_sha

MAX_AGE = timedelta(hours=18)
WORKFLOW = 'complete-lock-audit.yml'


def check(run, current_blob, audited_blob, now):
    if run.get('event') != 'schedule' or run.get('head_branch') != 'main':
        raise ValueError('wrong audit scope')
    valid_sha(run['head_sha'])
    if run.get('status') != 'completed' or run.get('conclusion') != 'success':
        raise ValueError('latest attempt has not succeeded')
    created = datetime.fromisoformat(run['created_at'].replace('Z', '+00:00'))
    started = datetime.fromisoformat(run['run_started_at'].replace('Z', '+00:00'))
    updated = datetime.fromisoformat(run['updated_at'].replace('Z', '+00:00'))
    if not (created <= started <= updated <= now and now - created <= MAX_AGE):
        raise ValueError('stale or inconsistent run timestamps')
    if not re.fullmatch(r'[0-9a-f]{40}', current_blob) or current_blob != audited_blob:
        raise ValueError('current main lock differs from audited lock')
    return 'fresh successful scheduled audit for current lock'


def observe(api, now):
    workflow = api(f'/actions/workflows/{WORKFLOW}')
    if workflow.get('state') != 'active':
        raise ValueError('audit workflow inactive')
    runs = api(f'/actions/workflows/{WORKFLOW}/runs?event=schedule&branch=main&per_page=1')['workflow_runs']
    if not runs:
        raise ValueError('no scheduled audit')
    run = runs[0]
    # Do not construct a ref until validated; contents responses supply Git blob IDs.
    head = valid_sha(run['head_sha'])
    current = valid_sha(api('/git/ref/heads/main')['object']['sha'])
    blob = api(f'/contents/mix.lock?ref={current}')['sha']
    audited = api(f'/contents/mix.lock?ref={head}')['sha']
    result = check(run, blob, audited, now)
    # Require surviving evidence from the newest run; never accept an older run.
    artifacts = api(f"/actions/runs/{int(run['id'])}/artifacts?per_page=100")['artifacts']
    evidence = [a for a in artifacts if a.get('name') == 'full-lock-audit'
                and a.get('expired') is False and a.get('size_in_bytes', 0) > 0]
    if len(evidence) != 1:
        raise ValueError('missing or ambiguous audit artifact')
    if api('/git/ref/heads/main')['object']['sha'] != current:
        raise ValueError('main moved during observation; retry')
    return {'result': result, 'audit_run_id': run['id'], 'audit_attempt': run['run_attempt'],
            'audit_head': head, 'observed_main': current, 'lock_git_blob': blob}


def main():
    repo = os.environ['GITHUB_REPOSITORY']
    if not re.fullmatch(r'[\w.-]+/[\w.-]+', repo):
        raise ValueError('invalid repository')
    def api(path):
        req = urllib.request.Request(f'https://api.github.com/repos/{repo}{path}', headers={
            'Authorization': 'Bearer ' + os.environ['GH_TOKEN'],
            'Accept': 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28'})
        with urllib.request.urlopen(req, timeout=20) as response:
            return json.load(response)
    try:
        result = observe(api, datetime.now(timezone.utc))
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print('HOLD: scheduled audit freshness unavailable or invalid:', str(exc))
        return 1
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

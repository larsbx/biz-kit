# Complete shared Hex lock surveillance (proposed)

Base: `0bd5c72002b7ea988c9a8e3858513b5d19ce1b05` (Biz-kit). #538 merged at
`d3742b42525a908215fcf01026a596be25c277c7`; two later commits do not change
`federation-discovery.yml` (blob `4265d8f4cc2f37aea47d92bc5e9c4220115062f5`).

## Authority and scope

Preserve the Federation discovery workflow and its `full-lock-audit` job identity,
original PR/push paths and blocking exit behavior. Extend paths to cover changes
to the shared implementation, its tests and the new workflows. The two federation
acceptance jobs are unchanged. New workflows run only by cron or explicit manual
main dispatch, with no federation services, database, Rust build, dependency
resolution, deployment, issue creation or write token. No schedule was enabled by
preparing this proposal.

The schedule is 03:23 and 15:23 UTC daily. The independent watchdog is scheduled
05:47 and 17:47 UTC; 18 hours is the proposed maximum age measured from run
creation, not from artifact upload or a late retry. The watchdog inspects the newest
scheduled run, requires success and a surviving nonempty named artifact, and checks
that the audited lock Git blob still equals current main's lock. A newer lock is
HOLD until a scheduled scan covers it; a manual run does not mask missed cron.
A queued, failed, cancelled or stale run is HOLD, even if an older run succeeded.
A moving main is HOLD, not a false fresh observation. The watchdog uses read-only
GitHub API metadata and does not download or authenticate the receipt bytes.
GitHub may drop or disable cron; if both schedules cease, no in-repository check
can detect its own absence. An existing external estate monitor could consume the
watchdog status later, subject to separate authorization. No such monitor is added.

## Scan and evidence

Reuse `tools/ci_impact_selector.py`'s `valid_sha` and `digest` (canonical JSON)
helpers, plus the action pins already used by the CI impact plan. The advisory CI
impact selector itself is not an acceptance gate and cannot skip this scan.
The new scan binds checkout HEAD and raw Git lock bytes, copies the entire lock
into a fresh project with no dependencies, installs Hex 2.6.0 in isolated homes,
checks that the lock contains a Hex entry, and runs `mix hex.audit` with no policy
or suppression options, online, no restored cache. The scope is all Hex packages
in the root shared lock, not non-Hex sources, OS packages, or other ecosystems.
Hex 2.6.0 source explicitly refuses registry-entry fetch failures or missing locked
versions in online mode (https://github.com/hexpm/hex/blob/v2.6.0/lib/mix/tasks/hex.audit.ex).
That behavior is a trusted scanner boundary, not a cryptographic attestation of
upstream advisory publication completeness. The runner does not assert registry
server freshness beyond the scanner's online-fetch contract. The Hex version is
pinned but archive download/signature trust and hosted runner remain dependencies.

Receipts contain schema, expected/actual revision, lock SHA-256 and Git blob,
run/attempt/event, start/end UTC, Hex version, exit status, finding count, SARIF
SHA-256 and canonical receipt SHA-256. The receipt is an observation, not signed
attestation. `clean` requires status 0, recognized SARIF envelope/scanner and no
findings. `findings` requires status 1 and valid unsuppressed lock findings.
All other combinations are `unknown` (blocking). Raw logs and SARIF (when present)
are retained alongside receipt under the stable artifact name `full-lock-audit`
for 30 days. No fabricated clean SARIF on errors. Setup failure before receipt
creation, cancellation, missing artifacts and upload errors cannot pass the job.
Existing SARIF artifact evidence remains available; no Code Scanning write or
feature activation. SARIF validation targets the pinned emitter, not the full
OASIS schema. No direct live scan was run in the drafting environment.

## Review and verification

Run `python3 -m unittest discover -s tools -p test_complete_lock_audit.py -v` in
an actual checkout; then run `actionlint` and hosted PR checks before approval.
Verify the first scheduled event (not a manual run) and watchdog after authorized
merge, including a synthetic findings case, network-refusal case, and real SARIF
output on the exact locked revision. Verify required-check configuration separately;
no branch protection changes are proposed. Retain prior 30-day evidence and record
any actual finding separately from scanner/transport failure.

Local review used a reconstructed federation workflow verified against its exact
Git blob, YAML structural checks, and synthetic Python tests. Because the drafting
runtime has no GitHub network, Mix or actionlint, the local test imported an exact
copy of the two inspected existing helper functions rather than a full checkout.
No live registry, hosted execution, branch protection or service enablement claimed.

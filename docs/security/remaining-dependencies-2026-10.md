# Remaining dependency security correction (issue #157)

## December 14 shared-lock advisory follow-up

The complete shared-lock audit on main `7493f47` reports eleven advisories in
four packages, all published after the federation workflow last ran on main
(December 9). They surfaced on #536, whose `coop_substrate` change triggered
the workflow: `two-node-security` fails on `hpax` in the federation graph,
and `full-lock-audit` on all four. Release requirements are unchanged:

| Package | Affected lock | Corrected lock | Advisories |
| --- | --- | --- | --- |
| hpax | 1.1.0 | 1.1.1 | [EEF-CVE-2026-129527](https://osv.dev/vulnerability/EEF-CVE-2026-129527), [EEF-CVE-2026-139970](https://osv.dev/vulnerability/EEF-CVE-2026-139970), [EEF-CVE-2026-144493](https://osv.dev/vulnerability/EEF-CVE-2026-144493) |
| mint | 1.11.0 | 1.12.1 | [EEF-CVE-2026-134902](https://osv.dev/vulnerability/EEF-CVE-2026-134902), [EEF-CVE-2026-140329](https://osv.dev/vulnerability/EEF-CVE-2026-140329), [EEF-CVE-2026-142018](https://osv.dev/vulnerability/EEF-CVE-2026-142018), [EEF-CVE-2026-143856](https://osv.dev/vulnerability/EEF-CVE-2026-143856), [EEF-CVE-2026-144881](https://osv.dev/vulnerability/EEF-CVE-2026-144881), [EEF-CVE-2026-144982](https://osv.dev/vulnerability/EEF-CVE-2026-144982) |
| decimal | 3.2.0 | 3.2.1 | [EEF-CVE-2026-137152](https://osv.dev/vulnerability/EEF-CVE-2026-137152) |
| phoenix | 1.8.17 | 1.8.19 | [EEF-CVE-2026-121807](https://osv.dev/vulnerability/EEF-CVE-2026-121807) |
| plug | 1.20.4 | 1.20.6 (pulled by Phoenix 1.8.19) | none |
| websock | 0.5.3 | 0.5.4 (pulled by Phoenix 1.8.19) | none |

`mix hex.audit` reports no retired or advisory packages on the corrected
lock, both for the complete lock and for the staged federation graph. Each
archive's inner checksum, recomputed from `VERSION`, `metadata.config` and
`contents.tar.gz`, equals its lock record (Hex checks the outer checksum
against the registry on fetch).

Locally (Elixir 1.19 / OTP 27, PostgreSQL 16), the umbrella compiles with
`--warnings-as-errors`, and the apps that use these packages directly pass
their suites: biz_kit_identity 44 tests, commerce_core 9 properties
and 90 tests, dispatch 2 doctests and 133 tests, procurement_host 16,
restaurant_host 57, scf_host 67, spruce_goose 330, storefront_core 24, and
`scripts/test-federation-service.sh` (federation_core 17, federation_service
107, the production listener 1), all without failures. task_host reports the
same 43 failures (connection-pool timeouts and a Git 2.45+ requirement of
this container, which has Git 2.43) on the affected and the corrected lock
alike; the sets of failing tests are identical. A clean audit and these suites do not establish
runtime compatibility beyond what they exercise.

## December 3 Ash advisory follow-up

The hosted full-lock audit on main (Ash 3.38.1) reports three Ash advisories:
[EEF-CVE-2026-126333 / GHSA-82c8-2w33-xggc](https://osv.dev/vulnerability/EEF-CVE-2026-126333) (high; `forbid_if`/`authorize_unless`),
[EEF-CVE-2026-135701 / GHSA-85xv-49qm-66hh](https://osv.dev/vulnerability/EEF-CVE-2026-135701) (high; runtime checks on unselected attributes) and
[EEF-CVE-2026-137159 / GHSA-hg4m-9gg5-r5hj](https://osv.dev/vulnerability/EEF-CVE-2026-137159) (medium; atomic bulk update/destroy skip related read policies).

| Package | Affected lock | Corrected lock |
| --- | --- | --- |
| ash | 3.38.1 | 3.39.0 |
| igniter | 0.8.6 | 0.9.0 (pulled by Ash 3.39.0; build-time tooling only) |

Dispatch and SpruceGoose now require Ash `~> 3.39`. `mix hex.audit` on the
corrected lock reports no retired or advisory packages. Each archive matches
its Hex release checksum, and its inner checksum, recomputed from `VERSION`,
`metadata.config` and `contents.tar.gz`, equals the lock record:

| Replacement release | Archive SHA-256 (outer) | Recomputed inner checksum |
| --- | --- | --- |
| [Ash 3.39.0](https://hex.pm/api/packages/ash/releases/3.39.0) | `112793fd928151d4f4930b5a29744a14129b72008057d7f03e1763aaed4faa6c` | `b9895817f3faecdf14fca5abca3f36cada3052d8620dba3bf21f74a0056a45fd` |
| [Igniter 0.9.0](https://hex.pm/api/packages/igniter/releases/0.9.0) | `ee6c8db6d3ddfe95e3d86a3533c9bea724ec8b7d9fb84ade69e199ec1290544f` | `b8969fc6fc9204efe019d0931cb9f068e1ed067437895bdab8634c40447eacd1` |

Locally (Elixir 1.19 / OTP 27, PostgreSQL 16 with PostGIS), Dispatch passes
2 doctests and 669 tests including `integration`, and SpruceGoose passes 330
tests.

## November 24 shared-lock advisory follow-up

The earlier #446 head `9200bcdc` passed its full-lock audit with Ash 3.38.0.
Later on November 24, Hex published two additional affected ranges. The fresh
[audit at `d69c9881`](https://github.com/larsbx/biz-kit/actions/runs/45428177242/job/138565817774)
reports exactly these two findings:

| Package | Affected lock | Corrected lock | Advisory and affected range |
| --- | --- | --- | --- |
| ash | 3.38.0 | 3.38.1 | [EEF-CVE-2026-120299 / GHSA-rwmx-99mc-qr2x](https://osv.dev/vulnerability/EEF-CVE-2026-120299): `>= 3.24.0 and < 3.38.1`; keyword input fields reached trusted storage casting. Published November 24 at 13:13:20 UTC. |
| db_connection | 2.10.2 | 2.10.3 | [EEF-CVE-2026-133555 / GHSA-gmmq-fw75-wq46](https://osv.dev/vulnerability/EEF-CVE-2026-133555): `>= 1.1.0 and < 2.10.3`; forged stream `:log` options reached MFA callbacks. Published November 24 at 14:12:48 UTC. |

Only these two lock records change. Ash's fourteen dependency requirements
and DBConnection's Telemetry requirement are unchanged. DBConnection raises
its Elixir minimum from `~> 1.11` to `~> 1.12`, within the repository's tested
toolchains. Dispatch and SpruceGoose now require Ash
`~> 3.38 and >= 3.38.1`, retaining the existing major-version bound while
excluding the newly affected patch. No new direct DBConnection dependency is
introduced.

Both old and replacement package archives were checked against the official
Hex release metadata, and their inner checksums were independently recomputed
from `VERSION`, `metadata.config` and `contents.tar.gz`:

| Replacement release | Archive SHA-256 (outer) | Recomputed inner checksum |
| --- | --- | --- |
| [Ash 3.38.1](https://hex.pm/api/packages/ash/releases/3.38.1) | `ad594df16b9bde134530e5552a9f9293e96e78b9b9d7a04f73c369eb3fb9ee61` | `ffd5d589a6b40c5c4c22b546e0170ec3a265393aa63018e8ab21d33b85391c9e` |
| [DBConnection 2.10.3](https://hex.pm/api/packages/db_connection/releases/2.10.3) | `ff441940bfd9ef5cced632e0e36d4ac823abeb9cae2767203fb9b4ccd1bd83cb` | `9d641d9cb56ed7cd03d0f5520b64f023f8c9a2531944991c952aa38e8afd5405` |

Local Elixir 1.19 / OTP 27 formatting and lock-structure checks passed. An
isolated Hex 2.7.0 audit could not fetch registry records because its HTTP
connections were reset; it exited nonzero and provides no clean-audit evidence.
The corrected revision still requires a successful hosted full-lock audit.

The replacement releases also contain keyset handling and connection
checkout/deadline changes. Locked dependency installation, compilation and
runtime acceptance must therefore pass on the corrected revision; package
metadata and a clean audit alone do not establish runtime compatibility.
The audit prints its SARIF and returns its original exit status. No finding
is ignored, and the dated results below remain evidence for their original
revisions.

## November 23 shared-lock audit repair

The full-lock audit on main `d2756bb3` reported three advisories. Only these two
lock records change. Release requirements are unchanged:

| Package | Affected lock | Corrected lock | Advisory |
| --- | --- | --- | --- |
| phoenix | 1.8.16 | 1.8.17 | [EEF-CVE-2026-128361](https://osv.dev/vulnerability/EEF-CVE-2026-128361), [EEF-CVE-2026-129344](https://osv.dev/vulnerability/EEF-CVE-2026-129344) |
| phoenix_live_view | 1.2.13 | 1.2.15 | [EEF-CVE-2026-126334](https://osv.dev/vulnerability/EEF-CVE-2026-126334) |

Dependabot's `ea775f6d` moved Bandit to 1.15.0 (`~> 1.15.0`), so the production
listener's exact-version assertion now names 1.15.0. With these two changes,
the complete shared-lock audit reports no advisories.

## November 1 federation CI audit repair

On 2026-11-01, PR #226 head `68ffa46608428fc4e61bbe23c1dfa8e3f1baa1e5`
failed the federation workflow's full-lock audit. Its published SARIF
([run 41265211322](https://github.com/larsbx/biz-kit/actions/runs/41265211322))
identifies the four entries below. The two-node job independently stopped at
the reachable Bandit audit before running its Elixir acceptance suite; its
native Rust checks passed. These are dependency failures, not evidence of a
signed-profile verification failure.

| Package | Affected lock | First fixed lock | Advisory |
| --- | --- | --- | --- |
| bandit | 1.14.0 | 1.14.1 | [CVE-2026-116078](https://github.com/mtrudel/bandit/security/advisories/GHSA-pxjf-g536-7r93) |
| phoenix_html | 4.3.0 | 4.4.0 | [CVE-2026-117645](https://cna.erlef.org/cves/CVE-2026-117645.html) |
| assent | 0.3.1 | 0.3.2 | [CVE-2026-117656](https://github.com/pow-auth/assent/security/advisories/GHSA-9fr5-g44g-9526) |
| ssl_verify_fun | 1.1.7 | 1.1.8 | [CVE-2026-117666](https://github.com/deadtrickster/ssl_verify_fun.erl/security/advisories/GHSA-7gw2-hphm-c5px) |

Only these four lock records change. Release dependency requirements are
unchanged; package tarball SHA-256 values match the official Hex release API,
and inner checksums come from each verified tarball's `CHECKSUM` record.
No advisory is ignored and no audit failure is made informational. The
federation service also requires Bandit `~> 1.14.1`, and its production-listener
acceptance asserts that exact corrected lock version. The
historical October correction below remains evidence for its original revision;
its statement that Bandit remains 1.14.0 is superseded by this repair.
Locked resolution, full audit and actual federation tests must pass before
acceptance. This does not by itself establish production deployment.

Local verification on Elixir 1.19 / OTP 27 with Hex 2.6.0 reports zero
findings from the complete shared-lock SARIF audit after these four changes.
The locked federation dependency resolution and compilation pass. Hosted
umbrella and native two-peer acceptance remain separate checks at the PR head.

The local federation harness also passes: 17 core tests and a 107-case service
suite (2 test-mode skips: native gossip without an executable and the separately
run production-only listener). The production-compiled HTTPS listener passes
in its own run; native gossip remains unexecuted locally. The source retains its
loopback-override refusal and the corrected exact Bandit version assertion.

## October correction history

The baseline is Bandit correction `6d4d67b42858a7c88bdd2569ae0cbb588f8d9461`.
Its full shared-lock audit reported 13 advisories. This correction upgrades the
three affected **active** packages, upgrades AshSQL as required by AshPostgres,
and removes the unused req_llm lock entry. Bandit stays at 1.14.0.

| Package | Baseline | Corrected lock | Reason |
| --- | --- | --- | --- |
| ash | 3.35.0 | 3.37.2 | Fixed primary-key tenant upserts and limited through loads |
| ash_postgres | 2.15.1 | 2.15.2 | Fixed tenant scope on joins and skipped upsert rereads |
| ash_sql | 0.8.3 | 0.8.4 | Required minimum for AshPostgres 2.15.2 |
| jose | 1.11.12 | 1.11.13 | First fixed release for all eight reported JOSE findings |
| req_llm | 1.17.1, unused | Removed, not activated | Absent from dev/test/prod dependency graphs and application code |

Every other lock entry is preserved. Eatsbot, EatsbotCore and the Telegram
extension now require Ash `~> 3.37.2` and AshPostgres `~> 2.15.2`; their former
Ash patch constraint excluded the fix. There is no Kafka, Phoenix, AshAI or
other unrelated dependency upgrade in this correction.

## Advisory and first fixed version ledger

Primary sources inspected on 2026-10-27:
[Hex Ash](https://hex.pm/packages/ash/advisories),
[Hex AshPostgres](https://hex.pm/packages/ash_postgres/advisories),
[Hex JOSE](https://hex.pm/packages/jose/advisories),
[Hex req_llm](https://hex.pm/packages/req_llm/advisories).

| Advisory | Package / affected range | First fixed |
| --- | --- | --- |
| GHSA-g2h4-xp57-q863 | ash >=3.24.0, <3.37.1 | 3.37.1 |
| GHSA-vw7c-67pf-gh96 | ash >=1.22.0, <3.37.2 | 3.37.2 |
| GHSA-gr2r-f49c-9gm2 | ash_postgres >=0.38.0, <2.15.2 | 2.15.2 |
| GHSA-36hg-wwp2-fg8w | ash_postgres >=2.6.22, <2.15.2 | 2.15.2 |
| GHSA-6gxw-6f7r-cjr6 | jose >=1.2.0, <1.11.13 | 1.11.13 |
| GHSA-vwvr-f994-6j9j | jose >=1.3.0, <1.11.13 | 1.11.13 |
| GHSA-wfpv-qxp8-x5gm | jose >=1.0.0, <1.11.13 | 1.11.13 |
| GHSA-fpj2-9h59-32pp | jose >=1.5.0, <1.11.13 | 1.11.13 |
| GHSA-h4gx-8jq2-mfhc | jose >=1.10.0, <1.11.13 | 1.11.13 |
| GHSA-xvr2-gggj-h2pp | jose >=1.10.0, <1.11.13 | 1.11.13 |
| GHSA-3m45-vrpj-xmrq | jose >=1.7.7, <1.11.13 | 1.11.13 |
| GHSA-44hw-rpw9-mwg4 | jose >=1.0.0, <1.11.13 | 1.11.13 |
| GHSA-6vww-5m28-f26v | req_llm >=1.9.0, <1.29.0 | 1.29.0 |

## Exposure and boundaries

Dispatch uses attribute multitenancy on accounts, roles, devices, operations,
audit and fleet resources; role provisioning uses upserts. These dependency
fixes matter even when endpoint authentication is correct. Dispatch also imports
JOSE for issuer JWKS parsing and strict RS256 OIDC verification. Its configured
issuer/audience, algorithm restrictions, key refresh controls, tenant checks and
application authorization remain unchanged. No seller-home ledger or federation
publication authority is widened.

req_llm is an optional AshAI integration, not selected by this umbrella. The
baseline `mix deps` graph contains no req_llm in **dev, test or prod**; no
application source calls ReqLLM, and no ReqLLM application is built. Only its
stale lock record is removed, without activating a new LLM client or deleting
other unused lock entries. This does not claim a deployed instance was inspected
or that an incident did or did not occur. If the optional integration is later
activated, require req_llm >=1.29.0 and rerun real untrusted-CA/hostname refusal
checks before sending credentials over its WebSocket path. The full-lock audit
will reject reintroducing an affected version.

The current JOSE call path is RS256 OIDC; the new primitive tests additionally
exercise full AES-GCM authentication tags and exact ECDSA signature lengths.
They do not claim exhaustive independent reproduction of all eight JOSE issues.

## Gates and acceptance evidence

The **complete shared-lock** Hex audit is now a blocking CI step. Its SARIF is
still uploaded on failure. There are no ignored advisory IDs or informational
failure allowance. The former Decimal exception is removed from the governed
audit allowlist: it expired on 2026-10-08 and Decimal 3.2.0 is already outside
both published affected ranges. No acceptance expiry is extended. The governed
Hex 2.5.1 report/parser contract is preserved.

Required validation: locked resolution without mutation; clean complete-lock
audit; strict umbrella compilation; Dispatch/PostgreSQL integration and OIDC
checks; Eatsbot authentication/tenant tests; signed two-node HTTPS/adversarial
HTTP acceptance; production smoke; existing release, model, browser and
cross-repository client workflows. Exact accepted head, final checks and merge
commit are recorded in the introducing PR and issue #157.

The new PostgreSQL cases use transaction-local `pg_temp` tables and the actual
AshPostgres data layer. They cover cross-tenant primary-key upsert takeover,
single/bulk skipped-upsert scope, tenant-filtered many-to-many joins and a
limited through load with a deliberately unrelated target. They require the
existing PostGIS integration lane; compile-only or ETS results are not treated
as SQL acceptance. No production table or migration is added.

## Dependabot #145

At head `773716e173c6bea59393f998edd7cebf14a0c1ea`, hosted compilation fails because
KafkaEx 1.1.2 removed `KafkaEx.Protocol.Produce.Message`, used by
`Eatsbot.Extensions.Kafka.Driver`. That broader PR remains separate and must
preserve this security correction when refreshed. Its Kafka migration requires
its own behavior and acceptance work; a resolver success is not a compile pass.

A clean package audit and bounded regression suite do not prove the absence of
all vulnerabilities or authorize public deployment. The explicitly peered
federation pilot and its authority restrictions remain unchanged.

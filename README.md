# biz-kit

One Mix umbrella and one dependency lock for the Elixir core of the business
platform, with its release profiles in [docs/deploy.md](docs/deploy.md).
The domain apps below were imported with their full history, so `git log` and
`git blame` work under each directory, with `git subtree`.
The read-only `school_ops` curriculum and `bizops_kb` business reference apps
use version-pinned content snapshots: each records its upstream commit rather
than claiming a subtree history import.

The [Biz-kit ethos](docs/ethos.md) describes the principles that guide how
businesses work together through the platform.

[Economic simulation experiments](experiments/economic_simulation/README.md)
provide a separate Python laboratory for demand-first procurement, thin markets,
barter cycles and physical fulfillment risk. Versioned JSON scenarios/results,
paired policy runs and optional Mesa/NegMAS adapters form the interface boundary;
synthetic purchase exports use the existing Elixir pilot scorecard.

| App | Path | Imported from | Role |
| --- | --- | --- | --- |
| `keel` | `apps/keel` | `larsbx/keel` | Company-structure primitives: pure functions, no runtime |
| `coop_substrate` | `apps/coop_substrate` | `larsbx/coop_substrate` | Signed, append-only event ledger and capital accounts (Rust NIF via rustler) |
| `dispatch` | `apps/dispatch` | `larsbx/d-patch` (`central/` only) | Dispatch domain: participants, trips, loads, communications. Its server work continues here; d-patch keeps the clients |
| `task_host` | `apps/task_host` | `apps/spruce_goose`'s web layer | Sign-in (`/auth`), the task web view, its signed commands and the change feed, over the ledger ([decision](docs/architecture/2026-11-09-task-host.md)) |
| `spruce_goose` | `apps/spruce_goose` | `larsbx/sprucegoose` | The legacy orchestration writer and its CLI service, until decommission |
> **Eatsbot is retired as a separate product.** Its imported copy
> (`apps/eatsbot`, `apps/eatsbot_core`, `apps/eatsbot_extension_*`, imported
> from `larsbx/eatsbot` with `git filter-repo`) was removed in decommission R6;
> its history stays in git. Eatsbot is now `restaurant_host` (below), and its
> reusable rules live in MarketingCore, DispatchCore, CommerceCore,
> FulfillmentCore and SalesCore. See the
> [salvage and retirement plan](docs/architecture/2026-10-28-eatsbot-salvage-and-retirement-plan.md)
> and the [decommission checklist](docs/architecture/2026-11-07-eatsbot-decommission.md).

Shared apps developed in this umbrella:

| App | Path | Role |
| --- | --- | --- |
| `task_core` | `apps/task_core` | Dependency-free task/workflow rules and command admission |
| `research_core` | `apps/research_core` | Pure, inert FieldWitness narrator/community release-eligibility kernel (no live archive or funding) |
| `agent_core` | `apps/agent_core` | Dependency-free, agent/framework-neutral execution port and immutable execution-profile checks; no worker SDK or business writer |
| `commerce_core` | `apps/commerce_core` | Commercial pricing, merchant-scoped catalog projection and read-only Eatsbot adapter |
| `inventory_core` | `apps/inventory_core` | Pure scoped stock, reservations, transfers and deterministic replay (no live writer) |
| `order_core` | `apps/order_core` | Money-free order core: merchant-neutral lifecycle and placement (idempotency, one order per cart) |
| `scf_core` | `apps/scf_core` | Pure Algerian accounting under the Système Comptable Financier: chart, ledger, TVA/G50, bilan and compte de résultat |
| `scf_host` | `apps/scf_host` | The SCF accountant's console (French, Arabic, English) and JSON API; every écriture is a signed Log event (release `scf`) |
| `restaurant_host` | `apps/restaurant_host` | The rebuilt eatsbot's host: cash-only LiveView storefront and kitchen board over the signed Log |
| `restaurant_core` | `apps/restaurant_core` | Money-free restaurant layer: kitchen stages, signed-event admission and the pinned legacy order fixtures |
| `fulfillment_core` | `apps/fulfillment_core` | Cross-domain transport handoff protocol with Eatsbot/Dispatch adapters |
| `sales_core` | `apps/sales_core` | Tenant-scoped lead pipeline, consent and campaign planning rules |
| `biz_kit_identity` | `apps/biz_kit_identity` | Stable platform principals, authentication-provider adapters and revocable sessions |
| `biz_kit_cluster` | `apps/biz_kit_cluster` | Cluster membership and singleton coordination |
| `school_ops` | `apps/school_ops` | School domain: K–12 curriculum catalog, lesson/assessment review, and TaskCore-based staff workflows |
| `bizops_kb` | `apps/bizops_kb` | Read-only Johnny.Decimal business reference catalog, source verification, search and linked documents in Operations |

Mix requires umbrella directory names to equal OTP application names, hence
`coop_substrate` and `spruce_goose`.

Not included, by design: the Android, web and e2e clients of `d-patch`
(separate clients of this backend); `agent-runtime-platform` (Python and
Podman sandbox, reached through dispatch's Hermes adapter); `truck-shop` and
`spruce` (optional, see below). `bizops-kb` remains the source authoring
repository; its reviewed Markdown snapshot is included as reference content.

## Toolchain

- Elixir 1.19, Erlang/OTP 27
- Rust (for `coop_substrate`'s `canonical_v1` NIF)
- PostgreSQL 16; PostGIS for `dispatch`'s integration tier

## Quickstart: local accounting (SCF)

Algerian accounting under the Système Comptable Financier, on your own
machine: a console in French, Arabic (right-to-left) or English, and a JSON
API, over the signed ledger. Books
(`EVENTSTORE_*`) and pièces justificatives (`SCF_DATA_DIR`) stay local; see
[the SCF host decision](docs/architecture/2026-11-16-scf-host.md#local-first).
It needs the [toolchain](#toolchain) and a local PostgreSQL 16.

```sh
# 1. Where the books and pièces live (keep this directory, and back it up
#    together with the database).
export EVENTSTORE_USERNAME=postgres EVENTSTORE_PASSWORD=postgres EVENTSTORE_DATABASE=scf_eventstore
export SCF_DATA_DIR="$HOME/.local/share/biz-kit/scf"
export SCF_ENTITY=ma-sarl SCF_FIRST_YEAR=2026

# 2. Build the release.
MIX_ENV=prod mix deps.get --only prod
MIX_ENV=prod mix release scf --overwrite

# 3. With the server stopped: create the event store, then set up the book.
_build/prod/rel/scf/bin/scf eval 'ScfHost.ReleaseTasks.migrate()'
_build/prod/rel/scf/bin/scf eval 'ScfHost.ReleaseTasks.setup()'

# 4. Start it with the settings setup wrote.
set -a; . "$SCF_DATA_DIR/scf.env"; set +a
_build/prod/rel/scf/bin/scf start      # or `daemon`; `stop` to stop
```

Open <http://localhost:4090/login> (add `?lang=ar` or `?lang=en`; otherwise
the browser's language, then French) and sign in with the **console token**
that `setup` printed. It is shown once, and only its digest is stored. If you
lose it, stop the server, run
`_build/prod/rel/scf/bin/scf eval 'ScfHost.ReleaseTasks.rotate_tokens()'` for
new console and API tokens, and start again. To sign in with Google
Authenticator (or any TOTP app) instead of the token, stop the server, run
`_build/prod/rel/scf/bin/scf eval 'ScfHost.ReleaseTasks.enroll_totp()'`, add
the setup key it prints once, and start again. The console then takes the
6-digit code; wrong codes lock code sign-in for a doubling time (from one
minute up to a day), while the token keeps working. Use
Chromium or Firefox: the session cookie is `Secure`, which they honour for
`http://localhost`.

* `setup` is safe to rerun. It never re-issues tokens. It renews a lapsed
  accountant grant (`SCF_GRANT_DAYS`, default 365); the chapter key fence
  refuses a grant, renewal included, on a key another holder or another
  accountant id holds in the chapter (`key_not_separate`). `setup` then stops
  with the chapter and the book in place: remove
  `SCF_DATA_DIR/keys/scf_accountant.seed` and rerun it. One data directory
  holds one accountant seed, so it serves one accountant id per chapter. It
  refuses a chapter (`SCF_CHAPTER`, default `local`) that is governed by
  another key. Its signing keys are `0600` files in `SCF_DATA_DIR/keys`.
* The console offers the journal (with contrepassation), saisie d'écriture,
  balance générale, compte de résultat and bilan (with clôture), and the TVA
  position for the G50. Every écriture needs its pièce: the file is stored
  locally, and the ledger refuses an écriture whose pièce this machine does
  not hold.
* The API uses the **API token** as `Authorization: Bearer <token>`:
  `PUT /api/v1/pieces` (bytes, `x-content-sha256`), `POST /api/v1/commands`,
  `GET /api/v1/journal`, `GET /api/v1/statements?from=…&to=…` (or `mois=YYYY-MM`).
* Tests: `(cd apps/scf_core && mix test)` needs nothing. For
  `(cd apps/scf_host && mix test)`, first create the test event store with
  `(cd apps/coop_substrate && MIX_ENV=test mix event_store.create && MIX_ENV=test mix event_store.init)`.

The chart, TVA and closing rules have not yet been reviewed by an Algerian
accountant; check them before relying on the figures.

## Build and test

```sh
mix deps.get
mix compile

# Per app, from its directory:
(cd apps/keel           && mix test)
(cd apps/task_core      && mix test)
(cd apps/commerce_core   && mix test --no-start)           # pure arithmetic, no umbrella runtime
(cd apps/coop_substrate && mix test)
(cd apps/biz_kit_identity && mix test)
(cd apps/biz_kit_cluster  && mix test)
(cd apps/dispatch       && mix test)                      # unit tier
(cd apps/dispatch       && mix test --include integration) # needs PostGIS
(cd apps/task_host      && MIX_ENV=test mix ecto.create && MIX_ENV=test mix ecto.migrate && mix test)
(cd apps/spruce_goose   && MIX_ENV=test mix ecto.create && MIX_ENV=test mix ecto.migrate && mix test)
(cd apps/school_ops     && mix test)                        # no database required
```

dispatch's test database connects as the Postgres role `dispatch`; create it
(`create role dispatch login superuser;`) on a fresh cluster.

### Quickstarts

- [Operations quickstart](QUICKSTART_OPERATIONS.md): the local stack (ledger,
  task host, restaurant, Dispatch), the signed `mix` tasks that replace the
  `sprucegoose` CLI, artifact verification, releases and retiring a writer.
- [Procurement and Dispatch quickstart](QUICKSTART_PROCUREMENT.md): the
  packaged, Docker-only acceptance run.

### Eatsbot delivery verification quickstart

From the repository root, fetch the reviewed [delivery handoff PR #365](https://github.com/larsbx/biz-kit/pull/365) into your local object store. The runner tests the pinned commit by default and accepts an optional commit as its third argument.

```bash
git fetch origin refs/pull/365/head
export BEAM_IMAGE='<your Elixir 1.19.0 / OTP 27.3.4 build image>'
bash scripts/eatsbot-delivery-checks/run.sh . baseline
bash scripts/eatsbot-delivery-checks/run.sh . launch
bash scripts/eatsbot-delivery-checks/run.sh . quint
```

- `baseline` runs the order, fulfillment, restaurant, signed-ledger and host suites. `launch` probes checkout without a working Dispatch service and a pickup report received after cancellation. Expect `launch` to exit nonzero on the pinned revision because it reproduces the two launch blockers.
- Both runtime modes require Docker, an image with Bash, Git, Elixir 1.19.0, OTP 27.3.4 and native build tools (including Rust/Cargo), and access to Mix dependency sources. They use disposable PostgreSQL 16 with no published port and synthetic orders and signing keys. Set `POSTGRES_IMAGE` to override `postgres:16`.
- `quint` runs the checkout's formal coverage script. It requires Python 3, Quint and a working Apalache backend on the invoking machine.

### Historical import validation

[PR #1](https://github.com/larsbx/biz-kit/pull/1), merged on October 9, reported
these results on Elixir 1.19.0 / OTP 27.3.4 / PostgreSQL 16 + PostGIS 3 at
import head `343175fc580590311fbe184b7cb550076c2738a7`. These are historical
counts, not the current suite size or a fresh validation run.

| App | Result |
| --- | --- |
| keel | 84 tests, 8 properties, 0 failures |
| coop_substrate | 282 tests, 8 properties, 1 doctest, 0 failures |
| dispatch (with integration tier) | 261 tests, 2 doctests, 0 failures |
| spruce_goose | 523 tests, 0 failures (8 `:separate_sessions` excluded by default) |

Current checks are defined in [Consolidation](.github/workflows/consolidation.yml),
[Portal authentication acceptance](.github/workflows/portal-auth-acceptance.yml)
and [Location cross-repository acceptance](.github/workflows/location-cross-repo-acceptance.yml).
Use the run for the revision being evaluated; a passing unit tier does not
establish integration, production deployment or complete writer cutover.

## Deploying

The root [mix.exs](mix.exs) defines both profiles from the same source and lock:

| Release | Includes | Build |
| --- | --- | --- |
| `orchestration` | Ledger, identity, cluster, the task host and SpruceGoose; excludes Dispatch | `MIX_ENV=prod mix release orchestration` |
| `biz_kit` | The above plus Dispatch and Keel | `MIX_ENV=prod mix release biz_kit` |
| `scf` | Ledger and the SCF accounting host; see the [quickstart](#quickstart-local-accounting-scf) | `MIX_ENV=prod mix release scf --overwrite` |

[docs/deploy.md](docs/deploy.md) describes settings, migration limits and
`scripts/release-smoke.sh`, which builds, boots and exercises `orchestration`.
Building the full profile is not evidence that the imported databases or
production writers have been consolidated.

## Configuration

- `config/config.exs` imports each app's own `apps/<app>/config/config.exs`,
  which in turn imports its per-environment files.
- `config/runtime.exs` is the shared, release-aware runtime entry point.
  `RELEASE_NAME=orchestration` skips Dispatch's production requirements;
  the full `biz_kit` profile also requires Dispatch's configuration.
  SpruceGoose's isolated runtime tests use inert peer settings
  (`SpruceGoose.UmbrellaRuntime`); those fixtures are not deployment evidence.
- Dispatch and SpruceGoose still read shared `DATABASE_URL`, `POOL_SIZE` and
  `SECRET_KEY_BASE` variables. Dispatch listens on `PORT` (4000), the task
  host on `TASK_HOST_PORT` (4001). Their conflicting tables and migration histories
  prevent a safe shared-schema deployment. Isolation is a migration boundary;
  the selected destination is one reconciled database, not permanent separate
  authorities. See the [database contract](docs/architecture/2026-10-11-single-source-of-truth.md#commands-and-projections)
  before changing connection targets or assuming a shared transaction.

## Merge decisions

- One root `mix.lock`, seeded from the apps' locks (newest version wherever
  they differed) so that resolution moved as little as possible.
- `dispatch`: `ash_authentication ~> 4.0` became `~> 5.0-rc` to match
  `spruce_goose`. dispatch declared the dependency but used none of it.
- The imported eatsbot apps, their dependency alignments and the vendored
  `telegex` they needed were removed with them (decommission R6).
- `config/runtime.exs` gates each app's production section on the release that
  ships it (`RELEASE_NAME`), so no release needs another's secrets.
- `dispatch` signs with the ledger's scheme (`coop_substrate`, code only), and
  its OpenAPI contract is `apps/dispatch/contracts/openapi.json` — the
  d-patch field app's DTOs are held to a copy of it.

## Next steps

Retiring the two legacy products. Owner steps need a shell on, or
credentials for, systems this repository cannot reach.

**Eatsbot**: done in code. `restaurant_host` serves it, and the imported apps
were removed in R6 ([checklist](docs/architecture/2026-11-07-eatsbot-decommission.md)).
The remaining steps are the owner's:

1. Activate the `adder-ws` deployment: set the repository variables
   `ADDER_WS_CD=true` and `ADDER_WS_CD_ACCEPTANCE=v1` ([adder-ws CD](docs/adder-ws-cd.md)).
2. Destroy the old Fly app (`fly apps destroy eatsbot`), then revoke its Fly
   tokens and the `FLY_API_TOKEN` and `FLY_API_TOKEN_SSH` secrets.
3. Archive `larsbx/eatsbot`.

**SpruceGoose**: moving Mama's authority to the ledger, step by step in the
[handover](docs/architecture/2026-11-24-sprucegoose-mama-handover.md).

| Step | State | Next |
| --- | --- | --- |
| M0 inventory | Script ready ([`sprucegoose-mama-readonly.sql`](scripts/sprucegoose-mama-readonly.sql)) | Owner runs it on Mama and records the output |
| M1 target | Waiting on the host | Owner names the S1 host; deployment files follow |
| M2 import rehearsal | `mix coop.legacy_import`: tasks with attested state, and hierarchy (decision S2a) | Assign project owners, import a frozen Mama dump on the target, compare with M0 and the parity report |
| M3 consumers | `mix coop.task` and its focused tasks, with tests | Confirm nothing an operator needs is CLI-only |
| M4 worker | `verify_artifact` on the ledger (`CoopSubstrate.Derivations`) | Set `COOP_DERIVATIONS_CHAPTER` on the M1 host to run the scheduler; Mama's open permits arrive with M2 |
| M5 switch | Archive, preflight and fence commands ready | Owner: stop writes, archive, fence Mama's database |
| M6 retire | After M5 | Remove `apps/spruce_goose` and archive `larsbx/sprucegoose` |


### Configurable operations workspace

`/operations` in `task_host` provides Today, Upcoming, active work, evidence
review, closed tasks and workflow templates over authorized canonical project
views. Configure the title, timezone, workspace labels, categories and exact
project mappings with `TASK_HOST_OPERATIONS_CONFIG`; see
[the operations MVP contract](docs/architecture/2026-11-09-configurable-operations-mvp.md)
and [example configuration](config/operations.example.json).
This first increment reuses existing signed task actions. Assignment, recurring
execution and purchasing additions remain later stages of the documented MVP.

### Business knowledge inside Operations

Open **Knowledge** from `/operations`, or visit `/operations/knowledge`, to
browse the 216 imported business reference documents by Johnny.Decimal area
and category. Search the text, follow internal links, and inspect each
document's source revision. Access uses the existing Operations session and
workspace gate.

The catalog is a shared reference library. Importing a procedure does not
approve it as an SOP, create a task, send a message, or run an agent. The
**Office assistant onboarding** workflow preview adapts procedures `24.12` and
`24.12d` into eight tasks with dependencies, completion criteria and exact
source pins. Governance may explicitly adopt its reviewed manifest through the
existing signed workflow controls; operator run creation remains a separate step.

Source: `larsbx/bizops-kb` at
`8749d8db1abd3145b22c6a27da2cc49a41c303fe`, including the revised October 30
source-custody decision for the SpruceGoose migration. The import retains
source bytes, stable IDs, and an offline Git commit/tree proof. For update and
verification commands, see [the catalog README](apps/bizops_kb/README.md) and
[the integration contract](docs/architecture/2026-11-14-bizops-kb-catalog.md).
For source-bound workflow adoption, see
[the workflow increment](docs/architecture/2026-11-14-bizops-kb-workflows.md).

**Project knowledge** also populates automatically from completed tasks with
accepted evidence and currently adopted workflows. Drafts enter a project
review queue; an administrator's signed approval makes the exact reviewed
revision eligible for suggestions beside Operations tasks and workflows.
Rejections persist, changed sources require another review, and withdrawals
remove suggestions. Workspace cards link to the queue and show its counts.
Company-derived knowledge retains the project's access controls and is not
published into the shared reference catalog. See
[automatic population and approval](docs/architecture/2026-11-14-project-knowledge.md)
for source eligibility, review semantics and API boundaries.

[docs/roadmap.md](docs/roadmap.md): one page for what comes next in each area
and module, the gates to a minimum viable product on a network, the owner
decisions they wait on, and every open issue by area. Earlier dated sections
are in [docs/roadmap-history.md](docs/roadmap-history.md).

## Consolidation direction

The target is [one source of truth](docs/architecture/2026-10-11-single-source-of-truth.md):
one signed business-event ledger, one command admission path, one principal
registry, and one PostgreSQL database. Task, dispatch, ownership, and economic
views become rebuildable projections. Domain rules remain organized in modules.

`CoopSubstrate.Log` / `eventstore` already backs the delivered common-ledger
task path. The AshEvents notes spike and dependency are retired; that spike was
not SpruceGoose's task ledger. Its separate PostgreSQL `certified_events`
shadow history and its live domain-row writer are different mechanisms whose
retirement remains part of cutover. Permanent cross-ledger bridges are outside
the target.

The [roadmap](docs/roadmap.md) places the project in consolidation step 3,
inside an isolated instance. Task execution/completion and retained task rules
are implemented there. The production writer has not been switched; Dispatch,
Keel ownership and the remaining orchestration writes still need migration.
The architecture's [current boundaries](docs/architecture/2026-10-11-single-source-of-truth.md#delivered-work-and-remaining-boundaries)
and [cutover criteria](docs/architecture/2026-10-11-single-source-of-truth.md#cutover-proof-and-completion)
separate delivered code from production acceptance. Optional `truck-shop` and
`spruce` imports remain outside this consolidation work.

The [October 9 comparison](docs/architecture/2026-10-09-integration-decisions.md)
retains the implementation evidence and tradeoffs; its recommendation to retain
independent authorities is superseded. The selected contract also makes explicit
[transaction/replay](docs/architecture/2026-10-11-single-source-of-truth.md#commands-and-projections),
[ownership admission](docs/architecture/2026-10-11-single-source-of-truth.md#keel-ownership-admission)
and [signature, checkpoint and identity guarantees](docs/architecture/2026-10-11-single-source-of-truth.md#signatures-identifiers-and-identity).

## Buzz workspace integration

The [first Buzz task stage](docs/architecture/2026-10-11-buzz-task-workspace.md)
introduced an internal signed-proposal boundary and scoped, replayable task
cards with Definition of Done provenance. Its proposal-only scope describes
October 11; subsequent stages added evidence review and completion below.
That initial boundary did not deliver network integration or a Buzz client UI.
Employees, members and agents use explicit scoped grants; chat/channel access
does not confer business authority.

The [DoD evidence/review stage](docs/architecture/2026-10-11-dod-evidence-review.md)
adds immutable criteria revisions, digest-linked evidence submissions and
independently scoped reviewer grants/decisions on the same ledger. Reviews bind
to exact revisions and submissions; acceptance does not complete the task.

The [artifact custody stage](docs/architecture/2026-10-12-artifact-custody.md)
adds scoped verified receipts using the existing out-of-log store and common
ledger. V2 evidence binds those receipts; availability and review acceptance
remain distinct from authorized completion.

The [queued/ready rehearsal stage](docs/architecture/2026-10-14-ledger-task-readiness.md)
adds governance-defined prerequisites, personal SOP acknowledgments, and scoped
operator transitions from committed ledger state. The later
[execution stage](docs/architecture/2026-10-19-execution.md) adds start,
evidence, independent review and authorized completion; the
[retained task rules](docs/architecture/2026-10-20-sprucegoose-salvage.md) include
todo completion gates, predecessor-cycle rejection and monotone SOP versions.
These delivered stages do not establish production writer fencing or cutover.

## School operations

[`school_ops`](apps/school_ops/README.md) is a **peer domain app** within
biz-kit, following the same pattern as Dispatch and other domains. It shares
TaskCore's tasks, dependencies, Definition of Done, evidence/review and workflow
planning and relies on the platform's identity, scoped grants and signed ledger
for admitted changes. School-specific features include a stable-ID curriculum
catalog and a Grade 2 staff workflow for scope, resources, lessons, assessment
readiness and weekly planning. These are additions to common task management,
not a separate task manager or a project migration.

Reviewed K–12 curriculum content is bundled at a pinned source commit;
Trivium/Quadrivium pedagogical decisions, source IDs and distinct material
readiness rules remain intact. No private learner records or independent writer
are introduced. The first workflow is a **pure proposal**, not an authorized
task-run or deployed school portal. See
[the SchoolOps domain contract](docs/architecture/2026-10-23-school-ops.md).

## Composable business capabilities

[Modular business platform decision](docs/architecture/2026-10-24-modular-business-platform.md):
biz-kit maintains shared technical and business capabilities, while Eatsbot,
d-patch and SchoolOps remain independently evolvable domain products. The initial reusable capabilities are:
[CommerceCore](apps/commerce_core/README.md) (price arithmetic, merchant-scoped
catalog rules and Eatsbot read-only projection adapter),
[InventoryCore](apps/inventory_core/README.md) (stock/reservations/replay),
[FulfillmentCore](apps/fulfillment_core/README.md) (commerce-to-transport
handoff contract), and [SalesCore](apps/sales_core/README.md) (opportunities,
marketing-consent decisions and candidate campaign planning).

**These are portable rules and adapters, not deployed inventory/CRM/marketing
services or a production fulfillment cutover.** Existing Eatsbot, Dispatch,
and school operational writers remain in their existing contracts. Signed
admission, persistent authorization, consumer E2E tests and writer parity
remain separate obligations. See issues [#81](https://github.com/larsbx/biz-kit/issues/81),
[#82](https://github.com/larsbx/biz-kit/issues/82),
[#83](https://github.com/larsbx/biz-kit/issues/83), and
[#84](https://github.com/larsbx/biz-kit/issues/84).

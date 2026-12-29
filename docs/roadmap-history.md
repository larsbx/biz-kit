# biz-kit roadmap history

The [roadmap](roadmap.md) was consolidated on 2026-12-29 at main `854fed2`.
This file keeps the roadmap as it stood before then, unchanged below the line,
so its dated sections, evidence and links stay citable. Where it disagrees with
the roadmap, the roadmap is current.

---

# biz-kit roadmap (before 2026-12-29)

## Open work — reconciled 2026-12-09

Issue triage against main `73e1451`: each open issue was checked against code
and merged PRs, not its checkboxes. This section supersedes the dated "Next"
lists below where they disagree.

Closed in this pass: #101 and #244 (legacy Eatsbot retired by #426); #259,
#265 and #273 (delivered and green on main); #125 (historical; a residual
offline-precondition flake in the d-patch harness remains); #131 and #136
(deferred by #304/#308); #321 (#505 and #511 clear the hex advisories, and
`full-lock-audit` is blocking with no ignores).

### Unblocked engineering

| Track | Delivered | Next | Size |
| --- | --- | --- | --- |
| Schema-driven UI (#460) | U1 inventory #461, coverage gate #469/#478, descriptor pilot #462, generated AgentCore candidates #465 | U3: descriptor bindings so coverage items become `mapped` (0 of 1206 today), then a TaskHost list/detail pilot with one signed command | L |
| Commerce catalog (#81) | `CommerceCore` catalog and tax; one signed product wire (`bizkit.catalog.product.v1`) for group-buy sellers (`CommerceCatalogProductPutV1`, #515), standalone merchants (governance-granted catalog key, `CommerceCatalogGrantedV1`, held by the chapter key fence) and restaurants (`RestaurantCatalogProductPutV1`, device `catalog` grant, replaces the signed menu per merchant) | Host operator path for catalog products; procurement as a consumer; group-buy tier discounts (#514) | S |
| Inventory reservations (#82) | `InventoryCore`, signed group-buy stock admission | Reserve restaurant stock atomically with order placement; crash and concurrency test. After #81 | M–L |
| Commerce–Dispatch (#83) | Restaurant checkout to courier delivery #402, outage/cancel #457 | Hosted two-release acceptance with a signed Dispatch receipt; Dispatch rows on the ledger (overlaps #161) | M |
| ExtensionV1 host (#225) | Registry #252, release lock #260, upgrade preflight #266, startup pins #358; [ledger-admitted activation](architecture/2026-12-23-extension-activation.md), enable/disable, upgrade and rollback | Switch Dispatch on (owner decides when); E1: health and process lifecycle. Blocks #239 and ADR #508 | L |
| Tenant isolation (#233) | T0 inventory and Dispatch fixes #234 | Re-run `tools/tenant_inventory.py` now that Eatsbot is gone; T2 RLS plan | S, then L |
| Proof Bank (#237 → #238) | Formal layer: #324, #466, #470, module induction | B1 wire contracts (`IdeaV1`, `InterviewV1`; the approved form is [`domain-spec.v1`](architecture/2026-12-22-domain-spec-v1.md), its [signed approval](architecture/2026-12-23-specification-approvals.md) is delivered); map remaining B2 onto `formal/link/link.py` | L / M |
| Inventory proofs (#248) | Bounded two-location refinement #285 | N locations and multiple holds; crash/persistence faults | L |
| Platform alignment (#161) | Cursor/replay #159/#160/#162–#170, admin race #234 | Rewrite as an index of the per-cutover issues | S |

### Waiting on owner decisions

| Decision | Issues held |
| --- | --- |
| Pilot metro and category, 5–10 merchants, nonbinding terms | #308 → #304, #302 |
| Legal form of the $250 producer capital, bylaws, tax | #328 |
| Legal effect and classification of ledger-first clearing | #290 |
| Approve SchoolOps private-practice interfaces and pin a revision | #300 |
| Escrow/custody provider; whether group buys stay in scope | #143 → #137 |
| Domain reviewers sign requirement revisions | #242 |
| Accept ADR #508 and its open questions; Mojo/MAX scope | #240 (also needs #239, #225) |
| Required checks and estate onboarding (`ESTATE.toml`) | #245 |
| Hosted agent backend and credentials | #92 |
| Lawful basis and jurisdiction rules for consent | #84 |
| Keep or defer federation now that #308 makes it optional | #115, #153 |
| Destroy the Fly app, revoke `FLY_API_TOKEN*`, archive `larsbx/eatsbot`, set `ADDER_WS_CD` | #176 |

Hawala: draft hawala-core#62 (private Plaid/Teller sandbox reads) is green on
main and covers most of hawala-core#63; enrollment placement and sandbox
credentials are owner decisions. hawala-core#59 (bank provenance and ZK) waits
on a proof-system and provenance choice.

## Legacy retirement — reconciled 2026-11-23

This is the current retirement status. Older dated sections below retain
their historical implementation context; they do not reopen superseded owner
decisions or establish a production cutover.

| Scope | Delivered source | Next evidence |
| --- | --- | --- |
| SpruceGoose retained orchestration | Task host, native sessions, hierarchy, `TaskBlueprintAppliedV1`, signed task rules; archive export, verified preflight and writer fence; read-only task parity report against the ledger (#467) | Production owner backfill, explained parity, quiesced final history, durable verified copies, outbox disposition, fence and post-fence replay |
| Standalone Mama | Existing source/authority history; an earlier Evergreen-to-Mama migration | New Mama-to-Biz-kit consumer/authority succession and verified-retirement record; the old migration is not this cutover |
| Legacy Eatsbot in Biz-kit | #426 removes the five legacy apps/release and serves `restaurant_host`; #348/#349/#378 retain selected commerce/delivery paths; #402 delivery fixture merged | Observe actual replacement host revision/health; finish host/CD acceptance |
| Standalone Eatsbot | eatsbot #41 removes main's Fly deployment files | Cloud app/database disposition if present, credential revocation, restricted retention and read-only repository archival |

Use the [SpruceGoose checklist](architecture/2026-11-06-sprucegoose-decommission.md),
[Eatsbot checklist](architecture/2026-11-07-eatsbot-decommission.md), and
[cutover acceptance runbook](architecture/2026-11-23-retirement-cutover-acceptance.md).
The runbook includes strict archive preflight and a Mama succession template.
No operational cutover is recorded by this source update.

Owner decisions remain in force: SpruceGoose `Revise` is dropped; task text
stays as created and a change is a new task or change suggestion. The task
host owns rehosted web/auth surfaces, with native sessions preserved in
`biz_kit_identity`. Discarded boards, inbox, deployment and runtime-shadow
domains are not rebuilt. Eatsbot starts empty, drops GraphQL and Telegram,
and keeps Biz-kit accounts, signed menu editing and CommerceCore discounts.
Its owner-confirmed disposable `adder-ws` stack needs no archive/drain;
this exception does not apply to an uninspected legacy copy with real data.

## Dispatch spatial workspace and minimal stack — 2026-11-11

The accepted [God's Eye View integration roadmap](plans/2026-11-11-dispatch-spatial-workspace.md)
selects one spatial workspace over authorized Dispatch observations and existing
business commands. **Owner clarification: the earlier auxiliary stack was
proposed, not implemented.** The plan avoids building unnecessary components;
there is no six-to-four-to-two service retirement sequence.

GEV-00 through GEV-08 cover requirements and the minimal profile, the spatial
contract and proof obligations, fleet layer, complete queries/planning, admitted
actions, context, history/handoff and deployment acceptance. Use suitable hosted
tiles/geocoding; add Traccar, local cartography, a routing engine or an optimizer
only when the selected workflow requires them. Existing Dispatch storage,
native collection and the separate assignment-ledger migration keep their
current contracts.

Implementation remains pending. The first target is an authorized fleet view
with freshness, accuracy, record links, revocation clearing and location-demand
cleanup, built directly on the selected minimal architecture.

## Priority: multi-organization tenant isolation — 2026-11-01

The [tenant-first architecture and acceptance contract](architecture/2026-11-01-multi-organization-tenancy.md)
and [tracking issue #233](https://github.com/larsbx/biz-kit/issues/233)
place organizational isolation ahead of optional provider and network expansion.
**WorkOS feature expansion and NetBird integration are deferred**; do not
remove the existing WorkOS sign-in adapter. WorkOS organization/permission
records are not a business-authority source, and NetBird connectivity would
not enforce tenant isolation.

The [partial T0 source review](architecture/2026-11-01-multi-organization-t0-source-audit.md)
records unscoped legacy Eatsbot/SpruceGoose models as shared-tenant rollout
blockers at that revision. Main subsequently removed the five legacy Eatsbot
applications; the historical audit is not a current application inventory. The standalone tenancy inventory workflow emits an exact-source
review queue, not authorization proof. The first Dispatch implementation also
refreshes user/participant/organization status before held-actor operations
and locks actor role, participant, user, organization and role definition
inside administrative mutations. Two-connection revocation/suspension tests
are added, but hosted acceptance is still unverified.

The stages are: **T0** ownership and unsafe-query inventory; **T1** verified,
non-unioning acting context on web/native/stream/job/extension paths; **T2**
Ash, raw SQL, PostgreSQL and hosted integration isolation; **T3** explicit
partner sharing and domain-owner admission; **T4** signed portability to an
independently governed home, with single-writer fencing. The first Dispatch
slice adds organization-qualified role labels and checks organization
lifecycle during role selection/revalidation. It does not establish T2/RLS,
production cutover or cross-home federation.

## Proof Bank application foundry — 2026-11-01

The [Proof Bank B0 rollout](architecture/2026-11-01-proof-bank-rollout.md)
introduces a standalone-portable, **inert** `ProofBankCore` that compiles
structured interview answers, requirements, and pending proof obligations with
strict references. It does **not** certify mathematical claims, authorize
extensions, install applications, or create business writers.

The [B0 scaffold PR #236](https://github.com/larsbx/biz-kit/pull/236)
remains review/CI-gated. The phased implementation issues are:
[B1 member interviews and approvals #237](https://github.com/larsbx/biz-kit/issues/237),
[B2 checker and evidence #238](https://github.com/larsbx/biz-kit/issues/238),
[B3–B4 agent implementations and two-domain conformance #239](https://github.com/larsbx/biz-kit/issues/239),
and [B5–B6 marketplace and optional GPU #240](https://github.com/larsbx/biz-kit/issues/240).
Reuse the versioned ExtensionV1 manifest under review in PR #224; do not
introduce a second extension loader or bypass existing signed admission.

**Internal-first adoption precedes third-party app generation.**
[PR #241](https://github.com/larsbx/biz-kit/pull/241) (stacked on #236)
seeds draft Proof Bank baselines for the platform and all 29 umbrella apps,
with app-inventory drift checks. All 30 records require owner review and remain
unverified/inert. First reconcile platform identity and admission, Dispatch,
Inventory and Hawala boundaries before opening the marketplace.
See [first-party adoption](architecture/2026-11-01-proof-bank-first-party.md).
The [source-grounded characterization audit](proof-bank/characterizations/v1/README.md)
tracks actual application surfaces, test leads and known gaps before formalization.

## Halaqa federation over Iroh — updated 2026-11-01

The [native federation boundary](architecture/2026-10-31-halaqa-iroh-federation-boundary.md)
records F0–F5: offline conformance, Halaqa owner decisions, independent
verification, native delivery with application HTTP disabled, domain admission
and optional ActivityPub HTTP compatibility. The experimental implementation is
in [PR #229](https://github.com/larsbx/biz-kit/pull/229); Halaqa owns its proposed
semantic contract in [`halaqa.io`](https://github.com/larsbx/halaqa.io/tree/main/spec/federation).

**Implemented and tested, with production authority disabled:** pinned signed
draft-2 has 74 synthetic cases (8 signature-valid, 66 refused), independently
checked by Python/OpenSSL, Elixir/OTP and Rust/dalek. PostgreSQL retains original
sender intent, receiver receipts and immutable same-ID conflicts. Pinned direct
and TLS-verified relay-only Iroh exchanges recover retained receipts after a
lost reply and native restart without redelivery. The operator runner requires
clean exact-revision sources, checks the reviewing checkout's Git HEAD and
records binary/relay-CA hashes; rehearsal reports cannot claim a verified
checkout. Neither source hashes nor endpoint keys attest binary build or
independent-host provenance.

At implementation head
[`82a57e5e26f68fcfed71685493bca49a5a447909`](https://github.com/larsbx/biz-kit/commit/82a57e5e26f68fcfed71685493bca49a5a447909),
62 Python checks and 6 Rust transport tests passed locally; the preserved
independent Rust verifier has 19 tests. All six associated hosted PR workflows
completed successfully, including
[Halaqa conformance](https://github.com/larsbx/biz-kit/actions/runs/41308159312)
and [Consolidation](https://github.com/larsbx/biz-kit/actions/runs/41308159292).
These results cover synthetic fixtures and a one-host rehearsal, not a
production cutover or independently administered installations.

**Next: actual two-host acceptance (F3 remains open).** Follow the
[executable handoff](architecture/2026-11-01-halaqa-two-host-acceptance.md):

1. Identify two independently administered test hosts and a controlled,
   endpoint-allowlisted relay. Record host/administration provenance, the relay
   URL and its trusted CA certificate. No Halaqa host targets or relay have
   been selected; unrelated existing deployment hosts are not implied targets.
2. Run sender and receiver roles from clean checkouts of the same reviewed
   revision. Retain both public reports and operator observations showing
   actual relay traffic, zero direct-IP sockets, lost-reply/native-restart
   recovery and exactly one delivery of the original intent.
3. Compare the reports in a clean reviewing checkout and review the separate
   host evidence. The runner deliberately returns
   `PAIR_CONSISTENT_HOST_PROVENANCE_UNVERIFIED`; different labels, keys,
   processes or databases alone cannot close the host-provenance obligation.

Actual identity succession, current revocation/disclosure sources, envelope
refresh, supervised production Elixir adapters and canonical domain admission
remain F1/F2/F4 obligations. A signed fixture or operational retention receipt
confers no governing, business or financial authority. No production migration,
business writer or HTTP ActivityPub gateway is activated.

## Existing consolidation roadmap

Updated 2026-10-22 (security audit priorities and Slice 1 status). The direction is
[one source of truth](architecture/2026-10-11-single-source-of-truth.md):
one signed business-event ledger, one command admission path, one principal
registry and one PostgreSQL database. Task, dispatch, ownership and economic
views become rebuildable projections. The task and workflow rules are a
dependency-free core that other applications vendor
([task core](architecture/2026-10-20-task-core.md)).

The consolidation order (step 1 is done) is:
1. retire the notes spike;
2. take one task transition end to end;
3. move the whole orchestration write surface;
4. move dispatch and ownership;
5. finish cutover and delete the old writers.

The project is in step 3, within an isolated instance. The production writer
has not been switched.

## Delivered

**The common ledger's task lifecycle**
- [First task command](architecture/2026-10-11-first-ledger-task-command.md),
  [Definition of Done, evidence and review](architecture/2026-10-11-dod-evidence-review.md),
  [artifact custody](architecture/2026-10-12-artifact-custody.md),
  [queued and ready](architecture/2026-10-14-ledger-task-readiness.md).
- [Execution: start, evidence, review, complete](architecture/2026-10-19-execution.md),
  [cancel and reopen](architecture/2026-10-19-cancel-reopen.md).
- [Timing and agent suggestions](architecture/2026-10-18-task-timing-and-suggestions.md),
  [delegated changes](architecture/2026-10-18-task-delegation.md).

**People, devices and administration**
- [Identity](architecture/2026-10-18-identity.md),
  [device enrolment](architecture/2026-10-19-device-enrolment.md),
  [device revocation](architecture/2026-10-19-device-revocation.md),
  [revoking one's own devices](architecture/2026-10-19-own-devices.md).
- [Administration in the view](architecture/2026-10-19-administration.md),
  [every project of a chapter](architecture/2026-10-19-chapter-projects.md),
  [offboarding](architecture/2026-10-19-offboarding.md),
  [offboarding from a chapter](architecture/2026-10-19-chapter-offboarding.md).

**The web view**
- [Change feed](architecture/2026-10-18-change-feed.md),
  [deciding on suggestions](architecture/2026-10-18-decide.md),
  [editing before accepting](architecture/2026-10-19-amend.md),
  [lifecycle steps](architecture/2026-10-19-lifecycle.md),
  [uploads](architecture/2026-10-19-uploads.md),
  [the view follows the ledger](architecture/2026-10-19-live-view.md).

**Operations**
- [Cluster](architecture/2026-10-19-cluster.md),
  [rate limits](architecture/2026-10-19-rate-limits.md),
  [durable evidence quota](architecture/2026-10-20-durable-quota.md).

**Task and workflow core**
- [Task core](architecture/2026-10-20-task-core.md): the rules as a vendorable
  app behind host ports, sharing one lifecycle contract and DAG with
  SpruceGoose.
- [Hierarchy and blueprints](architecture/2026-10-20-hierarchy-and-blueprints.md):
  roadmaps and workflows as a reviewed, source-pinned document. A workflow
  run creates its tasks with their Definitions of Done and predecessors.
- [Workflows in the view](architecture/2026-10-20-workflow-view.md): list a
  project's workflows and run one from the page.
- [Readiness for a workflow run](architecture/2026-10-20-run-readiness.md):
  governance defines a run's readiness in one signed batch. With this, a run
  can go from blueprint to completion outside the tests.
- [What the ledger keeps from SpruceGoose](architecture/2026-10-20-sprucegoose-salvage.md):
  todos that gate completion, no predecessor cycle across a project, and
  SOP versions that never go back.

**Dispatch**
- [Capability document](architecture/2026-10-20-dispatch-capability-document.md):
  `GET /v1/role-capabilities` signs what dispatch offers a role assignment
  with the ledger's scheme (Ed25519 over canonical bytes); the d-patch field
  app verifies it against a pinned key and gates its status screen on it.
  `GET /v1/me/role-assignments` lists the assignments a principal may select.
- [Native sign-in](architecture/2026-10-21-native-sign-in.md): an app signs in
  through the system browser (RFC 8252, PKCE) and gets a biz-kit session as a
  bearer token; dispatch's `/v1` accepts it (`BizKitSession` verifier).
- [Device keys](architecture/2026-10-21-device-keys.md): `POST /v1/me/devices`
  registers an installation's Ed25519 key by proof of possession; a status
  declaration naming the device must carry its signature and is stored
  `DEVICE_AUTHENTICATED`.
- [Role administration](architecture/2026-10-22-role-administration.md):
  Courier capabilities and the administrator grant/revoke surface are merged
  ([biz-kit #61](https://github.com/larsbx/biz-kit/pull/61),
  [d-patch #18](https://github.com/larsbx/d-patch/pull/18)). Scenario 15 has
  end-to-end coverage; the audit obligations below still apply.

## Security and validation gate (2026-10-22 audit)

These source-review findings were checked at main
[`40cb89a`](https://github.com/larsbx/biz-kit/commit/40cb89ad0020b040f2fbaffe3812e5d154b98319).
They are open obligations, not implemented fixes or demonstrated production
incidents. Resolve them before extending affected session or administrative
authority or claiming production cutover readiness.

| Priority | Obligation | Required evidence for closure |
| --- | --- | --- |
| P1 | Make native-session restoration atomic with logout and principal revocation. `Sessions.fetch/2` reads the persistent store outside the singleton, while revocation clears memory and storage separately; an overlapping restore can repopulate a revoked session. | Deterministically pause a store read/restore, revoke the token or principal, then resume it. The token must remain refused after both operations finish, after restart, and on another node. Preserve durable sessions that have not been revoked. |
| P1 | Bind Dispatch portal authentication to revocable server-side session state. The token exchange keeps a subject and authentication time; subsequent portal requests resolve assignments without checking the originating Identity session. | With assignments unchanged, prove that logout, principal-session revocation, identity unbinding, and source-session expiry refuse subsequent protected portal requests. Apply the same authentication rule to streams and reconnects. Keep bearer tokens out of cookies and logs. |
| P1 | Revalidate administrative authority inside the mutation transaction after acquiring its organization lock. `Administration` currently checks the actor's preloaded assignment, which can have been revoked while the request waited. | With separate database sessions, resolve an actor, block its mutation, revoke its authority, then release it. No grant, revocation, or audit record may commit under the stale authority. Cover participant/user suspension and role-definition changes with the appropriate shared locks or serialization. |
| P2 | Require PostgreSQL/PostGIS-backed Dispatch integration checks in hosted CI. The current Consolidation job runs its unit tier and excludes integration-tagged authorization tests. | A required job creates and migrates the PostGIS database and runs `mix test --include integration`, including administrative and portal regressions. Record the exact tested PR head; a green unit-only run does not close this obligation. |

Native-session correction: the focused implementation and validation are described
in [atomic native-session revocation](architecture/2026-10-22-atomic-native-session-revocation.md).
Its local deterministic races reproduce the original defect and pass with the
correction, including PostgreSQL and singleton migration checks. This is PR
implementation evidence; the gate still requires review and hosted validation.
The portal-authentication, administrative-transaction and required Dispatch CI
obligations above remain open and are not resolved by this correction.

Implementation anchors:
[`Sessions`](../apps/biz_kit_identity/lib/biz_kit/identity/sessions.ex),
[`SessionController`](../apps/dispatch/lib/dispatch_web/controllers/session_controller.ex),
[`PortalSession`](../apps/dispatch/lib/dispatch_web/plugs/portal_session.ex),
[`Administration`](../apps/dispatch/lib/dispatch/accounts/administration.ex), and
[Consolidation](../.github/workflows/consolidation.yml).

The original task singleton-signer rejection remains implemented in
[`TaskCore.Admission`](../apps/task_core/lib/task_core/admission.ex); preserve it,
the existing cooperative-event signature semantics, and canonical encoding.

Audit baseline: [main CI run 39753381007](https://github.com/larsbx/biz-kit/actions/runs/39753381007)
passed ledger/orchestration, release smoke, and model checks at `a85aea3`.
Its Dispatch tier reported 217 excluded tests. The audit also ran 25 browser
module tests successfully; it did not run local Elixir/PostgreSQL reproductions
of the findings. CI success is evidence for the checks actually run, not for
absence of these races.

## Next: enforcement gaps (formal coverage findings, 2026-11-06)

Writing a model for every app's obligation
([formal coverage](../formal/quint/obligations/README.md)) showed where the
code is weaker than the obligation it should enforce. The gaps are closed one
at a time in this order: authority and data integrity first, by app priority
and blast radius. Each fix is test-first in code; when it lands, its model's
header cites the enforcing code and the gap leaves the README table.

1. **dispatch: vehicle and trailer exclusivity.** Two ACTIVE trips could share
   a vehicle or trailer. *Closed:* partial unique indexes
   `one_active_per_vehicle` / `one_active_per_trailer`, with a
   concurrent-sessions test.
2. **keel: `Org.can?/4` on an invalid graph.** Permissions were derived
   without checking validity, so a delegation cycle could launder authority.
   *Closed:* `can?/4` requires `Invariants.valid_at?/2` (SPEC §4, amendment
   A6), fail-closed per instant.
3. **biz_kit_cluster: fencing after a partition.** *Closed as a modelling
   error:* ledger appends are fenced by the event store's expected-version
   check (a stale appender is refused); the model now says so. Other
   singletons' in-memory state still diverges during a partition, as the
   cluster ADR accepts.
4. **spruce_goose: authority marker fails open.** `ensure_local_execution_allowed/0`
   allowed execution when the marker file was missing. *Closed:* only a
   marker reading `local` allows direct execution; a missing, empty or
   remote marker refuses. Fixed ahead of the
   [decommission](architecture/2026-11-06-sprucegoose-decommission.md) by
   owner decision.
5. **eatsbot_core: history atomic with state.** `UpdateHistory` wrote the
   history row in `after_transaction`, so a failure left state with no
   history. *Closed:* the row is written in `after_action`, inside the state
   change's transaction.
6. **marketing_core: verify delivery evidence.** *Closed as a host contract
   that is already enforced:* `Attribution.eligible?/3` is pure and trusts
   `delivery_status: :confirmed`, and its only host, `BizKit.MarketingBridge`,
   binds that to a host-verified receipt (id, digest, fields) and refuses a
   forged one. The model now cites the bridge.
7. **biz-kit: direct domain writers.** Dispatch and SpruceGoose retain
   direct-writer cutover obligations; the five legacy Eatsbot apps have since
   been removed (#426). *Started with Dispatch* (owner decision):
   [assignments on the ledger](architecture/2026-11-09-dispatch-assignments-on-the-ledger.md)
   gives the assignment lifecycle a signed, admitted path and a fold rebuilt
   from the ledger. Dispatch's board still writes rows; parity, the command
   switch and the writer fence follow. Eatsbot's deployment-specific
   disposition is item 8.
8. **eatsbot: retirement cutover fence.** The generic signed database fence
   is implemented, but the [November 16 owner inventory](architecture/2026-11-16-eatsbot-r0-inventory.md)
   selected stop/removal for the disposable test stack: old startup recreated
   its database and erased triggers. #426 implements that source switch and
   removal. No test-stack archive/drain is required. Actual host observation
   and standalone infrastructure retirement remain open; generic fence code
   does not establish that every deployment is fenced.
9. **barter_core, federation_core: host contracts.** *Closed by host
   review:* nothing in the repo transfers barter assets (preview only, no
   host); `FederationService` is read-only and turns a subscription into
   authority only through a signed local grant
   (`CoopSubstrate.FederationAuthority`). Residual: the pilot
   `approval_verifier` path has no atomic revocation fence.

## Next

1. **Close the security and validation gate above.** Land focused corrections
   with the specified regressions and fresh validation before expanding the
   affected authority surfaces.
2. **Finish Slice 1 partner actions.** Review and validate
   [biz-kit PR #62](https://github.com/larsbx/biz-kit/pull/62) with its paired
   [d-patch PR #19](https://github.com/larsbx/d-patch/pull/19). Scenarios 17–19
   remain pending integration; do not count an open PR as delivered.

## Next: workflow usability

After the security gate, retain the existing workflow usability work:

1. **Workflows for administrators.** The chapter's feed and its projects card
   carry each project's workflows and runs, so an administrator sees which
   runs wait on them without opening each project.
2. **Readiness from the command line.** Add `mix coop.readiness`, the run
   readiness batch for a script holding the governance key, as
   `coop.offboard` is for offboarding.
3. **Per-step SOPs.** Let a run's readiness use a different SOP for different
   steps (several batches, or one SOP per step in the dialog). The ledger
   already allows it.
4. **Retiring a workflow.** Decide what a revision that omits a workflow
   means: it stays, it is retired, or it is refused. Then model it.
5. **Applying a blueprint from the page.** An administrator gives the forge
   source and the page verifies it. Today this is done only by
   `mix coop.blueprint`.

## Dispatch field app (d-patch)

Dispatch's server work happens here; d-patch keeps the Android, web and e2e
clients (d-patch ADR-0010). The Android app's offline status flow is built,
the app signs in through biz-kit's [native sign-in](architecture/2026-10-21-native-sign-in.md)
(d-patch `core:auth`, ADR-0011), and biz-kit checks [device keys](architecture/2026-10-21-device-keys.md).
The native-session and device-signing client integration is merged
([d-patch #17](https://github.com/larsbx/d-patch/pull/17)); it is no longer
a missing implementation step. The rehosted task host exposes `/auth`,
sets `BIZKIT_NATIVE_REDIRECT_URIS`, and selects Dispatch's `BizKitSession`
verifier.

The native session/device-key and courier/role-administration work is followed
by [partner actions](architecture/2026-10-22-partner-actions.md): stop readiness,
nonbinding proposals, encrypted proof references, and a relationship-scoped
broker load and own-thread-metadata view. d-patch's real-server suite exercises
17–19 with JavaScript enabled and disabled, including a stale offline form.
The paired PRs preserve #61/#18 behavior and use separate acceptance branches.

What remains, in order:

1. **Security and required CI.** Close the session, administrative-admission,
   and integration-gate obligations above.
2. **Hosted partner acceptance and later slices.** Run the new PostGIS partner
   gate and paired browser suite; retain Android driver/courier emulator jobs.
   Record browser, emulator and handset evidence separately. Consented
   location/status/ETA summaries (Slice 2), provider message content/intake
   (Slice 4), and common approval/execution controls (Slice 5) remain open.
3. **Grants instead of the document.** When Dispatch's roles become ledger
   grants (consolidation step 4), the app reads them from the change feed and
   the capability document retires.

## Later: consolidation steps 3–5

- **Orchestration cutover.** The retained hierarchy and blueprints are on
  the ledger (`TaskBlueprintAppliedV1`, `mix coop.blueprint`), alongside todos,
  predecessor-cycle refusal and SOP versions. Complete owner backfill,
  explained dual-read parity, quiesced final archive, verified durable copies,
  the writer fence and replay; see the current retirement section above.
  `Revise` and the discarded deployment/provenance/runtime-shadow/board/inbox
  domains retire with the writer and are not migration targets.
- **Dispatch and ownership.** Move dispatch, Keel ownership and shared
  principal facts onto the same admission path. First slice:
  [assignments on the ledger](architecture/2026-11-09-dispatch-assignments-on-the-ledger.md).
- **Cutover.** Fence the old writers behind a signed baseline and prove
  replay. Then retire the old row authority, the local certified writer,
  the business outboxes and the duplicate issuers.

## Open questions

- **Single-project offboarding.** Should it, like chapter offboarding,
  cancel the person's pending requests only once the offboarding is
  admitted?

Portal correction in progress: see [revocation-aware portal authentication](architecture/2026-10-23-revocation-aware-portal.md). This implementation is not yet acceptance evidence and does not close the administrative P1 or required hosted-integration P2.

## Modular business platform (historical 2026-10-24 baseline)

[Architecture decision](architecture/2026-10-24-modular-business-platform.md):
the original plan kept Eatsbot, d-patch and SchoolOps independently evolvable.
Eatsbot's separate-product status is superseded by the October 28 retirement
decision and November 16 approved source removal. The extraction goals below
are historical context, not instructions to recreate the removed legacy app.
Extract reusable
capabilities from real domain implementations into narrowly scoped biz-kit
modules and contract/SDK surfaces; do not freeze domain product development.
This is additive to the existing signed-ledger consolidation and **does not
satisfy** any pre-existing security or writer cutover gate above.

1. **Commerce arithmetic — first slice:** extract Eatsbot I₂ line and total
   pricing to `commerce_core`; keep `EatsbotCore.Orders.Pricing.price/3` as
   a compatibility facade; prove exact parity in tests. No database changes.
2. **Catalog/price model:** inventory Eatsbot Product, Variant, Price, option
   and discount constraints, resolve tenant/merchant boundaries and public
   API ownership, and identify contract-compatible extractions. Do not
   automatically move its Ash resources or tables.
3. **Inventory:** design a dedicated stock ledger (locations, adjustments,
   reservations, committed movements, reconciliation). There is no delivered
   generic inventory subsystem in Eatsbot to move wholesale. Protect stock
   against concurrent reservations and avoid representing sale orders as
   stock movements.
4. **Commerce order vs restaurant order:** isolate generic line snapshots,
   idempotency, pricing, order commitments, refunds/returns, and commercial
   state from Eatsbot's kitchen and dine-in lifecycle. Preserve current order
   IDs, checkout concurrency and transaction semantics through parity tests.
5. **Dispatch contract:** define order fulfillment requests/results across
   domains. Eatsbot retains commercial order state; Dispatch owns routing,
   assignment, driver/device declarations and transportation state. Do not
   blindly fuse their present delivery state machines or databases.
6. **Cross-domain sales/marketing:** design contact/party relationships,
   consent, account scopes, leads, opportunities, campaigns and event
   provenance. Do not infer promotional consent from customer accounts.
7. **Later HR and financial operations:** adopt reviewed domain models
   for employment and accounting; do not mistake the existing signed
   business-event ledger for double-entry accounting.

Each follow-on slice requires one consuming domain, one non-Eatsbot
portability/conformance test, explicit authority, and a proved source/target
contract. Independent deployments may consume version-pinned code or
authenticated APIs; a single logical fact has one active writer.

## Delivered rule kernels and remaining production gates (2026-10-24)

| Scope | First slice merged | Remaining obligation |
| --- | --- | --- |
| Merchant catalog | [PR #85](https://github.com/larsbx/biz-kit/pull/85): pure product/variant/price rules and read-only Eatsbot adapter | #81: merchant-authorized persistent API, discount precedence, tenant price revisions, schema/event parity |
| Inventory | [PR #86](https://github.com/larsbx/biz-kit/pull/86): exact units, holds, movements, idempotency, replay | #82: ledger admission, real concurrency/custody, durable expiry/reconciliation, consumer integration |
| Fulfillment | [PR #87](https://github.com/larsbx/biz-kit/pull/87): request/ack/proof/cancel protocol, domain adapters | #83: authenticated Dispatch transport admission, outbox/inbox retry, cancellation race and legacy parity |
| Sales/marketing | [PR #88](https://github.com/larsbx/biz-kit/pull/88): lead/quote state, evidence-based consent, suppression and candidate campaigns | #84: encrypted contacts, authenticated consent, privacy/regulatory policy, cross-channel suppression and delivery |

All four are **code merged**, not a claim that their associated production
milestones are complete. The original issues remain open for their explicit
end-to-end obligations; new usage must not bypass identity, signed admission,
or existing payment/transport authority. HR and actual financial accounting
remain future capabilities.

## Master estate integration programme

Estate Governance DR-0007 owns the dependency graph, evidence protocol and formal roadmap. TaskCore retains a pinned [native consumer blueprint](../apps/task_core/docs/estate-integration.md), including integration milestones and all dependency/readiness bindings. This is a planning candidate, not signed project adoption or authority cutover. Existing domain admission and required CI remain authoritative.

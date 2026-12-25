# biz-kit architecture

What is delivered and what comes next: [the roadmap](../roadmap.md).

The consolidation target is one signed business-event ledger and rebuildable
domain views. The imported histories and existing identifiers remain intact.

- [Extension activation — 2026-12-23](2026-12-23-extension-activation.md):
  a module's events are admitted for a tenant only where a signed decision enabled the
  release that runs. No module is switched yet.
- [Signed approval of specifications — 2026-12-23](2026-12-23-specification-approvals.md):
  governance approves the exact text of a `domain-spec.v1` document, on the ledger. Its own
  rules are written in that format.
- [`domain-spec.v1` — 2026-12-22](2026-12-22-domain-spec-v1.md): a domain as a
  document a person approves as text. It has one meaning in Lean, where five
  guarantees are proved for every document, and it yields the tests an
  implementation must pass. Dispatch is the worked example.
- [Dispatch assignments, specified — 2026-12-22](2026-12-22-dispatch-assignments-specification.md):
  the first real module written as such a domain. The code's shape, index
  included, is proved to satisfy it, and `DispatchCore.Admission` is replayed
  through generated histories with 15 mutants (I6).
- [Domain specification — 2026-12-22](2026-12-22-domain-specification.md): a
  business domain in the Ash Framework's vocabulary (resource, action, policy,
  actor, tool), and the four conditions any implementation meets to satisfy it.
  Proved in Lean, unbounded.
- [Domain port — 2026-12-22](2026-12-22-domain-port.md): a domain joins the
  ledger by configuration and the core names none. Ten rules, tested first;
  Dispatch is the first domain on it. Stage I1.
- [guidance_core grant — 2026-12-14](2026-12-14-guidance-core-grant.md):
  professional guidance as a scoped grant (G1): an advisor reads a member's
  records only under the member's live grant of that scope and term; only
  the member grants, revocation takes effect at once, every grant, refusal,
  revocation and read attempt is recorded in the member's ledger, and an
  advisor's own membership admits nothing.
- [storefront_core purchase — 2026-12-09](2026-12-09-storefront-core-purchase.md):
  the public storefront (B1): a page only for a listing listing_core admits
  of the lock the shop sells; anyone buys under a holder name, without an
  account; a capture is entitled at once, once; only the order's token,
  kept as a digest, fetches the entitlement as a JSON document that verifies
  offline against the published key; withdrawing hides the page at once and
  keeps selling until no charge is pending.
- [payment_port checkout — 2026-12-09](2026-12-09-payment-port-checkout.md):
  the payment adapter port (S1): each home charges through its own provider
  account, so Biz-kit holds no funds; a quote shows the adapter's fee and who
  bears it; the order id is the charge's idempotency key and the
  entitlement's id; only an exact capture of the quoted total pays, a pending
  charge is reconciled, never assumed, and a paid order is entitled once.
- [package_core standalone — 2026-12-09](2026-12-09-package-core-standalone.md):
  the standalone package form (P1): a locked release bundling exactly its
  pinned components, built only while the seller is a member, installed
  offline by a buyer with no Biz-kit from its entitlement and a runtime
  licence that permits running that product only; nothing the seller later
  does removes an install (S4). Quint with Apalache, a Lean twin, and the
  code replayed through the model with nine mutants. Stage I6.
- [listing_core profile — 2026-12-09](2026-12-09-listing-core-profile.md):
  the software listing profile v1 over listing.v1: a listing is admitted
  exactly when truthful: its release lock names the manifest it ships at a
  full commit (S2), its bundle matches its package forms (P1), and it claims
  no more evidence than the host verified, labelling a generated, unreviewed
  release as such (P2). Quint with Apalache, a Lean twin proving admission
  iff truthful for every listing, and the code replayed through the model
  with nine mutants. Stage I6.
- [entitlement_core delivery — 2026-12-09](2026-12-09-entitlement-core-delivery.md):
  a sale is the seller's and its signed entitlement the buyer's, with no
  shared ledger (S3): verified offline for its holder and release lock,
  recorded once, reconciled by id, and nothing the seller does removes an
  install (S4). Quint with Apalache, a Lean twin proving the obligation and
  install permanence unbounded, and the code replayed through the model with
  nine mutants. Stage I6.
- [membership_core gate — 2026-12-09](2026-12-09-membership-core-gate.md):
  membership decides network services only (M1) and its lapse is graceful
  (M2): listings stay up and sellable through grace, a sweep withdraws them
  once lapsed, and no change undoes a sale. Quint with Apalache, a Lean twin
  proving M1 and the obligation unbounded, and the code replayed through the
  model with ten mutants. Stage I6.
- [licence_core verification — 2026-12-09](2026-12-09-licence-core-verification.md):
  the verification layer ahead of the code: offline licence checks, signed
  revocation lists only, no kill switch, membership never gating local work.
  Quint with Apalache, TLC for interleavings and liveness, a Lean twin
  proving the invariant unbounded, and the code replayed through the model
  with ten mutants; the signed encoding proved injective. Stage I6.
- [Owned software, membership and member marketplace — 2026-12-09](2026-12-09-owned-software-membership-marketplace.md):
  proposed commercial model: a pay-once, local-first licence that works with
  no membership; a recurring membership for community, guidance and the right
  to sell; and a federated marketplace and public storefront where members
  sell software generated from Biz-kit components to anyone, as extensions or
  standalone products with a runtime licence. Invariants O1–G1, components to induct, phases
  C0–C4 and open owner questions. Nothing is delivered or activated.
- [Cross-currency setoff — remaining obligations](cross-currency-setoff-obligations.md):
  completed exact-head evidence, pending inert drafts, additional formal assurance,
  and separate authority, admission, discharge and accounting requirements.
- [Producer cooperative capital integration — 2026-11-13](2026-11-13-producer-capital-integration.md):
  versioned inert membership ($250 annual) and producer-asset unit-buyout
  previews, source-bound proposal digests, legacy patronage/SCF boundaries,
  Hanbali taxonomy and Lean/Quint proof-bank conformance gaps. No issuance,
  buyout, payment, distribution or legal authority is activated.
- [Hanbali commercial contract taxonomy — 2026-11-13](2026-11-13-hanbali-commercial-contract-taxonomy.md):
  sourced contract families, intra-school choices and contemporary composites
  mapped to the at-cost producer cooperative; proposed evidence, admission and
  implementation requirements. Includes a [primary source register](2026-11-13-hanbali-contract-sources.md).
  Recording the specification does not activate financial or contractual effects.
- [Dispatch spatial workspace and minimal stack — 2026-11-11](../plans/2026-11-11-dispatch-spatial-workspace.md):
  accepted GEV-00–08 roadmap for God's Eye View reuse, authorized spatial data,
  planning, history and minimal deployment. The earlier auxiliary stack was
  proposed only; omit unneeded components from the first build. Implementation
  and field acceptance remain pending.
- [Economic planning verification layer — 2026-11-11](2026-11-11-economic-planning-verification.md):
  accepted multimodal GEV/economics scope, including physical conditions, energy,
  markets, central banks, geopolitics, commodities and precious metals. Begin
  with the inert Lean/Quint evidence, capacity, cost and publication contracts;
  live adapters, empirical forecasts and application integration follow their
  separate acceptance gates.
- [Task host — 2026-11-09](2026-11-09-task-host.md): SpruceGoose's web
  surface (`/auth`, the task view, its commands and the feed) rehosted on
  `apps/task_host`; native sessions kept; `/mcp` and the OAuth2 issuer dropped.
- [Dispatch assignments on the ledger — 2026-11-09](2026-11-09-dispatch-assignments-on-the-ledger.md):
  first Dispatch slice of consolidation step 4; the assignment lifecycle as
  signed, admitted events, with equipment exclusivity at the append gate. The
  board does not use it yet.
- [SpruceGoose decommission checklist — 2026-11-06](2026-11-06-sprucegoose-decommission.md):
  retained surfaces rehosted, archive/preflight/fence safeguards implemented;
  production owner/parity/history/fence/replay and Mama succession remain
  operational gates. Revise and the discarded domains are not rebuilt.
- [Eatsbot decommission checklist — 2026-11-07](2026-11-07-eatsbot-decommission.md):
  current R0–R6 status: legacy umbrella source removed, replacement retained;
  owner-confirmed disposable stack needs no archive/drain. Host observation,
  standalone infrastructure/credentials and source archival remain separate.
- [Retirement cutover acceptance — 2026-11-23](2026-11-23-retirement-cutover-acceptance.md):
  strict archive preflight, ordered operational gates, cutover receipt and
  Mama succession inventory. No production action is recorded by the template.
- [PostgreSQL event log, Redis operations and TigerBeetle — 2026-10-30](2026-10-30-postgres-event-log-redis-consolidation.md):
  selected staged EventStore-library replacement, Redis/Oban/Kafka consolidation,
  SQL priorities, legacy retirement and compatibility/recovery gates; implementation pending.
- [One source of truth — 2026-10-11](2026-10-11-single-source-of-truth.md): current
  direction, common command/write path, removal targets, and cutover proof.
- [Integration comparison — 2026-10-09](2026-10-09-integration-decisions.md):
  baseline implementation evidence and tradeoffs. Its recommendation to retain
  independent authorities is superseded by the consolidation target.
- [Eatsbot pinned source code audit — 2026-10-28](2026-10-28-eatsbot-source-revision-audit.md):
  exact standalone/imported blob comparisons at fixed commits; 7 matching,
  6 different and 2 imported-only checked sources, not live deployment evidence.
- [Eatsbot salvage and verified retirement — 2026-10-28](2026-10-28-eatsbot-salvage-and-retirement-plan.md):
  original extraction plan with later owner decisions and source retirement
  reconciled. The current checklist scopes outstanding host/infrastructure
  gates; historical Fly and migration assumptions do not override R0.
- [ExtensionV1 semantic upgrade assessment — 2026-11-02](2026-11-02-extension-upgrade-compatibility.md):
  fail-closed V1 compatibility and review-required changes; no deployment approval.
- [ExtensionV1 source-pinned release lock — 2026-11-02](2026-11-02-extension-source-lock.md):
  deterministic exact-source and manifest fingerprints for trusted build
  preflight; not executable activation or signed deployment authority.
- [ExtensionV1 staged read-only registry — 2026-11-01](2026-11-01-extension-registry-stage.md):
  ephemeral validated descriptor visibility, atomic dependency-safe view
  reconciliation and fail-closed restart; no runtime execution or grants.
- [ExtensionV1 first nonmutating contract slice — 2026-10-31](2026-10-31-extension-v1-first-slice.md):
  strict manifests, deterministic allowlisted catalog, dry-run activation,
  SchoolOps/Dispatch reference descriptors and portability CI; live admission pending.
- [Cross-repository extension and Hawala capability — 2026-10-28](2026-10-28-cross-repository-extension-and-hawala-capability.md):
  proposed common application-extension and source-ownership contract across biz-kit,
  hawala-core, Eatsbot, d-patch and school-ops; authority and live-money gates remain separate.
- [Hawala: shared identity and scoped authority — 2026-10-28](2026-10-28-hawala-shared-identity-and-scoped-authority.md):
  proposed, paired with hawala-core ADR 0004. Keys and attestations are shared as
  evidence; one instance may order Hawala settlement only for an explicit scope.
- [Network-native Hawala across federated biz-kit instances — 2026-10-28](2026-10-28-federated-hawala-native-capability.md):
  proposed, paired with hawala-core ADR 0005; every participating installation
  can host a Hawala peer/capability plane, while financial authority remains
  strictly scoped and cross-authority settlement stays Hawala-owned.
- [Hawala node-owned books: TigerBeetle first — 2026-10-28](2026-10-28-hawala-node-books-postgres-tigerbeetle.md):
  native financial commit, then recoverable independent persistence to signed
  EventStore history, PostgreSQL projections and other destinations; adapters remain pending.

- [First common-ledger task command](2026-10-11-first-ledger-task-command.md): notes
  retirement, signed baseline and scoped grant, append-time proposal admission,
  retry/replay contract, verification, and the next production cutover boundary.
- [Task timing and agent suggestions — draft](2026-10-18-task-timing-and-suggestions.md):
  calendar timing facet, suggester grants, suggestion/accept events and their
  admission rules, with a Quint model. Ledger events implemented; the change feed below carries them to clients.
- [Delegated task changes](2026-10-18-task-delegation.md): operators delegate
  classes of routine timing changes or task creation to agents, within limits
  and a budget. Implemented; modelled in the same Quint spec.
- [Change feed](2026-10-18-change-feed.md): a project's tasks, suggestions and
  delegations pushed to clients as frames, resumable from a cursor, with SSE
  framing, served by SpruceGoose to readers holding a ledger grant for the
  project. Agents sign their reads; people use a session.
- [Identity](2026-10-18-identity.md): biz-kit's own principal IDs, a
  replaceable sign-in provider (WorkOS first), explicit identity bindings and
  local sessions. The ledger keeps all authority.
- [Native sign-in](2026-10-21-native-sign-in.md): apps sign in through the
  system browser (RFC 8252, PKCE) and get the same biz-kit session as a bearer
  token, which dispatch's `/v1` accepts.
- [End-to-end stack](2026-10-21-end-to-end-stack.md): one command serves
  dispatch and `/auth` with seeded people who sign in through a development-only
  provider, for d-patch's end-to-end tests.
- [Device keys](2026-10-21-device-keys.md): the field app registers its
  installation's Ed25519 key itself, and its status declarations carry that
  key's signature over canonical statements (`DEVICE_AUTHENTICATED`).
- [Location sharing](2026-10-22-location-sharing.md): consent per trip,
  signed fixed-point samples judged one by one, the revocation race, and
  freshness without position on the operations page.
- [Role administration](2026-10-22-role-administration.md): an administrator
  grants and revokes role assignments at `/settings/users`, after a sign-in in
  the last five minutes, never to themselves and never removing the last
  administrator.
- [Deciding on suggestions](2026-10-18-decide.md): the first end-to-end
  workflow. A person accepts or declines an agent's suggestion in the web
  view; the command is signed by a key held in their browser.
- [Self-service device enrolment](2026-10-19-device-enrolment.md): a device
  requests access and proves its key; an administrator approves the code with
  the governance key (`mix coop.enrol`).
- [Device revocation](2026-10-19-device-revocation.md): people revoke their
  own devices from any device still enrolled; administrators revoke any grant
  with the governance key (`mix coop.revoke`).
- [Offboarding](2026-10-19-offboarding.md): one governance-signed event per
  project ends everything a principal holds there; `mix coop.offboard` does
  every project at once.
- [Editing before accepting](2026-10-19-amend.md): a person edits a
  suggestion's timing, or a create suggestion's title and description, and
  accepts it as edited; the ledger records it as `amended`.
- [Lifecycle in the view](2026-10-19-lifecycle.md): a person proposes,
  acknowledges the SOP, queues and marks ready from the web view, citing
  receipts already in custody; revokes delegations they made; and sees
  decided suggestions, withdrawals included.
- [Uploads from the browser](2026-10-19-uploads.md): a device stores the SOP
  or an input a task names, checked against the SHA-256 it computed, and
  records custody of it.
- [Cluster](2026-10-19-cluster.md): several nodes as one service over
  distributed Erlang; the ledger's appender and the in-memory stores run
  once per cluster, and feed notifications reach every node.
- [Task core](2026-10-20-task-core.md): the task and workflow rules as a
  dependency-free app (`apps/task_core`) any application can vendor, behind
  two host ports; one lifecycle contract and DAG shared with SpruceGoose.
- [Hierarchy and blueprints](2026-10-20-hierarchy-and-blueprints.md): a
  project's roadmaps and workflows as a reviewed blueprint in git, applied by
  governance from a pinned source (`mix coop.blueprint`); an operator runs a
  workflow, creating its tasks with their Definitions of Done and
  predecessors. SpruceGoose's design reviewed point by point.
- [Workflows in the view](2026-10-20-workflow-view.md): a project's feed
  carries its workflows; a person runs one from the page, and each task says
  which workflow and step it came from.
- [Readiness for a workflow run](2026-10-20-run-readiness.md): an
  administrator defines readiness for a run's tasks in one signed batch, the
  blueprint's predecessors and input names filled in; the page shows each
  run's progress.
- [What the ledger keeps from SpruceGoose](2026-10-20-sprucegoose-salvage.md):
  todos that gate completion, no predecessor cycle across a project, and SOP
  versions that never go back; with Quint models. The rest of SpruceGoose's
  domain is not migrated.
- [Rate limits](2026-10-19-rate-limits.md): every request is limited per
  client before its body is read, in one of three buckets chosen by path;
  clients behind trusted proxies are told apart by `x-forwarded-for`.

Application contracts remain under `apps/`. Start with
[CoopSubstrate's normative substrate](../../apps/coop_substrate/SUBSTRATE.md),
[SpruceGoose's authority planes](../../apps/spruce_goose/docs/authority-planes.md),
and its [documented current state](../../apps/spruce_goose/docs/current-state.md).
- [Dispatch capability document](2026-10-20-dispatch-capability-document.md):
  what dispatch offers a role assignment, as Ed25519-signed canonical bytes the
  d-patch field app verifies against a pinned key. An attestation for the
  client, not authority; retired when dispatch's roles become ledger grants.
- [Legacy grant history during retirement](2026-10-21-legacy-grant-history.md):
  D7 repair, active-only authorization, retained revocations and guarded upgrades.
- [Company-structure primitive audit — 2026-10-20](2026-10-20-primitive-audit.md):
  every party, role, seat, delegation, ownership and decision model across
  biz-kit and the remaining repos, compared with Keel; conflicts to decide,
  what Keel lacks, defects found, and a recommended order.

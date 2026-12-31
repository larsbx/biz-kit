# biz-kit roadmap

Consolidated 2026-12-29 at main `854fed2`. This page is the single index of what is
next: for each area and module, and for the minimum viable product on a network. It
replaces the dated sections that had accumulated here; they are kept verbatim in
[roadmap history](roadmap-history.md), and where the two disagree this page is current.
Detail stays in the decision records under [architecture](architecture/README.md) and
in the issues; this page names them and does not restate them.

Each row was checked against main, its decision records and its latest main CI run,
not against issue checkboxes. All 28 open issues are placed below. The owner decided
D1–D6 on 2026-12-29 ([owner decisions](#owner-decisions)).

## Where things stand

- **Ledger direction unchanged.** One signed business-event ledger, one admission
  path, one principal registry ([single source of truth](architecture/2026-10-11-single-source-of-truth.md)).
  Consolidation is in step 3 inside an isolated instance; the production writer has not
  been switched.
- **Domains join by configuration.** The [domain port](architecture/2026-12-22-domain-port.md),
  [`domain-spec.v1`](architecture/2026-12-22-domain-spec-v1.md), its
  [signed approval](architecture/2026-12-23-specification-approvals.md) and
  [extension activation](architecture/2026-12-23-extension-activation.md) are on main.
  No module is switched yet.
- **Owned software is built end to end on one machine.** Licence, membership,
  entitlement, listing, packaging, payment, storefront and guidance are each at stage I6,
  and all five marketplace phase gates (C0–C4) pass with every home its own OS process
  ([decision](architecture/2026-12-09-owned-software-membership-marketplace.md); storefront
  host workflow green on `854fed2`).
- **The 2026-10-22 security gate is closed in code and hosted CI.** Atomic native-session
  revocation, revocation-aware portal sessions and the administrative authority lock are
  implemented; `portal-auth-acceptance`, `dispatch-grant-boundary` and `dispatch-partners`
  run the PostGIS integration tier and passed on `854fed2`. Whether they are *required*
  checks is a repository setting (#245).
- **Formal links:** 16 modules, 13 at I6; `coop_substrate.domain_port` at I1;
  `task_host.click_signing` and `click_signing_ui` at I0.

## The network MVP

**Scope (owner decision D1, 2026-12-29):** the owned-software marketplace running as a
network of independent business homes. Anyone may buy; cooperative B2B trading with
authorised agents stays its own track (#302). Each home is one packaged release on its own (virtual)
host with durable state; homes sell and buy software from each other through signed
feeds and vendor-signed membership certificates, with no central service, and survive a
peer's restart or a partition. It reuses what is built and needs no shared multi-tenant
database: one business per home is the portable-home model of #233 (T4).

Payments stay on the test adapter until N6, where a Stripe sandbox adapter is the first
provider (D6), and other domains (restaurant, dispatch,
procurement) are listed as first-party products later, not prerequisites.

| Gate | Done when | Today | Remaining | Size |
| --- | --- | --- | --- | --- |
| **N0** Separate processes | C0–C4 pass with each home its own OS process | **Done.** `scripts/home-release-offline.sh`, `c1-separate-homes.sh`, `marketplace-separate-homes.sh`, `federation-two-homes.sh`; storefront host workflow | — | — |
| **N1** Durable network home | One release serves a home's storefront, feed, `/member.json` and peers, and a restart loses no order, entitlement, follow or install | **Done.** The `home` release serves a seller home from a directory (`bin/home eval "StorefrontHost.CLI.main(...)"`, `StorefrontHost.Durable`): key and store written crash-safe before each sale is answered; a damaged store is refused. `scripts/network-home-release.sh` (storefront host workflow, `network-home`) kills the seller with SIGKILL mid-checkout and after a sale, and the order, key, follow and install survive | — | — |
| **N2** Virtual distributed network | Three or more homes, each in its own container or network namespace with its own address on a virtual network, pass C1–C4 with no loopback path, and recover from a peer restart and a partition | **Done.** `scripts/virtual-network.sh` (storefront host workflow, `virtual-network`): alpha, beta and gamma, each in its own network namespace with its own address and hostname on a bridged link, serving only on that address and running every command from the `home` release (`StorefrontHost.CLI`: `home`, `peer`, `local`, `verify`), follow each other by certificate and make six purchases (C2, C4), each checking both kept entitlements offline and refusing one against the other's lock (C3). A plain buyer in a fourth namespace, with curl and Node only, buys alpha's standalone product, then with its link down checks the entitlement and installs the package (C3, N3). Beta survives SIGKILL with its key; gamma, partitioned, is unreachable while beta is not, its listing and install stay with alpha, and cut off it runs the C1 local suite and an advisor grant on a lapsed and a member install, the lapsed one refusing only the relay read (C1); every home resyncs after the heal | A replayed, stale feed refused over the network (F3 is tested in-process only); C1's relay read is the call a relay would make, not a relay; the C1–C3 scripts that start homes with `mix` remain as the mix tasks' gates | — |
| **N3** Standalone delivery over HTTP | A buyer with no Biz-kit downloads the standalone package itself, checks its lock and runtime licence, and installs and runs it | **Delivery demonstrated in #585. Buyer trust changes need release replay.** A home selling a release in standalone form builds its package at start while its membership is active and serves each delivered order a bundle (`POST /orders/:id/package`: package, runtime licence made out to the buyer, entitlement; `StorefrontHost.Standalone`, `PackageCore.Wire`). The buyer checks it with an [independently provisioned verifier](n3-buyer-trust.md) and the seller key retained against a vendor certificate and a buyer fingerprint (`scripts/install-standalone.mjs`): the lock by hashing the shipped preimage (`ReleaseLock.preimage/1`), each component's digest, the entitlement and the licence, as `PackageCore.install_wire/5` does, and the two agree on 26 shared vectors. `scripts/standalone-delivery.sh` (storefront host workflow, `network-home`) buys from the `home` release, restarts the seller and gets the same bundle, installs with every seller gone, and refuses a changed component, a substituted package and another holder | The demo's components are sample bytes, so "runs" is the install's permission (K6), not a launched program; the verifier page checks a bundle in code only, with no upload form yet | — |
| **N4** Trust and key custody | The vendor key and each home's signing key have a custody, rotation and recovery procedure; a buyer bootstraps trust from a published vendor key | **Done.** Revocation (D3): the vendor signs a cumulative, numbered revocation list (`StorefrontHost.Revocations`); every home serves the one it is given at `/revocations.json` and a buyer learns the newest trusted one from any peer when it syncs, or by hand (`peer learn`); from a seller's revocation day its listings are hidden, its feeds, follows and sales refused, and only entitlements dated before it install (R1-R3, `storefront_host.revocation`). Custody and rotation ([key custody](n4-key-custody.md)): the vendor key is made outside the repository and certifies and revokes with `vendor keygen|certify|revoke --key` (`StorefrontHost.Vendor`), and a buyer bootstraps from the `trust.json` it is given (`peer init`, `peer trust`, which drops what a withdrawn key vouched for); a home rotates its key while stopped (`rotate DIR`, `Durable.rotate!/1`), keeps serving the old public key, and recovers a lost key the same way; a buyer follows a new key only on a vendor certificate dated no earlier than its pin's, never back to a key it left, and installs under a retired key only what was dated by its retirement (K1-K2, `storefront_host.rotation`). Both models are checked by Apalache to depth 7; `scripts/virtual-network.sh` revokes beta and rotates gamma's key over the network | A revocation reaches only buyers that sync a peer carrying it; an entitlement's date is the signer's claim; a buyer that skips a rotated key cannot refuse it; custody is a file only its owner reads, no hardware module | — |
| **N5** Ledger-backed home | A home's purchases, entitlements and membership are events on its own `coop_substrate` ledger, admitted through the domain port and switched on by extension activation; replay rebuilds the home | The marketplace components are pure; the port and activation exist (Dispatch is the only domain on the port) | Marketplace as a domain on the port with its own `domain-spec.v1`; activation names its release by content lock, not self-declared version (see Extensions) | L |
| **N6** Hosted network | Two or more independently administered hosts run N1–N3 over TLS with real names, backups and a provider's sandbox payments | No host, image or proxy configuration in this repository ([deploy](deploy.md)); adder-ws activation blocked on tailnet evidence ([adder-ws](adder-ws-cd.md)); Halaqa two-host handoff unexecuted | Hosts Helsinki and Evergreen (D5), once each is shown to be administered independently; Stripe sandbox adapter, each seller connecting its own account (D6, S1); container image; TLS and DNS; backup and restore drill. Acceptance runs on the ledger-backed homes (D4) | M + owner |
| **N7** Live network | Real members sell to real buyers | — | ADR questions 1–7 answered; live payment adapter; terms; pilot (#308) | owner |

**MVP on a virtual distributed network = N1 + N2 + N3**, with demo keys allowed. All
three are done: the MVP runs on a virtual distributed network.
**MVP on a real network adds N4, N5 and N6.** N4 is done. N5 joins the marketplace to the single
ledger and comes before hosted acceptance (D4), so N6 exercises the writer, recovery and
reconciliation the product keeps. N7 is business launch.

Order (D4): N1 → N2 → N3 → N5 → N6 → N7, with N4 after N1 and before N6, and hosting
preparation (image, TLS, DNS) alongside N5.

## Areas and modules

"MVP" marks rows on the network-MVP path. Issues are on `larsbx/biz-kit` unless named.

### Platform and ledger

| Area | Modules | Delivered | Next | MVP |
| --- | --- | --- | --- | --- |
| Ledger and admission | `coop_substrate`, `biz_kit_cluster` | Signed ledger, task lifecycle, key fence, writer fence, archive preflight, cluster | Consolidation steps 3–5: orchestration cutover, Dispatch and Keel ownership onto the ledger, fence old writers (#161) | N5 |
| Domain port and specifications | `coop_substrate`, `proof_bank_core` | Domain port (I1), `domain-spec.v1` with Lean semantics, signed approvals, extension activation | Raise the port's formal link from I1; spec reads (filter policies); marketplace as the second business domain | N5 |
| Extensions | `biz_kit_extension` | ExtensionV1 manifest, release lock, upgrade preflight, startup pins, activation (#575) | E1 health and process lifecycle (#225); give the manifest a specification field (E5) and identify a release by its content lock, which the marketplace already uses, so a changed module cannot keep its version | N5 |
| Shared console and composition | `biz_kit_console`, `biz_kit_composition` | Shared console and signed-command code (#565); capability proposal layer | — | — |
| Schema-driven UI | all hosts | U1 inventory, coverage gate, descriptor pilot (#460) | U3 descriptor bindings, TaskHost list/detail pilot with one signed command | — |
| CI | `.github/workflows` | Path-filtered workflows; full-lock audit blocking | Impact-aware gates and required-check list (#245, owner); Dependabot PRs #556, #557, #559, #569 | N2 and N3 jobs |

### Identity, tenancy and security

| Area | Modules | Delivered | Next | MVP |
| --- | --- | --- | --- | --- |
| Identity and sessions | `biz_kit_identity` | Native sign-in, device keys, atomic session revocation, revocation-aware portal | — | — |
| Company structure | `keel` | Pure ownership kernel; `can?/4` refuses an invalid graph | Ownership onto the ledger (consolidation step 4) | — |
| Tenant isolation | all | T0 inventory and Dispatch fixes (#233) | Re-run `tools/tenant_inventory.py`; T1 acting context; T2 RLS. T4 portable homes is the model the MVP uses | T4 |

### Owned software and marketplace

| Area | Modules | Delivered | Next | MVP |
| --- | --- | --- | --- | --- |
| Licence, membership, entitlement | `licence_core`, `membership_core`, `entitlement_core` | I6 each; early revocation of a membership by a signed vendor list (N4, D3); vendor key custody and rotation outside the repository (N4) | — | — |
| Listing and packaging | `listing_core`, `package_core` | I6 each; standalone delivery over HTTP (N3) | Real program bytes in a package, and a launcher that runs only an installed product | — |
| Payment | `payment_port` | I6; test adapter | Provider sandbox adapter with webhook authentication; refunds and chargebacks (N6) | N6 |
| Storefront and homes | `storefront_core`, `storefront_host` | I6; C0–C4 across processes; browser verifier; membership certificates (V1–V5); a purchase installs after its seller lapses (V4, 2026-12-29); durable seller homes served from the `home` release (N1); C1–C4 among three homes and a plain buyer on a virtual network (N2); standalone packages served over HTTP and installed with curl and Node (N3) | A replayed, stale feed refused over the network; a package upload form on the verifier page; marketplace events on each home's ledger (N5) | N5 |
| Guidance | `guidance_core` | I6; scoped, revocable advisor grants | A real relay for advisor reads (only the call is built) | — |
| Proof Bank marketplace | `proof_bank_core` | B0 scaffold, first-party baselines | #240 (B5) is now this marketplace; re-scope it to the optional accelerator (B6) only | — |

### Federation

Three mechanisms exist. They are kept separate, with one carrying the MVP (D2).

| Mechanism | Modules | State | Next | MVP |
| --- | --- | --- | --- | --- |
| Storefront feeds | `storefront_host` | Signed `/feed.json` and `/member.json`, pinned keys followed across a seller's key rotation, certificates and the vendor's revocation list, learned from any peer on sync (N4); C4 across processes and on a virtual network (N2) | A replayed, stale feed refused over the network | **Yes (D2)** |
| ActivityPub | `federation_core`, `federation_service` | WebFinger, outbox, inbox, `/market`; read-only; authority only via a signed local grant | An optional, independent module (D2); #115 and #153 continue off the MVP path. Residual: pilot `approval_verifier` has no atomic revocation fence | — |
| Halaqa over Iroh | (PR #229, `halaqa.io`) | Signed draft-2 conformance, one-host rehearsal | F3 two-host acceptance ([handoff](architecture/2026-11-01-halaqa-two-host-acceptance.md)); can share N6's hosts | — |

### Business domains

| Area | Modules | Delivered | Next | MVP |
| --- | --- | --- | --- | --- |
| Tasks and orchestration | `task_core`, `task_host`, `spruce_goose`, `agent_core`, `agent_ops_store` | Ledger task lifecycle, blueprints, assistant effects and chat placement (I6), post-commit delivery contract (#564) | Click signing from I0; SpruceGoose retirement evidence ([history](roadmap-history.md#legacy-retirement--reconciled-2026-11-23)); workflow usability items; hosted agent backend (#92, owner) | — |
| Dispatch | `dispatch`, `dispatch_core`, d-patch | Assignments on the ledger and specified (I6); partner actions; location acceptance | Switch Dispatch on through activation (owner decides when); board writer parity and fence; d-patch slices 2, 4, 5; spatial workspace GEV-00 to GEV-08 ([plan](plans/2026-11-11-dispatch-spatial-workspace.md)) | — |
| Restaurant | `restaurant_core`, `restaurant_host` | `restaurant` release; signed catalog; whole-basket stock holds (I6), adjustments, sold-out marks | Host and CD acceptance of the replacement; legacy retirement (#176) | — |
| Commerce | `commerce_core`, `order_core`, `inventory_core`, `fulfillment_core` | Catalog (I6), tax, an inert promotions quote; one signed product wire; inventory holds; fulfillment protocol | Discount kinds and precedence (#514); procurement as a catalog consumer (#81); N locations and crash faults (#82, #248); signed Dispatch receipt and hosted two-release acceptance (#83) | — |
| Group buys and clearing | `group_buy_core`, `barter_core` | Signed group-buy admission and stock; barter preview only | Escrow provider and binding pledges (#143, #137, owner); consignment and B2B trade after demand validation (#304, #302, #308); clearing's legal effect (#290) | — |
| Sales and marketing | `sales_core`, `marketing_core` | Pure CRM, consent, campaigns; attribution salvage | Encrypted contacts and authenticated consent; lawful basis (#84, owner) | — |
| Procurement and accounting | `procurement_host`, `scf_core`, `scf_host` | Procurement MVP host, packaged procurement-to-Dispatch across two processes; SCF double-entry and host; `procurement` and `scf` releases | No open issue; next steps live in their decision records | — |
| Schools | `school_ops` | Domain app; tutor chat preview (#543) | Private practice interfaces (#300, owner); consent-gated tutor boundary (PR #519) | — |
| Knowledge and research | `bizops_kb`, `research_core` | Reference library in Operations; inert research boundary | — | — |
| Hawala | `hawala_capability`, hawala-core | Test adapter only here; hawala-core#62 sandbox reads | Enrollment and sandbox credentials (owner); hawala-core#59 provenance waits on a proof system | — |

### Proof Bank and formal methods

| Track | Issues | Next |
| --- | --- | --- |
| B1 interviews and approvals | #237 | `IdeaV1` and `InterviewV1` wire contracts; the approved form and its signed approval are delivered |
| B2 checker and evidence | #238 | Map the remaining obligations onto `formal/link/link.py` |
| B3–B4 generated extensions | #239 | Waits on #225 E1 and on N5's content-locked releases |
| Internal acceptance | #242 | Owner review of Biz-kit and every application before listing first-party products |
| Inventory refinement | #248 | N locations, multiple holds, crash and persistence faults |

## Owner decisions

The owner decided D1–D6 on 2026-12-29.

| # | Decided | Moves |
| --- | --- | --- |
| D1 | The MVP is independent business homes selling owned software; anyone may buy. Cooperative trading stays B2B with authorised agents, on its own track (#302) | All N-gates |
| D2 | Signed storefront feeds carry the network. ActivityPub and Halaqa over Iroh stay independent, optional modules | N2 |
| D3 | Vendor-signed membership certificates, revocable before their paid-through day. Revocation stops a seller's new listings and sales and never touches a purchase already made; what was bought is owned for good. Each home controls its own keys | N4 |
| D4 | Ledger-backed homes (N5) before hosted acceptance (N6); hosting preparation runs alongside | N5, N6 order |
| D5 | Helsinki and Evergreen, on condition that each is administered independently; not yet verified | N6, Halaqa F3 |
| D6 | A Stripe sandbox adapter is the first optional provider; each seller connects and controls its own account (S1). The live provider stays open | N6, N7 |

Two corrections came with them. The $250 producer contribution, network membership,
software licences and seller revenue are accounted for separately, with cooperative
services at cost and no platform commission (the legal form is still #328). And
marketplace certification, payment, packaging, discovery and activation stay separately
configurable, while every home keeps its own command admission, principal registry and
signed history.

Still open:

| # | Decision | Unblocks |
| --- | --- | --- |
| — | ADR questions 1–6: updates, selling fee, runtime licence terms, relation to cooperative membership, licence scope, source access ([ADR](architecture/2026-12-09-owned-software-membership-marketplace.md#open-questions-for-the-owner)) | N7 |
| — | Pilot metro, category, 5–10 merchants (#308 → #304, #302) | N7, clearing |
| — | Legal form of the $250 producer capital (#328); relation to platform membership (ADR Q4) | N7 |
| — | Legal effect of ledger-first clearing (#290) | clearing |
| — | SchoolOps private-practice interfaces (#300) | schools |
| — | Escrow provider; whether group buys stay in scope (#143 → #137) | group buys |
| — | Domain reviewers sign requirement revisions (#242) | first-party listings |
| — | Required checks and estate onboarding (#245) | CI |
| — | Hosted agent backend and credentials (#92) | agents |
| — | Lawful basis and jurisdiction for consent (#84) | marketing |
| — | When to switch Dispatch on through activation | Dispatch |
| — | Destroy the Fly app, revoke `FLY_API_TOKEN*`, archive `larsbx/eatsbot`, set `ADDER_WS_CD` (#176) | retirement |

## Open issues by area

| Area | Issues |
| --- | --- |
| Platform and ledger | #161, #225, #245, #460 |
| Tenancy | #233 |
| Marketplace and Proof Bank | #237, #238, #239, #240, #242, #248 |
| Federation | #115, #153 |
| Commerce | #81, #82, #83, #514 |
| Group buys, clearing, capital | #137, #143, #290, #302, #304, #308, #328 |
| Sales and marketing | #84 |
| Agents | #92 |
| Retirement | #176 |
| Schools | #300 |

## Keeping this page current

When a gate, row or decision changes, change it here in the same pull request, with the
evidence (commit, run or record) in the decision record it links. Move a finished item's
detail to its decision record, not to a new dated section on this page.

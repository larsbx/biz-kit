# ADR: owned software, paid membership and a member marketplace for generated software

Date: 2026-12-09. Status: **proposed commercial and architectural direction;
no licence, membership, payment or marketplace code is delivered or activated
by this record**.

Builds on the [ethos](../ethos.md), the
[modular platform](2026-10-24-modular-business-platform.md),
the [federated marketplace](2026-10-24-federated-marketplace.md),
[multi-organization tenancy](2026-11-01-multi-organization-tenancy.md),
[ExtensionV1](2026-10-31-extension-v1-first-slice.md) with its
[registry](2026-11-01-extension-registry-stage.md) and
[release lock](2026-11-02-extension-source-lock.md),
[generation custody](2026-11-28-ui-generation-custody.md),
[generated agents](2026-11-28-ui-generated-agents.md) and
[module induction](2026-12-02-module-induction.md).

## Context

Creator platforms such as Gumroad rent a storefront. The platform holds the
account, the customer list, the payout and the right to suspend all three;
it charges a percentage of every sale; and its analytics, payout holds and
moderation are opaque to the seller. What no one does well is let a business
**own** its software and its records while still belonging to a network that
helps it sell.

Biz-kit already has the parts for the second half: a local signed ledger per
home, independent homes that federate without sharing a writer, an extension
contract with source-pinned release locks, custody of generated artifacts, and
agents that can generate UI and modules as reviewable proposals. Members build
their own domain software from these Biz-kit components. This record decides
how that is sold and how it is shared.

## Decision

Biz-kit is offered as three distinct things, each with one job:

| Offer | Paid | What it buys | What it never controls |
| --- | --- | --- | --- |
| **Licence** | once | The right to install, run and modify the purchased Biz-kit release line on the business's own machines, for ever, local-first and peer-to-peer | Network access, other members, the marketplace |
| **Membership** | recurring | Community access (member directory, peering and relays), professional guidance, and the right to **sell** generated software on the marketplace | The member's local data, commands or installed software |
| **Marketplace** | per sale, seller's own price | Discovery and sale of member-generated software to **any buyer**: a member, a Biz-kit owner, or a business with no Biz-kit at all | Either party's ledger, the buyer's activation decision |

The licence is the product; membership is the network around it. A business
that never joins, or stops paying, keeps a working business system.

## Invariants

These are the rules every later contract, model and host must keep. They are
written to be inducted (I0) and then modelled as the components arrive.

- **O1 Ownership.** A licensed installation runs, reads, writes, exports and
  restores its own data with no network, no vendor service and no membership.
  There is no remote kill switch, expiry or phone-home check on the licensed
  release line.
- **O2 Offline licence.** A licence is a signed certificate (licensee, release
  line, issue date, licence id) verified locally against a pinned Biz-kit
  public key. Verification needs no network; revocation, if ever used, is for
  fraud only, is a published signed list, and cannot stop a running home.
- **M1 Membership gates network services only.** Membership state may decide
  access to the member directory, relays, guidance and listing. It may not
  gate any local command, projection, export or installed extension. Formally:
  for every local command `c` and home state `s`,
  `admit(c, s, member) = admit(c, s, lapsed)`.
- **M2 Lapse is graceful.** When membership lapses, the member can no longer
  publish new listings; after a stated grace period its listings are withdrawn
  (`Delete`/`Tombstone`). Sales already made, and entitlements already issued,
  are unaffected.
- **S1 The member is the seller.** The selling member's home is the seller of
  record, consistent with the federated-marketplace decision: Biz-kit is not a
  central payment processor or listing authority. Payment runs through a
  payment adapter chosen per home (a merchant-of-record provider, direct card
  processing, or a regional rail), and its fees are shown to both parties.
- **B1 Anyone may buy.** Selling requires membership; buying requires
  nothing: no membership, no Biz-kit licence and no Biz-kit home. Listings
  are therefore published both to the federation and as a public web
  storefront that a buyer with only a browser can use.
- **S2 Listing is evidence, not activation.** A software listing binds the
  ExtensionV1 manifest, its release lock (full source commit and manifest
  fingerprint), the generation custody receipt where generated, and the
  declared evidence level (below). Buying never installs or activates. A
  buyer with a Biz-kit home verifies the lock on its own host and makes its
  own governance decision, and the extension starts hidden in the registry as
  today. A buyer without one receives a standalone package that verifies the
  same lock when it is installed.
- **S3 Entitlement without a shared ledger.** A sale is recorded in the
  seller's home. The buyer receives a signed entitlement to the exact locked
  release it bought, verifiable offline against the seller's key with no
  Biz-kit service; it is the same certificate format as the licence (O2). A
  buyer with a Biz-kit home also records it in its own ledger, and durable
  cross-reference ids reconcile the two. No atomic cross-ledger commit is
  assumed.
- **S4 Bought software is owned too.** O1 applies to purchased software: an
  installed, entitled release keeps working, with or without Biz-kit,
  whatever later happens to the seller, its membership or its listing.
- **P1 Two package forms.** Generated software declares the Biz-kit
  components it uses by pinned version and is sold in one or both forms,
  stated on the listing:
  - an **extension**, which depends on the buyer's own licensed Biz-kit
    installation and redistributes no components; or
  - a **standalone product**, which bundles exactly the pinned components it
    needs as a self-contained release. The buyer receives a **runtime
    licence** for those components, limited to running that product: it is
    not a Biz-kit licence and does not permit building or generating other
    software. The seller's membership carries the right to redistribute
    components this way, and the right survives for every copy already sold
    (S4) if the membership lapses.
- **P2 Truthful evidence levels.** Each listing shows the induction stage its
  rules have reached (I0 decision to I6 Lean twin) and its Proof Bank status.
  A listing may not claim a stage that `formal/link/link.py check` would not
  accept, and an unreviewed generated artifact is labelled as such.
- **G1 Guidance is a scoped grant.** Professional guidance that needs to see a
  member's records happens through an explicit, time-bounded, revocable grant
  to the advisor's principal, recorded in the member's ledger, under the
  tenancy contract. Membership alone grants an advisor nothing.

## What this does that others do not

| Weakness elsewhere | This design |
| --- | --- |
| Rented storefront, suspendable account | The shop is the member's own home (O1, S4); a withdrawn listing does not touch the business |
| Percentage of every sale | The seller sets the price; membership is the cost of selling; payment fees are passed through visibly (S1) |
| Opaque payouts and holds | Payment is the member's own adapter; every sale and entitlement is in its own ledger |
| Shallow analytics | Analytics are projections over the member's signed ledger, each figure traceable to its events |
| Buyers cannot check what they buy | Every listing carries a source-pinned lock and a stated, checkable evidence level (S2, P2) |
| Software sellers locked to one platform | Listings federate; any member home can carry them |
| Sellers limited to the platform's own users | Members sell to any business; standalone products carry their own runtime licence (B1, P1) |

Every standalone product also puts Biz-kit components into a business that
has never used Biz-kit. Those buyers are the natural audience for a full
licence, so the marketplace is also how Biz-kit itself is distributed.

And beyond selling: members can combine the marketplace with existing Biz-kit
capabilities (group buys, barter and commercial setoff, Dispatch fulfilment,
agent participants) under their own separate acceptance gates. This record
does not activate any of them.

## Components to induct

Each enters through module induction, contract first, and starts inert.

| Component | Role | First gate |
| --- | --- | --- |
| `licence_core` | Pure licence certificate format and offline verification (O2) | Contract tests with forged, wrong-key and wrong-line certificates; I2 model of O1 |
| `membership_core` | Membership state, lapse and grace; the gate predicate for network services (M1, M2) | Model proving M1 for every local command |
| `entitlement_core` | Signed entitlement to an exact release lock; offline verification; reconciliation ids (S3, S4) | Replay of sale/entitlement sequences across two homes |
| Software listing profile v1 | `bizkit.marketplace.listing.v1` extended for software: manifest, release lock, component pins, package forms, evidence level (S2, P1, P2) | Exact-shape parser with substitution and over-claim negatives |
| Standalone packaging | Builds a self-contained release from a locked extension and its pinned components, with the runtime licence embedded (P1) | Package installs and verifies its lock and entitlement on a machine with no Biz-kit |
| Public storefront | Read-only web projection of a home's listings and checkout for buyers without Biz-kit (B1) | Purchase by a browser-only buyer yields a verifiable entitlement |
| `payment_port` | Adapter port for per-home payment providers (S1) | Pure port and a test adapter; no live provider |

## Phases

| Phase | Scope | Done when |
| --- | --- | --- |
| C0 | Licence and offline verification in the packaged releases | A release installs, verifies its licence and runs with all networking disabled |
| C1 | Membership and guidance grants | A lapsed home passes the same local test suite as a member home; an advisor grant is issued, used and revoked |
| C2 | First-party listings | Biz-kit's own extensions are listed, sold through one payment adapter and installed by a second home from its entitlement |
| C3 | Member listings | A member sells a generated extension to another member, and a standalone product to a buyer with no Biz-kit; both entitlements verify offline; the buyer's host refuses a lock mismatch |
| C4 | Federation | Two independently run homes discover and buy each other's listings without a central service |

C1, C2 and C3 have in-process gate tests
(`apps/storefront_host/test/phases/c1_test.exs` and `c2_c3_test.exs`), with
the homes as separate states in one process. C1 runs one script of local
commands through `StorefrontHost.Home` on a member home and a lapsed one and
requires equal results and equal homes, membership aside; the same script
runs over 200 random memberships, and an advisor grant is issued, read on
site and over the relay, and revoked.

C0 runs on a packaged release: `scripts/home-release-offline.sh` builds the
`home` release (the licence, entitlement, membership and guidance components
behind `StorefrontHost.Home`, with no web server, database or network
service), installs it by unpacking its tarball, and inside a network
namespace with only a down loopback, where TCP to an outside address and to
localhost is refused, verifies the licence and the bought entitlement from
files alone, installs, and runs twice from the saved home with a lapsed
membership. A tampered licence and a wrong package lock are refused and
install nothing. CI runs it in the `storefront_host` workflow.

C4 runs across separately running installations:
`scripts/federation-two-homes.sh` starts each home as its own OS process
(`mix storefront.home`), with its own store, signing key and port, serving a
signed feed of its listings at `/feed.json`. Each home's owner hands the
other only its URL and key fingerprint. With each command a separate process
(`mix storefront.peer`), each home follows the other, pinning the key by its
fingerprint, syncs the other's feed, buys its listing and installs it from
the entitlement. A third home serving the same actor under another key is
refused; when a seller stops, the buyer unfollows it and keeps its install,
and the kept entitlement still verifies offline. No directory or relay is
involved. The rules (F1-F5, `StorefrontHost.Peers`) are modelled in
`formal/quint/obligations/storefront_host_federation.qnt`; CI runs the gate
in the `storefront_host` workflow.

Membership across homes (rules V1-V5, `StorefrontHost.MemberCert` and
`StorefrontHost.Peers`; `formal/quint/obligations/storefront_host_membership.qnt`)
carries S1 and M2 past a single installation. **Decision, which the owner
may overturn:** Biz-kit, as vendor, signs a membership certificate for each
seller (tag `biz-kit.member.v1`: actor, key fingerprint, paid-through day,
grace days, issue day, vendor key id). A buyer home checks it offline
against the same vendor keys it trusts for its licence (`trust.json`); no
Biz-kit service is consulted, so membership remains a network service in
M1's sense and gates no buyer's local command. A seller serves its
certificate at `/member.json` and carries it in its feed. Then a buyer:

- **V1** may follow a seller by its certificate alone, pinning the key the
  vendor vouches for. This answers how a buyer first learns a seller's
  fingerprint: from the vendor, not out of band. Following by fingerprint
  still works.
- **V2** shows and buys a seller's listings only while the certificate is
  active or in grace, and withdraws them after grace.
- **V3** refuses in grace a feed that adds a release (M2).
- **V4** installs a purchase whose entitlement is dated on a day the seller
  was a member, and not after today, whatever the seller's status since: a
  seller's lapse, withdrawal or disappearance never strands what was bought
  (S4; owner decision D3, 2026-12-29). An install already made is never
  removed.
- **V5** accepts a certificate only for the pinned key, and replaces the held
  one only with one paid further.

The C4 gate now follows by certificate and refuses a home with no
certificate and one whose membership has lapsed. A certificate cannot yet be
withdrawn before its paid-through day; the owner has decided it will be,
stopping new sales only (D3, gate N4). The buyer's clock is trusted, and an
entitlement's date is the seller's signed claim.

C2 and C3 also run across separately running installations:
`scripts/marketplace-separate-homes.sh` starts Biz-kit's own home, selling
its extension, and a member's home, selling its generated release as an
extension and as a standalone product, each as its own OS process. A member
home, each command its own process, follows both by certificate, buys and
installs both releases, and checks both kept entitlements offline; its host
refuses the member's entitlement against another lock. A buyer with no
Biz-kit uses only curl and Node: it buys the standalone product over plain
HTTP, downloads the entitlement, the seller's keys and the verifier page,
and after the seller has stopped checks the entitlement with that page's
own code (`scripts/verify-entitlement.mjs`), which refuses another holder
and another lock. CI runs it in the `storefront_host` workflow.

C1 runs across separately started processes too:
`scripts/c1-separate-homes.sh` installs a lapsed home and a member home from
files and, each command its own OS process (`mix storefront.local`), runs
the C1 local suite (`StorefrontHost.C1`, shared with the in-process gate) on
each; their digests, results and home membership aside, must be equal, and
a home with other local data gives another digest. On the member home an
advisor grant is issued, used on site and over the relay, and revoked, one
process per step restoring and saving the home; on the lapsed home all of
that works on site and only the relay read is refused. The relay read is
the call a relay would make: no relay service is built.

The plain buyer also gets the standalone package itself (gate N3,
`scripts/standalone-delivery.sh`): a home selling a release in standalone
form serves each delivered order a bundle (`POST /orders/:id/package`) of
the package, a runtime licence made out to the buyer, and the entitlement.
The buyer checks it with the seller's verifier page's own code
(`scripts/install-standalone.mjs`): the lock by hashing the shipped
preimage, every component's digest, the entitlement and the licence, in
`PackageCore.install_wire/5`'s order, and installs it; it refuses a changed
component, another seller's package and another holder, writing nothing.

**Next: the network MVP.** The `home` release serves a durable seller home
that survives SIGKILL (gate N1); a buyer with no Biz-kit installs a
standalone package delivered over HTTP (N3); and C0–C4 run as separate
processes on one machine, with C1–C4 also passing among three homes and a
plain buyer, each in its own namespace on a virtual network (N2). Key custody,
ledger-backed homes and hosting are gates N4–N7 of
[the roadmap](../roadmap.md#the-network-mvp), with the owner's decisions D1–D6
of 2026-12-29 in [its decisions table](../roadmap.md#owner-decisions).

## Consequences

- The business model has two revenue lines (licences, memberships) and no
  dependence on a share of member sales.
- Biz-kit must keep supporting licensed release lines without membership, so
  update, security-fix and support policy for each line must be published.
- Marketplace quality depends on review and evidence, not on control of the
  buyer's install; S2 and P2 are the main defence against poor software.
- Every new commercial component takes the induction path, which slows the
  first sale in exchange for rules that are modelled and replayed.

## Limits and non-goals

- This is not legal, tax or licensing advice. The licence text, the
  marketplace terms, consumer-law obligations and tax treatment of software
  sales in each jurisdiction need professional review before C2.
- Biz-kit does not become merchant of record, hold funds or settle payments.
  A member who uses direct processing carries its own tax obligations.
- A listing's evidence level states what was checked, not that the software
  is fit for purpose or free of defects.
- No hawala, barter, group-buy, producer-capital or cooperative effect is
  activated by this record; each keeps its own gates.

## Open questions for the owner

1. **Updates.** Are updates within a release line included with the licence,
   tied to membership, or sold as a new line? Security fixes for a licensed
   line should be free under any option.
2. **Selling fee.** Proposed: no percentage of sales. Alternative: a small
   flat listing fee. Either must be shown to the seller before it lists.
3. **Runtime licence terms.** May a standalone buyer modify the product,
   or receive its source? And may a seller charge separately for support or
   updates of a standalone product?
4. **Relation to cooperative membership.** The producer-capital preview models
   an annual membership class. Is the platform membership the same
   instrument, a separate one, or a tier of it? *Partly decided 2026-12-29:*
   the $250 contribution, membership, licences and seller revenue are
   accounted for separately; the contribution's legal form is #328.
5. **Licence scope.** Per business, per home, or per device, and how a
   business moves a licence between machines.
6. **Source access.** Does "own it" include the source of the purchased line,
   and under what licence may members modify and run it?
7. **Membership certificates.** Should Biz-kit, as vendor, sign members'
   certificates (V1-V5 above), or should membership across homes rest on
   something else, such as a member directory or the peers' own word? And
   must a certificate be revocable before its paid-through day, for fraud or
   a chargeback? *Decided 2026-12-29 (D3):* vendor-signed, and revocable
   early; revocation stops new listings and sales and never affects a
   purchase already made. *Built (gate N4):* a numbered, cumulative revocation
   list signed by the vendor key, which any home serves and a buyer learns
   from any peer when it syncs (`StorefrontHost.Revocations`, rules R1-R3,
   formal/quint/obligations/storefront_host_revocation.qnt). The vendor key is
   kept outside the repository and rotated by key id, and each home rotates
   its own key. Buyers advance on a vendor-signed extension of their saved
   history. Only locally recorded purchases can use a retired key. This
   provides local continuity even if a partition hides later rotations
   (rules K1-K2,
   formal/quint/obligations/storefront_host_rotation.qnt;
   [key custody](../n4-key-custody.md)).

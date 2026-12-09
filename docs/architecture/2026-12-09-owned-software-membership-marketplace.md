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
| **Marketplace** | per sale, seller's own price | Discovery and sale of member-generated software to other Biz-kit owners | Either party's ledger, the buyer's activation decision |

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
- **S2 Listing is evidence, not activation.** A software listing binds the
  ExtensionV1 manifest, its release lock (full source commit and manifest
  fingerprint), the generation custody receipt where generated, and the
  declared evidence level (below). Buying never installs or activates: the
  buyer's own host verifies the lock and makes its own governance decision,
  and the extension starts hidden in the registry as today.
- **S3 Entitlement in both ledgers.** A sale is recorded in the seller's home;
  the buyer's home records a signed entitlement to the exact locked release it
  bought, verifiable offline against the seller's key. Durable cross-reference
  ids reconcile the two; no atomic cross-ledger commit is assumed.
- **S4 Bought software is owned too.** O1 applies to purchased extensions: an
  installed, entitled release keeps working whatever later happens to the
  seller, its membership or its listing.
- **P1 Components are dependencies, not copies.** Generated software declares
  the Biz-kit components it uses by pinned version; it does not redistribute
  them. A buyer runs it on its own licensed installation, so the buyer must
  hold a licence compatible with those pins. The listing states them.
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
| Software listing profile v1 | `bizkit.marketplace.listing.v1` extended for software: manifest, release lock, component pins, evidence level (S2, P1, P2) | Exact-shape parser with substitution and over-claim negatives |
| `payment_port` | Adapter port for per-home payment providers (S1) | Pure port and a test adapter; no live provider |

## Phases

| Phase | Scope | Done when |
| --- | --- | --- |
| C0 | Licence and offline verification in the packaged releases | A release installs, verifies its licence and runs with all networking disabled |
| C1 | Membership and guidance grants | A lapsed home passes the same local test suite as a member home; an advisor grant is issued, used and revoked |
| C2 | First-party listings | Biz-kit's own extensions are listed, sold through one payment adapter and installed by a second home from its entitlement |
| C3 | Member listings | A member sells a generated extension to another member; both ledgers reconcile; the buyer's host refuses a lock mismatch |
| C4 | Federation | Two independently run homes discover and buy each other's listings without a central service |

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
3. **Buyers.** Proposed: any licence holder may buy; only members may sell.
4. **Relation to cooperative membership.** The producer-capital preview models
   an annual membership class. Is the platform membership the same
   instrument, a separate one, or a tier of it?
5. **Licence scope.** Per business, per home, or per device, and how a
   business moves a licence between machines.
6. **Source access.** Does "own it" include the source of the purchased line,
   and under what licence may members modify and run it?

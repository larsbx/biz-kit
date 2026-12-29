# Platform membership through the cooperative

Settles open questions 4 and 7 of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md)
on the owner's decision of 2026-12-22: everything to do with membership is
routed through the cooperative. Before this, the platform membership that
gates network services ([membership_core gate](2026-12-09-membership-core-gate.md))
was a paid-through day set by each host, and membership certificates were
signed by Biz-kit as vendor. Neither had any link to the cooperative's
membership on its signed Log.

Obligation: `membership_core.cooperative` in
[formal/registry.json](../../formal/registry.json), proved in
[BizKitMembershipCooperative.lean](../../formal/lean/BizKitMembershipCooperative.lean).

## Decisions

- **A home is a business entity in a cooperative chapter.** Its platform
  membership is derived from that entity's membership records on the Log
  (`CoopSubstrate.Projections.Membership.entity_memberships/3`) by
  `MembershipCore.Cooperative.membership/2`, and from nothing else.
- **Only a confirmed member counts (C1).** A record in any lifecycle state but
  `member` grants nothing: `invited`, `probationary`, `in_cure`, `hardship` and
  every terminal state count as not a member. With no confirmed, paid-up
  member the home is lapsed on every day (C2).
- **Several members: the best of them (C3).** On each day the entity has the
  best status any of its members' records gives it: it is active until the
  latest paid-through day and in grace until the latest end of grace.
- **Dues are paid to the cooperative and recorded on its Log.** A steward
  signs `MembershipDuesPaid` (member, entity, `paid_on`, `days`,
  `grace_days`). The append gate refuses it for an unknown membership
  (`{:no_membership, member, entity}`), one that has ended
  (`{:membership_ended, state}`), a malformed day or period
  (`:malformed_dues`), or dues that would run past 9999-12-31, grace included
  (`:dues_out_of_range`). That last bound, the last day with a four-digit ISO
  8601 date, is checked on day numbers before any date arithmetic:
  `Date.add/2` takes time in the size of its argument, so an unbounded `days`
  would stall the Log. Certificates and the derivation refuse the same
  (`MembershipCore.Membership.fits?/2`). The fold extends the paid-through day
  by G7 of the gate, and lifecycle events keep the dues. Dues never change the
  lifecycle state.
- **One rule, stated twice, held equal.** The core names no domain (P10 of the
  [domain port](2026-12-22-domain-port.md)), so `coop_substrate` cannot call
  `MembershipCore`. `Projections.Membership.extend/2`, which the gate and the
  fold share, states G7 and the bound itself. A property test
  (`apps/coop_substrate/test/membership_dues_rule_test.exs`, membership_core a
  test-only dependency) holds it to `Membership.renew/3` and `fits?/2` on every
  input, refusals included; changing the core's copy so G7 extends from the
  payment day alone fails it.
- **The key fence is unchanged.** `MembershipDuesPaid` has no `:pubkey` field
  and binds no key. The reviewed type inventory hash of
  `coop_substrate.key_fence` (`types_reviewed_sha256` in
  `formal/registry.json`) is re-pinned for exactly this one added type:
  without it, the inventory hashes to the previous pin.
- **No host renews a membership.** `Home.renew` and `Marketplace.renew` are
  gone. A host takes in the membership the cooperative grants with `adopt/2`
  (`Home`, `Marketplace`, `MembershipCore.Seller`), which accepts only the
  host's own home. `admit/3`, the `Seller` rules and the gate model are
  unchanged: they decide on the derived membership exactly as before (C4).
- **The cooperative signs membership certificates.** `StorefrontHost.MemberCert`
  (tag `biz-kit.member.v2`) is issued only from cooperative records, names
  the chapter and the entity as well as the actor and key fingerprint, and is
  signed by a cooperative key. A home checks it offline against the
  cooperative keys it trusts for membership (`Peers.new/2`,
  `cooperative.json`), which are not the vendor keys that check its licence.
  Vendor-signed `v1` certificates no longer count. Licences stay
  vendor-signed.
- **An installed home reads its membership from a certificate.**
  `install.json` no longer carries a paid-through day. An optional
  `member.json`, signed by a trusted cooperative key for the business the home
  is named for, gives the membership; with none, a forged one or one for
  another business, the home is lapsed. Membership never changes whether a
  release installs (M1).

## Not decided here

- **Revocation before the paid-through day** (the second half of question 7).
  A departure ends the derived membership as soon as a host derives it again
  from the Log, but a certificate already issued stays valid until its grace
  ends. Short certificate lifetimes, or a revocation list, are open.
- **Which cooperative keys a home trusts**, and how the cooperative publishes
  and rotates them. The demo uses one fixed demo key.
- **The price, period and grace** of the dues: the steward records what was
  paid; the cooperative's rules decide what that should be.
- **Whether dues should be a ledger-backed payment** (a capital or obligation
  event) rather than a record of one made elsewhere.

## Evidence

| What | Where |
|---|---|
| C1–C3 proved for every list of records and every day; a control that reads dues whatever the state breaks C1 | `formal/lean/BizKitMembershipCooperative.lean` |
| The derivation, exhaustively over two records and 25 days; `Seller.adopt/2` | `apps/membership_core/test/membership_core/cooperative_test.exs` |
| `MembershipDuesPaid`: gate, fold, G7, survival through lifecycle events, steward only | `apps/coop_substrate/test/membership_dues_test.exs` |
| Certificates issued only from confirmed, paid-up records; tampering, other cooperatives, `v1` refused | `apps/storefront_host/test/storefront_host/member_cert_test.exs` |
| Install's membership from `member.json` only | `apps/storefront_host/test/storefront_host/install_test.exs`, `scripts/c1-separate-homes.sh` |

No artifact links the Elixir derivation to the Lean model; the contract
tests state the same rules.

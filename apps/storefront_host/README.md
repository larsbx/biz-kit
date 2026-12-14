# storefront_host

A local, in-memory demo host for the public storefront
([storefront_core](../storefront_core/README.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md) B1, S1, S3).

```sh
cd apps/storefront_host
mix storefront.demo                    # http://localhost:4000 (--port N)
mix storefront.verify entitlement.json keys.json --holder NAME --lock LOCK
```

1. Open the page: one listing, its price with the payment fee shown, its
   evidence stage and release lock.
2. Buy under any holder name. The order page shows a token once.
3. Download the entitlement (a signed JSON document) and save `/keys.json`.
4. With the server stopped, `mix storefront.verify` checks the entitlement
   from the two files alone. Change one byte of it and it is refused.

| Module | Role |
| --- | --- |
| `StorefrontHost.Demo` | A fresh Ed25519 key, a shop selling its releases, and their honest listings, published through `StorefrontCore.publish/5` |
| `StorefrontHost.Marketplace` | A selling home: membership (`MembershipCore.Seller`) composed with the storefront and standalone packaging (obligation `storefront_host.marketplace`, H1-H3) |
| `StorefrontHost.Server` | The store in an Agent and `StorefrontCore.Web` on Bandit, supervised together |
| `StorefrontHost.Verify` | Offline verification of an entitlement against the published keys |

What it is not: payments go through `PaymentPort.TestAdapter` only, so no
card is charged; the store lives in memory and the signing key is fresh on
every start; it listens on 127.0.0.1. The sample listing is honest about
itself: a generated release whose host verified nothing (stage I0) and did
not review it, so it is labelled unreviewed.

## Phase gates

`test/phases/c2_c3_test.exs` runs the ADR's C2 and C3 gates through
`StorefrontHost.Marketplace`: Biz-kit's own extension sold and installed by a
second home; a member's generated extension sold to another member; a
standalone product installed by a buyer with no Biz-kit, which runs only that
product; both entitlements verified offline from JSON files; a lock mismatch
refused by the buyer's host and by the standalone installer. The homes run in
one process, not as separately running installations.

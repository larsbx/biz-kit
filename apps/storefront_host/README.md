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
| `StorefrontHost.Demo` | A fresh Ed25519 key, a shop selling one release, and its listing, published through `StorefrontCore.publish/5` |
| `StorefrontHost.Server` | The store in an Agent and `StorefrontCore.Web` on Bandit, supervised together |
| `StorefrontHost.Verify` | Offline verification of an entitlement against the published keys |

What it is not: payments go through `PaymentPort.TestAdapter` only, so no
card is charged; the store lives in memory and the signing key is fresh on
every start; it listens on 127.0.0.1. The sample listing is honest about
itself: a generated release whose host verified nothing (stage I0) and did
not review it, so it is labelled unreviewed.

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
| `StorefrontHost.Home` | One business's home: licence trust, held and installed releases (`EntitlementCore.Owner`) and its guidance ledger (`GuidanceCore.Ledger`), every command through `MembershipCore.admit/3`; local commands never read the membership (obligation `storefront_host.home`, H4-H6) |
| `StorefrontHost.Install` | The `home` release's installer: verifies the licence and the entitlement from an install directory, installs, saves the home and restores it on the next run (obligation `storefront_host.install`, I1-I4) |
| `StorefrontHost.Marketplace` | A selling home: membership (`MembershipCore.Seller`) composed with the storefront and standalone packaging (obligation `storefront_host.marketplace`, H1-H3) |
| `StorefrontHost.Server` | The store in an Agent and `StorefrontCore.Web` on Bandit, supervised together |
| `StorefrontHost.Verify` | Offline verification of an entitlement against the published keys |

What it is not: payments go through `PaymentPort.TestAdapter` only, so no
card is charged; the store lives in memory and the signing key is fresh on
every start; it listens on 127.0.0.1. The sample listing is honest about
itself: a generated release whose host verified nothing (stage I0) and did
not review it, so it is labelled unreviewed.

## Phase gates

`test/phases/c1_test.exs` runs the C1 gate through `StorefrontHost.Home`:
one script of local commands (licence check, accepting, installing and
running a bought release, granting, revoking, on-site reads, export) gives
equal results and equal homes, membership aside, on a member home and a
lapsed one, and over 200 random memberships; only the relay read, the one
network command, tells them apart. An advisor grant is issued, read on site
and over the relay, and revoked, and the ledger records each step.

`test/phases/c2_c3_test.exs` runs the ADR's C2 and C3 gates through
`StorefrontHost.Marketplace`: Biz-kit's own extension sold and installed by a
second home; a member's generated extension sold to another member; a
standalone product installed by a buyer with no Biz-kit, which runs only that
product; both entitlements verified offline from JSON files; a lock mismatch
refused by the buyer's host and by the standalone installer. The homes run in
one process; `scripts/marketplace-separate-homes.sh` (below) runs them as
separately running installations.

`scripts/home-release-offline.sh` runs the C0 gate on the packaged `home`
release: unpacked from its tarball, it verifies its licence, installs and
runs twice inside a network namespace with no interface up, and refuses a
tampered licence and a wrong package lock. It needs root or sudo for
`unshare --net`. To try it by hand:

```sh
MIX_ENV=prod mix release home
_build/prod/rel/home/bin/home eval 'StorefrontHost.Demo.install_files("/tmp/h")'
sudo unshare --net -- _build/prod/rel/home/bin/home eval 'StorefrontHost.Install.main(["install", "/tmp/h"])'
```

`scripts/federation-two-homes.sh` runs the C4 gate across separate OS
processes: two homes, each serving its own store, a signed feed at
`/feed.json` and a demo membership certificate at `/member.json`, follow
each other by URL alone (the certificate vouches for the key), sync each
other's feed, buy each other's listing and install it. A home serving the
same actor under another key, a home with no certificate and one whose
membership has lapsed are refused, and a buyer keeps its install after the
seller stops and is unfollowed. Listings are shown and bought only while
the seller's certificate is active or in grace (rules V1-V5,
`StorefrontHost.MemberCert`). Demo certificates are signed by a public demo
vendor key from a fixed seed, so they prove nothing. `test/phases/c4_test.exs` runs the
same flow over HTTP in one test process.

`scripts/marketplace-separate-homes.sh` runs the C2 and C3 gates across
separate OS processes: Biz-kit's own home sells its extension, a member's
home sells its release as an extension and, with `--standalone`, as a
standalone product. A member home buys and installs both and checks both
entitlements offline, refusing one against another lock. A buyer with no
Biz-kit uses curl, Node and independently provisioned buyer tools. It saves
the seller's certificate, keys and entitlement, pins the verified purchase
and checks the entitlement offline after the seller stops. See the
[N3 buyer procedure](../../docs/n3-buyer-trust.md) for both commands, the
independent trust inputs and the limits of the demo keys.

`scripts/c1-separate-homes.sh` runs the C1 gate one OS process per command
(`mix storefront.local`): the C1 local suite gives a lapsed and a member home
the same digest, and an advisor grant is issued, used and revoked, each step
restoring and saving the home in its directory:

```sh
mix storefront.local demo-files /tmp/h
mix storefront.local suite /tmp/h
mix storefront.local install /tmp/h
mix storefront.local grant /tmp/h "Bea Books" ledger 2026-12-31 2026-12-17
mix storefront.local read /tmp/h "Bea Books" ledger 2026-12-18
mix storefront.local revoke /tmp/h "Bea Books" 2026-12-19
``` By hand, from this directory:

```sh
mix storefront.home https://alpha.example/actor bakery --port 4101 --info alpha.json
# in another shell (init trusts the demo vendor key unless given a trust.json):
mix storefront.peer init /tmp/b "Beta Home"
mix storefront.peer follow /tmp/b https://alpha.example/actor http://127.0.0.1:4101
mix storefront.peer sync /tmp/b
mix storefront.peer buy /tmp/b https://alpha.example/actor bakery
mix storefront.peer installed /tmp/b
```

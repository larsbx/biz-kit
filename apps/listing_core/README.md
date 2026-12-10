# listing_core

The software listing profile `bizkit.marketplace.software.v1`: a pure check
that a software listing is truthful before a home publishes it or shows a
peer's ([decision](../../docs/architecture/2026-12-09-listing-core-profile.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Function | Role |
| --- | --- |
| `ListingCore.admit/3` | Admits a listing.v1 snapshot with a `"software"` object exactly when it is truthful, given the manifest it ships and what the host verified; otherwise names the first rule broken (L1–L8) or `:shape` |

A listing pins an exact release (full commit, the manifest's id, version and
fingerprint), states its package forms and the components a standalone form
bundles (P1), and claims no more evidence than the host verified, labelling a
generated, unreviewed release as such (P2). The base snapshot is
`FederationCore.Marketplace`'s, the lock `BizKit.Extension.ReleaseLock`'s.
The rules are modelled in `formal/quint/obligations/listing_core_profile.qnt`
and `formal/lean/BizKitListingCoreProfile.lean`;
`test/listing_core/formal/profile_replay_test.exs` drives `admit/3` through
the model's committed traces.

```sh
mix test
python3 -I ../../formal/link/link.py mutants listing_core.profile
```

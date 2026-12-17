# storefront_core

The public storefront of a seller's home: anyone with only a browser buys a
release and gets an entitlement they can verify offline, without an account
([decision](../../docs/architecture/2026-12-09-storefront-core-purchase.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Module | Role |
| --- | --- |
| `StorefrontCore` | Pure rules: `publish/5` (W1: only a listing `ListingCore` admits, of the lock the shop sells), `checkout/5` (W2: any holder name, the token kept as a digest), `pay/3` and `reconcile/3` (W3: a capture is entitled at once, once), `deliver/3` (W4: the order's own token, checked first) and `withdraw/2` (W5: hidden at once, withdrawn from the shop once no charge is pending) |
| `StorefrontCore.Receipt` | W6: the entitlement as a portable JSON document, and `verify/4` against the published keys, offline |
| `StorefrontCore.Web` | The thin Plug layer a host mounts: the catalogue, `/keys.json`, checkout and the entitlement download; random order ids and tokens, escaped HTML, tokens never in a URL |
| `priv/static/verify.html` | W6 in the browser: one self-contained page, served at `/verify`, that checks an entitlement against the seller's keys with Web Crypto and sends nothing; it agrees with `Receipt.verify/4` on the shared vectors in `test/fixtures/receipt_vectors.json` (`node --test apps/storefront_core/test/js/verify.test.mjs`) |

It admits listings through `listing_core`, charges through `payment_port`
and issues entitlements through `entitlement_core`. The host keeps the
signing key, the store's persistence and the live payment adapter. The
rules are modelled in `formal/quint/obligations/storefront_core_purchase.qnt`
and `formal/lean/BizKitStorefrontCorePurchase.lean`;
`test/storefront_core/formal/purchase_replay_test.exs` drives
`StorefrontCore` through the model's committed traces, and
`test/storefront_core/web_test.exs` is the ADR's gate over HTTP.

```sh
mix test
python3 -I ../../formal/link/link.py mutants storefront_core.purchase
```

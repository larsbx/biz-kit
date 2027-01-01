# Catalog, welcome gifts and stock through restaurant delivery

Implementation base: `f888992d1d99e0a6a9e4eee789b807891be6fd74`.
This increment adds acceptance gates. A passing control test or a submitted
workflow does not establish that either end-to-end gate has executed.

## Source gate

`apps/dispatch/integration_test/restaurant_handoff_acceptance_test.exs` now has
five scenarios. The original three remain: delivery with worker recovery and
receipt replay, endpoint outage recovery, and delayed pickup after kitchen
cancellation. Two additional scenarios cover:

1. Governance grants separate catalog and stock operator keys. Operators use
   the actual HTTP prepare/sign/submit path to publish a paid product and a
   `top_tier` welcome gift, set both recipes and receive stock. A catalog-only
   key cannot change a recipe. Signed-in LiveView checkout selects the gift.
   Both lines hold the same ingredient; kitchen preparation commits both
   portions. Automatic Dispatch assignment and authenticated courier receipts
   finish the same order. Worker restart and duplicate dropoff preserve the
   assignment and ledger head, and stock remains consumed exactly once.
2. A paid basket plus its gift exceeds available ingredient stock. Admission
   refuses the whole order without a partial hold or a new ledger event.

Run the existing `scripts/test-procurement-dispatch.sh` with its disposable
PostgreSQL prerequisites. The source receipt now requires all **five**
restaurant tests without exclusions or skips before recording
`restaurant_catalog_gift_stock_delivery` and
`restaurant_gift_stock_shortage_atomic`. Runner negative controls reject the
old three-test summary, an omitted new scenario and skipped/failed scenarios.

## Packaged gate

Run `bash scripts/test-restaurant-dispatch-packaged.sh` from a clean checkout.
Requirements: Elixir 1.19.0, OTP 27.3.4, Rust 1.91.1, Python 3, OpenSSL,
PostgreSQL clients and a fresh disposable PostgreSQL 16/PostGIS instance.
Use an account allowed to create/drop databases and install migration extensions:

```sh
export EVENTSTORE_HOST=127.0.0.1
export EVENTSTORE_USERNAME=postgres
export EVENTSTORE_PASSWORD=postgres
export PROCUREMENT_DISPATCH_ACCEPTANCE=disposable-local-postgres
bash scripts/test-restaurant-dispatch-packaged.sh
```

The runner builds **two different archives**, records their hashes and embeds
the exact checkout SHA in each. Compile-time operational database credentials
are removed. It uses fresh, independently named loopback databases and drops
only databases it created. The restaurant archive uses the normal production
`restaurant` release and contains no Dispatch application. The Dispatch archive
uses the existing guarded `dispatch_acceptance` **test** profile and starts no
canonical business appender. Each Dispatch action owns a fresh bundled ERTS
process and the same persisted assignment. Its fixture state now binds the
domain (`restaurant` or the historical default `procurement`) to prevent
cross-domain reuse; the existing procurement fixtures keep their wire fields.

The acceptance copy of the production restaurant archive embeds a test-only
local-file coordinator **after** assembly. It invokes `RestaurantHost.Orders`
inside the packaged host for checkout and kitchen actions. Governance and
catalog/stock keys stay in a separate operator process, which uses signed
HTTP commands. The host holds only its configured storefront and board keys.
Dispatch talks to it over verified loopback HTTPS through a fixture proxy.
Unknown-CA and wrong-hostname probes must refuse before forwarding HTTP.
Courier actions use the authenticated Dispatch router inside the packaged
test VM and retain unauthenticated and missing-CSRF refusal checks.

The runner checks both stock portions at placement and preparation, one
assignment, early dropoff refusal, pickup refusal while the host is down,
host replay after restart, worker recovery, completed courier delivery and
inert receipt replay. It binds canonical custody events to the actual SQL
order/load/assignment, signer identity, code digests and verified ledger head.
Only after successful runtime checks **and cleanup** does it atomically write:

`.artifacts/restaurant-dispatch-packaged/<full-SHA>/run/receipt.json`

The receipt identifies the exact source revision, both archive hashes, named
checks, separate process observations and log hashes. A failed rerun removes
an earlier success receipt. The new workflow uploads diagnostics even on
failure; the existence of uploaded diagnostics is not success evidence.

## Evidence boundary and remaining work

Both gates use synthetic data. Receipts are **unsigned runner observations**.
The packaged gate explicitly records `restaurant_profile: prod`,
`dispatch_profile: test`, `browser_checkout: false` and `live_delivery: false`.
It does not claim an independent signed attestation, a deployed host,
production Dispatch integration configuration, an external IdP, browser
checkout or a physical delivery. The source gate supplies the signed-in
LiveView checkout coverage; those two scopes must remain distinct.

Remaining obligations after these gates actually pass:

- Exercise graphical sign-in, catalog/gift checkout, kitchen pairing and
  courier sessions across production-configured packaged services.
- Extend packaged exception coverage to kitchen cancellation followed by
  delayed pickup (the source test already covers it).
- Implement the selected commit-time authority policy before claiming that
  an activation waiting on occupancy cannot commit after authority lapses.
- Obtain observed host/CD acceptance and infrastructure/token/archive
  retirement evidence. These fixtures do not authorize or perform deployment.
- Close the separately tracked complete-lock audit and location-acceptance
  failures without treating a delivery pass as evidence about either gate.

See the [decommission checklist](2026-11-07-eatsbot-decommission.md) and
[issue #176](https://github.com/larsbx/biz-kit/issues/176).

## Cold catalog replay startup

The paired gate exposed a cold-start dependency: replaying the catalog invokes
Money/Localize before the host itself starts. The restaurant release now lists
`commerce_core` before `coop_substrate`, so the locale loader is running when
the canonical ledger replays catalog events. The test-only eval coordinator
mirrors that explicit order. This does not change admission, historical events,
or replay verification. The outage/restart scenario must still recover the
same canonical head and assignment; hosted acceptance is required for the fix.

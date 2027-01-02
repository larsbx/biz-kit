# Catalog, welcome gifts and stock through restaurant delivery

[#594](https://github.com/larsbx/biz-kit/pull/594) merged at
`80baa69acb044a442a2fafa39160461b782ef781`. Its
[source](https://github.com/larsbx/biz-kit/actions/runs/53222942943) and
[paired archive](https://github.com/larsbx/biz-kit/actions/runs/53222943242)
results apply to the earlier gate at `ae006bdc03a28a96ef735d1e7fa44a50cb7449a0`.
The January 2 extension requires a v2 receipt covering two independent
scenarios. A v1 pass cannot supply that evidence.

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

### January 2 exception and recovery scenarios

Both cases start from fresh chapters, tenants, keys and database pairs.
Each reserves both portions at placement and commits both at preparation.
A cold start must reconstruct the same head, order, signed history and zero
remaining ingredient stock. Each Dispatch call runs in a new bundled VM.

| Fault or retry | Required observation |
| --- | --- |
| Dropoff before pickup, then pickup with host offline | Authenticated portal refuses each with 422. Restart and repoll recover the same accepted head and active trip. |
| Lose a successful pickup or dropoff reply | The proxy reads the host's HTTP 201 and closes without forwarding it. Portal reports 422 while inspection already shows the one new signed event. |
| Restart and poll after each lost reply | Pickup leaves the same assignment active. Dropoff has already completed the order while SQL is still active. A fresh poll completes that same assignment. |
| Retry each lost operation, then duplicate it again | Both calls return portal 200. The sequence, hash, signed custody prefix, stock and trip stay unchanged. The only custody events are accept, pickup and delivery in order. |
| Interrupt acceptance before the host sees it | Forward work reads but return 503 on the signed write. The worker exits with a single SQL `PLANNED` trip. Host remains ready with no custody event. |
| Kitchen cancels the prepared order | Board 1 signs one order step at version 3. The order is cancelled with no handoff. Previously consumed ingredients stay consumed. |
| Late pickup before and after reconciliation | Sign the same pickup command with the original code and persisted trip. Both host responses must be 422 with `delivery_order_not_ready`. A second cold start and poll move only SQL to `CANCELLED`. Another poll changes nothing. |

The late command uses `RestaurantDelivery.publish_automated/2` directly.
The portal would reject a planned or cancelled trip before contacting the
host. This case tests host admission of a delayed command with a valid
signature. It makes no claim that a courier physically collected anything.
A cancellation request after custody requires separate reconciliation.

After both runs and cleanup, the runner writes
`.artifacts/restaurant-dispatch-packaged/<full-SHA>/run/receipt.json`
atomically. It records the revision, archive hashes, SQL snapshots, host
checkpoints, interruption observations and relative log hashes. It omits
handoff codes. A failed rerun clears the earlier receipt. Uploaded diagnostics
alone do not establish success.

### Formal checks and replay

Run from the repository root with the pinned tools. Set `revision` to the
tested checkout when replaying an existing artifact.

```sh
revision=$(git rev-parse HEAD)
python3 -I -m unittest discover -s tests/restaurant_delivery
python3 -I -m unittest discover -s formal/eatsbot
bash formal/quint/eatsbot_salvage_check.sh
(cd formal/lean && lake build BizKitRestaurantHandoff && lake env leanchecker --fresh BizKitRestaurantHandoff)
python3 -I formal/eatsbot/replay.py ".artifacts/restaurant-dispatch-packaged/$revision" --revision "$revision"
```

`BizKitRestaurantHandoff` proves prefix preservation for arbitrary input
lists, cancellation closure under any suffix, and idempotence across restart
and poll. `eatsbot_restaurant_handoff.qnt` separates host state, SQL status,
receipt counts and the last reply. It checks both traces, wrong-trip and
post-accept cancellation controls, and requires counterexamples for two
mutants. The older model still covers cancellation requests after pickup.

The workflow rechecks archive and run-log hashes, validates the v2 receipt,
then projects 14 delivery and 7 cancellation checkpoints into closed Lean
equalities. Each pairs host history with the most recent SQL observation.
An unavailable host contributes no append. The single abstract key represents
the scope checked by Python. Lean checks the projected histories. Parsing,
scope validation, process observations, signatures, PostgreSQL isolation and
the Elixir-to-model mapping remain outside that kernel proof.

## January 2 local verification

The packaged script exited 0 on local checkout
`a9dc0d6edd3ccf9bf301c878c9c6702376aee891`. Its complete Git tree
`3251cab6dc22b8e6c603dab0c7784d8f8369d964` matches
[the review commit](https://github.com/larsbx/biz-kit/commit/7333f346b4372822a6c88abcd5b0568d2b717f64).
The local and GitHub commits have different metadata. The later
[formal changes](https://github.com/larsbx/biz-kit/commit/f40ed42341fb2d76e3ab00ae9b4a2d57bf6bd217)
added the CI replay step without changing the packaged runtime inputs.
This run used Elixir 1.19.0, OTP 27.3.4, Rust 1.91.1, Python 3.12.16,
locked Hex packages from a local mirror and disposable PostgreSQL 16.16
with PostGIS 3.7. Hosted CI uses PostGIS 3.4.

| Local observation | Result |
| --- | --- |
| Delivery order `01MBAR5F41YWW9CDZW6Y67YT34` | One assignment `01a2d582-db4b-77b5-8d07-e7a33870fe96`. Ready at sequence 15, accepted at 16, pickup at 17 and delivered at 18. Both lost replies produced portal 422. Each retry and duplicate returned 200 with unchanged head. SQL reached `COMPLETED`. |
| Cancellation order `01MBARAE2GS6GFX338M67DK1SS` | Two blocked accept writes, one planned assignment `01a2d585-4f54-7c78-be16-61294b950802`. One cancellation at sequence 16. Both delayed pickups returned host 422 with the exact refusal. No custody events. Repoll retained `CANCELLED` and the same head. |
| Evidence | 23 checks, 27 Dispatch process observations, 7 host boots and 58 run-log digests across both scenarios. Cleanup passed. Both archive hashes and the run-log hashes were rechecked before all 21 projected checkpoints passed Lean. |
| Other local checks | 10 restaurant, 26 shared procurement and 2 projection controls passed. Lean 4.35.0 fresh kernel replay passed. The 13 theorem axiom reports used only `propext` and `Quot.sound`. The full Eatsbot Quint script passed with Quint 0.32.0, including four new traces, 1,500 samples of 15 steps, Apalache 0.56.1 through depth 7 and violations for both mutants. |

| File | SHA-256 |
| --- | --- |
| Restaurant archive | `5ec03d7f165fa631dcc2bc39abe722de380c45a7eee77082902911bdd7adf684` |
| Dispatch archive | `dba9e50022da2f5d21b7253b003499e73d65b179c5efc4f3e243a2858a28ec8d` |
| v2 receipt | `f1f6a5e0bf1bbb53bc2e40ec79238752b6989c060b9f0775c88439786eea15b2` |

## Evidence boundary and remaining work

Both gates use synthetic data. Receipts are **unsigned runner observations**.
The packaged gate explicitly records `restaurant_profile: prod`,
`dispatch_profile: test`, `browser_checkout: false` and `live_delivery: false`.
It does not claim an independent signed attestation, a deployed host,
production Dispatch integration configuration, an external IdP, browser
checkout or a physical delivery. The source gate supplies the signed-in
LiveView checkout coverage; those two scopes must remain distinct.

Remaining obligations include the following work.

- Exercise graphical sign-in, catalog/gift checkout, kitchen pairing and
  courier sessions across production-configured packaged services.
- Confirm the same exception behavior with production-configured Dispatch
  and verified operator sessions. Reconcile uncertain physical outcomes
  explicitly before taking any business action.
- Implement the selected commit-time authority policy before claiming that
  an activation waiting on occupancy cannot commit after authority lapses.
- Obtain observed host/CD acceptance and infrastructure/token/archive
  retirement evidence. These fixtures do not authorize or perform deployment.
- Track the complete-lock audit and location-acceptance checks on their own
  revisions. A delivery pass supplies no evidence for those checks.

See the [decommission checklist](2026-11-07-eatsbot-decommission.md) and
[issue #176](https://github.com/larsbx/biz-kit/issues/176).

## Cold catalog replay startup

The paired gate exposed a cold-start dependency: replaying the catalog invokes
Money/Localize before the host itself starts. The restaurant release now lists
`commerce_core` before `coop_substrate`, so the locale loader is running when
the canonical ledger replays catalog events. The test-only eval coordinator
mirrors that explicit order. This does not change admission, historical events,
or replay verification. The outage/restart scenario must still recover the
same canonical head and assignment. The earlier hosted run covers the v1
startup fix only.

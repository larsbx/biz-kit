# Restaurant stock: whole-basket holds in the order's own event (#82)

**Status:** implemented 2026-12-18. Parent: #82. Formal follow-up: #248, at
**I6** the same day: induction `restaurant_core.stock` in
[formal/link/links.json](../../formal/link/links.json), see
[Formal model, link and twin](#formal-model-link-and-twin-248).

## Problem

`InventoryCore` (pure per-item aggregates), `InventoryCore.Basket`
(all-or-refuse preflight) and `InventoryCore.Menu` (sellable counts) existed,
and group buys already admitted signed stock. Restaurants did not hold stock
at all: an order could sell ingredients the kitchen did not have, and #82's
remaining gate was "reserve restaurant stock atomically with
`RestaurantOrderPlacedV1` (whole-basket idempotency), durable expiry, and a
crash/concurrency test".

## Decisions

| | Decision | Why |
|---|---|---|
| D1 | Stock state lives in the restaurant projection (`RestaurantCore.Stock`), folded from the signed Log. | One authority: the single appender already serializes restaurant admission. No second store, no second lock. |
| D2 | Placing an order reserves its whole basket **in the same event**. | Atomicity by construction: the event is admitted (every hold) or refused (none). No saga, no compensation. |
| D3 | Reservation id = order id; the basket is the order's lines summed per stock item over their recipes (gift lines included). | The order id is already unique per merchant, so it is the basket's idempotency key; a retried placement is `order_exists` and holds nothing twice. |
| D4 | `RestaurantStockRecipePutV1` says what one unit of a menu item uses, at one location; a menu item without a recipe is untracked. Orders spanning recipe locations refuse (`mixed_stock_locations`). | Not BOM/cooking semantics (a #82 non-goal): exact per-unit quantities only. One location per basket keeps reservation ids unique per aggregate. |
| D5 | `RestaurantStockCommandV1` admits only `receive` and `transfer` from a device granted `stock`, with a `source_ref`. Reserve, commit and release come only from orders. | A device cannot fabricate or drop holds. `receive` records what the device reports; it proves no physical stock. |
| D6 | `start_preparing` commits each hold whole; `cancel` before that releases it; `cancel` after keeps it (ingredients used). | Stock leaves the shelf when cooking starts. |
| D7 | Holds expire `Stock.hold_ms()` (4 h) after placement, in **ledger time**: each stock-touching event first expires holds due at its signed `timestamp_ms`; reads expire at the instant asked. An expired order cannot start (`stock_hold_expired`). | Expiry is a function of admitted history, so it is durable across restart and replays identically; no scheduler. |
| D8 | The appender's clock fence (`CoopSubstrate.RestaurantStock.live_check/3`) refuses a stock command, or a stock-tracking merchant's placement or step, signed more than 2 min from its clock. | The fold must not read a clock (replay), so the live check keeps the signed time honest: no back-dating to dodge expiry, no post-dating to expire others' holds. Merchants without stock are not fenced. |
| D9 | A device's stock command is version-checked against the aggregate it read; due expiries then apply first and the command lands at the expired version. | Expiry bookkeeping must not make an honest device's `expected_version` stale. |

## Invariants and where they are checked

* **No oversell:** for every aggregate and location, active holds ≤ on hand
  (`InventoryCore.check/2`). Property `admitted histories keep stock invariant
  and replay identically` (random placements, steps, receipts, clocks).
* **All or nothing:** a refused placement leaves stock byte-identical
  (`one ingredient short refuses the order and holds nothing`).
* **Serialized concurrency:** twelve concurrent placements for three
  patties through the real Log admit exactly three, the rest `out_of_stock`
  (`CoopSubstrate.RestaurantStockTest`).
* **Crash/recovery:** killing the Log writer mid-history restarts it to the
  same stock; `Log.replay/1` agrees; selling continues from it.
* **Replay determinism:** fold(history) = live state, asserted in the property.

## Formal model, link and twin (#248)

The registry obligation `restaurant_core.stock` (catalog role `additional`;
`restaurant_core.admission` stays the app's first) is at level **dual**; the
link `restaurant_core.stock` is at **I6**
([module induction](2026-12-02-module-induction.md)).

**Model (I2).** `formal/quint/obligations/restaurant_core_stock.qnt` has one
merchant, two stock items (bun, patty), each an `InventoryCore` aggregate with
on hand at the kitchen and at a store, a version, an expiry watermark and one
reservation per order; three recipes (burger: a bun and a patty; melt: two
patties; toast: a bun); three order ids; timestamps 1..5 in half-hold units.
Its rules: S (for every item, active held ≤ on hand at the kitchen), A1 (a
placement holds every item of its basket at exactly its demand, or refuses,
`out_of_stock` or `invalid_expiry`, and changes nothing), A2 (an order id that
ever held stock holds nothing again), C1 (preparation commits each hold whole,
or refuses `stock_hold_expired` and changes nothing; the hold is then gone, so
a later cancel releases nothing), C2 (cancel releases the holds still active),
E1 (each event first expires the touched items' holds due at its timestamp,
past the item's watermark) and D1 (a device only receives or transfers unheld
stock; its reserve, commit and release are refused). The obligation is S and
C1. The control lets availability ignore other orders' holds and commits an
expired hold, and violates it. The witness is a placement refused for a short
ingredient together with a preparation refused because its hold expired.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 4 in CI (depth 5 once, by hand: 630 s) | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 5 steps | Quint and Apalache | reached |
| Every reachable state | Lean, `formal/lean/BizKitRestaurantCoreStock.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/RestaurantCoreStockAgreement.lean` | 11 traces, 220 steps |
| The code takes the model's steps | replay through `RestaurantCore.Stock` | 11 traces, 220 steps |
| Each rule is checked by that replay | `link.py mutants` | 12 of 12 mutants fail it |

**Lean twin (I6).** The twin takes any natural number as a quantity, line
count or timestamp. `reachable_obligation` follows from per-step accounting:
expiry only lowers what is held and never touches on hand; an admitted
placement adds exactly its demand where the order held nothing and the demand
fit what was available; a commit takes the hold's remaining quantity off both
held and on hand; a release only lowers held; a transfer out moves at most
what is available. `place_all_or_none` (A1), `place_once` (A2),
`prepare_refuses_expired` (C1) and `device_inert` (D1) state the rules for one
step. `Instances` proves the witness reachable and the control broken two
ways: a second order placed on the stock the first holds, and an expired hold
committed.

**Linking the code (I3-I5).** `apps/restaurant_core/test/formal/stock_replay_test.exs`
drives `RestaurantCore.Stock` (pure, no Log): `command/5` for a device's
receive, transfer and forged reserve/commit/release, `reserve/6` for a
placement (with a soda line, which has no recipe), and `settle/6` with
`:commit` and `:release` for start_preparing and cancel. `alpha/1` reads each
aggregate's on hand, version, watermark and reservations and each order's
hold; every aggregate must also pass `InventoryCore.check/2` after every step.
Twelve mutants each fail the replay: a short placement holding what it can and
availability ignoring other holds (A1, S); a retry holding again (A2); start
preparing releasing instead of committing, committing less than the whole
hold, and keeping the hold after it (C1, C2); settling and placing without
first expiring due holds, a hold not due at its own expiry instant, and a
watermark that does not move (E1); a transfer moving held stock, and a device
release (D1). `.github/workflows/restaurant-core-stock-formal.yml` runs the
replay, the mutants, the sequences' freshness and the Lean agreement.

Modelling found one gap, fixed with this link: `Stock.reserve/6` relied on
`Admission`'s `order_exists` for A2. Called directly, a retry naming other
stock items than the first placement was admitted and overwrote the order's
hold (orphaning the first), and one naming the same items at another time
was refused `idempotency_conflict`. It now refuses any order id that ever held
stock of the merchant with `stock_already_held`
(`an order id that held stock holds nothing again, whatever the retry's
basket` in `stock_test.exs`). Through `Admission` this was not reachable.

What it does not establish: refinement for histories outside the committed
traces; `Admission`'s wiring of the events to `Stock` and the appender's clock
fence (contract tests only); recipe changes, mixed locations, unit mismatches,
stale or duplicate device commands and `sellable/5`; and concurrency, which is
the single appender's serialization (`CoopSubstrate.RestaurantStockTest`).

## Persistence owner and cutover

The canonical Log is the only store; `RestaurantCore.Stock` is a projection.
Cutover is per merchant and opt-in: nothing changes until its stock device
signs a first recipe or stock command. Orders placed before keep no hold, and
history replays unchanged (states folded before this change have no `:stock`
key and are read as empty). Turning tracking off for an item is an empty
recipe. Operator steps: [deploy](../deploy.md#ingredient-stock).

## Not yet

* #248, the rest: linking `Admission`'s wiring (placement, steps and device
  commands at their signed timestamps) and the clock fence, rather than
  `Stock` alone; modelling recipe changes, several locations and
  `sellable/5`; a device command id that collides with an order's
  reservation or `commit:`/`release:` id is refused `idempotency_conflict`
  rather than told apart (order ids are not device-chosen, so this only lets
  a merchant's own stock device block its own order).
* Waste/count adjustments (`InventoryCore` `adjust` is not on the wire yet).
* Showing sold-out items on the storefront (`Admission.sellable/5` is the read).

# Restaurant stock: whole-basket holds in the order's own event (#82)

**Status:** implemented 2026-12-18. Parent: #82. Formal follow-up: #248.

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

## Persistence owner and cutover

The canonical Log is the only store; `RestaurantCore.Stock` is a projection.
Cutover is per merchant and opt-in: nothing changes until its stock device
signs a first recipe or stock command. Orders placed before keep no hold, and
history replays unchanged (states folded before this change have no `:stock`
key and are read as empty). Turning tracking off for an item is an empty
recipe. Operator steps: [deploy](../deploy.md#ingredient-stock).

## Not yet

* #248's formal side: a Lean/Quint model of the multi-item basket (all-or-none
  reservation, commit/release/expiry over finite per-item maps) and generated
  correspondence against `RestaurantCore.Stock`.
* Waste/count adjustments (`InventoryCore` `adjust` is not on the wire yet).
* Showing sold-out items on the storefront (`Admission.sellable/5` is the read).

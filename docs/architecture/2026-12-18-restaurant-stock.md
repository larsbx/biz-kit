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
| D10 | `RestaurantStockAdjustedV1` records waste (`reason` `waste`, a negative `delta`) or a stocktake correction (`count`, a non-zero `delta` of either sign) of an item the merchant keeps, with a `source_ref` (waste log, count sheet). Only a device granted the separate action `stock_adjust` (governance: `grant-stock-adjust`) signs it; a `stock` device cannot, nor can an adjusting device receive, transfer or set recipes. It is `InventoryCore`'s `approved` `adjust`, decoded by `Stock.adjust/5` (not `InventoryCore.Wire`, which group buys share and which keeps refusing privileged ops), version-checked as D9, in its own command-id namespace (`adjust`), and fenced by the clock like a stock command (D8). It never touches a hold: a negative delta larger than what is available at the location (on hand less active holds, after due expiries) is refused `adjustment_exceeds_available`. Refusals: `duplicate_stock_command`, `stale_stock_version`, `unknown_stock_item` (no aggregate yet: receive first), `stock_unit_mismatch`, `invalid_stock_adjustment` (shape, reason or sign), `missing_stock_evidence`. | Stock leaves the shelf without an order (spoilage, breakage, a miscount); recording that is a privilege apart from booking deliveries, so one compromised or careless till cannot both inflate and write off stock. Open orders keep what they hold: a write-off that cut into a hold would let an admitted order fail to be cooked, so it must be settled through the order (cancel) first. |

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
* **Adjustments never cut into holds (D10):** an admitted adjustment leaves
  every active hold unchanged and on hand ≥ active holds at its location
  (`an adjustment never cuts into stock that open orders hold`); waste lowers
  and a count raises or lowers on hand by exactly its delta; due holds expire
  first and the adjustment applies at the expired version; a `stock` device's
  adjustment is `forbidden`; duplicates and stale versions change nothing
  (`stock_test.exs`). The random-history property includes waste and counts
  (some refused) and keeps `InventoryCore.check/2` and fold = live. The fence
  covers the new type (`restaurant_stock_fence_test.exs`,
  `CoopSubstrate.RestaurantStockTest`). Adjustments are not in the formal
  model, twin or replays (registry `not_established`): tests only.

## Formal model, link and twin (#248)

The registry obligation `restaurant_core.stock` (catalog role `additional`;
`restaurant_core.admission` stays the app's first) is at level **dual**; the
link `restaurant_core.stock` is at **I6**
([module induction](2026-12-02-module-induction.md)).

**Model (I2).** `formal/quint/obligations/restaurant_core_stock.qnt` has one
merchant, two stock items (bun, patty), each an `InventoryCore` aggregate with
on hand at the kitchen and at a store, a version, an expiry watermark and one
reservation (with its location) per order; three dishes (burger: a bun and a
patty; melt: two patties; toast), the toast's recipe changeable by a device
between a bun at the kitchen, a bun at the store, a bun counted in grams and
no recipe; three order ids; timestamps 1..5 in half-hold units. Its rules:
S (for every item and location, active held ≤ on hand), A1 (a placement holds
every item of its basket at exactly its demand, at the one location its
recipes share, or refuses, `out_of_stock`, `invalid_expiry`,
`mixed_stock_locations` or `stock_unit_mismatch`, and changes nothing; a
basket of untracked dishes holds nothing), A2 (an order id placed before
places nothing again: `Admission`'s `order_exists`, `Stock`'s
`stock_already_held`), R1 (a recipe change applies to later placements only;
a hold keeps the items, quantities and location it was placed with, and
settling uses the hold), C1 (preparation commits each hold whole, or refuses
`stock_hold_expired` and changes nothing; the hold is then gone, so a later
cancel releases nothing), C2 (cancel releases the holds still active), E1
(each event first expires the touched items' holds due at its timestamp,
past the item's watermark), D1 (a device only receives or transfers unheld
stock; its reserve, commit and release are refused, and so are a command
signed against a stale version, `stale_stock_version`, and a command id the
aggregate has seen, `duplicate_stock_command`, which change nothing) and V1
(`sellable/5` is sound: for a time not behind an applied expiry, if it says
n or more of a dish, or `:unlimited`, a fresh order of n of it alone is
admitted, and if it says 0 one is refused). The obligation is S and C1. The
control lets availability ignore other orders' holds and commits an expired
hold, and violates it. The witnesses are a placement refused for a short
ingredient together with a preparation refused because its hold expired
(`obligationWitness`), and a toast whose preparation commits the bun its hold
lists after its recipe stopped using one (`recipeWitness`, Lean
`recipe_witness_reachable`).

V1 is a read, so it is not a Quint state variable: recomputing `sellable/5`
for every dish after every step made Apalache's depth-4 check several times
slower (it had not finished after ten minutes). The Lean twin proves it of
every state (`sell_sound`), and both replays check it of the code after
every step (below).

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 4 in CI (about 250 s locally; 81 s before R1, D1's resends and locations per hold) | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Both witnesses within 5 steps | Quint and Apalache | reached |
| Every reachable state; V1 in every state; the fence's bounds | Lean, `formal/lean/BizKitRestaurantCoreStock.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/RestaurantCoreStockAgreement.lean` | 20 traces, 400 steps |
| The code takes the model's steps | replay through `RestaurantCore.Stock`, and through `RestaurantCore.Admission` | 20 traces, 400 steps each |
| `sellable/5` is sound after every step | both replays | holds |
| Each rule is checked by a replay | `link.py mutants` | 23 of 23 mutants fail it |
| `live_check/3` is the twin's `Fenced` | property, `apps/coop_substrate/test/formal/restaurant_stock_fence_test.exs` | holds |

**Lean twin (I6).** The twin takes any natural number as a quantity, line
count or timestamp. `reachable_obligation` follows from per-step accounting:
expiry only lowers what is held and never touches on hand; an admitted
placement adds exactly its demand at its location where the order held
nothing and the demand fit what was available there; a commit takes the
hold's remaining quantity off both held and on hand at the hold's location; a
release only lowers held; a transfer moves at most what is available at its
source. `place_all_or_none` (A1), `place_once` (A2), `place_refuses_mixed`
(A1), `recipe_keeps_holds`, `settle_reads_hold` and `settle_ignores_recipe`
(R1), `prepare_refuses_expired` (C1) and `device_inert` (D1) state the rules
for one step; `sell_sound` proves V1 for every state. `Instances` proves the
witness reachable and the control broken two ways: a second order placed on
the stock the first holds, and an expired hold committed.

**What the clock fence buys.** `Fenced skew ts c` is `|ts − c| ≤ skew`: a
signed timestamp within `skew` of the appender's clock reading. If every
admitted stock event is fenced and the clock is monotone, a hold placed when
the clock read `cp` (so it expires at its signed `tp + hold`) is refused
preparation by every event once the clock reads `cp + hold + 2·skew`
(`fence_commit_bound`, and `fenced_commit_refused` for reachable states), and
no event expires it before the clock reads `cp + hold − 2·skew`
(`fence_expiry_bound`, `fenced_expiry_not_early`). With the code's 2 min skew
and 4 h hold, a hold lives between 3 h 56 min and 4 h 4 min of appender time.
`apps/coop_substrate/test/formal/restaurant_stock_fence_test.exs` links the
premise: over every restaurant event type, merchants with and without stock
and timestamps around the bound, `live_check/3` with an explicit clock refuses
`stale_admission_time` exactly the stock events (a stock command, or a
tracking merchant's placement or step) that are not `Fenced`, and nothing
else; two more properties play the theorems' conclusions through
`Admission`: fenced events past `cp + hold + 2·skew` are refused
`stock_hold_expired`, and fenced events before `cp + hold − 2·skew` leave the
hold active and can commit it.

**Linking the code (I3-I5).** `apps/restaurant_core/test/formal/stock_replay_test.exs`
plays every trace through two drivers. The **Stock** driver calls
`RestaurantCore.Stock` (pure, no Log): `command/5` for a device's receive,
transfer, forged reserve/commit/release and stale or resent command,
`put_recipe/4` for a recipe change, `reserve/6` for a placement (with a soda
line, which has no recipe), and `settle/6` with `:commit` and `:release` for
start_preparing and cancel. The **Admission** driver signs the same steps as
envelopes at their `timestamp_ms` (a till granted checkout, accept,
start_preparing and cancel; a larder granted stock; a published menu) and
runs them through `Admission.check/2` and `fold/2`: `RestaurantStockCommandV1`,
`RestaurantStockRecipePutV1`, `RestaurantOrderPlacedV1` and
`RestaurantOrderStepV1` (`accept` then `start_preparing`, or `cancel`).
Refusals are the same atoms, with one mapping: `Admission` refuses an order id
it placed before (`order_exists`) before `Stock` sees the basket; the Stock
driver keeps that record, and a known id that held stock must be refused by
`reserve/6` itself (`stock_already_held`, or the basket's own
`mixed_stock_locations` or `stock_unit_mismatch`) and change nothing.
`alpha/1` reads each aggregate's on hand, version, watermark and reservations
(with their locations), each order's hold, the placed order ids and the
toast's recipe; every aggregate must also pass `InventoryCore.check/2` after
every step, and V1 is checked of the code: for each dish, count 1..2 and model
time 1..5 not behind an applied expiry, a fresh order played through the same
driver (and discarded) is admitted when `sellable/5` says enough and refused
`out_of_stock` or `stock_unit_mismatch` when it says 0.

Twenty-three mutants each fail the replay: a short placement holding what it
can and availability ignoring other holds (A1, S); a retry holding again (A2);
start preparing releasing instead of committing, committing less than the
whole hold, and keeping the hold after it (C1, C2); settling and placing
without first expiring due holds, a hold not due at its own expiry instant,
and a watermark that does not move (E1); a transfer moving held stock, and a
device release (D1); a recipe change dropping the holds (R1); mixed locations
admitted, a store recipe holding kitchen stock, and two units summed as one
(A1); duplicate and stale device commands admitted (D1); `sellable/5`
ignoring the unit and ignoring due expiries (V1); and three that only the
Admission driver sees: a placement admitted without reserving, a cancel that
does not settle, and a step settling at another time than its signature.
`.github/workflows/restaurant-core-stock-formal.yml` runs both replays, the
mutants, the sequences' freshness, the Lean agreement and the fence
properties (with `CoopSubstrate.RestaurantStockTest`).

Modelling found two gaps, each fixed with a regression test:

* `Stock.reserve/6` relied on `Admission`'s `order_exists` for A2. Called
  directly, a retry naming other stock items than the first placement was
  admitted and overwrote the order's hold (orphaning the first), and one
  naming the same items at another time was refused `idempotency_conflict`.
  It now refuses any order id that ever held stock of the merchant with
  `stock_already_held` (`an order id that held stock holds nothing again,
  whatever the retry's basket` in `stock_test.exs`). Through `Admission` this
  was not reachable.
* `sellable/5` ignored the unit: an item whose recipe names another unit than
  its stock aggregate (a bun counted in grams against buns kept each) showed
  as sellable while every placement of it was refused `stock_unit_mismatch`.
  It now counts such an item as none (`an item whose recipe names another
  unit than its stock sells none`).

What it does not establish: refinement for histories outside the committed
traces (V1 included: Lean proves it of the model, the replays check the code
on the traces' states); that the Log runs the fence on every append and that
the appender's clock is monotone and right (the theorems' premises;
`CoopSubstrate.RestaurantStockTest` covers the append path), and history
admitted before the fence replays unfenced; more than one merchant, two
stock items and two locations, or recipes other than the toast's four
variants (one unit mismatch: a bun in grams); and concurrency, which is the
single appender's serialization (`CoopSubstrate.RestaurantStockTest`).

## Persistence owner and cutover

The canonical Log is the only store; `RestaurantCore.Stock` is a projection.
Cutover is per merchant and opt-in: nothing changes until its stock device
signs a first recipe or stock command. Orders placed before keep no hold, and
history replays unchanged (states folded before this change have no `:stock`
key and are read as empty). Turning tracking off for an item is an empty
recipe. Operator steps: [deploy](../deploy.md#ingredient-stock).

## Storefront

`RestaurantHost.Orders.menu/1` reads `Admission.sellable/5` for each item at
the current time. The storefront marks an item with nothing left "Sold out"
and disables Add once the basket holds what is left; welcome-gift choices
leave sold-out items out. The page listens to the Log while open, so a sale,
cancellation or receipt elsewhere updates the marks and trims the basket (and
gift) to what still sells. The count is per item: a basket whose items share
an ingredient can still be refused `out_of_stock`, and the page then says so,
refreshes the menu and keeps the basket for the customer to adjust. The Log
decides every order; the marks are a read.

## Not yet

* #248, the rest: a refinement argument beyond the committed traces (both
  replays are bounded by them), and modelling several merchants and
  concurrent appenders.

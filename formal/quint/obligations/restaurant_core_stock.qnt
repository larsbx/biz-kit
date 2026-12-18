// restaurant_core.stock: "A restaurant order holds its whole ingredient basket
// or nothing, in the event that places it; for every stock item the active
// holds never exceed what is on hand; starting preparation commits each hold
// whole and cancelling before that releases it; holds expire in ledger time,
// and an expired hold is never committed."
//
// Rules modelled (decision 2026-12-18-restaurant-stock, #82, formal #248):
//   S  safe       for every stock item, active held ≤ on hand at the kitchen
//   A1 all        a placement holds every stock item its basket uses, each at
//                 exactly its demand (recipe per-unit × line quantity, summed
//                 over lines), or refuses and changes nothing (:out_of_stock,
//                 :invalid_expiry for a placement signed behind an applied
//                 expiry); a basket of untracked items holds nothing
//   A2 once       an order id that ever held stock holds nothing again
//                 (:stock_already_held)
//   C1 commit     start_preparing commits each hold whole, or refuses
//                 (:stock_hold_expired) and changes nothing if any of its
//                 holds has expired; the order's hold is then gone, so a
//                 later cancel releases nothing
//   C2 release    cancelling an order releases its holds still active
//   E1 expiry     every event touching a stock item first expires that item's
//                 holds due at its timestamp, if the timestamp is past the
//                 item's watermark, and moves the watermark there
//   D1 device     a device's command only receives or transfers, a transfer
//                 only out of available (unheld) stock; reserve, commit and
//                 release from a device are refused (:stock_command_not_allowed)
// Tested by: apps/restaurant_core/test/stock_test.exs (contract), and linked
// by apps/restaurant_core/test/formal/stock_replay_test.exs, which drives
// RestaurantCore.Stock through this model's committed traces.
// Abstracted: one chapter and merchant; two stock items (bun, patty) at the
// kitchen, plus a store location stock can be transferred to and from; three
// fixed recipes (burger: a bun and a patty; melt: two patties; toast: a bun)
// and a basket of up to two burgers, one melt and one toast; three order ids;
// timestamps 1..5 in units of half the hold time, so a hold expires two units
// after placement; receive and transfer quantities 1..2. Every device command
// names the aggregate's current version (a stale one is a contract test).
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module restaurant_core_stock_spec {
  const GUARDED: bool

  val Items = Set("bun", "patty")
  val Orders = Set("o1", "o2", "o3")
  val Times = 1.to(5)
  val Quantities = 1.to(2)
  val Directions = Set("out", "in")
  val DeviceOps = Set("reserve", "commit", "release")
  val Hold = 2

  // One order's reservation in one item's aggregate; "none" before it holds.
  type Res = { remaining: int, expires: int, status: str }
  // One InventoryCore aggregate: on hand at the kitchen and the store, its
  // version, its expiry watermark, and every order's reservation.
  type Agg = { kitchen: int, store: int, version: int, watermark: int, res: str -> Res }

  var stock: str -> Agg             // per stock item
  var holds: str -> Set[str]        // per order: the items Stock.holds lists for it
  var violated: bool                // ghost: a step broke a rule the state does not show
  var shortRefused: bool            // ghost: a placement refused for a short ingredient
  var expiredRefused: bool          // ghost: a preparation refused for an expired hold
  var label: str                    // link label: the behaviour the last step exercised

  val noRes: Res = { remaining: 0, expires: 0, status: "none" }
  val emptyAgg: Agg = { kitchen: 0, store: 0, version: 0, watermark: 0, res: Orders.mapBy(_ => noRes) }

  def active(r: Res): bool = r.status == "active"
  def held(a: Agg): int =
    Orders.fold(0, (acc, o) => if (active(a.res.get(o))) acc + a.res.get(o).remaining else acc)
  def available(a: Agg): int = a.kitchen - held(a)

  // E1: expire the holds due at `t`, recorded (a version) only when one is due.
  def due(a: Agg, t: int): bool =
    t > a.watermark and Orders.exists(o => active(a.res.get(o)) and a.res.get(o).expires <= t)
  def expire(a: Agg, t: int): Agg =
    if (due(a, t))
      { ...a, version: a.version + 1, watermark: t,
        res: Orders.mapBy(o => {
          val r = a.res.get(o)
          if (active(r) and r.expires <= t) { ...r, status: "expired" } else r
        }) }
    else a

  // A1: what a basket of b burgers, m melts and x toasts uses of each item.
  def demand(i: str, b: int, m: int, x: int): int = if (i == "bun") b + x else b + 2 * m
  def placed(o: str): bool = Items.exists(i => stock.get(i).res.get(o).status != "none")

  action init = all {
    stock' = Items.mapBy(_ => emptyAgg),
    holds' = Orders.mapBy(_ => Set()),
    violated' = false, shortRefused' = false, expiredRefused' = false,
    label' = "init",
  }

  action unchanged(l: str): bool = all {
    stock' = stock, holds' = holds, violated' = violated,
    shortRefused' = shortRefused, expiredRefused' = expiredRefused, label' = l,
  }

  // D1: a device receives q at the kitchen.
  action receive(i: str, q: int, t: int): bool = {
    val a = expire(stock.get(i), t)
    all {
      stock' = stock.set(i, { ...a, kitchen: a.kitchen + q, version: a.version + 1 }),
      holds' = holds, violated' = violated,
      shortRefused' = shortRefused, expiredRefused' = expiredRefused,
      label' = "receive",
    }
  }

  // D1: a device moves q out of the kitchen to the store, or back. Only
  // unheld stock leaves the kitchen; the control moves any on hand.
  action transfer(i: str, dir: str, q: int, t: int): bool = {
    val a = expire(stock.get(i), t)
    val from = if (dir == "out") (if (GUARDED) available(a) else a.kitchen) else a.store
    if (q <= from)
      all {
        stock' = stock.set(i, if (dir == "out")
                                { ...a, kitchen: a.kitchen - q, store: a.store + q, version: a.version + 1 }
                              else
                                { ...a, kitchen: a.kitchen + q, store: a.store - q, version: a.version + 1 }),
        holds' = holds, violated' = violated,
        shortRefused' = shortRefused, expiredRefused' = expiredRefused,
        label' = if (dir == "out") "transfer_out" else "transfer_in",
      }
    // Refused: "held" when the kitchen has q on hand but orders hold it.
    else unchanged(if (dir == "out" and q <= a.kitchen) "transfer_held" else "transfer_short")
  }

  // D1: a device's reserve, commit or release (here of order o's reservation)
  // is refused and changes nothing.
  action forge(i: str, op: str, o: str, t: int): bool =
    unchanged(if (active(stock.get(i).res.get(o))) "forge_active" else "forge")

  // A1, A2, E1: place order o for b burgers, m melts and x toasts at t.
  action place(o: str, b: int, m: int, x: int, t: int): bool = {
    val basket = Items.filter(i => demand(i, b, m, x) > 0)
    val expired = Items.mapBy(i => if (basket.contains(i)) expire(stock.get(i), t) else stock.get(i))
    // The first item, in item order, that refuses: late, or short of
    // available stock (the control reads on hand, ignoring other holds).
    def fails(i: str): str = {
      val a = expired.get(i)
      if (t + Hold <= a.watermark) "late"
      else if (demand(i, b, m, x) > (if (GUARDED) available(a) else a.kitchen)) "short"
      else ""
    }
    val reason =
      if (basket == Set()) ""
      else if (placed(o)) "retry"
      else if (basket.exists(i => stock.get(i).version == 0)) "short"
      else if (basket.contains("bun") and fails("bun") != "") fails("bun")
      else if (basket.contains("patty")) fails("patty")
      else ""
    // Refused only for other orders' holds: every item is on hand.
    val held = basket.forall(i => stock.get(i).version > 0 and demand(i, b, m, x) <= stock.get(i).kitchen)
    // Admitted only for the holds that expired at t.
    val freed = basket.exists(i => demand(i, b, m, x) > available(stock.get(i)))
    if (basket == Set()) unchanged("place_untracked")
    else if (reason != "")
      all {
        stock' = stock, holds' = holds, violated' = violated,
        shortRefused' = (shortRefused or reason == "short"),
        expiredRefused' = expiredRefused,
        label' = if (reason == "retry") "place_retry"
                 else if (reason == "late") "place_late"
                 else if (held) "place_held" else "place_short",
      }
    else
      all {
        stock' = Items.mapBy(i => {
          val a = expired.get(i)
          if (basket.contains(i))
            { ...a, version: a.version + 1,
              res: a.res.set(o, { remaining: demand(i, b, m, x), expires: t + Hold, status: "active" }) }
          else a
        }),
        holds' = holds.set(o, basket),
        violated' = violated,
        shortRefused' = shortRefused, expiredRefused' = expiredRefused,
        label' = if (freed) "place_freed" else "place",
      }
  }

  // C1, E1: start preparing order o at t. The control commits an expired hold.
  action prepare(o: str, t: int): bool = {
    val items = holds.get(o)
    val expired = Items.mapBy(i => if (items.contains(i)) expire(stock.get(i), t) else stock.get(i))
    val live = items.forall(i => active(expired.get(i).res.get(o)))
    if (items == Set()) unchanged("prepare_none")
    else if (live or not(GUARDED))
      all {
        stock' = Items.mapBy(i => {
          val a = expired.get(i)
          val r = a.res.get(o)
          if (items.contains(i))
            { ...a, kitchen: a.kitchen - r.remaining, version: a.version + 1,
              res: a.res.set(o, { ...r, remaining: 0, status: "committed" }) }
          else a
        }),
        holds' = holds.set(o, Set()),
        violated' = (violated or not(live)),
        shortRefused' = shortRefused, expiredRefused' = expiredRefused,
        // "several" when a hold is of more than one unit of an item.
        label' = if (items.exists(i => stock.get(i).res.get(o).remaining > 1)) "prepare_several"
                 else "prepare",
      }
    else
      all {
        stock' = stock, holds' = holds, violated' = violated,
        shortRefused' = shortRefused, expiredRefused' = true,
        label' = "prepare_expired",
      }
  }

  // C2, E1: cancel order o at t, before preparation (a prepared order holds nothing).
  action cancel(o: str, t: int): bool = {
    val items = holds.get(o)
    val expired = Items.mapBy(i => if (items.contains(i)) expire(stock.get(i), t) else stock.get(i))
    val released = items.filter(i => active(expired.get(i).res.get(o)))
    if (items == Set()) unchanged("cancel_none")
    else
      all {
        stock' = Items.mapBy(i => {
          val a = expired.get(i)
          if (released.contains(i))
            { ...a, version: a.version + 1,
              res: a.res.set(o, { ...a.res.get(o), status: "released" }) }
          else a
        }),
        holds' = holds.set(o, Set()),
        violated' = violated,
        shortRefused' = shortRefused, expiredRefused' = expiredRefused,
        label' = if (released == Set()) "cancel_expired" else "cancel",
      }
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet i = Items.oneOf()
    nondet q = Quantities.oneOf()
    nondet t = Times.oneOf()
    nondet dir = Directions.oneOf()
    nondet op = DeviceOps.oneOf()
    nondet o = Orders.oneOf()
    nondet b = 0.to(2).oneOf()
    nondet m = 0.to(1).oneOf()
    nondet x = 0.to(1).oneOf()
    any {
      receive(i, q, t),
      transfer(i, dir, q, t),
      forge(i, op, o, t),
      place(o, b, m, x, t),
      prepare(o, t),
      cancel(o, t),
    }
  }

  // S: no stock item holds more than it has, and no step broke C1.
  val safe = Items.forall(i => held(stock.get(i)) <= stock.get(i).kitchen and stock.get(i).store >= 0)
  val obligation = safe and not(violated)
  // A state worth reaching: a placement refused for one short ingredient, and
  // an order whose hold expired refused preparation.
  val obligationWitness = not(shortRefused and expiredRefused)
}
module restaurant_core_stock { import restaurant_core_stock_spec(GUARDED = true).* }
module restaurant_core_stock_control { import restaurant_core_stock_spec(GUARDED = false).* }

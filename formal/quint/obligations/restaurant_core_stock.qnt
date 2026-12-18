// restaurant_core.stock: "A restaurant order holds its whole ingredient basket
// or nothing, in the event that places it; for every stock item and location
// the active holds never exceed what is on hand; starting preparation commits
// each hold whole and cancelling before that releases it; holds expire in
// ledger time, and an expired hold is never committed."
//
// Rules modelled (decision 2026-12-18-restaurant-stock, #82, formal #248):
//   S  safe       for every stock item and location, active held ≤ on hand
//   A1 all        a placement holds every stock item its basket uses, each at
//                 exactly its demand (recipe per-unit × line quantity, summed
//                 over lines), at the one location its recipes share, or
//                 refuses and changes nothing (:out_of_stock, :invalid_expiry
//                 for a placement signed behind an applied expiry,
//                 :mixed_stock_locations for recipes at two locations,
//                 :stock_unit_mismatch for a requirement in another unit than
//                 its aggregate's or another recipe's); a basket of untracked
//                 items holds nothing
//   A2 once       an order id placed before places nothing again
//                 (Admission's :order_exists; RestaurantCore.Stock alone
//                 refuses one that held stock, :stock_already_held)
//   R1 recipe     a recipe change applies to later placements only: a hold
//                 keeps the items, quantities and location recorded when it
//                 was placed, and settling uses the hold, not the recipe
//   C1 commit     start_preparing commits each hold whole, or refuses
//                 (:stock_hold_expired) and changes nothing if any of its
//                 holds has expired; the order's hold is then gone, so a
//                 later cancel releases nothing
//   C2 release    cancelling an order releases its holds still active
//   E1 expiry     every event touching a stock item first expires that item's
//                 holds due at its timestamp, if the timestamp is past the
//                 item's watermark, and moves the watermark there; a refused
//                 event touches nothing
//   D1 device     a device's command only receives or transfers, a transfer
//                 only out of available (unheld) stock at its source;
//                 reserve, commit and release from a device are refused
//                 (:stock_command_not_allowed), and so are a command signed
//                 against a stale version (:stale_stock_version) and a
//                 command id the aggregate has seen (:duplicate_stock_command)
//   V1 sellable   sellable/5 of a dish at t is what a fresh order can take
//                 (for a t not behind any applied expiry, if it says n or more,
//                 or unlimited, a fresh order of n of that dish alone at t is
//                 admitted, and if it says 0 one is refused): a read, so not
//                 a state variable here. The Lean twin proves it of every
//                 state (sell_sound), and both replays check it of the code
//                 after every step.
// Tested by: apps/restaurant_core/test/stock_test.exs (contract), and linked
// by apps/restaurant_core/test/formal/stock_replay_test.exs, which drives both
// RestaurantCore.Stock and RestaurantCore.Admission through this model's
// committed traces.
// Abstracted: one chapter and merchant; two stock items (bun, patty), each on
// hand at the kitchen and a store; three dishes (burger: a bun and a patty;
// melt: two patties; toast), whose toast recipe a device can change between
// a bun at the kitchen ("bun", the initial recipe), a bun at the store
// ("store"), a bun counted in grams ("grams") and no recipe ("none"); a
// basket of up to two burgers, one melt and one toast; three order ids;
// timestamps 1..5 in units of half the hold time, so a hold expires two units
// after placement; receive and transfer quantities 1..2. Every device command
// names the aggregate's current version, except a resent one (stale or
// duplicate), which the model refuses.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module restaurant_core_stock_spec {
  const GUARDED: bool

  val Items = Set("bun", "patty")
  val Orders = Set("o1", "o2", "o3")
  val Dishes = Set("burger", "melt", "toast")
  val Variants = Set("bun", "store", "grams", "none")
  val Kinds = Set("stale", "duplicate")
  val Times = 1.to(5)
  val Quantities = 1.to(2)
  val Directions = Set("out", "in")
  val DeviceOps = Set("reserve", "commit", "release")
  val Hold = 2

  // One order's reservation in one item's aggregate; "none" before it holds
  // (its location is then the kitchen's, a placeholder).
  type Res = { remaining: int, expires: int, status: str, loc: str }
  // One InventoryCore aggregate: on hand at the kitchen and the store, its
  // version, its expiry watermark, and every order's reservation.
  type Agg = { kitchen: int, store: int, version: int, watermark: int, res: str -> Res }

  var stock: str -> Agg             // per stock item
  var holds: str -> Set[str]        // per order: the items Stock.holds lists for it
  var orders: Set[str]              // the order ids Admission has placed (:order_exists)
  var toast: str                    // the toast's current recipe
  var violated: bool                // ghost: a step broke a rule the state does not show
  var shortRefused: bool            // ghost: a placement refused for a short ingredient
  var expiredRefused: bool          // ghost: a preparation refused for an expired hold
  var label: str                    // link label: the behaviour the last step exercised

  val noRes: Res = { remaining: 0, expires: 0, status: "none", loc: "kitchen" }
  val emptyAgg: Agg = { kitchen: 0, store: 0, version: 0, watermark: 0, res: Orders.mapBy(_ => noRes) }

  def active(r: Res): bool = r.status == "active"
  def onHand(a: Agg, l: str): int = if (l == "store") a.store else a.kitchen
  def held(a: Agg, l: str): int =
    Orders.fold(0, (acc, o) => {
      val r = a.res.get(o)
      if (active(r) and r.loc == l) acc + r.remaining else acc
    })
  def available(a: Agg, l: str): int = onHand(a, l) - held(a, l)
  // q more (or, negative, fewer) on hand at l.
  def shift(a: Agg, l: str, q: int): Agg =
    if (l == "store") { ...a, store: a.store + q } else { ...a, kitchen: a.kitchen + q }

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

  // Recipes, with the toast's recipe v: what one unit of dish d uses of stock
  // item i, where, and whether it counts its bun in grams.
  def uses(d: str, v: str, i: str): int =
    if (d == "burger") 1
    else if (d == "melt") (if (i == "patty") 2 else 0)
    else if (i == "bun" and v != "none") 1 else 0
  def tracked(d: str, v: str): bool = not(d == "toast" and v == "none")
  def where(d: str, v: str): str = if (d == "toast" and v == "store") "store" else "kitchen"
  def grams(d: str, v: str): bool = d == "toast" and v == "grams"

  // A1: a basket of b burgers, m melts and x toasts.
  def qty(d: str, b: int, m: int, x: int): int = if (d == "burger") b else if (d == "melt") m else x
  def demand(i: str, v: str, b: int, m: int, x: int): int =
    b * uses("burger", v, i) + m * uses("melt", v, i) + x * uses("toast", v, i)
  def lines(v: str, b: int, m: int, x: int): Set[str] =
    Dishes.filter(d => qty(d, b, m, x) > 0 and tracked(d, v))
  def basketOf(v: str, b: int, m: int, x: int): Set[str] = Items.filter(i => demand(i, v, b, m, x) > 0)
  def locOf(v: str, b: int, m: int, x: int): str =
    if (lines(v, b, m, x).exists(d => where(d, v) == "store")) "store" else "kitchen"
  def placed(o: str): bool = Items.exists(i => stock.get(i).res.get(o).status != "none")

  // Why a fresh order's basket refuses ("" when admitted), checked in the
  // code's order: the recipes' locations and units, a missing aggregate,
  // then each item in item order (its unit, late, short). The control reads
  // on hand, ignoring other orders' holds.
  def basketReason(st: str -> Agg, v: str, b: int, m: int, x: int, t: int): str = {
    val ls = lines(v, b, m, x)
    val basket = basketOf(v, b, m, x)
    val l = locOf(v, b, m, x)
    def fails(i: str): str = {
      val a = expire(st.get(i), t)
      if (i == "bun" and x > 0 and grams("toast", v)) "unit"
      else if (t + Hold <= a.watermark) "late"
      else if (demand(i, v, b, m, x) > (if (GUARDED) available(a, l) else onHand(a, l))) "short"
      else ""
    }
    if (ls == Set()) ""
    else if (ls.exists(d => where(d, v) != l)) "mixed"
    else if (grams("toast", v) and b > 0 and x > 0) "unit"
    else if (basket.exists(i => st.get(i).version == 0)) "short"
    else if (basket.contains("bun") and fails("bun") != "") fails("bun")
    else if (basket.contains("patty")) fails("patty")
    else ""
  }

  action init = all {
    stock' = Items.mapBy(_ => emptyAgg),
    holds' = Orders.mapBy(_ => Set()),
    orders' = Set(),
    toast' = "bun",
    violated' = false, shortRefused' = false, expiredRefused' = false,
    label' = "init",
  }

  // Every step ends here.
  action advance(st: str -> Agg, h: str -> Set[str], os: Set[str], v: str,
             viol: bool, short: bool, exp: bool, l: str): bool = all {
    stock' = st, holds' = h, orders' = os, toast' = v,
    violated' = viol, shortRefused' = short, expiredRefused' = exp, label' = l,
  }
  action keep(l: str): bool =
    advance(stock, holds, orders, toast, violated, shortRefused, expiredRefused, l)
  action save(st: str -> Agg, l: str): bool =
    advance(st, holds, orders, toast, violated, shortRefused, expiredRefused, l)

  // D1: a device receives q at the kitchen.
  action receive(i: str, q: int, t: int): bool = {
    val a = expire(stock.get(i), t)
    save(stock.set(i, { ...shift(a, "kitchen", q), version: a.version + 1 }), "receive")
  }

  // D1: a device moves q out of the kitchen to the store, or back. Only
  // unheld stock leaves its source; the control moves any on hand.
  action transfer(i: str, dir: str, q: int, t: int): bool = {
    val a = expire(stock.get(i), t)
    val from = if (dir == "out") "kitchen" else "store"
    val dest = if (dir == "out") "store" else "kitchen"
    if (q <= (if (GUARDED) available(a, from) else onHand(a, from)))
      save(stock.set(i, { ...shift(shift(a, from, -q), dest, q), version: a.version + 1 }),
            if (dir == "out") "transfer_out" else "transfer_in")
    // Refused: "held" when the source has q on hand but orders hold it.
    else keep(if (q <= onHand(a, from)) "transfer_held" else "transfer_short")
  }

  // D1: a device's reserve, commit or release (here of order o's reservation)
  // is refused and changes nothing.
  action forge(i: str, op: str, o: str, t: int): bool =
    keep(if (active(stock.get(i).res.get(o))) "forge_active" else "forge")

  // D1: a device's command naming a stale version, or resending a command id
  // the aggregate has seen (so one was admitted), is refused and changes
  // nothing: no expiry either.
  action resend(i: str, k: str, t: int): bool = all {
    k == "stale" or stock.get(i).version > 0,
    keep(if (k == "stale") "device_stale" else "device_duplicate"),
  }

  // R1: the toast's recipe becomes v ("none": an empty recipe). Holds keep
  // what they were placed with.
  action recipe(v: str, t: int): bool =
    advance(stock, holds, orders, v, violated, shortRefused, expiredRefused,
        if (Orders.exists(o => holds.get(o) != Set())) "recipe_held" else "recipe")

  // A1, A2, E1: place order o for b burgers, m melts and x toasts at t.
  action place(o: str, b: int, m: int, x: int, t: int): bool = {
    val v = toast
    val basket = basketOf(v, b, m, x)
    val l = locOf(v, b, m, x)
    val reason =
      if (orders.contains(o)) (if (placed(o)) "retry" else "exists")
      else basketReason(stock, v, b, m, x, t)
    // Refused only for other orders' holds: every item is on hand.
    val heldUp = basket.forall(i => stock.get(i).version > 0 and demand(i, v, b, m, x) <= onHand(stock.get(i), l))
    // Admitted only for the holds that expired at t.
    val freed = basket.exists(i => demand(i, v, b, m, x) > available(stock.get(i), l))
    if (reason != "")
      advance(stock, holds, orders, toast, violated, shortRefused or reason == "short", expiredRefused,
          if (reason == "short") (if (heldUp) "place_held" else "place_short")
          else if (reason == "retry") "place_retry" else if (reason == "exists") "place_exists"
          else if (reason == "mixed") "place_mixed" else if (reason == "unit") "place_unit"
          else "place_late")
    else if (basket == Set())
      advance(stock, holds, orders.union(Set(o)), toast, violated, shortRefused, expiredRefused,
          "place_untracked")
    else
      advance(Items.mapBy(i => {
            val a = expire(stock.get(i), t)
            if (basket.contains(i))
              { ...a, version: a.version + 1,
                res: a.res.set(o, { remaining: demand(i, v, b, m, x), expires: t + Hold,
                                    status: "active", loc: l }) }
            else stock.get(i)
          }),
          holds.set(o, basket), orders.union(Set(o)), toast,
          violated, shortRefused, expiredRefused,
          if (freed) "place_freed" else if (l == "store") "place_store" else "place")
  }

  // C1, E1, R1: start preparing order o at t, from its hold. The control
  // commits an expired hold.
  action prepare(o: str, t: int): bool = {
    val items = holds.get(o)
    val expired = Items.mapBy(i => if (items.contains(i)) expire(stock.get(i), t) else stock.get(i))
    val live = items.forall(i => active(expired.get(i).res.get(o)))
    if (items == Set()) keep("prepare_none")
    else if (live or not(GUARDED))
      advance(Items.mapBy(i => {
            val a = expired.get(i)
            val r = a.res.get(o)
            if (items.contains(i))
              { ...shift(a, r.loc, -r.remaining), version: a.version + 1,
                res: a.res.set(o, { ...r, remaining: 0, status: "committed" }) }
            else a
          }),
          holds.set(o, Set()), orders, toast,
          violated or not(live), shortRefused, expiredRefused,
          // "several" when a hold is of more than one unit of an item.
          if (items.exists(i => stock.get(i).res.get(o).remaining > 1)) "prepare_several"
          else "prepare")
    else advance(stock, holds, orders, toast, violated, shortRefused, true, "prepare_expired")
  }

  // C2, E1, R1: cancel order o at t, before preparation (a prepared order holds nothing).
  action cancel(o: str, t: int): bool = {
    val items = holds.get(o)
    val expired = Items.mapBy(i => if (items.contains(i)) expire(stock.get(i), t) else stock.get(i))
    val released = items.filter(i => active(expired.get(i).res.get(o)))
    if (items == Set()) keep("cancel_none")
    else
      advance(Items.mapBy(i => {
            val a = expired.get(i)
            if (released.contains(i))
              { ...a, version: a.version + 1,
                res: a.res.set(o, { ...a.res.get(o), status: "released" }) }
            else a
          }),
          holds.set(o, Set()), orders, toast, violated, shortRefused, expiredRefused,
          if (released == Set()) "cancel_expired" else "cancel")
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet i = Items.oneOf()
    nondet q = Quantities.oneOf()
    nondet t = Times.oneOf()
    nondet dir = Directions.oneOf()
    nondet op = DeviceOps.oneOf()
    nondet k = Kinds.oneOf()
    nondet v = Variants.oneOf()
    nondet o = Orders.oneOf()
    nondet b = 0.to(2).oneOf()
    nondet m = 0.to(1).oneOf()
    nondet x = 0.to(1).oneOf()
    any {
      receive(i, q, t),
      transfer(i, dir, q, t),
      forge(i, op, o, t),
      resend(i, k, t),
      recipe(v, t),
      place(o, b, m, x, t),
      prepare(o, t),
      cancel(o, t),
    }
  }

  // S: no stock item holds more than it has, at either location.
  val safe = Items.forall(i => held(stock.get(i), "kitchen") <= stock.get(i).kitchen
                               and held(stock.get(i), "store") <= stock.get(i).store)
  // S, and no step broke C1.
  val obligation = safe and not(violated)
  // A state worth reaching: a placement refused for one short ingredient, and
  // an order whose hold expired refused preparation.
  val obligationWitness = not(shortRefused and expiredRefused)
  // Reached when a toast's hold commits the bun it was placed with after its
  // recipe stopped using a bun: settling reads the hold, not the recipe.
  val recipeWitness = not(toast != "bun" and stock.get("bun").res.get("o1").status == "committed")
}
module restaurant_core_stock { import restaurant_core_stock_spec(GUARDED = true).* }
module restaurant_core_stock_control { import restaurant_core_stock_spec(GUARDED = false).* }

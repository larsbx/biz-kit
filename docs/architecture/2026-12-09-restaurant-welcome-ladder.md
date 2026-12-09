# Restaurant welcome ladder (#81)

Date: 2026-12-09. Stage: I0 decision with I1 contract tests
([module induction](2026-12-02-module-induction.md)). No Quint model yet.

## Owner decisions (2026-12-09)

1. Restaurants do not discount their menus. They acquire customers with
   gifts.
2. A signed-in customer's first three visits to a restaurant each carry one
   gift, which the customer picks:
   1. one item from the restaurant's top tier, free;
   2. one entree at 50% off;
   3. one dessert, free.
3. A gift rides on a paid order. The restaurant tags which menu items are
   top tier, entree or dessert.
4. The gift is its own order line at the gift price, marked as a gift, so
   totals are what the customer pays and no `discount_total` is used.

## Rules (`RestaurantCore.Welcome`)

**Visits.** A visit is a placed order of the principal at the merchant that
was not cancelled, counted from the admitted orders at admission. The rung is
the visit count: 0, 1, 2; from 3 on there is no gift. Skipping the gift still
uses the visit. Guests (`guest:` principals) have no identity to count by and
get no gift.

**Gift line.** At most one line with `"gift": true`, quantity 1, no
discount, the item's signed name, an item tagged with the rung's tag, and the
rung's price: 0 when free, `price - div(price, 2)` at half (the merchant keeps
the odd minor unit). The order must also carry a paid line. Refusals:
`one_welcome_gift`, `welcome_gift_needs_paid_order`,
`welcome_gift_needs_sign_in`, `welcome_ladder_climbed`,
`welcome_gift_not_offered`, `menu_line_mismatch`. Without a signed menu
there are no tags, so no gift.

**Menu.** An item may carry `tags` drawn from `top_tier`, `entree`,
`dessert`, each at most once. A new menu publication carrying a
`discount_minor` other than 0 is refused (`menu_discounts_retired`) by
`check/2` only. The fold accepts it, so menus signed before still replay and
their line discounts still bind orders until the restaurant republishes.

**Host.** `RestaurantHost.Orders.welcome/2` offers the rung's tagged items
at their gift price. The storefront shows them to a signed-in customer, who
picks one or none, and signs the pick as the gift line. The Log, not the
host, decides whether it is the customer's due.

## Not yet

- Restaurant migration to `CommerceCatalogProductPutV1`: the catalog product
  needs `name` and `tags`.
- Showing the ladder progress on the customer's account page.
- A Quint obligation for the ladder (one gift per rung per principal).

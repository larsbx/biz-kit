# Product-neutral signed catalog (#81)

Date: 2026-12-09. Stage: I0 decision with I1 contract tests
([module induction](2026-12-02-module-induction.md)). No Quint model yet.

## Owner decisions (2026-12-09)

1. A catalog change is signed by a merchant-scoped key, not by a chapter
   governance key.
2. Group buys prove the event first. The restaurant migrates after discount
   semantics settle in #514, because its signed menu items carry a display
   `name` and a fixed `discount_minor` that the generic catalog product does
   not have.
3. Discount-rule precedence is deferred to #514.
4. (Later the same day) Restaurants do not discount their menus; they win
   customers with a welcome ladder of picked gifts
   ([restaurant welcome ladder](2026-12-09-restaurant-welcome-ladder.md)).
   The restaurant migration no longer waits on #514: the catalog product
   needs a display `name` and the ladder's `tags`, not a discount.

## Rules

**Event.** `CommerceCatalogProductPutV1` `{seller_id, product}` replaces one
product at the merchant's next catalog revision. `product` is the existing
`bizkit.catalog.product.v1` wire (`CommerceCore.CatalogWire`). The fold is
`CommerceCore.CatalogAdmission.put/4`, which is `CatalogWire.decode/2` then
`Catalog.put/4`: a stale revision, a payload naming another merchant, a
duplicate SKU and malformed wire all refuse. Catalogs are kept per
`{chapter, seller}`.

**Signer.** The seller's governance-pinned group-buy key
(`GroupBuySellerAuthorizedV1`) signs its own catalog, and the catalog's
merchant is that `seller_id`. This reuses an existing key holder, so the
coop key fence (`coop_substrate.key_fence`) is unchanged: the new type has no
`:pubkey` field, and its reviewed type inventory hash is re-pinned in
`formal/registry.json` for exactly this one added type.

**Offer binding.** Once a seller has published, `GroupBuyOfferPostedV1`
must name a published product or variant SKU, in a catalog currency, with
`solo_unit_minor` equal to that SKU's current price
(`CatalogAdmission.offer_price/5`). A hidden or disabled product cannot back
a new offer. Offer tiers are group discounts and stay unbound until #514.
Already admitted offers are immutable; a later reprice binds later offers
only.

**Replay.** An offer posted before its seller's first catalog event was
unconstrained and still is, so existing history replays unchanged. Folds run
in ledger order, so each offer is judged against the catalog as it stood when
the offer was admitted.

**Kernel boundary.** `coop_substrate` does not depend on `commerce_core` at
runtime. As with procurement, the substrate load-checks
`CommerceCore.CatalogAdmission`: without it, catalog events refuse with
`:commerce_kernel_unavailable` and a historical catalog event fails replay
closed. A seller with no catalog never needs the kernel. A host that admits
catalog events must include `commerce_core` in its release.

## Restaurant migration (2026-12-17)

**Event.** `RestaurantCatalogProductPutV1` `{merchant_id, product}` carries
the same `bizkit.catalog.product.v1` wire and folds through the same
`CatalogAdmission.put/4`, kept per `{chapter, merchant}` in the restaurant
state. The wire gains two optional fields, read by the domain: a display
`name` (1..160 bytes of non-blank UTF-8) and up to 16 distinct identifier
`tags`. A wire without them decodes as before, so group-buy catalogs are
unchanged.

**Signer.** A restaurant device whose grant lists the new `catalog` action
(`RestaurantDeviceGrantedV1`, governance-signed as every device grant). This is
an existing key holder, so the key fence is unchanged; the reviewed type
inventory hash is re-pinned for exactly this one added type.

**Restaurant shape.** After every put the merchant's catalog must be a menu
(`RestaurantCore.Menu.catalog?/1`): each product is named, carries only
welcome-ladder tags, has exactly one price and no variants or modifiers, and
every price shares one currency. Discounts do not exist on the wire.

**Source switch.** From a merchant's first catalog product on, its catalog is
its menu: `Admission.menu/3` reads the published products
(`Menu.from_catalog/2`) at the signed menu's last revision plus the catalog's,
so a checkout holding a pre-switch revision is stale, and checkout's line binding,
the revision fence and the welcome ladder apply unchanged, and the storefront
reads it through the same call. A hidden or disabled product is not orderable.
`RestaurantMenuPublishedV1` then refuses for that merchant
(`:menu_moved_to_catalog`). Menus published before still replay, and orders
placed against them keep their revision.

**Kernel boundary.** `restaurant_core` cannot depend on `commerce_core` (whose
tests depend on it), so it load-checks `CommerceCore.CatalogAdmission` as the
substrate does: without it a catalog event refuses with
`:commerce_kernel_unavailable` and a historical one fails replay closed. The
restaurant host release includes `commerce_core`. The rules are tested in
`commerce_core` (`CommerceCore.RestaurantCatalogTest`), where both kernels
load, and end to end in `RestaurantHost.CatalogMenuTest`.

## Operator path (2026-12-17)

Governance grants an operator's catalog device the `catalog` action only
(`mix restaurant.manage grant-catalog`). The device's seed stays on the
operator's machine: `mix restaurant.catalog` asks the host to hold one
`RestaurantCatalogProductPutV1` for that key with a request signed by the same
key (`CoopSubstrate.Governance.Read.authorize_key/3`), signs only the exact
product it read, and the host's appender admits it
(`RestaurantHost.CatalogCommands`). No other key can prepare for the device,
and a revoked device can no longer prepare.

## Not yet

- A standalone merchant catalog grant for merchants that are neither
  restaurants nor group-buy sellers. That is a new key holder and needs the
  key fence's model, vectors and Lean conformance extended first.
- I2 onward: a Quint obligation for the revision fence, the offer binding and
  the restaurant source switch, linked replay and mutants.

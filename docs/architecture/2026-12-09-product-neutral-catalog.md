# Product-neutral signed catalog (#81)

Date: 2026-12-09. Stage: I0 decision with I1 contract tests
([module induction](2026-12-02-module-induction.md)); since 2026-12-17 at
**I6**: induction `commerce_core.catalog` in
[formal/link/links.json](../../formal/link/links.json), see
[Formal model, link and twin](#formal-model-link-and-twin-2026-12-17).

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
merchant is that `seller_id` (a standalone merchant's catalog key signs too:
see the standalone catalog grant below). This reuses an existing key holder, so the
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

## Formal model, link and twin (2026-12-17)

Induction stages I2 to I6 for the revision fence, the offer binding and the
restaurant source switch. The registry obligation `commerce_core.catalog`
(catalog role `additional`; `commerce_core.tax_shares` stays the app's first)
is at level **dual**; the link `commerce_core.catalog` is at **I6**.

**Model (I2).** `formal/quint/obligations/commerce_core_catalog.qnt` has one
group-buy seller with one product (`BEANS`), one restaurant with one catalog
product (`DISH`) and a one-item signed menu (`TEA`), one currency, two prices,
and expected versions and revisions 0..3. Its rules are F1 (a put is admitted
exactly at the catalog's current version), F2 (it moves the version to
exactly one more), O1 (once the seller has a catalog, an offer is admitted
exactly for a published product at its current price), O2 (before it, any
offer is admitted, and nothing rewrites an admitted one), R1 (a signed menu is
refused once the restaurant's catalog exists, and before it admitted exactly at
its revision), R2 (the storefront's revision is the signed menu's plus the
catalog's version, so every admitted change raises it) and R3 (the storefront
offers the catalog's published products once it exists, else the signed
menu's items). The obligation is that no step breaks F1, F2, O1, O2, R1 or R2;
R3 and the admitted offers are state the replay compares every step. The
control admits a stale put, any offer and a signed menu after the switch, and
violates the obligation. The witness is a restaurant refused a signed menu
after switching from one, with a seller's catalog refusing an offer at a
price it does not hold.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 8 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 8 steps | Quint and Apalache | reached |
| Every reachable state | Lean, `formal/lean/BizKitCommerceCoreCatalog.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/CommerceCoreCatalogAgreement.lean` | 4 traces, 80 steps |
| The code takes the model's steps | replay through `CatalogAdmission` and `RestaurantCore.Admission` | 4 traces, 80 steps |
| Each rule is checked by that replay | `link.py mutants` | 10 of 10 mutants fail it |

**Lean twin (I6).** The twin takes any natural number as an expected version
or price. `reachable_obligation` follows from the strengthened invariant
`Inv`: the storefront's revision is `revisionOf legacy shopVersion`, so an
admitted catalog put shows `legacy + version + 1` and an admitted signed menu
(only before the switch) `legacy + 1`, both above what was shown.
`put_fence` (F1, F2), `offer_bound` (O1, O2), `menu_moved` (R1) and
`revision_continues` (R2: after the switch the revision is the signed menu's
plus the catalog's, above every signed revision) state the rules. `Instances`
proves the witness reachable and the control broken three ways, one per rule:
a stale put, an offer at another price, a signed menu after the switch.

**Linking the code (I3-I5).**
`apps/commerce_core/test/commerce_core/formal/catalog_replay_test.exs` drives
`CommerceCore.CatalogAdmission.put/4` and `offer_price/5` for the seller,
under the `{chapter, seller}` scope the substrate keys catalogs by, and
`RestaurantCore.Admission.check/2` and `fold/2` for the restaurant's catalog
puts and signed menus, from a device granted `catalog` and the governance
key. `alpha/1` reads versions, prices and visibilities through
`CatalogAdmission.version/2` and `products/2`, the signed menu's revision from
the restaurant state, and the storefront's revision and SKUs through
`Admission.menu/3`; the ghosts are computed from the code's outcomes. At the
end of each trace the seller's admitted history is folded again, in ledger
order, and must admit every offer again and reach the same catalog (the
replay rule). Ten mutants each fail the replay: a stale put admitted and a put
that leaves the version (F1, F2); an offer at any price, an offer for a hidden
product, and an offer before the first catalog refused (O1, O2); a signed menu
admitted after the switch (R1); the catalog menu's revision restarting at the
catalog's version and repeating the last signed revision (R2); and the
storefront still reading the signed menu, or listing a hidden product, after
the switch (R3). `.github/workflows/commerce-core-catalog-formal.yml` runs the
replay, the mutants, the sequences' freshness and the Lean agreement.

What it does not establish: refinement for histories outside the committed
traces; `CoopSubstrate.GroupBuys`' own wiring (it calls `offer_price/5` only
once the seller has a catalog and folds puts with `put/4`; the replay calls
the kernel, and signer, credential and campaign checks stay with the
coop_substrate contract tests); variants, modifiers, other currencies and the
wire's other refusals; and checkout's binding to the menu revision (an order
naming an earlier revision is `:stale_menu`), which
`CommerceCore.RestaurantCatalogTest` checks.

## Standalone catalog grant (2026-12-17)

**Event.** `CommerceCatalogGrantedV1` `{merchant_id, key_id, pubkey, active,
expected_version}`, governance-signed, versioned per `{chapter, merchant}` as
the procurement operator and SCF accountant grants are: each version names the
next `expected_version`, a stale one refuses (`:stale_credential_version`), and
a blank id refuses (`:invalid_catalog_grant`). It has no expiry; deactivating
is the revocation. `CoopSubstrate.GroupBuys` folds it beside the catalogs, in
its own private stream per merchant (`private-commerce-catalog`).

**Signer.** `CommerceCatalogProductPutV1` is admitted when signed by the
seller's group-buy key (unchanged) or by the key of the current, active
`CommerceCatalogGrantedV1` of the product's merchant (`seller_id`), so a
merchant that is neither a restaurant nor a group-buy seller keeps its own
catalog. The event type keeps its one role, so the granted key signs in the
`group_seller` role. Without either key the put refuses as before
(`:invalid_or_expired_group_buy_credential`). Deactivating or rotating a grant
stops its old key from signing new puts; puts admitted earlier replay
unchanged, each judged against the grant as it stood in ledger order. Offer
binding is unchanged: only a group-buy seller posts offers.

**Key fence.** A new holder `{:commerce_catalog, merchant_id}`
(`CoopSubstrate.KeyFence`): an active version claims its key, which then
stays held forever, even once rotated away or deactivated, as an SCF
accountant's does (`GroupBuys.catalog_key_events/3` indexes every active
version). One merchant may re-grant its own key across its own versions;
another merchant, or any other holder, on that key is `:holder_key_reuse`
(`key_not_separate`). An inactive version claims nothing, so deactivating is
never refused. The key audit names such a binding `commerce_catalog`.

**Formal.** The coop key fence's code-shaped Lean model `P` gains the atom type
`N` (catalog merchants), the event `catalog c n k on|off`, the holder and slot
`catalog n`; `K`, `R` and the Quint obligation are unchanged, and
`K.reachable_obligation` covers the new holder as any holder type (Quint's
`PLACES` name none). The coop vectors (`key_fence.vec`, regenerated: 1,326
vectors) replay catalog grants through the append gate, ι₁'s twins add two
merchants on one key, and new code, adapter and Lean mutants
(`E-CAT-*`, `A-CAT-*`, `L-CAT-*`) are killed by them. The restaurant link's
vectors are byte-identical; both bridge statements are restated.

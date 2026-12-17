// commerce_core.catalog: "A product put names the catalog's current version
// and moves it forward by one; once a group-buy seller has published, a new
// offer is admitted only at its product's current published price; and once a
// restaurant's first catalog product exists, its menu is its catalog, a signed
// menu publication is refused, and the menu revision the storefront reads
// continues from the last signed menu's, never repeating one."
//
// Rules modelled (decision 2026-12-09-product-neutral-catalog, #81):
//   F1 fence      a put is admitted iff its expected_version is the catalog's
//                 current version (else :stale_catalog_revision)
//   F2 forward    an admitted put moves the version to exactly one more
//   O1 bound      once the seller has a catalog, an offer is admitted iff its
//                 product is published and its unit price is the current price
//                 (:offer_price_not_catalog_price, :not_published)
//   O2 open       before the seller's first catalog, any offer is admitted, and
//                 nothing later removes or rewrites an admitted offer
//   R1 moved      once the merchant's catalog exists, RestaurantMenuPublishedV1
//                 is refused (:menu_moved_to_catalog); before, it is admitted
//                 iff it names the signed menu's current revision (:stale_menu)
//   R2 continue   the storefront's menu revision is the signed menu's revision
//                 plus the catalog's version once a catalog exists, so every
//                 admitted change shows a strictly greater revision
//   R3 source     the storefront's menu is the catalog's published products
//                 once a catalog exists (a hidden or disabled one is not
//                 orderable), else the signed menu's items
// Tested by: apps/commerce_core/test/catalog_admission_test.exs,
// apps/commerce_core/test/restaurant_catalog_test.exs (contract), and linked by
// apps/commerce_core/test/commerce_core/formal/catalog_replay_test.exs, which
// drives CommerceCore.CatalogAdmission and RestaurantCore.Admission through
// this model's committed traces.
// Abstracted: one chapter; one group-buy seller with one product (SKU BEANS)
// and one restaurant with one catalog product (SKU DISH) and a one-item signed
// menu (SKU TEA); one currency; two prices; expected versions and revisions
// 0..3. Signers, grants and the wire's other fields are fixed by the replay.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module commerce_core_catalog_spec {
  const GUARDED: bool

  val Expected = 0.to(3)
  val Prices = Set(1000, 1250)
  val Visibilities = Set("published", "hidden", "disabled")

  type Offer = { price: int, bound: bool }

  var sellerVersion: int            // the seller's catalog version, 0 before the first put
  var sellerPrice: int              // BEANS's current price, 0 before the first put
  var sellerVisibility: str         // BEANS's visibility, "" before the first put
  var offers: List[Offer]           // admitted offers; bound: the seller had a catalog (O2)
  var shopVersion: int              // the restaurant's catalog version
  var shopPrice: int                // DISH's current price, 0 before the first put
  var shopVisibility: str           // DISH's visibility, "" before the first put
  var legacy: int                   // the signed menu's revision, 0 for none
  var menuRevision: int             // the revision the storefront reads, 0 for no menu
  var menuSkus: Set[str]            // the SKUs the storefront's menu offers
  var violated: bool                // ghost: set by the step that breaks a rule
  var movedRefused: bool            // ghost: a signed menu refused after the switch from one
  var offerRefused: bool            // ghost: an offer refused for its price under a catalog
  var label: str                    // link label: the behaviour the last step exercised

  // R2, R3: what the storefront reads.
  def revisionOf(l: int, v: int): int = if (v > 0) l + v else l
  def skusOf(l: int, v: int, vis: str): Set[str] =
    if (v > 0) (if (vis == "published") Set("DISH") else Set())
    else if (l > 0) Set("TEA") else Set()

  action init = all {
    sellerVersion' = 0, sellerPrice' = 0, sellerVisibility' = "",
    offers' = List(),
    shopVersion' = 0, shopPrice' = 0, shopVisibility' = "",
    legacy' = 0, menuRevision' = 0, menuSkus' = Set(),
    violated' = false, movedRefused' = false, offerRefused' = false,
    label' = "init",
  }

  // F1, F2 for the group-buy seller (CommerceCatalogProductPutV1). The control
  // admits any expected version and sets the version past it.
  action sellerPut(e: int, p: int, v: str): bool = {
    val ok = if (GUARDED) e == sellerVersion else true
    val version = if (ok) e + 1 else sellerVersion
    all {
      sellerVersion' = version,
      sellerPrice' = if (ok) p else sellerPrice,
      sellerVisibility' = if (ok) v else sellerVisibility,
      offers' = offers,
      shopVersion' = shopVersion, shopPrice' = shopPrice, shopVisibility' = shopVisibility,
      legacy' = legacy, menuRevision' = menuRevision, menuSkus' = menuSkus,
      violated' = (violated or ok != (e == sellerVersion) or (ok and version != sellerVersion + 1)),
      movedRefused' = movedRefused, offerRefused' = offerRefused,
      label' = if (ok) "seller_put" else "seller_put_stale",
    }
  }

  // O1, O2 (GroupBuyOfferPostedV1's solo unit price for BEANS). The control
  // admits any offer.
  action offer(p: int): bool = {
    val catalog = sellerVersion > 0
    val rule = not(catalog) or (sellerVisibility == "published" and p == sellerPrice)
    val ok = if (GUARDED) rule else true
    all {
      sellerVersion' = sellerVersion, sellerPrice' = sellerPrice, sellerVisibility' = sellerVisibility,
      offers' = if (ok) offers.append({ price: p, bound: catalog }) else offers,
      shopVersion' = shopVersion, shopPrice' = shopPrice, shopVisibility' = shopVisibility,
      legacy' = legacy, menuRevision' = menuRevision, menuSkus' = menuSkus,
      violated' = (violated or ok != rule),
      movedRefused' = movedRefused,
      offerRefused' = (offerRefused or (not(ok) and sellerVisibility == "published")),
      label' = if (not(catalog)) "offer_open"
               else if (ok) "offer_bound"
               else if (sellerVisibility != "published") "offer_refused_unpublished"
               else "offer_refused_price",
    }
  }

  // F1, F2, R2, R3 for the restaurant (RestaurantCatalogProductPutV1). The
  // control admits any expected version.
  action shopPut(e: int, p: int, v: str): bool = {
    val ok = if (GUARDED) e == shopVersion else true
    val version = if (ok) e + 1 else shopVersion
    val revision = if (ok) revisionOf(legacy, version) else menuRevision
    all {
      sellerVersion' = sellerVersion, sellerPrice' = sellerPrice, sellerVisibility' = sellerVisibility,
      offers' = offers,
      shopVersion' = version,
      shopPrice' = if (ok) p else shopPrice,
      shopVisibility' = if (ok) v else shopVisibility,
      legacy' = legacy,
      menuRevision' = revision,
      menuSkus' = if (ok) skusOf(legacy, version, v) else menuSkus,
      violated' = (violated or ok != (e == shopVersion) or (ok and version != shopVersion + 1)
                   or (ok and revision <= menuRevision)),
      movedRefused' = movedRefused, offerRefused' = offerRefused,
      label' = if (ok) "shop_put" else "shop_put_stale",
    }
  }

  // R1, R2 (RestaurantMenuPublishedV1, the signed one-item menu). The control
  // still admits it after the switch.
  action menu(e: int): bool = {
    val moved = shopVersion > 0
    val rule = not(moved) and e == legacy
    val ok = if (GUARDED) rule else e == legacy
    val revision = if (ok) revisionOf(legacy + 1, shopVersion) else menuRevision
    all {
      sellerVersion' = sellerVersion, sellerPrice' = sellerPrice, sellerVisibility' = sellerVisibility,
      offers' = offers,
      shopVersion' = shopVersion, shopPrice' = shopPrice, shopVisibility' = shopVisibility,
      legacy' = if (ok) legacy + 1 else legacy,
      menuRevision' = revision,
      menuSkus' = if (ok) skusOf(legacy + 1, shopVersion, shopVisibility) else menuSkus,
      violated' = (violated or ok != rule or (ok and revision <= menuRevision)),
      movedRefused' = (movedRefused or (not(ok) and moved and legacy > 0)),
      offerRefused' = offerRefused,
      label' = if (ok) "menu" else if (moved) "menu_moved" else "menu_stale",
    }
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet e = Expected.oneOf()
    nondet p = Prices.oneOf()
    nondet v = Visibilities.oneOf()
    any { sellerPut(e, p, v), offer(p), shopPut(e, p, v), menu(e) }
  }

  // No rule F1, F2, O1, O2, R1, R2 broken (R3 and the offers' immutability are
  // the state itself: the replay compares them every step).
  val obligation = not(violated)
  // A state worth reaching: a restaurant moved from a signed menu to its
  // catalog and was refused a signed menu after, and a seller's catalog
  // refused an offer at a price it does not hold.
  val obligationWitness = not(movedRefused and offerRefused)
}
module commerce_core_catalog { import commerce_core_catalog_spec(GUARDED = true).* }
module commerce_core_catalog_control { import commerce_core_catalog_spec(GUARDED = false).* }

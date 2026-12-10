# storefront_core purchase: a public storefront where a buyer with only a browser gets a verifiable entitlement

Induction: `storefront_core.purchase` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I1**: the
model first (I0, I2), then the contract tests and the code (I1). The replay
of the code through the model, its mutants and their CI (I3–I5), and the
Lean twin (I6), follow.
Implements invariant B1 (anyone may buy; listings are published as a public
web storefront a buyer with only a browser can use) of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md),
with S2 (a listing is evidence), S3 (an entitlement verified offline) and S4
(a sale stands), over [listing_core](2026-12-09-listing-core-profile.md),
[payment_port](2026-12-09-payment-port-checkout.md) and
[entitlement_core](2026-12-09-entitlement-core-delivery.md). This is the
ADR's gate for the component: a purchase by a browser-only buyer yields a
verifiable entitlement.

## Decisions

- **Pure rules, thin web layer.** `StorefrontCore` holds the seller's shop,
  payment adapter, published keys, pages and orders as pure transitions;
  order ids, tokens and the date are arguments. `StorefrontCore.Web` is a
  Plug router a host mounts, holding the store in an Agent: it draws the
  random id and token and renders escaped HTML and JSON.
- **A page is evidence (W1).** `publish/5` runs `ListingCore.admit/3` itself,
  so a listing that over-claims or misstates its release is never shown, and
  shows it only if the listing's lock is the lock the shop sells, so a buyer
  pays for the release the evidence describes. The page carries the claimed
  stage, the unreviewed label and the lock.
- **No account (W2, B1).** A buyer gives any holder name (1–200 printable
  characters), which the entitlement names. There is no sign-up, Biz-kit
  licence or home.
- **A capture is entitled at once (W3).** When a charge is captured, by
  paying or by reconciling a pending charge, the entitlement is issued in the
  same transition, so an order is never paid and left unentitled while the
  buyer is away.
- **The token is the only key (W4).** Each order has a fresh 256-bit token,
  shown once on the checkout's response and sent only in request bodies,
  never in a URL; the store keeps its SHA-256 digest and compares in constant
  time. Delivery checks the token before anything else, so a stranger learns
  neither whether an order exists nor whether it is paid.
- **Withdrawal never strands a charge (W5).** Withdrawing hides the page and
  cancels uncharged checkouts at once. The shop stops selling the release
  only when no charge for it is pending, so a charge already in flight is
  still entitled if captured.
- **The entitlement is a portable document (W6).** `StorefrontCore.Receipt`
  encodes it as JSON (`biz-kit.entitlement.v1`, Base64 signature) and the
  storefront publishes the seller's keys at `/keys.json`. `Receipt.verify/4`
  is `EntitlementCore.verify/4` after decoding: no network, clock or seller.
- **Not decided here**: how a buyer first trusts the published key (the same
  open question as `entitlement_core`), live payment redirects and webhooks
  (a live adapter's), rate limiting and persistence of the store (the
  host's), and refunds.

## Contract

| Rule | Statement |
| --- | --- |
| W1 shown | A page is shown only for a listing ListingCore admits, of the lock the shop sells, once |
| W2 no account | Anyone starts a checkout of a shown page under any valid holder name; an order id is used once |
| W3 capture | A captured charge is entitled at once, at most once; a declined or pending one is not |
| W4 token | Only the order's own token fetches its entitlement, checked before readiness; the store keeps only its digest |
| W5 withdraw | Withdrawing hides the page and cancels uncharged checkouts; the shop stops selling only when no charge is pending |
| W6 offline | The delivered document verifies offline against the published key for its holder and lock |

Each rule is a `describe` block of
`apps/storefront_core/test/storefront_core_test.exs`, written before the
code; `apps/storefront_core/test/storefront_core/web_test.exs` is the ADR's
gate end to end over HTTP.

## Formal model

`formal/quint/obligations/storefront_core_purchase.qnt` (link:
`storefront_core.purchase`) abstracts a listing to ListingCore's verdict and
whether its lock is the shop's, the provider to captured, pending or
declined (payment_port's own model covers the checkout), and a token to the
order's own or another, with one release and two orders. It states the
obligation: no rule broken, a shown page is sold by the shop, no charge is
pending once the shop stops selling, and each order is entitled at most
once, exactly when it is in the entitled state. Its control withdraws from
the shop at once and delivers for any token; it must violate the obligation.
Its witness is W5 at its sharpest: an order captured after its page was
withdrawn is still entitled.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Control | Quint simulation | violates |
| Witness | Quint simulation | reached |

### Linking the code to the model

`apps/storefront_core/test/storefront_core/formal/purchase_replay_test.exs`
plays each model step against `StorefrontCore`: a publish of the truthful
listing or one ListingCore refuses, of the shop's manifest or another; a
withdrawal; a checkout; a pay with the adapter scripted to the step's
outcome; a reconciliation after the provider settles; and a delivery with
the order's own token or another. The ghosts are assertions about what the
code did: `violated` if an entitlement was delivered for another token, a
delivered document failed to verify offline, a capture was not entitled, or
a charge was pending after the shop stopped selling; `honoured` if an order
was entitled while its page was withdrawn.

## Not delivered

- A host: mounting `StorefrontCore.Web`, TLS, persistence of the store, rate
  limits and a live payment adapter's redirect and webhook.
- The federation's copy of a listing (federation_core publishes it; this is
  the public web projection only).

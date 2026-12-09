# entitlement_core delivery: a signed entitlement, verified offline, kept for good

Induction: `entitlement_core.delivery` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I6**: the
model and its Lean twin first (I0, I2), then the contract tests and the code
(I1), then the replay of the code through the model, its mutants and their CI
(I3–I5), with the twin agreeing on the same traces (I6).
Implements invariants S3 and S4 of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md),
and keeps B1 (anyone may buy) and O2 (one certificate format).

## Decisions

- **The sale is the seller's; the entitlement is the buyer's (S3).**
  `Shop.sell/5` records the sale in the seller's ledger under a fresh
  entitlement id and returns the signed entitlement. There is no shared
  ledger and no cross-ledger commit: the id is the reconciliation key in both.
- **An entitlement is a licence-format certificate (O2).** It is encoded with
  `licence_core`'s canonical length-prefixed encoding under its own tag,
  `biz-kit.entitlement.v1`, so its signed bytes are never a licence's or a
  revocation list's (the injectivity and tag separation proved in
  `BizKitLicenceCoreEncoding`). It names the holder, the seller, the release,
  the release's lock, the issue date and the id.
- **Verification is offline and pure.** `EntitlementCore.verify/4` takes the
  entitlement, the holder, the package's lock and the pinned seller keys, and
  reads nothing else: no network, clock, seller, listing or membership. A
  buyer without Biz-kit runs the same check (B1).
- **The host keeps the key.** `Shop` takes a signer function (payload in,
  signature out), never a private key, so key custody stays with the host and
  `entitlement_core` makes no direct Ed25519 signing call.
- **Recording is idempotent, installing is by lock.** `Owner.accept/2`
  records an entitlement only for its holder and only under a pinned key, and
  a second delivery is `:again`. `Owner.install/3` installs a package only
  from a held entitlement whose lock is the package's.
- **Ids and release names are each seller's own.** A home holds entitlements
  from many sellers, so it names one by `{seller, id}` and an install by
  `{seller, release}`: the same id from two sellers is two purchases, and
  `reconcile/2` compares a shop's sales only with what the home holds from
  that shop. No global id namespace is assumed.
- **Nothing removes an install (S4).** `Owner` has no function that removes
  an entitlement or an install; withdrawing a listing changes only what the
  shop sells. Entitlements have no revocation list, unlike licences.
- **Not decided here**: refunds and chargebacks (whether a refund ends an
  entitlement, against S4), updates (ADR open question 1), and how a buyer
  first learns and pins the seller's key (the listing carries it; the
  directory is `membership_core`'s network service).

## Flow

```text
seller home                                    buyer (home, or none)
Shop.sell/5 ──► sales[id] = {holder, release}
            └─► Entitlement (signed via host signer) ──► Owner.accept/2: verify holder + key
                                                          │   new | again | refused
                                                          ▼
                              package with lock ──► Owner.install/3: held? lock matches?
                                                          ▼
Shop.withdraw/2  (stops selling; touches no install)    Owner.admit?/2: installed, for good
EntitlementCore.reconcile/2 (by id): matched | unreceived | unknown (always empty)
```

## Contract

| Rule | Statement |
| --- | --- |
| E1 sell | A seller sells only a listed release, under an id it has not used, and records the sale in its own ledger (S3) |
| E2 holder | A home records an entitlement only if it is its holder |
| E3 signed | A home records an entitlement only if a pinned seller key signed it; the signature binds every field (S3) |
| E4 once | Receiving an entitlement again records nothing new |
| E5 lock | A home installs a release only from an entitlement it holds whose lock is the package's (S3) |
| E6 kept | Withdrawing a listing, or anything else the seller does, never removes an install (S4) |
| E7 reconcile | By entitlement id, with no shared ledger: what a home holds is always among the seller's sales to it (S3) |

Each rule is a `describe` block of
`apps/entitlement_core/test/entitlement_core_test.exs`, written before the
code, and at least one mutant the replay must kill (I4).

## Formal models

`formal/quint/obligations/entitlement_core_delivery.qnt` (link:
`entitlement_core.delivery`) states the obligation: no rule broken, every id
a home holds was sold to it, and every release it installed comes from an
entitlement it holds. One seller, two buyer homes, two releases and three
ids exhibit each rule. A delivery is a copy, so the network may duplicate and
reorder; a forgery is a certificate a key the buyer does not trust signed.
Its control records another home's entitlement and a forgery, and uninstalls
a withdrawn release; it must violate the obligation. Its witness is S4 at its
sharpest: a home runs a release its seller has since withdrawn.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 8 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 8 steps | Quint and Apalache | reached |
| Every reachable state | Lean, `formal/lean/BizKitEntitlementCoreDelivery.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/EntitlementCoreDeliveryAgreement.lean` | 10 traces, 200 steps |
| The code takes the model's steps | replay through `Shop` and `Owner` | 10 traces, 200 steps |
| Each rule is checked by that replay | `link.py mutants` | 9 of 9 mutants fail it |

Apalache stops at depth 8: depth 10 ran for over half an hour, where depth 8
fits the coverage job's budget. The Lean twin covers every depth.

The Lean twin proves `reachable_obligation` for every reachable state of the
guarded system, and two facts the ADR states directly: `installed_stays`
(E6, S4: no step, a withdrawal included, removes an install) and
`held_stays` (no step forgets an entitlement a home holds). `Instances`
proves the witness reachable and the control broken three ways (a forgery
recorded, another home's entitlement recorded, an install removed on
withdrawal).

### Linking the code to the model

`apps/entitlement_core/test/entitlement_core/formal/delivery_replay_test.exs`
drives a real `Shop` and two real `Owner`s through every committed trace
(`apps/entitlement_core/test/fixtures/formal/delivery.sequences.json`) and
compares state after every step. Each sale's signed entitlement is kept as
the copy every later delivery sends; a forgery is an entitlement a rogue key
signed under the seller's key id. `alpha` reads the shop's listings and sales
and each owner's held ids and installs. The ghosts are assertions about what
the code did: `violated` is set if a home accepted anything but exactly its
own genuine entitlement, a withdrawal changed an install, or a
reconciliation found a held id the shop never sold; `keptAfterWithdraw`
records the homes admitted to run a release the shop no longer lists. Each
step's label is derived from the code's outcome and must equal the trace's.

Nine mutants each make the replay fail: an unsigned certificate accepted
(E3), another holder's entitlement accepted (E2), a package installed
whatever its lock (E5), a lock other than the release's issued (E5),
reconciliation counting other holders' sales (E7), a repeated delivery
recorded as new (E4), a sold id sold again, a withdrawn release still sold,
and a withdrawal that does not stop the sale (E1).

## Not delivered

- A host: storage, payment, key custody and transport are the host's;
  `EntitlementCore` is the pure rules it must call. A host's signer is a
  direct Ed25519 call site, so it must be listed, with evidence of its
  `biz-kit.` domain, in `CoopSubstrate.SigningDomainTest`.
- The standalone package and the public storefront (ADR components): they
  carry and present an entitlement; this is the entitlement itself.
- Refunds, chargebacks and updates; see the ADR's open questions.
- Refinement for all histories: the link is the committed sequences.
- Ed25519 is assumed unforgeable: the model's forgery is refused because the
  signature check refuses it, which the contract tests exercise and the
  model assumes.

The obligation is in `formal/registry.json` (`entitlement_core.delivery`,
level `dual`), so `formal/check_coverage.sh` and the registry's Lean pins
check it with every other obligation.

## Verify

```sh
(cd apps/entitlement_core && mix test)   # contract and the model replay
python3 -I formal/link/link.py mutants entitlement_core.delivery
bash formal/check_coverage.sh   # every registry obligation, this one included
python3 -I formal/link/link.py check
python3 -I formal/link/link.py agree entitlement_core.delivery   # needs lake
```

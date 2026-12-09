# package_core standalone: a self-contained product a buyer with no Biz-kit installs and runs

Induction: `package_core.standalone` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I6**: the
model first (I0, I2), then the contract tests and the code (I1), then the
replay of the code through the model, its mutants and their CI (I3–I5), with
the Lean twin agreeing on the same traces (I6).
Implements invariant P1 (the standalone package form) of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md),
with S2 (the same lock verified at install), S3 (the entitlement verified
offline) and S4 (bought software keeps working), for a buyer with no
Biz-kit (B1).

## Decisions

- **A package is the same for every buyer; the licence is the buyer's.**
  `PackageCore.build/5` packages a locked release (the ExtensionV1 release
  lock item a listing carries), the manifest it ships and exactly the pinned
  components, each with the SHA-256 of its bytes. What a buyer receives of
  its own at a sale is the entitlement (`entitlement_core`) and a runtime
  licence.
- **Building needs the seller's membership; copies sold do not (P1, S4).**
  `build/5` takes whether the seller's membership is active (the host asks
  `membership_core`) and refuses when it is not. Nothing at install asks:
  every copy already sold stays installable and runnable after the seller
  lapses.
- **The runtime licence is its own certificate (O2).** It names the holder,
  the seller, the product, its source commit and lock (the whole
  source-pinned release, S2), every bundled pin with its digest, the
  scope `"run"`, the issue date and the key id, and is signed under its own
  tag `biz-kit.runtime-licence.v1` with `licence_core`'s canonical encoding,
  so it is never a licence or an entitlement. It has no expiry and names no
  membership. The host keeps the key: `issue_licence/7` takes a signer.
- **Install is offline and pure.** `PackageCore.install/5` reads the
  package, the entitlement, the licence, the holder and the seller's pinned
  keys, and nothing else: no network, clock, listing or membership. It is
  bundled with the product, so a machine with no Biz-kit runs the same
  check. The first failing check is the reason, in the contract's order.
- **A runtime licence is not a Biz-kit licence (P1).** `permits?/2` allows
  `{:run, product}` for the installed product only; building, generating or
  running anything else is refused.
- **Not decided here**: runtime licence terms beyond running (ADR open
  question 3: modification, source, support and updates), how the buyer
  first pins the seller's key (the listing carries it), and the archive
  format a host ships the package in.

## Contract

| Rule | Statement |
| --- | --- |
| K1 build | A package is built only while the seller is a member, from a release that is its manifest's lock, bundling exactly the pinned components at their versions, with each one's digest (P1) |
| K2 lock | A package installs only if its manifest's id, version and fingerprint are its release lock (S2) |
| K3 components | Every bundled component's bytes are its pinned digest, none missing, none extra (P1) |
| K4 entitlement | The buyer holds the seller's entitlement to this release and lock, verified offline (S3) |
| K5 licence | The buyer holds a runtime licence a pinned seller key signed, for this holder, product, source commit, lock and exactly the bundled pins, scoped to running (P1, S2) |
| K6 scope | An install permits running that product only (P1) |
| K7 kept | Nothing the seller does, a lapse included, removes an install or stops it running (S4) |

Each rule is a `describe` block of
`apps/package_core/test/package_core_test.exs`, written before the code, and
at least one mutant the replay must kill (I4).

## Formal models

`formal/quint/obligations/package_core_standalone.qnt` (link:
`package_core.standalone`) abstracts what a buyer presents at install to the
outcome of each check, with two buyers and two products, and states the
obligation: no rule broken, and every install was sold to its buyer. A
buyer's own entitlement and licence exist only once sold to it. Its control
permits using an install to build and uninstalls on lapse; it must violate
the obligation. Its witness is S4 at its sharpest: a buyer runs a product
after its seller lapsed.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 8 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 8 steps | Quint and Apalache | reached |
| Every reachable state | Lean, `formal/lean/BizKitPackageCoreStandalone.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/PackageCoreStandaloneAgreement.lean` | 10 traces, 500 steps |
| The code takes the model's steps | replay through `PackageCore` | 10 traces, 500 steps |
| Each rule is checked by that replay | `link.py mutants` | 9 of 9 mutants fail it |

The Lean twin proves `reachable_obligation` for every reachable state of the
guarded system, and the rules as the ADR states them: `installed_stays` (K7:
no step, a lapse included, removes an install), `install_only_genuine`
(K2–K5) and `use_runs_only` (K6). `Instances` proves the witness reachable
and the control broken two ways.

### Linking the code to the model

`apps/package_core/test/package_core/formal/standalone_replay_test.exs`
plays each model step against real packages of two products: `build/5` with
the seller's membership and every pinned component or one missing; a sale
issues a genuine entitlement and runtime licence (the sale gate, membership
and a built product, is the host's and is played by the test); `install/5`
of a package whose manifest or a component's bytes may be swapped, with the
buyer's own entitlement and licence, another buyer's, one for the other
product, or one a rogue key signed under the seller's key id; and
`permits?/2` for running or building. The code names which licence check
failed, so the model has one label per fault and the traces cover each. The
ghosts are assertions about what the code did: `violated` if an install was
admitted that was not sold to its buyer or a use other than running was
permitted; `ranAfterLapse` if an install ran after the seller lapsed.

Nine mutants each make the replay fail: a lapsed seller still packages and a
package missing a pinned component (K1), a manifest other than the lock
(K2), a swapped component (K3), another buyer's entitlement (K4), a forged
runtime licence, another buyer's and another product's (K5), and an install
used to build (K6).

## Not delivered

- A host: the archive format, distribution, key custody and the sale gate
  are the host's; `PackageCore` is the pure rules it must call, and is
  shipped inside the package for the install check.
- The public storefront and `payment_port` (ADR components): later
  inductions.

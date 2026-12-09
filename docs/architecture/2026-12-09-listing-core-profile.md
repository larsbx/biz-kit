# listing_core profile: a software listing admitted exactly when it is truthful

Induction: `listing_core.profile` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I6**: the
model first (I0, I2), then the contract tests and the code (I1), then the
replay of the code through the model, its mutants and their CI (I3–I5), with
the Lean twin agreeing on the same traces (I6).
Implements invariants S2 (a listing is evidence, not installation), P1 (two
package forms) and P2 (listings state their evidence honestly) of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md).

## Decisions

- **A software listing is a listing.v1 snapshot plus one object.** The
  profile `bizkit.marketplace.software.v1` adds exactly one key,
  `"software"`, to the `bizkit.marketplace.listing.v1` snapshot of
  `FederationCore.Marketplace`, which validates the rest for the verified
  seller unchanged. A peer that knows only listing.v1 still reads the base.
- **Exact shape before any rule.** `"software"` has exactly the keys
  `profile release components forms bundle evidence custody_receipt
  unreviewed`; the release exactly `id version contract_version
  source_commit manifest_sha256` (the ExtensionV1 release-lock item);
  components and bundle are `%{"app", "version"}` pins sorted by app and
  unique; forms one of `["extension"]`, `["standalone"]`,
  `["extension", "standalone"]`; the stage `I0`..`I6`. Anything else is
  `{:error, :shape}`, so no unknown field can carry an unchecked claim.
- **What the host verified is an argument, never the listing's word.**
  `ListingCore.admit(document, manifest, host)` takes the manifest the
  package ships and `host = %{seller, stage, proof_bank, custody_receipt,
  reviewed}`: the stage `link.py check` verified, the Proof Bank status the
  host holds, the custody receipt of a generated release and whether a person
  reviewed it. The listing's own claims are only compared with these.
- **No substitution (S2).** The release must name the manifest's id and
  version and carry `BizKit.Extension.ReleaseLock.fingerprint/1` of it, at a
  full 40- or 64-hex source commit: a listing cannot point at one package and
  ship another.
- **No over-claim (P2).** A listing may claim a lower stage than verified
  (admitted, marked `modest`) but never a higher one, and exactly the host's
  Proof Bank status.
- **Generated means labelled (P2).** A listing carries the custody receipt
  exactly when the release was generated, and is labelled unreviewed exactly
  when it was generated and no one has reviewed it. An honest unreviewed
  listing is admitted: the label is the point, not a defect.
- **The verdict is the first rule broken,** in the order of the contract,
  so a refusal is deterministic and the model can name it.
- **Not decided here**: how the host learns the verified stage of a
  release built elsewhere (today: it runs `link.py check` on the pinned
  commit), price and tax for software (listing.v1's price is unchanged), and
  the storefront's rendering of the label.

## Contract

| Rule | Statement |
| --- | --- |
| L1 commit | The release's source commit is a full Git SHA (S2) |
| L2 identity | The release names the manifest's id and version (S2) |
| L3 lock | The release's manifest fingerprint is the manifest's (S2) |
| L4 forms | A standalone form bundles exactly the pinned components; an extension-only listing bundles none (P1) |
| L5 stage | The claimed induction stage is at most the verified one (P2) |
| L6 status | The claimed Proof Bank status is the host's (P2) |
| L7 receipt | The custody receipt is the host's, present exactly when the release was generated (S2) |
| L8 label | Labelled unreviewed exactly when generated and unreviewed (P2) |

Each rule is a `describe` block of `apps/listing_core/test/listing_core_test.exs`,
written before the code, with the exact-shape and base-snapshot negatives,
and at least one mutant the replay must kill (I4).

## Formal models

`formal/quint/obligations/listing_core_profile.qnt` (link:
`listing_core.profile`) abstracts a listing to the outcome of each check and
states the obligation: every admission is truthful and every truthful
listing is admitted. Its control trusts the listing's claimed stage and must
violate it. Its witness is P2 at its sharpest: a generated, unreviewed
listing admitted because it says so.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 8 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 8 steps | Quint and Apalache | reached |
| Every reachable state | Lean, `formal/lean/BizKitListingCoreProfile.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/ListingCoreProfileAgreement.lean` | 15 traces, 300 steps |
| The code takes the model's steps | replay through `ListingCore.admit/3` | 15 traces, 300 steps |
| Each rule is checked by that replay | `link.py mutants` | 9 of 9 mutants fail it |

The Lean twin proves, for every input, that the verdict is an admission
exactly when the listing is truthful (`admits_iff_truthful`), and that an
over-claim, a substitution and a missing label are each refused; hence
`reachable_obligation`. `Instances` proves the witness reachable and the
control broken.

### Linking the code to the model

`apps/listing_core/test/listing_core/formal/profile_replay_test.exs` plays
each model step as a real listing built from a truthful fixture with the
step's facts changed (a substitution is a release of another version, or a
manifest the lock does not fingerprint; a short commit is seven hex digits;
a partial bundle is one of the two pinned components) and calls
`ListingCore.admit/3`. The step's label is derived from the code's verdict;
`violated` is set if the code's admission differs from the model's
`truthful` over the step's arguments.

Nine mutants each make the replay fail, one per rule L1–L8 and one that
loses the `modest` mark.

## Not delivered

- A host: who runs `link.py check`, where the custody receipt comes from and
  how the listing is published are the host's; `ListingCore` is the pure
  rule it must call before publishing or before showing a peer's listing.
- Standalone packaging, the public storefront and `payment_port` (ADR
  components): later inductions.

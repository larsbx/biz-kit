# licence_core verification: an owned licence is checked offline and never switches a home off

Induction: `licence_core.verification` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I6**: the
models were built first (I0, I2), then the contract tests and the code (I1),
then the replay of the code through the model, its mutants and their CI
(I3–I5), alongside the Lean twin (I6).
Implements invariants O1, O2 and M1 of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md).

The verification layer came first: the rules were modelled, checked and
proved before `licence_core` had code, and the contract tests and the code
were then written against a model that already held. The real code was then
linked to the model: it takes the model's committed steps, and removing any
one rule from it makes that replay fail.

## Decisions

| Question | Decision |
| --- | --- |
| Where is a licence checked? | On the home, by a pure function of the certificate, the pinned Biz-kit public keys, the release line and the revocation list the home accepted. No network, vendor service or membership is an input. |
| What does a certificate bind? | Licensee (the home), release line, issue date and licence id, under one signature over all of them, so altering any field invalidates it. |
| What can revocation do? | Refuse a new install of a revoked certificate. It cannot stop a running home: there is no remote kill switch. |
| Which revocation lists count? | Only lists signed by a pinned key; any other list is ignored. |
| What does membership gate? | Network services only. It is not an input to installing or to any local command. |

## Flow

1. The vendor issues a certificate when a licence is bought and signs it.
2. Installing a release (`LicenceCore.Home.install/3`) calls
   `LicenceCore.verify/4` (certificate, home, release line, and a
   `LicenceCore.Trust`: the pinned keys and the accepted revocations). It succeeds only when the
   signer is pinned, the signature covers the fields as given, the
   certificate names this home and this line, and its id is not on the list.
3. A revocation list reaching the home is accepted only if a pinned key
   signed it (`LicenceCore.Trust.accept/2`); it is used by later installs,
   nothing else.
4. Once installed, the home admits its local commands
   (`LicenceCore.Home.admit?/1`); revocation, membership and the network are
   not consulted.

## Contract

Each rule is a `describe` block of
`apps/licence_core/test/licence_core_test.exs`, and a mutant the replay must kill (I4).
Signatures are Ed25519 (OTP `:crypto`) over a domain-separated,
length-delimited payload of every field but the signature.
Before committing, one hand-made mutant per rule was run against the tests and
each was caught; `link.py mutants` now makes that a gate (below).

| Rule | Guarantee | Abstracted in the model as |
| --- | --- | --- |
| R1 signer | an install needs a certificate signed by a pinned key | `forged`, signed by the rogue key |
| R2 intact | an altered field invalidates the signature | `tampered`, c1 with its holder rewritten |
| R3 holder | the certificate names the installing home | installing another home's certificate |
| R4 line | the certificate names the installed release line | installing on the other line |
| R5 revoked | an install is refused on a certificate the home knows revoked | `known` |
| R6 lists | a revocation list counts only when a pinned key signed it | `forgeList` |
| R7 offline | installing needs no network | `install` does not read `online` |
| R8 no kill | revocation, lapse and the network never stop a running home | `deliver`, `lapse`, `setOnline` |
| R9 local | a local command is admitted exactly when the home is installed | `command` |

## Formal models

`formal/quint/obligations/licence_core_verification.qnt` (link:
`licence_core.verification`) states the obligation: no rule R1–R9 was broken,
and every revocation a home accepted is one the vendor signed. Two homes, two
lines, a pinned and a rogue key and four certificates (one valid per home,
one forged, one tampered) exhibit each rule. Its control drops every guard:
it installs whatever an online vendor allows (phoning home), treats a
delivered revocation or a lapse as a kill switch, accepts rogue lists and
gates commands on membership and the network; it must violate the
obligation. Its witness is O1 at its sharpest: a home whose licence it knows
is revoked, with its membership lapsed and no network, still served.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 12 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 8 steps | Quint and Apalache | reached |
| Interleavings and liveness | TLC on `formal/tla/LicenceOffline.tla` | see below |
| Every reachable state, unbounded | Lean, `formal/lean/BizKitLicenceCoreVerification.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/LicenceCoreVerificationAgreement.lean` | 10 traces, 160 steps |
| The code takes the model's steps | replay through `LicenceCore.Home` | 10 traces, 160 steps |
| Each rule is checked by that replay | `link.py mutants` | 10 of 10 mutants fail it |
| The signed bytes bind every field, in their own domain | Lean, `formal/lean/BizKitLicenceCoreEncoding.lean` | proved |

`LicenceOffline.tla` checks what only interleavings and fairness show. The
vendor, a rogue key holder, the membership service and a network that drops,
duplicates and reorders lists, and may stay down for ever, have no fairness;
only the home's own steps are fair. It must pass `NeverStopped`,
`OnlyVendorLists`, `SoundInstall`, `InstallsOffline` (a valid, unrevoked
certificate is installed even if the network never comes up) and `Served`.
Its witness must reach a revoked, lapsed, offline home serving a command, and
three controls must fail: `KillSwitch` violates `NeverStopped`, `AcceptRogue`
violates `OnlyVendorLists` and `PhoneHome` violates `InstallsOffline`.

The Lean twin proves, for every reachable state of the guarded system:
`reachable_obligation` (the obligation), `running_stays` (no action stops a
running home), `installs_iff_verified` (an install is admitted exactly on a
certificate `verify/4` accepts), and two non-interference facts:
`installs_offline` (an install's admission does not depend on the network or
membership) and `admits_iff_installed` (a command's admission depends on
nothing but whether the home is installed). `Instances` proves the witness
reachable and the control broken three ways (phoning home, a kill switch, a
forged list). All use only `propext` and `Quot.sound`.

### Linking the code to the model

`apps/licence_core/test/licence_core/formal/verification_replay_test.exs`
drives two real `LicenceCore.Home`s through every committed trace
(`apps/licence_core/test/fixtures/formal/verification.sequences.json`) and
compares state after every step. The replay plays the vendor and the
transport, which are not licence_core's: the vendor's key signs the model's
certificates and lists, a rogue key signs the forged ones, and a list
reaches a home only while the network is up. Each model action is a call:
`install` → `Home.install/3`; `deliver` and `forgeList` →
`Home.receive_list/2` with a vendor-signed and a rogue-signed list; `lapse`,
`join`, `setOnline` → `set_member/2` and `set_online/2`; `command` →
`admit?/1`. `alpha` reads, per home, what is installed and on which licence,
the ids its trust accepted, and its membership and network. The ghosts are
assertions about what the code did: `violated` is set if an installed home
lost its release, a command's admission differed from whether the home is
installed, or `install/3` disagreed with `verify/4`. Each step's label is
also derived from the code's outcome and must equal the trace's, so a
refusal for the wrong reason fails too.

Ten mutants, one per rule, each make that replay fail (`link.py mutants
licence_core.verification`, run by `.github/workflows/licence-core-formal.yml`):
accept an unpinned key (R1), leave the licensee out of the signed bytes
(R2), skip the holder or line check (R3, R4), ignore accepted revocations
(R5), accept any list (R6), install only online (R7), uninstall on a
revoking list or on a lapse (R8), and admit a command only for an online
member (R9). The first run left the kill switch alive: the sampled traces
covered every label but never delivered a list revoking a running home's
licence. The model now labels that step `deliver_revoking`, so the
generator keeps traces that take it.

`formal/lean/BizKitLicenceCoreEncoding.lean` proves the assumption that the
signature binds every field, for every input: `Canonical.encode` is
injective under one tag (`encode_injective`, by a decoder that inverts it),
certificate and revocation-list payloads never coincide
(`licence_never_list`), and every payload starts with `biz-kit.`, never
Hawala's `hawala` (`never_hawala`). A test vector pins the Lean encoder to
the Elixir one (`LicenceCore.CanonicalTest`).

## Not delivered

- A host: installing files, storing the home's state and receiving lists are
  the host's; `LicenceCore.Home` is the pure rules it must call.
- Ed25519 itself. The models assume the scheme is unforgeable; key custody
  and rotation are separate decisions. That `Integer.to_string/1` and
  `Date.to_iso8601/1` are injective is assumed, and the Lean encoder is tied
  to the Elixir one by a test vector, not a proof.
- Refinement for all histories: the link is the committed sequences.
- `LicenceOffline.tla` is checked by TLC but not linked to the code. The
  sequence generator assumes one initial state, and TLC's action labels omit
  `Deliver(m)`'s argument, so a replay would have to guess which list
  arrived. Linking it needs both in `formal/link/link.py`.
- Licence scope (per business, home or device) and moving a licence between
  machines, open questions in the ADR.

The obligation is in `formal/registry.json` (`licence_core.verification`,
level `dual`), so `formal/check_coverage.sh` and the registry's Lean pins
check it with every other obligation.

## Verify

```sh
(cd apps/licence_core && mix test)   # contract, encoding and the model replay
python3 -I formal/link/link.py mutants licence_core.verification
bash formal/check_coverage.sh   # every registry obligation, this one included
bash formal/tla/check.sh
python3 -I formal/link/link.py check
python3 -I formal/link/link.py agree licence_core.verification   # needs lake
```

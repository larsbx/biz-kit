# licence_core verification: an owned licence is checked offline and never switches a home off

Induction: `licence_core.verification` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I2**: the
models were built first (I0), then the contract tests and the code (I1).
Implements invariants O1, O2 and M1 of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md).

The verification layer came first: the rules were modelled, checked and
proved before `licence_core` had code, and the contract tests and the code
were then written against a model that already held. The link's later stages
(the replay through the code, mutants and their CI) are next.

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
`apps/licence_core/test/licence_core_test.exs`, and will be a mutant (I4).
Signatures are Ed25519 (OTP `:crypto`) over a domain-separated,
length-delimited payload of every field but the signature.
Before committing, one hand-made mutant per rule was run against the tests and
each was caught; `link.py mutants` makes that a gate at I4.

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
| Sampled safety, 3000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 6 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 6 steps | Quint and Apalache | reached |
| Interleavings and liveness | TLC on `formal/tla/LicenceOffline.tla` | see below |
| Every reachable state, unbounded | Lean, `formal/lean/BizKitLicenceCoreVerification.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/LicenceCoreVerificationAgreement.lean` | 7 traces, 112 steps |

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

Still to do at I3, when the code exists. `alpha` will read, per home: whether
a release is installed and on which licence id (the installed licence
record), the accepted revocation list, membership and connectivity as the
host reports them, and whether the last command was admitted. Each model
action becomes a call: `install` → `LicenceCore.Home.install/3`; `forgeList` and `deliver` → `LicenceCore.Home.receive_list/2` with a
rogue-signed and a vendor-signed list; `lapse`, `join`, `setOnline` →
`set_member/2` and `set_online/2`; `command` → `admit?/1`.
Mutants, one per rule: drop the pinned-key check (R1), verify the signature
over fewer fields (R2), skip the holder or line comparison (R3, R4), ignore
the accepted list (R5), accept unsigned lists (R6), and gate a command or an
install on membership or the network (R7–R9).

The committed sequences live in `formal/link/sequences/` until
`apps/licence_core` exists, then move to its `test/fixtures/formal/`.

## Not delivered

- The replay of the committed sequences through `LicenceCore.Home`, its
  mutants and their CI: stages I3–I5.
- A host: installing files, storing the home's state and receiving lists are
  the host's; `LicenceCore.Home` is the pure rules it must call.
- Cryptography. A signature is abstracted to its signer and whether a field
  was altered; the models assume the scheme is unforgeable and binds every
  field. Choosing and reviewing the scheme, key custody and rotation are
  separate decisions.
- Refinement for all histories: the link will be the committed sequences.
- Licence scope (per business, home or device) and moving a licence between
  machines, open questions in the ADR.

The obligation is in `formal/registry.json` (`licence_core.verification`,
level `dual`), so `formal/check_coverage.sh` and the registry's Lean pins
check it with every other obligation.

## Verify

```sh
(cd apps/licence_core && mix test)
bash formal/check_coverage.sh   # every registry obligation, this one included
bash formal/tla/check.sh
python3 -I formal/link/link.py check
python3 -I formal/link/link.py agree licence_core.verification   # needs lake
```

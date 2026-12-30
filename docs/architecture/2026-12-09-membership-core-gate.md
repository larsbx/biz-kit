# membership_core gate: membership decides network services only, and its lapse is graceful

Induction: `membership_core.gate` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: **I6**: the
model and its Lean twin first (I0, I2), then the contract tests and the code
(I1), then the replay of the code through the model, its mutants and their CI
(I3–I5), with the twin agreeing on the same traces (I6).
Implements invariants M1 and M2 of
[owned software, membership and member marketplace](2026-12-09-owned-software-membership-marketplace.md),
and keeps B1 and S4.

## Decisions

- **Membership is a paid-through day and grace days.** A payment extends the
  paid-through day from the later of today and the day already paid
  through. A home is `active` before that day, in `grace` for the stated
  number of days after it, and `lapsed` from then on. Status is a pure
  function of the day; the host supplies the day.
- **One gate, and it decides network services only (M1).**
  `MembershipCore.admit/3` admits a local command whatever the membership,
  on any day. A network service (directory, relays, guidance, publishing)
  needs an active membership. An unknown request is refused by a
  `FunctionClauseError`, never admitted by default.
- **Grace is for the seller's listings, not for new network use (M2).** A
  home in grace cannot publish or use network services, but its existing
  listings stay published and anyone may buy them (B1).
- **Withdrawal is a sweep.** The host runs `Seller.sweep/2`; once the home has
  lapsed it withdraws every published listing and returns their ids, so the
  host publishes their tombstones. Until a sweep runs, a lapsed home's
  listing is still published and still sells (`buy_lapsed` in the model): the
  sweep is the withdrawal event.
- **Sales are never undone (M2, S4).** No sweep, lapse or renewal removes a
  sale; entitlements are `entitlement_core`'s.
- **Not decided here**: the period and grace lengths and the price. The code
  takes them as parameters. Whether this membership is the cooperative's (ADR
  open question 4) was decided on 2026-12-22: it is, and hosts derive it from
  the cooperative's records
  ([membership through the cooperative](2026-12-22-membership-through-the-cooperative.md)).

## Flow

```text
renew/3 ──► paid_through ──► status/2 (today): active | grace | lapsed
                                   │
   admit({:local, _})   ───────────┼──► true, always (M1)
   admit({:network, s}) ───────────┼──► active?
   Seller.publish/3     ───────────┼──► active?   else {:error, :not_active}
   Seller.sell/2        ───────────┼──► published?   (anyone may buy, B1)
   Seller.sweep/2       ───────────┴──► lapsed? withdraw every published listing → tombstones
```

## Contract

| Rule | Statement |
| --- | --- |
| G1 local | A local command is admitted whatever the membership (M1) |
| G2 service | A network service is admitted iff the membership is active |
| G3 publish | Publishing a listing needs an active membership (M2) |
| G4 grace | Through the grace period a home's listings stay published and anyone may buy them (M2, B1) |
| G5 withdraw | A sweep withdraws every published listing of a lapsed home, and nothing of an active or grace home (M2) |
| G6 sales | No membership change, sweep or lapse undoes a sale (M2, S4) |
| G7 renew | Paying extends the membership from the later of today and the paid-through day |

Each rule is a `describe` block of
`apps/membership_core/test/membership_core_test.exs`, written before the code,
and at least one mutant the replay must kill (I4).

## Formal models

`formal/quint/obligations/membership_core_gate.qnt` (link:
`membership_core.gate`) states the obligation: no rule G1–G6 broken. Two
homes, two listings each, a payment of two days and one day of grace
exhibit each rule; time is a day counter. Its control gates local commands on
membership, lets a home in grace publish and use services, and sweeps as soon
as the home is not active, forgetting the withdrawn listings' sales; it must
violate the obligation. Its witness is M1 and S4 at their sharpest: a lapsed
home with a sale still has its local commands admitted.

| Check | Tool | Result |
| --- | --- | --- |
| Sampled safety, 10000 runs of 25 steps | Quint | holds |
| Bounded safety to depth 8 | Apalache, through `quint verify` | holds |
| Control | Quint simulation | violates |
| Witness within 8 steps | Quint and Apalache | reached |
| Every reachable state, any number of days | Lean, `formal/lean/BizKitMembershipCoreGate.lean` | proved |
| Lean and Quint take the same steps | `formal/link/lean/MembershipCoreGateAgreement.lean` | 8 traces, 160 steps |
| The code takes the model's steps | replay through `MembershipCore.Seller` | 8 traces, 160 steps |
| Each rule is checked by that replay | `link.py mutants` | 10 of 10 mutants fail it |

Apalache stops at depth 8: the day counter is an unbounded integer, and depth
12 took six minutes where depth 8 takes under one. The Lean twin covers every
depth.

The Lean twin proves `reachable_obligation` for every reachable state of the
guarded system, and four facts the ADR states directly: `local_admitted` (M1:
a local command's admission does not change with the day or any payment),
`network_iff_active` (G2, G3), `sold_stays` (G6: no step undoes a sale) and
`sweep_only_lapsed` (G5: a sweep withdraws only from a lapsed home).
`Instances` proves the witness reachable and the control broken three ways
(local commands gated, publishing in grace, sweeping in grace).

### Linking the code to the model

`apps/membership_core/test/membership_core/formal/gate_replay_test.exs`
drives two real `MembershipCore.Seller`s through every committed trace
(`apps/membership_core/test/fixtures/formal/gate.sequences.json`) and
compares state after every step. Day n of the model is a fixed epoch plus n
days. `alpha` reads each seller's paid-through day, listings and sales. The
ghosts are assertions about what the code did: `violated` is set if a local
command was refused, a network service or publish was admitted other than
exactly when active, or a sweep withdrew while not lapsed; `ownedAfterLapse`
records the homes whose local command was admitted while lapsed and holding a
sale. Each step's label is derived from the code's outcome and the status it
reports, and must equal the trace's.

The labels carry the status (`publish_refused_grace`, `buy_lapsed`,
`sweep_kept_grace`, `sweep_many`, …) so that the kept traces take each
rule's edge cases: with plain labels the traces were too few to test
withdrawal in grace, and a sweep that withdrew only one of two listings
survived until `sweep_many` was added.

Ten mutants each make the replay fail: local commands gated on membership
(G1), services or publishing through grace (G2, G3), a withdrawn listing
still selling (G4), a sweep during grace (G4, G5), a sweep that leaves a
listing published (G5), a sweep that forgets sales (G6), grace a day too
long (M2), and renewal from the wrong day, either way (G7).

## Not delivered

- A host: the clock, storage, payment and running the sweep are the host's;
  `MembershipCore` is the pure rules it must call.
- Liveness: that a lapsed home's listings are eventually withdrawn depends on
  the host running the sweep. Nothing here models or checks it.
- Guidance grants (G1 of the ADR, a scoped advisor grant) are a separate
  component; membership grants an advisor nothing.
- Refinement for all histories: the link is the committed sequences.
- The period, grace length and price, and the relation to the cooperative
  membership, are open questions in the ADR.

The obligation is in `formal/registry.json` (`membership_core.gate`, level
`dual`), so `formal/check_coverage.sh` and the registry's Lean pins check it
with every other obligation.

## Verify

```sh
(cd apps/membership_core && mix test)   # contract and the model replay
python3 -I formal/link/link.py mutants membership_core.gate
bash formal/check_coverage.sh   # every registry obligation, this one included
python3 -I formal/link/link.py check
python3 -I formal/link/link.py agree membership_core.gate   # needs lake
```

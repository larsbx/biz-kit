# Per-app obligation models

One Quint file per Proof Bank catalog app: `<app>.qnt`. Each one states that
app's catalogued `first_formal_obligation`
(`proof_bank/characterizations/v1/catalog.json`) as an invariant over an
abstract state machine of the rule that enforces it.

Each file has three modules:

- `<app>_spec`: the model. Its `const GUARDED: bool` switches the rule that
  enforces the obligation on or off. It defines `init`, `step`, the invariant
  `obligation` and the witness `obligationWitness`.
- `<app>`: `import <app>_spec(GUARDED = true).*`. It must satisfy `obligation`.
- `<app>_control`: `import <app>_spec(GUARDED = false).*`. It must **violate**
  `obligation`, which shows that the guard is what makes it hold.

`obligationWitness` is the negation of a meaningful state, so finding it
violated proves that the state is reachable and that `obligation` does not
hold vacuously.

Each model is an obligation in `formal/registry.json`, which names its file,
modules, invariant and witnesses. `formal/check_coverage.sh` runs every check
the registry plans: it typechecks each model, simulates it and verifies it with
bounded Apalache; the control must violate the invariant, and each witness must
be reached by simulation and by Apalache within the obligation's
`witness_max_steps`. The models abstract the rule, not the Elixir code:
coverage here is **not** a claim that the implementation refines the model.

## Models checked further

The audit's JSON report lists every obligation's level (`formal/README.md`). An
obligation modelled here that it lists above `modeled` also has a Lean theorem,
named in its registry entry, with a Lean witness for each of the model's
witnesses and a Lean control wherever the model has one. From `agreed` up, a
Lean twin agrees with the model at the model's constants (the entry's
`sameness` block); from `conformant` up, the app's code replays committed,
kernel-checked vectors of the twin, with receipts and killed mutants (its
`conformance` block). None claims refinement: the vectors are finitely many
histories at fixed instances.

The key fences are the pilot. Two files hold a second obligation in the same
three-module layout, with more witnesses: `coop_substrate.qnt`'s
`key_fence_spec` and `restaurant_core.qnt`'s `restaurant_key_fence_spec`. Their
twin is in `formal/lean/BizKitKeyFence.lean`, proved for every reachable state;
`coop_substrate.key_fence` is at `boundary`, replayed through the append gate,
and `restaurant_core.key_fence` at `conformant`, replayed through
RestaurantCore.

More than Quint reads the text of a model whose entry has a `sameness` block,
as each one at `agreed` or above does. `formal/sameness/shape.py` classifies
each action and the invariant, and methods `local` and `reachable` refuse a
definition outside shape.py's reading for the method. Lean docstrings quote the
definitions that block's quotes name (for the key fences, their actions,
`obligation`, the witnesses and the helpers these use: `free`, `rotated`,
`roleKey`), and the audit requires each quote to equal the current definition.
A change to such a model must keep its twin and the quotes in step, and from
`conformant` up its vectors and mutants too; `formal-coverage.yml` checks every
one of them on such a change.

## Where the code does not (fully) enforce the obligation

Coverage means the obligation is stated and checked over a model of the
rule. Writing the models showed that, for these apps, the guarded model is
the **intended** rule, and the code is weaker. Each model's header says so.
These are open defects or host duties, not proofs. The order they were
closed in is in `docs/roadmap-history.md` ("Enforcement gaps"); the remaining
writer gap is consolidation steps 3–5 in `docs/roadmap.md`. A closed gap
leaves this table.

| App | Gap |
| --- | --- |
| biz-kit | Dispatch and spruce_goose still write their own databases directly, bypassing `CoopSubstrate.Log.append/2`. Dispatch assignments have a ledger path (`DispatchCore.Admission`) that the board does not use yet. The legacy eatsbot writer is retired (decommission R6) |

Enforced at the host, not in the core: marketing_core (the core trusts
`delivery_status: :confirmed`; `BizKit.MarketingBridge` binds it to a
host-verified receipt by id, digest and fields); federation_core
(`FederationService` is read-only; subscriptions become authority only via a
signed local grant through `CoopSubstrate.FederationAuthority`, except the
pilot `approval_verifier` path, which has no atomic revocation fence).

Holds by construction or scope, not by a check: barter_core (no code
transfers barter assets; the cores only preview and have no host), biz_kit_extension (no grant,
invoke or write path exists), restaurant_host (the governance seed is never
sent; only "signs only what was shown" is guarded), hawala_capability
(test-only adapter), school_ops (free-text titles are unchecked and
unmodelled), biz_kit_cluster (ledger appends are fenced by the
event store's expected-version check, so a stale appender is refused; other
singletons' in-memory state diverges per side during a partition, as
`docs/architecture/2026-10-19-cluster.md` records).

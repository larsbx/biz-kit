# Formal layer F2: four obligations to `conformant`

Status: plan, 2026-12-30, revised after two adversarial reviews (see
"Review folded" at the end). Base: `main` at 4d43fbc5. This plan replaces
a first attempt that was planned against 0cd44cfd and lost before any
push (§3). `main` has gained 209 commits since that base [measured:
`git rev-list --count 0cd44cfd..4d43fbc5`].

Conventions. Each number carries a label. [measured] means read or run on
4d43fbc5, with its source. [measured then] means measured by the first
attempt on 0cd44cfd and not re-run. [estimate] means projected.
Commit counts, timeouts and bounds are set by this plan; they are design
values and carry no label. `path:line` cites this tree. "Scratch
candidate" means a model edit written outside the repository for this
plan and measured there: by an exact BFS over a hand transliteration
and by `quint run` walks (3000 traces, 26 steps, seed 1), which agree
on every count below, and by `quint verify` at depth 6.

## 0. Summary

F2 takes four obligations from `modeled` to `conformant`:
`dispatch_core.last_mile`, `fulfillment_core.cancellation`,
`sales_core.consent` and `group_buy_core.binding`. Each gets F1's full
refinement chain:

- **code ≡ P:** kernel-certified vectors, replayed through the Elixir
  code.
- **P refines M:** Lean `step_proj`/`reachable_proj` and a bridge to the
  obligation.
- **M ≡ Quint:** the sameness links. The existing `local` link gains its
  planned `reachable` family, which is exhaustive at the instance.
- **Mutants:** one file per obligation, showing each link kills what it
  should.

F2 builds on F1's stack, not on the module-induction route, which stops
at `dual` by design. It reuses induction's Lean proof skeleton and
naming, and adds no `links.json` entries.

Four harness commits make the stack generic: one vectors library (the
generator and the codec helpers), the S1 projection rule, the
`reachable` family of the `local` link, and the CI budgets. Each
obligation then takes five commits: model fit, Lean M+P, sameness,
vectors with replay, and mutants with the level. The plan comes first
and a close-out last: 26 commits in two PRs.

- **PR 1:** P0 and H1–H4 (5 commits). It gives a CI verdict on the
  riskiest refactor before any family starts.
- **PR 2:** the four families and Z1 (21 commits), on the session
  branch reset to `main` after PR 1 merges.

Each accepted commit is pushed at once to the session branch. No PR is
opened before its last commit is accepted, so those pushes run no CI.

## 1. Scope and definition of done

**In scope.** The four obligations are `formal/registry.json:633-656`
(DC), `:706-729` (FC), `:1606-1629` (SC) and `:730-754` (GB). Also in
scope: the harness changes they need, and the CI they wake.

**Out of scope:**

- the other 54 obligations [measured: AUD lists 58];
- unifying F1's stack with formal/link (§4 D1, follow-up);
- edits to app `lib/` files (§4 D12);
- the pre-existing reds (§12 R9).

**Level rules.** The audit computes each level from the registry and
the tree (`scripts/formal_registry.py:276-331`). A stated level above it
is a problem and one below it a warning (`claim`,
`formal_registry_audit.py:615-622`). The rungs are cumulative:

- `dual` needs a `quint` block and a `lean` block, with the witnesses
  mirrored.
- `agreed` needs `dual`, plus a `sameness` block:
  - its predicates include the invariant and the witnesses;
  - its certificates include `witnesses` and `control` (`_agreed`
    `:292`);
  - it carries what its method needs (`METHOD_NEEDS` `:286`: `reachable`
    and `depth` need `max_states`; `local` needs `lean.locality`;
    `sampled` needs a reason).
- `conformant` (`_conformant` `:304-314`) needs `agreed`, plus a
  `conformance` block of kind `vectors` with a mutant file, and all of
  these:
  - for every guard index, a recorded code mutant that some link kills;
  - at least 3 killed adapter mutants;
  - for every `vacuous_conjuncts` entry, an `enforced_by` code mutant
    killed by VC_T (`_enforces` `:299-302`);
  - `types_reviewed_sha256`, when the block has non-empty
    `frame_types` or its surface names a boundary
    (`c.get("frame_types") or names_boundary(c["surface"])`, `:306`,
    `:312`). None of the four has frame types or a boundary surface,
    so none needs it.
- Model fits `loose` and `by_construction` cap the level at `agreed`
  (`CAPS` `:32`). All four obligations are `abstracted` [measured:
  registry].
- A8 caps the level at `agreed` unless the conformance test calls
  `FormalVectors.replay(<path>, <adapter>)`
  (`scripts/formal_registry_audit.py:464`, `:509`).

**Definition of done**, per obligation:

1. AUD exits 0, with no warning, and the obligation is `conformant`,
   both stated and computed.
2. `lean`:
   - `model_theorem`: M's obligation on M-reachable states.
   - `bridge_theorem`: `P.Reachable true σ → M.Obligation (sproj σ)`.
   - `also`: `step_proj` and `reachable_proj`.
   - Every statement is pinned. PIN passes with only the standard axioms.
3. `sameness` uses method `reachable`. The links pass: `local` (its
   reachable family), S1 (with the projection rule over committed
   steps), S2 and S3.
4. `conformance` (kind `vectors`): the generator output is byte-equal to
   the committed `.vec`. The Check module's theorem holds in the kernel.
   The app test replays the vectors through the named surface, and
   `--check-receipts` meets `min`.
5. Mutants:
   - every recorded outcome reproduces under `formal/mutants/run.py`
     (errors are never kills);
   - each fence conjunct has an N1 mutant;
   - each invariant conjunct has an N2 mutant;
   - Lean mutants are killed by kernel, S1 or local;
   - code and adapter mutants meet the level rules above.
6. `not_established` loses its "refinement: … no artifact links" item and
   states every remaining gap (§8).
7. On the PR head, CI is green for every workflow the PR wakes, apart
   from reds inherited from `main` and named in the PR.

## 2. Main at 4d43fbc5, measured

**Registry and audit.**

- AUD exits 0 with 58 obligations: 42 `modeled`, 14 `dual`,
  1 `conformant`, 1 `boundary`; covered 44/44 [measured: AUD].
- The four are `modeled`/`abstracted`, with Quint `max_steps` 6 and
  2, 2, 2 and 3 `not_established` items [measured: registry].
- `UNIMPLEMENTED_METHODS = {"reachable","depth"}`
  (`formal_registry.py:35`) is refused at `formal_registry_audit.py:604`.
- `METHOD_RANK` ranks `local` and `reachable` equal, at 2 (`:33`).
- `KILLERS` is at `:39`; the mutant schema bounds `killed_by` by it
  (`:260`).
- `sameness_plan` rows already carry `max_states` and `depth`
  (`formal_registry.py:431`).
- A9's mutant checks are at `formal_registry_audit.py:557-585`.
  `fence_count` (`:546-555`) uses `shape.classify`, the `local`
  reading. It is None when `classify` raises, or when an action's fence
  conjuncts are unreadable (a helper action, in-action `nondet`). It is
  not None merely because shape.py rejects a spec: GB at HEAD counts 1,
  although shape.py exits 1 [measured].

**The four models** (`formal/quint/obligations/`):

| | lines | blocks the reachable reading | `fence_count` now | after fit | guarded/control states after fit |
|---|---|---|---|---|---|
| DC `dispatch_core.qnt` | 52 | helper `move` `:23`, used `:27`, `:37`, `:39` | None | 1 | 9/10 |
| FC `fulfillment_core.qnt` | 50 | helper `goTo` `:21`, used `:24`, `:25`, `:39`; no action reaches `failed` | None | 2 | 16/47 |
| SC `sales_core.qnt` | 45 | `nondet` inside `grant` `:24-25` and `withdraw` `:31` | None | 3 | 32/160 |
| GB `group_buy_core.qnt` | 75 | none; control unbounded (`activations` `:23`) | 1 | 2 | 10/60 |

Every figure in this table is [measured]: lines by wc; `fence_count` by
the audit's own function. After-fit figures: DC by the lm_fc reader's
inlined copy; FC, SC and GB by this revision's scratch candidates (the
X1 rows of §6 say what each candidate changes). More model facts:

- **Fit and reachable sets** [measured]:
  - DC: unchanged by inlining (9/10).
  - FC: 12/22 inlined alone. With the failure action and its ghost,
    16/47. The control's BFS depth is 9, above `max_steps` 6; every N2
    kill below lies within depth 4.
  - SC: lifting `nondet` keeps 32/160. Times 0..2 with NONE = −1 also
    give 32/160 (a relabelling of today's 1..3 with 0). Times 0..3 with
    NONE = −1 would give 61/277.
  - GB: guarded 10 with 3 deadlock states. Control has 60 states with
    `activations` saturating at 2 (BFS depth 7); unbounded, it has 46
    within 6 steps and 115 within 12.
- **Quint reserves `fail`.** An action named `fail` is a type error
  (`QNT101: Built-in name 'fail' is redefined`) [measured]. FC's new
  action is `failTransport`.
- **N2 false counts** on control states: false-on / only-false (min
  depth of an only-false state) [measured]:
  - FC (47 states): `everDelivered ⇒ delivered` 12/7 (4);
    `everFailed ⇒ failed` 17/12 (3); `cancelled ⇒ confirmed` 0/0.
  - SC (160): C1 `grantAt > withdrawnAt` 72/36 (2); C2 receipt ∉
    `usedBefore` 54/18 (3).
  - GB (60): `activations == (activated ? 1 : 0)` 32/7 (3);
    `activated ⇒ bound ⊆ pledged` 43/18 (3);
    `activated ⇒ |bound| ≥ 2` 0/0; stock/money 0/0.
- **SC withdraw fence.** Dropping it is equivalent under `quint verify`
  [measured: sc_gb reader].
- **Verify times** at depth 6 [measured]: `check_coverage` 3712 ms (DC),
  3463 ms (FC). The FC, SC and GB candidates: guarded `[ok]`, control
  `[violation]`, witness reached, each in 4.9–5.3 s.

**Code** (none of it is edited by F2):

- **DC `LastMile`:** `new/2` (`apps/dispatch_core/lib/dispatch_core/last_mile.ex:19`),
  `apply/4` (`:39`), `replay/3` (`:65`). `held?` is never read, and
  `exception` behaves as `in_transit` [measured: lm_fc reader].
- **FC:** `new/4` returns `{:ok, state}`
  (`apps/fulfillment_core/lib/fulfillment_core.ex:13`); `apply/4` is at
  `:39`.
  - `:failed` is reached from `accepted`, `in_transit` and
    `cancel_requested` once a transport ref is set (`:134-140`). The
    model has no action that reaches `failed`.
  - The ref (`has_transport_ref`, `:136`, `:147`) is set by `:accept`
    (`:89-96`). `transport_started`, which the model's `started`
    stands for, is set only by `:in_transit` (`:122`).
  - After a reject, a resent event gets `:duplicate`, the other actor
    `:idempotency_conflict`, a new event `:terminal_fulfillment`
    [measured].
- **SC:** `record/3` (`apps/sales_core/lib/sales_core/consent.ex:21`)
  accepts `at_ms` 0 on a fresh key. Receipts are tenant-wide. One atom,
  `:audience_or_evidence_not_authorized`, answers two causes [measured].
- **GB:** `apply/4` (`apps/group_buy_core/lib/group_buy_core/binding_round.ex:50`).
  Before activation, a pledge step drops expired pledges, so that step
  has no single-step M image [measured].
- **Proof bank.** Its catalog pins `consent.ex` and `binding_round.ex`
  [measured: sc_gb reader].
- **Suites** (tests/failures) [measured]:
  - dispatch_core 22/0 (17/0 with `--exclude formal`);
  - fulfillment_core 17/0;
  - sales_core 12/0;
  - group_buy_core 51/0.

  One local-only red in sales_core: the whole suite under
  `--warnings-as-errors` exits 1, from
  `apps/sales_core/test/consent_wire_test.exs:14`. CI does not see it:
  `sales-core.yml:47` runs plain `mix test --no-start`, and
  formal-coverage runs tests by name, where the file exits 0
  [measured].

**Harness.**

- **shape.py** (918 lines) [measured]:
  - `Spec.norm` `:533` rejects helper actions and in-action `nondet`.
  - `form` `:692` requires one assignment per variable.
  - `normal_form` is at `:674`, `instances` at `:760`, `classify` at
    `:849`.
  - The CLI (`:893-899`) takes only `file spec --guard --invariant
    --step`.
- **check.sh** (304 lines) [measured]:
  - `links=(local S1 S2 S3)` is at `:63`.
  - `family()` (`:189-207`) is the `local` link. It has a
    `reachable | depth)` case (`:202-203`), a tool error today. The
    header (`:9-14`) names `quint-reach` as their family, "before
    formal_layer F2"; README `:411-414` says the same.
  - `vectors()` (`:111-123`) turns a `FAIL <reason>` line of
    formal_vectors with exit 1 into `FAIL <link>: <reason>`.
  - `quint-edges` accepts a vectors path (`:35`, `:236-240`).
- **run.py** (490 lines) [measured]:
  - `SAMENESS = ("S1","S2","S3","local")` is at `:59`, `KIND_GROUPS` at
    `:60-61`.
  - `driver_refutes` (`:139-148`) kills only on `^FAIL <link>:`, and
    treats `FAIL local-shape:` as a runner error.
  - `groups()` (`:346-352`) runs only the `killed_by` link's group; an
    `equivalent`/`model_gap` quint or lean mutant runs every link of its
    kind.
  - The kernel link needs `conformance.kernel_check` (`:319-320`).
  - The default mutant file is `formal/mutants/<ob>.json` (`:442`).
  - `sorry_proofs` drops `#guard`/`#eval` (`:244-259`).
  - Pilot model mutants by kind and killer [measured]:
    - coop: quint 10 local and 1 S2; lean 2 local, 2 S3 and 14
      kernel; conjunct 1 `quint_verify`.
    - restaurant: quint 8 local; lean 1 local, 2 S3 and 3 kernel;
      conjunct 4 `quint_verify`, 3 `quint_control`, 1 equivalent.
    - No recorded pilot mutant is judged by S1.
- **Lean vectors code** [measured]:
  - `BizKitVectors.lean` (524 lines, imports only `Init`) holds
    `VectorSpec` `:23`, `VectorSpec.trace` `:442-452` (each successor
    from `spec.step`, never from the file) and `SamenessSpec` `:462`,
    whose `vectorEdges` only selects M edges.
  - `FormalVectorsMain.lean` (543 lines) imports only
    `BizKitKeyFenceVectors`. Its sameness code is generic:
    - `edgeRun` `:191`, `inits` (E1) `:232`, `compare` `:243`;
    - `readShape` `:289`, `report` `:296`, `quintLocal` `:303`;
    - S1's seeded `walk` `:314`, `edges` `:335-343`.
  - `codec` (`:509-513`) and `gen` (`:515-520`) are hard-wired to
    KeyFence.
  - The generator is KeyFence-typed (`BizKitKeyFenceVectors.lean`
    `:325-487`; its seeded `walk` is at `:325`).
  - The generic literal and token helpers live in
    `namespace BizKitKeyFence.Codec` (`BizKitKeyFenceVectors.lean:508-563`),
    and FormalVectorsMain's generic code calls them (`:181`, `:210`,
    `:414`, `:417`, `:449`, `:501`); `:510` and `:528` read the
    hard-wired `BizKitKeyFence.Codec.all`.
  - The pilots' P computes its K and R components through `kproj`/`rproj`
    (`kstep`/`rstep`, `BizKitKeyFence.lean:862-872`; `kRefuses`
    `:874-877`; `pstep` `:887-894`). `reachable_proj` (`:944`) projects
    to the fields `σ.k`/`σ.r`.
- **Lean build** [measured]:
  - 81 `defaultTargets` and 85 `lean_lib` (`formal/lean/lakefile.toml`).
    Line 3 holds all targets on one line.
  - `proof_ci.py plan` gives 21 shards (`MAX_MODULES` 4, `:16`).
    `proof_ci.py local` (`execute`, `:112-136`) runs `lake clean`, a
    full build, then every replay and axiom audit; it has no
    checkpoint.
  - `VECTOR_LIBS` is a literal set (`:27`), checked by the inventory
    (`:58-59`).
  - RegistryPins checks every declaration of each registered module
    against the allowed axioms (`formal_registry_audit.py:1124`).
  - `BizKitDomainSpec.lean:223-300` holds a generic `Impl`, its
    `Reachable`, and `Satisfies` with `Satisfies.reachable` and
    `Satisfies.invariant` (D5 says why F2 does not use it).

**Base suites** [measured]: registry 165 OK (8.8 s), sameness 78 OK
(11.7 s), mutants 36 OK (23.0 s), vectors 13 OK (13.3 s), proof_ci 23 OK.

**Induction route.**

- `formal/link/links.json` holds 16 links [measured]. None names the
  four.
- Induction stops at `dual` (`formal/link/README.md:35-40`;
  `docs/architecture/2026-12-02-module-induction.md:43-45`).
- `formal/link/link.py:165-170` calls `lib.level(o)` from
  `scripts/formal_registry.py`. formal-links CI runs `link.py check
  --fresh` (`formal-links.yml:52`) and `link.py agree` (`:78`).

**CI.**

- **Timeouts** (minutes, formal-coverage.yml): sameness 30 (`:241`),
  vectors 30 (`:288`), conformance 30 (`:328`), mutation 75 (`:396`),
  lean-obligations 25 (`:192`), quint-obligations 60 (`:159`).
  Elsewhere: pilot `formal` 120 (`proof-bank-dispatch-pilot.yml:105`);
  lean shards 45 (`lean-proof-shards.yml:33`). The floor test
  (`scripts/tests/test_formal_registry_audit.py:2292-2306`) holds formal
  ≥ 120 and mutation ≥ 75.
- **Durations** (minutes) [measured: CI runs]:
  - pilot formal 74.9–113.2, with identical Lean;
  - maxima: sameness 17.4, vectors 8.1, conformance 1.7, mutation
    shard 42.5;
  - lean shards 4.3–9.6.
  - The pilot replays each module in 37.4–57.4 s (median per run); the
    floor is about 52–57 s per module on a slow runner.
  - The pilot job was cancelled at 75 min on `main` six times before
    ff214a9 (#540) raised it.
- **Mutation cost** [measured]: lean and Quint mutants about 2–3 min
  each; code mutants 5–18 s.
- **Cost and fan-out** [measured]:
  - One formal push costs 824 runner-minutes, with up to 20 concurrent
    jobs and queue waits up to 184.6 min.
  - All 77 push-triggered workflows filter on `branches: [main]`, so
    pushes to a session branch run no CI.
  - An F2-shaped PR wakes 38 of 94 workflows.
  - On a PR, a change to any HARNESS path
    (`formal_registry_audit.py:753-756`) affects every obligation, so
    each push runs every obligation's mutation shards
    (formal-coverage.yml `:111`, `:117`).
- **Filters.** formal-coverage already covers `apps/*/lib/**`,
  `apps/*/test/formal/**`, `apps/*/test/fixtures/formal/**` and
  `apps/*/mix.exs` (`:26-33`).
- **OTP 26 copy-out.** `portable-eatsbot-compat.yml:34-40` copies out
  fulfillment_core and sales_core (among others) and builds them on
  OTP 26.2.5.21 / Elixir 1.18.4. group_buy_core needs Elixir `~> 1.19`;
  dispatch_core is not in that matrix. This machine has only OTP 27.3.4
  (`/opt/otp/releases`) [measured].

**App wiring** [measured]:

- `test_ignore_filters` is absent from the fulfillment_core, sales_core
  and group_buy_core `mix.exs`; dispatch_core's covers only
  `test/support/` (`apps/dispatch_core/mix.exs:13`).
- `fulfillment-core.yml` and `sales-core.yml` (`:36-44`) list explicit
  files to format.
- dispatch_core (`dispatch-core-formal.yml:52`) and group_buy_core
  format by glob.

**Docs drift** [measured]:

- `formal/README.md:306` says every obligation but one is `modeled`.
- `:361` names a 75-minute formal floor.
- `:411-414` says `reachable`/`depth` have no family yet.
- `:563` says vector links exist for "the two key fences only".

**Pilots.**

- `.vec` sizes [measured]: coop 838,597 B; restaurant 269,400 B.
- Mutant files [measured]: coop has 80 mutants and 1 guard; restaurant
  has 46 mutants and 4 guards.

**Branch churn** [measured, `git log --since=2026-12-07`]: 21 `main`
commits touched `formal/lean/lakefile.toml` and 31 touched
`formal/registry.json`.

**Local machine** (4 cores, 15 GB RAM): cold `lake build` 137 s and
vector replays 44–63 s, heaviest 154 s [measured]; full Lean check 80–100
min sequential, 25–30 min 4-parallel [estimate].

## 3. The first attempt

**What it built.** On 0cd44cfd it built six harness steps (H1–H6),
LM1–LM6 and FC1–FC4. None of it was pushed; all of it was lost in a
container swap. Its harness: H1 deterministic shape reading; H2 codecs
and generators from every vectors module; H3 `quint-reach` and
`reach-cover`; H4 a separate reach link; H5 audit acceptance; H6 the S1
projection rule. The session went through six container restarts
[measured then]. Its scratch runners (a resumable Lean check, an
OTP 26 copy-out) and its residual lists lived outside git and were lost
with it.

**What it learned.**

1. **The projection rule (old H6).** S1 checked only M edges against
   Quint. `edgeRun` takes the successor from M, and `vectorEdges` only
   selects edges, so a mutated `sproj`/`eproj` went unkilled once proofs
   were sorried. All 1,920 M edges passed against Quint, and `inv_phase`
   differed on 0 of 160 states [measured then]. The rule: for each
   committed step (g, σ→σ′, e, verdict):
   - if the step is accepted and `eproj σ e = some a`, then
     `M.step g (sproj σ) a = some τ` with `same true τ (sproj σ′)`;
   - otherwise `same true (sproj σ) (sproj σ′)`.

   A violation prints `FAIL S1: projection: …`. The first attempt
   already noted that a pilot projection mutant might survive, "a
   survivor is recorded with its reason"; D3 says which.
2. **The LM reconciliations (C-1..C-15),** re-checked by the lm_fc
   reader:

   | rows | status on this tree | reason |
   |---|---|---|
   | C-1, C-2 | moot | no test reads the four models [measured: grep of `formal/sameness`] |
   | C-4 | changed | 81 targets |
   | C-5 | moot | the pilot timeout is already 120 |
   | C-7 | holds | `VECTOR_LIBS` |
   | C-8, C-10, C-11 | changed | no `codecs`/`gens` lists and no `GenSpec`/`GenPart` on this tree; H1 adds the lists |
   | C-9 | holds | quote check.sh's S2 coverage as measured |
   | C-12 | holds | formal-links does not match `apps/*/test/formal/**` |
   | C-13 | holds [estimate] | about half the code anchors survive the app suite; 21 of 42 then [measured then] |
   | C-14 | holds | README Phase 4a sentences and counts, plus the stale `:306` |
   | C-15 | holds | the statement is free text, written with the level |
3. **The FC rows:**
   - Failure: the first attempt added a failure action and an
     `everFailed` ghost (17/46 states [measured then]). Its guard is
     not recorded. FC1 follows the code's three phases
     (`fulfillment_core.ex:134-140`): 16/47 [measured, scratch
     candidate]. The old counts are not carried.
   - Statement: reword to "refuse every new event; a resent duplicate is
     answered `:duplicate` and changes nothing".
   - `dupx`: emit it only under the other actor.
   - Cover: a `cover` part over the guarded set under `sproj`, with
     `cancelAsked` in the abstraction; its class count is measured at
     FC4 (the old `.cover "I0" 4 16` was for the old model).
   - Before the conformance block exists, check A9 by hand.
4. **The stub test.** At LM4 the conformance block needs `test`. With a
   stub test that does not replay, A8 warns and `--check-receipts` exits
   1 (DV-43, DV-59). So step 4 committed a red, and step 5 ended it.
5. **Review-loop cost.** Fix rounds per commit:

   | commit | LM1 | LM2 | LM3 | old H6 | LM4 | LM5 | LM6 | old H3 | old H4 | old H5 |
   |---|---|---|---|---|---|---|---|---|---|---|
   | fix rounds | 7 | 3 | 2 | 2 | 2 | 1 | 1 | 2 | 1 | 1 |

   That is 22 rounds over 10 commits; the median is 2 [measured then].
   LM1's seven rounds enumerated pins for one finding family (helper-action
   shapes) instead of closing it with one structural rule.

**What carries over, as design (no code survives):** the step
structure, the projection rule, the generic generator, the model fits
(inline DC/FC helpers, an FC failure action, lift SC's nondet, split
GB's pledge), the FC statement wording, adapters that decide nothing,
whitelist rules over enumerated pins, and per-commit durability
(§11a). Every count above is re-measured at its commit.

## 4. Design decisions

**D1. Route: F1's stack, not induction.**
- *Alternatives:* (a) F1's stack, made generic; (b) induction
  (formal/link): I6 links up to `dual`, with an unverified Elixir α
  straight to Quint; (c) extend formal/link to emit vectors; (d) unify
  both stacks first.
- *Choice:* (a).
- *Reason.* `conformant` needs kernel-checked vectors (`kernel_check`), a
  P twin with `step_proj`, and a replay call that A8 sees; only F1's
  stack provides them. Induction has no P and no kernel certificate. Its
  agreement runs over guarded traces only, and its mutants are
  code-only. It stops at `dual` by design (`formal/link/README.md:35-40`).
  Option (c) would duplicate FormalVectors. Option (d) would block F2 on
  a redesign. One stack for `conformant` is the DRY choice.
- *Reuse:* the Twin proof skeleton (`move_good`/`step_preserves`/
  induction, `Instances` by `rfl`/`decide`) and `BizKit<App><Rule>` names.
- *Not done:* no `links.json` entries, and no `var label` in models. Keep
  `link.py:170`'s `lib.level(o)` signature. Unification is a follow-up
  (OD7).

**D2. Sameness method `reachable`, as the family of the `local` link.**
- *Alternatives:*
  - `local`'s existing family: it needs `lean.locality`, a per-key
    reduction these single-entity machines lack, and Set-only vars.
  - `sampled`: rank 0, and it needs a reason.
  - `depth`: exhaustive only up to a step bound.
  - A separate `reach` link and killer (the first attempt's H4). It
    duplicates the plumbing `main` already reserved
    (`check.sh:9-14`, `:202-203`), and it needs KILLERS, `SAMENESS`,
    `links` and `--only` entries plus a no-op rule for each method.
- *Choice:* method `reachable`, run by the existing `local` link.
  `family()` gets a `reachable)` case that writes `shape.json` with
  `shape.py --method reachable`, then emits
  `formal_vectors quint-reach <ob> <dir> <max_states>`. `quint-reach`
  is `quintLocal` with two changes: the family is the Lean BFS of M
  per mode, failing closed above `max_states`, and there is no
  `quint-sma`. It reuses `readShape`, `compare`, `inits` (E1),
  `shards` and `report`.
- *Runs.* For each reachable σ and each action instance a, emit one
  run, with `assign` the action that sets every state variable to σ:

  ```
  assign(σ).expect(preds σ).then(a).expect(equal σ′ ∧ preds σ′)
  ```

  Where Lean's step is undefined, the run is `…then(a).fail()`. The
  run is `edgeRun`, generalised from the invariant to a predicate
  list. S1 keeps `[invariant]`, so its shards stay byte-identical; the
  reachable family passes `spec.predicates`. `equal` compares every
  var, ghosts included.
- *Components.* Every ghost var of the four models is read by its
  invariant (FC: `unread = []` [measured]). So a reachable codec lists
  every Quint var as a component and no ghost, and `compare` is reused
  unchanged.
- *Kills.* An alphabet or component mismatch prints `FAIL alphabet:`
  or `FAIL components:`, which check.sh reports as `FAIL local: …`. So
  such a mutant is `killed_by: local`. KILLERS, run.py's `SAMENESS`,
  `links` and `--only` are unchanged.
- *Mutants of other methods.* run.py runs every link of an
  `equivalent`/`model_gap` mutant's kind (`run.py:346-352`). On a
  `reachable` row the `local` link runs the reachable family; on the
  pilots' `local` rows nothing changes; `sampled` stays a no-op and
  `depth` a tool error.
- *Why it is exhaustive at the instance.* Both sides are deterministic
  per instance, the alphabets are equal, and the init sets are equal
  (E1). By induction, the reachable sets and transitions are equal.
- *Trusted:* shape.py's reachable reading (D7), and the alphabet
  comparison.
- *Rank:* the same as `local` (`formal_registry.py:33`), the pilots'
  rank.
- *Not done:* `depth` stays refused (OD2).

**D3. The projection rule in S1 (H2).**
- *Alternatives:* keep S1 edge-only (projection mutants survive, §3.1);
  rely on `step_proj` (proofs are sorried under run.py); a separate link
  (duplicates S1's walk).
- *Choice:* make S1 check that committed P steps commute with M (§3.1).
- *Where it kills.* The rule refutes a projection mutant only if P's
  step does not itself go through the mutated function.
  `VectorSpec.trace` recomputes each successor with `spec.step`
  (`BizKitVectors.lean:442-452`).
  - **F2 families.** Each family's P is written code-shaped, without
    `sproj`/`eproj` (a design rule, checked at each X2 review). There
    S1 kills both `sproj` and `eproj` mutants.
  - **Pilots.** P's K and R components go through `kproj`/`rproj`
    (`BizKitKeyFence.lean:862-894`; `kstep_is_step` `:923` holds for
    any `kproj`). A pilot `eproj` mutant changes P and its projection
    together, so the step still commutes. It is a P mutant: the
    committed `.vec` no longer certifies, and the kernel link judges
    it, as the 17 existing pilot kernel mutants already do. So H2
    records pilot `sproj` mutants only (a field projection that drops
    a component), `killed_by: S1`. ProjToy shows that S1 kills an
    `eproj` mutant where P does not go through `eproj`.

**D4. One generic vectors library (H1).**
- *Alternatives:* copy the KeyFence-typed generator and codec helpers
  (`BizKitKeyFenceVectors.lean:325-487`, `:508-563`) per family, or
  make them generic.
- *Choice:* generic, in `BizKitVectors.lean`:
  - The generator (`walk`, `Part`, `histories`, `Link`, `Link.text`)
    becomes generic over `VectorSpec`. Hooks keep the pilots' twin and
    table parts. A `cover` part adds the shortest accepted path to each
    presence class.
  - The literal and token helpers move to `namespace
    BizKitVectors.Codec`. FormalVectorsMain and both pilots use them,
    so no family imports `BizKitKeyFenceVectors`.
  - A field-table codec helper: from (var, printer, parser) rows it
    builds `vars`, `decodeState` and `leanState`. Its value kinds are
    bool, int, atom and set of atoms: SC and GB have Set vars (`used`,
    `usedBefore`, `pledged`, `boundAtActivation` [measured]), so
    scalars alone do not cover them. Each X3 codec is then a table,
    not code.
  - One seeded-walk core for the generator's walk and S1's walk
    (`BizKitKeyFenceVectors.lean:325`, `FormalVectorsMain.lean:314`),
    provided both keep their random draws.
  - `FormalVectorsMain` serves `codecs`/`links` lists, one entry per
    obligation.
- *Acceptance:*
  - both pilot `.vec` files byte-identical;
  - `formal_vectors list` identical;
  - both pilots' S1 shard files byte-identical.

**D5. One refinement lemma, in an existing target.**
- *The lemma:* `BizKitVectors.Refinement.reachable_proj`, generic over
  M's and P's `Reachable`: `init_proj ∧ step_proj ⇒ reachable_proj`,
  where `step_proj` allows a stutter (`sproj σ′ = sproj σ`).
- *Where:* in `BizKitVectors.lean`, a default target that imports only
  `Init`. A new module would be one more default target and replay,
  about 57 s per pilot formal run on a slow runner [measured
  floor]. LM2 adds the lemma. DC, FC, SC and GB instantiate it.
- *Why not `Satisfies`* (`BizKitDomainSpec.lean:252-300`):
  - Its `Impl` and `Domain` share one request type, so it has no
    `eproj`. It also has no stutter for an admitted event with no M
    image, such as LastMile's `:uncertain`.
  - It requires `I.check s r = D.admits (abs s) r`, an equality. Here M
    admits more than the code: refs are abstracted, so P refuses steps
    M allows. Refinement needs only inclusion.
  - Its `Domain.next` is total; M's `step` is guarded and
    `Option`-valued.
- *Pilots.* They relate P to two twins (`kstep_is_step :923`,
  `rstep_is_step :933`). Porting them is OD9, default follow-up.

**D6. Five steps per obligation, not six.**
- *The coupling.* The schema couples the `conformance` block to `test`
  and `mutants`, and run.py's kernel link needs `kernel_check`
  (`run.py:319-320`).
- *Why not split.* Splitting "vectors" from "replay" would leave one of
  two bad intermediates:
  - a stub test: A8 warns and `--check-receipts` exits 1 (§3.4);
  - no block: kernel mutants cannot be judged.
- *Choice:* merge the two. Each family has five steps:

  | step | content | level after |
  |---|---|---|
  | X1 | model fit | `modeled` |
  | X2 | Lean M+P+bridge | `dual` |
  | X3 | codec and sameness | `agreed` |
  | X4 | vectors, Check module, adapter, replay test, conformance block | `agreed` |
  | X5 | code/adapter mutants, `vacuous_conjuncts`, docs | `conformant` |

**D7. Fit the models to a closed grammar (X1 + H3).**
- *Alternatives:* teach shape.py helper actions and in-action nondet, or
  edit the four models.
- *Choice:* edit the models. Inline the helpers at every use, lift
  nondet to `step`, add FC's failure action, and split GB's pledge.
- *H3's reading accepts exactly this:* an action body that is one
  `all {…}` of guard conjuncts plus `x′ = e` for every variable,
  exactly once. Anything else is refused with a named reason. It reuses
  `norm`, `instances` and `normal_form`, and skips the `local`-only
  checks: Set variables, ∀∃ guards and ∀∀ invariants. It counts fence
  conjuncts with `classify`'s own code.
- *A9.* `fence_count` keeps the `local` reading. Each fitted model is
  readable by it, as measured: DC 1, FC 2, SC 3, GB 2. Each X1 pins
  that the audit's `fence_count` and the reachable reading give the
  same N on the committed model.
- *Reason.* A closed whitelist ends a finding family at once (§3.5).

**D8. Vacuous conjuncts: keep `_enforces` VC_T-only.**
- Each entry's enforcer is a code mutant whose verdict changes at a fenced
  step.
- If a conjunct has only ST-killed enforcers, it moves to
  `not_established` and the statement narrows (OD3).

**D9. Per-family conventions.**

| | DC | FC | SC | GB |
|---|---|---|---|---|
| Lean (M, P, bridge) | `BizKitDispatchCoreLastMile` | `BizKitFulfillmentCoreCancellation` | `BizKitSalesCoreConsent` | `BizKitGroupBuyCoreBinding` |
| codec, SamenessSpec, VectorSpec, Link | `…Vectors` | `…Vectors` | `…Vectors` | `…Vectors` |
| vector library | `…Check` | `…Check` | `…Check` | `…Check` |
| surface | `DispatchCore.LastMile.apply/4` | `FulfillmentCore.apply/4` | `SalesCore.Consent.record/3` | `GroupBuyCore.BindingRound.apply/4` |
| test (`apps/<app>/test/formal/`) | `last_mile_vectors_test.exs` | `cancellation_vectors_test.exs` | `consent_vectors_test.exs` | `binding_vectors_test.exs` |
| vectors (`apps/<app>/test/fixtures/formal/`) | `last_mile.vec` | `cancellation.vec` | `consent.vec` | `binding.vec` |

- Mutants live in `formal/mutants/<ob>.json`, run.py's default path
  (`:442`), so X1–X3 can run before the block names it.
- The adapter decides nothing: γ maps a vector event to a call, α
  abstracts the code state to P, ρ maps refusal atoms to verdict
  classes, π reads probes.
- Verdict classes are the code's return atoms. A shared atom is one
  class.
- Tests are untagged, as restaurant_core's is, so app CI runs them too.

**D10. Reader copies.** Each app keeps a byte-equal copy of
`formal/vectors/formal_vectors.ex` (399 lines [measured]), checked by the
audit (`reader_problems`). The copy is not DRY, but the audit keeps the
copies equal. Of the four apps, only fulfillment_core and sales_core
are copied out and built on OTP 26.2.5.21 / Elixir 1.18.4
(`portable-eatsbot-compat.yml:34-40`). Their reader copy and replay
test must compile there; FC4 and SC4 provision that toolchain locally
and run the copy-out (OD13).

**D11. CI: no new jobs.** formal-coverage is driven by the registry plan
(`--plan sameness|vectors|conformance`, `mutants_plan`), so the four
join its matrices as their blocks land (§9).

**D12. No `lib/` edits.** All conformance work is test-side. The proof
bank catalog pins `consent.ex` and `binding_round.ex`. Code mutants are
applied only in run.py's worktrees.

**Harness renumbered on this tree:**

| here | first attempt | why |
|---|---|---|
| H1 generic vectors library and codec helpers | old H2, widened | main has no `codecs`/`gens`, a KeyFence-typed generator, and generic helpers in a KeyFence namespace |
| H2 S1 projection rule | old H6 | before any new codec, so every family uses it from X4 on |
| H3 reachable family of the `local` link | old H1 + H3 + H4 + H5 | one feature on main's existing slot; no new link or killer (D2) |
| H4 CI budgets | (LM2's raise, C-5) | |

## 5. Order of work, PRs and checkpoints

| # | step | PR | risk addressed |
|---|---|---|---|
| 1 | P0 | 1 | durability |
| 2–4 | H1, H2, H3 | 1 | H1 is the largest refactor, guarded by byte-identity on the pilots; H3 is the reachable family on toys |
| 5 | H4 | 1 | the CI budgets |
| — | PR 1 opened, CI green, merged | | a CI verdict on the harness before any family; checkpoint C0 |
| 6–10 | LM1–LM5 | 2 | calibration: the only family with numbers from the first attempt; exercises every harness step once. Checkpoint C1 |
| 11–13 | GB1, SC1, FC1 | 2 | model fits front-loaded: GB has the largest unknowns (lapse, deadlocks); SC's nondet and time domain next. Checkpoint C2 |
| 14–17 | GB2–GB5 | 2 | checkpoint C3 |
| 18–21 | SC2–SC5 | 2 | checkpoint C4 |
| 22–25 | FC2–FC5 | 2 | FC last: best understood after LM |
| 26 | Z1 | 2 | close-out; PR 2 opened |

- **PR 2's branch.** After PR 1 merges, the session branch holds merged
  history only. It is reset to `main`, the one case where
  force-with-lease is allowed (§11a).
- **Checkpoints.** At C0–C4 the tree is green and every obligation on
  it stands at its stated level. The implementing session reports
  passes and hours spent against §10. The owner can stop there; PR 2
  then carries the families done so far, with Z1.
- **Blockers.** A blocker in any X1 is raised before the deeper steps of
  its family start (OD5, OD6).

## 6. Commits

**Command aliases.** `T` is a scratch directory outside the repository,
keyed by the commit's short sha. It does not survive a container swap
(§11a). Run `. /etc/profile.d/bizkit-formal.sh` first.

| alias | command |
|---|---|
| U | `python3 -I -m unittest discover -s scripts/tests -p 'test_formal_registry*.py'` |
| TOOLS | `python3 -I -m unittest discover -s formal/{sameness,mutants,vectors}` (each), `python3 -I formal/lean/proof_ci.py plan` and its tests |
| AUD | `python3 -I scripts/formal_registry_audit.py --base-ref origin/main` |
| PIN | AUD `--emit-pins $T/RegistryPins.lean`, then `cd formal/lean && lake build && lake env lean -DwarningAsError=true $T/RegistryPins.lean` (also checks each registered module's axioms) |
| SAME ob | `bash formal/sameness/check.sh <ob>` |
| VEC ob | `bash formal/vectors/check.sh --self-test`; `bash formal/vectors/check.sh --replay <ob>` (regenerates twice and `cmp`s against the committed `.vec`, `:62`, `:66`) |
| CONF ob | `(cd apps/<app> && BIZKIT_FORMAL=1 BIZKIT_FORMAL_RECEIPTS=$T/r mix test <test> --warnings-as-errors)`, then AUD `--check-receipts $T/r --head $(git rev-parse HEAD) --obligations <ob>` |
| MUT ob k | `python3 -I formal/mutants/run.py --obligations <ob> --kinds <k> --out $T/mut-<ob>-<k>.json` |
| LEANΔ | `cd formal/lean && lake build`, then `lake env leanchecker --fresh <M>` for each module the commit changes and each default target or vector library that imports one |
| LEAN | `python3 -I formal/lean/proof_ci.py local --output $T/lean`: the full check, once per PR head (§11b) |
| LINK | `python3 -I -m unittest discover -s formal/link && python3 -I formal/link/link.py check` (`--fresh` at Z1) |
| FMT app | the app workflow's own format and `mix test` commands |
| OTP26 app | provision OTP 26.2.5.21 / Elixir 1.18.4 with a re-creatable setup script (as the scratch `setup_toolchain.sh` does for 27), then the copy-out steps of `portable-eatsbot-compat.yml:34-60` for `app` |

**Every commit also:**
- runs U, AUD, PIN and LINK (link.py calls the registry library);
- states its tests' result on the parent;
- re-runs each recorded mutant whose target file it touches. A commit
  that changes a link's code also re-runs the recorded mutants judged
  by that link; the commit lists them and their budget;
- leaves the tree clean.

Every self-mutant listed below is applied by hand, judged by the named
test, and listed in the message. Tool self-mutants are not registry
mutants. Each "Budget" line below is verification time only; §10 adds
implementation and fix rounds.

### P0. Plan F2: four obligations to conformant on F1's stack

- **Implementation:** this file, as `docs/architecture/2026-12-30-formal-layer-f2.md`.
- **Tests first:** none (documentation only).
- **Verification:** markdown links resolve, and every `path:line` cited
  exists at the parent.
- **Evidence:** base sha and the measured facts of §2.
- **Review tier:** light (§11d).
- **Budget:** about 0.1 h [estimate]; no CI (§9).

### H1. Generate vectors for any VectorSpec from one library

- **Tests first:**
  - `BizKitVectorsSelfTest` gains `ToySpec`, a two-state `VectorSpec`
    with a field-table codec.
  - `#guard`s check its generated text through the generic
    `Part`/`Link`/`Link.text` and the `cover` part, and its codec's
    round trip on every state.
  - The parent fails to build: the names are unknown.
- **Implementation:**
  - Move `walk`, `Part`, `histories`, `Link` and `Link.text` from
    `BizKitKeyFenceVectors.lean:325-487` into `BizKitVectors.lean`,
    parameterized by `spec : VectorSpec`. Hooks keep the pilots' twin and
    table parts. Add a `cover` part: the shortest accepted path to each
    named presence class; it fails closed on a count mismatch.
  - Move the helpers at `BizKitKeyFenceVectors.lean:508-563` (`str`,
    `bool`, `tuple`, `record`, `set`, `lean`, `leanList`, `sameList`,
    `fields`, `exactly`, `pick`, `boolOf`, `pairOf`) into `namespace
    BizKitVectors.Codec`. FormalVectorsMain's generic code (`:181`,
    `:210`, `:414`, `:417`, `:449`, `:501`) and both pilots use
    them. Pilot-specific codec parts stay in `BizKitKeyFence.Codec`.
  - Add the field-table codec helper (D4).
  - Give the generator and S1 one seeded-walk core (D4). If either
    walk's draws would change, keep two walks and say why under
    Deviations.
  - `FormalVectorsMain.lean` gains `codecs`/`links` lists, which replace
    the hard-wired `codec` (`:509-513`) and `gen` (`:515-520`). The
    pilots' `coop`/`restaurant` become list entries.
- **Mutants.** Self-mutants, with their killers:
  - drop `cover`'s fail-closed check: the ToySpec `#guard`;
  - reverse the walk order: `.vec` byte-equality;
  - drop one pilot from `links`: `formal_vectors list` equality;
  - a field-table parser that accepts an unknown token: the ToySpec
    round-trip `#guard`.
- **Verification:**
  - `lake exe formal_vectors gen <ob>`, `cmp` against both pilot `.vec`
    files;
  - `formal_vectors list` equals the parent's output;
  - both pilots' S1 shard files equal the parent's;
  - VEC and SAME for both pilots, TOOLS, LEANΔ;
  - link inputs changed: re-run the 43 pilot lean and quint mutants
    (local 21, S2 1, S3 4, kernel 17 [measured count]).
- **Evidence:**
  - byte-identical pilots (838,597 B and 269,400 B);
  - list and S1 shard diffs empty;
  - kernel-check times against the parent's;
  - the 43 mutant outcomes, unchanged.
- **Budget:** 1–1.5 h, plus 1.5–2 h for the mutant re-run (about 2–3 min
  per mutant [measured on CI]) [estimate]. No new CI job; Lean targets
  unchanged.

### H2. Make S1 check that committed steps commute with the projection

- **Tests first:**
  - `ProjToy` in `BizKitVectorsSelfTest`: a `VectorSpec` whose P does
    not go through the projection, with a correct `Projection`, one with
    a wrong `sproj`, and one with a wrong `eproj`. `#guard`s on the rule
    expect no failure, a `projection:` failure and a `projection:`
    failure. The parent fails to build: the rule is unknown.
  - A `formal/sameness/test_check.py` test: a fake `quint-edges` that
    prints `FAIL projection: …` with exit 1 makes check.sh print
    `FAIL S1: projection: …` and exit 1. On the parent this is a
    regression pin (check.sh passes FAIL lines through already), and
    the message says so.
  - Each pilot mutant file gains one `sproj` mutant: a field projection
    that drops one component, `killed_by: S1`. On the parent both
    survive, and run.py reports the mismatch.
- **Implementation:**
  - `SamenessSpec` (`BizKitVectors.lean:462`) gains an optional
    `Projection`: the `VectorSpec`, `sproj`, `eproj`, and `vectorSteps`
    (which replaces `vectorEdges`).
  - `FormalVectorsMain.edges` (`:335-343`) applies the §3.1 rule to each
    committed step, then emits the M edges it implies.
  - The pilots supply `sproj` (`σ.k`, `σ.r`) and `eproj`
    (`kproj`/`rproj`) from `BizKitKeyFence`.
  - Update `check.sh`'s header, `:15-18`.
- **Mutants:**
  - Recorded: the 2 pilot `sproj` mutants. No pilot `eproj` mutant (D3).
  - Self-mutants, each killed by a ProjToy `#guard`:
    - skip rejected steps;
    - compare σ′ with σ;
    - accept on `eproj = none` without checking stutter.
- **Verification:**
  - SAME for both pilots, unchanged apart from the new check.
  - MUT, kinds `lean`, for both pilots: the 2 new mutants. No recorded
    pilot mutant is judged by S1 [measured], so no other re-run.
  - TOOLS, LEANΔ.
- **Evidence:**
  - committed steps checked per pilot;
  - pilot S1 times against the parent's;
  - the 2 `sproj` mutants killed by S1; ProjToy's `sproj` and `eproj`
    cases refuted.
- **Budget:** about 1 h [estimate]; S1 time per pilot within +10%
  [estimate].

### H3. Implement the reachable family of the local sameness link

- **Tests first:**
  - `formal/sameness/test_shape.py`:
    - a deterministic fixture read with `--method reachable` gives the
      `Shape` JSON per mode (vars, unread, alphabet, `clean`) and fence
      counts per action;
    - one fixture per refusal: helper action, in-action `nondet`,
      assignment under `or`/`if`, a variable assigned twice or not at
      all, a non-`all` body;
    - on every fixture the reachable reading's fence count equals
      `classify`'s;
    - the parent rejects `--method` (argparse exit 2).
  - `formal/sameness/test_check.py`, edited at `:341-352`:
    - a `reachable` row runs `shape.py --method reachable` and
      `formal_vectors quint-reach <ob> <dir> <max_states>`, and no
      `quint-sma`;
    - a refusing `quint-reach` prints `FAIL local: …`;
    - shape.py exit 1 prints `FAIL local-shape: …`;
    - `depth` stays a tool error;
    - `--only S1`, `S2` and `S3` on a `reachable` row behave as on a
      `local` row, and `local` on a `sampled` row stays a no-op.

    On the parent the `reachable` case fails: it is a tool error. The
    S1–S3 and `sampled` cases pass there and are regression pins.
  - `formal/mutants/test_run.py`: an `equivalent` quint mutant of a
    `reachable` row runs the links S1, S2, S3 and `local`, as one of a
    `local` row does. This is a regression pin: run.py never reads the
    method [measured: no `method` key in `run.py`].
  - Lean: a pure `reachRuns` in `BizKitVectors.lean`, generic over
    `SamenessSpec`, with `#guard`s on an inline ReachToy (built with
    H1's field table):
    - BFS state counts per mode;
    - `.fail()` exactly where Lean refuses;
    - every run expects every predicate;
    - fail-closed at `max_states` − 1.

    The parent fails to build.
  - `scripts/tests/test_formal_registry_audit.py`:
    - `:196-197` and `:1146-1157` now name `depth` alone. On the parent
      they fail on wording only, since the refusal message changes.
    - `:1159-1172` (`test_every_other_method_is_accepted`) is edited:
      `reachable` joins the accepted set. On the parent it fails
      because the audit refuses `reachable`. This is the behavioural
      red.
    - A regression pin: the `--plan sameness` row of a `reachable`
      obligation carries `max_states`. It passes on the parent
      (`formal_registry.py:431`), and the message says so.
- **Implementation:**
  - `shape.py --method local|reachable` (default `local`, whose output
    is unchanged): the reachable reading of D7.
  - `formal_vectors quint-reach <ob> <dir> <max_states>` (D2). It
    prints the states and instances per mode on stderr.
  - `check.sh` `family()`: the `reachable)` case (D2); `depth` keeps
    the tool error. Header `:9-14`.
  - `formal_registry.py`: `UNIMPLEMENTED_METHODS = {"depth"}` (`:35`)
    and its comment (`:34`). The audit's message at `:604` names
    `depth`'s missing family.
  - `formal/README.md:411-414`.
- **Mutants.** Self-mutants, with their killers:
  - the `reachable` case runs `quint-local`: the test_check dispatch
    test;
  - the BFS skips the last frontier state; a run drops one predicate;
    `.fail()` becomes `.expect(true)`; an off-by-one at `max_states`:
    the ReachToy `#guard`s;
  - `reachable` still in `UNIMPLEMENTED_METHODS`: the edited audit test;
  - each shape refusal dropped, and instance dedup removed: their
    fixture tests.
- **Verification:**
  - U, TOOLS, AUD (still 0 problems), PIN, LINK, LEANΔ.
  - SAME for both pilots: their `local` shard files are byte-identical
    to the parent's.
  - Link inputs changed: re-run the 21 pilot mutants killed by `local`
    [measured count].
  - End to end, by hand, in a scratch worktree (test_check.py is
    fake-only by design, `:1-18`):
    - a scratch codec entry for ReachToy;
    - its `quint-reach` shards pass against a Quint twin;
    - they fail against twins with a dropped guard, a wrong update, a
      missing init and an extra instance.

    LM3 is the first committed real run.
- **Evidence:** the tests-first results; pilot SAME times; the ReachToy
  counts; the end-to-end outcomes; the 21 mutant outcomes, unchanged.
- **Budget:** 1.5–2 h, plus 0.75–1.1 h for the mutant re-run [estimate].

### H4. Give CI time for four more obligations' formal checks

- **Tests first.** The floor test
  (`test_formal_registry_audit.py:2292-2306`) holds pilot formal ≥ 150,
  sameness ≥ 45 and mutation ≥ 75. It fails on the parent: 120 < 150 and
  30 < 45.
- **Implementation:**
  - `proof-bank-dispatch-pilot.yml:105`: 120 → 150.
  - `formal-coverage.yml:241`: 30 → 45.
  - `formal/README.md:360-362` names both floors.
- **Mutants.** Each timeout lowered by one minute; killed by the floor
  test.
- **Verification:** U, `tools/ci_workflow_inventory.py`, and the
  workflow lint the repo uses.
- **Evidence:**
  - measured maxima 113.2/120 and 17.4/30;
  - projections of about 117–121 and 21–26 [estimate] (§9).
- **Review tier:** light (§11d).
- **Budget:** about 0.2 h. CI timeouts change only.

### Family template (X ∈ {LM, GB, SC, FC})

**X1, model fit.**
- **Tests first.** A `test_shape.py` test reads the committed model with
  `--method reachable` and expects N fences and its instance count. It
  also asserts that the audit's `fence_count` on the committed model is
  N, which pins A9 under the `local` reading (D7). On the parent,
  shape.py exits 1 (the helper or nondet named) or gives the old count,
  and `fence_count` is None or the old count.
- **Implementation:** edit the `.qnt` (the per-family table below) and
  rewrite its header. Then write `formal/mutants/<ob>.json` with:
  - `guards`;
  - N1 per fence conjunct, expected killer `quint_verify`;
  - update mutants, killer `quint_verify`;
  - N2 per invariant conjunct, killer `quint_control`. An N2 whose
    conjunct is never false on control states is recorded `equivalent`
    or `model_gap`, with a reason that quotes a `not_established` item.
- **Verification:**
  - `bash formal/check_coverage.sh`, plus the obligation's `quint verify`;
  - MUT ob `quint,conjunct`;
  - A9 by hand: call `guard_problems` and `mutant_problems`
    (`formal_registry_audit.py:557-585`) on the file, since the audit
    reads a mutant file only once a conformance block names it;
  - AUD.
- **Evidence:**
  - reach sets guarded/control, before and after;
  - fence count;
  - the N2 table (false-on counts, and only-false counts);
  - verify time.

**X2, Lean M, P and bridge (level `dual`).**
- **Tests first:**
  - Registry `lean` block, with statements pinned. PIN fails on the
    parent: the names are unknown.
  - Lean `example`s (by `decide`) pin `M.step` and `P.step` on concrete
    transitions, and refusals for each fenced cause.
- **Implementation:** `BizKit<Fam>.lean`:
  - `M`, with `Reachable` and `reachable_obligation`. M holds every
    Quint var (D2).
  - `P`, the code-shaped twin, with verdict classes equal to the code's
    atoms. P's step does not go through `sproj`/`eproj` (D3).
  - `sproj`/`eproj`, `init_proj` and `step_proj`, instantiating D5;
  - the bridge;
  - `Instances` (witness and control by `decide`).

  Also: `lakefile.toml` (one default target and `lean_lib`), registry
  `level: dual`, README levels. LM2 also adds D5's lemma to
  `BizKitVectors.lean`.
- **Mutants:** applied by hand to M and P. The killer is `lake build`: a
  proof or example fails. X3 and X4 record them, once links exist.
- **Verification:** PIN, LEANΔ, `proof_ci.py plan`, and the inventory
  (`proof_ci.py:58-59`).
- **Evidence:**
  - theorem names and their axioms;
  - proof sizes;
  - build time;
  - shard count.

**X3, codec and sameness (level `agreed`).**
- **Tests first:**
  - A `sameness` block: method `reachable`, `max_states` = 2 × the
    measured control count, rounded up to a power of two.
  - SAME on a deliberately wrong codec gives `FAIL local: …` and exit 1:
    write the codec, flip one `step` case, run SAME, restore. (SAME on
    the parent, which has no sameness block, is a tool error, exit 2,
    and is not counted as a red.)
  - Codec `#guard`s: encode/decode round-trips on every reachable state.
- **Implementation:** `BizKit<Fam>Vectors.lean` holds the codec (an H1
  field table) and the `SamenessSpec` (no `Projection` yet); one
  default target. Append one entry to `FormalVectorsMain`'s `codecs`.
  Add `quotes`, `itf` and the certificates S3 needs.
- **Mutants**, recorded with their killers:
  - M mutants: local;
  - codec mutants: S1 or S2;
  - an alphabet mutant (one Quint action instance added or renamed):
    local (`FAIL local: alphabet: …`);
  - certificate mutants: S3.

  Re-judge the X1 Quint mutants: a mutant `quint_verify` cannot tell
  apart may now be killed by local.
- **Verification:** SAME ob, MUT ob `lean,quint,conjunct`, PIN.
- **Evidence:**
  - the reachable family: states and instances per mode, and runs;
  - S2 coverage, as `check.sh` reads it (C-9);
  - the SAME time.

**X4, vectors and replay (level stays `agreed`).**
- **Tests first:**
  - The replay test calls `FormalVectors.replay(<vec>, <adapter>)`. On
    the parent there is no `.vec` and no adapter.
  - While writing it, an adapter whose ρ lacks one atom must fail. This
    shows ρ is checked.
- **Implementation:**
  - **Lean:**
    - `VectorSpec` for P, plus a `Link` (histories + `cover`).
    - The `Projection` in `SamenessSpec`, so S1 checks committed steps.
    - `BizKit<Fam>Check.lean`, with `vector_parts%` and
      `checkAll_of_parts`, and its theorem `<ob>_vectors_hold`.
    - `VECTOR_LIBS` (`proof_ci.py:27`), the `BizKitConformance` import,
      a `lean_lib` (not a default target), and a `links` entry.
  - **Generated:** `.vec`.
  - **Elixir:** adapter, test, reader copy, and the app's
    `test_ignore_filters` and format list.
  - **Registry:** the `conformance` block. Its `min` comes from the
    generated counts, rounded down to two significant figures, and its
    `verdict_classes` are every class reached.
- **Mutants:**
  - Recorded, with their killers:
    - P mutants: kernel;
    - `sproj`/`eproj` mutants: S1 (projection), since P does not go
      through them (D3).
  - Generator self-mutants (drop the `cover` part, drop one history
    part): tool self-mutants, killed by VEC's freshness `cmp`
    (`formal/vectors/check.sh:66`), listed in the commit's Evidence.
    They are not registry mutants: `killed_by` must be in KILLERS
    (`formal_registry.py:39`, `:260`), which has no freshness link, and
    the audit's `min` check and the kernel link read the committed
    `.vec`, which a generator mutant does not change.
- **Verification:**
  - `gen` + `cmp`, VEC ob, SAME ob (S1 now over committed steps);
  - CONF ob;
  - OTP26 app, at FC4 and SC4 only (D10);
  - FMT app, LEANΔ, MUT ob `lean`.
- **Evidence:**
  - vectors and steps;
  - `.vec` bytes;
  - kernel seconds;
  - committed steps checked by S1;
  - receipts against `min`;
  - replay time;
  - the generator self-mutants and their `cmp` failures.

**X5, mutants and level (`conformant`).**
- **Tests first.** The audit level test names the obligation
  `conformant`. It fails on the parent, where the computed level is
  `agreed`.
- **Implementation:**
  - Code mutants on the surface: at least one per guard index, plus every
    anchor that survives the app suite.
  - Adapter mutants: at least 3 (γ, α, ρ, π).
  - `vacuous_conjuncts`, with VC_T enforcers (D8).
  - The registry `statement` and `not_established` (§7, §8).
  - README Phase 4a table (`:566-571`).
- **Verification:**
  - MUT ob `code,adapter`, then MUT ob for every other kind once;
  - the app suite on each code mutant, to list the survivors;
  - AUD, PIN, LINK.
- **Evidence:**
  - mutants per kind, killed / equivalent / model_gap;
  - suite survivors killed by the link;
  - the time per mutation shard.

**Per-family specifics:**

| | LM (`dispatch_core.last_mile`) | GB (`group_buy_core.binding`) | SC (`sales_core.consent`) | FC (`fulfillment_core.cancellation`) |
|---|---|---|---|---|
| X1 title | Inline move in the last-mile model for the reachable reading | Split the binding pledge and bound the activations ghost | Lift consent nondet to the step and model time zero | Model fulfillment failure and inline goTo in the model |
| X1 change | Inline `move` (`:23`) at all three uses: `ready` (`:27`), `confirmCancel` (`:37`) and `stutter` (`:39`). Fences 1; sets 9/10 [measured] | Split `pledge(b)` (`:33`) into `pledgeCross(b)` (crossing; fence `not(GUARDED) or not(activated)`) and `pledgeJoin(b)` (`activated` or below threshold). `activations` saturates at 2, so control is finite. Merge the two activation conjuncts into `activations == (activated ? 1 : 0)`. Fences 2; sets 10/60 [measured, scratch candidate] | Lift both `nondet` into `step`: `grant(t, e)`, `withdraw(t)`. Split grant's guard into `t > at` and `e ∉ used`, and the invariant into its two conjuncts. Time domain: `T = 0.to(2)` with `NONE = -1` for "none", so the code's `at_ms` 0 is modelled; `sproj` maps code times 0..2 to themselves. Fences 3; sets 32/160 [measured, scratch candidate]. T = 0..3 would give 61/277 and `max_states` 1024 [measured]; not chosen | Inline `goTo` (`:21`) at all three uses: `accept` (`:24`), `reject` (`:25`) and `stutter` (`:39`). Add `failTransport` (Quint reserves `fail`), guarded by `allowed(Set("accepted", "in_transit", "cancel_requested"))`, the code's phases (`fulfillment_core.ex:134-140`). It does not read `started`: the code's guard is the transport ref (`:136`), set by `:accept`, while `started` stands for `transport_started`, set only by `:in_transit` (`:122`). With `started` in the guard, the code step accepted→failed would have no M image. The ref stays abstracted, as for accept, reject and transit (OD11). Add an `everFailed` ghost and the conjunct `everFailed implies phase == "failed"`. Fences 2 (`cancel`'s; `failTransport` is unfenced); sets 16/47 [measured, scratch candidate] |
| X1 N2 notes | 4 conjuncts [measured]; equivalence per conjunct measured at LM1 | Activation conjunct false 32, only-false 7; `bound ⊆ pledged` 43/18; `|bound| ≥ 2` 0: a vacuous candidate (X5); stock/money 0: `model_gap` (item 2) [measured, scratch candidate] | C1 72/36, C2 54/18 [measured]; the withdraw-fence N1 is `equivalent` under verify and re-judged with local at SC3 | `everDelivered` 12/7, `everFailed` 17/12 (min depth 3, within `max_steps` 6); `cancelled ⇒ confirmed` false on 0 of 47: a vacuous candidate [measured, scratch candidate] |
| X2 title | Prove last-mile M and P in Lean with the refinement lemma | Prove binding-round M and P in Lean and bridge P | Prove consent M and P in Lean and bridge P | Prove fulfillment cancellation M and P in Lean with the bridge |
| X2 P notes | Adds D5's lemma to `BizKitVectors`. `exception` projects to `in_transit`; `held?` abstracted | P fixes `now` before every expiry (OD5). `snapshot/2` is a read, outside P | One key; the shared atom is one class | `dupx` only under the other actor; γ₀ unwraps `{:ok, s}`; P keeps the transport ref, so `:failed` without a ref is a refusal |
| X3 title | Certify last-mile Lean against Quint at reachable sameness | Certify binding-round Lean against Quint at reachable sameness | Certify consent Lean against Quint at reachable sameness | Certify fulfillment Lean against Quint at reachable sameness |
| X3 family runs | (9 + 10) × 6 = 114 | (10 + 60) × 9 = 630 | (32 + 160) × 10 = 1,920 | (16 + 47) × 8 = 504 |
| X4 title | Replay kernel-checked last-mile vectors through LastMile | Replay kernel-checked binding vectors through BindingRound | Replay kernel-checked consent vectors through Consent | Replay kernel-checked cancellation vectors through FulfillmentCore |
| X4 app wiring | `apps/dispatch_core/mix.exs:13` gains the reader copy; formats by glob | `test_ignore_filters` added; globs | `test_ignore_filters` added; `sales-core.yml:36-44` gains 2 files; OTP26; the replay test runs by name (the `consent_wire_test.exs:14` warning is local-only) | `test_ignore_filters` added; `fulfillment-core.yml` list gains 2 files; OTP26; the `cover` class count measured as built |
| X5 title | Raise dispatch_core.last_mile to conformant with its mutants | Raise group_buy_core.binding to conformant with its mutants | Raise sales_core.consent to conformant with its mutants | Raise fulfillment_core.cancellation to conformant with its mutants |
| X5 notes | About half the anchors survive the suite [estimate; 21/42 then]; `ready` unpinned (`dispatch_core_test.exs:132`). LM5 rewrites README `:306-307` and `:563` to defer to the audit's level list, so later families add only a Phase 4a row | `|bound| ≥ 2` enforced by a lowered-threshold code mutant (VC_T); items 2 and 3 kept | Item 2 narrows to tenant-wide receipts (OD6) | Statement reworded (§3.3); `confirmed` enforced by a non-dispatch-confirm code mutant (VC_T) |

Every title above is 72 characters or fewer. The family-run counts are
reachable states × action instances, guarded plus control, all within
`max_family_runs` 24,000 (`formal/registry.json:10`; the library
default is 12,000, `scripts/formal_registry.py:27`).

**Verification time per family** [estimate]: X1 20–40 min, X2 30–60 min,
X3 20–40 min, X4 60–120 min, X5 60–120 min of mutation runs. §10 adds
implementation time.

Each family adds 2 Lean default targets, 1 vector library and 3 mutation
shards.

### Z1. Record F2's outcome and residuals in the plan and README

- **Tests first:** none. This step changes only docs, plus the
  floor-test docstring if CI durations moved.
- **Implementation:**
  - Append to this document: the measured end figures, the residual
    findings collected from every commit's `Residuals:` section, and the
    deviations with reasons.
  - Reconcile the README Phase 4a counts.
- **Verification:** the head checks:
  - U, TOOLS, AUD, PIN, LEAN, and LINK with `check --fresh`;
  - SAME, VEC and CONF for all six vector obligations;
  - the four app suites, and OTP26 for fulfillment_core and sales_core;
  - mutants only where a target or link input changed since its X5
    (expected none). PR 2's mutation job is the reading of record for
    the full run.py.
- **Evidence:** a table of every figure §7–§9 predicted, against its
  measured value.
- **Review tier:** light (§11d).
- **Budget:** 3–4 h [estimate].

## 7. Registry entries at the end state

**`dispatch_core.last_mile`.** The quint block is unchanged; names are
fixed at LM2; values marked † are measured at their commit.

```json
"level": "conformant", "model_fit": "abstracted",
"lean": {
  "modules": ["BizKitVectors", "BizKitDispatchCoreLastMile",
              "BizKitDispatchCoreLastMileVectors"],
  "model_theorem": {"name": "BizKitDispatchCoreLastMile.M.reachable_obligation",
                    "statement": "…"},
  "bridge_theorem": {"name": "BizKitDispatchCoreLastMile.P.reachable_last_mile",
                     "statement": "…"},
  "also": ["BizKitDispatchCoreLastMile.P.step_proj",
           "BizKitDispatchCoreLastMile.P.reachable_proj"],
  "witnesses": {"obligationWitness": "BizKitDispatchCoreLastMile.Instances.witness_reachable"},
  "control": "BizKitDispatchCoreLastMile.Instances.control_violates"},
"sameness": {"method": "reachable", "instance": "I0", "model": "M",
  "max_states": 32,
  "quotes": [{"lean": "BizKitDispatchCoreLastMile.M.step", "quint": "ready"},
             {"lean": "BizKitDispatchCoreLastMile.M.Obligation", "quint": "obligation"},
             {"lean": "BizKitDispatchCoreLastMile.M.Witness", "quint": "obligationWitness"}],
  "edges": {"max": 3000},
  "itf": {"seed": 1, "traces": 1000, "steps": 25, "control_traces": 100},
  "predicates": ["obligation", "obligationWitness"],
  "certificates": ["witnesses", "control"]},
"conformance": {"kind": "vectors", "boundary": false,
  "surface": ["DispatchCore.LastMile.apply/4"],
  "test": "apps/dispatch_core/test/formal/last_mile_vectors_test.exs",
  "vectors": "apps/dispatch_core/test/fixtures/formal/last_mile.vec",
  "generator": ["formal_vectors", "gen", "dispatch_core.last_mile"],
  "kernel_check": {"module": "BizKitDispatchCoreLastMileCheck",
    "theorem": "BizKitDispatchCoreLastMile.Conformance.last_mile_vectors_hold"},
  "instances": ["I0"], "ghosts": ["pickedUp", "delivered"],
  "min": {"vectors": "†", "steps": "†", "probe_states": "†",
          "verdict_classes": ["†every class reached"]},
  "mutants": "formal/mutants/dispatch_core.last_mile.json"},
"vacuous_conjuncts": [{"model": "quint", "conjunct": "†",
                       "mutant": "† its N2 id",
                       "enforced_by": "† a code mutant killed by VC_T"}],
"not_established": ["see §8"]
```

- `quotes` lists one `{lean, quint}` record per quoted action, the
  invariant and each witness (as restaurant_core's does).
- `max_states` for DC is 2 × 10 [measured], rounded up to a power of
  two.
- `ghosts` lists the model variables the code does not hold (DC and SC
  mark them `// ghost` in the model, `dispatch_core.qnt:16-17`,
  `sales_core.qnt:16-17`); each X4 fixes the list.

**The other three** differ only as follows:

| | FC | SC | GB |
|---|---|---|---|
| modules | `BizKitVectors`, `BizKitFulfillmentCoreCancellation(+Vectors)` | `BizKitVectors`, `BizKitSalesCoreConsent(+Vectors)` | `BizKitVectors`, `BizKitGroupBuyCoreBinding(+Vectors)` |
| `max_states` | 128 (2 × 47) | 512 (2 × 160) | 128 (2 × 60) |
| surface | `FulfillmentCore.apply/4` | `SalesCore.Consent.record/3` | `GroupBuyCore.BindingRound.apply/4` |
| ghosts | `confirmed`, `everDelivered`, `cancelAsked`, `everFailed` | `withdrawnAt`, `usedBefore` | `activations`, `boundAtActivation`, `stockMoved`, `moneyMoved` |
| `vacuous_conjuncts` | `{"model": "quint", "conjunct": "phase == \"cancelled\" implies confirmed", …}` → VC_T enforcer | † from the SC1 table (none expected: both conjuncts are N2-live) | `{"model": "quint", "conjunct": "activated implies boundAtActivation.size() >= THRESHOLD", …}` → lowered-threshold enforcer |
| statement | reworded (§3.3) | unchanged | unchanged |

The `max_states` counts are [measured, scratch candidate]; each X1
re-measures them on the committed model.

None changes a pinned Lean statement after its X2. If one has to
change, the entry carries `restated` with `from_sha256` and a reason
(ratchet R8, `formal_registry_audit.py:1007-1019`).

## 8. What stays not established

**For all four:**

- refinement for histories outside the committed vectors, and for
  constants beyond the listed instances;
- Lean ≡ Quint beyond the instance (`reachable` is exhaustive there,
  relative to shape.py's reading and the alphabet check);
- concurrency, persistence and the host;
- the BEAM, the Elixir compiler and the reader, which are trusted.

**Per obligation:**

| | item |
|---|---|
| DC | `exception` is read as `in_transit` and `held?` is not modelled. Refs are not authenticated evidence. LastMile has no operational writer. |
| FC | M abstracts the transport and proof refs: `accept`, `reject`, `transit` and `failTransport` do not read them. P keeps them, so their checks are judged on the vectors only. Actor authentication belongs to the host. (The "no model action reaches failed" item is removed by FC1.) |
| SC | Evidence receipts are tenant-wide while the model has one key (OD6). Times beyond 0..2. The `at_ms` 0 half of item 2 is removed by SC1. |
| GB | Item 2 is kept: stock and money move outside this module. Item 3 is sharpened: the vectors fix `now` before every pledge expiry; a lapse inside a pledge step has no single-step M image (OD5). |

## 9. CI changes

**Jobs.** No new jobs (D11).

| CI component | change | projected time |
|---|---|---|
| lean-proof-shards | 81 → 89 targets: 21 → 23 shards [estimate: ⌈89/4⌉] | each ≤ ~10 min [estimate; max 9.6 measured] |
| pilot `formal` | timeout 150 (H4) | 117–121 min on a slow runner [estimate: 113.2 + 8 × 57.4 s] |
| formal-coverage `sameness` | timeout 45 (H4); +4 obligations, +3,168 family runs (§6 table) | 21–26 min [estimate] |
| formal-coverage `vectors` | +4 rows | 13–17 min [estimate] |
| formal-coverage `conformance` | +4 rows | 3–5 min [estimate] |
| formal-coverage `mutation` | +12 shards: 3 toolchain groups (`mutant_groups`) × 4 | each ≤ 50 of 75 min [estimate] |
| formal-coverage `quint-obligations` | 4 models edited | within 60 min [estimate] |
| fulfillment-core.yml, sales-core.yml | format lists | unchanged times |

**Filters.** No change. formal-coverage already covers the F1 layout
(`:26-33`). formal-links does not match `apps/*/test/formal/**` (C-12).

**When CI runs.** Session-branch pushes run nothing. PR 1 gives the
harness its CI run; PR 2 gives the families theirs (OD4, OD10).

**PR runs** [estimate]:
- about 17–18 runner-hours and 3–5 h of wall time per push;
- PR 1: 1–2 pushes; PR 2: at most 3 pushes;
- about 35–90 runner-hours in all (2–5 pushes).

## 10. Budgets and cost

**Local time per commit class** [estimate]:

| class | implement | verify | link-mutant re-run | per fix round | review tier, expected rounds |
|---|---|---|---|---|---|
| docs (P0, Z1) | 0.5 h | 0.1 h (Z1: 3–4 h) | — | 0.2 h | light, 1 |
| CI only (H4) | 0.5 h | 0.2 h | — | 0.2 h | light, 1 |
| harness, Lean (H1, H2) | 2–4 h | 1–1.5 h | H1 1.5–2 h, H2 0.1 h | 0.5–1 h | full, 2 |
| harness, Lean and Python (H3) | 3–5 h | 1.5–2 h | 0.75–1.1 h | 0.5–1 h | full, 2 |
| X1 | 1 h | 0.5 h | — | 0.3 h | full, 2 |
| X2 | 2–4 h | 1 h | — | 0.5 h | full, 2 |
| X3 | 1–2 h | 0.5 h | — | 0.3 h | full, 2 |
| X4 | 3–5 h | 1.5–2 h | — | 0.5–1 h | full, 2 |
| X5 | 2–3 h | 1–2 h | — | 0.5 h | full, 2 |

**Totals** [estimate]:
- PR 1 (P0, H1–H4): about 18–29 h.
- Per family: about 18–26 h; four families: about 71–105 h.
- Z1: about 4–5 h.
- Merges of `origin/main` and their head checks (§11b): about 4–8 h.
- F2 in all: about 97–147 h of local work.

**CI.**
- About 35–90 runner-hours over both PRs (§9).
- No full local run.py: the PR mutation job is its reading of record.

**Review passes.**
- A pass is one agent run: an implement pass, one review lens, or one
  fix.
- Full tier: 1 implement pass, 2 lenses, at most 3 fix rounds of
  1 fix + 2 lenses. Cap 12 passes; about 9 expected at 2 rounds.
- Light tier (docs- or CI-only: P0, H4, Z1): 1 implement pass, 1 lens,
  at most 1 fix round of 1 fix + 1 lens. Cap 4 passes; 4 expected.
- Expected [estimate]:
  - PR 1: 3 × 9 + 2 × 4 = 35 passes;
  - per family: 5 × 9 = 45;
  - F2 in all: 23 × 9 + 3 × 4 = 219 (cap 288).
- **Stop rules.**
  - A family that exceeds 1.5× its expected passes (68) stops and
    reports to the owner.
  - At each checkpoint (§5), if passes or hours so far exceed 1.25× the
    expected figures, stop and report before going on.
- A reviewer re-verifies each finding on the commit before it enters a
  fix round. Unreproduced findings are dropped and noted.
- A finding that repeats a family already closed gets a structural rule
  (§3.5), never another enumerated pin.

## 11. Process rules

**a. Durability.**
- P0 is the first commit.
- Every accepted commit is pushed at once to the session branch. No PR
  is open while its commits are made, so those pushes run no CI.
- The branch is reset from `main` (force-with-lease) only while it holds
  merged history alone: before P0, and after PR 1 merges.
- A container swap loses the commit in progress and everything in `T`.
  So nothing needed later lives only in `T`: each commit message carries
  its Evidence and its Residuals.
- No long run is resumable. Each check is sized to restart cheaply:
  - run.py splits by `--obligations`/`--kinds`;
  - LEANΔ takes minutes;
  - LEAN, about 25–30 min with 4 parallel jobs [estimate], runs once
    per PR head.

  An interrupted run is re-run, not resumed. Long runs are started
  detached, with their logs in `T`.

**b. Keeping up with `main`.**
- Never rebase a pushed branch. Bring in `main` with
  `git merge origin/main`.
- In the merge commit, regenerate every `.vec` and lakefile line 3
  instead of hand-merging them.
- Merge-head check:
  - U, AUD, PIN and LINK;
  - LEANΔ over the modules the merge changed;
  - SAME, VEC and CONF for the obligations it touched;
  - the mutants whose target or link inputs it changed.
- Before opening each PR: one merge if `main` moved, then LEAN.

**c. Tests first.**
- Each commit's message quotes its new or changed tests' result on the
  parent: which fail, and why.
- A test that already passes on the parent is a regression pin, and the
  message says so.

**d. Review.**
- One implement pass, then an adversarial review:
  - full tier: two lenses, correctness (results, claims, checks) and
    evidence (figures, message, docs against logs);
  - light tier (P0, H4, Z1): one lens covering both.
- At most 3 fix rounds (light tier: 1).
- After the cap, only a blocking finding holds the commit:
  - a wrong result;
  - a false claim in code, docs or the message;
  - a check that does not check what it says.
- Minor findings left at the cap go into the commit's `Residuals:`
  section, where Z1 and the PR body read them from git.
- Never skip, disable or quarantine a test. Never push an empty commit.

**e. Commit messages.**
- Subject: 72 characters or fewer, imperative. Body lines: 72 or fewer.
- Sections:
  - a summary paragraph;
  - the changes;
  - `Evidence:`, with figures labelled as in this plan;
  - `Residuals:`, the review findings left open ("none" if none);
  - `Deviations:`, from this plan, with reason ("none" if none).
- Trailers are given at commit time.
- No model identifiers in commits, PRs or artifacts.

## 12. Risks

| # | risk | mitigation |
|---|---|---|
| R1 | A container swap loses work (six restarts in the first attempt [measured then]) | Rule 11a: per-commit pushes; Evidence and Residuals in messages; every check restartable |
| R2 | The pilot `formal` job exceeds its budget (113.2/120 now [measured]) | H4 raises it to 150; PR 1's CI measures it; OD1 |
| R3 | The reachable family is slow or large (SC: 1,920 runs [measured count]) | Fails closed at `max_states`; sharded runs; measured at SC3 before SC4 |
| R4 | GB's model fit fails: lapse, ghost bound, deadlocks | GB1 runs early (#11); the scratch candidate already gives 10/60 [measured]; OD5 defaults; fallback: stay `agreed` and report |
| R5 | H1 breaks the pilots | byte-identical `.vec`, `list` and S1 shards are the acceptance; PR 1's CI runs every pilot link |
| R6 | The review loop blows up (LM1: 7 rounds [measured then]) | Cap of 3 (11d); structural rules; tiers and stop rules (§10) |
| R7 | `main` moves (209 commits in 23 days; 21 lakefile and 31 registry commits since 12-07 [measured]) | Two PRs halve the window; merges, not rebases (11b); regenerate `.vec` and the target line in merge commits |
| R8 | CI queue waits (184.6 min max [measured]) | At most 2 + 3 PR pushes; no PR open while commits are made |
| R9 | Pre-existing reds: 3 schedule-only lock audits [measured]; `consent_wire_test.exs:14` under whole-suite `--warnings-as-errors`, local only (`sales-core.yml:47` runs plain `mix test --no-start`) [measured] | Named as inherited in the PR; formal-coverage runs tests by name |
| R10 | A pinned Lean statement must change after X2 | `restated` with reason (R8 ratchet); statements reviewed at X2 |
| R11 | Mutation shards near 75 min (42.5 max [measured]) | Shard per kind group (`mutant_shards`); measure at each X5 |
| R12 | A vacuous conjunct has no VC_T enforcer | OD3: move it to `not_established` and narrow the statement |
| R13 | The reachable family and S1 disagree with `check_coverage` on a model edit | X1 runs both; X3 records the outcome |
| R14 | The reachable reading and `classify` count fences differently | H3 pins equality on every fixture; each X1 pins it on the committed model |
| R15 | A family's P is written through `eproj`, so S1 cannot kill its `eproj` mutants | D3's rule, checked at each X2 review; X4 records `eproj` mutants `killed_by: S1`, so a survivor shows |

## 13. Owner decisions (the default is taken unless overridden)

| # | decision | default | alternative |
|---|---|---|---|
| OD1 | Pilot `formal` budget | Timeout 150 (H4) | Parallelize the pilot's full Lean check (a workflow redesign, outside F2) |
| OD2 | Sameness methods | Implement `reachable` only; `depth` stays refused | Implement `depth` too (no F2 obligation needs it once GB's ghost is bounded) |
| OD3 | Vacuous conjunct with only an ST-killed enforcer | Record it in `not_established` and narrow the statement | Widen `_enforces` to accept ST |
| OD4 | CI before the families | PR 1 (harness) is the mid-way CI run | Also `workflow_dispatch` formal-coverage during PR 2's work (a GitHub write; owner action) |
| OD5 | GB pre-activation lapse | Vectors fix `now` before every expiry; item 3 stays | Add a compound M action for lapse+pledge, or let `eproj` return a list of M actions (harness change) |
| OD6 | SC tenant-wide receipts | Keep the one-key model; stays not established | Model `spendElsewhere` (79/205 states [measured, times 1..3]) and cover other keys in P |
| OD7 | `links.json` entries for the four | None (D1) | List them for uniformity; unify the stacks later |
| OD8 | `consent_wire_test.exs:14` warning | Out of scope | Fix it in a separate commit |
| OD9 | Pilots on D5's lemma | Follow-up | Port both pilots in F2 (proof-only, statements unchanged) |
| OD10 | PR shape | Two PRs: harness (P0, H1–H4), then families and Z1 on the branch reset to `main` | One PR with all 26 commits (one `main` sync needs a merge, or the owner's OK for one force-with-lease); or one PR per family (a CI verdict per family; about 17 runner-hours more per extra PR push [estimate]) |
| OD11 | FC failure guard in M | `failTransport` ignores the transport ref, as M's accept, reject and transit do; P judges the ref | Add a ref variable to M, so the ref guard is modelled and a dropped ref check is a Quint-level N1 mutant (more states; re-measure at FC1) |
| OD12 | SC time domain | `T = 0.to(2)`, `NONE = -1` in the model; `sproj` keeps code times | Keep `T = 1.to(3)` with 0 as "none" and shift code times by +1 in `sproj` |
| OD13 | OTP 26 / Elixir 1.18.4 copy-out | Provision it locally at FC4 and SC4 (a CI-only red costs a PR push, 3–5 h wall) | Leave it to `portable-eatsbot-compat.yml` on the PR |
| OD14 | Checkpoints | Continue past each checkpoint unless the owner stops or a stop rule fires | Stop at every checkpoint for an explicit go-ahead |

## Review folded

Two adversarial reviews of the previous version were checked against
this tree before being applied. What changed:

- **FC failure (blocking).** FC1 now models failure from all three code
  phases, as `failTransport` (Quint reserves `fail`, measured QNT101). It
  does not read `started`, with the reason given. Fences, reach sets,
  N2 counts and verify times are re-measured on a scratch candidate:
  16/47 states, fences 2. The first attempt's 17/46 is no longer
  carried.
- **Harness shape.** The separate `reach` link and killer are gone.
  `reachable` is the family of the existing `local` link (D2), so
  KILLERS, run.py's `SAMENESS`, `links` and `--only` stay as they are.
  The old H3, H4 and H5 merge into one H3, and the old H6 becomes H4.
  That gives 4 harness commits and 26 in all. Alphabet mutants are
  `killed_by: local`. The link-list semantics question is answered in
  D2.
- **H1 widened.** It also moves the generic codec helpers out of the
  KeyFence namespace, adds a field-table codec helper (covering atom
  sets: SC and GB have Set vars), and shares one seeded-walk core.
- **Projection mutants.** Pilots get `sproj` mutants only. A pilot
  `eproj` mutant is a P mutant that the kernel link judges (D3).
  Families keep P free of the projection, so S1 kills their `eproj`
  mutants. The evidence count is now 2.
- **Generator mutants.** They are tool self-mutants, killed by VEC's
  freshness `cmp`. They are no longer registry mutants.
- **Tests-first reds.** In H3, the audit test at `:1159` is edited and
  named as the behavioural red. X3's red is a `FAIL local` on a wrong
  codec, not the exit-2 tool error.
- **Citations.** Helper use sites (DC `:27/:37/:39`, FC `:24/:25/:39`),
  the SC time domain (T = 0..2, NONE = −1; 61/277 for 0..3), the
  `types_reviewed_sha256` rule, the registry ranges, the SC test path
  and its local-only red, and the `fence_count` wording are corrected.
- **A9 under the reachable models.** `fence_count` keeps the `local`
  reading. It reads every fitted model (DC 1, FC 2, SC 3, GB 2
  [measured]), and each X1 pins that count against the reachable
  reading.
- **§7 schema.** `witnesses` is a mapping, `vacuous_conjuncts` entries
  carry `model`, and `quotes` are `{lean, quint}` records.
- **D5.** The lemma lives in `BizKitVectors` (no new target). The
  reasons `Satisfies` does not fit are stated.
- **Process.**
  - PR shape: two PRs, harness first.
  - `git merge origin/main` replaces the rebase.
  - A `Residuals:` section in every commit message.
  - Resumability claims are dropped, and `T` is named as lost in a
    swap.
  - No full local run.py at Z1 or at a merge.
  - LEANΔ per commit and LEAN per PR.
  - A link-input rule for mutant re-runs, budgeted at H1–H3.
  - LINK runs `link.py check`.
  - The OTP 26 copy-out happens at FC4 and SC4 only, with
    provisioning.
  - Review tiers, total hours and passes, checkpoints and stop rules.
  - The per-commit Budget lines are verification time only, consistent
    with §10.
  - H3 keeps `max_states` in plan rows only as a regression pin.
- **New owner decisions:** OD11 (FC ref in M), OD12 (SC time domain),
  OD13 (OTP 26 copy-out), OD14 (checkpoints). OD4 and OD10 have new
  defaults.
- **Declined in part:** the review's claim that every F2 state variable
  is a scalar. SC and GB have Set vars [measured: sc_gb reader], so the
  codec helper covers atom sets as well.

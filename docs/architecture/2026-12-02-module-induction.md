# Module induction: every module is decided, modelled and linked the same way

Refs #460. A new module, or a new rule in an existing one, is inducted
through seven stages: decision, contract, model, link, mutation, CI and Lean twin. Each
stage has a gate that `formal/link/link.py check` enforces. The standard is
[formal/link/README.md](../../formal/link/README.md); this records why.

## Decision

The [Operations assistant](2026-12-02-operations-assistant.md) was built
contract-first. It was then modelled twice: in Quint (what it may disclose,
release and append) and in TLA+ (where its chat sits on the page). Both
models were then linked to the code: the real system replays sequences the
models generate, its state is compared after every step, and mutants show
the replays depend on the rules.

Doing that by hand took bespoke generators, harnesses and mutation scripts.
Repeating that per module would drift. So the pieces become one framework,
and the steps become stages:

| Stage | Evidence | Why it is required |
| --- | --- | --- |
| I0 Decision | decision document | Rules are written down before code, and the document is where each link states its abstraction and limits |
| I1 Contract | test-first contract tests | The model is of a contract that already has executable tests |
| I2 Model | Quint obligation in the formal registry (and TLA+ for UI or concurrency), each with a control and a witness | Bounded checks find the interleavings tests miss; the control and witness stop a vacuous pass |
| I3 Linked | committed sequences and a replay comparing every step | A model checked alone says nothing about the code |
| I4 Mutation | at least three mutants, one per rule, each killed | A replay that passes regardless establishes nothing |
| I5 CI | workflows run the replay, the mutants and `check --fresh` | Evidence that is not re-run decays |
| I6 Lean twin | the model in Lean, executable; its invariant proved for every reachable state; witness and controls proved; kernel-replayed and axiom-audited by the Lean shards; agreeing with the committed sequences | Quint and TLC are bounded; the kernel-checked proof is not. Agreement ties the proof to the same transition system the code was replayed against. |

## Consequences

- **What new code does.** It runs `link.py new`, which scaffolds a model that
  already passes its own checks and a replay test that is skipped until
  stage I3. Scaffolding never breaks CI. Claiming a stage without its
  evidence fails `link.py check`.
- **What the assistant's links became.** They are the framework's first two
  entries (`task_host.assistant_effects`, `task_host.chat_placement`). Their
  bespoke scripts were removed, and their replays now run on the shared
  harness and driver.
- **Coverage.** It is stated in each model's own terms: a Quint model's
  `label` variable, or every edge of a TLA+ model's state graph.
- **The registry.** I6 brings a Quint obligation to `dual`. `agreed` and
  above still need sameness certificates and kernel-certified vectors, which
  induction does not claim.

## Limits

A link covers the committed sequences, not all histories. Mutants are chosen
by people, so a rule without a mutant is unchecked by the replay. The gates
check that evidence exists and is wired; CI checks that it passes.

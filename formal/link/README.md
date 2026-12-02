# Module induction

How a new biz-kit module, or a new rule in an existing one, is inducted:
decided, specified, modelled, linked to its model, wired into CI and proved
in Lean, in seven stages with a gate each. `formal/link/link.py` enforces the gates;
[the decision](../../docs/architecture/2026-12-02-module-induction.md)
explains why. The Operations assistant was inducted this way, so its two
links in [links.json](links.json) are working examples.

```sh
python3 -I formal/link/link.py new --app <app> --name <rule> [--tla]   # scaffold, stage I0
python3 -I formal/link/link.py check [--fresh]                         # every link at its stage
python3 -I formal/link/link.py generate <app>.<rule>                   # commit the sequences
python3 -I formal/link/link.py mutants <app>.<rule>                    # the replay kills each mutant
python3 -I formal/link/link.py agree [<app>.<rule>]                    # the Lean twin agrees with the sequences
python3 -I formal/link/link.py plan                                    # what CI runs
```

## The stages

A link's entry in `links.json` names the stage it has reached. `link.py
check` enforces every gate up to that stage, so a stage is claimed only when
its evidence is in the tree.

| Stage | What is done | Gate (`link.py check`) |
| --- | --- | --- |
| **I0 Decision** | The decision document: what the module does, its flow, the contract it guarantees, what it leaves out | `decision` exists |
| **I1 Contract** | Tests written first for each rule of the contract, and the code that passes them | `contract_tests` exist |
| **I2 Model** | A model of the contract with a control and a witness. **Quint:** a registry obligation (`GUARDED` spec, `main`, `_control`, `obligation`, `obligationWitness`), passing `formal/check_coverage.sh`. **TLA+**, for UI or concurrency: a TLC config, bug constants whose configs must violate, checked by `formal/tla/check.sh`. | the model exists; the decision document names it; Quint: registry entry on the same file, `var label: str` |
| **I3 Linked** | Sequences generated from the model and committed, and a replay test that drives the real code through them, comparing state after every step | sequences and replay exist; the replay reads them and is not skipped; Quint: the labels to cover |
| **I4 Mutation** | At least three mutants, each removing one rule of the contract from the real code; the replay must fail on each | at least 3 mutants, each anchor occurring exactly once, each with its `meaning` |
| **I5 CI** | A workflow runs the replay and `link.py mutants`; `formal-links.yml` runs `check --fresh` | the replay test and `link.py mutants <id>` appear in a workflow |
| **I6 Lean twin** | The model again in Lean, as an executable transition system (`enabled`, `next`, `Reachable`). Its invariant is proved for every reachable state, unbounded where Quint and TLC are bounded, plus the witness reachable and each control broken. An agreement checker (`formal/link/lean/`) replays the committed sequences through the twin. | the module is a default target of `formal/lean` (the shards kernel-replay it and audit its axioms); the theorem, witnesses and controls are declared in it; the agreement checker exists; Quint: the registry obligation holds the twin and computes to `dual`. `link.py agree` (CI) builds it, requires every named theorem to use only `propext`, `Classical.choice` and `Quot.sound`, and runs the agreement |

I6 brings a Quint obligation to the formal registry's level `dual`. Above
it, `agreed`, `conformant` and `boundary`
([registry](../README.md#formal-obligation-registry)) need a sameness
certificate and kernel-certified vectors. Induction does not claim them.
For a TLA+ model the registry has no level. Its twin is checked by the same
shards and the same `agree`.

## Conventions

- **Control and witness.** Every model has a control that drops the rule and
  must violate the obligation, and a witness that must be reached. Without
  both, a pass may be vacuous.
- **The link label.** A linked Quint model declares `var label: str`, and
  every action sets it to the behaviour it exercised (`"tool_denied_session"`,
  `"finish_released"`, …). `links.json` lists the labels. `generate` keeps
  sampled traces (`quint run --mbt`, fixed seed) until each label occurs in at
  least `cover` traces, so coverage is stated in the model's own terms. The
  label is not state: the harness never compares it.
- **TLA+ sequences** are paths from the initial state that together take
  every edge of TLC's state graph (`-dump dot,actionlabels`). A strict
  digraph has one edge per pair of states, so coverage is per pair.
- **The abstraction function reads; it never decides.** `alpha` maps
  observable state of the real system (responses, the ledger head, sessions,
  the DOM) onto the model's variables. A ghost variable becomes an assertion
  about what the code did. Anything the code cannot show is projected out
  explicitly (`expected/2` in a browser adapter). It is not silently skipped.
- **The Lean twin is executable.** `enabled` and `next` are computable
  functions, so the same definitions carry the unbounded proof (`Reachable` by
  induction) and run the committed sequences (`lean --run` on the agreement
  checker). Agreement on the sequences is finite evidence that the twin and
  the model are one transition system. Generalise where it is free: the chat
  twin proves its invariant for any type of places, where TLC checks two.
- **Every step is compared.** `BizKit.FormalLink.complete!/1` fails unless
  every step was compared, except at most one whose effect the sequence ended
  before the code could show (`unsettled/0`).
- **Mutants are the evidence that the replay checks the rule.** One per rule
  in the contract, applied on disk by `link.py mutants`, with the file restored
  whatever happens. A mutant that does not compile is an error, never a kill.
- **Sequences are committed** and must stay fresh: `check --fresh` regenerates
  each in memory with the pinned Quint and TLC and compares them byte for byte.
- **One harness.** `formal/link/formal_link.ex` is canonical. Each app with a
  replay holds a byte-identical copy in `test/support/formal_link.ex` (the
  check compares them), and browser replays share `browser_replay.cjs`, each
  with its own adapter.

## Files

| File | Role |
| --- | --- |
| `links.json` | The manifest (`biz-kit.formal-links.v1`): per link, its stage, decision, contract tests, model, sequence parameters, replay and mutants |
| `link.py` | Gates, generation, mutants, plan, scaffold; stdlib only |
| `formal_link.ex` | ExUnit harness: `sequences/1`, `start/1`, `next/0`, `compare!/3`, `unsettled/0`, `complete!/1`, `expected/1` |
| `browser_replay.cjs` | Generic Playwright driver; an adapter supplies `signIn`, `open`, `act`, `alpha`, `expected` |
| `lean/` | Agreement checkers: each replays one link's committed sequences through its Lean twin |
| `templates/` | What `new` writes: the decision document, a Quint obligation that already holds (with its control violating it and its witness reached), its Lean twin with the same theorems and an agreement checker (added to `formal/lean/lakefile.toml`), a skipped replay test, a TLA+ model and config, a browser adapter |
| `test_link.py` | Unit tests of the gates, selection, path cover, parsing and scaffold, and of the repository's own manifest |

## What a link establishes

The code matches the model on every committed sequence, step by step, and
each mutant shows the replay depends on the rule it removes. A link does not
establish refinement for histories outside the sequences, and it does not
make the model true of the code everywhere. The decision document states
each link's abstraction and its limits.

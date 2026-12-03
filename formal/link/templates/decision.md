# {{CAMEL}}: <one line: what the module does, for whom>

Induction: `{{ID}}` in [formal/link/links.json](../../formal/link/links.json),
following [module induction](../../formal/link/README.md). Stage: I0.

## Decisions

| Question | Decision |
| --- | --- |
| <the choice> | <what was chosen, and why> |

## Flow

1. <the request or event that starts it, and who may send it>
2. <each step, naming the function that performs it>
3. <what is recorded, signed or released, and when>

## Contract

<The rules the module guarantees, one per line, each naming the code that
enforces it and the test that shows it (stage I1). These become the model's
obligation and the mutants' targets.>

## Formal models

`formal/quint/obligations/{{APP}}_{{NAME}}.qnt` (registry: `{{ID}}`) states
the obligation: <the conjunction, in words>. Its control drops the host's
checks and must violate it; its witness is <a reachable state worth reaching>.

### Linking the code to the model

<The abstraction function: which observable code state maps to each model
variable. How each model action is played against the real code. The
mutants, one per rule in the Contract.>

## Not delivered

- Refinement for all histories: the link is the committed sequences.
- <what this increment leaves out>

## Verify

```sh
python3 -I formal/link/link.py check --fresh
cd apps/{{APP}} && mix test test/{{APP}}/formal/{{NAME}}_replay_test.exs
cd ../.. && python3 -I formal/link/link.py mutants {{ID}}
```

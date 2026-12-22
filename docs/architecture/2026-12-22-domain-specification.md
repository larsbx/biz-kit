# Domain specification: Ash's vocabulary, no Ash required

Refs #237, #225. Status: **first slice delivered** (the Lean model). It says what
a business domain is and what an implementation must do to satisfy it. The
[domain port](2026-12-22-domain-port.md) says how one joins the ledger.

## Decision

A business domain is specified in the terms of the
[Ash Framework](https://hexdocs.pm/ash): domain, resource, action, policy,
actor, tool. These are used for their **meaning only**. The specification lives in
the formal layer, and any implementation that meets the conditions below is
acceptable: a pure module on the ledger, an Ash application, or something bought.
Nothing here depends on Ash, and no code is generated from it.

The model is [`BizKitDomainSpec`](../../formal/lean/BizKitDomainSpec.lean).

## Vocabulary

| Term | In the model | Meaning |
| --- | --- | --- |
| Domain | `Domain` | Initial state, resources, policies for all of them, tools |
| Resource | `Resource` | The actions it has, and its own policies |
| Action | `Action` | `valid` (the input alone), `guard` (may it happen now), `change` (the new state) |
| Actor | a type parameter | Who asks. Never taken from the input |
| Policy | `Policy`, `authorized` | Ash's strict semantics, below |
| Tool | `Domain.tool` | A name an agent may call, for one action of one resource |
| Request | `Request` | Actor, resource, action, input |

`admits state request` is true iff the resource has the action, the input is
`valid`, the policies authorize it and the `guard` holds. A refused request changes nothing.

**Policies** are transcribed from `fold_policies/2` in the pinned ash 3.42.1, not
from its guide: some policy must apply, and every one that applies must pass; the
first check that decides, decides, and undecided means forbidden; a `bypass` that
holds excuses the policies *after* it only. The domain's policies come before the resource's.

## The conditions

An implementation is a state, a `check` and a `fold`: the port's two callbacks.
It satisfies a domain (`Satisfies`) if some abstraction function `abs` from its
state to the domain's, and some invariant of its own, give:

| | Condition |
| --- | --- |
| S1 start | `abs init = D.init` |
| S2 verdict | `check s r = D.admits (abs s) r` |
| S3 effect | an admitted request takes `abs s` to `D.effect (abs s) r` |
| S4 invariant | its own invariant holds at the start and survives every admitted request |

## What is proved

Unbounded: any history, any types.

| Theorem | Statement |
| --- | --- |
| `Satisfies.invariant` | An invariant proved of the specification holds of every implementation |
| `Satisfies.same_verdicts` | Two implementations of one domain give the same verdicts on every history |
| `eventSourced_satisfies` | Replaying a ledger of admitted requests satisfies any domain |
| `beside_left`, `beside_right` | Two domains with separate slots do not affect each other |
| `Domain.tool_is_its_action` | A tool admits exactly what its action admits for that actor |
| `Domain.closed_by_default` | Without policies, nobody is admitted |
| `authorized_iff`, `regular_must_pass`, `bypass_authorizes` | The policy rules above |

`Oven` works it through on the bakery of the port's contract tests. Two unlike
implementations satisfy it (a ledger, and lists of rows). A third, which forgets to
check that a slot is free, is proved to satisfy it under **no** abstraction function.

## Limits

- **No Elixir is tied to this yet.** `DispatchCore.Admission` and `OvenDomain` have
  the shape of an implementation, but nothing checks that they meet S1-S4. `Oven`
  is written by hand and leaves out chapters, several ovens and key material.
- A verdict is yes or no. *Which* refusal is given is not specified.
- Not modelled from Ash: policies that filter reads rather than refuse them, field
  policies, checks after the action, relationships, calculations, aggregates,
  notifiers and multitenancy. Reads therefore have no specification yet.
- `beside_left` covers domains that share nothing. The port shares a chapter's role
  keys and its key fence, which this model does not have.
- The policy semantics are a transcription by hand. No test compares it with Ash.

## Next

1. **Specify Dispatch's assignments** as a `Domain`, and replay generated histories
   through both it and `DispatchCore.Admission` with [`formal/link`](../../formal/link/README.md).
   That is the first real module held to S1-S4.
2. **Reads**: filter policies and what an actor may see.
3. **A written form** (`DomainSpecV1`) that a person approves after an interview (#237),
   from which the model and the conformance tests are made. A marketplace module
   then ships its specification and the evidence that it satisfies it.

## Verify

```sh
cd formal/lean && lake build BizKitDomainSpec
```

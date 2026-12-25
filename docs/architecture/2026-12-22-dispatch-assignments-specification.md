# Dispatch's assignments, specified

Refs #225, #237. Status: **delivered**, module induction stage I6 (`dispatch_core.assignments`).

This is the first real module written as a domain in the terms of the
[domain specification](2026-12-22-domain-specification.md). It specifies what
`DispatchCore.Admission` admits, the ledger surface decided in
[Dispatch assignments on the ledger](2026-11-09-dispatch-assignments-on-the-ledger.md).
It changes none of that code.

## The domain

| Resource | Action | Who | When | Effect |
| --- | --- | --- | --- | --- |
| dispatcher | `grant` | declared governance | the tenant's key id is not granted yet | the key acts for that tenant |
| assignment | `plan` | a dispatcher granted for the tenant | the id is new to the tenant | PLANNED, version 0 |
| assignment | `activate` | same | PLANNED, expected version, everything it holds is free | ACTIVE, version + 1 |
| assignment | `complete` | same | ACTIVE, expected version | COMPLETED, version + 1 |
| assignment | `cancel` | same | PLANNED or ACTIVE, expected version | CANCELLED, version + 1 |

An assignment holds one operator and optionally a vehicle and a trailer. Each is
*free* when no ACTIVE assignment of the tenant holds it. No tool is specified,
because Dispatch gives an agent none on this path today.

## The rules

| | Rule | Proved in Lean, for every history |
| --- | --- | --- |
| D1 | Only declared governance grants a dispatcher key, once per tenant and key id | `only_governance_grants`, `Obligation.keys`, `grant_stays` |
| D2 | Only a key granted for the tenant, with the public key it was granted with, plans or moves its assignments | `only_dispatchers_act`, `Obligation.authorized` |
| D3 | An assignment id is planned once per tenant | `Obligation.identity` |
| D4 | The only moves are those above, at the expected version; what is finished stays | `Obligation.counted`, `finished_stays` |
| D5 | An operator, vehicle and trailer are each on at most one ACTIVE assignment | `Obligation.exclusive` |
| D6 | Completing or cancelling frees what was held | `witness_reachable`, `indexed_satisfies` |
| D7 | Kinds and tenants do not mix | `tenants_apart`, `admits_move` |

## How the code is held to it

The specification asks the table of assignments who is busy. The Elixir code never
does: it keeps an index and reads only that. Whether the two agree is what S1-S4 ask.

1. **The domain**: [`BizKitDispatchCoreAssignments`](../../formal/lean/BizKitDispatchCoreAssignments.lean),
   for any number of tenants, keys, assignments and things.
2. **The code's shape satisfies it**: `indexed` is the Elixir module transcribed by
   hand, index included. `indexed_satisfies` proves S1-S4 for it, so everything
   proved of the domain holds of it (`indexed_obligation`).
3. **The code itself is replayed**: the bounded model
   [`dispatch_core_assignments.qnt`](../../formal/quint/obligations/dispatch_core_assignments.qnt)
   generates histories, which run through the real `DispatchCore.Admission`, the
   Lean domain and `indexed`. After every step the states must be equal, the refusal
   reasons must be the model's, and the code's index must say what its assignments say.
4. **The replay notices**: each mutant in [`links.json`](../../formal/link/links.json)
   removes a rule from the real code, and the replay must fail.

A request in the histories is either in order or has exactly one fault: the wrong
signer, the right key id with another public key, a stale version or an unknown
action. The histories must cover each fault on a request the code would otherwise admit.

## Limits

- **Step 2 is about a transcription and step 3 about finitely many histories.**
  Neither proves that the Elixir code satisfies the domain on every history.
- The replay calls `check/2` and `fold/2` directly. That signatures verify, that
  `role_keys` is the chapter's declared governance and that the appender takes one
  event at a time belong to the substrate and its own tests.
- The Lean domain says yes or no. Which refusal is reported, and in what order, is
  in the bounded model only.
- One chapter. `load_id` and `dispatcher_id` are carried and never read.
- Only the ledger path is covered. The board in `apps/dispatch` has its own model (`dispatch.qnt`).

## Verify

```sh
(cd apps/dispatch_core && mix test)
python3 -I formal/link/link.py mutants dispatch_core.assignments
python3 -I formal/link/link.py agree dispatch_core.assignments
```

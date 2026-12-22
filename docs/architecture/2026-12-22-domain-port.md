# Domain port: a domain joins the ledger by configuration, and the core names none

Refs #225, #161. Stage: I0 of [module induction](../../formal/link/README.md)
(`coop_substrate.domain_port`). Status: **proposed**. The contract tests are
written and fail; no production code is delivered by this record.

## Why

The platform's goal is that anyone can add business logic to the core. Today
the core has to be edited for each domain: `coop_substrate` depends on
`restaurant_core`, `dispatch_core`, `scf_core`, `group_buy_core` and
`inventory_core`, and names their modules in its type registry, validity check,
gate fold, key fence and appender.

Part of a way in exists: `TypeRegistry.register_extra!/2` adds event types. It
adds no rule and no state. Tried on the current code, that gives:

| What was done | What happened |
| --- | --- |
| Registered a type, then appended the same event twice from a signer nobody granted | Both admitted: `Validity.type_check/2` ends in `:ok` for a type it has no rule for |
| Registered a type named `RoleKeyDeclared` | It replaced the core's own: its required signer changed from `governance` to the new domain's role. Only earlier *extra* types are checked for conflicts, though the function's doc says "never an override" |
| Booted a ledger holding a registered type, without the registration | Boot fails with the error of a broken chain, as if the ledger had been tampered with |

All three need code already inside the release, so none is reachable from
outside. They are what a third party's domain would meet.

## Decisions

| Question | Decision |
| --- | --- |
| Which way does the dependency run? | `domain → nothing`, `release → core + domains`. The core names no domain. A domain names nothing of the core, so it stays a pure app that tests alone |
| How does a domain join? | By configuration: `config :coop_substrate, :domains, ovens: OvenDomain`. The key is its **slot**, its place in the gate (`gate.ovens`). An explicit list, never discovery; no atoms from input, no code loading |
| What does a domain implement? | The shape `DispatchCore.Admission` and `RestaurantCore.Admission` already have, below |
| What does it see? | A **view**: its own state under its slot, and the role keys of the event's chapter. Not the gate |
| What if it crashes? | Its event is refused as `{:domain_failed, slot}`. `check/2` and `fold/2` both run before anything is written |
| Which domain moves first? | `dispatch_core`, then `restaurant_core`. Dispatch already fits, apart from the two key functions. Restaurant also needs a live clock check and shares its key rules with role keys |
| And `register_extra!/2`? | It stays for Procurement and SCF until they move, then goes. New domains use the port only |

## The port

```elixir
event_types()                       # %{name => spec}, as in TypeRegistry
init()                              # the empty state
check(env, view)                    # :ok | {:error, reason}
fold(env, view)                     # the next state of this domain only

# Required of a domain with an event that carries a :pubkey
key_claim(env)                      # {holder, holding} | nil
key_holdings(state, chapter, key)   # [{holder, holding, live?}]
```

`view` is `%{slot => state, role_keys: keys_of_this_chapter}`. The core puts the
slot in front of `holder`, so a domain cannot pass as another's. `live?` is for
the key audit; the fence ignores it, as `KeyFence.live?/4` does now.

## Flow

```text
boot    :domains ──► validate all (P8) ──► every type in the ledger has an owner? (P9)
                                                   └──► audit chains ──► replay (P4)

append  signatures ──► role keys ──► owner's check(env, view) (P2, P5)
                                        └─► trial fold (P6) ─► key fence (P7) ─► write
```

## Contract

Each rule is a `describe` block of
[`domain_port_test.exs`](../../apps/coop_substrate/test/domain_port_test.exs).
Its domain, [`OvenDomain`](../../apps/coop_substrate/test/support/oven_domain.ex),
is one the core has never heard of.

| Rule | Statement |
| --- | --- |
| P1 registration | A configured domain's events are admitted. A domain that is not configured has none |
| P2 rule | The domain's refusal is the append's refusal, and nothing is written |
| P3 order | Events are judged one at a time against the advancing state, within a batch and between concurrent writers |
| P4 replay | A restart rebuilds the domain's state from the ledger alone |
| P5 view | A domain sees its own state and its chapter's role keys, and nothing else |
| P6 failure | A raise or a malformed answer refuses that event. The ledger and the appender are unaffected |
| P7 keys | The chapter key fence holds in both directions between a domain's keys and every other holder's |
| P8 boot | A bad registration stops boot and names the offender: a type already declared, a slot in use or repeated, a missing module or function, a key-binding type without key functions |
| P9 completeness | A ledger holding events of an absent domain does not boot. The error names the type, and does not read as tampering |
| P10 direction | The core's source names no domain kernel beyond those still to migrate |

P10 is a ratchet: its list starts at five (`commerce_core`, `group_buy_core`,
`inventory_core`, `restaurant_core`, `scf_core`), each migration removes an
entry, and nothing adds one.

## Evidence so far

- On the current code 21 of the 22 tests fail. The one that passes is P1's
  control: an unconfigured domain's event is an unknown type.
- To check that the contract can be met and that its tests bite, a throwaway
  implementation was written, with Dispatch moved onto it. All 22 passed.
  18 mutants of it, at least one per rule, were each caught by the rule they break.
  It is not in the tree and has had no review.

## Migration

1. **Port and `dispatch_core`.** Turns the 22 tests green. Three assertions in
   `key_fence_test.exs` pin the name `{:dispatcher, tenant, key_id}` for a
   holding. Either they change with the name, or the core maps the old one. The
   linked obligation `coop_substrate.key_fence` must be replayed either way.
2. **`restaurant_core`.** Adds an optional `live_check/3` for the stock clock
   fence, and moves the rules between device, Dispatch and role keys.
   Procurement also uses `RestaurantCore.Delivery`, which moves out first.
3. **SCF, Procurement, group buys.** These live inside `coop_substrate`. Each
   needs an optional `duplicate/2` for idempotent retries. SCF also folds
   another domain's `InvoiceIssued`, which the view does not allow. That needs
   its own decision.
4. **Close the fall-through.** Give each core type without a rule an explicit
   one, then make `Validity.type_check/2` refuse by default.

Steps 2 and 3 add optional functions only when a domain needs them.

## Limits

- **This is an interface, not a sandbox.** A domain runs inside the appender
  with everything the VM can do. P5 stops accidents, not hostile code. Until
  there is isolation, a third party's domain must be reviewed and compiled into
  the release by its owner.
- A domain can loop or be slow, and that stalls the one appender. No time
  budget is set here.
- Purity is assumed, not checked: a `fold/2` that reads a clock gives a
  different state on replay.
- P7 sees keys declared as `:pubkey`. One declared as `:bytes` escapes it.
- A domain that tightens `check/2` or `fold/2` can make its own history
  unreadable. Versioning a domain's rules is open; the release lock (#225) is
  the likely place.
- Turning a domain on for one chapter, by a signed event, is #225. This port is
  what it would switch.
- The UI schema snapshot covers compiled types only, so it will need the
  configured domains as a source.

## For the owner to decide

1. Must every release that opens a shared store list the same domains? P9
   implies yes, and the `scf`, `restaurant` and `procurement` releases would
   then list all of them. The alternative is one store per release.
2. Is reviewed, compiled-in code acceptable for the first marketplace modules,
   or must isolation come first?

## Verify

```sh
cd apps/coop_substrate && mix test test/domain_port_test.exs   # 21 of 22 fail until step 1
python3 -I formal/link/link.py check
```

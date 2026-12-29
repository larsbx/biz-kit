# Domain port: a domain joins the ledger by configuration, and the core names none

Refs #225, #161. Stage: I1 of [module induction](../../formal/link/README.md)
(`coop_substrate.domain_port`). Status: **accepted; step 1 delivered**. The
port is `CoopSubstrate.Domains`. Dispatch is the first domain on it, and
[specification approvals](2026-12-23-specification-approvals.md) the second.
[Extension activation](2026-12-23-extension-activation.md) is the third, and switches others.

## Why

The platform's goal is that anyone can add business logic to the core. Before
this, the core had to be edited for each domain: `coop_substrate` depends on
`restaurant_core`, `dispatch_core`, `scf_core`, `group_buy_core` and
`inventory_core`, and names their modules in its type registry, validity check,
gate fold, key fence and appender.

Part of a way in exists: `TypeRegistry.register_extra!/2` adds event types. It
adds no rule and no state. Tried on the code before the port, that gave:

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

# Optional: how the key audit classes those keys
key_class()                         # {class, :revocable | :irrevocable}

# Optional: other slots to see, and what a domain needs to be switched or to switch
reads()                             # [slot]
extension()                         # %{id: …, …}, the release this is
winds_down?(env)                    # taken even while off
enabled?(state, env, extension)     # the switch's answer
```

`view` is `%{slot => state, role_keys: keys_of_this_chapter}`. The core
names both `holder` and `holding` as `{:domain, slot, …}`, so a domain cannot
pass as another's. `live?` is for the key audit; the fence ignores it. The
audit accepts a finding only if every live key in it is `:irrevocable`, as
Dispatch's are; the default is `{slot, :revocable}`.

The list is in the umbrella's `config/config.exs`, once for every release. Each
host that opens a ledger depends on the domains listed; the core has them only
in `:dev` and `:test`. Every node registers them when the application starts,
because any node may read events or preflight a command.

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
| P5 view | A domain sees its own state and its chapter's role keys, and nothing else but what P12 allows |
| P6 failure | A raise or a malformed answer refuses that event. The ledger and the appender are unaffected |
| P7 keys | The chapter key fence holds in both directions between a domain's keys and every other holder's |
| P8 boot | A bad registration stops boot and names the offender: a type already declared, a slot in use or repeated, a missing module or function, a key-binding type without key functions |
| P9 completeness | A ledger holding events of an absent domain does not boot. The error names the type, and does not read as tampering |
| P10 direction | The core's source names no domain kernel beyond those still to migrate |
| P11 switch | A switched domain's event is admitted only while the switch says its running release is enabled, or if it only winds work down |
| P12 reads | A domain sees another's state only by naming its slot, which must be listed |

P10 is a ratchet: its list starts at five (`commerce_core`, `group_buy_core`,
`inventory_core`, `restaurant_core`, `scf_core`), each migration removes an
entry, and nothing adds one.

## Evidence

- The contract tests were written first: 21 of 22 failed on the code before the
  port, the exception being P1's control. All pass now, with two added: a broken
  chain is still reported as one when a domain is also missing, and the key
  audit covers a domain's keys.
- 23 mutants of the port, at least one per rule, were each caught by
  `domain_port_test.exs`. Four survived the first run, three in P8 and P9 and
  one in the audit; their tests were tightened. The mutants are not in the tree:
  committing them is stage I4.
- Dispatch's own ledger tests and the key audit's pass unchanged. In
  `key_fence_test.exs` three assertions changed a dispatcher holding's name,
  from `{:dispatcher, tenant, key_id}` to `{:domain, :dispatch, {tenant, key_id}}`.
- The exported event schema (165 types) is unchanged, apart from the order of
  its sources.

## Migration

1. **Port and `dispatch_core`.** Done.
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
- Turning a domain on for a tenant, by a signed event, is
  [extension activation](2026-12-23-extension-activation.md) (P11, P12).
- A domain failure is logged by exception and function only, never its message
  or arguments, which can hold the event's payload.

## Decided by the owner, 2026-12-22

1. Every release that opens a shared store lists the same domains.
2. Reviewed, compiled-in code is acceptable for the first marketplace modules;
   isolation does not have to come first.

## Verify

```sh
cd apps/coop_substrate && mix test test/domain_port_test.exs
python3 -I formal/link/link.py check
```

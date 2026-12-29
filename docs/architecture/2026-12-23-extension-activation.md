# Extension activation: a module runs for a tenant where governance signed for it

Refs #225 (E1), #237. Status: **delivered on the ledger, over HTTP and as `mix extension`;
no module is switched yet** (see [Switching a module](#switching-a-module)).

A module on the ledger ran wherever it was compiled in. Now it can be switched: its events
are admitted for a tenant only while a signed decision says that the release which is
running is enabled there. The append gate refuses them otherwise, so this is not metadata.

```text
approve the specification ─► enable a release that names it ─► its events are admitted
                                   │        ▲
                                   ▼        └── another release: upgrade or rollback, one event
                                disable ─► nothing begins; what is open can end
```

## Rules

| Rule | Statement |
| --- | --- |
| X1 | Only declared governance enables or disables |
| X2 | Enabling names a release: its version, the digest of the specification it implements and the extensions it requires. That specification must be approved for the tenant when the decision is admitted |
| X3 | On means: the release enabled for this chapter and tenant is, in every part, the one that is running |
| X4 | A decision names the version its signer saw. Enabling another release replaces the enabled one in one event |
| X5 | What an enabled extension requires is enabled: it cannot be disabled first, and no extension requires itself, directly or through others |
| X6 | A malformed release is refused |
| P11 | In the [domain port](2026-12-22-domain-port.md): an event of a switched domain is admitted only if the switch answers `true`, or the domain says that it only winds work down |
| P12 | A domain sees another's state only by naming its slot in `reads/0` |

X1–X6 are `ProofBankCore.Activations`; P11 and P12 are `CoopSubstrate.Domains`. The core
names neither the switch nor what it switches.

## Decisions

| Question | Decision |
| --- | --- |
| Per what? | Chapter and tenant, like approvals and Dispatch: one business turns a module on without turning it on for another |
| Who says which release is running? | The module, in `extension/0`: `%{id, version, specification, requires}`, compiled in. Its author changes `version` when its rules change |
| Why not the ExtensionV1 manifest? | It has no place for a specification, and its schema is fixed for V1. The two meet when a manifest can name one (E5) |
| Does revoking an approval stop what runs? | No. Approving revision 2 revokes revision 1, so it would stop a business at the moment it approves an improvement. Revoking blocks the next enabling; stopping is `disable` |
| What about open work when it is turned off? | The domain's `winds_down?/1` names the events that only end something. Dispatch: `complete` and `cancel`. They pass the domain's own rules as before |
| And history? | Replay asks neither the switch nor `check/2`. What was admitted stays readable, whatever is off now |
| Can the switch be switched? | No, nor what it reads: turned off, neither could be turned on again. Boot refuses it |
| What if a domain or the switch answers nonsense? | Anything but `true` is off |
| Does it touch the key fence? | No. Neither event has a `:pubkey` field and no key is bound. The reviewed type inventory hash of `coop_substrate.key_fence` is re-pinned in `formal/registry.json` for exactly these two added types |

## Use

```sh
mix extension list             --chapter C --tenant T   # ON, OFF, ALWAYS ON, ABSENT
mix extension enable  dispatch --chapter C --tenant T   # says what it does, then asks
mix extension disable dispatch --chapter C --tenant T
```

The key stays on the administrator's machine, which computes the command itself and signs
nothing else, as in [specification approvals](2026-12-23-specification-approvals.md).

A module that can be switched adds to its domain:

```elixir
def extension, do: %{id: "ovens", version: "1.0.0", specification: "<digest>", requires: []}
def winds_down?(env), do: false   # optional
```

Each of its events must carry `tenant_id`. One without it is never admitted while switched.

## Switching a module

```elixir
config :coop_substrate, :domain_switch, by: :extensions, slots: [:dispatch]
```

`slots` is empty. Dispatch can be switched and is tested so, but switching it refuses its
events for every tenant that has not enabled it, so when is the owner's decision. In order:

1. Upgrade every release that opens the ledger (rule P9).
2. Approve the specification and enable the running release, for each tenant that uses it.
   `mix extension list` shows `ALWAYS ON … enabled 0.1.0`.
3. Add the slot to `slots` and deploy. Nothing stops.

An upgrade that changes `version`, `specification` or `requires` is off from its first boot
until it is enabled. Until then only winding down is admitted.

## Evidence

- [The rules](../../apps/proof_bank_core/test/activations_test.exs), and
  [the switch on the ledger](../../apps/coop_substrate/test/extension_activation_test.exs):
  restart, upgrade, rollback, one batch, winding down, bad configurations, and Dispatch as it is.
- [Over HTTP](../../apps/task_host/test/task_host/web/extensions_test.exs), including a server
  that asks for a signature on something other than what was shown.
- 23 deliberate breaks, 13 of `Activations` and 10 of the port, each fail those tests. They
  are not in the tree.

## Limits

- **That a release implements its specification is its author's word.** Conformance tests say
  so for Dispatch; nothing here checks it, and a changed module that keeps its `version` stays
  on. Binding a release to the bytes that run is package provenance (E5).
- **This decides what is admitted to the ledger, not what a process does.** A module's own
  service still starts, and a switch stops none of its reads or its writes elsewhere. Dispatch's
  own database is outside it.
- `winds_down?/1` is trusted like the rest of the module: one that always says yes is never off.
- **The rules X1–X6 are not a `domain-spec.v1` document.** The format has no fields that
  change and no links between records, and this needs both. They are held by tests alone, with
  no Lean model.
- Requirements name an extension, not a version of it.
- Not built, of E1: supervision of a module's processes, health and restart.

## Verify

```sh
(cd apps/proof_bank_core && mix test --no-start test/activations_test.exs)
(cd apps/coop_substrate && mix test test/extension_activation_test.exs test/domain_port_test.exs)
(cd apps/task_host && mix test test/task_host/web/extensions_test.exs)
```

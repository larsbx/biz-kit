# UI schema coverage V1 — wave 0 (completes U1)

Refs #460. Builds on the app-level inventory ([U1](2026-11-28-ui-inventory-v1.md)).

U1 listed every application and source file but did not say which of them
carry a schema, or what each field and action is. This increment adds that
review queue at schema level. It attests nothing as mapped.

## What is discovered

| Source | Discovery | Granularity |
| --- | --- | --- |
| `CoopSubstrate.Protocol.TypeRegistry` | `scripts/ui_contract/registry_export.exs` writes `docs/contracts/ui-event-schemas-v1.json`; the UI descriptor workflow re-exports it and fails on any difference | each event type (the admitted action) and each payload field, with roles, disclosure class, stream and field type |
| Ash resources, Ecto schemas, structs, OpenAPI schemas under `apps/*/lib` | `scripts/ui-schema-coverage.py` scans tracked sources; a shape belongs to the module whose body it is in (mix format indentation, nested modules resolved) | each module; per-field coverage arrives with that module's adapter |
| Applications with neither | listed explicitly | each application: its contracts (wire decoders, plain maps, external services) need a domain-owned adapter or a reasoned exclusion |

Event type ownership follows the `event_types/0` sources merged by
`TypeRegistry.core_types/0`, then the configured domains
(`config :coop_substrate, :domains`). The snapshot records that list and the
gate compares it with both source texts, so a new merge source cannot be
silently attributed to `coop_substrate`.

## Coverage file

`docs/contracts/ui-schema-coverage-v1.json` classifies every discovered item
as `pending` or `excluded` (with a non-empty reason). It is bound to the
snapshot by SHA-256. `mapped` is refused: a mapping needs a descriptor
binding, which wave 1 introduces. Nothing is promoted on source presence.

The gate refuses new (unclassified), removed (stale) or changed entries,
owner changes, duplicates, unsorted lists, unknown keys and unknown versions.
`--write` reconciles the file with discovery and keeps existing statuses and
reasons; it never invents an exclusion.

```sh
python tests/test_ui_schema_coverage.py
python scripts/ui-schema-coverage.py --summary
python scripts/ui-schema-coverage.py --require-complete   # expected refusal
python scripts/ui-schema-coverage.py --write              # after a schema change
```

Re-export the snapshot after changing an event type:

```sh
cd apps/coop_substrate
MIX_ENV=test mix run --no-start ../../scripts/ui_contract/registry_export.exs \
  "$PWD/../../docs/contracts/ui-event-schemas-v1.json"
cd ../.. && python scripts/ui-schema-coverage.py --write
```

## Baseline

At this increment: 156 event types with 834 fields, 161 schema modules
(104 in dispatch, 34 in spruce_goose), and 22 applications with no discovered
schema. All 1,173 items are pending; none excluded, none mapped. The original count
included 15 Dispatch validation/change callbacks; those are not resource
schemas.

## Limits

The module scan is syntactic. It finds `use Ash.Resource`, `schema "…" do`,
`embedded_schema do`, `defstruct` and `OpenApiSpex.schema(` at module-body
indentation. `use Ash.Resource` must terminate at a comma, comment, or
end of line (optional horizontal whitespace); dotted callback modules do
not count as resources, but independently discovered shapes still count.
A shape built by a macro it does not know is not found, and a
struct that is process state is found and has to be excluded with a reason.
Changes inside an already-classified module's fields are not detected until
that module has an adapter with field-level correspondence. No renderer,
endpoint, writer or grant is added.

Next (wave 1, U3): descriptor bindings so an item can become `mapped`, and the
TaskCore/TaskHost pilot with a rendered list/detail and one existing signed
command.

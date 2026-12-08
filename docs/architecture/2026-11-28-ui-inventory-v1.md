# UI inventory V1 — U1 initial increment

Tracking: [#460](https://github.com/larsbx/biz-kit/issues/460). Baseline: `961cfd7b9dd38fab2a6b9c43260ead81ba62a501`.

The inventory enumerates every tracked umbrella application (identified by
`apps/<app>/mix.exs`) and every tracked Elixir source file under its lib
directory, plus its Mix project and README when present. This is a review
queue, not automatic schema extraction. A file can contain several modules,
no domain records, or many schemas; none are attested as mapped in V1.
Other source languages, assets, migrations and API schemas outside this
selection need explicit review in subsequent increments. The baseline
revision identifies the initial inventory, not a digest of current source
contents.

The disposition and target are proposed presentation boundaries, not
authorizations or assertions of runtime availability. V1 is offline-only
and introduces no writer, endpoint, renderer, grant or release dependency.

Run from a Git checkout:

```sh
python tests/test_ui_inventory.py
python scripts/check-ui-inventory.py
python scripts/check-ui-inventory.py --require-complete # expected refusal
```

The gate checks path coverage, closed keys, supported version, uniqueness
and explicit pending status. New or removed tracked applications or source
paths require inventory reconciliation. Changes within existing files are
not detected as schema drift by this increment. Stage new files before
checking locally; CI checks the exact PR head. The workflow does not
configure branch protection.

Schema-level coverage (every event type, field and schema module) is in
[UI schema coverage V1](2026-11-30-ui-schema-coverage-v1.md).

Next: resource/field/command adapters referencing canonical source
definitions and schema digests; separate explicit internal exclusions,
Lean structural invariants, Quint authority models and a TaskHost
correspondence pilot. Do not promote pending mappings based on source
presence. Runtime authority and disclosure must remain in existing hosts.

# package_core

Standalone packaging: a self-contained release of a locked extension and
exactly its pinned Biz-kit components, which a buyer with no Biz-kit installs
offline and may only run
([decision](../../docs/architecture/2026-12-09-package-core-standalone.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Module | Role |
| --- | --- |
| `PackageCore` | `build/5` (K1: membership active, release is the manifest's lock, exactly the pins), `issue_licence/7`, `install/5` (K2–K5: lock, component digests, entitlement, runtime licence) and `permits?/2` (K6: run that product only) |
| `PackageCore.Package` | The release, its manifest, the pins with each component's SHA-256, and the component bytes |
| `PackageCore.RuntimeLicence` | The buyer's signed licence to run one product at its source commit and lock, with exactly its bundled pins; its own tag, no expiry, no membership |
| `PackageCore.Installed` | An install; nothing removes it (K7) |

Install reads no network, clock, listing or membership, so a lapsed seller's
copies keep installing and running (S4). The host keeps the signing key:
`issue_licence/7` takes a signer function. It depends on `entitlement_core`
(offline entitlement verification) and `biz_kit_extension` (the release
lock). The rules are modelled in
`formal/quint/obligations/package_core_standalone.qnt` and
`formal/lean/BizKitPackageCoreStandalone.lean`;
`test/package_core/formal/standalone_replay_test.exs` drives `PackageCore`
through the model's committed traces.

```sh
mix test
python3 -I ../../formal/link/link.py mutants package_core.standalone
```

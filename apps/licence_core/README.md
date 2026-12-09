# licence_core

Offline licence verification for an owned Biz-kit installation: a pure,
dependency-free kernel ([decision](../../docs/architecture/2026-12-09-licence-core-verification.md),
[ADR](../../docs/architecture/2026-12-09-owned-software-membership-marketplace.md)).

| Module | Role |
| --- | --- |
| `LicenceCore` | `verify/4`: a certificate against a home, a release line and what the home trusts |
| `LicenceCore.Certificate` | The licence certificate and the bytes its Ed25519 signature covers |
| `LicenceCore.RevocationList` | A signed list of revoked licence ids |
| `LicenceCore.Trust` | The pinned public keys and the revocations accepted from lists they signed |
| `LicenceCore.Home` | A home's licence state: install, receive a list, membership, network, admit a command |

No network, clock, vendor service or membership is an input to installing or
to admitting a local command, and nothing removes an installed release. The
rules are modelled in `formal/quint/obligations/licence_core_verification.qnt`,
`formal/tla/LicenceOffline.tla` and `formal/lean/BizKitLicenceCoreVerification.lean`;
`test/licence_core/formal/verification_replay_test.exs` drives `LicenceCore.Home`
through the Quint model's committed traces, and
`formal/lean/BizKitLicenceCoreEncoding.lean` proves the signed encoding injective.

```sh
mix test
python3 -I ../../formal/link/link.py mutants licence_core.verification
```

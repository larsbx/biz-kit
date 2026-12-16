# Platform blueprint — revision candidate

See [scope and audit](README.md). This specifies the intended boundary, not
the deployed configuration. Never infer live configuration from a repository
or planning graph alone.

## Authority and infrastructure

- WorkOS authenticates the provider identity; BizKit.Identity resolves explicit
  issuer/subject bindings to a stable principal. NetBird is the target private
  connectivity provider; its device membership does not create user or command
  authority. Remove Tailscale/Headscale from the target, but retain a migration
  and recovery plan until the replacement has independently passed.
- Enrolled signing credentials and current grants are verified by CoopSubstrate
  at the effect boundary; proxy headers, unix uids, session cookies, Buzz keys
  and network nodes are not interchangeable signing credentials.
- OpenBao is the intended runtime secret custodian, separated from the public
  principal registry and signed event history. Document bootstrap/unseal,
  rotation, expiry, revocation, recovery and scoped deployment identity.
  Secret values never enter ledgers, receipts, CI evidence or specs. SOPS may
  remain for explicitly reviewed bootstrap inputs until migration is proven.
- Public ingress is deny by default: each service endpoint must declare
  purpose, route, method, verification, authentication, abuse controls and
  evidence owner. Use one independently routed service name per boundary.
  Messaging webhooks terminate in narrow verified adapters, not agent runtime.
  Any outbound connection or device action requires an approved capability and
  resource scope; adapter options cannot grant new capabilities. Monitoring must
  use a separately scoped scrape edge or telemetry push with a tested route.
- Explicit immutable build artifacts and dependency pins are required; third-party
  images/toolchains use immutable digests with independent provenance and
  reviewed exceptions, not arbitrary first-party membership assertions.
  Deployment composition and code-import dependencies are distinct relations.

## Durability and recovery

The actual storage topology, resource capacity, failure domains, backup
locations and recovery targets must be observed before adoption. Do not assume
a physical NVMe mirror in a cloud VM. Require tested backup and recovery for
signed history, enrollment/grant state, artifact custody, database state and
secret bootstrap/recovery materials. A 3-2-1 claim needs actual independent
failure-domain evidence, including an off-provider copy and restore exercise.
A shared PostgreSQL cluster is a recovery domain: individual database restore
requires an appropriate database-level recovery method or isolated PITR
rehearsal, not a shared-volume rollback. Set RPO/RTO, exercise restoration and
record which data classes are covered; record failures without silent omission.

## Migration and admission

Do not assert that NixOS, Podman, restic, monitoring or an independent vault are
deployed merely because an October document names them. Derive host service
inventory, runner identity, generated config, backup commands and grant file
paths from the selected deployment revision. Reconcile obsolete references
(Quadlet vs NixOS modules, backup engine, generated snapshot policy, CI runner,
grant format) before updating runbooks. Preserve actual running writers and
recovery until evidence establishes safe migration.

Ship/native deployment own target reservation and operational execution.
Keel/Biz-kit own scoped organizational decision inputs and signed domain
admission; Graft/DevGate own source/evidence boundaries. A production proposal
is held without current, authenticated estate-stage and release evidence of
the exact source, approved target and decision. A static passing registry audit
is not that evidence. See [estate governance](estate-governance.md).

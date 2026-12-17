# Chapter key-collision audit

The audit finds retained events that the chapter key fence
(`CoopSubstrate.KeyFence`) would refuse today: within a chapter, a public key
bound by two holders, or by two restaurant bindings (grants or role keys) the
fence keeps apart. It reads the canonical `ledger` stream in global sequence
order, verifies event signatures and both hash chains through the captured
head, and returns a report only if the sequence and hash match.

The audit is the fence replayed. It folds the appender's own admission gate
over the verified prefix and, before each key event folds, asks the fence
which rules that event breaks against the gate its prefix left. A finding
therefore exists at exactly the events the current fence refuses, whatever
appender admitted them. It covers restaurant device and Dispatch grants,
declared role keys, dispatcher grants, procurement route and operator keys,
SCF accountant grants and merchant catalog grants (`CommerceCatalogGrantedV1`).
The module keeps its original name,
`CoopSubstrate.RestaurantKeyAudit`.

## Run the audit

Every release that carries the ledger has the entrypoint. It runs read-only
and never needs the appender: only EventStore's read client starts, in
read-only PostgreSQL sessions. It registers the event types of every domain
the appender boots with, Procurement's and SCF's, so it verifies a ledger
holding events of either or both. Give it the release's runtime environment
and `EVENTSTORE_*` settings, and direct the output to a location appropriate
for chapter, merchant, tenant, cooperative and key identifiers.

```sh
# From a release copy, beside a running node or with none:
bin/restaurant eval 'CoopSubstrate.ReleaseTasks.audit_keys()'
bin/procurement eval 'CoopSubstrate.ReleaseTasks.audit_keys()'
bin/scf eval 'CoopSubstrate.ReleaseTasks.audit_keys()'

# On a host that runs from a checkout:
mix run --no-start -e 'CoopSubstrate.ReleaseTasks.audit_keys()'

# On a running node, reusing its EventStore client:
bin/restaurant rpc 'CoopSubstrate.ReleaseTasks.audit_keys()'
```

It audits the ledger's stored head and prints the report as JSON. It exits 0
when no finding is open, or when every open finding is accepted (see the run
order). Otherwise it raises after printing
(`key audit: N open finding(s) of M, K accepted`). It raises without a report
when the ledger cannot be read or does not verify at that head, `as_of` is
malformed, or an ID passed in `accept:` is not acceptable
(`key audit refused: ...`). Either way `eval` and `mix run`
exit non-zero. It never halts the VM, so under `rpc` the raise ends only the
calling VM and the running node is untouched.

To repeat an audit against the same prefix, for example on a restored copy,
build `audit_keys(as_of: "SEQ:HEX")` from the report's `as_of` fields: the
global sequence and the hex global hash, joined by a colon (`0:` for an empty
ledger). The `as_of` object itself is refused. Capture the same form from the
live appender with:

```sh
bin/restaurant rpc 'h = CoopSubstrate.Log.head(); IO.puts("#{h.global_seq}:#{h.global_hash && Base.encode16(h.global_hash, case: :lower)}")'
```

An audit costs one full read and signature audit of the prefix, the same as
a boot; a restored copy isolates that work from an active deployment.
`RestaurantKeyAudit.scan/0` and `scan/1` still return the report from Elixir.

Run the synthetic, PostgreSQL-backed acceptance tests from
`apps/coop_substrate` with
`mix test test/restaurant_key_audit_test.exs test/key_fence_agreement_test.exs --warnings-as-errors`.
The appender-free entrypoint is tested by
`scripts/retirement_preflight_acceptance.exs --restore`, and in a packaged
release beside its running node by `scripts/restaurant-release-smoke.sh`.

## Run order

Run it once per ledger: restaurant, procurement, scf, and any other ledger
with these keys.

1. Before upgrading, run the new release copy's `eval` against the live
   database, or against a restored copy for a large ledger. It applies the new
   rules whatever appender is live. Remediate open findings first, especially
   procurement and SCF collisions: once the fence runs, renewing a colliding
   route or operator grant, or an accountant grant (`setup` renews a lapsed
   one), is refused until its key is rotated. Only the new release copy can
   audit accountant grants: an older release's `eval` cannot read a ledger
   holding SCF events, and its `rpc` runs the old node's fence, which holds
   no accountant key.
2. Deploy the fenced release as the singleton appender.
3. Run it again, to cover events admitted between the two runs.
4. Re-run after each remediation. Closed findings stay listed, because grants,
   procurement versions and accountant grants keep counting. A dispatcher
   grant is never revoked, so a finding that dispatchers alone hold open never
   closes. Once only such findings remain open (their `remediation` lists only
   `dispatcher`), retire each seed off the ledger, record that in the key
   custody records, and pass the findings' `id`s:

   ```sh
   bin/restaurant eval 'CoopSubstrate.ReleaseTasks.audit_keys(accept: ["EVENT_ID/RULE"])'
   ```

   It exits 0 once every open finding is accepted. Pass the same IDs on every
   later run.

## Interpret a report

The report has the schema `restaurant-key-collision-audit.v2`, its `as_of`
head, `historical_violations`, `violation_count`, `open_count` and
`accepted_count`.

`historical_violations` contains one finding per triggering event and rule,
in ledger order. A triggering event can match several rules. Each finding
includes its `id` (the triggering event's ID and the rule,
`EVENT_ID/RULE`), the rule, the `refusal` the fence gives a new event that
breaks it, the SHA-256 fingerprint of the 32 public-key bytes, the
triggering event, all earlier events that witness that rule, `open`,
`accepted` and `remediation`.

Each event includes its event ID, canonical record hash, global and stream
positions, chapter, event type, key ID, its `class`, and the applicable
merchant, tenant, role, cooperative, operator, dispatcher, SCF entity
(`entity_id`) or accountant (`accountant_id`). `revoked_in` gives the exact
grant or role-key revocation through the audited head, or `null`. Compare its
global sequence to the triggering event's sequence to tell when the revocation
occurred. `active_at_head` tells whether the binding still holds at the head:

- a restaurant grant until it is revoked;
- a role key while it is still declared on that key;
- a dispatcher always, since dispatcher grants are never revoked;
- a procurement route or operator slot while its current version is active on
  that key;
- an SCF accountant grant while its current version is active on that key,
  expiry aside;
- a merchant's catalog grant while its current version is active on that key.

A finding is `open` while any of its bindings is active at the head. The seed
sat with two holders, so the finding closes only once that seed is retired
from every binding involved, even one that looked legitimate on its own.

A finding is `accepted` when its `id` is passed in `accept:`. Only an open
finding whose active bindings are all dispatchers can be: every other binding
has a remediation on the ledger, so any other ID refuses the run with
`{:not_acceptable, ID}`.

| Rule | Retained evidence | Refusal |
| --- | --- | --- |
| `device_dispatch_key_reuse` | A restaurant device grant and a restaurant Dispatch grant use the same key in the chapter. Revoked grants count in either order. | `key_not_separate` |
| `device_role_key_reuse` | A restaurant device grant uses a currently declared role key, or a role declaration uses a key previously granted to a device in that chapter. The second order counts revoked grants. | `key_not_separate` |
| `dispatch_role_key_reuse` | The same, for a restaurant Dispatch grant. | `key_not_separate` |
| `dispatch_cross_tenant_key_reuse` | Restaurant Dispatch grants use the same key for different tenants in one chapter. Same-tenant reuse across merchants is allowed. | `key_not_separate` |
| `merchant_key_reuse` | Restaurant device or Dispatch grants repeat the same key at one merchant within a chapter. Earlier grants count even after revocation. | `restaurant_key_already_granted` |
| `holder_key_reuse` | Two holders bind the same key in the chapter: the restaurant (grants and role keys), a dispatcher grant, a cooperative's procurement route, the procurement operators, an SCF accountant id, or a merchant's catalog grants. Grants and dispatchers count forever, role keys while declared, and every active procurement, accountant or catalog version even once rotated away, deactivated or expired. One operator key serving several cooperatives is one holder, and so is one accountant id across the chapter's entities and one merchant across its own catalog versions; two accountant ids, or two merchants, on one key are two. | `key_not_separate` |

Normal admission checks take precedence over the fence. The report records
matched conditions on committed events.

`remediation` lists one step for the class of each binding still active at
the head:

| Class | Remediation |
| --- | --- |
| `restaurant_device` | Revoke the grant with `restaurant.manage revoke-device`, then enroll a new key ID with a new seed. |
| `restaurant_dispatch` | Revoke the grant, then `grant-dispatch` a new key ID with a new seed file on the Dispatch machine. |
| `governance_key` | Declare a replacement governance key, then revoke this one (`RoleKeyRevoked`) from an administrator browser or with `mix coop.owner.succeed`, never the chapter's last one. The seed has been on another machine: rotate it even once the other binding is revoked. |
| `role_key` | No shipped command revokes a steward, checkpoint or setoff-reviewer key: governance signs its `RoleKeyRevoked`. |
| `dispatcher` | No ledger revocation exists, so the finding stays open. Retire the seed off the ledger, record that in the key custody records, then, once no other binding of the finding is active, pass the finding's `id` in `accept:`. |
| `procurement_route`, `procurement_operator` | Enroll the slot with `ProcurementHost.ReleaseTasks.enroll` at its next `expected_version`, inactive or on a fresh key ([procurement host](2026-11-08-procurement-mvp-host.md)). The fence never refuses a deactivation, and a fresh key has no other holder. |
| `scf_accountant` | Rotate the accountant to a fresh key: remove `SCF_DATA_DIR/keys/scf_accountant.seed` and rerun `ScfHost.ReleaseTasks.setup()` with the same `SCF_ACCOUNTANT`, which grants the new key at the next `expected_version`; the fence admits a fresh key. No shipped command re-grants an accountant inactive. A data directory holds one accountant seed: serve each accountant id from its own, with a copy of `keys/governance.seed` ([SCF host](2026-11-16-scf-host.md)). |
| `commerce_catalog` | Governance signs the merchant's `CommerceCatalogGrantedV1` at its next `expected_version`, inactive or on a fresh key; the fence refuses neither. No shipped command signs it ([product-neutral catalog](2026-12-09-product-neutral-catalog.md)). |

## Evidence limits

A zero count describes the verified prefix of the ledger supplied to the
scanner. Establish the source and expected head independently when auditing
a backup or export. Use request or appender logs to establish rejected
attempts, and deployment or writer records to establish which admission
version handled a historical event. Use key custody records and independent
usage evidence to establish who held a private key or acted with it.

Each ledger is audited alone. A seed shared across ledgers, such as a
Dispatch key used by both a restaurant and a procurement ledger, is invisible
to it. Host-local credentials and retired systems require their own evidence
and policy scope.

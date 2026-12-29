# Dispatch assignments

Put an operator, and optionally a vehicle and a trailer, on a load, without ever promising the same one twice.

`dispatch.assignments`, revision 1. Digest `c42f009b2d41dce73b42b475250663b1e340ce5cd98c1c37eb68230380d7ba7f`.

## The rules, in the owner's words

- **D1**: Only declared governance grants a dispatcher key, once per tenant and key id.
- **D2**: Only a key granted for the tenant, with the public key it was granted with, plans or moves its assignments.
- **D3**: An assignment id is planned once per tenant.
- **D4**: An assignment only moves as listed, at the expected version, and what is finished stays.
- **D5**: An operator, a vehicle and a trailer are each on at most one active assignment.
- **D6**: Completing or cancelling frees what was held.
- **D7**: Kinds and tenants do not mix.

## What will be enforced

Whatever is not listed here is refused, and a refused request changes nothing. Fields never change once written. Every change of status names the version it saw, and is refused if the record has changed since.

- Role **governance**: a signer the chapter's governance declared.

### dispatcher

A key that may act for a tenant.

- Identified by `tenant_id` and `key_id`. That combination is used once and never again.
- Always has `dispatcher_id` and `pubkey`.
- Names a signer by `key_id` and `pubkey`.
- Final once `GRANTED`.

What can happen to it:

- **grant** makes a new dispatcher, GRANTED. Allowed for the role governance. (D1)

### assignment

An operator, and optionally a vehicle and a trailer, on a load.

- Identified by `tenant_id` and `assignment_id`. That combination is used once and never again.
- Always has `load_id` and `operator_id`.
- May have `vehicle_id` and `trailer_id`.
- Final once `COMPLETED` or `CANCELLED`.

What can happen to it:

- **plan** makes a new assignment, PLANNED. Allowed for the signer named by a dispatcher that is GRANTED with the same `tenant_id`. (D2, D3)
- **activate** takes it from PLANNED to ACTIVE. Allowed for the signer named by a dispatcher that is GRANTED with the same `tenant_id`. (D2, D4, D5)
- **complete** takes it from ACTIVE to COMPLETED. Allowed for the signer named by a dispatcher that is GRANTED with the same `tenant_id`. (D2, D4, D6)
- **cancel** takes it from PLANNED or ACTIVE to CANCELLED. Allowed for the signer named by a dispatcher that is GRANTED with the same `tenant_id`. (D2, D4, D6)
- The same `operator_id`, `vehicle_id` or `trailer_id` (each on its own) is never on two records of assignment with the same `tenant_id` while both are ACTIVE. What would break this is refused. (D5, D6, D7)

### Tools an agent may call

None.

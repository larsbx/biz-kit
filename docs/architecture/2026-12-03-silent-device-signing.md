# Silent device signing: a permitted person's click is the signature

Amends [decide](2026-10-18-decide.md). Every act in `/app` opened a "Sign
this command?" dialog of raw JSON. A person who holds the grant for the act
should not have to sign twice.

## Decision

- **Operator and reviewer acts sign on the click.** Accept, propose, start,
  submit evidence, add a todo, review and the rest are signed by the
  device's key as soon as the page has decoded the prepared bytes and found
  them to be exactly the act chosen. No dialog opens.
- **Governance acts and batches still confirm.** What the governance key
  signs (`exact`: grants, revocations, offboarding, knowledge review) and
  every batch (readiness, chapter offboarding, owner backfill) are shown
  decoded before signing, because they grant or end access.
- **Nothing about custody changes.** The key stays on the device,
  non-extractable. The server holds no key and signs nothing in a person's
  name. The ledger admits a command only under the signer's active grant,
  so "has permissions" is still decided by the ledger, not the page.

## Consequences

- The page still refuses to sign anything that is not exactly the chosen act
  (`device.isExpectedCommand`). That check is now the only guard between the
  click and the signature.
- `#status` keeps the last recorded `seq` and the decoded command
  (`data-seq`, `data-signed`), which the browser tests assert on.
- Revoking a device asks its own yes/no question and then signs silently.

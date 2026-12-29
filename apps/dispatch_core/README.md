# DispatchCore — portable last-mile policy from Eatsbot

This source-attributed first slice salvages Eatsbot's unlocalized delivery
transition graph (13 edges) and makes a stricter, generic candidate last-mile
state/evidence policy.

- \`DispatchCore.LegacyDelivery\` preserves *exact* permitted source edge
  pairs for source characterization and migration/replay comparisons.
- \`DispatchCore.LastMile\` enforces merchant scope and producer classes,
  stable event IDs, optimistic versions, pickup/exception/delivery proof
  references and replay idempotency. Cancellation does **not** erase real
  observed delivery, and uncertainty holds physical status instead of
  automatically inventing failure.

This is a **pure policy**, not a live transport writer, GPS verifier,
authenticated driver grant or payment service. Existing \`apps/dispatch\` owns
all operational transport state. Existing FulfillmentCore owns the
Commerce-to-Dispatch handoff and cancellation/proof transport protocol.
The host must verify signed producer identity and genuine physical evidence
and append its own canonical business events. Proof references alone do not
prove customer receipt, cash movement or final settlement.

No Ash tables, database, Telegram adapter, personal-data fields or legacy
delivery bearer tokens are imported.

Run \`cd apps/dispatch_core && mix test --no-start\`. CI also verifies
standalone compilation/test outside the umbrella. See biz-kit salvage
issue #176 and the R0–R6 decommission plan in PR #175.

**Characterization.** `test/eatsbot_characterization_test.exs` checks this core
against the old eatsbot's recorded behaviour, pinned by sha256 to
`larsbx/eatsbot@15a201e` (rebuild slice 1): every pair of legacy delivery states is valid exactly when it was, and the next states offered match.

**Assignments on the ledger.** `DispatchCore.Admission` is specified as a domain in
[the decision](../../docs/architecture/2026-12-22-dispatch-assignments-specification.md)
and held to it by a replay of generated histories (`dispatch_core.assignments`, I6).
The same domain as a document to approve is [`priv/spec/assignments.md`](priv/spec/assignments.md),
generated from the JSON beside it; tests made from that document alone hold the code to it too.

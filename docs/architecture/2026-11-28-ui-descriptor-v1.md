# UI descriptor V1 — offline TaskCore pilot

Refs #460. Builds on merged #461. The pure checker lives in scripts during the
proof-first increment; it is not an extension, production app or API.

Two task lifecycle event descriptions (start and cancel) are checked directly
against TaskCore.Admission.event_types/0 and TaskCore.Readiness.moves/0.
The pilot deliberately supplies explicit approved field types, dispositions,
roles, scope stream and moves, so changed canonical metadata refuses instead
of silently generating a new UI. The validator separately fixes the permitted field modes for these two IDs.
The cancellation reason is the sole proposed
user input; all other payload fields are context, not client authority.
Event payload shapes are not HTTP request shapes. Host action bindings,
actual context provenance, current grants, signatures, consent and revision
checks remain obligations before enabling any renderer or submission.

The task dependency resource maps the real Feed.View.dependencies/3 result:
full scope and task identity, version, blocked flag, and predecessor/successor
edges carrying defining event identities. Fields are internal-only in this
offline pilot. A correspondence fixture checks actual projection keys and
types, scoped edges and negative controls; it is not a proof for all states.
The projection function does not authenticate readers; nothing calls it from
a new endpoint. The portable workflow loads only that module from the ledger
app, so unrelated remote function warnings are expected; this does not
compile or test the full ledger host. No arbitrary execution is provided.

V1 does not support general recursive value types, exact monetary encoding,
wire serialization or field-level access enforcement. It is a narrow
structural seed, not the completed reusable contract. Neither inventory
status nor application coverage is promoted. Next obligations: typed
projection descriptors from multiple domains, explicit trusted context
bindings and approved command transport, Lean soundness and Quint authority
models, then a real TaskHost browser correspondence pilot.

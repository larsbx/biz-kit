# Exact quantities and Dispatch read-model pilot

This increment merges current main (19e8ae28) into the PR branch, preserving
ResearchCore proofs, signed review work and the corrected portfolio and
characterization inventories. It integrates the UI Lean targets into the
combined formal build and audit without removing any existing target.

Quantities use canonical decimal numerator and positive denominator strings
and an explicit trusted unit. Fractions must already be reduced; zero is
represented with denominator one. Conversion to an existing bounded integer
wire requires denominator one, exact unit and safe integer bounds. No unit
conversion or rounding. This codec is not a new InventoryCore wire version.
Lean proves the abstract integral conversion property and canonical zero;
runtime GCD and decimal codec refinement remain separate obligations.

The Dispatch pilot maps actual OpenApiSpex modules Trip, TripList and
LocationConsent via a closed allowlist. It preserves the distinction between
required nullable values and absent fields, nested consent, UUIDs, date-time
formats and trip status enumeration. No runtime values, device signatures,
location disclosure, authority or mutation are exposed. This is metadata
correspondence, not OpenAPI validation or host ACL refinement. The adapter
supports only this narrow subset; all output fields remain internal.
Remaining: broader schema dialect, recursive refinement, Quint
session/revision/consent model, host-authorized UI and browser evidence.

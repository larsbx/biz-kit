# UI field algebra and Inventory receive pilot

Extends #462, tracking #460. The generic offline checker compares uniquely
named field maps with an independent trusted field-policy map. It refuses
unknown types/modes, missing/extra fields, changed type, presence or
disposition, and required fields marked internal. TaskCore now uses this
checker with actual event payload specs and its explicit context policy.

Inventory's receive V1 mapping is an independently specified field policy
compared to actual InventoryCore.Wire.decode/2 behavior: every field
deletion, extra field, scope substitution and integer limits. It is a
fixture-based correspondence, not exhaustive decoder equivalence.
Quantity retains a positive-integer semantic type; unit is trusted context.
No renderer, input binding, writer, authority or new endpoint is added.

Lean models normalized field rows and proves exact field equality,
completeness for well-formed canonical rows, individual field well-formedness,
input-policy equality, name coverage, preservation of trusted uniqueness,
changed mapping refusal and context-not-input. Map normalization, trusted
policy construction and the relation to Elixir are outside the abstract
theorems. Eight named finite controls compare executable Lean and Elixir
results; the eight controls use the same named fields in sorted order. A separate
Lean example exercises duplicate rows, which cannot occur in normalized maps.
No claim of all-input runtime refinement. Existing formal gate builds,
kernel-replays and axiom-audits the new library.

Remaining: full recursive value algebra (including exact money and units),
canonical resource/relationship mapping, wire/request binding, Lean runtime
refinement and Quint authorization interleavings, then actual UI rendering.
All 32 app dispositions remain pending in the inventory.

# I6 Quint source-bound selection and obligation certificate

Follow-on to merged #500 and #501, base
`90bfddaae3d387f24cd2efc6860c94bbd613f3ee`. No source pin, model,
runtime, registry classification, or existing verification gate changes.

## Established scope

The independent byte-embedding gate checks all nine existing reviewed
pins and byte-for-byte deterministic Lean generation from
`task_host_assistant.qnt`. The untrusted generator only partitions the
exact ASCII source lines at declarations and emits closed proof
obligations. Lean's lexer and balanced-declaration recognizer check all
29 declaration names in order and both module instances. Every chunk
must independently close its delimiters and contain exactly one
declaration, and the full flat recognizer provides an executable second
check. Comments and strings are distinguished.

The closed selection fragment checks the three two-element carrier
declarations, round bound, guarded constant, all four independent
nondeterministic selections (including the full task powerset), all six
action calls with arguments and disjunctive selection, the safety
obligation and witness predicate, and both guarded/control imports.
The typed choice and obligation-clause representations render the
corresponding source tokens and denote their selections/predicates
in the existing Lean model. `choice_complete` and `selectedStep_eq`
prove the nondeterministic selection has exactly the reviewed action
relation, preserving the source label. `selected_certificate` composes
with #500, and `selected_safe`, `selected_witness`, and
`selected_control` transfer the existing unbounded safety, reachable
positive-append witness and negative control. The source receipt
is kernel-checked, not a hash substituted for syntax.

## Explicit boundary

This is **not** certification of full Quint or all action bodies.
The helper and state declarations, init, guards, record/map/set
updates, and action labels inside each body are still opaque balanced
token lists and use #500's reviewed transcription. A body mutation
is deliberately accepted by the boundary recognizer and refused
by the independent pin/byte embedding check. This demonstrates the
remaining semantic gap rather than claiming it is closed. No
direct relationship to the official Quint frontend or runtime
refinement is asserted.

Next increment: parse the expressions and sequential `val` bodies;
derive typed denotations for all eleven primed assignments including
the label, guards and helper functions; prove both directions of
the complete action relation for each guarded/control instance and
nonnegative counter closure. Keep the exact source and pin controls.

## Verification

Run with the existing checksum-pinned Lean toolchain:

```sh
python3 -I formal/link/semantic/check_quint_boundary.py
```

The dedicated job is additive. All three new modules are default
targets and remain subject to existing full inventory, fresh shard
replay and compiled axiom audit. All prior TLC/Quint model checking,
fresh sequence, runtime replay and mutation layers remain mandatory.

The additive follow-on [QUINT-BODIES.md](QUINT-BODIES.md) addresses this
document's explicit action-body boundary. The boundary recognizer and its
opaque-body negative control remain a historical and independently tested
layer; the new certificate is stricter.

# I6 Quint action-body certificate

This increment follows merged #502 (main
`a6eb6873c23bdd18a2a8180a7e2fcc1f13dfa50a`).
It is specific to the pinned AssistantEffects model and composes with
[QUINT-BOUNDARY.md](QUINT-BOUNDARY.md). The model, its instances,
the nine source pins, invariant and witness, and registry stages are unchanged.

## Source, typing and meaning

* The existing byte-embedding check still binds the actual ASCII Quint file
  to the exact Lean rows. The earlier module, finite-carrier, selection,
  predicates and instance receipts remain mandatory.
* The restricted parser consumes the complete helper/action declarations,
  with checked signature tokens, parentheses, operator precedence,
  field access, method chains, conditional expressions, literal records,
  and sequential local `val` bindings. Unknown syntax, trailing tokens,
  unbound/forward/shadowed locals and fuel exhaustion fail closed.
  The parser/elaborator uses 48 units of structural recursion fuel for
  each declaration; this is a syntax-admission limit, not a state or
  history bound.
* Extraction into sort-indexed expressions checks booleans, signed
  integers, the refined person/workspace/task carriers and task sets,
  total people maps, the answer record and exact diagnostic strings.
  All eleven state declarations and action/helper signatures are checked.
  Helpers and init cannot read state or issue recursive helper calls.
  The admitted lambda in `People.mapBy(_ => ...)` ignores its argument.
* In each of init, ask, tool, finish, revoke, prefill and sign, the
  `all` block must assign every one of the eleven state variables exactly
  once (77 assignments in total). The typed product contains no default
  frames. The frame constructor in the proof terms only abbreviates explicit
  identity assignments; extraction still requires each source target. Every RHS reads the same pre-state; a local binding extends the
  environment sequentially. Record updates preserve unspecified
  record fields. Set equality, inclusion, union and exclusion are
  extensional over the complete declared two-task carrier.
* The token witnesses are untrusted. Kernel equality receipts compare
  them with the exact source chunks; subsequent receipts run the restricted
  parser and elaborator on those tokens and check exact structural equality
  with the typed proof terms. The unsegmented extraction independently
  exercises the same parser against the full source and refuses
  unsupported changes. This is not a hash used as a semantic proof.
* `CertifiedBody` requires equality to the actual extracted `Program`.
  A separate program, state or label is not admitted under an old
  boundary-only receipt. The parser can successfully extract an altered
  well-typed term without certifying that it corresponds to the reviewed
  model; the checker refuses any different structural term.

## Correspondence and closure

`helpers_eq` proves the three extracted helper functions coincide with
the reviewed functions on every member of their declared carriers.
`init_run_eq` proves exact labelled initialization. `runAction_eq`
proves equality of enablement and the entire post-state for every action,
both values of GUARDED, every valuation in the nonnegative image and all
action arguments, including all task subsets. `assignment_eq` makes
the fieldwise consequence explicit, including the label;
`eval_field` relates each typed RHS to its evaluated post-state field. `action_holds`
and `labelled_step_iff` give both directions of the action/step relations.

The extracted semantics uses Int rounds and appended counters. The
`Nonnegative` predicate is proved on initialization, preserved on each
action/step from an admitted valuation, and proved inductively for all
reachable states of both instances. `embed_decode` and `decode_embed`
show that this domain is exactly the image of the Nat-valued reviewed
state; no saturation, overflow or finite ledger bound is introduced.
`certified_int_step` gives the full relation on admitted integer valuations
in both directions. `certified_reachable` transfers arbitrarily long
finite histories and preserves the computed label. `certified_twin`
composes with the existing bidirectional I6 interface. The guarded
obligation, reachable positive-append witness, and unguarded negative
control transfer with no new proof assumptions.

## Controls and verification

Run:

```sh
python3 -I formal/link/semantic/check_quint_bodies.py
```

The additive job checks the exact original embedding and both extraction
paths. It tests well-typed body/helper substitutions that the older
boundary accepts: they must successfully extract, exhibit a different
helper/init/enabled-transition observation on small abstract states,
and be refused a body certificate. Ill-typed, out-of-scope, partial or
duplicated assignment and forged partition controls are separate. Each
  of the 77 target names is also individually substituted with a foreign
  target and must be refused by both extraction paths.
Comment/record-field/assignment-order positives exercise normalization
without changing the pinned source. Signed and large-counter calibration
checks are not a replacement for the unbounded closure proof.

All new modules are default proof targets; the new job explicitly runs
fresh kernel replay and compiled axiom audit with the existing allowlist.
It does not replace the #502 boundary job, TLA+ receipt, full Lean proof
shards, independent Quint and TLC checks, fresh sequences, runtime
replay or mutation gates. The pin still rejects altered bytes including
semantically harmless whitespace or comments.

## Limits

This is a certificate for a closed, syntactically restricted, two-person,
two-workspace, two-task model with unbounded integer counters. The
source language's strings and sets are refined to these declared
carriers; there is no certification of the general Quint frontend,
general effect/type system, arbitrary strings/maps/sets, or arbitrary
Quint syntax. The existing independent Quint typecheck/model checking
remains necessary; the wrapper/choice/obligation certificate is #502.
No correspondence with live implementation for all histories, new
I7/I8 promotion, authority change, or deployment is established.

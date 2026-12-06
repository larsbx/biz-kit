# I6 exact-source TLA+ translation certificate: OperationsChat

This is an additive follow-on to the restricted semantic foundation in
biz-kit #500 (candidate base d81553efb3dda170ffab5472b1f00c110a13aa69).
It is independent of that PR's merge remediation. The nine existing source
pins, TLA+ and Quint inputs/configurations, registry, runtime, links, committed
sequences and previous verification gates are unchanged.

## Certificate chain

1. The existing nine Git blob pins must match the worktree. The embedding
   gate additionally compares the entire generated Lean file byte-for-byte
   with deterministic regeneration from OperationsChat.tla,
   OperationsChat.cfg and OperationsChatUnfair.cfg. Regeneration is an
   explicit local operation; the gate does not rewrite stale evidence.
2. The embedding program splits the exact ASCII source into whole lines
   and complete definition chunks. Rejoining the lines with LF recovers
   the input bytes. It emits untrusted token witnesses, not semantic code.
   Lean's own total lexer checks every witness with a kernel-replayed
   ScanCert. Comments, strings and line/column information are handled
   explicitly. Chunk boundaries must close their comment state.
3. The total restricted parser checks the header/declarations, module
   definition boundaries, expressions, action calls, layout-sensitive
   junctions, sequential nonrecursive LET bindings, priming and temporal
   forms. Raw syntax is compared by decidable structural equality with
   the erasure of the indexed typed AST. Every one of the 18 post-header
   definitions, the header's three sentinel definitions, the footer and
   all configuration fields have kernel-checked certificates. The
   final source_parse_certificate composes these without recompiling
   syntax into handwritten Lean function bodies. The executable flat
   parser (without segmentation) also checks the full source against
   the identical AST. The separate part libraries bound reduction memory.
4. Expr and Formula carry value sorts, scoped locals (membership and
   freshness proofs), pre/post field reads, typed operator arguments,
   and a render-call index. Sets are extensional membership functions
   over the disjoint place/sentinel atom carrier. A source formula is
   evaluated relationally on both valuations, including scalar and
   vector UNCHANGED. In particular primed Render arguments are reads of
   the actual successor, not order-dependent imperative updates.
5. The semantic proof shows initialHolds and every parameterised and
   nullary action agree in both directions with the reviewed source
   init/guard/next functions, for any place type P with decidable
   equality and both bug flags. system_eq and parsed_twin_certificate
   compose with the pre-existing I6 certificate. The guarded singleton
   in Render's LET is proved to be a set of Places; sentinels are not
   silently truncated. raw_typeOK_exact proves unique representation
   of every valid raw valuation of the admitted sorts; encode_typeOK
   proves the converse.
6. The explicit Next AST quantifies Expand, Collapse and Ask over
   Places. Dock, RefreshWithout and RefreshWith are outside the
   quantifier, including for empty Places. vector_eq proves equality
   of the full six-field vector iff equality of the typed states.
   parsedOccurrence excludes stuttering and parsedEnabled uses
   existential nonstuttering successors of the named action. The
   resulting suffix weak fairness and quantified leads-to property
   agree with the existing Lean Spec and Returns. parsed_spec_returns
   applies the original unbounded Returns theorem. Its companion
   controls transport permanent unhealthy stutter (unfair counterexample)
   and healthy fair stutter, not a sampled or bounded liveness claim.
7. The configurations are parsed, not guessed from filenames:
   both exact bug flags, the two distinct concrete place names,
   SPECIFICATION, invariant lists and PROPERTY are checked. The
   two configured place names are explicitly represented by Bool and
   proved injective and sentinel-disjoint. The constructive bindInput
   gate returns CertifiedInput only after both checks; bound_pinned_fair
   and bound_pinned_unfair prove its success on the pinned inputs.
   pinned_fair_returns and pinned_unfair_counterexample bind the
   corresponding source/config certificates to the temporal conclusions.

The proof libraries contain no native-reduction axioms; the closed
syntax decisions use ordinary kernel reduction (decide +kernel or rfl).
In particular, the source digest is not treated as an axiom or as a
proof of translation. Python's file-read/regeneration comparison and
the reviewed pin manifest remain explicit IO/review boundary checks.

## Run the increment

With the repository's checksum-pinned toolchain installed on PATH:

    python3 -I formal/link/semantic/embed_tla.py --check
    python3 -I formal/link/semantic/test_tla_embedding.py
    python3 -I formal/link/semantic/check_tla_certificate.py

Explicit regeneration after a reviewed source change:

    python3 -I formal/link/semantic/embed_tla.py --write

The embedding must still match all pins; any semantic change also needs
a new matching typed certificate and proofs. A changed pin alone does
not recertify a changed action, frame, fairness expression or property.

The dedicated formal-links job builds the targeted correspondence,
executes source/configuration substitution controls, freshly kernel-replays
every new proof module and audits all their compiled declarations using
the existing pinned audit commit and allowlist from proof_ci.py. Every
new module is also a default Lake target subject to the existing full
inventory, shard replay and axiom audit. The new job cannot substitute
for a successful full workflow.

Retain the existing nine-pin checks and their negative controls,
independent finite Python comparisons, link stage and committed sequence
agreement, fresh Quint/TLC generation, TLC expected-violation and witness
checks, all-default-target Lean shards, and app/runtime/browser replay
and mutant gates.

## Boundary of the result

- This is the exact pinned OperationsChat source and two configurations
  in the restricted typed grammar and value universe, not a verified
  parser or semantics for general TLA+. Raw TypeOK coverage concerns
  the admitted sorts, not the entire untyped TLA+ universe. The lexer
  and grammar deliberately refuse unsupported features. No theorem
  asserting equivalence with all of SANY's parsing rules is claimed.
- The local syntax proof is stronger than a hash or a reviewed
  transcription alone. External byte IO and the comparison between
  the repository files and the embedded lines are checked by the
  source-bound gate; those IO operations are not formalized in Lean.
- The weak-fair result is conditional on the parsed Spec with
  WF_vars(RefreshWith); no strong fairness, real-time refresh bound,
  fairness from finite model checking or Returns without fairness is
  inferred.
- The exact typed transition/temporal semantics is not a runtime
  refinement theorem for operations.js. Runtime agreement remains
  independently required. No I7/I8 promotion, authority change,
  registry reclassification, publication or deployment follows.
- No changes to the separate #500 merge-remediation track are made.

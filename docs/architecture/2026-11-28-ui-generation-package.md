# Generated application candidate — proof-bank linkage

Refs #460; extends #465. The pure generation packager binds the exact SHA-256
of bounded artifact bytes, host-supplied repository/commit/tree observation,
scope, producer identity, generated agent definition, complete trusted
catalog commitment, workspace proposal and compiled render plan, and the
actual ProofBankCore.compile/1 blueprint into one digest. The host must
supply a canonical encoder/hash for the complete mixed internal value model;
the deterministic term hash in tests is not a production wire encoding.

The agent panel exists only inside the offline draft plan. A generated
identifier colliding with the host catalog refuses. The actual catalog is
not modified. Blueprint capabilities must be empty; requested agent
features remain declarative. The blueprint and candidate are explicitly
unverified and inert. Artifact bytes are opaque; no claim they implement
the definition or derive from the stated Git source is made by this
checker. Source observations and catalog are trusted inputs. A real
generator, custody service, provenance verifier and canonical wire format
remain obligations.

Review packet construction rebuilds the package against exact bytes,
current catalog and supplied source. It requires one distinct evidence
digest and one matching receipt per obligation, matching method, candidate,
scope and trusted checking profile/policy, with checker identity distinct
from producer and a reported pass. Receipts themselves must be authenticated
and independently checked by the host; the pure comparison neither verifies
proof artifacts nor ensures independence of two different identities.
It outputs ready-for-independent-review, NOT verified or approved.
There is no promotion to the generated-agent presentation review contract.
A separate authenticated review/admission must do that.

Lean models the abstract receipt membership condition, independent checker
identity and missing receipt refusal. It does not prove hash collision
resistance, actual proof validity, identity independence, or runtime
refinement. Tests compare actual ProofBankCore output and exercise tampering,
scope, catalog, missing obligations, receipt substitution and self-checking.

Next: trusted artifact custody and retrieval, canonical byte encoding with
source verification, actual ProofBank construction/checking port orchestration,
authenticated reviewer and catalog registry with revocation, then the UI
builder and execution pipeline. No generated code or business commands run.

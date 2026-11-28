# Canonical generation commitments and scoped artifact custody

Extends PR #465. Fixes the reserved Lean identifier in the generation receipt
model (the previous Elixir generation tests passed; Lean parsing failed).
Use the existing CoopSubstrate.Canonical encoder rather than a second CBOR
implementation or Erlang's test-only term encoding. V1 embeds internal
values in tagged lists, with separately tagged atom and binary keys sorted
by type and bytes. Tuple/list, atom/binary and integer/binary remain distinct.
The envelope is domain separated. Unsupported types, oversize/deep values
and canonical encoder errors refuse. The existing encoder's 64 KiB
encoded-term and depth-32 ceilings apply after tagging; oversize packages
are refused, not silently hashed under another format. No external decoder creates atoms.
Exact encoder bytes and digest are tested against the real NIF; no claim
of formal injectivity or cryptographic collision resistance is made.

GenerationCustody.build/6 calls the existing ArtifactCustody.read/3 using
a host-authenticated principal, exact project scope and receipt locator.
It rehashes the retrieved bytes against the source commitment and rebuilds
the generation package using the canonical encoder. This is read-only.
Existing custody authorization, quota, store and signed receipt admission
are unchanged. Current read grants and byte availability remain required.
The injectable reader is a trusted test/host boundary, not an external
endpoint; tests simulate ACL refusal, missing data and byte substitution.
The review wrapper also re-reads the artifact and every obligation's
separately identified evidence bytes and checks their SHA-256 digests.
Missing, swapped, duplicate or inaccessible evidence locators refuse.
Actual ledger-backed custody integration and source Git verification remain open. No new store or writer is introduced.
The artifact receipt locator is returned alongside the content-bound package;
it is not part of the package digest or a bearer credential.

The canonical hash of the complete catalog deliberately changes if its
trusted content changes, even for unrelated entries. No activation or
proof-acceptance semantics are changed. Next: bind source verification and current authorization to a reviewed catalog
admission; model review/revocation/activation in Quint.
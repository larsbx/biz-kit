# Estate integration evidence envelope v1

Transport: UTF-8 JSON object; reject duplicate/unknown keys, noncanonical
identifiers, invalid digests and unsupported schemas. SHA-256 values below
are lowercase 64 hexadecimal characters; Git commit/tree are lowercase
40 hexadecimal characters. Hash exact retained bytes (not a reserialized
object) and authenticate the same bytes out of band. No signature algorithm,
credential, authority or trusted public key is chosen by the payload.

An operator-owned **request** has exactly:
- schema = estate.integration-request.v1
- programme_sha256: exact programme.json bytes
- task, check, lane (lean/quint/runtime/review)
- scope: chapter, tenant, project, run, task_instance (nonempty IDs)
- definition_sha256: exact adopted definition identity
- sources: nonempty list sorted by repository of {repository, commit, tree}
- inputs: map of predecessor task IDs to exact accepted receipt digests
- policy_sha256, environment_sha256, attempt, checker

A **receipt** has exactly schema = estate.integration-receipt.v1, request
(the entire request, not a mutable link), result (passed, failed, error,
cancelled, inconclusive), artifacts (nonempty list of unique SHA-256
digests), and attestation_sha256 (external attestation identity). An
attestation must bind the exact request, claimed result and artifacts to
an independently identified checker; its verification is the host's job.
Do not sign a self-referential receipt including its own signature hash.

Compare receipts with the complete operator-approved request set. Exact
programme, task, scope, definition, source, inputs, policy and environment
changes invalidate that request; the host must replace its expected set.
There is one expected request per check per current attempt; duplicate,
missing, contradictory, mismatched or malformed observations HOLD. A failure
or nonpassing outcome prevents completeness. Even all matching passes are
only `candidate-complete-unverified` until independent authenticity,
artifact availability, review, authority and domain admission are checked.
This classifier never returns VERIFIED and never writes tasks or deploys.
No general cross-store atomicity or exactly-once external effect is claimed.

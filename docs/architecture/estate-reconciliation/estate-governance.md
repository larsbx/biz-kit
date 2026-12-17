# Estate governance — consumer revision candidate

The normative source is [Estate governance v3](https://github.com/larsbx/estate-governance/blob/89f1c834032febf16aa09511fdd395429f2d038d/docs/architecture/estate-repository-template-v3.md),
not this Biz-kit document. See [scope and audit](README.md).

## Policy versus enforcement

DR-0001 adopts historical positions; DR-0006 allows any implementation
language but requires real Lean and Quint evidence, not promotional status.
DR-0007 owns the master programme and exact blueprint. Keep policy source,
registry declarations, historical evidence, contract prerequisites, code
imports and target producer/consumer edges separate.

The current registry auditor owns explicit decisions, immutable identities,
unique invariant prefixes/exports/namespaces, proposed-position stage caps,
dependency direction, code cycles and registered edge endpoints. Reciprocal
conformance is intentionally allowed. Existing v3 L0–L3 rules and historical
pins remain intact. A stricter import-class matrix, higher composition class,
two-implementation rule or revised band/stage floor must first be specified
and reviewed in Estate Governance; do not silently reinterpret an old snapshot
or prohibit reciprocal replay. Treat deployment artifact pins as a separate
relation pending that decision. Biz-kit membership and classifications must
be derived from manifests and actual dependencies; the programme graph is not
a membership register. An incomplete inventory blocks promotion.

## Executable consumer preflight

`python3 tools/estate_governance_preflight.py` verifies the existing programme
source pin, materializes only explicitly hashed regular Git objects of its
registry, upstream validators, full decision inventory and integration
programme, and executes the canonical registry audit and deterministic blueprint
check. The generated programme is checked as upstream bytes. No auditor is
vendored. CI runs mutation controls and the real pinned upstream checks in the
existing Estate integration source pin workflow. Pin updates must change the
programme and auditor pins coherently; check the exact upstream commit and
tree and decision inventory rather than consuming mutable main.

`python3 tools/estate_governance_preflight.py --production-source OWNER/REPO COMMIT`
screens a proposed source. Unknown/unregistered source, revision mismatch,
unadopted position, archived or below-stable stage are explicit refusals;
even a stable/frozen declaration in the historical registry is held absent a
current authenticated stage admission. The command emits a structured hold and
exits nonzero in production-screen mode. It does not create a second ledger,
accept a release, or modify a stage. Existing deployment/application pathways
are not rewired by this candidate.

## Remaining signed enforcement

Use the existing CoopSubstrate canonical encoding, signed append/admission
gate, scoped grants and ordered replay for a versioned estate-stage event
family, subject to upstream governance adoption. An admitted transition must
bind member/source commit/tree, policy digest, current stage/version, exact
formal execution evidence (both Lean and Quint), independent reviews, signer,
and predecessor receipt. Registry stage declarations remain historical;
untrusted receipts and stage labels cannot authorize promotion.

Before live production/blueprint execution, derive a current stage projection
from verified history, check immutable source and target identity at admission,
bind the evidence to the approved request, and revalidate revocation at the
effect boundary. Use ordinary TaskCore planning/adoption for explicitly
non-production sources; planning is not a deployment authorization. No stale
or unverifiable stage, external image, old receipt or omitted dependency can
pass a production gate.

Allocate new invariant families only through the estate registry with canonical
definitions, enforcing component, positive/negative controls and exact-source
receipts. Existing CI checks and domain authority remain in place. Extend the
estate formal models and independently test runtime correspondence before
registering an event or activating a deploy gate; present unavailable inventory
as unknown, never as passed.

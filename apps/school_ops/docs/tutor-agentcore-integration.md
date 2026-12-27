# SchoolOps proactive tutor — AgentCore integration boundary

Status: **prototype code; no student contact or learner-record writes enabled**.

SchoolOps already exists as an app in the BizKit umbrella. Importing a second copy of AgentCore or creating a new independently authoritative agent loop would be a mistake. This slice adds an in-umbrella dependency and `SchoolOps.Tutor`, which produces private candidates for a hosted, authorized tutor interaction and source-bound evidence review. It is not a deployed service.

## Intended learning loop

1. The teacher/guardian and, where appropriate, the learner authorize a narrowly scoped, revocable in-app check-in. Record purpose, time window, contact ceiling, quiet hours, tenant/learner scope, source revision and allowed classes of data in a **private** authorized store. Never silently create consent from enrollment.
2. An approved curriculum revision and observed prerequisite evidence determine a proposed *next inquiry*. Ask the learner to explain, demonstrate, identify uncertainty or request help, rather than accept a tutor's claim of proficiency. Trivium: name the concept (grammar), justify/counterexample (logic), explain or revise (rhetoric). Retain selected arithmetic, geometry and astronomy; music excluded.
3. Fresh signed TaskCore run intent, independently checked read/run grants and consent, AgentCore.Profiles.resolve, AgentCore.Preflight.prepare and durable AgentOpsStore effect leases guard actual execution. `SchoolOps.Tutor.propose/3` is **not** a substitute for these. Host must derive the AgentCore capability requirement, ensure local residency policy and impose a bounded message budget. No free-form agent self-authorization.
4. Responses are stored only in an access-controlled private learner-event store after separate authorized admission and data-minimization checks. Bind source commit, outcome, delivered item family/form, exposure, support mode, timestamp, evidence reference and teacher key/rubric revision. Use stable, idempotent event IDs, append history and audit corrections; do not overwrite past evidence.
5. Practice or assisted work drives feedback and remedial suggestions, never a mastery claim. Only reviewed, independent, unexposed evidence may become a candidate for teacher judgment. `evidence_candidate/2` always returns `mastery: :undetermined`; a qualified teacher must approve any outcome decision. Late, missing, contradictory or invalid evidence remains visible without guessing.
6. Teachers review progress summaries by outcome, taught range, source revision and support mode; learners/guardians can view appropriate records and request correction. All communications and progress changes honor opt-out, revocation, retention, export/delete policies and school/tenant separation.

## Explicit blockers before any live rollout

- Authenticated, tenant-isolated learner and guardian identities; signed, revocable consent; age-appropriate notice and opt-out; check-in frequency, quiet hours and anti-spam ceilings.
- Reviewed role grants and source-revision pinning with school-domain authorization. No learner ID, accommodation, assessment result or outreach history in this public repository, TaskCore descriptions, general logs or AgentCore profile manifests.
- Approved learner private database, encryption and retention/deletion rules, data-subject correction and incident response; access audit, key management and education privacy/legal review.
- Administrator-approved signed execution profiles, actual reviewed adapter, measured network/region isolation, tool allowlisting, recovery and idempotency. AgentCore's declared capability checks are not proof of physical enforcement.
- Teacher-authored assessment validity, key isolation, independent fresh-item controls, source rights and qualified religious-source/translation/hadith/fiqh review for Islamic studies. No tutor-generated doctrinal rulings or religious correctness judgments.
- Adversarial acceptance: unauthorized guardian, revoked consent between claim and launch, concurrent schedules, duplicate sends after crash, cross-tenant references, replayed/stale revision, prompt injection, key exfiltration, missing evidence, accessibility mismatch and teacher override.

## Deployment ownership

- Public `larsbx/school-ops`: curriculum source, source reviews and original item authoring; retain its 13×8 matrix and Grade 2 C-MATH-001 authoring authority.
- BizKit `apps/school_ops`: protected learner operations, progress projections and tutoring policy, using `agent_core`, `task_core`, `biz_kit_identity` and the shared signed ledger. No separate business ledger.
- `apps/agent_core`: neutral execution contract; cannot grade, enroll, contact learners or decide curricular mastery.

Only a later, explicitly approved implementation can activate scheduling, delivery or score persistence.

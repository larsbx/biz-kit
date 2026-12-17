# Coordinated platform and governance reconciliation — review candidate

**Status: repository-native candidate revisions, not adopted external artifact edits.**
Date: 2026-12-14. Baseline Biz-kit main `7493f47034bd02dbd63bd555e25317aabfd866d2`
(PR #533). Estate main `730c8d4f2e0aff225fdbe8ae5ec22aba7352cd8b` (PR #31)
has the same tree as the retained integration programme pin. The older four
external specification artifacts were not available for direct inspection; the
supplied twenty-point audit is the historical comparison, not a substitute for
their exact bytes. No private repository content or deployment inventory is
published here.

These four cross-linked revision candidates resolve architecture boundaries,
not deployment status:

1. [Platform blueprint](platform-blueprint.md): infrastructure and operations.
2. [Estate governance](estate-governance.md): policy ownership, inventory and
   executable checks.
3. [SpruceGoose](sprucegoose.md): orchestration, supervised execution, migration.
4. [Malleable HTML](malleable-html.md): interface and interaction authority.

Estate Governance remains the normative estate policy owner; Biz-kit consumes
its exact policy and records signed domain effects. The upstream
[master programme][programme] owns milestone sequencing, not this document.
Do not use these candidates to relabel estate positions, promote a stage,
retire a live writer, activate an adapter or approve a deployment.

## Baseline audit

| Source | Evidence and boundary |
| --- | --- |
| [BizKit.Identity][identity] | Provider-independent principal IDs, explicit issuer/subject bindings and sessions. WorkOS authentication support is not proof of a deployed configuration. |
| [Common ledger][ledger] | Signed commands, canonical encoding, ordered replay and separate existing domain authority. |
| [AgentCore][agent] | Engine-neutral approved profiles and execution leases; AgentOpsStore handles operational attempts. |
| [TaskCore estate programme][consumer] | Exact pinned source, 12 tasks; signed adoption remains a separate step. |
| [Estate v3][estate] and [DR-0001][dr1] | Current repository contract and adopted 20 historical positions; no stage promotion implied. |
| [Legacy migration][cutover] | Source code for a legacy writer and staged retirement remain; live parity/fence not established. |
| [Goose worker pool][worker] | Distinct `spruce-goose` repository; worker supervision tests, bounded model evidence, no deductive refinement proof or deployment authority. |
| [UI descriptor][ui] | Typed, offline descriptor and custody pilots; generated views do not establish permission. |
| [Release roadmap][release] | Estate BKS1–BKS6 remain separate integration obligations. |

## Twenty-point audit disposition

| Finding | Candidate disposition |
| --- | --- |
| 1 | Identity bindings and authority separated; existing principal resolver, not a compulsory four-key tuple. |
| 2 | NetBird target; private network membership does not authorize a command. Live network inventory required. |
| 3 | Explicit ingress/egress and adapter capability contracts; no unrestricted employee-agent network or device authority. |
| 4 | Distinguish legacy SpruceGoose, TaskCore, AgentCore and new Goose worker. Preserve cutover gates. |
| 5 | OpenBao target for runtime secrets; bootstrap and recovery controls unresolved, no secret migration performed. |
| 6 | Storage/durability evidence required, including independent PostgreSQL restore. No assumed physical mirror. |
| 7 | Repository estate vs infrastructure deployment composition distinguished. |
| 8 | Programme component graph is not a membership register; candidate classifications require cross-repo inventory and adoption. |
| 9 | Deployment pins outside code-dependency relation pending explicit estate class decision; current v3 only accepts L0–L3. |
| 10 | Exact-source registry preflight now executable. Signed stage, actual release target and Ship execution integration remain open. |
| 11 | A proposed estate-stage stream on the existing ledger, not a competing event store. No new event schema admitted. |
| 12 | Production-source screen fails closed; planning blueprint/source custody remains distinct from production authorization. |
| 13 | Preserve estate INV families; propose explicit platform/UI families after uniqueness review, no silent reuse of I-SYNC identifiers. |
| 14 | One normative owner, other maps reference checks; runtime evidence remains with respective repositories. |
| 15 | Current registry permits reciprocal conformance; only code edges must be acyclic. Strict class import matrix/layer rules require a versioned estate decision, not reinterpretation of historical snapshots. |
| 16 | Existing registry tests plus new consumer custody/stage refusal controls; additional stage-authentication, class and vendoring coverage to be enumerated upstream. |
| 17 | Remove obsolete implementation assumptions from the target; verify actual deployment modules and backup jobs before replacing real runbooks. |
| 18 | Separate hostname/ingress boundaries; compression is non-authoritative; interface uses signed Biz-kit effects, not Todoist/Ash as independent authority. |
| 19 | Explicitly scoped monitoring access or documented telemetry push; no invented firewall rule. |
| 20 | Recovery domain described by actual database/backup boundary; never promise isolated filesystem rollback across shared database state. |

The old assertion that the twenty positions are all awaiting adoption is
superseded by DR-0001; the current historical registry includes an archived
member. The registry is **not** a fresh estate census. Do not infer adoption or
disposition of either alleged band override or any absent platform repository.
The original external artifacts still need their exact source to produce
line-level amendments and an authoritative adoption record.

[programme]: https://github.com/larsbx/estate-governance/blob/89f1c834032febf16aa09511fdd395429f2d038d/docs/architecture/master-integration-programme-v1.md
[estate]: https://github.com/larsbx/estate-governance/blob/89f1c834032febf16aa09511fdd395429f2d038d/docs/architecture/estate-repository-template-v3.md
[dr1]: https://github.com/larsbx/estate-governance/blob/89f1c834032febf16aa09511fdd395429f2d038d/docs/decisions/DR-0001-adopt-estate-positions.md
[release]: https://github.com/larsbx/estate-governance/blob/89f1c834032febf16aa09511fdd395429f2d038d/docs/audits/biz-kit-ship-keel-2026-11-27.md
[worker]: https://github.com/larsbx/spruce-goose/tree/99610c02c822eb3db34ef340210a3d313870f88d
[identity]: ../2026-10-18-identity.md
[ledger]: ../2026-10-11-single-source-of-truth.md
[agent]: ../../../apps/agent_core/README.md
[consumer]: ../../../apps/task_core/docs/estate-integration.md
[cutover]: ../2026-11-24-sprucegoose-mama-handover.md
[ui]: ../2026-11-28-ui-descriptor-v1.md

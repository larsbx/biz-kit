# SpruceGoose orchestration — revision candidate

See [scope and audit](README.md). Separate three different surfaces that the
older spec conflated.

| Surface | Boundary |
| --- | --- |
| Legacy SpruceGoose (Elixir, `apps/spruce_goose`) | Existing standalone/legacy writer, source of historical data pending migration and fenced cutover. |
| TaskCore + TaskHost + CoopSubstrate | Source-bound blueprint, project, dependency DAG, readiness, signed admission, lifecycle, grants, artifact custody and review. |
| AgentCore + AgentOpsStore + `spruce-goose` | Engine-neutral approved execution profile, durable attempt/lease and recovery; distinct Goose supervisor as candidate contained worker. |

Do not identify a principal by a declared proxy header or Unix account. Resolve
human identity through BizKit.Identity and verified enrolled signing credentials
through existing substrate admission. A Buzz key may support collaboration but
must not be treated as an Ed25519 operator key. Multiple provider and credential
bindings are permitted; revocation is independently enforced. No second grant
database, command history or authority is introduced.

The signed blueprint adoption binds repository, exact commit/tree/path,
manifest digest, scope, SOP and required inputs. The existing source verifier
establishes exact bytes, not repository trust or current estate stage. Plan
and rehearse with explicitly identified candidate sources; execution with
production effects must also satisfy the estate preflight and a current signed
stage/release gate, not merely a green registry declaration. A successful
worker result is a candidate artifact, not task completion or review.

Engine adapters (Hermes if still required, Goose, or other reviewed executors)
are substitutable and non-authoritative. Typed Playwright is the preferred
browser adapter, with current grants and explicit per-action capability scope.
Messaging, upload and Android actions need separate adapter-specific authority,
consent, bounded targets, idempotence and recovery. Do not enable a broad tool
or network grant for the convenience of the agent.

The new Goose worker pool's Quint simulations, solver bounds, MBT and live
trace checks provide bounded evidence under stated assumptions; job success
does not prove an authorized external effect, unbounded refinement or Lean
theorem. Follow the existing AgentCore/AgentOpsStore lease and backend
reconciliation contracts. Retire the old writer only following verified
migration parity, archive, fence, replay/rollback and independent live
acceptance, as specified by the [handover](../2026-11-24-sprucegoose-mama-handover.md).
No runtime is retired or enabled here.

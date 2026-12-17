# Estate integration programme consumer (planning candidate)

Estate Governance owns DR-0007, the master component/interface graph, the
milestone DAG and the evidence protocol. This TaskCore package retains the
exact [source pin](../priv/estate_integration/source-pin.json) and four reviewed
candidate source files; it does not own a second editable roadmap.

The [blueprint](../priv/estate_integration/blueprint.json) uses the native
schema-2 workflow. Twelve milestones carry all dependency edges and four DoD
criteria each (Lean, Quint, implementation correspondence, independent
review). TaskCore's existing readiness contract binds the SOP, both source
inputs and exact adopted manifest. No new ledger, signer, execution adapter or
automatic completion path. The source pin names the governance PR candidate;
merge this consumer only after that revision is incorporated in governance main.

## Verification

From the umbrella root, run:

```sh
python3 tools/verify_estate_integration_pin.py
```

This retrieves the exact Git commit in an isolated object store, checks tree and
all four bytes without executing upstream code. The independent-package
TaskCore tests load and normalize those exact bytes, plan the real predecessor
DAG, and verify immutable readiness binding and substituted-digest refusal.
They do not exercise live host signatures, projects or backend effects.

## Adopting into a signed TaskCore project

After governance and consumer PR acceptance, identify the real chapter,
tenant and project, accountable human owner, operator and independent reviewer
with ordinary current grants. Obtain the reviewed source checkout at the
pinned commit, retain SOP and both input artifacts in custody, and authorize
the existing source-bound blueprint command using the real scope, e.g.:

```text
mix coop.blueprint CHAPTER/TENANT/PROJECT larsbx/estate-governance PINNED_COMMIT policy/integration/blueprint.json --source-checkout REVIEWED_ESTATE_CHECKOUT
```

Replace placeholders with the intentionally selected identities; the existing
signing flow must display and approve exact bytes and scope. Instantiate
"master"/"integration-v1" with unique run-specific task IDs through the normal
TaskHost workflow. No project/ledger is created by this PR. Completion
requires every criterion's independently verified custody evidence,
authenticated review and explicit lifecycle admission. Current grant and
backend reconciliation rules continue to apply. The protocol classifier's
candidate-complete-unverified status cannot satisfy these rules by itself.
A new upstream version must regenerate and verify the pin; it does not mutate
already adopted task runs. Do not decommission adapters, propagate release
authority or activate a service solely because the programme was adopted.

## Coordinated specification reconciliation

See the [four revision candidates](../../../docs/architecture/estate-reconciliation/README.md)
and their explicit source-access and live-adoption limits. The existing Estate
integration CI also executes the pinned upstream registry auditor and programme
validator via `python3 tools/estate_governance_preflight.py`. Its historical
registry screen cannot grant signed current-stage or production authorization.

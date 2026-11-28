# Composable presentation layer

Refs #460 and #462. A presentation workspace is a bounded tree of stack,
grid, tabs and component instances. Component definitions are contributed
by domain adapters and selected from a host-provided, trusted catalog scoped
to a chapter/tenant/project. The compiler emits an inert render plan;
layouts cannot introduce endpoints, renderer implementations, principals,
grants or arbitrary code. Only the exact allowlisted component identifiers
and renderer kinds are resolved. Unknown or unavailable components refuse
the whole plan with a generic error; a host must separately authorize
metadata and data before disclosure, including error behavior.

Instances have unique IDs. Connections are typed selection references from
declared output to input ports (task, order, stock, product or trip reference).
They cannot invoke a command, supply authority context, transfer records,
change scope, create multiple producers for one input, or form a cycle.
The same view can appear multiple times under distinct instance IDs.
All components must share one exact project scope for this initial version;
cross-scope dashboards require independently authorized context bindings,
not a relaxed check. Catalog entries are trusted inputs; no signature,
session or ACL verification happens in this compiler. No live records are
read or sent, no HTML or browser renderer is delivered.

The first source-correspondence example composes the verified TaskPilot
dependency and cancellation descriptors. Tests exercise closed layout
keys, scopes, missing components, type mismatches, cycles and endpoint
injection. Lean proves that an abstract list-based assembly resolves only
catalog members of the requested scope; it is not yet refinement of the
actual tree/graph compiler, and models omission rather than whole-plan
refusal. Exact runtime correspondence and graph acyclicity proofs remain.

Next: trusted component registry integrated into existing host, independent
authorization for each slot and selection, versioned context tokens,
Quint authority/revocation model, renderer with standard accessibility
and safe escaping, end-to-end browser tests, workspace persistence through
approved configuration, custom renderer allowlist. Component registration
is not activation or a grant. Existing domain command admission remains
the sole authority for effects.

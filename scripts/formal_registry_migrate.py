#!/usr/bin/env python3
"""Converts a v1 formal/coverage.json into a v2 formal/registry.json (§2.6).

Deterministic and reviewed. formal_registry.migrate_v1 groups the v1 entries:
Quint entries sharing file, main, control and invariant become one obligation
whose witnesses are their union, and each Lean entry becomes a lean block. This
converter names every group from a fixed table and adds what v1 lacks: the
catalog role, a statement where the v1 note is stale or missing, model_fit,
not_established, the guard constant, and each Lean statement as Lean prints its
type. A group or Lean theorem outside the tables raises ValueError, so an
unreviewed v1 entry fails closed. Every obligation is at `modeled`. The audit
migrates a v1 ratchet base with it in memory, so the base has the registry's ids.

  python3 -I scripts/formal_registry_migrate.py V1_COVERAGE_JSON > formal/registry.json
"""
import argparse
import json
import sys
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path

# `python3 -I` puts no script directory on sys.path: load the library by path.
_spec = spec_from_file_location("formal_registry", Path(__file__).with_name("formal_registry.py"))
lib = module_from_spec(_spec)
_spec.loader.exec_module(lib)

# The v1 group (lib.migrate_v1's <app>.<main | file stem | theorem>) -> its obligation id.
IDS = {
    "agent_core.agent_core": "agent_core.launch_authority",
    "agent_ops_store.lease_fencing": "agent_ops_store.lease_fencing",
    "barter_core.barter_core": "barter_core.preview",
    "biz-kit.biz_kit_platform": "biz-kit.authenticated_admission",
    "biz_kit_cluster.biz_kit_cluster": "biz_kit_cluster.fenced_authority",
    "biz_kit_composition.biz_kit_composition": "biz_kit_composition.preview",
    "biz_kit_extension.biz_kit_extension": "biz_kit_extension.inert",
    "biz_kit_identity.biz_kit_identity": "biz_kit_identity.revocation",
    "bizops_kb.bizops_kb": "bizops_kb.manifest_pin",
    "commerce_core.obligation": "commerce_core.tax_shares",
    "coop_substrate.coop_substrate": "coop_substrate.log",
    "coop_substrate.key_fence": "coop_substrate.key_fence",
    "dispatch.dispatch": "dispatch.exclusivity",
    "dispatch_core.dispatch_core": "dispatch_core.last_mile",
    "federation_core.federation_core": "federation_core.attribution",
    "federation_service.federation_service": "federation_service.no_resurrection",
    "fulfillment_core.fulfillment_core": "fulfillment_core.cancellation",
    "group_buy_core.group_buy_core": "group_buy_core.binding",
    "hawala_capability.hawala_capability": "hawala_capability.test_receipts",
    "inventory_core.reachable_safe": "inventory_core.stock",
    "keel.keel": "keel.temporal_ownership",
    "marketing_core.marketing_core": "marketing_core.eligibility",
    "order_core.order_core": "order_core.authorization",
    "procurement_host.procurement_host": "procurement_host.retry",
    "proof_bank_core.proof_bank_core": "proof_bank_core.no_self_promotion",
    "research_core.obligation": "research_core.release_consent",
    "restaurant_core.restaurant_core": "restaurant_core.admission",
    "restaurant_core.restaurant_key_fence": "restaurant_core.key_fence",
    "restaurant_host.restaurant_host": "restaurant_host.signs_shown",
    "sales_core.sales_core": "sales_core.consent",
    "scf_core.obligation": "scf_core.ledger_lean",
    "scf_core.scf_core": "scf_core.ledger_quint",
    "school_ops.school_ops": "school_ops.no_mastery",
    "spruce_goose.spruce_goose": "spruce_goose.cutover",
    "task_core.task_core": "task_core.runnable",
    "task_host.task_host": "task_host.held_command",
}
# Not the entry the catalog describes: the key fences, and scf_core's Quint half
# (the catalog asks for the statement projections too, which only BizKitScf states).
ADDITIONAL = frozenset({"coop_substrate.key_fence", "restaurant_core.key_fence", "scf_core.ledger_quint"})
MODEL_FIT = {**dict.fromkeys(("keel", "hawala_capability", "school_ops", "spruce_goose", "marketing_core",
                              "restaurant_host"), "loose"),
             **dict.fromkeys(("barter_core", "biz_kit_extension", "biz_kit_composition", "proof_bank_core"),
                             "by_construction")}
GUARD_CONST = {"bizops_kb.manifest_pin": "CHECK_COMPILED_PIN"}
# Replaces a stale v1 note (biz_kit_cluster, dispatch, keel) or states the model of an entry without one.
STATEMENTS = {
    "biz_kit_cluster.fenced_authority": (
        "After a heal :global keeps one CoopSubstrate.Log, and every ledger append passes the appender's "
        "head as the event store's expected version (Log.persist/2), so the store admits one append per "
        "position and a stale appender is refused (:wrong_expected_version, then :ledger_moved)."),
    "coop_substrate.key_fence": (
        "A key bound by a role declaration, a restaurant grant, a dispatcher grant, an active procurement route "
        "or an active procurement operator grant is bound by no other of these holders in its chapter: role keys "
        "and restaurant grants, each dispatcher grant, each cooperative's procurement route, and the procurement "
        "operators, who may share one key across cooperatives (CoopSubstrate.KeyFence.check/2)."),
    "dispatch.exclusivity": (
        "At most one active assignment per exclusive driver and per vehicle: the partial unique indexes "
        "one_active_per_operator, one_active_per_vehicle and one_active_per_trailer (Dispatch.Fleet."
        "Assignment), which PostgreSQL enforces under concurrent commits, and on the ledger path "
        "DispatchCore.Admission's activate check."),
    "keel.temporal_ownership": (
        "Every permission Org.can?/4 grants comes from an edge active at t of an organization valid at t: "
        "can?/4 calls Keel.Invariants.valid_at?/2 (since 117eec5), so an invalid or cyclic organization "
        "grants nothing."),
    "procurement_host.retry": (
        "ProcurementHost.Admission.run/1 re-signs a command only after the stale admission-time refusal "
        "the Log returns before appending, at most three attempts; success, any other refusal, a timeout, "
        "an exit or an exception ends it, so an outcome that may have committed is never replayed."),
    "scf_core.ledger_quint": (
        "Every reachable ledger of the two-account abstraction keeps debit-credit equality and its "
        "closed-period entries under posting, closure and reversal, an exact retry is a no-op, and a "
        "reversal without caller lines cancels its original (ScfCore.Ledger post/2, close/2, reverse/3)."),
    "task_host.held_command": (
        "The host appends a held command only with its owner's signature over exactly the held bytes, once "
        "(a hold is single-use), before the hold expires (CoopSubstrate.Commands hold and submit)."),
}
REFINEMENT = ("refinement: the model states and checks the obligation; no artifact links the Elixir "
              "implementation to the model")
# U3's honesty notes, per obligation; each obligation's list starts with REFINEMENT.
NOT_ESTABLISHED = {
    "agent_core.launch_authority": (
        "the model checks and launches in one step; TaskCore.Dispatcher.deliver/2 re-prepares after the "
        "claim and then launches, a check-then-act gap",
        "approval is a flag in a host-supplied, trusted registry; digest equality assumes the host's "
        "hash_manifest covers every field and resists collisions"),
    "agent_ops_store.lease_fencing": (
        "the model states a single external launch; gating competing business effects (candidate commits) "
        "is not modelled",
        "validate_launch_lease is a pre-check, not atomic with the external call; the SQL CAS "
        "(agent_ops.claim_attempt) is not modelled",
        "lease_fencing.qnt has no negative control module"),
    "barter_core.preview": (
        "holds by absence of code: nothing transfers barter assets and no host calls BarterCore; the model's "
        "admit and owner have no code counterpart",),
    "biz-kit.authenticated_admission": (
        "only effects admitted through CoopSubstrate.Log.append/2: Dispatch Board and spruce_goose still "
        "write their own databases",
        "the model's route has no code counterpart (the Log dispatches by type); role keys are enforced only "
        "once a role is declared; without a duplicate/2 rule, id uniqueness rests on the event store"),
    "biz_kit_cluster.fenced_authority": (
        "the fence is CoopSubstrate.Log's expected-version append to the event store, not code in this app; "
        "effects means ledger appends only",
        "other singletons' in-memory state (sessions, nonces, held commands, enrolments, quota) is not "
        "fenced and diverges per side during a partition"),
    "biz_kit_composition.preview": (
        "holds by construction: Elixir immutability discards the reserved state, the control is "
        "hypothetical, and sale and delivery have no state in this app",),
    "biz_kit_extension.inert": (
        "holds by absence of code; grants, invocations and writes are not state, so only a static check "
        "can show their absence",
        "Catalog.build/1 calls each module's manifest/0 at startup, which the model does not count; the "
        "model has one dependency edge, the code any acyclic graph with min_version"),
    "biz_kit_identity.revocation": (
        "a restart and revoke_token replace the epoch in code; the model's evict keeps it and has no "
        "restart action",
        "browser TTL sessions, the sweep and several principals are not modelled; acting means "
        "authentication only; cross-host and live revocation on Postgres"),
    "bizops_kb.manifest_pin": (
        "SHA-256 collision freedom is assumed; two documents stand for the packaged set; load(root: R) "
        "skips the pin by design (a trusted caller)",),
    "commerce_core.tax_shares": (
        "the currency-totals half (Pricing.price/3) and Tax.reverse/4; Decimal and Money conversion",
        "the theorem holds for every mask, so the largest-remainder choice rests on the property test "
        "alone"),
    "coop_substrate.log": (
        "derivedStream, seq and prev hold by construction in both main and control; only signed, "
        "authorized and unique are checked",
        "one chain in the model, two in the code (global and per stream); signatures and the gate are "
        "booleans"),
    "coop_substrate.key_fence": (
        "the core holder lumps RestaurantCore's own rules together (restaurant_core.key_fence models them); "
        "signatures, key ids and admit/3's domain refusals are abstracted",
        "revokeRole forgets every role binding of a key in a chapter; the code forgets one declaration",
        "two chapters, two keys and two dispatchers"),
    "dispatch.exclusivity": (
        "the PostgreSQL partial unique indexes themselves; Dispatch Board does not use the ledger path "
        "(DispatchCore.Admission)",
        "trailers follow the vehicle rule and are not modelled separately; the mixed-profile E2/E3 rules"),
    "dispatch_core.last_mile": (
        "the exception and held phases; refs are not authenticated evidence; LastMile has no operational "
        "writer",),
    "federation_core.attribution": (
        "the core enforces attribution only: authority from a subscription is the host's "
        "(CoopSubstrate.FederationAuthority), and the approval_verifier pilot has no atomic revocation fence",
        "transport authentication is assumed; an origin is a host"),
    "federation_service.no_resurrection": (
        "blocking, owner substitution, moderation, gossip and the local publish path; one listing",),
    "fulfillment_core.cancellation": (
        "no model action reaches failed, so dispatch :failed has no model step; transport and proof refs are "
        "abstracted; actor authentication is the host's",),
    "group_buy_core.binding": (
        "no action writes stockMoved or moneyMoved, so that conjunct holds by construction; "
        "CoopSubstrate.GroupBuys.Stock reserves stock outside this module",
        "pre-activation expiry"),
    "hawala_capability.test_receipts": (
        "a test-only adapter with no production library; paid and authority are constants, so the property "
        "holds by construction; the model's stage choice ignores the fold's monotonicity",),
    "inventory_core.stock": (
        "under concurrency is the host's serialization duty (the single Log appender); the model is "
        "sequential with one location (BizKitInventoryLocations is not the registered theorem)",),
    "keel.temporal_ownership": (
        "two booleans stand for the organization graph, its intervals and cycles: the model is loosely "
        "related to Keel.Org",),
    "marketing_core.eligibility": (
        "the core records no attribution (the model's state update is a host duty) and authenticates "
        "nothing (BizKit.MarketingBridge does)",),
    "order_core.authorization": (
        "finding: workflow/1 accepts any stage name outside @core_states (pay: :paid passes), so no payment "
        "state holds only for the built workflows; the model has four states and no stages",),
    "procurement_host.retry": (
        "that a stale refusal appended nothing is an assumed Log property; re-signing happens in the "
        "caller's closure",),
    "proof_bank_core.no_self_promotion": (
        "holds by construction: constant verification and activation states and a closed schema",),
    "research_core.release_consent": (
        "Elixir signature verification, current keys, host authority, event ordering and ledger refinement "
        "(an abstract per-record model)",),
    "restaurant_core.admission": (
        "device revocation (RestaurantDeviceRevokedV1) and the delivery step (RestaurantDeliveryStepV1) are "
        "not modelled",),
    "restaurant_core.key_fence": (
        "grants carry no key id, so admit/3's duplicate key-id refusal is not modelled and grants of one key "
        "at one merchant are one set element",
        "revokeRole has no last-governance-key refusal; grant revocation is not an action"),
    "restaurant_host.signs_shown": (
        "no action sets seedSent, so the seed half holds by construction; only signing what was shown is "
        "guarded, and the decision sits inside IO code",),
    "sales_core.consent": (
        "the code accepts at_ms 0 on a fresh key while the model's time starts at 1; evidence receipts are "
        "tenant-wide, not per key",),
    "scf_core.ledger_lean": (
        "Elixir refinement, parsing, projection extraction and single-correction admission (formal/lean/"
        "SCF.md)",
        "the Lean and Quint abstractions differ (entry lines against signed two-account balances), so "
        "nothing shows that they state the same thing"),
    "scf_core.ledger_quint": (
        "the Lean and Quint abstractions differ (entry lines against signed two-account balances), so "
        "nothing shows that they state the same thing",
        "the statement-projection half of the catalog obligation"),
    "school_ops.no_mastery": (
        "SchoolOps takes no proposal input (a fixed blueprint), so the model's propose stands for TaskCore's "
        "closed schema; free-text titles are unchecked and unmodelled",),
    "spruce_goose.cutover": (
        "the marker is an operator file independent of the database mode, so the model's atomic cutover is "
        "not true of the code; psql and writers other than the two modelled paths",),
    "task_core.runnable": (
        "re-checking runnable? before the adapter acts is a host duty",),
    "task_host.held_command": (
        "a bad signature spends the hold in code (take precedes the append), while the model keeps a refused "
        "hold live; eviction and the sweep; the session owner stands for the signer key",),
}
# Each Lean theorem's type as Lean 4.35.0 prints it (ppExpr of the constant's type), captured in
# the migration commit; `example : <statement> := @<name>` elaborates for each.
LEAN_STATEMENTS = {
    "BizKitCommerce.obligation": (
        "∀ (num den : Nat) (bases : List Nat) (mask : List Bool), 0 < den → mask.length = bases.length → "
        "List.count true mask = BizKitCommerce.extra num den bases → (BizKitCommerce.shares num den bases "
        "mask).sum = BizKitCommerce.total num den bases ∧ BizKitCommerce.extra num den bases ≤ bases.length"),
    "BizKitInventory.reachable_safe": (
        "∀ {s : BizKitInventory.Stock}, BizKitInventory.Reachable s → BizKitInventory.Safe s"),
    "BizKitResearchCore.obligation": (
        "∀ (s : BizKitResearchCore.Record) (m : BizKitResearchCore.Material) (a : BizKitResearchCore.Audience) "
        "(sponsorId operatorId : Nat), (BizKitResearchCore.eligible (BizKitResearchCore.grant s "
        "(BizKitResearchCore.Actor.sponsor sponsorId) m a) m a ↔ BizKitResearchCore.eligible s m a) ∧ "
        "(BizKitResearchCore.eligible (BizKitResearchCore.grant s (BizKitResearchCore.Actor.operator "
        "operatorId) m a) m a ↔ BizKitResearchCore.eligible s m a) ∧ ¬BizKitResearchCore.eligible "
        "(BizKitResearchCore.revoke s BizKitResearchCore.Actor.community m a) m a"),
    "BizKitScf.obligation": (
        "(∀ (s : BizKitScf.Ledger), BizKitScf.Reachable s → BizKitScf.ledgerDebits s.entries = "
        "BizKitScf.ledgerCredits s.entries) ∧ (∀ (s t : BizKitScf.Ledger), BizKitScf.Reachable s → "
        "BizKitScf.Step s t → BizKitScf.PreservesClosed s t) ∧ (∀ (s : BizKitScf.Ledger) (e : "
        "BizKitScf.Entry), BizKitScf.Admitted e → BizKitScf.lookup s.entries e.id = some e → BizKitScf.post s "
        "e = some s) ∧ (∀ (s : BizKitScf.Ledger) (original : BizKitScf.Entry) (attrs : BizKitScf.ReverseAttrs), "
        "BizKitScf.lookup s.entries original.id = some original → BizKitScf.lookup s.entries attrs.id = none → "
        "BizKitScf.Admitted original → BizKitScf.Open s attrs.date → attrs.lines = none → BizKitScf.reverse s "
        "original.id attrs = some { entries := BizKitScf.reversalEntry original attrs :: s.entries, "
        "closedThrough := s.closedThrough } ∧ ∀ (a : BizKitScf.Account), BizKitScf.ledgerMovement a "
        "(BizKitScf.reversalEntry original attrs :: s.entries) = BizKitScf.ledgerMovement a s.entries - "
        "BizKitScf.movement a original.lines) ∧ (∀ (bs : List BizKitScf.Balance), BizKitScf.resultNet bs = "
        "BizKitScf.products bs - BizKitScf.expenses bs) ∧ ∀ (bs : List BizKitScf.Balance), BizKitScf.trialNet "
        "bs = 0 → BizKitScf.totalAssets bs = BizKitScf.totalLiabilities bs"),
}


def pinned(lean):
    """A migrated lean block with its model theorem's statement from LEAN_STATEMENTS."""
    name = lean["model_theorem"]["name"]
    if name not in LEAN_STATEMENTS:
        raise ValueError(f"Lean theorem {name} has no statement in the migration table")
    return {**lean, "model_theorem": {"name": name, "statement": LEAN_STATEMENTS[name]}}


def finished(ob, o, records):
    """A migrated group as the obligation `ob`, with the tables' seeds."""
    app, first = o["app"], ob not in ADDITIONAL
    guard = {"guard_const": GUARD_CONST[ob]} if ob in GUARD_CONST else {}
    return {"app": app, "catalog_role": "first_formal_obligation" if first else "additional",
            **({"catalog_obligation_sha256": lib.digest(records[app])} if first and app in records else {}),
            "statement": STATEMENTS.get(ob, o["statement"]), "level": "modeled",
            "model_fit": MODEL_FIT.get(app, "abstracted"),
            **({"quint": o["quint"] | guard} if "quint" in o else {}),
            **({"lean": pinned(o["lean"])} if "lean" in o else {}),
            "vacuous_conjuncts": [], "not_established": [REFINEMENT, *NOT_ESTABLISHED.get(ob, ())]}


def obligation_id(group):
    if group not in IDS:
        raise ValueError(f"v1 group {group} has no id in the migration table")
    return IDS[group]


def convert(v1, records):
    """The v2 registry of a v1 coverage document of the V1_COVERAGE shape, against the
    catalog records {app id: first_formal_obligation}. Raises ValueError for a v1
    group or Lean theorem outside the tables, for two groups the table gives one id,
    and where lib.migrate_v1 does."""
    registry = lib.migrate_v1(v1, records)
    ids = {group: obligation_id(group) for group in registry["obligations"]}
    for ob in sorted(set(ids.values())):
        groups = sorted(group for group, named_as in ids.items() if named_as == ob)
        if len(groups) > 1:
            raise ValueError(f"obligation id {ob} is taken by v1 groups {groups}")
    named = {ids[group]: o for group, o in registry["obligations"].items()}
    return {**registry, "obligations": {ob: finished(ob, o, records) for ob, o in sorted(named.items())}}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[1]),
                        help="the tree whose Proof Bank catalog the catalog hashes pin")
    parser.add_argument("v1", type=Path, help="a biz-kit.formal-coverage.v1 document")
    args = parser.parse_args()
    try:
        v1 = lib.parse(args.v1.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        parser.error(f"unreadable {args.v1}: {error}")
    problems = lib.V1_COVERAGE(v1, "coverage")
    if problems:
        sys.exit(f"cannot migrate {args.v1}: {'; '.join(problems)}")
    try:
        registry = convert(v1, lib.catalog(Path(args.root)))
    except ValueError as error:
        sys.exit(f"cannot migrate {args.v1}: {error}")
    sys.stdout.write(json.dumps(registry, indent=2, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())

// guidance_core.grant: "An advisor sees a member's records only through a
// grant the member gave: explicit, scoped, time-bounded and revocable, and
// recorded with every read attempt in the member's own ledger. Membership
// alone grants an advisor nothing."
//
// Rules modelled (ADR 2026-12-09 owned software, G1; decision
// 2026-12-14-guidance-core-grant):
//   A1 grant     a read is admitted iff the advisor holds a live grant
//   A2 scope     a grant covers the one scope it names, nothing else
//   A3 term      a grant admits from the day it is given until its last day
//   A4 revoke    a revoked grant admits nothing from that moment
//   A5 ledger    every grant, refused grant, revocation and read attempt
//                appends exactly one entry to the member's ledger; nothing
//                removes one
//   A6 grantor   only the member grants: an advisor (or anyone else) cannot
//                grant itself or another advisor access
//   A7 member    an advisor's own Biz-kit membership admits nothing
// Tested by: apps/guidance_core/test/guidance_core_test.exs (contract,
// A1-A7), and linked by apps/guidance_core/test/guidance_core/formal/
// grant_replay_test.exs, which drives GuidanceCore.Ledger through this
// model's committed traces.
// Abstracted: one member's ledger, two advisors (bob also holds a Biz-kit
// membership), two scopes, a grant term of Term days; time is a day counter.
// A new grant to an advisor replaces the previous one. The ledger's entries
// are the model's; the code's carry the day as well, which the replay checks.
//
// Linked (formal/link): every action sets `label` to the behaviour it
// exercised; `links.json` lists the labels the committed traces must cover.
module guidance_core_grant_spec {
  const GUARDED: bool

  val Member = "acme"
  val Advisors = Set("ada", "bob")
  val Principals = Set("acme", "ada", "bob")
  val Members = Set("bob")          // advisors holding a Biz-kit membership
  val Scopes = Set("books", "payroll")
  val Term = 2

  type Entry = { kind: str, by: str, advisor: str, scope: str, ok: bool }

  var now: int
  var scope: str -> str             // each advisor's granted scope, "" for none
  var until: str -> int             // the first day the grant no longer admits
  var ledger: List[Entry]           // the member's ledger (A5)
  var hadRead: Set[str]             // ghost: advisors admitted a read
  var refusedAfterRead: Set[str]    // ghost: advisors refused after an admitted read
  var violated: bool                // ghost: set by the step that breaks the obligation
  var label: str                    // link label: the behaviour the last step exercised

  def live(a: str, s: str): bool = scope.get(a) == s and now < until.get(a)

  action init = all {
    now' = 0,
    scope' = Advisors.mapBy(_ => ""),
    until' = Advisors.mapBy(_ => 0),
    ledger' = List(),
    hadRead' = Set(),
    refusedAfterRead' = Set(),
    violated' = false,
    label' = "init",
  }

  action tick = all {
    now' = now + 1, scope' = scope, until' = until, ledger' = ledger,
    hadRead' = hadRead, refusedAfterRead' = refusedAfterRead,
    violated' = violated, label' = "tick",
  }

  // A6, A5. The control also lets an advisor grant.
  action grant(p: str, a: str, s: str): bool = {
    val ok = if (GUARDED) p == Member else true
    all {
      now' = now,
      scope' = if (ok) scope.set(a, s) else scope,
      until' = if (ok) until.set(a, now + Term) else until,
      ledger' = ledger.append({ kind: "grant", by: p, advisor: a, scope: s, ok: ok }),
      hadRead' = hadRead, refusedAfterRead' = refusedAfterRead,
      violated' = (violated or ok != (p == Member)),
      label' = if (ok) "grant" else if (p == a) "grant_refused_self" else "grant_refused_other",
    }
  }

  // A4, A5. Only the member revokes, at once.
  action revoke(a: str): bool = all {
    now' = now,
    scope' = scope.set(a, ""),
    until' = until.set(a, 0),
    ledger' = ledger.append({ kind: "revoke", by: Member, advisor: a, scope: scope.get(a), ok: scope.get(a) != "" }),
    hadRead' = hadRead, refusedAfterRead' = refusedAfterRead,
    violated' = violated,
    label' = if (scope.get(a) != "") "revoke" else "revoke_none",
  }

  // A1-A3, A7, A5. The control admits an advisor who holds a membership.
  action read(a: str, s: str): bool = {
    val admitted = if (GUARDED) live(a, s) else live(a, s) or Members.contains(a)
    all {
      now' = now, scope' = scope, until' = until,
      ledger' = ledger.append({ kind: "read", by: a, advisor: a, scope: s, ok: admitted }),
      hadRead' = if (admitted) hadRead.union(Set(a)) else hadRead,
      refusedAfterRead' = if (not(admitted) and hadRead.contains(a)) refusedAfterRead.union(Set(a))
                          else refusedAfterRead,
      violated' = (violated or admitted != live(a, s)),
      label' = if (admitted) "read"
               else if (scope.get(a) == "") if (Members.contains(a)) "read_refused_member" else "read_refused_none"
               else if (scope.get(a) != s) "read_refused_scope"
               else "read_refused_expired",
    }
  }

  // `any` names the action each step took (quint run --mbt), which the link needs.
  action step = {
    nondet p = Principals.oneOf()
    nondet a = Advisors.oneOf()
    nondet s = Scopes.oneOf()
    any { tick, grant(p, a, s), revoke(a), read(a, s) }
  }

  // No rule A1-A4, A6, A7 broken (A5 is the ledger itself: the replay
  // compares it entry by entry).
  val obligation = not(violated)
  // A state worth reaching (A3/A4 at their sharpest): an advisor who was
  // admitted a read is later refused.
  val obligationWitness = refusedAfterRead == Set()
}
module guidance_core_grant { import guidance_core_grant_spec(GUARDED = true).* }
module guidance_core_grant_control { import guidance_core_grant_spec(GUARDED = false).* }

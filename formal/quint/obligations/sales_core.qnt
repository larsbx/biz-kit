// Obligation (sales_core): withdrawal prevents subsequent marketing, including a
// stale regrant or a replayed grant.
//
// Rule in code: SalesCore.Consent.record/3 and allowed?/6. Every grant or
// withdrawal must be strictly newer than the key's current entry (newer/3); a
// key with no entry takes any at_ms >= 0, 0 included (basics/1). A grant's
// evidence_ref must never have been used (distinct_new_evidence?/3;
// used_receipts survives withdrawal); allowed?/6 needs status :granted.
// Abstracted: one {party, channel, jurisdiction} key; times 0..2, with NONE
// (-1) for "no time yet"; two receipts. Not modelled: receipts are
// tenant-wide, so one spent on another key is spent here too.
//
// Form: every action is one all { … } of guard conjuncts and one assignment
// to each var; step makes the nondet choices of time and receipt and passes
// them to grant(t, e) and withdraw(t). This is the form
// formal/sameness/shape.py's reachable reading (`--method reachable`) takes.
// GUARDED switches off the three fence conjuncts the control drops: grant's
// "t is newer than at" and "e is unused", and withdraw's "t is newer than at".
module sales_core_spec {
  const GUARDED: bool

  pure val T = 0.to(2)
  pure val NONE = -1
  pure val EVIDENCE = Set("e1", "e2")

  var granted: bool
  var at: int              // the entry's time (NONE: no entry)
  var used: Set[str]
  var withdrawnAt: int     // ghost: latest admitted withdrawal (NONE: none)
  var usedBefore: Set[str] // ghost: receipts used before that withdrawal
  var grantAt: int
  var grantEvidence: str

  action init = all {
    granted' = false, at' = NONE, used' = Set(), withdrawnAt' = NONE,
    usedBefore' = Set(), grantAt' = NONE, grantEvidence' = "",
  }

  action grant(t: int, e: str): bool = all {
    not(GUARDED) or t > at,
    not(GUARDED) or not(e.in(used)),
    granted' = true, at' = t, used' = used.union(Set(e)), withdrawnAt' = withdrawnAt,
    usedBefore' = usedBefore, grantAt' = t, grantEvidence' = e,
  }

  action withdraw(t: int): bool = all {
    not(GUARDED) or t > at,
    granted' = false, at' = t, used' = used, withdrawnAt' = t,
    usedBefore' = used, grantAt' = grantAt, grantEvidence' = grantEvidence,
  }

  action stutter = all {
    granted' = granted, at' = at, used' = used, withdrawnAt' = withdrawnAt,
    usedBefore' = usedBefore, grantAt' = grantAt, grantEvidence' = grantEvidence,
  }

  action step = nondet t = T.oneOf()
    nondet e = EVIDENCE.oneOf()
    any { grant(t, e), withdraw(t), stutter }

  // Marketing is allowed only on a grant newer than the last withdrawal, whose
  // receipt was not already spent before that withdrawal.
  val obligation = all {
    granted implies grantAt > withdrawnAt,
    granted implies not(grantEvidence.in(usedBefore)),
  }

  // Consent restored after a withdrawal, by a newer grant on a fresh receipt.
  val obligationWitness = not(granted and withdrawnAt != NONE)

  // A fresh key granted at time 0, as basics/1 admits at_ms 0: reachable only
  // while 0 is in T and NONE lies below it.
  val timeZeroWitness = not(granted and grantAt == 0)
}

module sales_core {
  import sales_core_spec(GUARDED = true).*
}

module sales_core_control {
  import sales_core_spec(GUARDED = false).*
}

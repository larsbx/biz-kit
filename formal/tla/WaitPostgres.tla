---- MODULE WaitPostgres ----
EXTENDS Naturals
CONSTANT Guarded
VARIABLE s
vars == <<s>>
Blank == [phase |-> "pending", withdrawn |-> FALSE, dispatched |-> FALSE]
Init == s = [db |-> Blank, prefetched |-> Blank, hasPrefetch |-> FALSE,
  owner |-> 0, snapshot |-> Blank, draft |-> Blank, clock |-> 0, bad |-> FALSE,
  rolledBack |-> FALSE, freshAfterWithdraw |-> FALSE, withdrawalLost |-> FALSE]

Decide(r, op, t) ==
  IF r.withdrawn THEN r
  ELSE CASE op = "withdraw" /\ (r.phase # "pending" \/ t >= 1) ->
    [r EXCEPT !.withdrawn = TRUE, !.phase = IF @ = "pending" THEN "cancel" ELSE @]
  [] op = "signal" /\ r.phase = "pending" /\ t >= 1 /\ t < 2 ->
    [r EXCEPT !.phase = "signal"]
  [] op = "timeout" /\ r.phase = "pending" /\ t >= 2 ->
    [r EXCEPT !.phase = "timeout"]
  [] op = "dispatch" /\ r.phase = "timeout" ->
    [r EXCEPT !.dispatched = TRUE]
  [] OTHER -> r

Tick == /\ s.clock < 3
        /\ s' = [s EXCEPT !.clock = @ + 1]
Prefetch == /\ ~s.hasPrefetch
            /\ s' = [s EXCEPT !.hasPrefetch = TRUE, !.prefetched = s.db]
Acquire(w, op) ==
  LET current == IF ~Guarded /\ w = 2 /\ s.hasPrefetch THEN s.prefetched ELSE s.db
  IN /\ s.owner = 0
     /\ s' = [s EXCEPT !.owner = w, !.snapshot = current,
                        !.draft = Decide(current, op, s.clock)]
Commit ==
  /\ s.owner # 0
  /\ s' = [s EXCEPT !.owner = 0, !.db = s.draft,
        !.bad = @ \/ s.snapshot # s.db \/ (s.db.withdrawn /\ s.draft # s.db)
                 \/ (s.db.phase # "pending" /\ s.draft.phase # s.db.phase)
                 \/ (s.db.dispatched /\ ~s.draft.dispatched),
        !.withdrawalLost = @ \/ (s.db.withdrawn /\ ~s.draft.withdrawn),
        !.freshAfterWithdraw = @ \/
          (s.owner = 2 /\ s.hasPrefetch /\ ~s.prefetched.withdrawn
            /\ s.db.withdrawn /\ s.draft = s.db)]
Rollback == /\ s.owner # 0
            /\ s' = [s EXCEPT !.owner = 0, !.rolledBack = @ \/ s.draft # s.db]
Finish == Commit \/ Rollback
Next == Tick \/ Prefetch \/ Finish \/
        \E w \in {1,2}, op \in {"signal","timeout","withdraw","dispatch"} : Acquire(w, op)
Unfair == Init /\ [][Next]_vars
Spec == Unfair /\ WF_vars(Finish)

LockedSnapshot == s.owner # 0 => s.snapshot = s.db
Safe == /\ ~s.bad /\ (s.db.dispatched => s.db.phase = "timeout")
        /\ (s.db.withdrawn => s.db.phase # "pending")
WithdrawalMonotone == ~s.withdrawalLost
LockEventuallyReleased == (s.owner # 0) ~> (s.owner = 0)
NeverFreshAfterWithdraw == ~s.freshAfterWithdraw
NeverRollbackPending == ~(s.rolledBack /\ s.db.phase = "pending")
====

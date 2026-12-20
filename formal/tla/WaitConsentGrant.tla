---- MODULE WaitConsentGrant ----
EXTENDS Naturals
CONSTANT Guarded
VARIABLE s
vars == <<s>>
Waits == {1, 2}
Absent == [w \in Waits |-> "absent"]
Init == s = [revoked |-> FALSE, phase |-> Absent, draft |-> Absent,
             held |-> {}, bad |-> FALSE]

Allowed(before, after) ==
  \/ before = "absent" /\ after = "pending"
  \/ before = "pending" /\ after \in {"progress", "queued"}
  \/ before = "queued" /\ after = "admitted"

Acquire(w, out) ==
  /\ ~s.revoked /\ w \notin s.held /\ Allowed(s.phase[w], out)
  /\ s' = [s EXCEPT !.held = @ \cup {w}, !.draft[w] = out]
Commit(w) ==
  /\ w \in s.held
  /\ s' = [s EXCEPT !.held = @ \ {w}, !.phase[w] = s.draft[w],
                      !.bad = @ \/ s.revoked]
Rollback(w) ==
  /\ w \in s.held /\ s' = [s EXCEPT !.held = @ \ {w}]
Finish(w) == Commit(w) \/ Rollback(w)
Withdraw ==
  /\ ~s.revoked /\ (s.held = {} \/ ~Guarded)
  /\ s' = [s EXCEPT !.revoked = TRUE]
Retired == /\ s.revoked /\ s.held = {} /\ UNCHANGED s
Next == Withdraw \/ Retired \/ (\E w \in Waits : Finish(w)) \/
        (\E w \in Waits, out \in {"pending", "progress", "queued", "admitted"} : Acquire(w, out))

Unfair == Init /\ [][Next]_vars
Spec == Unfair /\ (\A w \in Waits : WF_vars(Finish(w)))

NoPostWithdrawalCommit == ~s.bad
NoHeldWhenRevoked == s.revoked => s.held = {}
NeverParallel == ~(s.held = Waits /\ (\A w \in Waits : s.phase[w] # "absent"))
NeverQueuedSiblingWithdrawn == ~(s.revoked /\ s.phase[1] = "queued" /\ s.phase[2] = "pending")
EventuallyRelease == \A w \in Waits : (w \in s.held) ~> (w \notin s.held)
====

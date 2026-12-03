---- MODULE ClickSigning ----
EXTENDS Naturals
CONSTANT Guarded
VARIABLE s
vars == <<s>>
Init == s = [clicked |-> FALSE, expected |-> 0, governance |-> FALSE,
  prepared |-> FALSE, actual |-> 0, fresh |-> TRUE, confirmed |-> FALSE,
  signed |-> 0, bad |-> FALSE, appended |-> 0, settled |-> FALSE]
Eligible(x) == /\ x.clicked /\ x.prepared /\ x.expected = x.actual
  /\ x.fresh /\ (~x.governance \/ x.confirmed) /\ x.signed = 0 /\ ~x.settled
Prefill == UNCHANGED s
Duplicate == UNCHANGED s
Click(c,g) == s' = IF ~s.clicked /\ ~s.settled THEN
  [s EXCEPT !.clicked = TRUE, !.expected = c, !.governance = g] ELSE s
Prepare(c) == s' = IF ~s.prepared /\ ~s.settled /\ s.signed = 0 THEN
  [s EXCEPT !.prepared = TRUE, !.actual = c] ELSE s
Invalidate == s' = [s EXCEPT !.fresh = FALSE]
Confirm == s' = IF s.clicked /\ s.prepared /\ s.governance /\ ~s.settled THEN
  [s EXCEPT !.confirmed = TRUE] ELSE s
Cancel == s' = [s EXCEPT !.settled = TRUE]
Sign == s' = IF Eligible(s) \/ (~Guarded /\ s.prepared /\ ~s.settled) THEN
  [s EXCEPT !.signed = @ + 1, !.bad = @ \/ ~Eligible(s)] ELSE s
Admit == s' = IF s.signed = 1 /\ ~s.settled THEN
  [s EXCEPT !.appended = 1, !.settled = TRUE] ELSE s
Refuse == s' = IF s.signed = 1 /\ ~s.settled THEN [s EXCEPT !.settled = TRUE] ELSE s
Next == \/ Prefill \/ Duplicate \/ Invalidate \/ Confirm \/ Cancel \/ Sign \/ Admit \/ Refuse
        \/ \E c \in {0,1}: Prepare(c) \/ \E g \in BOOLEAN: Click(c,g)
Spec == Init /\ [][Next]_vars
Safety == /\ s.signed <= 1 /\ ~s.bad /\ s.appended <= s.signed
WitnessUnreached == s.appended # 1
====

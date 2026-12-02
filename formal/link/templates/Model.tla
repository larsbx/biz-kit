--------------------------- MODULE {{CAMEL}} ---------------------------
(* {{ID}}_ui: <what interleavings of the module's page this model covers>.  *)
(* A handler runs to completion, so each UI event is one atomic step.      *)
(* BugX re-introduces <a fault the code must not have>; its config must    *)
(* violate an invariant (formal/tla/check.sh).                             *)
EXTENDS FiniteSets

CONSTANTS Places, BugX

VARIABLES open
vars == <<open>>

TypeOK == open \subseteq Places
Init == open = {}
Toggle(p) == open' = IF p \in open THEN open \ {p} ELSE open \cup {p}
Next == \E p \in Places : Toggle(p)
Spec == Init /\ [][Next]_vars

AtMostAll == open \subseteq Places
NeverOpen == open = {}  \* witness: must be violated
=============================================================================

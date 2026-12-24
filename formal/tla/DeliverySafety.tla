---- MODULE DeliverySafety ----
EXTENDS Naturals, FiniteSets
CONSTANTS ConsentCheck, Fenced, SafeRecovery, Idempotent, Retain, Immutable
VARIABLE s
vars == <<s>>
Workers == {1, 2}
Init == s = [
  phase |-> "absent", consent |-> TRUE, version |-> 0, epoch |-> 0, holder |-> 0,
  tokenVersion |-> [w \in Workers |-> 0], tokenEpoch |-> [w \in Workers |-> 0],
  expired |-> FALSE, attempts |-> 0, requests |-> {}, keys |-> [n \in 1..2 |-> 1],
  acceptedKeys |-> {}, seen |-> {}, count |-> 0, fencedThrough |-> 0,
  absence |-> FALSE, badBegin |-> FALSE, badWrite |-> FALSE, badRetry |-> FALSE,
  binding |-> 1, deployment |-> 1, window |-> TRUE, late |-> FALSE,
  bundle |-> FALSE, cursor |-> 0]

\* One accepted source event and its complete operational bundle/receipt commit.
\* Bundle atomicity is reused as a premise, not reproved as SQL refinement here.
Admit == /\ s.phase = "absent" /\ s.consent
  /\ s' = [s EXCEPT !.phase = "pending", !.version = 1, !.bundle = TRUE, !.cursor = 1]
Live(w) == /\ s.holder = w /\ ~s.expired
  /\ s.tokenVersion[w] = s.version /\ s.tokenEpoch[w] = s.epoch
Claim(w) ==
  /\ s.consent /\ s.window /\ s.version < 8 /\ s.epoch < 3
  /\ (s.phase = "pending" \/ (s.phase = "leased" /\ s.expired))
  /\ s' = [s EXCEPT !.phase = "leased", !.version = @ + 1,
    !.epoch = @ + 1, !.holder = w, !.expired = FALSE,
    !.tokenVersion[w] = s.version + 1, !.tokenEpoch[w] = s.epoch + 1]
BeginAttempt(w) ==
  /\ s.phase = "leased" /\ s.window /\ s.version < 8 /\ s.attempts < 2
  /\ (s.consent \/ ~ConsentCheck)
  /\ (Live(w) \/ (~Fenced /\ s.tokenEpoch[w] > 0))
  /\ s' = [s EXCEPT !.phase = "unknown", !.version = @ + 1,
    !.attempts = @ + 1, !.absence = FALSE,
    !.requests = @ \cup {s.attempts + 1}, !.keys[s.attempts + 1] = s.binding,
    !.tokenVersion[w] = s.version + 1,
    !.badBegin = @ \/ ~s.consent, !.badWrite = @ \/ ~Live(w)]

\* Grant withdrawal is independent of lazy visits to individual outbox rows.
Withdraw == /\ s.consent /\ s' = [s EXCEPT !.consent = FALSE]
ObserveWithdrawal ==
  /\ ~s.consent /\ s.holder # 0 /\ s.version < 8 /\ s.epoch < 3
  /\ s' = [s EXCEPT !.version = @ + 1, !.epoch = @ + 1,
    !.holder = 0, !.expired = TRUE,
    !.phase = IF s.phase = "leased" THEN "suppressed" ELSE s.phase]
SuppressPending ==
  /\ ~s.consent /\ s.phase = "pending" /\ s.version < 8
  /\ s' = [s EXCEPT !.phase = "suppressed", !.version = @ + 1]
ExpireLease == /\ s.phase \in {"leased", "unknown"} /\ ~s.expired
  /\ s' = [s EXCEPT !.expired = TRUE]
CloseWindow == /\ s.window /\ s' = [s EXCEPT !.window = FALSE]

\* Provider receive is separate from begin and may be delayed or duplicated.
\* Dedup retention includes every in-flight request, not only timely retries.
ProviderReceive(n) ==
  LET fresh == s.keys[n] \notin s.acceptedKeys \/ ~Idempotent IN
  /\ n \in s.requests /\ n > s.fencedThrough /\ s.count < 2
  /\ s' = [s EXCEPT !.acceptedKeys = @ \cup {s.keys[n]}, !.seen = @ \cup {n},
    !.count = IF fresh THEN @ + 1 ELSE @,
    !.late = @ \/ (fresh /\ ~s.consent)]
RecordAccepted(expected) ==
  /\ s.phase = "unknown" /\ s.seen # {} /\ s.version < 8
  /\ (expected = s.version \/ ~Fenced)
  /\ s' = [s EXCEPT !.phase = "provider_accepted", !.version = @ + 1,
    !.holder = 0, !.badWrite = @ \/ expected # s.version]
\* A provider attestation fences ALL preceding in-flight attempts. Timeout,
\* eventual-consistency lookup, and ordinary 404 are deliberately insufficient.
FinalAbsence ==
  /\ s.phase = "unknown" /\ s.count = 0 /\ ~s.absence
  /\ s' = [s EXCEPT !.absence = TRUE, !.fencedThrough = s.attempts]
ReconcileAbsent ==
  /\ s.phase = "unknown" /\ s.absence /\ s.fencedThrough = s.attempts
  /\ s.count = 0 /\ s.version < 8
  /\ s' = [s EXCEPT
    !.phase = IF s.consent /\ s.window THEN "pending" ELSE "confirmed_no_effect",
    !.version = @ + 1, !.holder = 0, !.expired = FALSE]

\* Negative controls are disabled by the positive configuration.
BlindRetry ==
  /\ ~SafeRecovery /\ s.phase = "unknown" /\ s.expired /\ s.consent /\ s.window
  /\ s' = [s EXCEPT !.phase = "pending", !.holder = 0, !.badRetry = TRUE]
ForgetProviderKey ==
  /\ ~Retain /\ s.acceptedKeys # {} /\ s' = [s EXCEPT !.acceptedKeys = {}]
Deploy == /\ s.deployment = 1
  /\ s' = [s EXCEPT !.deployment = 2, !.binding = IF Immutable THEN @ ELSE 2]
RestartOrLostReply == UNCHANGED s
Next == Admit \/ (\E w \in Workers : Claim(w) \/ BeginAttempt(w)) \/
  Withdraw \/ ObserveWithdrawal \/ SuppressPending \/ ExpireLease \/ CloseWindow \/
  (\E n \in 1..2 : ProviderReceive(n)) \/
  (\E expected \in {0, s.version} : RecordAccepted(expected)) \/
  FinalAbsence \/ ReconcileAbsent \/ BlindRetry \/ ForgetProviderKey \/ Deploy \/
  RestartOrLostReply
Spec == Init /\ [][Next]_vars

BundleSafe == s.cursor = 1 => s.bundle
BindingSafe == s.binding = 1 /\ (\A n \in s.requests : s.keys[n] = 1)
NoPostWithdrawalBegin == ~s.badBegin
NoStaleWrite == ~s.badWrite
NoUnknownRetry == ~s.badRetry
AtMostOneAcceptance == s.count <= 1
SuppressionSound == s.phase \in {"pending", "suppressed", "confirmed_no_effect"} =>
  (s.count = 0 /\ s.fencedThrough >= s.attempts)
AcceptedHasEvidence == s.phase = "provider_accepted" => s.count > 0
Safety == BundleSafe /\ BindingSafe /\ NoPostWithdrawalBegin /\ NoStaleWrite /\
  NoUnknownRetry /\ AtMostOneAcceptance /\ SuppressionSound /\ AcceptedHasEvidence

\* False candidate invariants used only for witness runs.
NoAdmissionWitness == ~(s.phase = "pending" /\ s.bundle)
NoUnknownWitness == ~(s.phase = "unknown" /\ s.expired /\ s.count = 0)
NoAcceptedAfterWithdrawal == ~s.late
NoRetryWitness == ~(s.attempts = 2)
NoEvidenceAfterWithdrawal == ~(s.phase = "provider_accepted" /\ ~s.consent)
====

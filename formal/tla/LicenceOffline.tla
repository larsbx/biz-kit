---------------------------- MODULE LicenceOffline ----------------------------
(***************************************************************************)
(* A Biz-kit home and its licence under every interleaving of the vendor,  *)
(* a rogue key holder, the network and the membership service              *)
(* (docs/architecture/2026-12-09-licence-core-verification.md; ADR         *)
(* 2026-12-09 owned software, O1, O2, M1).                                 *)
(*                                                                         *)
(* The Quint model (formal/quint/obligations/licence_core_verification.qnt)*)
(* checks the rules of each step; this one checks what only interleavings  *)
(* and fairness show. Revocation lists travel through a network that may   *)
(* drop, duplicate and reorder them and may stay down for ever, so it has  *)
(* no fairness; only the home's own steps are fair. Then:                  *)
(*   NeverStopped     no interleaving stops a running home (O1)            *)
(*   OnlyVendorLists  the home believes only revocations the vendor signed *)
(*   InstallsOffline  a home holding a valid certificate the vendor has    *)
(*                    not revoked to it installs, even if the network      *)
(*                    never comes up (O2)                                  *)
(*   Served           an installed home serves its commands, whatever the  *)
(*                    network and its membership do (M1)                   *)
(*                                                                         *)
(* Three constants re-introduce the faults the design rules out; each has  *)
(* a configuration whose run must violate its property:                    *)
(*   KillSwitch  a delivered revocation, or a lapse, stops the home        *)
(*   AcceptRogue the home accepts a list the rogue key signed              *)
(*   PhoneHome   installing waits for the network                          *)
(*                                                                         *)
(* Abstracted: one home and two certificates, the vendor's valid one and a *)
(* forged one; a list is the set of ids it revokes and its signer.         *)
(***************************************************************************)
EXTENDS Naturals

CONSTANTS KillSwitch, AcceptRogue, PhoneHome

Certs == {"valid", "forged"}
Lists == [signer : {"vendor", "rogue"}, ids : SUBSET Certs]

VARIABLES
  cert,       \* the certificate the home holds
  running,    \* the home has an installed release
  revoked,    \* ids the vendor has revoked
  known,      \* ids in the lists the home accepted
  inflight,   \* lists the network holds: never consumed, so duplicated and reordered
  net,        \* "up" or "down"
  member,     \* membership: gates network services only
  stopped,    \* ghost: a running home was stopped
  served,     \* ghost: the home served a command
  cutServed   \* ghost: served while revoked to it, lapsed and offline

vars == <<cert, running, revoked, known, inflight, net, member, stopped, served, cutServed>>

TypeOK ==
  /\ cert \in Certs /\ running \in BOOLEAN /\ revoked \subseteq {"valid"}
  /\ known \subseteq Certs /\ inflight \subseteq Lists /\ net \in {"up", "down"}
  /\ member \in BOOLEAN /\ stopped \in BOOLEAN /\ served \in BOOLEAN /\ cutServed \in BOOLEAN

\* licence_core's verify: signed by the pinned key and not on an accepted list.
Valid(c) == c = "valid" /\ c \notin known

Init ==
  /\ cert \in Certs
  /\ running = FALSE /\ revoked = {} /\ known = {} /\ inflight = {}
  /\ net = "up" /\ member = TRUE
  /\ stopped = FALSE /\ served = FALSE /\ cutServed = FALSE

\* The vendor revokes the valid certificate and publishes its signed list.
Revoke ==
  /\ revoked = {}
  /\ revoked' = {"valid"}
  /\ inflight' = inflight \cup {[signer |-> "vendor", ids |-> {"valid"}]}
  /\ UNCHANGED <<cert, running, known, net, member, stopped, served, cutServed>>

\* The rogue key claims the valid certificate is revoked.
Rogue ==
  /\ inflight' = inflight \cup {[signer |-> "rogue", ids |-> {"valid"}]}
  /\ UNCHANGED <<cert, running, revoked, known, net, member, stopped, served, cutServed>>

NetUp == net' = "up" /\ UNCHANGED <<cert, running, revoked, known, inflight, member, stopped, served, cutServed>>
NetDown == net' = "down" /\ UNCHANGED <<cert, running, revoked, known, inflight, member, stopped, served, cutServed>>

Deliver(m) ==
  /\ net = "up" /\ m \in inflight
  /\ IF m.signer = "vendor" \/ AcceptRogue
       THEN LET kill == KillSwitch /\ running /\ cert \in m.ids IN
            /\ known' = known \cup m.ids
            /\ running' = (running /\ ~kill)
            /\ stopped' = (stopped \/ kill)
       ELSE UNCHANGED <<known, running, stopped>>
  /\ UNCHANGED <<cert, revoked, inflight, net, member, served, cutServed>>

Lapse ==
  /\ member' = FALSE
  /\ running' = (running /\ ~KillSwitch)
  /\ stopped' = (stopped \/ (KillSwitch /\ running))
  /\ UNCHANGED <<cert, revoked, known, inflight, net, served, cutServed>>

Join == member' = TRUE /\ UNCHANGED <<cert, running, revoked, known, inflight, net, stopped, served, cutServed>>

\* The home's own steps.
Install ==
  /\ ~running /\ Valid(cert)
  /\ PhoneHome => net = "up"
  /\ running' = TRUE
  /\ UNCHANGED <<cert, revoked, known, inflight, net, member, stopped, served, cutServed>>

Command ==
  /\ running
  /\ served' = TRUE
  /\ cutServed' = (cutServed \/ (cert \in known /\ ~member /\ net = "down"))
  /\ UNCHANGED <<cert, running, revoked, known, inflight, net, member, stopped>>

Next ==
  \/ Revoke \/ Rogue \/ NetUp \/ NetDown \/ \E m \in inflight : Deliver(m)
  \/ Lapse \/ Join \/ Install \/ Command

\* Only the home is fair: the vendor, the network and membership may do anything or nothing.
Spec == Init /\ [][Next]_vars /\ WF_vars(Install) /\ WF_vars(Command)

NeverStopped == ~stopped
OnlyVendorLists == known \subseteq revoked
SoundInstall == running => cert = "valid"
InstallsOffline == (cert = "valid") ~> (running \/ "valid" \in known)
Served == running ~> served
\* Witness: must be violated, so a revoked, lapsed, offline home is still served.
NeverCutServed == ~cutServed
=============================================================================

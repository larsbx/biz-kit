--------------------------- MODULE OperationsChat ---------------------------
(***************************************************************************)
(* Where the Operations assistant's chat is, under every interleaving of   *)
(* asking, expanding, collapsing, docking and refreshing                   *)
(* (apps/task_host/priv/static/app/operations.js: render, placeChat,       *)
(* askAssistant, dockChat, flip; docs/architecture/                        *)
(* 2026-12-02-operations-assistant.md, "The chat opens where it is asked"). *)
(*                                                                         *)
(* JavaScript runs one handler to completion, so a render is one atomic    *)
(* step: it rebuilds the panels (detaching a chat that sat in one) and     *)
(* then places the chat. A refresh may arrive without a snapshot, which    *)
(* renders the page without its panels.                                    *)
(*                                                                         *)
(* Two constants re-introduce the two faults found while building it; each *)
(* has a configuration whose run must violate an invariant:                *)
(*   BugLookup       placeChat looked the chat up by id, which misses a    *)
(*                   detached node, so the chat was lost (and the page     *)
(*                   emptied, since the lookup also fed share()).          *)
(*   BugEarlyReturn  the no-snapshot render left the number drawers, and   *)
(*                   any chat slot in them, in place.                      *)
(*                                                                         *)
(* Abstracted: a place is a panel showing one task; expanding a place      *)
(* opens that task's details there. Typing focus and caret are not         *)
(* modelled (placeChat restores them).                                     *)
(***************************************************************************)
EXTENDS FiniteSets

CONSTANTS Places, BugLookup, BugEarlyReturn

None == "none"
Tile == "tile"
Detached == "detached"

VARIABLES
  chatAt,    \* None, or the place the chat was asked from
  expanded,  \* places whose task details are open
  snapshot,  \* the page holds a snapshot (FALSE after a refresh without one)
  slots,     \* places whose chat slot is in the document
  parent,    \* where the chat's root node is: Tile, a place, or Detached
  lost       \* the chat could not be placed again

vars == <<chatAt, expanded, snapshot, slots, parent, lost>>

TypeOK ==
  /\ chatAt \in Places \cup {None}
  /\ expanded \subseteq Places
  /\ snapshot \in BOOLEAN
  /\ slots \subseteq Places
  /\ parent \in Places \cup {Tile, Detached}
  /\ lost \in BOOLEAN

Init ==
  /\ chatAt = None /\ expanded = {} /\ snapshot = TRUE
  /\ slots = {} /\ parent = Tile /\ lost = FALSE

(* One render with the state it is given: rebuild, then placeChat. *)
Render(at, exp, snap) ==
  LET rebuilt == snap \/ ~BugEarlyReturn
      detached == IF rebuilt /\ parent \in Places THEN Detached ELSE parent
      newSlots == IF ~rebuilt THEN slots
                  ELSE IF snap /\ at \in exp THEN {at} ELSE {}
      home == IF at \in newSlots THEN at ELSE Tile
      found == ~(BugLookup /\ detached = Detached)
  IN /\ slots' = newSlots
     /\ parent' = IF found THEN home ELSE detached
     /\ lost' = (lost \/ ~found)

Expand(p) ==
  /\ snapshot /\ p \notin expanded
  /\ expanded' = expanded \cup {p}
  /\ Render(chatAt, expanded', snapshot)
  /\ UNCHANGED <<chatAt, snapshot>>

(* Collapsing the task the chat sits under docks the chat. The toggle is *)
(* on the page only while it holds a snapshot.                          *)
Collapse(p) ==
  /\ snapshot /\ p \in expanded
  /\ expanded' = expanded \ {p}
  /\ chatAt' = IF chatAt = p THEN None ELSE chatAt
  /\ Render(chatAt', expanded', snapshot)
  /\ UNCHANGED snapshot

Ask(p) ==
  /\ snapshot /\ p \in expanded
  /\ chatAt' = p
  /\ Render(p, expanded, snapshot)
  /\ UNCHANGED <<expanded, snapshot>>

(* The dock button (x) is on the chat's bar, there only while the chat sits *)
(* under a task.                                                           *)
Dock ==
  /\ parent \in Places
  /\ chatAt' = None
  /\ Render(None, expanded, snapshot)
  /\ UNCHANGED <<expanded, snapshot>>

RefreshWithout ==
  /\ snapshot' = FALSE
  /\ Render(chatAt, expanded, FALSE)
  /\ UNCHANGED <<chatAt, expanded>>

RefreshWith ==
  /\ snapshot' = TRUE
  /\ Render(chatAt, expanded, TRUE)
  /\ UNCHANGED <<chatAt, expanded>>

Next ==
  \/ \E p \in Places : Expand(p) \/ Collapse(p) \/ Ask(p)
  \/ Dock \/ RefreshWithout \/ RefreshWith

(* The page keeps refreshing every 15 seconds. *)
Spec == Init /\ [][Next]_vars /\ WF_vars(RefreshWith)

(* Control: without the refresh's fairness the chat may wait forever. *)
SpecUnfair == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* The chat is always in the document, never lost. *)
ChatAttached == ~lost /\ parent # Detached

(* It is under the task it was asked from whenever that task is shown, and *)
(* otherwise waits in its tile.                                            *)
ChatWhereAsked ==
  /\ (chatAt # None /\ chatAt \in slots) => parent = chatAt
  /\ (chatAt = None \/ chatAt \notin slots) => parent = Tile

(* No chat slot without the chat: at most one, and only where it was asked. *)
NoOrphanSlot == slots \subseteq {chatAt}

(* A chat waiting through a refresh without a snapshot returns to its task *)
(* once a snapshot arrives, unless it was docked or its task collapsed.    *)
Returns ==
  \A p \in Places :
    (chatAt = p /\ p \in expanded /\ ~snapshot)
      ~> (parent = p \/ chatAt # p \/ p \notin expanded)

(* Witness: the chat is reachable under a task (the model is not vacuous). *)
NeverInline == parent \notin Places
=============================================================================

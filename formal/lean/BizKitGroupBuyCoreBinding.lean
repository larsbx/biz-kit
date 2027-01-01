import BizKitVectors

/-!
# BizKitGroupBuyCoreBinding — the binding-round obligation, unbounded

* `M` transliterates Quint `group_buy_core_spec` (formal/quint/obligations/group_buy_core.qnt),
  every var included, the ghosts `activations`, `boundAtActivation`, `stockMoved` and
  `moneyMoved` too; `guarded` is `GUARDED`. A Quint set is a list: `union1` adds an absent
  element at the end, `exclude` filters, `size` is the length, `subseteq` is membership of each
  element, and every list `M` builds from `init` holds each element once. `M` takes any buyer;
  Quint's `BUYERS` are the instance. `reachable_obligation`: every state the fenced model reaches
  satisfies Quint's `obligation`, after histories of any length.
* `P` is `GroupBuyCore.BindingRound.apply/4` with `transition/4`
  (apps/group_buy_core/lib/group_buy_core/binding_round.ex), written the way the code is, its
  verdicts the code's atoms: the envelope's checks in the code's order, then the clause the op
  has. It is the round `new/2` opens on the instance offer: one tier, whose minimum is 2 units,
  a capacity of 3 units, every pledge for one unit. `now` is before the offer's expiry and before
  every admitted pledge's (F2 plan OD5), so no admitted pledge lapses and `Group.quote/3`
  refuses no offer; a command's own pledge may be expired. A command says of its id, its keys,
  its version and its pledge only what the checks read; a `resend` is the last admitted command's
  id again. `P`'s step does not go through `sproj` or `eproj` (F2 plan D3). `snapshot/2` is a
  read, outside `P`.
* The fence. `GUARDED` switches off two conjuncts of Quint's model: `pledgeCross`'s
  `not(activated)`, which keeps the first activation, and `withdraw`'s, which refuses withdrawal
  after it. The code has the second as a clause, `:binding_pledge_cannot_be_withdrawn`, which
  the unfenced `P` (`g` false) drops. The first is no refusal in the code but an update: a
  pledge keeps `activated` once it is set. `P` keeps it in both modes, since the code holds no
  count of activations: a second activation would have no `M` image in the unfenced model,
  which counts it in `activations`. So the unfenced `P` is an unfenced `M` that never takes
  `pledgeCross` in an activated round; D5 needs only inclusion.
* `sproj` reads `P`'s state as `M`'s: the pledged buyers, whether the round is activated, the
  activation count the obligation requires (1 when activated, else 0), the buyers of the pledges
  the activating quote covered, and no stock or money moved: the module moves neither, and
  CoopSubstrate.GroupBuys.Stock reserves stock outside it. `eproj` names the `M` action an event
  is, reading the state: a pledge that brings a round not yet activated to the first tier's
  minimum is `pledgeCross`, any other pledge `pledgeJoin`, a withdrawal `withdraw`.
  `step_proj`: every `P` step either leaves the projection as it was or is the `M` step `eproj`
  names, in both modes. With `init_proj`, `BizKitVectors.Refinement.reachable_proj` (D5) gives
  `reachable_proj`: every state `P` reaches in a mode projects to one `M` reaches in that mode.
  Only the fenced mode, the code's, keeps the obligation, so the bridge (`reachable_binding`) is
  stated for it; the unfenced `M` breaks it (`Instances.control_violates`).
* Through `sproj` the activation count is read off `activated`, so the bridge's first conjunct
  says nothing of `P`. `activated_once` says it on `P`'s own fields, in both modes: a step never
  replaces or clears an activation, and a step that sets one sets it to its pledges, at least the
  first tier's minimum. `reachable_bound` states what the bridge says on `P`'s own fields for the
  fenced code: an activated round bound at least that many pledges, and each bound buyer still
  holds one.

`Instances` proves, at Quint's instance, that the fenced model reaches the witness and that the
control breaks the obligation, each by an action sequence checked by `decide`. `M.fence` lists
the two guard conjuncts only the fenced model has (`step_fence`). `Pins` restates every theorem
the registry's lean block names and pins whole each definition those statements read (the rule
is in `Pins`' header): the constants by value; `M.step`, `M.Obligation`, `M.Witness` and the
other definitions of `M`, `sproj` and `eproj` by `rfl`; `P.step` and `P.transition` by
`Pins.Code.step_oracle`, a theorem that they equal `Pins.Code`, `apply/4` and `transition/4`
transcribed a second time, at every state whose pledges have distinct buyers and distinct ids,
which every state `P` reaches has (`Pins.Code.reachable_distinct`). Tables of `M` at Quint's
instance against Quint's own values, and runs of `P` against the code's own answers, are checks
on top. No `sorry`, no `native_decide`.
-/

set_option linter.unusedSectionVars false

namespace BizKitGroupBuyCoreBinding

/-! ## M, Quint's model -/

namespace M

/-- Quint's vars, in its order: the pledged buyers, whether the round is activated, the ghost
that counts the transitions setting `activated` (it saturates at 2), the buyers bound at
activation, and the stock and money the module moves. -/
structure State where
  pledged : List String
  activated : Bool
  activations : Int
  boundAtActivation : List String
  stockMoved : Int
  moneyMoved : Int
  deriving DecidableEq, Repr

/-- Quint's actions, each at a buyer (`step` picks it from `BUYERS`). -/
inductive Action where
  | pledgeCross (b : String)
  | pledgeJoin (b : String)
  | withdraw (b : String)
  deriving DecidableEq, Repr

/-- `pure val BUYERS = Set("a", "b", "c")`. -/
def BUYERS : List String := ["a", "b", "c"]

/-- `pure val THRESHOLD = 2`. -/
def THRESHOLD : Nat := 2

/-- `s.union(Set(b))`. -/
def union1 (s : List String) (b : String) : List String := if s.contains b then s else s ++ [b]

/-- `s.exclude(Set(b))`. -/
def exclude (s : List String) (b : String) : List String := s.filter (· != b)

/-- `s.size()`. -/
def size (s : List String) : Nat := s.length

/-- `s.subseteq(t)`. -/
def subseteq (s t : List String) : Bool := s.all t.contains

/-- Quint `init`, its one initial state: nothing pledged, not activated, every count 0.
```quint
action init = all {
  pledged' = Set(), activated' = false, activations' = 0,
  boundAtActivation' = Set(), stockMoved' = 0, moneyMoved' = 0,
}
``` -/
def initial : State := ⟨[], false, 0, [], 0, 0⟩

def Init (σ : State) : Prop := σ = initial

instance (σ : State) : Decidable (Init σ) := by unfold Init; infer_instance

/-- One Quint action of `step`, `none` where its guard is false; `guarded` is `GUARDED`:
```quint
action pledgeCross(b: str): bool = all {
  not(pledged.contains(b)),
  pledged.union(Set(b)).size() >= THRESHOLD,
  not(GUARDED) or not(activated),
  pledged' = pledged.union(Set(b)), activated' = true,
  activations' = if (activations < 2) activations + 1 else 2,
  boundAtActivation' = pledged.union(Set(b)), stockMoved' = stockMoved, moneyMoved' = moneyMoved,
}
```
```quint
action pledgeJoin(b: str): bool = all {
  not(pledged.contains(b)),
  activated or pledged.union(Set(b)).size() < THRESHOLD,
  pledged' = pledged.union(Set(b)), activated' = activated, activations' = activations,
  boundAtActivation' = boundAtActivation, stockMoved' = stockMoved, moneyMoved' = moneyMoved,
}
```
```quint
action withdraw(b: str): bool = all {
  pledged.contains(b),
  not(GUARDED) or not(activated),
  pledged' = pledged.exclude(Set(b)), activated' = activated, activations' = activations,
  boundAtActivation' = boundAtActivation, stockMoved' = stockMoved, moneyMoved' = moneyMoved,
}
```
-/
def step (guarded : Bool) (σ : State) : Action → Option State
  | .pledgeCross b =>
    if !σ.pledged.contains b && decide (THRESHOLD ≤ size (union1 σ.pledged b)) &&
        (!guarded || !σ.activated) then
      some { σ with pledged := union1 σ.pledged b, activated := true,
                    activations := if σ.activations < 2 then σ.activations + 1 else 2,
                    boundAtActivation := union1 σ.pledged b }
    else none
  | .pledgeJoin b =>
    if !σ.pledged.contains b && (σ.activated || decide (size (union1 σ.pledged b) < THRESHOLD)) then
      some { σ with pledged := union1 σ.pledged b }
    else none
  | .withdraw b =>
    if σ.pledged.contains b && (!guarded || !σ.activated) then
      some { σ with pledged := exclude σ.pledged b }
    else none

/-- Quint `val obligation`:
```quint
val obligation = all {
  activations == (if (activated) 1 else 0),
  activated implies boundAtActivation.size() >= THRESHOLD,
  activated implies boundAtActivation.subseteq(pledged),
  stockMoved == 0,
  moneyMoved == 0,
}
```
-/
def Obligation (σ : State) : Prop :=
  σ.activations = (if σ.activated then 1 else 0) ∧
    (σ.activated = true → THRESHOLD ≤ size σ.boundAtActivation) ∧
    (σ.activated = true → subseteq σ.boundAtActivation σ.pledged = true) ∧
    σ.stockMoved = 0 ∧ σ.moneyMoved = 0

instance (σ : State) : Decidable (Obligation σ) := by unfold Obligation; infer_instance

/-- Quint `val obligationWitness`, which the witness check finds where it is false: once the
round bound and a later pledge joined it.
```quint
val obligationWitness = not(activated and pledged.size() == 3)
``` -/
def Witness (σ : State) : Prop := ¬(σ.activated = true ∧ size σ.pledged = 3)

instance (σ : State) : Decidable (Witness σ) := by unfold Witness; infer_instance

/-- The states the model reaches in a mode: `BizKitVectors.Refinement.Reachable` of `Init` and
`step`. -/
abbrev Reachable (guarded : Bool) : State → Prop :=
  BizKitVectors.Refinement.Reachable Init (step guarded)

theorem subseteq_refl (s : List String) : subseteq s s = true := by
  simp [subseteq]

theorem subseteq_union1 {s t : List String} (b : String) (h : subseteq s t = true) :
    subseteq s (union1 t b) = true := by
  simp only [subseteq, List.all_eq_true, List.contains_iff_mem] at h ⊢
  intro x hx
  unfold union1
  split
  · exact h x hx
  · exact List.mem_append_left _ (h x hx)

theorem init_obligation {σ : State} (h : Init σ) : Obligation σ := by
  subst h; decide

/-- The obligation is inductive in the fenced model: each action keeps it. -/
theorem step_obligation {σ σ' : State} {a : Action} (h : Obligation σ) (hs : step true σ a = some σ') :
    Obligation σ' := by
  obtain ⟨h1, h2, h3, h4, h5⟩ := h
  cases a with
  | pledgeCross b =>
    simp only [step] at hs
    split at hs
    · rename_i hg
      cases hs
      simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq, Bool.not_true,
        Bool.false_or] at hg
      obtain ⟨⟨_, hth⟩, hna⟩ := hg
      simp only [hna] at h1
      refine ⟨?_, fun _ => hth, fun _ => subseteq_refl _, h4, h5⟩
      simp [h1]
    · cases hs
  | pledgeJoin b =>
    simp only [step] at hs
    split at hs
    · cases hs
      exact ⟨h1, h2, fun ha => subseteq_union1 b (h3 ha), h4, h5⟩
    · cases hs
  | withdraw b =>
    simp only [step] at hs
    split at hs
    · rename_i hg
      cases hs
      simp only [Bool.and_eq_true, Bool.not_true, Bool.false_or, Bool.not_eq_true'] at hg
      refine ⟨h1, ?_, ?_, h4, h5⟩ <;> simp [hg.2]
    · cases hs

/-- **M's obligation, unbounded**: every state the fenced model reaches satisfies Quint's
`obligation`, after histories of any length. -/
theorem reachable_obligation {σ : State} (h : Reachable true σ) : Obligation σ := by
  induction h with
  | init hi => exact init_obligation hi
  | step _ hs ih => exact step_obligation ih hs

/-- The state after a sequence of actions, `none` once one is disabled. -/
def run (g : Bool) : State → List Action → Option State
  | σ, [] => some σ
  | σ, a :: as => (step g σ a).bind (run g · as)

theorem reachable_run {g : Bool} {as : List Action} :
    ∀ {σ τ}, Reachable g σ → run g σ as = some τ → Reachable g τ := by
  induction as with
  | nil => intro σ τ h hr; cases hr; exact h
  | cons a as ih =>
    intro σ τ h hr
    simp only [run, Option.bind_eq_some_iff] at hr
    obtain ⟨σ', hs, hr⟩ := hr
    exact ih (.step h hs) hr

/-- A predicate some run from an initial state ends in holds of a reachable state. -/
theorem exists_run {g : Bool} {p : State → Prop} [DecidablePred p] (σ : State) (as : List Action)
    (hi : Init σ) (hp : (run g σ as).any (fun τ => decide (p τ)) = true) :
    ∃ τ, Reachable g τ ∧ p τ := by
  cases hr : run g σ as with
  | none => simp [hr] at hp
  | some τ => exact ⟨τ, reachable_run (.init hi) hr, by simpa [hr] using hp⟩

/-- The guard conjuncts only the fenced model has, `pledgeCross`'s and `withdraw`'s
`not(activated)`, each `true` of the actions it does not guard. -/
def fence : List (State → Action → Bool) :=
  [fun σ a => match a with | .pledgeCross _ => !σ.activated | _ => true,
   fun σ a => match a with | .withdraw _ => !σ.activated | _ => true]

/-- How many fence conjuncts `M` has. `Pins` fixes it at 2; RegistryPins checks the mutant file's
guards against it once a conformance block names that file. -/
def fenceConjuncts : Nat := fence.length

/-- The fenced step is the control step restricted by exactly the fence conjuncts. -/
theorem step_fence (σ : State) (a : Action) :
    step true σ a = if fence.all (· σ a) then step false σ a else none := by
  cases a <;> simp only [step, fence, List.all_cons, List.all_nil, Bool.and_true, Bool.true_and,
    Bool.not_true, Bool.false_or, Bool.not_false, Bool.true_or]
  all_goals cases σ.activated <;> simp

end M

/-! ## P, the code -/

namespace P

/-- A pledge as the round keys it: its buyer, the key of `pledges`, and its id. -/
structure Pledge where
  buyer : String
  id : String
  deriving DecidableEq, Repr

/-- A pledge's `max_group_unit_minor` as `validate_pledge_price/2` reads it: at least the first
tier's unit price, below it, or not an integer in `1..@max` (or absent). -/
inductive Cap where
  | ok
  | below
  | invalid
  deriving DecidableEq, Repr

/-- A command, as `transition/4` reads it. `pledge b i ev cap unexpired valid`: the pledge of
buyer `b` with id `i`, whether its `evidence_ref` is an identifier, its price ceiling, whether
its `expires_at` is an integer after `now`, and whether `Group.quote/3`'s `valid_pledge?` holds
of it (its other fields). A pledge that is no map is one whose buyer is not the actor.
`withdraw b i ev`: buyer `b`'s pledge id `i`, and whether the `evidence_ref` is an identifier. -/
inductive Cmd where
  | pledge (buyer id : String) (evidenceOk : Bool) (cap : Cap) (unexpired valid : Bool)
  | withdraw (buyer pledgeId : String) (evidenceOk : Bool)
  deriving DecidableEq, Repr

/-- An event `apply/4` takes. `send actor idOk exact current cmd`: `actor`'s command under an id
no admitted command has, with whether the id is an identifier, whether the command has exactly
its op's keys, and whether its `expected_version` is the state's version. `resend actor same`:
`actor`'s command under the last admitted command's id, the stored command or (`same` false)
another; any command with its op's keys, since one without them is refused as a `send` is. With
nothing admitted there is nothing to resend: it is an event without an id, which `apply/4`'s
fallback clause refuses. `malformed`: no map with an id, an expected version and an op, or a
`now` that is no non-negative integer. -/
inductive Event where
  | send (actor : String) (idOk exact current : Bool) (cmd : Cmd)
  | resend (actor : String) (same : Bool)
  | malformed
  deriving DecidableEq, Repr

/-- `apply/4`'s outcomes: `:accepted`, `:duplicate` and the refusal atoms `P` reaches. -/
inductive Verdict where
  | accepted
  | duplicate
  | invalidBindingCommand
  | invalidIdentifier
  | idempotencyConflict
  | staleBindingVersion
  | unauthorizedOrExpiredPledge
  | invalidPledge
  | priceCeilingBelowActivationTier
  | expiredPledge
  | alreadyBinding
  | duplicateMemberPledge
  | invalidPledges
  | duplicatePledge
  | oversubscribed
  | bindingPledgeCannotBeWithdrawn
  | unknownOrUnauthorizedPledge
  deriving DecidableEq, Repr

/-- The round: `pledges`, the map keyed by buyer, in the order they were admitted; `activated`,
`nil` or the pledges the activating quote covered (the code keeps their quote's hash); and
`seen`, each admitted command with its actor, newest first. The version is `seen`'s length. -/
structure State where
  pledges : List Pledge
  activated : Option (List Pledge)
  seen : List (String × Cmd)
  deriving DecidableEq, Repr

/-- `new/2` on the instance offer. -/
def initial : State := ⟨[], none, []⟩

def Init (σ : State) : Prop := σ = initial

instance (σ : State) : Decidable (Init σ) := by unfold Init; infer_instance

/-- The instance offer's capacity, in units. -/
def capacity : Nat := 3

/-- The instance offer's first tier's `min_quantity`, in units. -/
def minQuantity : Nat := 2

/-- `transition/4` at the instance offer. A pledge: `evidence/1`, the buyer is the actor, the
price ceiling (`validate_pledge_price/2`), the pledge unexpired (`unexpired_pledge/2`),
`check_new_member/3` (no admitted pledge lapses, so a buyer who holds one is refused), then
`Group.quote/3` before activation or `validate_join/3` after it: each pledge valid, no two with
one id, the units within capacity. The pledges reach the first tier's minimum in a round not yet
activated: the round activates on them; once activated, it stays. A withdrawal: refused after
activation (the fenced clause), else admitted when the actor is the buyer, the evidence an
identifier and the buyer's pledge has the id. -/
def transition (g : Bool) (σ : State) (actor : String) : Cmd → Except Verdict State
  | .pledge b i ev cap unexpired valid =>
    if !ev then .error .invalidIdentifier
    else if b != actor then .error .unauthorizedOrExpiredPledge
    else match cap with
      | .invalid => .error .invalidPledge
      | .below => .error .priceCeilingBelowActivationTier
      | .ok =>
        let held := (σ.pledges.map (·.buyer)).contains actor
        if !unexpired then .error .expiredPledge
        else if σ.activated.isSome && held then .error .alreadyBinding
        else if held then .error .duplicateMemberPledge
        else if !valid then .error .invalidPledges
        else if (σ.pledges.map (·.id)).contains i then .error .duplicatePledge
        else
          let ps := σ.pledges ++ [⟨b, i⟩]
          if capacity < ps.length then .error .oversubscribed
          else .ok { σ with pledges := ps,
                            activated := match σ.activated with
                              | some B => some B
                              | none => if minQuantity ≤ ps.length then some ps else none }
  | .withdraw b i ev =>
    if g && σ.activated.isSome then .error .bindingPledgeCannotBeWithdrawn
    else if actor == b && ev && ((σ.pledges.find? (·.buyer == b)).map (·.id)) == some i then
      .ok { σ with pledges := σ.pledges.filter (·.buyer != b) }
    else .error .unknownOrUnauthorizedPledge

/-- `apply/4`: an event without an id, an expected version and an op (a malformed one, or a
resend with nothing admitted) is refused first by the fallback clause, then the id, the
command's keys, `seen` and the version are checked in this order, then `transition/4`.
A refusal or a duplicate leaves the state as it was; an admitted command is stored in `seen`. -/
def step (g : Bool) (σ : State) : Event → Verdict × State
  | .malformed => (.invalidBindingCommand, σ)
  | .resend actor same =>
    match σ.seen with
    | [] => (.invalidBindingCommand, σ)
    | (a, _) :: _ => if actor == a && same then (.duplicate, σ) else (.idempotencyConflict, σ)
  | .send actor idOk exact current cmd =>
    if !idOk then (.invalidIdentifier, σ)
    else if !exact then (.invalidBindingCommand, σ)
    else if !current then (.staleBindingVersion, σ)
    else match transition g σ actor cmd with
      | .ok τ => (.accepted, { τ with seen := (actor, cmd) :: σ.seen })
      | .error v => (v, σ)

/-- The states the code reaches in a mode, every event allowed: `BizKitVectors.Refinement.Reachable`
of `Init` and `step`. -/
abbrev Reachable (g : Bool) : State → Prop :=
  BizKitVectors.Refinement.Reachable Init (fun σ e => some (step g σ e).2)

/-- An event that is not admitted leaves the state as it was. -/
theorem refused_stutters (g : Bool) (σ : State) (e : Event) (h : (step g σ e).1 ≠ .accepted) :
    (step g σ e).2 = σ := by
  cases e with
  | malformed => rfl
  | resend actor same =>
    simp only [step]
    split
    · rfl
    · split <;> rfl
  | send actor idOk exact current cmd =>
    cases idOk <;> cases exact <;> cases current <;> simp only [step, Bool.not_true, Bool.not_false]
      at h ⊢ <;> try rfl
    cases ht : transition g σ actor cmd <;> simp only [ht] at h ⊢
    · rfl
    · exact absurd rfl h

/-- A step either leaves the state as it was or is an admitted command: the transition's state
with the command stored in `seen`. -/
theorem step_cases (g : Bool) (σ : State) (e : Event) :
    (step g σ e).2 = σ ∨ ∃ actor idOk exact current cmd τ, e = .send actor idOk exact current cmd ∧
      transition g σ actor cmd = .ok τ ∧ (step g σ e).2 = { τ with seen := (actor, cmd) :: σ.seen } := by
  cases e with
  | malformed => left; rfl
  | resend actor same =>
    left
    simp only [step]
    split
    · rfl
    · split <;> rfl
  | send actor idOk exact current cmd =>
    cases ht : transition g σ actor cmd with
    | error v =>
      left
      cases idOk <;> cases exact <;> cases current <;> simp [step, ht]
    | ok τ =>
      cases idOk <;> cases exact <;> cases current
      all_goals first
        | (left; simp [step]; done)
        | (right; exact ⟨actor, true, true, true, cmd, τ, rfl, ht, by simp [step, ht]⟩)

/-- An admitted command's transition, in a mode: a pledge from the actor, not yet pledged, that
joins the pledges, or a withdrawal of the actor's pledge, fenced after activation. -/
theorem transition_ok {g : Bool} {σ τ : State} {actor : String} {cmd : Cmd}
    (h : transition g σ actor cmd = .ok τ) :
    (∃ i ev un v, cmd = .pledge actor i ev .ok un v ∧
      (σ.pledges.map (·.buyer)).contains actor = false ∧
      τ = { σ with pledges := σ.pledges ++ [⟨actor, i⟩],
                   activated := match σ.activated with
                     | some B => some B
                     | none => if minQuantity ≤ σ.pledges.length + 1 then
                         some (σ.pledges ++ [⟨actor, i⟩]) else none }) ∨
    (∃ i ev, cmd = .withdraw actor i ev ∧ (g = false ∨ σ.activated = none) ∧
      (σ.pledges.map (·.buyer)).contains actor = true ∧
      τ = { σ with pledges := σ.pledges.filter (·.buyer != actor) }) := by
  cases cmd with
  | pledge b i ev cap un v =>
    left
    simp only [transition] at h
    split at h
    · cases h
    split at h
    · cases h
    rename_i hev hb
    have hb' : b = actor := by simpa [bne_iff_ne] using hb
    subst hb'
    split at h
    · cases h
    · cases h
    split at h
    · cases h
    split at h
    · cases h
    split at h
    · cases h
    split at h
    · cases h
    split at h
    · cases h
    split at h
    · cases h
    rename_i hun hab hdm hv hdp hcap
    cases h
    refine ⟨i, ev, un, v, rfl, ?_, ?_⟩
    · simpa using hdm
    · simp [List.length_append]
  | withdraw b i ev =>
    right
    simp only [transition] at h
    split at h
    · cases h
    split at h
    · rename_i hf hw
      cases h
      simp only [Bool.and_eq_true, beq_iff_eq] at hw
      obtain ⟨⟨hab, _⟩, hi⟩ := hw
      subst hab
      refine ⟨i, ev, rfl, ?_, ?_, rfl⟩
      · cases g <;> cases hσ : σ.activated <;> simp_all
      · cases hfind : σ.pledges.find? (·.buyer == actor) with
        | none => simp [hfind] at hi
        | some p =>
          have hp := List.mem_of_find?_eq_some hfind
          have hpb := List.find?_some hfind
          simp only [beq_iff_eq] at hpb
          simp only [List.contains_iff_mem, List.mem_map]
          exact ⟨p, hp, hpb⟩
    · cases h

/-- Once a round is activated, no step replaces or clears the activation; a step that sets one
sets it to the pledges it leaves, at least the first tier's minimum, in both modes. -/
theorem activated_once (g : Bool) (σ : State) (e : Event) :
    (σ.activated.isSome = true → (step g σ e).2.activated = σ.activated) ∧
      ((step g σ e).2.activated ≠ σ.activated →
        (step g σ e).2.activated = some (step g σ e).2.pledges ∧
          minQuantity ≤ (step g σ e).2.pledges.length) := by
  rcases step_cases g σ e with h | ⟨actor, idOk, exact, current, cmd, τ, rfl, ht, h⟩
  · rw [h]; simp
  · rw [h]
    rcases transition_ok ht with ⟨i, ev, un, v, _, _, rfl⟩ | ⟨i, ev, _, _, _, rfl⟩
    · cases hσ : σ.activated with
      | some B => simp
      | none =>
        simp only [Option.isSome_none, Bool.false_eq_true, false_implies, true_and]
        split
        · rename_i hm
          intro _
          exact ⟨by simp, by simpa using hm⟩
        · simp
    · simp

/-! ### The projection -/

/-- `P`'s state as `M`'s: the pledged buyers, whether the round is activated, the activation
count as the obligation requires it, the buyers of the pledges the activating quote covered, and
no stock or money moved. -/
def sproj (σ : State) : M.State :=
  ⟨σ.pledges.map (·.buyer), σ.activated.isSome, if σ.activated.isSome then 1 else 0,
   (σ.activated.getD []).map (·.buyer), 0, 0⟩

/-- The `M` action an event is, at the state it comes to: a pledge that brings a round not yet
activated to the first tier's minimum is `pledgeCross`, any other pledge `pledgeJoin`, a
withdrawal `withdraw`; a resend or a malformed event is none. -/
def eproj (σ : State) : Event → Option M.Action
  | .send _ _ _ _ (.pledge b ..) =>
    if σ.activated.isNone && decide (minQuantity ≤ σ.pledges.length + 1) then some (.pledgeCross b)
    else some (.pledgeJoin b)
  | .send _ _ _ _ (.withdraw b ..) => some (.withdraw b)
  | _ => none

theorem init_proj {σ : State} (h : Init σ) : M.Init (sproj σ) := by
  subst h; decide

/-- An admitted command's transition is the `M` step `eproj` names, in the same mode. -/
theorem transition_proj (g : Bool) (σ τ : State) (actor : String) (idOk exact current : Bool)
    (cmd : Cmd) (h : transition g σ actor cmd = .ok τ) :
    ∃ a, eproj σ (.send actor idOk exact current cmd) = some a ∧
      M.step g (sproj σ) a = some (sproj τ) := by
  have hp : (sproj σ).pledged = σ.pledges.map Pledge.buyer := rfl
  rcases transition_ok h with ⟨i, ev, un, v, rfl, hnew, rfl⟩ | ⟨i, ev, rfl, hg, hold, rfl⟩
  · have hu : M.union1 (σ.pledges.map Pledge.buyer) actor = σ.pledges.map Pledge.buyer ++ [actor] := by
      unfold M.union1; rw [hnew]; rfl
    cases hσ : σ.activated with
    | some B =>
      have ha : (sproj σ).activated = true := by simp [sproj, hσ]
      refine ⟨.pledgeJoin actor, by simp [eproj, hσ], ?_⟩
      simp only [M.step, hp, hnew, ha, hu, Bool.not_false, Bool.true_or, Bool.and_self, ↓reduceIte]
      simp [sproj, hσ]
    | none =>
      have ha : (sproj σ).activated = false := by simp [sproj, hσ]
      by_cases hm : minQuantity ≤ σ.pledges.length + 1
      · refine ⟨.pledgeCross actor, by simp [eproj, hσ, hm], ?_⟩
        have hth : M.THRESHOLD ≤ M.size (σ.pledges.map Pledge.buyer ++ [actor]) := by
          simpa [M.size, M.THRESHOLD, minQuantity] using hm
        simp only [M.step, hp, hnew, ha, hu, hth, Bool.not_false, Bool.or_true, Bool.and_true,
          decide_true, ↓reduceIte]
        simp [sproj, hσ, hm]
      · refine ⟨.pledgeJoin actor, by simp [eproj, hσ, hm], ?_⟩
        have hth : M.size (σ.pledges.map Pledge.buyer ++ [actor]) < M.THRESHOLD := by
          simp only [minQuantity] at hm
          simp [M.size, M.THRESHOLD]; omega
        simp only [M.step, hp, hnew, ha, hu, hth, Bool.not_false, Bool.false_or, Bool.and_true,
          decide_true, ↓reduceIte]
        simp [sproj, hσ, hm]
  · refine ⟨.withdraw actor, rfl, ?_⟩
    have hx : M.exclude (σ.pledges.map Pledge.buyer) actor =
        (σ.pledges.filter (·.buyer != actor)).map Pledge.buyer := by
      simp [M.exclude, List.filter_map, Function.comp_def]
    have hf : (!g || !(sproj σ).activated) = true := by
      rcases hg with rfl | hσ
      · rfl
      · simp [sproj, hσ]
    simp only [M.step, hp, hold, hf, hx, Bool.and_self, ↓reduceIte]
    simp [sproj]

/-- **Each step of the code is `M`'s step or a stutter**, read through `sproj`, in both modes:
either it leaves the projection as it was, or `eproj` names the `M` action that takes the
projection before it to the projection after it. -/
theorem step_proj (g : Bool) (σ : State) (e : Event) :
    sproj (step g σ e).2 = sproj σ ∨
      ∃ a, eproj σ e = some a ∧ M.step g (sproj σ) a = some (sproj (step g σ e).2) := by
  rcases step_cases g σ e with h | ⟨actor, idOk, exact, current, cmd, τ, rfl, ht, h⟩
  · left; rw [h]
  · right; rw [h]; exact transition_proj g σ τ actor idOk exact current cmd ht

/-- **Every state the code reaches projects to one `M` reaches**, in each mode the same mode:
D5's lemma at `init_proj` and `step_proj`. -/
theorem reachable_proj {g : Bool} {σ : State} (h : Reachable g σ) : M.Reachable g (sproj σ) :=
  BizKitVectors.Refinement.reachable_proj sproj eproj (fun _ hi => init_proj hi)
    (fun σ e σ' hs => by cases hs; exact step_proj g σ e) h

/-- **The bridge**: Quint's obligation holds of every state the fenced code (`g` true, the code's
`:binding_pledge_cannot_be_withdrawn` clause) reaches, read through `sproj`. `reachable_bound`
states what it says of `P`'s own fields, `activated_once` what its first conjunct cannot. -/
theorem reachable_binding {σ : State} (h : Reachable true σ) : M.Obligation (sproj σ) :=
  M.reachable_obligation (reachable_proj h)

/-- **The bridge on `P`'s own fields**, `sproj` unfolded, for every state the fenced code reaches:
an activated round bound at least the first tier's minimum of pledges, and each bound buyer
still holds a pledge. Its statement reads `P`'s fields and `minQuantity`, and neither `sproj` nor
an `M` definition. -/
theorem reachable_bound {σ : State} (h : Reachable true σ) {B : List Pledge}
    (hB : σ.activated = some B) :
    minQuantity ≤ B.length ∧ ∀ p ∈ B, ∃ q ∈ σ.pledges, q.buyer = p.buyer := by
  obtain ⟨_, h2, h3, _, _⟩ := reachable_binding h
  simp only [sproj, hB, Option.isSome_some, Option.getD_some, forall_const] at h2 h3
  refine ⟨by simpa [M.size, M.THRESHOLD, minQuantity] using h2, fun p hp => ?_⟩
  simp only [M.subseteq, List.all_eq_true, List.contains_iff_mem, List.mem_map] at h3
  obtain ⟨q, hq, hqb⟩ := h3 p.buyer ⟨p, hp, rfl⟩
  exact ⟨q, hq, hqb⟩

end P

/-! ## The Quint witness and the control, at Quint's instance -/

namespace Instances

/-- The fenced model reaches `obligationWitness` false: the round bound at `b`'s pledge and `c`
joined it. -/
theorem witness_reachable : ∃ σ, M.Reachable true σ ∧ ¬ M.Witness σ :=
  M.exists_run M.initial [.pledgeJoin "a", .pledgeCross "b", .pledgeJoin "c"] (by decide) (by decide)

/-- The control, which admits a withdrawal after activation, breaks the obligation: a bound
buyer withdraws. -/
theorem control_violates : ∃ σ, M.Reachable false σ ∧ ¬ M.Obligation σ :=
  M.exists_run M.initial [.pledgeJoin "a", .pledgeCross "b", .withdraw "a"] (by decide) (by decide)

end Instances


/-! ## Pins

What is pinned follows from the registry's lean block, not from findings: each theorem it names
(model, bridge, each `also`, witness, control) is restated here, and each definition of this
module that those statements read, transitively, is pinned whole. The rule, here and in the
modules after this one: a definition over a finite domain is pinned whole by `rfl` or by a table
of every point of it; a definition over an infinite domain only by a theorem over every point of
it, or every reachable one, that equates it with a second transcription of its source (the Quint
text or the code). A table over part of an infinite domain pins nothing whole; it is a check on
top. Here:

* By value, the constants: `BUYERS`, `THRESHOLD`, `M.initial`, `P.initial`, `capacity`,
  `minQuantity`.
* By `rfl`, over every argument: `M.Init`, `P.Init`, `M.Reachable`, `P.Reachable`, `sproj`,
  `eproj`, the set helpers `union1`, `exclude`, `size` and `subseteq`, and, against Quint's text
  transcribed again, `M.step` (each action at every state, buyer and mode), `M.Obligation` and
  `M.Witness` (every state).
* `P.step` and `P.transition` by `Code.step_oracle`: for every mode `g` and every state `σ` with
  `Code.Distinct σ`, that is `(σ.pledges.map (·.buyer)).Nodup ∧ (σ.pledges.map (·.id)).Nodup`,
  `P.transition g σ actor cmd = Code.transition g σ actor cmd` for every actor and command, and
  `P.step g σ e = Code.apply g σ e` for every event: the verdict and the state after it.
  `Code.reachable_distinct`: every state `P` reaches, in either mode, has `Code.Distinct`, so
  `Code.reachable_oracle` states the same at every reachable state. `Code` transcribes `apply/4`
  and `transition/4` again, from the code and not from `P`: each function of the code they call
  is a definition named after it, the checks run in the order of the code's `with` chains, the
  verdicts are its atoms, and the map `pledges` is read only as a map is, by key and, in the
  quote, by its values' ids and their count. The code's map has no order; `Code`, as `P`, holds it
  in admission order, and `Code.apply_same` shows that no verdict reads that order: at two states
  `Code.Same` relates (the same pledges and the same activation, each in any order, and the same
  `seen`) `Code.apply` gives the same verdict and states again `Same`. Of the registered
  statements, the bridge and `reachable_bound` read a state only through `Same`
  (`Code.obligation_same`, `Code.bound_same`); `step_proj`, `reachable_proj` and
  `activated_once` relate `P`'s lists to `M`'s, and to each other, each list in admission order.

Checks on top, none of them a pin of a whole definition: `M.step` at every one of the 1536 states
Quint's vars span at the instance (each set a subset of `BUYERS`, `activations` 0 to 2, stock and
money 0 or 1), in both modes, for every action instance, and the truth tables there of
`Obligation` and `Witness`, against Quint's own values; where each action instance is enabled, as
Quint enables it; for each conjunct of Quint's `obligation`, a state where only it is false; the
fence's two conjuncts; `envelope_refusal`, `transition_view` and `step_view`, which hold at every
state, distinct or not; runs of `P` from `new/2` against the verdicts the code itself gives; the
activation, the fence's refusals and capacity at concrete states; and the projection. -/

namespace Pins

/-! ### M -/

/-- The subsets of Quint's `BUYERS`, each as `union1` builds it from `[]` in the order of
`BUYERS`: `a` is bit 0, `b` bit 1, `c` bit 2. -/
def subsets : List (List String) :=
  [[], ["a"], ["b"], ["a", "b"], ["c"], ["a", "c"], ["b", "c"], ["a", "b", "c"]]

/-- Quint's action instances, `step`'s `nondet b = BUYERS.oneOf()`: each action at each buyer. -/
def actions : List M.Action :=
  [.pledgeCross "a", .pledgeCross "b", .pledgeCross "c", .pledgeJoin "a", .pledgeJoin "b",
   .pledgeJoin "c", .withdraw "a", .withdraw "b", .withdraw "c"]

example : M.BUYERS = ["a", "b", "c"] ∧ M.THRESHOLD = 2 := by decide
example : M.initial = ⟨[], false, 0, [], 0, 0⟩ := by decide

-- Quint's set operators, whole: `union(Set(b))` adds an absent element at the end, `exclude`
-- filters, `size` is the length, `subseteq` is membership of each element.
example (s : List String) (b : String) : M.union1 s b = if s.contains b then s else s ++ [b] := rfl
example (s : List String) (b : String) : M.exclude s b = s.filter (· != b) := rfl
example (s : List String) : M.size s = s.length := rfl
example (s t : List String) : M.subseteq s t = s.all t.contains := rfl

-- `M.step`, `M.Obligation` and `M.Witness`, whole, by `rfl` against Quint's text transcribed
-- again: each action's conjuncts in Quint's order, then its primed vars in Quint's order; each
-- val's conjuncts in Quint's order.
example (g : Bool) (σ : M.State) (b : String) : M.step g σ (.pledgeCross b) =
    if !σ.pledged.contains b && decide (M.THRESHOLD ≤ M.size (M.union1 σ.pledged b)) &&
        (!g || !σ.activated) then
      some ⟨M.union1 σ.pledged b, true, if σ.activations < 2 then σ.activations + 1 else 2,
        M.union1 σ.pledged b, σ.stockMoved, σ.moneyMoved⟩
    else none := rfl
example (g : Bool) (σ : M.State) (b : String) : M.step g σ (.pledgeJoin b) =
    if !σ.pledged.contains b && (σ.activated || decide (M.size (M.union1 σ.pledged b) < M.THRESHOLD))
    then
      some ⟨M.union1 σ.pledged b, σ.activated, σ.activations, σ.boundAtActivation, σ.stockMoved,
        σ.moneyMoved⟩
    else none := rfl
example (g : Bool) (σ : M.State) (b : String) : M.step g σ (.withdraw b) =
    if σ.pledged.contains b && (!g || !σ.activated) then
      some ⟨M.exclude σ.pledged b, σ.activated, σ.activations, σ.boundAtActivation, σ.stockMoved,
        σ.moneyMoved⟩
    else none := rfl
example (σ : M.State) : M.Obligation σ =
    (σ.activations = (if σ.activated then 1 else 0) ∧
      (σ.activated = true → M.THRESHOLD ≤ M.size σ.boundAtActivation) ∧
      (σ.activated = true → M.subseteq σ.boundAtActivation σ.pledged = true) ∧
      σ.stockMoved = 0 ∧ σ.moneyMoved = 0) := rfl
example (σ : M.State) : M.Witness σ = ¬(σ.activated = true ∧ M.size σ.pledged = 3) := rfl

-- Each action where it is enabled, in both modes: what Quint's action assigns, every other var
-- kept (at values that show it).
example : ∀ g, M.step g ⟨["a"], false, 0, ["c"], 1, 1⟩ (.pledgeCross "b") =
    some ⟨["a", "b"], true, 1, ["a", "b"], 1, 1⟩ := by decide
example : ∀ g, M.step g ⟨[], false, 2, ["c"], 1, 1⟩ (.pledgeJoin "a") =
    some ⟨["a"], false, 2, ["c"], 1, 1⟩ := by decide
example : ∀ g, M.step g ⟨["a", "b"], true, 0, ["c"], 1, 1⟩ (.pledgeJoin "c") =
    some ⟨["a", "b", "c"], true, 0, ["c"], 1, 1⟩ := by decide
example : ∀ g, M.step g ⟨["a", "b"], false, 2, ["c"], 1, 1⟩ (.withdraw "a") =
    some ⟨["b"], false, 2, ["c"], 1, 1⟩ := by decide
-- The control past the fence: a second crossing counts to 2 and saturates there, and a
-- withdrawal after activation keeps the bound buyers.
example : M.step false ⟨["a", "b"], true, 1, ["a", "b"], 1, 1⟩ (.pledgeCross "c") =
    some ⟨["a", "b", "c"], true, 2, ["a", "b", "c"], 1, 1⟩ := by decide
example : M.step false ⟨["a", "b"], true, 2, ["a"], 1, 1⟩ (.pledgeCross "c") =
    some ⟨["a", "b", "c"], true, 2, ["a", "b", "c"], 1, 1⟩ := by decide
example : M.step false ⟨["a", "b"], true, 1, ["a", "b"], 1, 1⟩ (.withdraw "b") =
    some ⟨["a"], true, 1, ["a", "b"], 1, 1⟩ := by decide
-- The fenced refusals of the same two.
example : M.step true ⟨["a", "b"], true, 1, ["a", "b"], 0, 0⟩ (.pledgeCross "c") = none ∧
    M.step true ⟨["a", "b"], true, 1, ["a", "b"], 0, 0⟩ (.withdraw "b") = none := by decide

/-- Where each instance of `actions` is enabled in mode `g`: a row for each `pledged` of
`subsets`, in order, with `activated` false and then true, of a digit per instance, `1` where it
is enabled. -/
def enabled (g : Bool) : List String :=
  subsets.flatMap fun p => [false, true].map fun act =>
    String.ofList <| actions.map fun a => if (M.step g ⟨p, act, 0, [], 0, 0⟩ a).isSome then '1' else '0'

-- Both tables are Quint's own values (Evidence in the commit that adds them).
example : enabled true =
    ["000111000", "000111000", "011000100", "000011000", "101000010", "000101000", "001000110", "000001000",
     "110000001", "000110000", "010000101", "000010000", "100000011", "000100000", "000000111", "000000000"]
  := by decide
example : enabled false =
    ["000111000", "000111000", "011000100", "011011100", "101000010", "101101010", "001000110", "001001110",
     "110000001", "110110001", "010000101", "010010101", "100000011", "100100011", "000000111", "000000111"]
  := by decide

/-- Every state of Quint's vars at the instance: each `pledged` of `subsets`, `activated` false
and true, `activations` 0 to 2, each `boundAtActivation` of `subsets`, `stockMoved` and then
`moneyMoved` 0 and 1. 1536 states. -/
def allM : List M.State :=
  subsets.flatMap fun p => [false, true].flatMap fun act => [(0 : Int), 1, 2].flatMap fun n =>
    subsets.flatMap fun bd => [(0 : Int), 1].flatMap fun s => [(0 : Int), 1].map fun m =>
      ⟨p, act, n, bd, s, m⟩

/-- What each action assigns where it is enabled, read off Quint: its primed vars other than
`x' = x`. `b` is not pledged there, so the union appends it; `withdraw`'s `b` is pledged once. -/
def mAssigns (σ : M.State) : M.Action → M.State
  | .pledgeCross b =>
    { σ with pledged := σ.pledged ++ [b], activated := true,
             activations := if σ.activations < 2 then σ.activations + 1 else 2,
             boundAtActivation := σ.pledged ++ [b] }
  | .pledgeJoin b => { σ with pledged := σ.pledged ++ [b] }
  | .withdraw b => { σ with pledged := σ.pledged.erase b }

-- `M.step` at every state of `allM`, in both modes, for every action instance: 27648 cells. Each
-- guard reads only `pledged` and `activated`, as Quint's do, so `enabled` says where each
-- instance is enabled; an enabled instance gives `mAssigns`.
example : [true, false].all fun g => allM.all fun σ => actions.all fun a =>
    M.step g σ a == (M.step g ⟨σ.pledged, σ.activated, 0, [], 0, 0⟩ a).map
      fun _ => mAssigns σ a := by decide +kernel

/-- A predicate's truth table over `allM`: a row for each `pledged`, `activated` and
`activations`, in `allM`'s order, of 32 digits, one for each `boundAtActivation` and stock and
money (in `allM`'s order: the first digit of each four with neither moved), `1` where the
predicate holds. -/
def table (p : M.State → Prop) [DecidablePred p] : List String :=
  subsets.flatMap fun pl => [false, true].flatMap fun act => [(0 : Int), 1, 2].map fun n =>
    String.ofList <| (subsets.flatMap fun bd => [(0 : Int), 1].flatMap fun s =>
      [(0 : Int), 1].map fun m => (⟨pl, act, n, bd, s, m⟩ : M.State)).map
        fun σ => if p σ then '1' else '0'

-- `obligation` and `obligationWitness` at every state of `allM`, each row Quint's own values:
-- its REPL on the committed model, put in each of the 1536 states in turn. A change to either
-- predicate that changes its value at any state of `allM` fails here. They hold at
-- 71 and 1440 of the 1536 states.
example : table M.Obligation =
    ["10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000010000000000000000000", "00000000000000000000000000000000",
     "10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000000000000100000000000", "00000000000000000000000000000000",
     "10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000000000000000010000000", "00000000000000000000000000000000",
     "10001000100010001000100010001000", "00000000000000000000000000000000", "00000000000000000000000000000000",
     "00000000000000000000000000000000", "00000000000010000000100010001000", "00000000000000000000000000000000"]
  := by decide
example : table M.Witness =
    ["11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "11111111111111111111111111111111", "11111111111111111111111111111111", "11111111111111111111111111111111",
     "00000000000000000000000000000000", "00000000000000000000000000000000", "00000000000000000000000000000000"]
  := by decide

/-- Quint's `obligation` split into its parts: the activation count when activated and when not,
a bound of at least `THRESHOLD` buyers, the bound buyers still pledged, no stock and no money
moved. -/
def obligationParts : List (M.State → Bool) :=
  [fun σ => !σ.activated || σ.activations == 1, fun σ => σ.activated || σ.activations == 0,
   fun σ => !σ.activated || decide (2 ≤ σ.boundAtActivation.length),
   fun σ => !σ.activated || σ.boundAtActivation.all σ.pledged.contains,
   fun σ => σ.stockMoved == 0, fun σ => σ.moneyMoved == 0]

/-- For each of `obligationParts`, in its order, a state where only it is false. -/
def onlyFalse : List M.State :=
  [⟨["a", "b"], true, 0, ["a", "b"], 0, 0⟩, ⟨[], false, 1, [], 0, 0⟩,
   ⟨["a"], true, 1, ["a"], 0, 0⟩, ⟨["a"], true, 1, ["a", "b"], 0, 0⟩,
   ⟨[], false, 0, [], 1, 0⟩, ⟨[], false, 0, [], 0, 1⟩]

-- Quint's N2 table in Lean: each state of `onlyFalse` breaks its part and no other, and
-- `M.Obligation` is false there, so no part follows from the others. The truth table above checks
-- `M.Obligation` itself against Quint at every state of `allM`; the `rfl` example pins it whole.
example : onlyFalse.map (fun σ => obligationParts.map (· σ)) =
    [[false, true, true, true, true, true], [true, false, true, true, true, true],
     [true, true, false, true, true, true], [true, true, true, false, true, true],
     [true, true, true, true, false, true], [true, true, true, true, true, false]] := by decide
example : onlyFalse.all (fun σ => !decide (M.Obligation σ)) := by decide
example : M.Obligation M.initial ∧ M.Obligation ⟨["a", "b", "c"], true, 1, ["a", "b"], 0, 0⟩ ∧
    M.Obligation ⟨["c"], false, 0, ["a"], 0, 0⟩ := by decide

-- `obligationWitness`'s one conjunct, `not(activated and pledged.size() == 3)`: false where both
-- hold, true where either alone does.
example : ¬ M.Witness ⟨["a", "b", "c"], true, 1, ["a", "b"], 0, 0⟩ ∧
    M.Witness ⟨["a", "b", "c"], false, 0, [], 0, 0⟩ ∧
    M.Witness ⟨["a", "b"], true, 1, ["a", "b"], 0, 0⟩ := by decide

-- The fence has two conjuncts, as `formal/mutants/group_buy_core.binding.json` has two guards.
-- RegistryPins compares the two only once a conformance block names that file (X4).
example : M.fenceConjuncts = 2 := by decide

/-! ### P -/

/-- The id of buyer `b`'s pledge in these pins. -/
def idOf : String → String
  | "a" => "pa"
  | "b" => "pb"
  | "c" => "pc"
  | "d" => "pd"
  | _ => "px"

/-- Buyer `b`'s pledge. -/
def pl (b : String) : P.Pledge := ⟨b, idOf b⟩

/-- Buyer `b`'s pledge command, every field the checks read valid. -/
def okPledge (b : String) : P.Cmd := .pledge b (idOf b) true .ok true true

/-- A command by `actor` under a fresh id that is an identifier, with exactly its op's keys, at
the state's version. -/
def ok (actor : String) (c : P.Cmd) : P.Event := .send actor true true true c

/-- The state the fenced code reaches by these events from `new/2`. -/
def after (es : List P.Event) : P.State := es.foldl (fun σ e => (P.step true σ e).2) P.initial

/-- `a` pledged. -/
def one : P.State := after [ok "a" (okPledge "a")]

/-- `a` and `b` pledged, the round activated by `b`'s pledge. -/
def bound : P.State := after [ok "a" (okPledge "a"), ok "b" (okPledge "b")]

/-- `a`, `b` and `c` pledged: the instance offer's capacity. -/
def full : P.State := after [ok "a" (okPledge "a"), ok "b" (okPledge "b"), ok "c" (okPledge "c")]

example : P.initial = ⟨[], none, []⟩ := by decide
example : P.capacity = 3 ∧ P.minQuantity = 2 := by decide
example : one = ⟨[pl "a"], none, [("a", okPledge "a")]⟩ := by decide
example : bound = ⟨[pl "a", pl "b"], some [pl "a", pl "b"],
    [("b", okPledge "b"), ("a", okPledge "a")]⟩ := by decide

-- The envelope and the views, at every state, distinct or not: checks on top of `step_oracle`,
-- each over every command, actor or state.

/-- Where one of the envelope's three checks refuses, `P.step` reads neither the actor nor the
command. -/
theorem envelope_refusal (g : Bool) (σ : P.State) (actor actor' : String)
    (idOk exact current : Bool) (cmd cmd' : P.Cmd) (h : (idOk && exact && current) = false) :
    P.step g σ (.send actor idOk exact current cmd) =
      P.step g σ (.send actor' idOk exact current cmd') := by
  cases idOk <;> cases exact <;> cases current <;> simp_all [P.step]

/-- `transition/4`'s verdict, admitted or the refusal, reads `seen` not at all and the activation
only through whether it is set. -/
theorem transition_view (g : Bool) (ps : List P.Pledge) (act act' : Option (List P.Pledge))
    (seen seen' : List (String × P.Cmd)) (actor : String) (cmd : P.Cmd)
    (ha : act.isSome = act'.isSome) :
    (P.transition g ⟨ps, act, seen⟩ actor cmd).map (fun _ => ()) =
      (P.transition g ⟨ps, act', seen'⟩ actor cmd).map (fun _ => ()) := by
  cases act <;> cases act' <;> simp at ha <;> cases cmd with
  | pledge b i ev cap un v =>
    cases cap <;> simp only [P.transition, Option.isSome_some, Option.isSome_none, Bool.true_and,
      Bool.false_and, apply_ite (Except.map fun _ : P.State => ())] <;> simp only [Except.map]
  | withdraw b i ev =>
    simp only [P.transition, Option.isSome_some, Option.isSome_none, Bool.and_true,
      Bool.and_false, apply_ite (Except.map fun _ : P.State => ())] <;> simp only [Except.map]

/-- `P.step`'s verdict reads the state's activation only through whether it is set, and `seen`
only through its newest entry's actor. -/
theorem step_view (g : Bool) (σ σ' : P.State) (e : P.Event) (hp : σ.pledges = σ'.pledges)
    (ha : σ.activated.isSome = σ'.activated.isSome)
    (hs : σ.seen.head?.map (·.1) = σ'.seen.head?.map (·.1)) :
    (P.step g σ e).1 = (P.step g σ' e).1 := by
  rcases σ with ⟨ps, act, seen⟩
  rcases σ' with ⟨ps', act', seen'⟩
  simp only at hp ha hs
  subst hp
  cases e with
  | malformed => rfl
  | resend actor same =>
    cases seen with
    | nil => cases seen' with
      | nil => rfl
      | cons y ys => simp at hs
    | cons x xs => cases seen' with
      | nil => simp at hs
      | cons y ys =>
        obtain ⟨a, c⟩ := x; obtain ⟨a', c'⟩ := y
        simp only [List.head?_cons, Option.map_some, Option.some.injEq] at hs
        subst hs
        simp only [P.step]; split <;> rfl
  | send actor idOk exact current cmd =>
    have hv := transition_view g ps act act' seen seen' actor cmd ha
    cases idOk <;> cases exact <;> cases current <;>
      simp only [P.step, Bool.not_true, Bool.not_false] <;> try rfl
    cases ht : P.transition g ⟨ps, act, seen⟩ actor cmd <;>
      cases ht' : P.transition g ⟨ps, act', seen'⟩ actor cmd <;>
      simp only [ht, ht'] at hv ⊢ <;> simp_all [Except.map]

-- The activation: the pledge that brings the pledges to 2 activates the round on them; a later
-- pledge joins it and the activation is kept, in both modes.
example : ∀ g, P.step g one (ok "b" (okPledge "b")) =
    (.accepted, ⟨[pl "a", pl "b"], some [pl "a", pl "b"], [("b", okPledge "b"), ("a", okPledge "a")]⟩) := by
  decide
example : ∀ g, P.step g bound (ok "c" (okPledge "c")) =
    (.accepted, ⟨[pl "a", pl "b", pl "c"], some [pl "a", pl "b"], ("c", okPledge "c") :: bound.seen⟩) := by
  decide
-- The fence: after activation the fenced code refuses a withdrawal, the unfenced one admits it
-- and keeps the activation; before it both admit it.
example : P.step true bound (ok "a" (.withdraw "a" "pa" true)) = (.bindingPledgeCannotBeWithdrawn, bound) := by
  decide
example : P.step false bound (ok "a" (.withdraw "a" "pa" true)) =
    (.accepted, ⟨[pl "b"], some [pl "a", pl "b"], ("a", .withdraw "a" "pa" true) :: bound.seen⟩) := by
  decide
example : ∀ g, P.step g one (ok "a" (.withdraw "a" "pa" true)) =
    (.accepted, ⟨[], none, ("a", .withdraw "a" "pa" true) :: one.seen⟩) := by decide
-- A member's second pledge: already binding after activation, a duplicate before it.
example : P.step true bound (ok "a" (okPledge "a")) = (.alreadyBinding, bound) := by decide
-- Capacity: a fourth buyer oversubscribes the instance offer.
example : ∀ g, P.step g full (ok "d" (okPledge "d")) = (.oversubscribed, full) := by decide

/-! ### `P.step` and `P.transition`, whole, against the code transcribed again

`Code` transcribes `GroupBuyCore.BindingRound.apply/4` and `transition/4` a second time, over `P`'s
types, from the code and not from `P`'s text: each function of the code they call is a definition
named after it, the checks run in the order of the code's `with` chains, and the verdicts are the
code's atoms. `pledges` is the code's map keyed by buyer, held as an association list and read only
as a map is: by key (`Map.get`, `Map.has_key?`), and, in the quote, by its values' ids (no two
alike) and their count. No verdict reads the list's order. `Map.put` of a new key appends it and
`Map.delete` filters it out, so that the successor is the list `P` keeps. `step_oracle` proves
`P.transition` and `P.step` equal to `Code`'s `transition` and `apply` at every state whose pledges
have distinct buyers and distinct ids (`Code.Distinct`), for every actor, command, event and mode;
`reachable_distinct` proves that every state `P` reaches, in either mode, is such a state. -/

namespace Code

open P (Pledge Cmd Event Verdict State Cap)

/-- The instance offer's `capacity`, in units. -/
def capacity : Nat := 3

/-- The instance offer's first tier's `min_quantity`, in units. -/
def firstTierMin : Nat := 2

/-- `Map.get(pledges, k)`: the pledge under buyer `k`. -/
def mapGet (m : List Pledge) (k : String) : Option Pledge := m.find? (·.buyer == k)

/-- `Map.has_key?(pledges, k)`. -/
def mapHasKey (m : List Pledge) (k : String) : Bool := (mapGet m k).isSome

/-- `Map.values(pledges)`. -/
def mapValues (m : List Pledge) : List Pledge := m

/-- `Map.put(pledges, p.buyer, p)`: a held key's pledge replaced, a new key's added. -/
def mapPut (m : List Pledge) (p : Pledge) : List Pledge :=
  if mapHasKey m p.buyer then m.map (fun q => if q.buyer == p.buyer then p else q) else m ++ [p]

/-- `Map.new(ps, &{&1.buyer, &1})`: each pledge put in turn into the empty map. -/
def mapNew (ps : List Pledge) : List Pledge := ps.foldl mapPut []

/-- `Map.delete(pledges, k)`. -/
def mapDelete (m : List Pledge) (k : String) : List Pledge := m.filter (·.buyer != k)

/-- `identifier/1`: `:ok`, or `:invalid_identifier`. -/
def identifier (isId : Bool) : Except Verdict Unit :=
  if isId then .ok () else .error .invalidIdentifier

/-- `evidence/1`: `identifier/1` of the `evidence_ref`. -/
def evidence (isId : Bool) : Except Verdict Unit := identifier isId

/-- `command_shape/1`: exactly the op's keys, or `:invalid_binding_command`. -/
def commandShape (exactKeys : Bool) : Except Verdict Unit :=
  if exactKeys then .ok () else .error .invalidBindingCommand

/-- `version/2`: the `expected_version` is the round's, or `:stale_binding_version`. -/
def version (atVersion : Bool) : Except Verdict Unit :=
  if atVersion then .ok () else .error .staleBindingVersion

/-- `validate_pledge_price/2`: a ceiling that is an integer in `1..@max` and at least the first
tier's unit price, one below that price, or no such integer. -/
def validatePledgePrice : Cap → Except Verdict Unit
  | .ok => .ok ()
  | .below => .error .priceCeilingBelowActivationTier
  | .invalid => .error .invalidPledge

/-- `unexpired_pledge/2`: an `expires_at` that is an integer after `now`, or `:expired_pledge`. -/
def unexpiredPledge (unexpired : Bool) : Except Verdict Unit :=
  if unexpired then .ok () else .error .expiredPledge

/-- `check_new_member/3`: an activated round refuses a buyer it holds as already binding; else a
buyer `Map.get` finds is a duplicate member, unless its pledge lapsed before activation, and no
admitted pledge lapses (OD5). -/
def checkNewMember (σ : State) (actor : String) : Except Verdict Unit :=
  if σ.activated.isSome && mapHasKey σ.pledges actor then .error .alreadyBinding
  else match mapGet σ.pledges actor with
    | none => .ok ()
    | some _ => .error .duplicateMemberPledge

/-- `Group.validate_pledges/2`: each pledge `valid_pledge?` (each admitted one passed it when it was
admitted, the command's is `valid`), then no two with one id:
`length(Enum.uniq_by(pledges, & &1.id)) != length(pledges)`. Its third check, no two of one buyer,
is not transcribed: `check_new_member/3` refused a held buyer before it, and `P` has no
`:duplicate_buyer`. -/
def validatePledges (ps : List Pledge) (valid : Bool) : Except Verdict Unit :=
  if !valid then .error .invalidPledges
  else if !decide (ps.map (·.id)).Nodup then .error .duplicatePledge
  else .ok ()

/-- Elixir's `with :ok <- c`: `rest` when `c` is `:ok`, else `c`'s error. -/
def withOk {α : Type} (c : Except Verdict Unit) (rest : Except Verdict α) : Except Verdict α :=
  match c with
  | .ok () => rest
  | .error v => .error v

/-- `Group.quote/3` at the instance offer, and `validate_join/3` once activated (it extends only a
lapsed pledge, and none lapsed), as `transition/4` reads it: the offer valid and unexpired (OD5),
`validate_pledges/2`, then the active units (every pledge active, OD5, and of one unit) within
capacity; `{:ok, candidate}` read for its `active_quantity`. -/
def quote (ps : List Pledge) (valid : Bool) : Except Verdict Nat :=
  withOk (validatePledges ps valid) <|
    let quantity := ps.length
    if capacity < quantity then .error .oversubscribed else .ok quantity

/-- `transition/4`. A pledge: `evidence/1`; a pledge whose buyer is the actor, else
`:unauthorized_or_expired_pledge`; the offer unexpired (OD5); `validate_pledge_price/2`;
`unexpired_pledge/2`; `check_new_member/3`; then the quote of `current`, the values (none lapsed,
OD5), with the pledge appended. The new map is `Map.new` of them, and a round not yet activated
activates on them once their units reach the first tier's minimum. A withdrawal: an activated round
refuses it (the clause `g` false drops); else the actor is the buyer, the evidence an identifier and
`Map.get` of the buyer has the pledge id, and the buyer's key is deleted, or
`:unknown_or_unauthorized_pledge`. -/
def transition (g : Bool) (σ : State) (actor : String) : Cmd → Except Verdict State
  | .pledge b i ev cap unexpired valid =>
    withOk (evidence ev) <|
    withOk (if b == actor then .ok () else .error .unauthorizedOrExpiredPledge) <|
    withOk (validatePledgePrice cap) <|
    withOk (unexpiredPledge unexpired) <|
    withOk (checkNewMember σ actor) <|
    let newPledges := mapValues σ.pledges ++ [⟨b, i⟩]
    match quote newPledges valid with
    | .error v => .error v
    | .ok quantity =>
      .ok { σ with pledges := mapNew newPledges,
                   activated := match σ.activated with
                     | some a => some a
                     | none => if firstTierMin ≤ quantity then some newPledges else none }
  | .withdraw b i ev =>
    if g && σ.activated.isSome then .error .bindingPledgeCannotBeWithdrawn
    else match actor == b, evidence ev, mapGet σ.pledges b with
      | true, .ok (), some p =>
        if p.id == i then .ok { σ with pledges := mapDelete σ.pledges b }
        else .error .unknownOrUnauthorizedPledge
      | _, _, _ => .error .unknownOrUnauthorizedPledge

/-- `apply/4`. An event its first clause does not match, without an id, an expected version and an
op at a `now` that is a non-negative integer (a malformed one, or a resend with nothing admitted),
falls to its second: `:invalid_binding_command`. A resend passes `state_shape/1`, `identifier/1`
and `command_shape/1` (an admitted command's id, its op's keys), and `Map.get(state.seen, id)` is
`seen`'s newest entry: `{^actor, ^command}` is `:duplicate`, anything else
`:idempotency_conflict`. A command under a fresh id passes `state_shape/1`, then `identifier/1` and
`command_shape/1`, finds `nil` in `seen`, then `version/2` and `transition/4`; an admitted one is
stored in `seen`. -/
def apply (g : Bool) (σ : State) : Event → Verdict × State
  | .malformed => (.invalidBindingCommand, σ)
  | .resend actor same =>
    match σ.seen with
    | [] => (.invalidBindingCommand, σ)
    | (a, _) :: _ => if a == actor && same then (.duplicate, σ) else (.idempotencyConflict, σ)
  | .send actor idOk exact current cmd =>
    match withOk (identifier idOk) <| withOk (commandShape exact) <| withOk (version current) <|
        transition g σ actor cmd with
    | .ok τ => (.accepted, { τ with seen := (actor, cmd) :: σ.seen })
    | .error v => (v, σ)

/-- What the code's map gives: the pledges' buyers, its keys, are distinct, and so are their ids,
which `validate_pledges/2` keeps. -/
def Distinct (σ : State) : Prop :=
  (σ.pledges.map (·.buyer)).Nodup ∧ (σ.pledges.map (·.id)).Nodup

theorem mapHasKey_eq (m : List Pledge) (k : String) :
    mapHasKey m k = (m.map (·.buyer)).contains k := by
  rw [Bool.eq_iff_iff]; simp [mapHasKey, mapGet, List.find?_isSome]

theorem mapGet_none (m : List Pledge) (k : String) :
    mapGet m k = none ↔ (m.map (·.buyer)).contains k = false := by
  rw [← mapHasKey_eq]; simp [mapHasKey]

theorem foldl_mapPut (l : List Pledge) : ∀ (acc : List Pledge),
    ((acc ++ l).map (·.buyer)).Nodup → l.foldl mapPut acc = acc ++ l := by
  induction l with
  | nil => intro acc _; simp
  | cons x xs ih =>
    intro acc h
    have hx : mapHasKey acc x.buyer = false := by
      rw [mapHasKey_eq]
      simp [List.nodup_append] at h
      simpa using fun a ha => (h.2.2 a ha).1
    simp only [List.foldl_cons, mapPut, hx, Bool.false_eq_true, ↓reduceIte]
    rw [ih (acc ++ [x]) (by simpa using h)]
    simp

theorem mapNew_append (m : List Pledge) (p : Pledge) (hb : (m.map (·.buyer)).Nodup)
    (hp : (m.map (·.buyer)).contains p.buyer = false) : mapNew (m ++ [p]) = m ++ [p] := by
  unfold mapNew
  have := foldl_mapPut (m ++ [p]) [] (by simp_all [List.nodup_append])
  simpa using this

theorem ids_nodup_append (m : List Pledge) (p : Pledge) (hi : (m.map (·.id)).Nodup) :
    ((m ++ [p]).map (·.id)).Nodup ↔ (m.map (·.id)).contains p.id = false := by
  simp [List.nodup_append, hi]

theorem withOk_eq_ok {α : Type} (c : Except Verdict Unit) (r : Except Verdict α) (x : α) :
    withOk c r = .ok x ↔ c = .ok () ∧ r = .ok x := by
  cases c <;> simp [withOk]

/-- **`P.transition` and `P.step` are the code**, whole: at every state whose pledges have distinct
buyers and distinct ids, for every actor, command and event, in both modes, each is equal to its
transcription in `Code`, the verdict and the state after it. -/
theorem step_oracle (g : Bool) (σ : State) (h : Distinct σ) :
    (∀ actor cmd, P.transition g σ actor cmd = transition g σ actor cmd) ∧
      ∀ e, P.step g σ e = apply g σ e := by
  obtain ⟨hb, hi⟩ := h
  have ht : ∀ actor cmd, P.transition g σ actor cmd = transition g σ actor cmd := by
    intro actor cmd
    cases cmd with
    | pledge b i ev cap un v =>
      cases ev
      · simp [P.transition, transition, evidence, identifier, withOk]
      by_cases hba : b = actor
      · subst hba
        cases cap
        · cases un
          · simp [P.transition, transition, evidence, identifier, withOk, validatePledgePrice,
              unexpiredPledge]
          cases hheld : (σ.pledges.map (·.buyer)).contains b
          · have hg := (mapGet_none σ.pledges b).2 hheld
            cases v
            · simp only [P.transition, transition, evidence, identifier, withOk, validatePledgePrice,
                unexpiredPledge, checkNewMember, mapHasKey_eq, hheld, hg, quote, validatePledges,
                Bool.and_false, Bool.not_true, Bool.not_false, bne_self_eq_false, beq_self_eq_true,
                Bool.false_eq_true, ↓reduceIte]
            cases hd : (σ.pledges.map (·.id)).contains i
            · have hn := (ids_nodup_append σ.pledges (⟨b, i⟩ : Pledge) hi).2 hd
              have hm := mapNew_append σ.pledges (⟨b, i⟩ : Pledge) hb hheld
              simp only [P.transition, transition, evidence, identifier, withOk, validatePledgePrice,
                unexpiredPledge, checkNewMember, mapHasKey_eq, hheld, hg, quote, validatePledges,
                mapValues, Bool.and_false, Bool.not_true, bne_self_eq_false, beq_self_eq_true,
                Bool.false_eq_true, ↓reduceIte, hd, hn, hm, decide_true]
              rw [show P.capacity = capacity from rfl, show P.minQuantity = firstTierMin from rfl]
              by_cases hc : capacity < (σ.pledges ++ [(⟨b, i⟩ : Pledge)]).length <;>
                simp only [hc, ↓reduceIte] <;> rfl
            · have hn : ¬ ((σ.pledges ++ [(⟨b, i⟩ : Pledge)]).map (·.id)).Nodup := by
                rw [ids_nodup_append σ.pledges (⟨b, i⟩ : Pledge) hi, hd]; decide
              simp only [P.transition, transition, evidence, identifier, withOk, validatePledgePrice,
                unexpiredPledge, checkNewMember, mapHasKey_eq, hheld, hg, quote, validatePledges,
                mapValues, Bool.and_false, Bool.not_true, bne_self_eq_false, beq_self_eq_true,
                Bool.false_eq_true, ↓reduceIte, hd, hn, decide_false, Bool.not_false]
          · obtain ⟨p, hp⟩ : ∃ p, mapGet σ.pledges b = some p := by
              have h' := mapHasKey_eq σ.pledges b
              rw [hheld] at h'
              exact Option.isSome_iff_exists.1 h'
            cases hact : σ.activated.isSome <;>
              simp only [P.transition, transition, evidence, identifier, withOk, validatePledgePrice,
                unexpiredPledge, checkNewMember, mapHasKey_eq, hheld, hp, hact, Bool.and_true,
                Bool.not_true, bne_self_eq_false, beq_self_eq_true, Bool.false_eq_true,
                ↓reduceIte]
        · simp [P.transition, transition, evidence, identifier, withOk, validatePledgePrice]
        · simp [P.transition, transition, evidence, identifier, withOk, validatePledgePrice]
      · simp [P.transition, transition, evidence, identifier, withOk, hba]
    | withdraw b i ev =>
      simp only [P.transition, transition]
      cases hf : (g && σ.activated.isSome)
      · simp only [Bool.false_eq_true, ↓reduceIte]
        cases hab : (actor == b) <;> cases ev <;> cases hfind : σ.pledges.find? (·.buyer == b) <;>
          simp [evidence, identifier, mapGet, hfind, mapDelete]
      · rfl
  refine ⟨ht, fun e => ?_⟩
  cases e with
  | malformed => rfl
  | resend actor same =>
    rcases σ with ⟨ps, act, seen⟩
    cases seen with
    | nil => rfl
    | cons x xs => simp only [P.step, apply, Bool.beq_comm (a := actor)]
  | send actor idOk exact current cmd =>
    cases idOk <;> cases exact <;> cases current <;>
      simp only [P.step, apply, identifier, commandShape, version, withOk, Bool.not_true,
        Bool.not_false, Bool.false_eq_true, ↓reduceIte]
    rw [ht actor cmd]
    all_goals cases transition g σ actor cmd <;> rfl

/-- An admitted transition keeps the pledges' buyers and ids distinct. -/
theorem transition_distinct {g : Bool} {σ τ : State} {actor : String} {cmd : Cmd} (hσ : Distinct σ)
    (h : transition g σ actor cmd = .ok τ) : Distinct τ := by
  obtain ⟨hb, hi⟩ := hσ
  cases cmd with
  | pledge b i ev cap un v =>
    simp only [transition, withOk_eq_ok] at h
    obtain ⟨_, hba, _, _, hnew, h⟩ := h
    have hba : b = actor := by cases hx : b == actor <;> simp_all
    subst hba
    have hg : mapGet σ.pledges b = none := by
      simp only [checkNewMember] at hnew
      split at hnew
      · cases hnew
      · split at hnew
        · assumption
        · cases hnew
    have hheld := (mapGet_none σ.pledges b).1 hg
    split at h
    · cases h
    · rename_i q hq
      cases h
      simp only [quote, withOk_eq_ok, validatePledges, mapValues] at hq
      obtain ⟨hv, _⟩ := hq
      have hn : ((σ.pledges ++ [(⟨b, i⟩ : Pledge)]).map (·.id)).Nodup := by
        by_cases hc : ((σ.pledges ++ [(⟨b, i⟩ : Pledge)]).map (·.id)).Nodup
        · exact hc
        · simp only [hc, decide_false, Bool.not_false, ↓reduceIte] at hv
          split at hv <;> cases hv
      simp only [Distinct, mapValues, mapNew_append σ.pledges (⟨b, i⟩ : Pledge) hb hheld]
      refine ⟨?_, hn⟩
      simp_all [List.nodup_append]
  | withdraw b i ev =>
    simp only [transition] at h
    split at h
    · cases h
    · split at h
      · split at h
        · cases h
          exact ⟨(List.filter_sublist.map _).nodup hb, (List.filter_sublist.map _).nodup hi⟩
        · cases h
      · cases h

/-- A step of `Code.apply` keeps the pledges' buyers and ids distinct. -/
theorem apply_distinct (g : Bool) (σ : State) (e : Event) (h : Distinct σ) :
    Distinct (apply g σ e).2 := by
  cases e with
  | malformed => exact h
  | resend actor same => simp only [apply]; split <;> (try split) <;> exact h
  | send actor idOk exact current cmd =>
    simp only [apply]
    cases hc : withOk (identifier idOk) (withOk (commandShape exact) (withOk (version current)
        (transition g σ actor cmd))) with
    | ok τ =>
      simp only [withOk_eq_ok] at hc
      have h' := transition_distinct h hc.2.2.2
      exact h'
    | error v => exact h

/-- **Every state `P` reaches**, in either mode, has pledges with distinct buyers and distinct ids,
so `step_oracle` holds there. -/
theorem reachable_distinct {g : Bool} {σ : State} (h : P.Reachable g σ) : Distinct σ := by
  induction h with
  | init hi => cases hi; exact ⟨List.nodup_nil, List.nodup_nil⟩
  | step _ hs ih =>
    cases hs
    rw [(step_oracle _ _ ih).2]
    exact apply_distinct _ _ _ ih

/-- Two states the code's map cannot tell apart: the same pledges and the same activation, each
in any order, and the same `seen`. -/
def Same (σ σ' : State) : Prop :=
  σ.pledges.Perm σ'.pledges ∧ Option.Rel List.Perm σ.activated σ'.activated ∧ σ.seen = σ'.seen

theorem mapGet_perm {m m' : List Pledge} (hp : m.Perm m') (hn : (m.map (·.buyer)).Nodup)
    (k : String) : mapGet m k = mapGet m' k := by
  induction hp with
  | nil => rfl
  | cons x _ ih =>
    simp only [List.map_cons, List.nodup_cons] at hn
    have := ih hn.2
    simp only [mapGet, List.find?_cons] at this ⊢
    rw [this]
  | swap x y l =>
    simp only [List.map_cons, List.nodup_cons, List.mem_cons, not_or] at hn
    simp only [mapGet, List.find?_cons]
    cases hx : x.buyer == k <;> cases hy : y.buyer == k <;> simp only
    simp only [beq_iff_eq] at hx hy
    exact absurd (hy.trans hx.symm) hn.1.1
  | trans h1 _ ih1 ih2 => rw [ih1 hn, ih2 ((h1.map _).nodup_iff.1 hn)]

/-- `transition/4`'s result at two states its map cannot tell apart: the same refusal, or
admitted states it cannot tell apart. -/
def SameResult : Except Verdict State → Except Verdict State → Prop
  | .error v, .error v' => v = v'
  | .ok τ, .ok τ' => Same τ τ'
  | _, _ => False

theorem transition_same (g : Bool) {σ σ' : State} (actor : String) (cmd : Cmd) (h : Distinct σ)
    (hs : Same σ σ') : SameResult (transition g σ actor cmd) (transition g σ' actor cmd) := by
  rcases σ with ⟨ps, act, seen⟩
  rcases σ' with ⟨ps', act', seen'⟩
  obtain ⟨hb, hi⟩ := h
  obtain ⟨hp, ha, hseen⟩ := hs
  simp only at hb hi hp ha hseen
  have hb' : (ps'.map (·.buyer)).Nodup := (hp.map _).nodup_iff.1 hb
  have hA : act'.isSome = act.isSome := by cases ha <;> rfl
  cases cmd with
  | pledge b i ev cap un v =>
    have hG : mapGet ps' actor = mapGet ps actor := (mapGet_perm hp hb actor).symm
    have hC : checkNewMember ⟨ps', act', seen'⟩ actor = checkNewMember ⟨ps, act, seen⟩ actor := by
      unfold checkNewMember mapHasKey; simp only; rw [hA, hG]
    have hQ : quote (mapValues ps' ++ [⟨b, i⟩]) v = quote (mapValues ps ++ [⟨b, i⟩]) v := by
      have hN := ((hp.append_right [(⟨b, i⟩ : Pledge)]).map (·.id)).nodup_iff
      have hL := (hp.append_right [(⟨b, i⟩ : Pledge)]).length_eq
      simp only [quote, validatePledges, mapValues, ← hL]
      by_cases hn : ((ps ++ [(⟨b, i⟩ : Pledge)]).map (·.id)).Nodup
      · simp only [hn, hN.1 hn, decide_true]; rfl
      · simp only [hn, mt hN.2 hn, decide_false]; rfl
    simp only [transition, hC, hQ]
    cases hc : checkNewMember ⟨ps, act, seen⟩ actor with
    | error w =>
      cases ev <;> cases hba : b == actor <;> cases cap <;> cases un <;>
        simp [withOk, evidence, identifier, validatePledgePrice, unexpiredPledge, SameResult]
    | ok u =>
      have hg : mapGet ps actor = none := by
        simp only [checkNewMember] at hc
        split at hc
        · cases hc
        · split at hc
          · assumption
          · cases hc
      cases hq : quote (mapValues ps ++ [⟨b, i⟩]) v with
      | error w =>
        cases ev <;> cases hba : b == actor <;> cases cap <;> cases un <;>
          simp [withOk, evidence, identifier, validatePledgePrice, unexpiredPledge, SameResult]
      | ok q =>
        cases ev <;> cases hba : b == actor <;> cases cap <;> cases un <;>
          simp only [withOk, evidence, identifier, validatePledgePrice, unexpiredPledge, SameResult,
            Bool.false_eq_true, ↓reduceIte]
        have hba : b = actor := by simpa using hba
        subst hba
        have hheld := (mapGet_none ps b).1 hg
        have hheld' := (mapGet_none ps' b).1 (by rw [hG]; exact hg)
        simp only [mapValues, mapNew_append ps (⟨b, i⟩ : Pledge) hb hheld,
          mapNew_append ps' (⟨b, i⟩ : Pledge) hb' hheld', Same]
        refine ⟨hp.append_right _, ?_, hseen⟩
        cases ha with
        | some hr => exact Option.Rel.some hr
        | none =>
          by_cases hm : firstTierMin ≤ q <;> simp only [hm, ↓reduceIte]
          · exact Option.Rel.some (hp.append_right _)
          · exact Option.Rel.none
  | withdraw b i ev =>
    have hG : mapGet ps' b = mapGet ps b := (mapGet_perm hp hb b).symm
    simp only [transition, hA, hG]
    split
    · simp [SameResult]
    · split
      · split
        · exact ⟨hp.filter _, ha, hseen⟩
        · simp [SameResult]
      · simp [SameResult]

/-- **The code's verdicts do not read the order** in which the map holds its pledges, nor the
order of the activation: at two states that differ only in those orders, `apply` gives the same
verdict, and states that again differ only in them. So `Code.apply`, and by `step_oracle`
`P.step`, gives the same verdicts along a run whatever order the code's map iterates in. -/
theorem apply_same (g : Bool) {σ σ' : State} (e : Event) (h : Distinct σ) (hs : Same σ σ') :
    (apply g σ e).1 = (apply g σ' e).1 ∧ Same (apply g σ e).2 (apply g σ' e).2 := by
  cases e with
  | malformed => exact ⟨rfl, hs⟩
  | resend actor same =>
    simp only [apply, hs.2.2]
    split <;> (try split) <;> exact ⟨rfl, hs⟩
  | send actor idOk exact current cmd =>
    have ht := transition_same g actor cmd h hs
    cases idOk <;> cases exact <;> cases current <;>
      simp only [apply, identifier, commandShape, version, withOk, Bool.false_eq_true, ↓reduceIte,
        true_and] <;>
      try exact hs
    revert ht
    cases transition g σ actor cmd <;> cases transition g σ' actor cmd <;>
      simp only [SameResult, false_implies]
    · intro hv; subst hv; exact ⟨rfl, hs⟩
    · intro hτ
      simp only [Same, true_and]
      exact ⟨hτ.1, hτ.2.1, by rw [hs.2.2]⟩

/-- `sproj` reads a state through `Same`: the images of two states `Same` relates hold the same
buyers and the same bound buyers, each in some order, and agree on every other var. -/
theorem sproj_same {σ σ' : State} (hs : Same σ σ') :
    (P.sproj σ).pledged.Perm (P.sproj σ').pledged ∧
      (P.sproj σ).boundAtActivation.Perm (P.sproj σ').boundAtActivation ∧
      (P.sproj σ).activated = (P.sproj σ').activated ∧
      (P.sproj σ).activations = (P.sproj σ').activations ∧
      (P.sproj σ).stockMoved = (P.sproj σ').stockMoved ∧
      (P.sproj σ).moneyMoved = (P.sproj σ').moneyMoved := by
  rcases σ with ⟨ps, act, seen⟩
  rcases σ' with ⟨ps', act', seen'⟩
  obtain ⟨hp, ha, _⟩ := hs
  simp only at hp ha
  cases ha with
  | none => exact ⟨hp.map _, List.Perm.refl _, rfl, rfl, rfl, rfl⟩
  | some hr => exact ⟨hp.map _, hr.map _, rfl, rfl, rfl, rfl⟩

/-- The bridge reads a state through `Same`: Quint's `obligation` holds of `sproj`'s image of one
of two states `Same` relates exactly when it holds of the other's. -/
theorem obligation_same {σ σ' : State} (hs : Same σ σ') :
    M.Obligation (P.sproj σ) ↔ M.Obligation (P.sproj σ') := by
  obtain ⟨hp, hb, ha, hn, hst, hm⟩ := sproj_same hs
  have hsub : M.subseteq (P.sproj σ).boundAtActivation (P.sproj σ).pledged =
      M.subseteq (P.sproj σ').boundAtActivation (P.sproj σ').pledged := by
    rw [Bool.eq_iff_iff]
    simp only [M.subseteq, List.all_eq_true, List.contains_iff_mem]
    constructor
    · intro h x hx; exact hp.mem_iff.1 (h x (hb.mem_iff.2 hx))
    · intro h x hx; exact hp.mem_iff.2 (h x (hb.mem_iff.1 hx))
  simp only [M.Obligation, M.size, hb.length_eq, hsub, ha, hn, hst, hm]

/-- `reachable_bound` reads a state through `Same`: where one of two states `Same` relates is
activated, so is the other, and its conclusion holds of one exactly when of the other. -/
theorem bound_same {σ σ' : State} (hs : Same σ σ') {B : List Pledge} (hB : σ.activated = some B) :
    ∃ B', σ'.activated = some B' ∧
      ((P.minQuantity ≤ B.length ∧ ∀ p ∈ B, ∃ q ∈ σ.pledges, q.buyer = p.buyer) ↔
        (P.minQuantity ≤ B'.length ∧ ∀ p ∈ B', ∃ q ∈ σ'.pledges, q.buyer = p.buyer)) := by
  rcases σ with ⟨ps, act, seen⟩
  rcases σ' with ⟨ps', act', seen'⟩
  obtain ⟨hp, ha, _⟩ := hs
  simp only at hp ha hB ⊢
  subst hB
  cases ha with
  | some hr =>
    refine ⟨_, rfl, ?_⟩
    rw [hr.length_eq]
    constructor
    · rintro ⟨hl, h⟩
      refine ⟨hl, fun p hp' => ?_⟩
      obtain ⟨q, hq, hqb⟩ := h p (hr.mem_iff.2 hp')
      exact ⟨q, hp.mem_iff.1 hq, hqb⟩
    · rintro ⟨hl, h⟩
      refine ⟨hl, fun p hp' => ?_⟩
      obtain ⟨q, hq, hqb⟩ := h p (hr.mem_iff.1 hp')
      exact ⟨q, hp.mem_iff.2 hq, hqb⟩

/-- `step_oracle` at every state `P` reaches, in either mode. -/
theorem reachable_oracle {g : Bool} {σ : State} (h : P.Reachable g σ) :
    (∀ actor cmd, P.transition g σ actor cmd = transition g σ actor cmd) ∧
      ∀ e, P.step g σ e = apply g σ e :=
  step_oracle g σ (reachable_distinct h)

end Code

/-- Runs from `new/2`, fenced, each with the verdicts `GroupBuyCore.BindingRound.apply/4` gives when
the same commands are played on it (Elixir; Evidence in the commit that adds them): each of the 17
verdicts, resends and the envelope's checks, the pledges out of buyer order, pledge ids that are
buyers' identifiers, withdrawals before and after activation. A sanity check of `Code` against the
code itself: `step_oracle` already equates `P.step` with `Code.apply` at every such state. -/
def runs : List (List P.Event × List P.Verdict) := [
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        ok "b" (.pledge "b" "pb" true .ok true true),
        ok "c" (.pledge "c" "pc" true .ok true true),
        ok "d" (.pledge "d" "pd" true .ok true true)],
       [.accepted, .accepted, .accepted, .oversubscribed]),
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        ok "a" (.pledge "a" "pz" true .ok true true),
        ok "b" (.pledge "b" "pb" true .ok true true),
        ok "a" (.pledge "a" "pz" true .ok true true)],
       [.accepted, .duplicateMemberPledge, .accepted, .alreadyBinding]),
      ([ok "b" (.pledge "b" "pb" true .ok true true),
        ok "a" (.pledge "a" "pa" true .ok true true),
        ok "a" (.pledge "a" "pz" true .ok true true)],
       [.accepted, .accepted, .alreadyBinding]),
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        ok "c" (.pledge "c" "a" true .ok true true)],
       [.accepted, .accepted]),
      ([ok "a" (.pledge "a" "b" true .ok true true),
        ok "b" (.pledge "b" "pb" true .ok true true)],
       [.accepted, .accepted]),
      ([ok "a" (.pledge "a" "a" true .ok true true),
        ok "a" (.withdraw "a" "a" true)],
       [.accepted, .accepted]),
      ([.malformed,
        .resend "a" true,
        .send "a" false true true (.pledge "a" "pa" true .ok true true),
        .send "a" true false true (.pledge "a" "pa" true .ok true true),
        .send "a" true true false (.pledge "a" "pa" true .ok true true),
        ok "a" (.pledge "a" "pa" true .ok true true)],
       [.invalidBindingCommand, .invalidBindingCommand, .invalidIdentifier, .invalidBindingCommand, .staleBindingVersion, .accepted]),
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        .resend "a" true,
        .resend "a" false,
        .resend "b" true,
        .send "b" true true false (.pledge "b" "pb" true .ok true true),
        ok "b" (.pledge "b" "pb" true .ok true true)],
       [.accepted, .duplicate, .idempotencyConflict, .idempotencyConflict, .staleBindingVersion, .accepted]),
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        ok "b" (.pledge "b" "pb" false .ok true true),
        ok "b" (.pledge "x" "pb" true .ok true true),
        ok "b" (.pledge "b" "pb" true .invalid true true),
        ok "b" (.pledge "b" "pb" true .below true true),
        ok "b" (.pledge "b" "pb" true .ok false true),
        ok "b" (.pledge "b" "pb" true .ok true false),
        ok "b" (.pledge "b" "pa" true .ok true true),
        ok "b" (.pledge "b" "pb" true .ok true true)],
       [.accepted, .invalidIdentifier, .unauthorizedOrExpiredPledge, .invalidPledge, .priceCeilingBelowActivationTier, .expiredPledge, .invalidPledges, .duplicatePledge, .accepted]),
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        ok "b" (.withdraw "a" "pa" true),
        ok "a" (.withdraw "a" "pb" true),
        ok "a" (.withdraw "a" "pa" false),
        ok "a" (.withdraw "b" "pa" true),
        ok "a" (.withdraw "a" "pa" true),
        ok "a" (.withdraw "a" "pa" true),
        ok "a" (.pledge "a" "pa" true .ok true true)],
       [.accepted, .unknownOrUnauthorizedPledge, .unknownOrUnauthorizedPledge, .unknownOrUnauthorizedPledge, .unknownOrUnauthorizedPledge, .accepted, .unknownOrUnauthorizedPledge, .accepted]),
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        ok "b" (.pledge "b" "pb" true .ok true true),
        ok "a" (.withdraw "a" "pa" true),
        ok "c" (.pledge "c" "pc" true .ok true true)],
       [.accepted, .accepted, .bindingPledgeCannotBeWithdrawn, .accepted]),
      ([ok "a" (.pledge "a" "pa" true .ok true true),
        ok "a" (.withdraw "a" "pa" true),
        ok "b" (.pledge "b" "pb" true .ok true true),
        ok "c" (.pledge "c" "pa" true .ok true true),
        ok "a" (.pledge "a" "pc" true .ok true true)],
       [.accepted, .accepted, .accepted, .accepted, .accepted])]

/-- The verdicts of a run from `new/2`, step by step. -/
def verdicts (f : P.State → P.Event → P.Verdict × P.State) (es : List P.Event) : List P.Verdict :=
  (es.foldl (fun (acc : List P.Verdict × P.State) e => ((f acc.2 e).1 :: acc.1, (f acc.2 e).2))
    ([], P.initial)).1.reverse

example : runs.all fun (es, vs) => verdicts (Code.apply true) es == vs && verdicts (P.step true) es == vs := by
  decide

/-! ### The projection -/

-- `sproj` and `eproj`, whole: the buyers pledged, whether activated, the activation count as
-- the obligation requires it, the buyers the activating quote covered, and no stock or money
-- moved; a pledge is `pledgeCross` when it brings a round not yet activated to the first
-- tier's minimum, else `pledgeJoin`, a withdrawal is `withdraw`, and the rest is no action.
example (σ : P.State) : P.sproj σ = ⟨σ.pledges.map (·.buyer), σ.activated.isSome,
    if σ.activated.isSome then 1 else 0, (σ.activated.getD []).map (·.buyer), 0, 0⟩ := rfl
example (σ : P.State) (e : P.Event) : P.eproj σ e =
    (match e with
    | .send _ _ _ _ (.pledge b ..) =>
      if σ.activated.isNone && decide (P.minQuantity ≤ σ.pledges.length + 1) then
        some (.pledgeCross b)
      else some (.pledgeJoin b)
    | .send _ _ _ _ (.withdraw b ..) => some (.withdraw b)
    | _ => none) := rfl

-- At concrete states: `new/2` at Quint's initial state, and the bound buyers apart from the
-- pledged ones.
example : P.sproj P.initial = M.initial := by decide
example : P.sproj ⟨[pl "b", pl "c"], some [pl "a", pl "b"], []⟩ =
    ⟨["b", "c"], true, 1, ["a", "b"], 0, 0⟩ := by decide
example : P.eproj one (ok "b" (okPledge "b")) = some (.pledgeCross "b") ∧
    P.eproj P.initial (ok "a" (okPledge "a")) = some (.pledgeJoin "a") ∧
    P.eproj bound (ok "c" (okPledge "c")) = some (.pledgeJoin "c") ∧
    P.eproj bound (ok "a" (.withdraw "a" "pa" true)) = some (.withdraw "a") ∧
    P.eproj one (.resend "a" true) = none ∧ P.eproj one .malformed = none := by decide

/-! ### The registry's lean block -/

-- Restated: a change to any named statement fails here. The model and bridge statements are
-- also pinned by RegistryPins.
example : ∀ {σ : M.State}, M.Reachable true σ → M.Obligation σ := M.reachable_obligation
example : ∀ {σ : P.State}, P.Reachable true σ → M.Obligation (P.sproj σ) := P.reachable_binding
example : ∀ (g : Bool) (σ : P.State) (e : P.Event),
    P.sproj (P.step g σ e).2 = P.sproj σ ∨
      ∃ a, P.eproj σ e = some a ∧ M.step g (P.sproj σ) a = some (P.sproj (P.step g σ e).2) :=
  P.step_proj
example : ∀ {g : Bool} {σ : P.State}, P.Reachable g σ → M.Reachable g (P.sproj σ) :=
  P.reachable_proj
example : ∀ {σ : P.State}, P.Reachable true σ → ∀ {B : List P.Pledge}, σ.activated = some B →
    P.minQuantity ≤ B.length ∧ ∀ p ∈ B, ∃ q ∈ σ.pledges, q.buyer = p.buyer := P.reachable_bound
example : ∀ (g : Bool) (σ : P.State) (e : P.Event),
    (σ.activated.isSome = true → (P.step g σ e).2.activated = σ.activated) ∧
      ((P.step g σ e).2.activated ≠ σ.activated →
        (P.step g σ e).2.activated = some (P.step g σ e).2.pledges ∧
          P.minQuantity ≤ (P.step g σ e).2.pledges.length) := P.activated_once
example : ∃ σ, M.Reachable true σ ∧ ¬ M.Witness σ := Instances.witness_reachable
example : ∃ σ, M.Reachable false σ ∧ ¬ M.Obligation σ := Instances.control_violates

-- The definitions those statements read, pinned whole by `rfl`: where each model starts, and
-- what it reaches.
example (σ : M.State) : M.Init σ = (σ = M.initial) := rfl
example (σ : P.State) : P.Init σ = (σ = P.initial) := rfl
example (g : Bool) : M.Reachable g = BizKitVectors.Refinement.Reachable M.Init (M.step g) := rfl
example (g : Bool) :
    P.Reachable g = BizKitVectors.Refinement.Reachable P.Init (fun σ e => some (P.step g σ e).2) := rfl

end Pins

end BizKitGroupBuyCoreBinding

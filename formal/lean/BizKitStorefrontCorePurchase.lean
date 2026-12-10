import Init

/-!
# storefront_core.purchase: the Lean twin of formal/quint/obligations/storefront_core_purchase.qnt

The same orders, pages, outcomes, actions and updates, and the same
obligation: a page is shown only for an admitted listing of the shop's lock
(W1); a captured charge is entitled at once, at most once (W3); only the
order's own token delivers (W4); and withdrawing never leaves a charge
pending once the shop has stopped selling (W5).

The obligation is not inductive on its own: a withdrawal must find every
uncharged checkout on a shown page. `Inv` adds that fact (a quoted order's
page is shown), `step_preserves` proves `Inv` inductive, and
`reachable_obligation` gives Quint's `Obligation` for every reachable state
of the guarded system, for histories of any length. `Instances` proves the
Quint witness reachable (an order captured after its page was withdrawn is
still entitled) and the control broken two ways.
`formal/link/lean/StorefrontCorePurchaseAgreement.lean` replays the committed
Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitStorefrontCorePurchase

inductive Order | o1 | o2
  deriving DecidableEq, Repr

inductive Page | none | shown | hiding
  deriving DecidableEq, Repr

inductive Status | none | quoted | cancelled | pending | closed | entitled
  deriving DecidableEq, Repr

inductive Outcome | captured | pending | declined
  deriving DecidableEq, Repr

inductive Lock | «match» | other
  deriving DecidableEq, Repr

inductive Token | own | other
  deriving DecidableEq, Repr

structure Slot where
  st : Status
  en : Nat
  deriving DecidableEq, Repr

structure State where
  page : Page
  listed : Bool
  slot : Order → Slot
  delivered : Order → Bool
  honoured : Bool
  violated : Bool

def init : State :=
  { page := .none, listed := true, slot := fun _ => ⟨.none, 0⟩, delivered := fun _ => false,
    honoured := false, violated := false }

inductive Action
  | publish (truthful : Bool) (lock : Lock)
  | withdraw
  | start (o : Order)
  | pay (o : Order) (out : Outcome)
  | reconcile (o : Order) (out : Outcome)
  | deliver (o : Order) (t : Token)

def enabled (_ : State) (_ : Action) : Bool := true

def set {α : Type} (f : Order → α) (o : Order) (x : α) : Order → α :=
  fun o' => if o' = o then x else f o'

def noPending (f : Order → Slot) : Bool := (f .o1).st != .pending && (f .o2).st != .pending

/-- W5: the shop stops selling once no charge is pending (the control at once). -/
def settled (guarded : Bool) (pg : Page) (listed : Bool) (f : Order → Slot) : Page × Bool :=
  if pg == .hiding && (!guarded || noPending f) then (.none, false) else (pg, listed)

/-- W3: a capture is entitled at once, if the shop still sells the release. -/
def capture (o : Order) (listed : Bool) (f : Order → Slot) : Order → Slot :=
  if listed then set f o ⟨.entitled, (f o).en + 1⟩ else set f o ⟨.closed, (f o).en⟩

/-- What a charge's outcome does to the order `o`'s slot, when it is charged. -/
def charge (o : Order) (listed : Bool) (f : Order → Slot) : Outcome → Order → Slot
  | .captured => capture o listed f
  | .pending => set f o ⟨.pending, (f o).en⟩
  | .declined => set f o ⟨.closed, (f o).en⟩

/-- What a looked-up outcome does to a pending order: a pending answer changes nothing. -/
def resolve (o : Order) (listed : Bool) (f : Order → Slot) : Outcome → Order → Slot
  | .pending => f
  | out => charge o listed f out

def cancelQuoted (f : Order → Slot) : Order → Slot :=
  fun o => if (f o).st == .quoted then ⟨.cancelled, (f o).en⟩ else f o

def next (guarded : Bool) (s : State) : Action → State
  | .publish truthful lock =>
    let ok := s.page == .none && s.listed && truthful && lock == .match
    { s with page := if ok then .shown else s.page }
  | .withdraw =>
    let f := if s.page == .shown then cancelQuoted s.slot else s.slot
    let pg := if s.page == .shown then .hiding else s.page
    let r := settled guarded pg s.listed f
    { s with slot := f, page := r.1, listed := r.2, violated := s.violated || (!r.2 && !noPending f) }
  | .start o =>
    if (s.slot o).st == .none && s.page == .shown then
      { s with slot := set s.slot o ⟨.quoted, (s.slot o).en⟩ }
    else s
  | .pay o out =>
    let calls := (s.slot o).st == .quoted
    let f := if calls then charge o s.listed s.slot out else s.slot
    { s with
      slot := f,
      honoured := s.honoured || (decide ((s.slot o).en < (f o).en) && s.page == .hiding),
      violated := s.violated || (calls && out == .captured && (f o).st != .entitled) }
  | .reconcile o out =>
    let pend := (s.slot o).st == .pending
    let f := if pend then resolve o s.listed s.slot out else s.slot
    let r := settled guarded s.page s.listed f
    { s with
      slot := f, page := r.1, listed := r.2,
      honoured := s.honoured || (decide ((s.slot o).en < (f o).en) && s.page == .hiding),
      violated := s.violated || (pend && out == .captured && (f o).st != .entitled) }
  | .deliver o t =>
    let ready := (s.slot o).st == .entitled
    let own := t == .own && (s.slot o).st != .none
    let ok := ready && (own || !guarded)
    { s with
      delivered := if ok then set s.delivered o true else s.delivered,
      violated := s.violated || (ok && !own) }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`: no rule broken, a shown page is sold by the shop, no charge is pending
once the shop stops selling, and each order is entitled at most once, exactly when entitled. -/
def Obligation (s : State) : Prop :=
  s.violated = false ∧ (s.page ≠ .none → s.listed = true) ∧
    ∀ o, ((s.slot o).st = .pending → s.listed = true) ∧ (s.slot o).en ≤ 1 ∧
      ((s.slot o).en = 1 ↔ (s.slot o).st = .entitled)

/-- One order is well: entitled at most once, exactly when entitled. -/
def Good (x : Slot) : Prop := x.en ≤ 1 ∧ (x.en = 1 ↔ x.st = .entitled)

/-- The inductive invariant: the obligation, and a quoted order's page is shown. -/
def Inv (s : State) : Prop :=
  s.violated = false ∧ (s.page ≠ .none → s.listed = true) ∧
    ∀ o, ((s.slot o).st = .pending → s.listed = true) ∧ ((s.slot o).st = .quoted → s.page = .shown) ∧
      Good (s.slot o)

theorem inv_obligation {s : State} (h : Inv s) : Obligation s :=
  ⟨h.1, h.2.1, fun o => ⟨(h.2.2 o).1, (h.2.2 o).2.2.1, (h.2.2 o).2.2.2⟩⟩

/-- A charged order stays well: decided over its status, count (0 or 1) and the outcome. -/
theorem charge_good (o : Order) (f : Order → Slot) (out : Outcome)
    (hq : (f o).st = .quoted ∨ (f o).st = .pending) (hg : Good (f o)) :
    Good (charge o true f out o) ∧ (out = .captured → (charge o true f out o).st = .entitled) := by
  obtain ⟨st, en⟩ := f o |> fun x => (x : Slot)
  have hle : (f o).en ≤ 1 := hg.1
  have hne : (f o).en = 0 := by
    rcases hq with hq | hq <;> have := hg.2 <;> simp_all <;> omega
  cases out <;> simp_all [charge, capture, set, Good]

theorem charge_other (o o' : Order) (f : Order → Slot) (out : Outcome) (h : o' ≠ o) :
    charge o true f out o' = f o' := by
  cases out <;> simp [charge, capture, set, h]

theorem resolve_eq (o : Order) (f : Order → Slot) (out : Outcome) :
    resolve o true f out = if out = .pending then f else charge o true f out := by
  cases out <;> rfl

/-- With the shop no longer selling, no charge is pending. -/
theorem noPending_of {f : Order → Slot} {l : Bool} (h : ∀ o, (f o).st = .pending → l = true)
    (hl : l = false) : noPending f = true := by
  simp only [noPending, Bool.and_eq_true, bne_iff_ne, ne_eq]
  exact ⟨fun e => absurd (h .o1 e) (by simp [hl]), fun e => absurd (h .o2 e) (by simp [hl])⟩

theorem step_preserves {s : State} (a : Action) (h : Inv s) : Inv (next true s a) := by
  obtain ⟨hv, hpl, ho⟩ := h
  cases a with
  | publish truthful lock =>
    refine ⟨hv, ?_, fun o => ?_⟩
    · simp only [next]; split <;> simp_all
    · obtain ⟨hp, hq, hg⟩ := ho o
      refine ⟨hp, fun h => ?_, hg⟩
      simp only [next]; have := hq h; simp_all
  | withdraw =>
    by_cases hs : s.page = .shown
    · have hl := hpl (by simp [hs])
      by_cases hn : noPending (cancelQuoted s.slot) = true
      · refine ⟨by simp [next, hs, settled, hn, hv], by simp [next, hs, settled, hn], fun o => ?_⟩
        obtain ⟨hp, _, hg⟩ := ho o
        have hn' := hn
        simp only [noPending, Bool.and_eq_true, bne_iff_ne, ne_eq] at hn'
        refine ⟨fun h => ?_, fun h => ?_, ?_⟩
        · cases o <;> simp_all [next, settled, noPending]
        · simp only [next, hs, beq_self_eq_true, ite_true, cancelQuoted] at h
          split at h <;> simp_all
        · simp only [next, hs, beq_self_eq_true, ite_true, cancelQuoted]
          split <;> simp_all [Good]
      · have hn0 : noPending (cancelQuoted s.slot) = false := by simpa using hn
        refine ⟨by simp [next, hs, settled, hn0, hv, hl], by simp [next, hs, settled, hn0, hl],
          fun o => ?_⟩
        obtain ⟨hp, _, hg⟩ := ho o
        refine ⟨fun _ => by simp [next, hs, settled, hn0, hl], fun h => ?_, ?_⟩
        · simp only [next, hs, beq_self_eq_true, ite_true, cancelQuoted] at h
          split at h <;> simp_all
        · simp only [next, hs, beq_self_eq_true, ite_true, cancelQuoted]
          split <;> simp_all [Good]
    · -- Not shown: no order is quoted, and a hidden page always has a pending charge.
      have hnq : ∀ o, (s.slot o).st ≠ .quoted := fun o h => hs ((ho o).2.1 h)
      by_cases hh : s.page = .hiding
      · by_cases hn : noPending s.slot = true
        · refine ⟨by simp [next, hh, settled, hn, hv], by simp [next, hh, settled, hn],
            fun o => ⟨fun h => ?_, fun h => absurd h (by simp [next, hh, settled, hn, hnq]),
              by simpa [next, hh, settled, hn] using (ho o).2.2⟩⟩
          simp only [noPending, Bool.and_eq_true, bne_iff_ne, ne_eq] at hn
          cases o <;> simp_all [next, settled]
        · have hn0 : noPending s.slot = false := by simpa using hn
          have hl := hpl (by simp [hh])
          refine ⟨by simp [next, hh, settled, hn0, hv, hl], by simp [next, hh, settled, hn0, hl],
            fun o => ⟨fun _ => by simp [next, hh, settled, hn0, hl],
              fun h => absurd h (by simp [next, hh, settled, hn0, hnq]),
              by simpa [next, hh, settled, hn0] using (ho o).2.2⟩⟩
      · have hnone : s.page = .none := by cases hp : s.page <;> simp_all
        refine ⟨by simpa [next, hnone, settled, hv] using noPending_of (fun o => (ho o).1),
          by simp [next, hnone, settled], fun o => ?_⟩
        obtain ⟨hp, hq, hg⟩ := ho o
        exact ⟨by simpa [next, hnone, settled] using hp,
          fun h => absurd h (by simp [next, hnone, settled, hnq]),
          by simpa [next, hnone, settled] using hg⟩
  | start o =>
    simp only [next]
    split
    · rename_i hc
      simp only [Bool.and_eq_true, beq_iff_eq] at hc
      refine ⟨hv, hpl, fun o' => ?_⟩
      by_cases ho' : o' = o
      · subst ho'
        obtain ⟨_, _, hg⟩ := ho o'
        refine ⟨by simp [set], fun _ => hc.2, ?_⟩
        have h1 := hg.1
        have h2 : (s.slot o').en ≠ 1 := fun e => by have := hg.2.1 e; simp_all
        have : (s.slot o').en = 0 := by omega
        simp [set, Good, this]
      · simpa [set, ho'] using ho o'
    · exact ⟨hv, hpl, ho⟩
  | pay o out =>
    by_cases hc : (s.slot o).st = .quoted
    · have hshown := (ho o).2.1 hc
      have hl := hpl (by simp [hshown])
      obtain ⟨hgood, hent⟩ := charge_good o s.slot out (Or.inl hc) (ho o).2.2
      refine ⟨?_, hpl, fun o' => ?_⟩
      · simp only [next, hc, beq_self_eq_true, ite_true, hl, hv, Bool.false_or, Bool.and_eq_false_iff]
        cases out <;> simp_all
      · by_cases ho' : o' = o
        · subst ho'
          refine ⟨fun _ => hl, fun _ => hshown, by simpa [next, hc, hl] using hgood⟩
        · simpa [next, hc, hl, charge_other o o' s.slot out ho'] using ho o'
    · have hc' : ((s.slot o).st == .quoted) = false := by simpa using hc
      exact ⟨by simp [next, hc', hv], hpl, fun o' => by simpa [next, hc'] using ho o'⟩
  | reconcile o out =>
    by_cases hc : (s.slot o).st = .pending
    · have hl := (ho o).1 hc
      obtain ⟨hgood, hent⟩ := charge_good o s.slot out (Or.inr hc) (ho o).2.2
      have hf : ∀ o', (resolve o true s.slot out o').st = .quoted → s.page = .shown := by
        intro o' h
        rw [resolve_eq] at h
        split at h
        · exact (ho o').2.1 h
        · by_cases ho' : o' = o
          · subst ho'; cases out <;> simp_all [charge, capture, set]
          · rw [charge_other o o' s.slot out ho'] at h; exact (ho o').2.1 h
      have hg : ∀ o', Good (resolve o true s.slot out o') := by
        intro o'
        rw [resolve_eq]; split
        · exact (ho o').2.2
        · by_cases ho' : o' = o
          · subst ho'; exact hgood
          · rw [charge_other o o' s.slot out ho']; exact (ho o').2.2
      have hcap : out = .captured → (resolve o true s.slot out o).st = .entitled := by
        intro h; subst h; exact hent rfl
      by_cases hset : (s.page == .hiding && noPending (resolve o true s.slot out)) = true
      · simp only [Bool.and_eq_true, beq_iff_eq] at hset
        refine ⟨?_, by simp [next, hc, hl, settled, hset], fun o' => ⟨fun h => ?_, fun h => ?_, ?_⟩⟩
        · simp only [next, hc, beq_self_eq_true, ite_true, hl, hv, Bool.false_or]
          cases out <;> simp_all
        · have hn := hset.2
          simp only [noPending, Bool.and_eq_true, bne_iff_ne, ne_eq] at hn
          cases o' <;> simp_all [next, settled]
        · have := hf o' (by simpa [next, hc, hl, settled, hset] using h)
          simp_all
        · simpa [next, hc, hl, settled, hset] using hg o'
      · have hset' : (s.page == .hiding && noPending (resolve o true s.slot out)) = false := by
          simpa using hset
        refine ⟨?_, by simp [next, hc, hl, settled, hset'],
          fun o' => ⟨fun _ => by simp [next, hc, hl, settled, hset'],
            fun h => by simpa [next, hc, hl, settled, hset'] using hf o' (by simpa [next, hc, hl, settled, hset'] using h),
            by simpa [next, hc, hl, settled, hset'] using hg o'⟩⟩
        simp only [next, hc, beq_self_eq_true, ite_true, hl, hv, Bool.false_or]
        cases out <;> simp_all
    · have hc' : ((s.slot o).st == .pending) = false := by simpa using hc
      by_cases hset : (s.page == .hiding && noPending s.slot) = true
      · simp only [Bool.and_eq_true, beq_iff_eq] at hset
        have hnq : ∀ o', (s.slot o').st ≠ .quoted := fun o' h => by
          have := (ho o').2.1 h; simp_all
        refine ⟨by simp [next, hc', hv], by simp [next, hc', settled, hset],
          fun o' => ⟨fun h => ?_, fun h => absurd h (by simpa [next, hc', settled, hset] using hnq o'),
            by simpa [next, hc', settled, hset] using (ho o').2.2⟩⟩
        have hn := hset.2
        simp only [noPending, Bool.and_eq_true, bne_iff_ne, ne_eq] at hn
        cases o' <;> simp_all [next, settled]
      · have hset' : (s.page == .hiding && noPending s.slot) = false := by simpa using hset
        exact ⟨by simp [next, hc', hv], by simpa [next, hc', settled, hset'] using hpl,
          fun o' => by simpa [next, hc', settled, hset'] using ho o'⟩
  | deliver o t =>
    refine ⟨?_, hpl, ho⟩
    simp only [next, hv, Bool.false_or]
    cases t <;> simp

theorem reachable_inv {s : State} (h : Reachable true s) : Inv s := by
  induction h with
  | init => exact ⟨rfl, fun h => by simp [init] at h, fun _ => by simp [init, Good]⟩
  | step a _ _ ih => exact step_preserves a ih

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s :=
  inv_obligation (reachable_inv h)

/-- W4: a guarded delivery happens only for the order's own token. -/
theorem deliver_own_only (s : State) (o : Order) (t : Token)
    (h : (next true s (.deliver o t)).delivered o = true) (hn : s.delivered o = false) :
    t = .own := by
  cases t <;> simp_all [next]

/-- W5: a guarded withdrawal never stops the shop selling while a charge is pending. -/
theorem withdraw_keeps_pending {s : State} (h : Reachable true s) (o : Order)
    (hp : ((next true s .withdraw).slot o).st = .pending) : (next true s .withdraw).listed = true :=
  ((reachable_inv (.step .withdraw h rfl)).2.2 o).1 hp

namespace Instances

/-- Quint `obligationWitness` is violated: the page is published, o1 is charged and pending,
the page is withdrawn (deferred), and the capture on reconciliation is still entitled. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.honoured = true :=
  ⟨_, .step (.reconcile .o1 .captured) (.step .withdraw (.step (.pay .o1 .pending)
      (.step (.start .o1) (.step (.publish true .match) .init rfl) rfl) rfl) rfl) rfl, by decide⟩

/-- The control stops selling at once, stranding a pending charge. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step .withdraw (.step (.pay .o1 .pending)
      (.step (.start .o1) (.step (.publish true .match) .init rfl) rfl) rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

/-- The control delivers an entitlement for another token. -/
theorem control_any_token : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.deliver .o1 .other) (.step (.pay .o1 .captured)
      (.step (.start .o1) (.step (.publish true .match) .init rfl) rfl) rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

end Instances

end BizKitStorefrontCorePurchase

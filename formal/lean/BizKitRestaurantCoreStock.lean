import Init

/-!
# restaurant_core.stock: the Lean twin of formal/quint/obligations/restaurant_core_stock.qnt

The same stock items, orders, actions, guards and updates, and the same
obligation: for every stock item the active holds never exceed what is on
hand at the kitchen (S), and no preparation commits a hold that is not live
(C1). Each item is an InventoryCore aggregate, in the vocabulary of
`BizKitInventoryLocations`: on hand at two locations (the kitchen, where holds
are, and the store), a version, an expiry watermark, and one reservation per
order with its remaining quantity, expiry and status. A placement reserves its
whole basket or nothing (A1), an order that ever held stock holds nothing
again (A2), preparation commits each hold whole (C1), cancelling releases the
holds still active (C2), every event first expires the touched items' holds
due at its timestamp (E1), and a device only receives or transfers unheld
stock (D1).

Lean generalises where it is free: quantities, line counts, timestamps and
the hold time are any natural numbers, where Quint picks them from small
ranges and holds for two time units. `reachable_obligation` proves the
obligation for every reachable state of the guarded system, for histories of
any length, through the invariant `Inv`. `place_all_or_none`, `place_once`,
`prepare_refuses_expired` and `device_inert` state the rules for any single
step. `Instances` proves the Quint witness reachable and the unguarded
control broken two ways: stock held twice, and an expired hold committed.
`formal/link/lean/RestaurantCoreStockAgreement.lean` replays the committed
Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitRestaurantCoreStock

inductive Item | bun | patty
  deriving DecidableEq, Repr

inductive Order | o1 | o2 | o3
  deriving DecidableEq, Repr

inductive Status | none | active | committed | released | expired
  deriving DecidableEq, Repr

inductive Dir | out | inward
  deriving DecidableEq, Repr

inductive DeviceOp | reserve | commit | release
  deriving DecidableEq, Repr

structure Res where
  remaining : Nat
  expires : Nat
  status : Status
  deriving DecidableEq, Repr

/-- One InventoryCore aggregate (cf. `BizKitInventoryLocations.Stock`). -/
structure Agg where
  kitchen : Nat
  store : Nat
  version : Nat
  watermark : Nat
  res : Order → Res

structure State where
  stock : Item → Agg
  holds : Order → Item → Bool
  violated : Bool
  shortRefused : Bool
  expiredRefused : Bool

/-- Quint `Hold`: a hold expires this long after placement. -/
def hold : Nat := 2

def noRes : Res := ⟨0, 0, .none⟩
def emptyAgg : Agg := ⟨0, 0, 0, 0, fun _ => noRes⟩

def init : State :=
  { stock := fun _ => emptyAgg, holds := fun _ _ => false,
    violated := false, shortRefused := false, expiredRefused := false }

def upd {α : Type} {β : Type} [DecidableEq α] (f : α → β) (k : α) (v : β) : α → β :=
  fun k' => if k' = k then v else f k'

/-- What an order's reservation holds: its remaining quantity while active. -/
def contrib (r : Res) : Nat := if r.status = .active then r.remaining else 0

def heldR (r : Order → Res) : Nat := contrib (r .o1) + contrib (r .o2) + contrib (r .o3)

/-- Active held at the kitchen (`BizKitInventoryLocations.held`, summed over orders). -/
def held (a : Agg) : Nat := heldR a.res

def available (a : Agg) : Nat := a.kitchen - held a

/-- E1: a reservation due at `t`. -/
def dueRes (r : Res) (t : Nat) : Bool := r.status == .active && decide (r.expires ≤ t)

def expRes (r : Res) (t : Nat) : Res := if dueRes r t then { r with status := .expired } else r

/-- E1: expire the holds due at `t`, recorded (a version) only when one is due. -/
def due (a : Agg) (t : Nat) : Bool :=
  decide (t > a.watermark) && (dueRes (a.res .o1) t || dueRes (a.res .o2) t || dueRes (a.res .o3) t)

def expire (a : Agg) (t : Nat) : Agg :=
  if due a t then { a with version := a.version + 1, watermark := t, res := fun o => expRes (a.res o) t }
  else a

/-- A1: what a basket of `b` burgers, `m` melts and `x` toasts uses of each item. -/
def demand : Item → Nat → Nat → Nat → Nat
  | .bun, b, _, x => b + x
  | .patty, b, m, _ => b + 2 * m

inductive Reason | ok | retry | late | short
  deriving DecidableEq, Repr

inductive Action
  | receive (i : Item) (q t : Nat)
  | transfer (i : Item) (dir : Dir) (q t : Nat)
  | forge (i : Item) (op : DeviceOp) (o : Order) (t : Nat)
  | place (o : Order) (b m x t : Nat)
  | prepare (o : Order) (t : Nat)
  | cancel (o : Order) (t : Nat)

/-- Quint: every action is always enabled; a refused one changes no stock. -/
def enabled (_s : State) : Action → Bool
  | _ => true

/-- A2: the order ever held stock. -/
def placed (s : State) (o : Order) : Bool :=
  ((s.stock .bun).res o).status != .none || ((s.stock .patty).res o).status != .none

/-- The aggregate of `i` after expiring at `t` when `touched`. -/
def touch (s : State) (touched : Item → Bool) (t : Nat) (i : Item) : Agg :=
  if touched i then expire (s.stock i) t else s.stock i

/-- A1: why item `i` of the basket refuses, after expiry. The control reads on
hand, ignoring other orders' holds. -/
def fails (guarded : Bool) (a : Agg) (d t : Nat) : Reason :=
  if t + hold ≤ a.watermark then .late
  else if d > (if guarded then available a else a.kitchen) then .short
  else .ok

def placeReason (guarded : Bool) (s : State) (o : Order) (b m x t : Nat) : Reason :=
  let basket := fun i => decide (demand i b m x > 0)
  let a := touch s basket t
  let f := fun i => fails guarded (a i) (demand i b m x) t
  if placed s o then .retry
  else if (basket .bun && (s.stock .bun).version == 0) || (basket .patty && (s.stock .patty).version == 0) then .short
  else if (!basket .bun || f .bun == .ok) && (!basket .patty || f .patty == .ok) then .ok
  else if basket .bun && f .bun != .ok then f .bun
  else f .patty

/-- C1: every item of the hold is still active once expired at `t`. -/
def live (s : State) (o : Order) (t : Nat) : Bool :=
  let a := touch s (s.holds o) t
  (!s.holds o .bun || ((a .bun).res o).status == .active) &&
    (!s.holds o .patty || ((a .patty).res o).status == .active)

def next (guarded : Bool) (s : State) : Action → State
  | .receive i q t =>
    let a := expire (s.stock i) t
    let a' : Agg := { a with kitchen := a.kitchen + q, version := a.version + 1 }
    { s with stock := upd s.stock i a' }
  | .transfer i dir q t =>
    let a := expire (s.stock i) t
    match dir with
    | .out =>
      let a' : Agg := { a with kitchen := a.kitchen - q, store := a.store + q, version := a.version + 1 }
      if q ≤ (if guarded then available a else a.kitchen) then { s with stock := upd s.stock i a' }
      else s
    | .inward =>
      let a' : Agg := { a with kitchen := a.kitchen + q, store := a.store - q, version := a.version + 1 }
      if q ≤ a.store then { s with stock := upd s.stock i a' }
      else s
  | .forge _ _ _ _ => s
  | .place o b m x t =>
    let basket := fun i => decide (demand i b m x > 0)
    if !(basket .bun || basket .patty) then s
    else
      let reason := placeReason guarded s o b m x t
      if reason = .ok then
        { s with
          stock := fun i =>
            let a := touch s basket t i
            if basket i then
              { a with version := a.version + 1, res := upd a.res o ⟨demand i b m x, t + hold, .active⟩ }
            else s.stock i,
          holds := upd s.holds o basket }
      else { s with shortRefused := s.shortRefused || reason == .short }
  | .prepare o t =>
    let items := s.holds o
    if !(items .bun || items .patty) then s
    else if live s o t || !guarded then
      { s with
        stock := fun i =>
          let a := touch s items t i
          let r := a.res o
          if items i then
            { a with kitchen := a.kitchen - r.remaining, version := a.version + 1,
                     res := upd a.res o { r with remaining := 0, status := .committed } }
          else s.stock i,
        holds := upd s.holds o (fun _ => false),
        violated := s.violated || !live s o t }
    else { s with expiredRefused := true }
  | .cancel o t =>
    let items := s.holds o
    if !(items .bun || items .patty) then s
    else
      { s with
        stock := fun i =>
          let a := touch s items t i
          let r := a.res o
          if items i then
            (if r.status = .active then
              { a with version := a.version + 1, res := upd a.res o { r with status := .released } }
             else a)
          else s.stock i,
        holds := upd s.holds o (fun _ => false) }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- S: no stock item holds more than it has at the kitchen. -/
def Safe (s : State) : Prop := ∀ i, held (s.stock i) ≤ (s.stock i).kitchen

/-- Quint `obligation`: S, and no step broke C1. -/
def Obligation (s : State) : Prop := Safe s ∧ s.violated = false

def Inv (s : State) : Prop := Obligation s

/-! ## Accounting lemmas -/

theorem contrib_expRes_le (r : Res) (t : Nat) : contrib (expRes r t) ≤ contrib r := by
  unfold expRes; split <;> simp [contrib]

theorem held_expire_le (a : Agg) (t : Nat) : held (expire a t) ≤ held a := by
  unfold expire; split
  · have h1 := contrib_expRes_le (a.res .o1) t
    have h2 := contrib_expRes_le (a.res .o2) t
    have h3 := contrib_expRes_le (a.res .o3) t
    simp only [held, heldR]; omega
  · exact Nat.le_refl _

theorem expire_kitchen (a : Agg) (t : Nat) : (expire a t).kitchen = a.kitchen := by
  unfold expire; split <;> rfl

theorem expire_none (a : Agg) (t : Nat) (o : Order) (h : (a.res o).status = .none) :
    ((expire a t).res o).status = .none := by
  unfold expire; split
  · simp [expRes, dueRes, h]
  · exact h

theorem expire_safe (a : Agg) (t : Nat) (h : held a ≤ a.kitchen) :
    held (expire a t) ≤ (expire a t).kitchen := by
  have := held_expire_le a t; rw [expire_kitchen]; omega

theorem touch_safe (s : State) (hs : Safe s) (touched : Item → Bool) (t : Nat) (i : Item) :
    held (touch s touched t i) ≤ (touch s touched t i).kitchen := by
  unfold touch; split
  · exact expire_safe _ _ (hs i)
  · exact hs i

theorem touch_none (s : State) (touched : Item → Bool) (t : Nat) (i : Item) (o : Order)
    (h : ((s.stock i).res o).status = .none) : ((touch s touched t i).res o).status = .none := by
  unfold touch; split
  · exact expire_none _ _ _ h
  · exact h

/-- Setting an order's reservation adds what the new one holds and drops what the old one held. -/
theorem heldR_upd (r : Order → Res) (o : Order) (v : Res) :
    heldR (upd r o v) + contrib (r o) = heldR r + contrib v := by
  cases o <;> simp only [heldR, upd] <;> simp <;> omega

theorem safe_upd (s : State) (hs : Safe s) (i : Item) (a : Agg) (h : held a ≤ a.kitchen) :
    Safe { s with stock := upd s.stock i a } := by
  intro j; by_cases hj : j = i
  · subst hj; simpa [upd] using h
  · simpa [upd, hj] using hs j

/-! ## The obligation for every reachable state -/

theorem inv_init : Inv init := by
  refine ⟨fun i => ?_, rfl⟩
  simp [init, emptyAgg, held, heldR, contrib, noRes]

/-- A guarded placement admitted (reason ok) was never placed, and each basket item fits. -/
theorem place_basket_ok {s : State} {o : Order} {b m x t : Nat}
    (h : placeReason true s o b m x t = .ok) :
    placed s o = false ∧ ∀ i, demand i b m x > 0 →
      fails true (touch s (fun i => decide (demand i b m x > 0)) t i) (demand i b m x) t = .ok := by
  unfold placeReason at h
  simp only at h
  by_cases hp : placed s o = true
  · simp only [hp, ite_true] at h; cases h
  · simp only [hp, Bool.false_eq_true, ite_false] at h
    refine ⟨by simpa using hp, ?_⟩
    split at h
    · cases h
    · split at h
      · rename_i hall
        intro i hi
        simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_false_iff_not,
          Nat.not_lt, beq_iff_eq] at hall
        cases i
        · rcases hall.1 with h0 | h0
          · omega
          · exact h0
        · rcases hall.2 with h0 | h0
          · omega
          · exact h0
      · rename_i hall
        exfalso
        split at h
        · rename_i hbun
          simp only [Bool.and_eq_true, bne_iff_ne, ne_eq] at hbun
          exact hbun.2 h
        · rename_i hbun
          apply hall
          simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_false_iff_not,
            Nat.not_lt, beq_iff_eq]
          simp only [Bool.and_eq_true, bne_iff_ne, ne_eq, decide_eq_true_eq, not_and,
            Classical.not_not] at hbun
          refine ⟨?_, Or.inr h⟩
          by_cases hb0 : demand .bun b m x > 0
          · exact Or.inr (hbun hb0)
          · exact Or.inl (by omega)

theorem step_preserves {s : State} (act : Action) (hI : Inv s) : Inv (next true s act) := by
  obtain ⟨hs, hv⟩ := hI
  cases act with
  | receive i q t =>
    refine ⟨safe_upd s hs i _ ?_, hv⟩
    have := expire_safe (s.stock i) t (hs i)
    simp only [held] at this ⊢; omega
  | transfer i dir q t =>
    cases dir with
    | out =>
      simp only [next, ite_true]
      by_cases hq : q ≤ available (expire (s.stock i) t)
      · simp only [hq, ↓reduceIte]
        refine ⟨safe_upd s hs i _ ?_, hv⟩
        have h0 := expire_safe (s.stock i) t (hs i)
        simp only [available, held] at hq h0 ⊢; omega
      · simp only [hq, ↓reduceIte]; exact ⟨hs, hv⟩
    | inward =>
      simp only [next]
      by_cases hq : q ≤ (expire (s.stock i) t).store
      · simp only [hq, ↓reduceIte]
        refine ⟨safe_upd s hs i _ ?_, hv⟩
        have h0 := expire_safe (s.stock i) t (hs i)
        simp only [held] at h0 ⊢; omega
      · simp only [hq, ↓reduceIte]; exact ⟨hs, hv⟩
  | forge => exact ⟨hs, hv⟩
  | place o b m x t =>
    simp only [next]
    split
    · exact ⟨hs, hv⟩
    · split
      · rename_i _ hr
        obtain ⟨hp, hfits⟩ := place_basket_ok hr
        refine ⟨fun i => ?_, hv⟩
        simp only
        split
        · rename_i hb
          have hb' : demand i b m x > 0 := by simpa using hb
          have hf := hfits i hb'
          have hsafe := touch_safe s hs (fun i => decide (demand i b m x > 0)) t i
          have hnone := touch_none s (fun i => decide (demand i b m x > 0)) t i o (by
            simp only [placed, Bool.or_eq_false_iff, bne_eq_false_iff_eq] at hp
            cases i
            · exact hp.1
            · exact hp.2)
          have hu := heldR_upd (touch s (fun i => decide (demand i b m x > 0)) t i).res o
            ⟨demand i b m x, t + hold, .active⟩
          simp only [contrib, hnone, reduceCtorEq, ite_false, ite_true] at hu
          have hd : ¬ demand i b m x > available (touch s (fun i => decide (demand i b m x > 0)) t i) := by
            intro hd; unfold fails at hf
            by_cases hl : t + hold ≤ (touch s (fun i => decide (demand i b m x > 0)) t i).watermark
            · simp [hl] at hf
            · simp [hl, hd] at hf
          simp only [available, Nat.not_lt] at hd
          simp only [held] at hsafe hd ⊢
          omega
        · exact hs i
      · exact ⟨hs, hv⟩
  | prepare o t =>
    simp only [next]
    split
    · exact ⟨hs, hv⟩
    · split
      · rename_i _ hl
        have hlive : live s o t = true := by simpa using hl
        refine ⟨fun i => ?_, by simp [hv, hlive]⟩
        simp only
        split
        · rename_i hi
          have hact : ((touch s (s.holds o) t i).res o).status = .active := by
            simp only [live, Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq] at hlive
            cases i
            · rcases hlive.1 with h0 | h0
              · simp [h0] at hi
              · exact h0
            · rcases hlive.2 with h0 | h0
              · simp [h0] at hi
              · exact h0
          have hsafe := touch_safe s hs (s.holds o) t i
          have hu := heldR_upd (touch s (s.holds o) t i).res o
            { (touch s (s.holds o) t i).res o with remaining := 0, status := .committed }
          simp only [contrib, hact, ite_true, reduceCtorEq, ite_false] at hu
          simp only [held] at hsafe ⊢
          omega
        · exact hs i
      · exact ⟨hs, hv⟩
  | cancel o t =>
    simp only [next]
    split
    · exact ⟨hs, hv⟩
    · refine ⟨fun i => ?_, hv⟩
      simp only
      split
      · have hsafe := touch_safe s hs (s.holds o) t i
        split
        · rename_i hact
          have hu := heldR_upd (touch s (s.holds o) t i).res o
            { (touch s (s.holds o) t i).res o with status := .released }
          simp only [contrib, hact, ite_true, reduceCtorEq, ite_false] at hu
          simp only [held] at hsafe ⊢
          omega
        · exact hsafe
      · exact hs i

theorem reachable_inv {s : State} (h : Reachable true s) : Inv s := by
  induction h with
  | init => exact inv_init
  | step a _ _ ih => exact step_preserves a ih

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s :=
  reachable_inv h

/-! ## The rules, one step at a time -/

/-- A1: a guarded placement either changes no stock or holds every item its basket uses, each
at exactly its demand, until `t + hold`. -/
theorem place_all_or_none (s : State) (o : Order) (b m x t : Nat) :
    (next true s (.place o b m x t)).stock = s.stock ∨
    ∀ i, demand i b m x > 0 →
      ((next true s (.place o b m x t)).stock i).res o = ⟨demand i b m x, t + hold, .active⟩ := by
  simp only [next]
  split
  · exact Or.inl rfl
  · split
    · refine Or.inr fun i hi => ?_
      simp [hi, upd]
    · exact Or.inl rfl

/-- A2: an order that ever held stock holds nothing again. -/
theorem place_once (s : State) (o : Order) (b m x t : Nat) (h : placed s o = true) :
    (next true s (.place o b m x t)).stock = s.stock := by
  have hr : placeReason true s o b m x t = .retry := by simp [placeReason, h]
  simp only [next]
  split
  · rfl
  · have hne : ¬ placeReason true s o b m x t = .ok := by rw [hr]; decide
    simp only [hne, ↓reduceIte]

/-- C1: preparation of an order with a hold that is not live at `t` changes no stock. -/
theorem prepare_refuses_expired (s : State) (o : Order) (t : Nat) (h : live s o t = false) :
    (next true s (.prepare o t)).stock = s.stock := by
  simp only [next, h]
  split <;> simp

/-- D1: a device's reserve, commit or release changes nothing. -/
theorem device_inert (s : State) (i : Item) (op : DeviceOp) (o : Order) (t : Nat) :
    next true s (.forge i op o t) = s := rfl

namespace Instances

/-- Quint `obligationWitness` is violated: a bun received, a toast holding it, a burger refused
(no patty), and the toast's preparation refused once its hold expired. -/
theorem witness_reachable :
    ∃ s, Reachable true s ∧ s.shortRefused = true ∧ s.expiredRefused = true :=
  ⟨_, .step (.prepare .o1 3) (.step (.place .o2 1 0 0 1) (.step (.place .o1 0 0 1 1)
      (.step (.receive .bun 1 1) .init rfl) rfl) rfl) rfl, by decide⟩

/-- S: the control places a second toast on the bun the first one holds. -/
theorem control_overheld : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.place .o2 0 0 1 1) (.step (.place .o1 0 0 1 1)
      (.step (.receive .bun 1 1) .init rfl) rfl) rfl,
    fun h => absurd (h.1 .bun) (by decide)⟩

/-- C1: the control commits a hold that expired. -/
theorem control_expired_commit : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.prepare .o1 3) (.step (.place .o1 0 0 1 1) (.step (.receive .bun 1 1) .init rfl) rfl) rfl,
    fun h => absurd h.2 (by decide)⟩

end Instances

end BizKitRestaurantCoreStock

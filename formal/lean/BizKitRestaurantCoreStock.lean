import Init

/-!
# restaurant_core.stock: the Lean twin of formal/quint/obligations/restaurant_core_stock.qnt

The same stock items, dishes, recipes, orders, actions, guards and updates,
and the same obligation: for every stock item and location the active holds
never exceed what is on hand (S), and no preparation commits a hold that is
not live (C1). `sell_sound` adds V1, which Quint leaves out of its state to
keep Apalache's depth-4 check fast: what `sellable/5` says of a dish is what
a fresh order of it gets, in every state. Each item is an InventoryCore aggregate, in the vocabulary of
`BizKitInventoryLocations`: on hand at two locations (the kitchen and the
store), a version, an expiry watermark, and one reservation per order with
its remaining quantity, expiry, status and location. A placement reserves its
whole basket at the one location its recipes share, or nothing (A1); an
order id placed before places nothing again (A2); a recipe change leaves
holds as they were placed (R1); preparation commits each hold whole (C1),
cancelling releases the holds still active (C2), every event first expires
the touched items' holds due at its timestamp (E1), and a device only
receives or transfers unheld stock, and its stale or duplicate command
changes nothing (D1).

Lean generalises where it is free: quantities, line counts, timestamps and
the clock skew are any natural numbers, where Quint picks them from small
ranges. `reachable_obligation` proves the obligation for every reachable
state of the guarded system, for histories of any length, through the
invariant `Inv`; `sell_sound` proves V1 for every state. `place_all_or_none`,
`place_once`, `prepare_refuses_expired`, `device_inert`, `recipe_keeps_holds`
state the rules for any single step. The clock fence
(`CoopSubstrate.RestaurantStock.live_check/3`) is `Fenced`: with it,
`fenced_commit_refused` and `fenced_expiry_not_early` bound in the
appender's clock when a hold can be committed and when it can be expired.
`Instances` proves the Quint witness reachable and the unguarded control
broken two ways: stock held twice, and an expired hold committed.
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

inductive Loc | kitchen | store
  deriving DecidableEq, Repr

inductive Dir | out | inward
  deriving DecidableEq, Repr

inductive DeviceOp | reserve | commit | release
  deriving DecidableEq, Repr

inductive Kind | stale | duplicate
  deriving DecidableEq, Repr

inductive Dish | burger | melt | toast
  deriving DecidableEq, Repr

/-- The toast's recipe: a bun at the kitchen, a bun at the store, a bun in grams, none. -/
inductive Variant | bun | store | grams | none
  deriving DecidableEq, Repr

structure Res where
  remaining : Nat
  expires : Nat
  status : Status
  loc : Loc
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
  orders : Order → Bool
  toast : Variant
  violated : Bool
  shortRefused : Bool
  expiredRefused : Bool

/-- Quint `Hold`: a hold expires this long after placement. -/
def hold : Nat := 2

/-- Quint `Unlimited`: `sellable/5` of a dish without a recipe. -/
def unlimited : Int := -1

def noRes : Res := ⟨0, 0, .none, .kitchen⟩
def emptyAgg : Agg := ⟨0, 0, 0, 0, fun _ => noRes⟩

def upd {α : Type} {β : Type} [DecidableEq α] (f : α → β) (k : α) (v : β) : α → β :=
  fun k' => if k' = k then v else f k'

def onHand (a : Agg) : Loc → Nat
  | .kitchen => a.kitchen
  | .store => a.store

/-- `q` more on hand at `l`. -/
def addAt (a : Agg) (l : Loc) (q : Nat) : Agg :=
  match l with
  | .kitchen => { a with kitchen := a.kitchen + q }
  | .store => { a with store := a.store + q }

/-- `q` fewer on hand at `l`. -/
def subAt (a : Agg) (l : Loc) (q : Nat) : Agg :=
  match l with
  | .kitchen => { a with kitchen := a.kitchen - q }
  | .store => { a with store := a.store - q }

/-- The aggregate at a new version. -/
def bump (a : Agg) (v : Nat) : Agg := { a with version := v }

/-- The aggregate at a new version with new reservations. -/
def bumpRes (a : Agg) (v : Nat) (r : Order → Res) : Agg := { a with version := v, res := r }

/-- What an order's reservation holds at `l`: its remaining quantity while active there. -/
def contrib (l : Loc) (r : Res) : Nat := if r.status = .active ∧ r.loc = l then r.remaining else 0

def heldR (r : Order → Res) (l : Loc) : Nat := contrib l (r .o1) + contrib l (r .o2) + contrib l (r .o3)

/-- Active held at `l` (`BizKitInventoryLocations.held`, summed over orders). -/
def held (a : Agg) (l : Loc) : Nat := heldR a.res l

def available (a : Agg) (l : Loc) : Nat := onHand a l - held a l

/-- E1: a reservation due at `t`. -/
def dueRes (r : Res) (t : Nat) : Bool := r.status == .active && decide (r.expires ≤ t)

def expRes (r : Res) (t : Nat) : Res := if dueRes r t then { r with status := .expired } else r

/-- E1: expire the holds due at `t`, recorded (a version) only when one is due. -/
def due (a : Agg) (t : Nat) : Bool :=
  decide (t > a.watermark) && (dueRes (a.res .o1) t || dueRes (a.res .o2) t || dueRes (a.res .o3) t)

def expire (a : Agg) (t : Nat) : Agg :=
  if due a t then { a with version := a.version + 1, watermark := t, res := fun o => expRes (a.res o) t }
  else a

/-! ## Recipes and baskets -/

/-- What one unit of a dish uses of a stock item, with the toast's recipe `v`. -/
def uses : Dish → Variant → Item → Nat
  | .burger, _, _ => 1
  | .melt, _, .patty => 2
  | .melt, _, .bun => 0
  | .toast, .none, _ => 0
  | .toast, _, .bun => 1
  | .toast, _, .patty => 0

def tracked : Dish → Variant → Bool
  | .toast, .none => false
  | _, _ => true

def whereAt : Dish → Variant → Loc
  | .toast, .store => .store
  | _, _ => .kitchen

/-- The toast's recipe `grams` counts its bun in grams; the bun aggregate counts each. -/
def grams : Dish → Variant → Bool
  | .toast, .grams => true
  | _, _ => false

def qty : Dish → Nat → Nat → Nat → Nat
  | .burger, b, _, _ => b
  | .melt, _, m, _ => m
  | .toast, _, _, x => x

/-- A1: what a basket of `b` burgers, `m` melts and `x` toasts uses of item `i`. -/
def demand (i : Item) (v : Variant) (b m x : Nat) : Nat :=
  b * uses .burger v i + m * uses .melt v i + x * uses .toast v i

/-- A line of dish `d` that holds stock. -/
def line (v : Variant) (b m x : Nat) (d : Dish) : Bool := decide (qty d b m x > 0) && tracked d v

/-- Where the basket's recipes are: the store when a toast line is there. -/
def locOf (v : Variant) (b m x : Nat) : Loc :=
  if line v b m x .toast && whereAt .toast v == .store then .store else .kitchen

inductive Reason | ok | retry | exists | mixed | unit | late | short
  deriving DecidableEq, Repr

/-- Why item `i` of the basket refuses, after expiry: its unit, late, short. The
control reads on hand, ignoring other orders' holds. -/
def fails (guarded : Bool) (st : Item → Agg) (v : Variant) (b m x t : Nat) (i : Item) : Reason :=
  let a := expire (st i) t
  if i = .bun ∧ x > 0 ∧ grams .toast v = true then .unit
  else if t + hold ≤ a.watermark then .late
  else if demand i v b m x >
      (if guarded then available a (locOf v b m x) else onHand a (locOf v b m x)) then .short
  else .ok

/-- Why a fresh order's basket refuses (`ok` when admitted), in the code's order. -/
def basketReason (guarded : Bool) (st : Item → Agg) (v : Variant) (b m x t : Nat) : Reason :=
  let basket := fun i => decide (demand i v b m x > 0)
  if !(line v b m x .burger || line v b m x .melt || line v b m x .toast) then .ok
  else if line v b m x .toast && whereAt .toast v == .store &&
      (line v b m x .burger || line v b m x .melt) then .mixed
  else if grams .toast v && decide (b > 0) && decide (x > 0) then .unit
  else if (basket .bun && (st .bun).version == 0) || (basket .patty && (st .patty).version == 0) then .short
  else if basket .bun && fails guarded st v b m x t .bun != .ok then fails guarded st v b m x t .bun
  else if basket .patty then fails guarded st v b m x t .patty
  else .ok

/-- V1: whole units of dish `d` that item `i` still allows at `t`. -/
def count (st : Item → Agg) (v : Variant) (d : Dish) (t : Nat) (i : Item) : Nat :=
  if (st i).version = 0 ∨ grams d v = true then 0
  else available (expire (st i) t) (whereAt d v) / uses d v i

/-- V1: what `sellable/5` says of dish `d` at `t`. -/
def sellOf (st : Item → Agg) (v : Variant) (d : Dish) (t : Nat) : Int :=
  if !tracked d v then unlimited
  else if uses d v .bun > 0 ∧ uses d v .patty > 0 then Int.ofNat (min (count st v d t .bun) (count st v d t .patty))
  else if uses d v .bun > 0 then Int.ofNat (count st v d t .bun)
  else Int.ofNat (count st v d t .patty)

def init : State :=
  { stock := fun _ => emptyAgg, holds := fun _ _ => false, orders := fun _ => false,
    toast := .bun,
    violated := false, shortRefused := false, expiredRefused := false }

inductive Action
  | receive (i : Item) (q t : Nat)
  | transfer (i : Item) (dir : Dir) (q t : Nat)
  | forge (i : Item) (op : DeviceOp) (o : Order) (t : Nat)
  | resend (i : Item) (k : Kind) (t : Nat)
  | recipe (v : Variant) (t : Nat)
  | place (o : Order) (b m x t : Nat)
  | prepare (o : Order) (t : Nat)
  | cancel (o : Order) (t : Nat)

/-- Quint: a duplicate needs a command the aggregate admitted (a version); every
other action is always enabled, and a refused one changes no stock. -/
def enabled (s : State) : Action → Bool
  | .resend i k _ => k == .stale || decide ((s.stock i).version > 0)
  | _ => true

/-- The order ever held stock. -/
def placed (s : State) (o : Order) : Bool :=
  ((s.stock .bun).res o).status != .none || ((s.stock .patty).res o).status != .none

/-- A2 then A1: Admission's `order_exists`, then the basket. -/
def placeReason (guarded : Bool) (s : State) (o : Order) (b m x t : Nat) : Reason :=
  if s.orders o then (if placed s o then .retry else .exists)
  else basketReason guarded s.stock s.toast b m x t

/-- The aggregate of `i` after expiring at `t` when `touched`. -/
def touch (s : State) (touched : Item → Bool) (t : Nat) (i : Item) : Agg :=
  if touched i then expire (s.stock i) t else s.stock i

/-- C1: every item of the hold is still active once expired at `t`. -/
def live (s : State) (o : Order) (t : Nat) : Bool :=
  let a := touch s (s.holds o) t
  (!s.holds o .bun || ((a .bun).res o).status == .active) &&
    (!s.holds o .patty || ((a .patty).res o).status == .active)

/-- One step without the read: what the stock, holds and recipes become. -/
def core (guarded : Bool) (s : State) : Action → State
  | .receive i q _t =>
    let a := expire (s.stock i) _t
    { s with stock := upd s.stock i (bump (addAt a .kitchen q) (a.version + 1)) }
  | .transfer i dir q t =>
    let a := expire (s.stock i) t
    let src := match dir with | .out => Loc.kitchen | .inward => Loc.store
    let dst := match dir with | .out => Loc.store | .inward => Loc.kitchen
    if q ≤ (if guarded then available a src else onHand a src) then
      { s with stock := upd s.stock i (bump (addAt (subAt a src q) dst q) (a.version + 1)) }
    else s
  | .forge _ _ _ _ => s
  | .resend _ _ _ => s
  | .recipe v _ => { s with toast := v }
  | .place o b m x t =>
    let v := s.toast
    let basket := fun i => decide (demand i v b m x > 0)
    let reason := placeReason guarded s o b m x t
    if reason = .ok then
      { s with
        stock := fun i =>
          let a := expire (s.stock i) t
          if basket i then
            bumpRes a (a.version + 1) (upd a.res o ⟨demand i v b m x, t + hold, .active, locOf v b m x⟩)
          else s.stock i,
        holds := upd s.holds o basket,
        orders := upd s.orders o true }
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
            bumpRes (subAt a r.loc r.remaining) (a.version + 1)
              (upd a.res o { r with remaining := 0, status := .committed })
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
            (if r.status = .active then bumpRes a (a.version + 1) (upd a.res o { r with status := .released })
             else a)
          else s.stock i,
        holds := upd s.holds o (fun _ => false) }

def next (guarded : Bool) (s : State) (act : Action) : State := core guarded s act

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- S: no stock item holds more than it has, at either location. -/
def Safe (s : State) : Prop := ∀ i l, held (s.stock i) l ≤ onHand (s.stock i) l

/-- The basket of `n` of dish `d` alone. -/
def single (d : Dish) (n : Nat) : Nat × Nat × Nat :=
  match d with
  | .burger => (n, 0, 0)
  | .melt => (0, n, 0)
  | .toast => (0, 0, n)

/-- V1: for a time not behind any applied expiry, if `sellable/5` says `n` or more (or
unlimited), a fresh order of `n` of the dish alone is admitted, and if it says 0 one is
refused, short or in another unit. -/
def SellSound (s : State) : Prop :=
  ∀ d t n, 0 < n → (∀ i, (s.stock i).watermark < t + hold) →
    let r := basketReason true s.stock s.toast (single d n).1 (single d n).2.1 (single d n).2.2 t
    ((sellOf s.stock s.toast d t = unlimited ∨ (n : Int) ≤ sellOf s.stock s.toast d t) → r = .ok) ∧
    (sellOf s.stock s.toast d t = 0 → r = .short ∨ r = .unit)

/-- Quint `obligation`: S, and no step broke C1. -/
def Obligation (s : State) : Prop := Safe s ∧ s.violated = false

/-- An active hold expires after its aggregate's watermark. -/
def AggFresh (a : Agg) : Prop := ∀ o, (a.res o).status = .active → a.watermark < (a.res o).expires

def Inv (s : State) : Prop :=
  Safe s ∧ s.violated = false ∧ (∀ o, placed s o = true → s.orders o = true) ∧ ∀ i, AggFresh (s.stock i)

/-! ## Accounting lemmas -/

theorem contrib_expRes_le (l : Loc) (r : Res) (t : Nat) : contrib l (expRes r t) ≤ contrib l r := by
  unfold expRes; split <;> simp [contrib]

theorem held_expire_le (a : Agg) (t : Nat) (l : Loc) : held (expire a t) l ≤ held a l := by
  unfold expire; split
  · have h1 := contrib_expRes_le l (a.res .o1) t
    have h2 := contrib_expRes_le l (a.res .o2) t
    have h3 := contrib_expRes_le l (a.res .o3) t
    simp only [held, heldR]; omega
  · exact Nat.le_refl _

theorem expire_onHand (a : Agg) (t : Nat) (l : Loc) : onHand (expire a t) l = onHand a l := by
  unfold expire; split <;> cases l <;> rfl

theorem expire_none (a : Agg) (t : Nat) (o : Order) (h : (a.res o).status = .none) :
    ((expire a t).res o).status = .none := by
  unfold expire; split
  · simp [expRes, dueRes, h]
  · exact h

theorem expire_safe (a : Agg) (t : Nat) (h : ∀ l, held a l ≤ onHand a l) (l : Loc) :
    held (expire a t) l ≤ onHand (expire a t) l := by
  have := held_expire_le a t l; rw [expire_onHand]; have := h l; omega

theorem expire_fresh (a : Agg) (t : Nat) (h : AggFresh a) : AggFresh (expire a t) := by
  intro o ho
  unfold expire at ho ⊢
  split
  · rename_i hd
    simp only [hd, ite_true] at ho
    simp only [expRes] at ho ⊢
    by_cases hdr : dueRes (a.res o) t = true
    · simp [hdr] at ho
    · simp only [hdr, Bool.false_eq_true, ite_false] at ho ⊢
      simp only [dueRes, ho, beq_self_eq_true, Bool.true_and, decide_eq_true_eq] at hdr
      omega
  · rename_i hd; simp only [hd, Bool.false_eq_true, ite_false] at ho; exact h o ho

theorem expire_watermark (a : Agg) (t : Nat) :
    (expire a t).watermark = a.watermark ∨ (expire a t).watermark = t := by
  unfold expire; split
  · exact Or.inr rfl
  · exact Or.inl rfl

theorem touch_safe (s : State) (hs : Safe s) (touched : Item → Bool) (t : Nat) (i : Item) (l : Loc) :
    held (touch s touched t i) l ≤ onHand (touch s touched t i) l := by
  unfold touch; split
  · exact expire_safe _ _ (hs i) l
  · exact hs i l

theorem touch_none (s : State) (touched : Item → Bool) (t : Nat) (i : Item) (o : Order)
    (h : ((s.stock i).res o).status = .none) : ((touch s touched t i).res o).status = .none := by
  unfold touch; split
  · exact expire_none _ _ _ h
  · exact h

theorem touch_fresh (s : State) (hf : ∀ i, AggFresh (s.stock i)) (touched : Item → Bool) (t : Nat)
    (i : Item) : AggFresh (touch s touched t i) := by
  unfold touch; split
  · exact expire_fresh _ _ (hf i)
  · exact hf i

/-- Setting an order's reservation adds what the new one holds and drops what the old one held. -/
theorem heldR_upd (r : Order → Res) (o : Order) (v : Res) (l : Loc) :
    heldR (upd r o v) l + contrib l (r o) = heldR r l + contrib l v := by
  cases o <;> simp only [heldR, upd] <;> simp <;> omega

theorem onHand_addAt (a : Agg) (l l' : Loc) (q : Nat) :
    onHand (addAt a l q) l' = onHand a l' + (if l' = l then q else 0) := by
  cases l <;> cases l' <;> simp [addAt, onHand]

theorem onHand_subAt (a : Agg) (l l' : Loc) (q : Nat) :
    onHand (subAt a l q) l' = (if l' = l then onHand a l' - q else onHand a l') := by
  cases l <;> cases l' <;> simp [subAt, onHand]

theorem held_addAt (a : Agg) (l l' : Loc) (q : Nat) : held (addAt a l q) l' = held a l' := by
  cases l <;> rfl

theorem held_subAt (a : Agg) (l l' : Loc) (q : Nat) : held (subAt a l q) l' = held a l' := by
  cases l <;> rfl

theorem res_addAt (a : Agg) (l : Loc) (q : Nat) : (addAt a l q).res = a.res := by cases l <;> rfl
theorem res_subAt (a : Agg) (l : Loc) (q : Nat) : (subAt a l q).res = a.res := by cases l <;> rfl
theorem watermark_addAt (a : Agg) (l : Loc) (q : Nat) : (addAt a l q).watermark = a.watermark := by
  cases l <;> rfl
theorem watermark_subAt (a : Agg) (l : Loc) (q : Nat) : (subAt a l q).watermark = a.watermark := by
  cases l <;> rfl

theorem safe_upd (s : State) (hs : Safe s) (i : Item) (a : Agg) (h : ∀ l, held a l ≤ onHand a l) :
    Safe { s with stock := upd s.stock i a } := by
  intro j l; by_cases hj : j = i
  · subst hj; simpa [upd] using h l
  · simpa [upd, hj] using hs j l

theorem fresh_upd (s : State) (hf : ∀ i, AggFresh (s.stock i)) (i : Item) (a : Agg) (h : AggFresh a) :
    ∀ j, AggFresh ((upd s.stock i a) j) := by
  intro j; by_cases hj : j = i
  · subst hj; simpa [upd] using h
  · simpa [upd, hj] using hf j

/-! ## Reservation status and order bookkeeping -/
theorem none_iff_expire (a : Agg) (t : Nat) (o : Order) :
    ((expire a t).res o).status = .none ↔ (a.res o).status = .none := by
  unfold expire; split
  · simp only [expRes]; split
    · rename_i h; simp only [dueRes, Bool.and_eq_true, beq_iff_eq] at h; simp [h.1]
    · exact Iff.rfl
  · exact Iff.rfl

theorem none_iff_touch (s : State) (touched : Item → Bool) (t : Nat) (i : Item) (o : Order) :
    ((touch s touched t i).res o).status = .none ↔ ((s.stock i).res o).status = .none := by
  unfold touch; split
  · exact none_iff_expire _ _ _
  · exact Iff.rfl

theorem contrib_le_held (a : Agg) (o : Order) (l : Loc) : contrib l (a.res o) ≤ held a l := by
  simp only [held, heldR]; cases o <;> omega

theorem placed_eq {s s' : State} {o : Order}
    (h : ∀ i, ((s'.stock i).res o).status = .none ↔ ((s.stock i).res o).status = .none) :
    placed s' o = placed s o := by
  have e : ∀ i, (((s'.stock i).res o).status == .none) = (((s.stock i).res o).status == .none) := by
    intro i; rw [Bool.eq_iff_iff]; simp only [beq_iff_eq]; exact h i
  simp only [placed, bne, e]

@[simp] theorem onHand_bump (a : Agg) (v : Nat) (l : Loc) : onHand (bump a v) l = onHand a l := by
  cases l <;> rfl
@[simp] theorem held_bump (a : Agg) (v : Nat) (l : Loc) : held (bump a v) l = held a l := rfl
@[simp] theorem res_bump (a : Agg) (v : Nat) : (bump a v).res = a.res := rfl
@[simp] theorem watermark_bump (a : Agg) (v : Nat) : (bump a v).watermark = a.watermark := rfl
@[simp] theorem onHand_bumpRes (a : Agg) (v : Nat) (r : Order → Res) (l : Loc) :
    onHand (bumpRes a v r) l = onHand a l := by cases l <;> rfl
@[simp] theorem held_bumpRes (a : Agg) (v : Nat) (r : Order → Res) (l : Loc) :
    held (bumpRes a v r) l = heldR r l := rfl
@[simp] theorem res_bumpRes (a : Agg) (v : Nat) (r : Order → Res) : (bumpRes a v r).res = r := rfl
@[simp] theorem watermark_bumpRes (a : Agg) (v : Nat) (r : Order → Res) :
    (bumpRes a v r).watermark = a.watermark := rfl

theorem stock_upd_none {s : State} {i : Item} {a : Agg}
    (h : ∀ o, ((a.res o).status = .none ↔ ((s.stock i).res o).status = .none)) :
    ∀ j o, (((upd s.stock i a) j).res o).status = .none ↔ ((s.stock j).res o).status = .none := by
  intro j o; by_cases hj : j = i
  · subst hj; simp only [upd, ite_true]; exact h o
  · simp [upd, hj]

theorem inv_receive {s : State} (hI : Inv s) (i : Item) (q t : Nat) :
    Inv (core true s (.receive i q t)) := by
  obtain ⟨hs, hv, hpo, hf⟩ := hI
  refine ⟨?_, hv, fun o ho => ?_, ?_⟩
  · apply safe_upd s hs i
    intro l
    have h0 := expire_safe (s.stock i) t (hs i) l
    simp only [held_bump, onHand_bump, onHand_addAt, held_addAt]
    split <;> omega
  · apply hpo o; rw [← ho]; symm; apply placed_eq; intro j; apply stock_upd_none (o := o) (i := i) _ j
    intro o; simp only [res_bump, res_addAt]; exact none_iff_expire _ _ _
  · apply fresh_upd s hf i
    intro o ho
    simp only [res_bump, watermark_bump, res_addAt, watermark_addAt] at ho ⊢
    exact expire_fresh _ _ (hf i) o ho

theorem inv_transfer {s : State} (hI : Inv s) (i : Item) (dir : Dir) (q t : Nat) :
    Inv (core true s (.transfer i dir q t)) := by
  obtain ⟨hs, hv, hpo, hf⟩ := hI
  have h0 := expire_safe (s.stock i) t (hs i)
  cases dir <;> simp only [core, ite_true] <;> split
  all_goals first
    | exact ⟨hs, hv, hpo, hf⟩
    | rename_i hq
      refine ⟨?_, hv, fun o ho => ?_, ?_⟩
      · apply safe_upd s hs i
        intro l
        have hk := h0 .kitchen; have hst := h0 .store
        simp only [available] at hq
        cases l <;> simp [onHand_addAt, held_addAt, onHand_subAt, held_subAt] at hk hst ⊢ <;> omega
      · apply hpo o; rw [← ho]; symm; apply placed_eq; intro j; apply stock_upd_none (o := o) (i := i) _ j
        intro o; simp only [res_bump, res_addAt, res_subAt]; exact none_iff_expire _ _ _
      · apply fresh_upd s hf i
        intro o ho
        simp only [res_bump, watermark_bump, res_addAt, watermark_addAt, res_subAt, watermark_subAt] at ho ⊢
        exact expire_fresh _ _ (hf i) o ho

theorem demand_line {i : Item} {v : Variant} {b m x : Nat} (h : demand i v b m x > 0) :
    (line v b m x .burger || line v b m x .melt || line v b m x .toast) = true := by
  cases i <;> cases v <;> simp [demand, uses, line, qty, tracked] at h ⊢ <;> omega

theorem basket_ok {st : Item → Agg} {v : Variant} {b m x t : Nat}
    (h : basketReason true st v b m x t = .ok) (i : Item) (hi : demand i v b m x > 0) :
    fails true st v b m x t i = .ok := by
  have hl := demand_line hi
  unfold basketReason at h
  simp only [hl, Bool.not_true, Bool.false_eq_true, ite_false] at h
  split at h
  · cases h
  · split at h
    · cases h
    · split at h
      · cases h
      · split at h
        · rename_i hbun
          simp only [Bool.and_eq_true, bne_iff_ne, ne_eq] at hbun
          exact absurd h hbun.2
        · rename_i hbun
          cases i
          · simp only [Bool.and_eq_true, bne_iff_ne, ne_eq, decide_eq_true_eq, not_and,
              Classical.not_not] at hbun
            exact hbun hi
          · split at h
            · exact h
            · rename_i hpat; simp only [decide_eq_true_eq] at hpat; exact absurd hi hpat

theorem fails_ok_fit {st : Item → Agg} {v : Variant} {b m x t : Nat} {i : Item}
    (h : fails true st v b m x t i = .ok) :
    demand i v b m x ≤ available (expire (st i) t) (locOf v b m x) ∧
      (expire (st i) t).watermark < t + hold := by
  unfold fails at h
  simp only [ite_true] at h
  split at h
  · cases h
  · split at h
    · cases h
    · split at h
      · cases h
      · rename_i _ hl hs
        exact ⟨by omega, by omega⟩

theorem place_basket_ok {s : State} {o : Order} {b m x t : Nat}
    (h : placeReason true s o b m x t = .ok) :
    s.orders o = false ∧ ∀ i, demand i s.toast b m x > 0 →
      fails true s.stock s.toast b m x t i = .ok := by
  unfold placeReason at h
  cases ho : s.orders o
  · simp only [ho, Bool.false_eq_true, ite_false] at h
    exact ⟨rfl, basket_ok h⟩
  · simp only [ho, ite_true] at h; split at h <;> cases h

theorem inv_place {s : State} (hI : Inv s) (o : Order) (b m x t : Nat) :
    Inv (core true s (.place o b m x t)) := by
  obtain ⟨hs, hv, hpo, hf⟩ := hI
  simp only [core]
  split
  · rename_i hr
    obtain ⟨hfresh, hfits⟩ := place_basket_ok hr
    have hnone : ∀ i, ((s.stock i).res o).status = .none := by
      have hp : placed s o = false := by
        cases hp : placed s o
        · rfl
        · have := hpo o hp; rw [hfresh] at this; cases this
      simp only [placed, Bool.or_eq_false_iff, bne_eq_false_iff_eq] at hp
      intro i; cases i
      · exact hp.1
      · exact hp.2
    refine ⟨fun i l => ?_, hv, fun o' ho' => ?_, fun i o' ho' => ?_⟩
    · simp only
      split
      · rename_i hb
        have hb' : demand i s.toast b m x > 0 := by simpa using hb
        obtain ⟨hfit, _⟩ := fails_ok_fit (hfits i hb')
        have hsafe := expire_safe (s.stock i) t (hs i)
        have hn := expire_none (s.stock i) t o (hnone i)
        have hu := heldR_upd (expire (s.stock i) t).res o
          ⟨demand i s.toast b m x, t + hold, .active, locOf s.toast b m x⟩ l
        have hsl := hsafe l
        have hsf := hsafe (locOf s.toast b m x)
        simp only [contrib, hn, reduceCtorEq, false_and, ite_false, true_and, Nat.add_zero] at hu
        simp only [held_bumpRes, onHand_bumpRes]
        simp only [available, held] at hfit hsf hsl
        split at hu
        · rename_i hl; subst hl; omega
        · omega
      · exact hs i l
    · by_cases heq : o' = o
      · subst heq; simp [upd]
      · simp only [upd, heq, ite_false]
        apply hpo o'
        rw [← ho']; symm; apply placed_eq
        intro j
        simp only
        split
        · simp only [res_bumpRes, upd, heq, ite_false]
          exact none_iff_expire _ _ _
        · exact Iff.rfl
    · simp only at ho' ⊢
      split at ho'
      · rename_i hb
        have hb' : demand i s.toast b m x > 0 := by simpa using hb
        obtain ⟨_, hwm⟩ := fails_ok_fit (hfits i hb')
        simp only [hb, ite_true, res_bumpRes, watermark_bumpRes] at ho' ⊢
        by_cases heq : o' = o
        · subst heq; simp [upd]; exact hwm
        · simp only [upd, heq, ite_false] at ho' ⊢
          exact expire_fresh _ _ (hf i) o' ho'
      · rename_i hb
        simp only [hb, Bool.false_eq_true, ite_false] at ho' ⊢
        exact hf i o' ho'
  · exact ⟨hs, hv, hpo, hf⟩

theorem touch_res_active {s : State} {o : Order} {t : Nat} {i : Item} (hl : live s o t = true)
    (hi : s.holds o i = true) : ((touch s (s.holds o) t i).res o).status = .active := by
  simp only [live, Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq] at hl
  cases i
  · rcases hl.1 with h0 | h0
    · simp [h0] at hi
    · exact h0
  · rcases hl.2 with h0 | h0
    · simp [h0] at hi
    · exact h0

theorem onHand_subAt_le (a : Agg) (l l' : Loc) (q : Nat) :
    onHand (subAt a l q) l' + (if l' = l then q else 0) ≥ onHand a l' ∨ onHand a l' < q := by
  cases l <;> cases l' <;> simp [subAt, onHand] <;> omega

theorem inv_prepare {s : State} (hI : Inv s) (o : Order) (t : Nat) :
    Inv (core true s (.prepare o t)) := by
  obtain ⟨hs, hv, hpo, hf⟩ := hI
  simp only [core]
  split
  · exact ⟨hs, hv, hpo, hf⟩
  · split
    · rename_i _ hl
      have hlive : live s o t = true := by simpa using hl
      refine ⟨fun i l => ?_, by simp [hv, hlive], fun o' ho' => ?_, fun i o' ho' => ?_⟩
      · simp only
        split
        · rename_i hi
          have hact := touch_res_active hlive hi
          have hsafe := touch_safe s hs (s.holds o) t i
          generalize touch s (s.holds o) t i = a at hact hsafe
          have hu := heldR_upd a.res o { a.res o with remaining := 0, status := .committed } l
          have hc := contrib_le_held a o l
          simp only [contrib, hact, true_and, reduceCtorEq, false_and, ite_false, Nat.add_zero] at hu hc
          simp only [onHand_subAt, held, onHand_bumpRes, res_bumpRes]
          have hsl := hsafe l
          simp only [held] at hsl hc
          by_cases hloc : (a.res o).loc = l
          · subst hloc
            simp only [ite_true] at hu hc ⊢; omega
          · have hloc' : ¬ l = (a.res o).loc := fun h => hloc h.symm
            simp only [hloc, hloc', ite_false] at hu hc ⊢; omega
        · exact hs i l
      · apply hpo o'
        rw [← ho']; symm; apply placed_eq
        intro j
        simp only
        split
        · rename_i hj
          simp only [res_bumpRes, upd]
          split
          · rename_i heq; subst heq
            have hact := touch_res_active hlive hj
            simp only [reduceCtorEq, false_iff]
            intro hn
            have := (none_iff_touch s (s.holds o') t j o').mpr hn
            rw [this] at hact; cases hact
          · exact none_iff_touch _ _ _ _ _
        · exact Iff.rfl
      · simp only at ho' ⊢
        split at ho'
        · rename_i hj
          simp only [hj, ite_true, res_bumpRes, watermark_bumpRes, watermark_subAt, upd] at ho' ⊢
          split at ho'
          · simp at ho'
          · rename_i hne; simp only [hne, ite_false]; exact touch_fresh s hf _ t i o' ho'
        · rename_i hj
          simp only [hj, Bool.false_eq_true, ite_false] at ho' ⊢
          exact hf i o' ho'
    · exact ⟨hs, hv, hpo, hf⟩

theorem inv_cancel {s : State} (hI : Inv s) (o : Order) (t : Nat) :
    Inv (core true s (.cancel o t)) := by
  obtain ⟨hs, hv, hpo, hf⟩ := hI
  simp only [core]
  split
  · exact ⟨hs, hv, hpo, hf⟩
  · refine ⟨fun i l => ?_, hv, fun o' ho' => ?_, fun i o' ho' => ?_⟩
    · simp only
      split
      · have hsafe := touch_safe s hs (s.holds o) t i
        split
        · rename_i hact
          generalize touch s (s.holds o) t i = a at hact hsafe
          have hu := heldR_upd a.res o { a.res o with status := .released } l
          simp only [contrib, hact, true_and, reduceCtorEq, false_and, ite_false, Nat.add_zero] at hu
          simp only [held_bumpRes, onHand_bumpRes]
          have hsl := hsafe l
          simp only [held] at hsl
          split at hu <;> omega
        · exact hsafe l
      · exact hs i l
    · apply hpo o'
      rw [← ho']; symm; apply placed_eq
      intro j
      simp only
      split
      · split
        · rename_i hact
          simp only [res_bumpRes, upd]
          split
          · rename_i heq; subst heq
            simp only [reduceCtorEq, false_iff]
            intro hn
            have := (none_iff_touch s (s.holds o') t j o').mpr hn
            rw [this] at hact; cases hact
          · exact none_iff_touch _ _ _ _ _
        · exact none_iff_touch _ _ _ _ _
      · exact Iff.rfl
    · simp only at ho' ⊢
      split at ho'
      · rename_i hj
        simp only [hj, ite_true] at ho' ⊢
        split at ho'
        · rename_i hact
          simp only [hact, ite_true, res_bumpRes, watermark_bumpRes, upd] at ho' ⊢
          split at ho'
          · simp at ho'
          · rename_i hne; simp only [hne, ite_false]; exact touch_fresh s hf _ t i o' ho'
        · rename_i hact
          simp only [hact, ite_false] at ho' ⊢
          exact touch_fresh s hf _ t i o' ho'
      · rename_i hj
        simp only [hj, Bool.false_eq_true, ite_false] at ho' ⊢
        exact hf i o' ho'

/-! ## V1 for every state -/

theorem not_late (a : Agg) (t : Nat) (h : a.watermark < t + hold) : ¬ t + hold ≤ (expire a t).watermark := by
  rcases expire_watermark a t with hw | hw <;> rw [hw] <;> simp only [hold] at * <;> omega

theorem fails_eq (st : Item → Agg) (v : Variant) (b m x t : Nat) (i : Item)
    (h : (st i).watermark < t + hold) :
    fails true st v b m x t i =
      if i = .bun ∧ x > 0 ∧ grams .toast v = true then .unit
      else if demand i v b m x > available (expire (st i) t) (locOf v b m x) then .short else .ok := by
  have := not_late (st i) t h
  simp only [fails, this, ite_false, ite_true]

/-- V1: `sellable/5` is sound for a fresh order, in every state. -/
theorem sell_sound (s : State) : SellSound s := by
  intro d t n hn hw
  cases d <;> cases hv : s.toast <;>
    simp only [basketReason, fails_eq _ _ _ _ _ _ _ (hw _), single, sellOf, count, line, qty, tracked, uses,
      whereAt, grams, demand, locOf, unlimited] <;> simp <;>
    generalize available (expire (s.stock Item.bun) t) Loc.kitchen = ab <;>
    generalize available (expire (s.stock Item.patty) t) Loc.kitchen = ap <;>
    generalize (s.stock Item.bun).version = vb <;>
    generalize (s.stock Item.patty).version = vp <;>
    by_cases h1 : vb = 0 <;> by_cases h2 : vp = 0 <;> by_cases h3 : ab < n <;> by_cases h4 : ap < n <;>
    by_cases h5 : ap < n * 2 <;> by_cases h6 : available (expire (s.stock Item.bun) t) Loc.store < n <;>
    simp [h1, h2, h3, h4, h5, h6, hn, Nat.le_min, Nat.pos_iff_ne_zero.mp hn] <;> omega

/-! ## The obligation for every reachable state -/

theorem inv_init : Inv init := by
  refine ⟨fun i l => ?_, rfl, fun o h => ?_, fun i o h => ?_⟩
  · cases l <;> simp [init, emptyAgg, held, heldR, contrib, noRes, onHand]
  · simp [placed, init, emptyAgg, noRes] at h
  · simp [init, emptyAgg, noRes] at h

theorem step_preserves {s : State} (act : Action) (hI : Inv s) : Inv (next true s act) := by
  suffices h : Inv (core true s act) by exact h
  cases act with
  | receive i q t => exact inv_receive hI i q t
  | transfer i dir q t => exact inv_transfer hI i dir q t
  | forge => exact hI
  | resend => exact hI
  | recipe v t => exact hI
  | place o b m x t => exact inv_place hI o b m x t
  | prepare o t => exact inv_prepare hI o t
  | cancel o t => exact inv_cancel hI o t

theorem reachable_inv {s : State} (h : Reachable true s) : Inv s := by
  induction h with
  | init => exact inv_init
  | step a _ _ ih => exact step_preserves a ih

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s :=
  have hI := reachable_inv h
  ⟨hI.1, hI.2.1⟩

/-! ## The rules, one step at a time -/

/-- A1: a guarded placement either changes no stock or holds every item its basket uses, each
at exactly its demand, until `t + hold`, at the basket's location. -/
theorem place_all_or_none (s : State) (o : Order) (b m x t : Nat) :
    (next true s (.place o b m x t)).stock = s.stock ∨
    ∀ i, demand i s.toast b m x > 0 →
      ((next true s (.place o b m x t)).stock i).res o =
        ⟨demand i s.toast b m x, t + hold, .active, locOf s.toast b m x⟩ := by
  simp only [next, core]
  split
  · refine Or.inr fun i hi => ?_
    simp [hi, upd]
  · exact Or.inl rfl

/-- A2: an order id placed before places nothing again. -/
theorem place_once (s : State) (o : Order) (b m x t : Nat) (h : s.orders o = true) :
    (next true s (.place o b m x t)).stock = s.stock := by
  have hr : placeReason true s o b m x t ≠ .ok := by
    simp only [placeReason, h, ite_true]; split <;> decide
  simp only [next, core, hr, ↓reduceIte]

/-- A1: a basket whose recipes are at two locations refuses. -/
theorem place_refuses_mixed (s : State) (o : Order) (b m x t : Nat) (hs : s.toast = .store)
    (hx : x > 0) (hbm : b > 0 ∨ m > 0) (ho : s.orders o = false) :
    placeReason true s o b m x t = .mixed := by
  rcases hbm with h | h <;>
    simp [placeReason, basketReason, ho, hs, line, qty, tracked, whereAt, hx, h]

/-- C1: preparation of an order with a hold that is not live at `t` changes no stock. -/
theorem prepare_refuses_expired (s : State) (o : Order) (t : Nat) (h : live s o t = false) :
    (next true s (.prepare o t)).stock = s.stock := by
  simp only [next, core, h]
  split <;> simp

theorem live_congr {s₁ s₂ : State} (hs : s₁.stock = s₂.stock) (hh : s₁.holds = s₂.holds) (o : Order)
    (t : Nat) : live s₁ o t = live s₂ o t := by simp [live, touch, hs, hh]

theorem touch_congr {s₁ s₂ : State} (hs : s₁.stock = s₂.stock) (f : Item → Bool) (t : Nat) :
    touch s₁ f t = touch s₂ f t := by funext i; simp [touch, hs]

/-- R1: settling reads the hold and the stock, nothing else: two states with the same stock
and holds (whatever their recipes) prepare and cancel to the same stock. -/
theorem settle_reads_hold (g : Bool) (s₁ s₂ : State) (o : Order) (t : Nat)
    (hs : s₁.stock = s₂.stock) (hh : s₁.holds = s₂.holds) :
    (core g s₁ (.prepare o t)).stock = (core g s₂ (.prepare o t)).stock ∧
    (core g s₁ (.cancel o t)).stock = (core g s₂ (.cancel o t)).stock := by
  constructor
  · simp only [core, live_congr hs hh, touch_congr hs, hs, hh]
    split
    · exact hs
    · split
      · rfl
      · rfl
  · simp only [core, touch_congr hs, hs, hh]
    split
    · exact hs
    · rfl

/-- R1: a recipe change leaves what a preparation or a cancel does to the stock unchanged. -/
theorem settle_ignores_recipe (g : Bool) (s : State) (v : Variant) (o : Order) (t : Nat) :
    (core g { s with toast := v } (.prepare o t)).stock = (core g s (.prepare o t)).stock ∧
    (core g { s with toast := v } (.cancel o t)).stock = (core g s (.cancel o t)).stock :=
  settle_reads_hold g _ s o t rfl rfl

/-- R1: a recipe change keeps every hold and all stock. -/
theorem recipe_keeps_holds (s : State) (v : Variant) (t : Nat) :
    (next true s (.recipe v t)).stock = s.stock ∧ (next true s (.recipe v t)).holds = s.holds := ⟨rfl, rfl⟩

/-- D1: a device's reserve, commit or release, or its stale or duplicate command, changes
nothing. -/
theorem device_inert (s : State) (i : Item) (op : DeviceOp) (o : Order) (k : Kind) (t : Nat) :
    next true s (.forge i op o t) = s ∧ next true s (.resend i k t) = s := ⟨rfl, rfl⟩

/-! ## What the clock fence buys

`CoopSubstrate.RestaurantStock.live_check/3` admits a stock event (a placement or step of
a merchant that tracks stock, or a stock command) only when its signed timestamp is within
`skew` of the appender's clock reading (`skew_ms/0`). Measured on that clock, a hold placed
when it read `cp` cannot be committed once it reads `cp + hold + 2 * skew`, and no event can
expire it before it reads `cp + hold - 2 * skew`. -/

/-- A signed timestamp `ts` within `skew` of the appender's clock reading `c`: `|ts - c| ≤ skew`. -/
def Fenced (skew ts c : Nat) : Prop := ts ≤ c + skew ∧ c ≤ ts + skew

theorem fence_commit_bound {skew h tp cp tc cc : Nat} (hp : Fenced skew tp cp) (hc : Fenced skew tc cc)
    (late : cp + h + 2 * skew ≤ cc) : tp + h ≤ tc := by
  unfold Fenced at hp hc; omega

theorem fence_expiry_bound {skew h tp cp te ce : Nat} (hp : Fenced skew tp cp) (he : Fenced skew te ce)
    (due : tp + h ≤ te) : cp + h ≤ ce + 2 * skew := by
  unfold Fenced at hp he; omega

theorem expire_keeps_inactive (a : Agg) (t : Nat) (o : Order) (h : (a.res o).status ≠ .active) :
    ((expire a t).res o).status ≠ .active := by
  unfold expire; split
  · simp only [expRes]; split
    · simp
    · exact h
  · exact h

/-- E1: an event at `t` expires only a hold due by `t`. -/
theorem expiry_needs_due (a : Agg) (t : Nat) (o : Order) (h : (a.res o).status = .active)
    (h' : ((expire a t).res o).status ≠ .active) : (a.res o).expires ≤ t := by
  unfold expire at h'; split at h'
  · simp only [expRes] at h'; split at h'
    · rename_i hd; simp only [dueRes, Bool.and_eq_true, decide_eq_true_eq] at hd; exact hd.2
    · exact absurd h h'
  · exact absurd h h'

/-- E1 with the invariant: at or after its expiry, a hold is no longer active once expired. -/
theorem expire_due_gone (a : Agg) (t : Nat) (o : Order) (hf : AggFresh a) (ht : (a.res o).expires ≤ t) :
    ((expire a t).res o).status ≠ .active := by
  by_cases h : (a.res o).status = .active
  · have hw := hf o h
    have hd : due a t = true := by
      have hr : dueRes (a.res o) t = true := by simp [dueRes, h, ht]
      cases o <;> simp [due, hr] <;> omega
    simp only [expire, hd, ite_true, expRes]
    have hr : dueRes (a.res o) t = true := by simp [dueRes, h, ht]
    simp [hr]
  · exact expire_keeps_inactive a t o h

/-- C1 in ledger time: in a reachable state, an order whose hold of an item is due by `t` is
refused preparation at `t`. -/
theorem prepare_refused_from_expiry {s : State} (hR : Reachable true s) {o : Order} {i : Item} {t : Nat}
    (hi : s.holds o i = true) (ht : ((s.stock i).res o).expires ≤ t) :
    (next true s (.prepare o t)).stock = s.stock := by
  apply prepare_refuses_expired
  have hf := (reachable_inv hR).2.2.2 i
  have hg := expire_due_gone (s.stock i) t o hf ht
  cases i <;> simp only [live, touch, hi, ite_true, Bool.not_true, Bool.false_or] at hg ⊢ <;>
    simp [hg]

/-- The fence, for commits: a hold placed (signed `tp`, so it expires at `tp + hold`) when the
appender's clock read `cp` is refused preparation by any fenced event once the clock reads
`cp + hold + 2 * skew`. -/
theorem fenced_commit_refused {s : State} (hR : Reachable true s) {o : Order} {i : Item}
    (hi : s.holds o i = true) {skew tp cp tc cc : Nat} (hexp : ((s.stock i).res o).expires = tp + hold)
    (hp : Fenced skew tp cp) (hc : Fenced skew tc cc) (late : cp + hold + 2 * skew ≤ cc) :
    (next true s (.prepare o tc)).stock = s.stock :=
  prepare_refused_from_expiry hR hi (by rw [hexp]; exact fence_commit_bound hp hc late)

/-- The fence, for expiry: no fenced event, whoever signs it, expires a hold placed when the
appender's clock read `cp` before the clock reads `cp + hold - 2 * skew`. -/
theorem fenced_expiry_not_early {a : Agg} {o : Order} {t skew tp cp ce : Nat}
    (hact : (a.res o).status = .active) (hgone : ((expire a t).res o).status ≠ .active)
    (hexp : (a.res o).expires = tp + hold) (hp : Fenced skew tp cp) (he : Fenced skew t ce) :
    cp + hold ≤ ce + 2 * skew :=
  fence_expiry_bound hp he (hexp ▸ expiry_needs_due a t o hact hgone)

namespace Instances

/-- Quint `obligationWitness` is violated: a bun received, a toast holding it, a burger refused
(no patty), and the toast's preparation refused once its hold expired. -/
theorem witness_reachable :
    ∃ s, Reachable true s ∧ s.shortRefused = true ∧ s.expiredRefused = true :=
  ⟨_, .step (.prepare .o1 3) (.step (.place .o2 1 0 0 1) (.step (.place .o1 0 0 1 1)
      (.step (.receive .bun 1 1) .init rfl) rfl) rfl) rfl, by decide⟩

/-- Quint `recipeWitness` is violated: a toast holds a bun, its recipe changes to none, and
its preparation still commits the bun the hold lists. -/
theorem recipe_witness_reachable :
    ∃ s, Reachable true s ∧ s.toast ≠ .bun ∧ ((s.stock .bun).res .o1).status = .committed :=
  ⟨_, .step (.prepare .o1 1) (.step (.recipe .none 1) (.step (.place .o1 0 0 1 1)
      (.step (.receive .bun 1 1) .init rfl) rfl) rfl) rfl, by decide⟩

/-- S: the control places a second toast on the bun the first one holds. -/
theorem control_overheld : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.place .o2 0 0 1 1) (.step (.place .o1 0 0 1 1)
      (.step (.receive .bun 1 1) .init rfl) rfl) rfl,
    fun h => absurd (h.1 .bun .kitchen) (by decide)⟩

/-- C1: the control commits a hold that expired. -/
theorem control_expired_commit : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.prepare .o1 3) (.step (.place .o1 0 0 1 1) (.step (.receive .bun 1 1) .init rfl) rfl) rfl,
    fun h => absurd h.2 (by decide)⟩

end Instances

end BizKitRestaurantCoreStock

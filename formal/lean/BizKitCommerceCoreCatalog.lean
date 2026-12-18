import Init

/-!
# commerce_core.catalog: the Lean twin of formal/quint/obligations/commerce_core_catalog.qnt

The same seller, restaurant, actions, guards and updates, and the same
obligation: a product put is admitted exactly at the catalog's current
version and moves it forward by one (F1, F2); once the group-buy seller has a
catalog, an offer is admitted exactly at its published product's current
price, and before it any offer is admitted (O1, O2); a signed menu is refused
once the restaurant's catalog exists, and admitted before it exactly at the
signed menu's revision (R1); and every admitted restaurant change raises the
revision the storefront reads (R2).

Lean generalises where it is free: expected versions and prices are any
natural numbers, where Quint picks them from 0..3 and two prices.
`reachable_obligation` proves the obligation for every reachable state of the
guarded system, for histories of any length, through the strengthened
invariant `Inv` (the storefront's revision is the signed menu's plus the
catalog's version). `put_fence`, `offer_bound`, `menu_moved` and
`revision_continues` state the rules for any single step. `Instances` proves
the Quint witness reachable and the unguarded control broken three ways, one
per rule. `formal/link/lean/CommerceCoreCatalogAgreement.lean` replays the
committed Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitCommerceCoreCatalog

inductive Vis | published | hidden | disabled
  deriving DecidableEq, Repr

inductive Sku | dish | tea
  deriving DecidableEq, Repr

structure Offer where
  price : Nat
  bound : Bool
  deriving DecidableEq, Repr

structure State where
  sellerVersion : Nat
  sellerPrice : Nat
  sellerVisibility : Option Vis
  offers : List Offer
  shopVersion : Nat
  shopPrice : Nat
  shopVisibility : Option Vis
  legacy : Nat
  menuRevision : Nat
  menuSkus : List Sku
  violated : Bool
  movedRefused : Bool
  offerRefused : Bool
  deriving DecidableEq, Repr

def init : State :=
  { sellerVersion := 0, sellerPrice := 0, sellerVisibility := none, offers := [],
    shopVersion := 0, shopPrice := 0, shopVisibility := none,
    legacy := 0, menuRevision := 0, menuSkus := [],
    violated := false, movedRefused := false, offerRefused := false }

inductive Action
  | sellerPut (e p : Nat) (v : Vis)
  | offer (p : Nat)
  | shopPut (e p : Nat) (v : Vis)
  | menu (e : Nat)

/-- Quint: every action is always enabled; a refused one changes no catalog or menu. -/
def enabled (_s : State) : Action → Bool
  | _ => true

/-- R2: the revision the storefront reads. -/
def revisionOf (l v : Nat) : Nat := if v > 0 then l + v else l

/-- R3: the SKUs the storefront's menu offers. -/
def skusOf (l v : Nat) (vis : Option Vis) : List Sku :=
  if v > 0 then (if vis = some .published then [.dish] else [])
  else if l > 0 then [.tea] else []

/-- F1. Guarded: exactly the current version; the control admits any. -/
def fence (guarded : Bool) (e current : Nat) : Bool :=
  if guarded then e == current else true

/-- O1, O2: the rule an offer at `p` must meet. -/
def offerRule (s : State) (p : Nat) : Bool :=
  !(decide (s.sellerVersion > 0)) || (s.sellerVisibility == some .published && p == s.sellerPrice)

/-- R1: the rule a signed menu at `e` must meet. -/
def menuRule (s : State) (e : Nat) : Bool :=
  !(decide (s.shopVersion > 0)) && e == s.legacy

def next (guarded : Bool) (s : State) : Action → State
  | .sellerPut e p v =>
    let ok := fence guarded e s.sellerVersion
    let version := if ok then e + 1 else s.sellerVersion
    { s with
      sellerVersion := version,
      sellerPrice := if ok then p else s.sellerPrice,
      sellerVisibility := if ok then some v else s.sellerVisibility,
      violated := s.violated || ok != (e == s.sellerVersion) || (ok && version != s.sellerVersion + 1) }
  | .offer p =>
    let catalog := decide (s.sellerVersion > 0)
    let rule := offerRule s p
    let ok := if guarded then rule else true
    { s with
      offers := if ok then s.offers ++ [⟨p, catalog⟩] else s.offers,
      violated := s.violated || ok != rule,
      offerRefused := s.offerRefused || (!ok && s.sellerVisibility == some .published) }
  | .shopPut e p v =>
    let ok := fence guarded e s.shopVersion
    let version := if ok then e + 1 else s.shopVersion
    let revision := if ok then revisionOf s.legacy version else s.menuRevision
    { s with
      shopVersion := version,
      shopPrice := if ok then p else s.shopPrice,
      shopVisibility := if ok then some v else s.shopVisibility,
      menuRevision := revision,
      menuSkus := if ok then skusOf s.legacy version (some v) else s.menuSkus,
      violated := s.violated || ok != (e == s.shopVersion) || (ok && version != s.shopVersion + 1)
        || (ok && decide (revision ≤ s.menuRevision)) }
  | .menu e =>
    let moved := decide (s.shopVersion > 0)
    let rule := menuRule s e
    let ok := if guarded then rule else e == s.legacy
    let revision := if ok then revisionOf (s.legacy + 1) s.shopVersion else s.menuRevision
    { s with
      legacy := if ok then s.legacy + 1 else s.legacy,
      menuRevision := revision,
      menuSkus := if ok then skusOf (s.legacy + 1) s.shopVersion s.shopVisibility else s.menuSkus,
      violated := s.violated || ok != rule || (ok && decide (revision ≤ s.menuRevision)),
      movedRefused := s.movedRefused || (!ok && moved && decide (s.legacy > 0)) }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`: no rule broken. -/
def Obligation (s : State) : Prop := s.violated = false

/-- The strengthened invariant: no rule broken, and the storefront reads the
signed menu's revision plus the catalog's version (R2). -/
def Inv (s : State) : Prop :=
  s.violated = false ∧ s.menuRevision = revisionOf s.legacy s.shopVersion

theorem inv_init : Inv init := ⟨rfl, rfl⟩

theorem step_preserves {s : State} (a : Action) (h : Inv s) : Inv (next true s a) := by
  obtain ⟨hv, hr⟩ := h
  cases a with
  | sellerPut e p v =>
    refine ⟨?_, hr⟩
    by_cases he : e = s.sellerVersion <;> simp [next, fence, he, hv]
  | offer p =>
    exact ⟨by simp [next, hv], hr⟩
  | shopPut e p v =>
    by_cases he : e = s.shopVersion
    · subst he
      have hrev : ¬ revisionOf s.legacy (s.shopVersion + 1) ≤ s.menuRevision := by
        rw [hr]; by_cases hz : s.shopVersion > 0 <;> simp [revisionOf, hz] <;> omega
      exact ⟨by simp [next, fence, hv, hrev], by simp [next, fence]⟩
    · exact ⟨by simp [next, fence, he, hv], by simp [next, fence, he, hr]⟩
  | menu e =>
    by_cases hm : menuRule s e = true
    · have hs : s.shopVersion = 0 := by
        simp [menuRule] at hm; omega
      refine ⟨?_, ?_⟩
      · simp [next, hm, hv, revisionOf, hr, hs]
      · simp [next, hm, revisionOf, hs]
    · have hm' : menuRule s e = false := by simpa using hm
      exact ⟨by simp [next, hm', hv], by simp [next, hm', hr]⟩

theorem reachable_inv {s : State} (h : Reachable true s) : Inv s := by
  induction h with
  | init => exact inv_init
  | step a _ _ ih => exact step_preserves a ih

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s :=
  (reachable_inv h).1

/-- F1, F2: a guarded put changes the version exactly when it names the current one, to one more. -/
theorem put_fence (s : State) (e p : Nat) (v : Vis) :
    (next true s (.sellerPut e p v)).sellerVersion =
      (if e = s.sellerVersion then s.sellerVersion + 1 else s.sellerVersion) ∧
    (next true s (.shopPut e p v)).shopVersion =
      (if e = s.shopVersion then s.shopVersion + 1 else s.shopVersion) := by
  constructor
  · by_cases h : e = s.sellerVersion <;> simp [next, fence, h]
  · by_cases h : e = s.shopVersion <;> simp [next, fence, h]

/-- O1, O2: a guarded offer is admitted exactly under the rule, and nothing removes an earlier one. -/
theorem offer_bound (s : State) (p : Nat) :
    (next true s (.offer p)).offers =
      (if offerRule s p then s.offers ++ [⟨p, decide (s.sellerVersion > 0)⟩] else s.offers) := by
  simp [next]

/-- R1: once the restaurant's catalog exists, a guarded signed menu changes nothing it shows. -/
theorem menu_moved (s : State) (e : Nat) (h : s.shopVersion > 0) :
    (next true s (.menu e)).legacy = s.legacy ∧
    (next true s (.menu e)).menuRevision = s.menuRevision ∧
    (next true s (.menu e)).menuSkus = s.menuSkus := by
  have : menuRule s e = false := by simp [menuRule]; omega
  simp [next, this]

/-- R2: in every reachable state the storefront's revision is the signed menu's plus the
catalog's version, so after the switch it is above every signed menu revision. -/
theorem revision_continues {s : State} (h : Reachable true s) (hv : s.shopVersion > 0) :
    s.menuRevision = s.legacy + s.shopVersion ∧ s.menuRevision > s.legacy := by
  have := (reachable_inv h).2
  simp [revisionOf, hv] at this
  omega

namespace Instances

/-- Quint `obligationWitness` is violated: a signed menu, the restaurant's first catalog
product, a signed menu refused after the switch, the seller's first catalog, and an offer
refused at a price the catalog does not hold. -/
theorem witness_reachable :
    ∃ s, Reachable true s ∧ s.movedRefused = true ∧ s.offerRefused = true :=
  ⟨_, .step (.offer 1250) (.step (.sellerPut 0 1000 .published) (.step (.menu 1)
      (.step (.shopPut 0 1000 .published) (.step (.menu 0) .init rfl) rfl) rfl) rfl) rfl,
    by decide⟩

/-- F1: the control admits a put naming a version the catalog is not at. -/
theorem control_stale_put : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.sellerPut 1 1000 .published) .init rfl, by unfold Obligation; decide⟩

/-- O1: the control admits an offer at a price the published product does not have. -/
theorem control_unbound_offer : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.offer 1250) (.step (.sellerPut 0 1000 .published) .init rfl) rfl,
    by unfold Obligation; decide⟩

/-- R1: the control admits a signed menu after the restaurant's catalog exists. -/
theorem control_menu_after_switch : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.menu 0) (.step (.shopPut 0 1000 .published) .init rfl) rfl,
    by unfold Obligation; decide⟩

end Instances

end BizKitCommerceCoreCatalog

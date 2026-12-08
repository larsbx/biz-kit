/-!
# BizKitSetModel — the shape grammar of models whose state is two finite sets

A `Shape` is the normal form the sameness classifier (`formal/sameness/shape.py`) reads a
Quint action into, and the form a Lean twin proves its own actions have (`step_shape`):

    Guard  ::= (∀x∈X. pa x) ∧ (∀y∈Y. pb y) ∧ Ex      Ex ::= ⊤ | ∃x∈X. q x | ∃y∈Y. q y
    Update ::= X′ = {x∈X | ka x} ∪ Ca,  Y′ = {y∈Y | kb y} ∪ Cb

Sets are lists read up to `SetEq`. `determined` is the exhaustiveness argument of the
`local` sameness method: two shapes that agree on the probe family of one of them agree on
every state over the same universes. `Local2` and `Inv2` are the counterpart for width-2
invariants. `singletons_insufficient` shows why the family needs its witness pairs.
-/

namespace BizKitSetModel

/-- `{e ∈ S | keep e} ∪ add`. -/
structure Update (E : Type) where
  keep : E → Bool
  add : List E

/-- `(∀x∈X. pa x) ∧ (∀y∈Y. pb y)`, and an optional `∃` over one component. -/
structure Guard (A B : Type) where
  pa : A → Bool
  pb : B → Bool
  ex : Option ((A → Bool) ⊕ (B → Bool))

structure Shape (A B : Type) where
  guard : Guard A B
  ua : Update A
  ub : Update B

/-- A state: two components, lists read as sets. -/
abbrev St (A B : Type) := List A × List B

variable {A B E : Type}

def Update.apply (u : Update E) (l : List E) : List E := l.filter u.keep ++ u.add

def Guard.exHolds (g : Guard A B) (σ : St A B) : Bool :=
  match g.ex with
  | none => true
  | some (.inl q) => σ.1.any q
  | some (.inr q) => σ.2.any q

def Guard.holds (g : Guard A B) (σ : St A B) : Bool :=
  σ.1.all g.pa && σ.2.all g.pb && g.exHolds σ

/-- The successor: filter `keep`, then `∪ add`, in each component. -/
def Shape.next (sh : Shape A B) (σ : St A B) : St A B := (sh.ua.apply σ.1, sh.ub.apply σ.2)

def Shape.step (sh : Shape A B) (σ : St A B) : Option (St A B) :=
  if sh.guard.holds σ then some (sh.next σ) else none

def SetEq (σ τ : St A B) : Prop := (∀ x, x ∈ σ.1 ↔ x ∈ τ.1) ∧ ∀ y, y ∈ σ.2 ↔ y ∈ τ.2

/-- Both disabled, or both enabled with set-equal successors. -/
def OptSetEq : Option (St A B) → Option (St A B) → Prop
  | none, none => True
  | some σ, some τ => SetEq σ τ
  | _, _ => False

/-- `(∅,∅)` and every singleton state over the universes. -/
def singletons (as : List A) (bs : List B) : List (St A B) :=
  ([], []) :: (as.map fun x => ([x], [])) ++ bs.map fun y => ([], [y])

/-- 𝔽(sh): the singletons and, when the guard has an `∃`, each witness (a singleton on which
`sh` is enabled) with one more element of either universe. -/
def family (sh : Shape A B) (as : List A) (bs : List B) : List (St A B) :=
  let witnesses := if sh.guard.ex.isSome then (singletons as bs).filter sh.guard.holds else []
  singletons as bs ++ witnesses.flatMap fun w =>
    (as.map fun x => (x :: w.1, w.2)) ++ bs.map fun y => (w.1, y :: w.2)

/-! ## Determination -/

/-- `τ`'s elements are `σ`'s. -/
def Sub (τ σ : St A B) : Prop := (∀ x ∈ τ.1, x ∈ σ.1) ∧ ∀ y ∈ τ.2, y ∈ σ.2

/-- `σ`'s elements are in the universes. -/
def Within (as : List A) (bs : List B) (σ : St A B) : Prop :=
  (∀ x ∈ σ.1, x ∈ as) ∧ ∀ y ∈ σ.2, y ∈ bs

theorem Guard.holds_iff {g : Guard A B} {σ : St A B} :
    g.holds σ = true ↔
      (∀ x ∈ σ.1, g.pa x = true) ∧ (∀ y ∈ σ.2, g.pb y = true) ∧ g.exHolds σ = true := by
  simp [Guard.holds, and_assoc]

theorem Guard.exHolds_mono {g : Guard A B} {τ σ : St A B} (hs : Sub τ σ) (h : g.exHolds τ = true) :
    g.exHolds σ = true := by
  unfold Guard.exHolds at *
  rcases he : g.ex with _ | q | q <;> simp only [he, List.any_eq_true] at h ⊢
  · obtain ⟨x, hx, hq⟩ := h; exact ⟨x, hs.1 x hx, hq⟩
  · obtain ⟨y, hy, hq⟩ := h; exact ⟨y, hs.2 y hy, hq⟩

/-- A guard enabled on `σ` is enabled on any part of `σ` that keeps its `∃` witness. -/
theorem Guard.holds_of_sub {g : Guard A B} {τ σ : St A B} (h : g.holds σ = true) (hs : Sub τ σ)
    (he : g.exHolds τ = true) : g.holds τ = true := by
  rw [Guard.holds_iff] at h ⊢
  exact ⟨fun x hx => h.1 x (hs.1 x hx), fun y hy => h.2.1 y (hs.2 y hy), he⟩

theorem mem_singletons {as : List A} {bs : List B} {σ : St A B} :
    σ ∈ singletons as bs ↔ σ = ([], []) ∨ (∃ x ∈ as, σ = ([x], [])) ∨ ∃ y ∈ bs, σ = ([], [y]) := by
  simp [singletons, eq_comm]

/-- What the lemmas below need of a family `F`: it holds the singletons and, for a guard with
an `∃`, each enabled singleton with one more element of either universe. -/
structure Supports (g : Guard A B) (as : List A) (bs : List B) (F : List (St A B)) : Prop where
  singles : ∀ τ ∈ singletons as bs, τ ∈ F
  pairs : ∀ w ∈ singletons as bs, g.ex.isSome → g.holds w = true →
    (∀ x ∈ as, (x :: w.1, w.2) ∈ F) ∧ ∀ y ∈ bs, (w.1, y :: w.2) ∈ F

theorem family_supports (sh : Shape A B) (as : List A) (bs : List B) :
    Supports sh.guard as bs (family sh as bs) where
  singles _ h := List.mem_append_left _ h
  pairs w hw he hg := by
    have hw' : w ∈ (singletons as bs).filter sh.guard.holds := List.mem_filter.2 ⟨hw, hg⟩
    simp only [family, he, ite_true]
    exact ⟨fun x hx => List.mem_append_right _ (List.mem_flatMap.2 ⟨w, hw', by simp [hx]⟩),
      fun y hy => List.mem_append_right _ (List.mem_flatMap.2 ⟨w, hw', by simp [hy]⟩)⟩

/-- An enabled state contains a member of `F` that is enabled and extends, inside `F`, by any
element of the state: `(∅,∅)` for a guard without `∃`, else an `∃` witness. -/
theorem Supports.base {g : Guard A B} {as : List A} {bs : List B} {F : List (St A B)}
    (hF : Supports g as bs F) {σ : St A B} (hσ : Within as bs σ) (h : g.holds σ = true) :
    ∃ τ ∈ F, g.holds τ = true ∧ Sub τ σ ∧ (∀ x ∈ σ.1, (x :: τ.1, τ.2) ∈ F) ∧
      ∀ y ∈ σ.2, (τ.1, y :: τ.2) ∈ F := by
  have hex := (Guard.holds_iff.1 h).2.2
  unfold Guard.exHolds at hex
  split at hex
  case h_1 he =>
    refine ⟨([], []), hF.singles _ (mem_singletons.2 (.inl rfl)), ?_, ⟨by simp, by simp⟩,
      fun x hx => hF.singles _ (mem_singletons.2 (.inr (.inl ⟨x, hσ.1 x hx, rfl⟩))),
      fun y hy => hF.singles _ (mem_singletons.2 (.inr (.inr ⟨y, hσ.2 y hy, rfl⟩)))⟩
    simp [Guard.holds, Guard.exHolds, he]
  case h_2 q he =>
    obtain ⟨w, hw, hq⟩ := List.any_eq_true.1 hex
    have hs : ([w], []) ∈ singletons as bs := mem_singletons.2 (.inr (.inl ⟨w, hσ.1 w hw, rfl⟩))
    have hsub : Sub ([w], ([] : List B)) σ := ⟨by simpa using hw, by simp⟩
    have hg : g.holds ([w], []) = true :=
      Guard.holds_of_sub h hsub (by simp [Guard.exHolds, he, hq])
    have hp := hF.pairs _ hs (by simp [he]) hg
    exact ⟨_, hF.singles _ hs, hg, hsub, fun x hx => hp.1 x (hσ.1 x hx),
      fun y hy => hp.2 y (hσ.2 y hy)⟩
  case h_3 q he =>
    obtain ⟨w, hw, hq⟩ := List.any_eq_true.1 hex
    have hs : ([], [w]) ∈ singletons as bs := mem_singletons.2 (.inr (.inr ⟨w, hσ.2 w hw, rfl⟩))
    have hsub : Sub (([] : List A), [w]) σ := ⟨by simp, by simpa using hw⟩
    have hg : g.holds ([], [w]) = true :=
      Guard.holds_of_sub h hsub (by simp [Guard.exHolds, he, hq])
    have hp := hF.pairs _ hs (by simp [he]) hg
    exact ⟨_, hF.singles _ hs, hg, hsub, fun x hx => hp.1 x (hσ.1 x hx),
      fun y hy => hp.2 y (hσ.2 y hy)⟩

/-- For each element `x`, an enabled member of `F` inside `σ` that holds `x` iff `σ` does. -/
theorem Supports.left {g : Guard A B} {as : List A} {bs : List B} {F : List (St A B)}
    (hF : Supports g as bs F) {σ : St A B} (hσ : Within as bs σ) (h : g.holds σ = true) (x : A) :
    ∃ τ ∈ F, g.holds τ = true ∧ Sub τ σ ∧ (x ∈ τ.1 ↔ x ∈ σ.1) := by
  obtain ⟨τ, hτ, hg, hs, hx, -⟩ := hF.base hσ h
  by_cases hm : x ∈ σ.1
  · have hsub : Sub (x :: τ.1, τ.2) σ :=
      ⟨fun z hz => (List.mem_cons.1 hz).elim (· ▸ hm) (hs.1 z), hs.2⟩
    have he : g.exHolds (x :: τ.1, τ.2) = true := Guard.exHolds_mono (τ := τ)
      ⟨fun z hz => List.mem_cons_of_mem _ hz, fun _ => id⟩ (Guard.holds_iff.1 hg).2.2
    exact ⟨_, hx x hm, Guard.holds_of_sub h hsub he, hsub, by simp [hm]⟩
  · exact ⟨τ, hτ, hg, hs, ⟨fun hτx => absurd (hs.1 x hτx) hm, fun hσx => absurd hσx hm⟩⟩

/-- For each element `y`, an enabled member of `F` inside `σ` that holds `y` iff `σ` does. -/
theorem Supports.right {g : Guard A B} {as : List A} {bs : List B} {F : List (St A B)}
    (hF : Supports g as bs F) {σ : St A B} (hσ : Within as bs σ) (h : g.holds σ = true) (y : B) :
    ∃ τ ∈ F, g.holds τ = true ∧ Sub τ σ ∧ (y ∈ τ.2 ↔ y ∈ σ.2) := by
  obtain ⟨τ, hτ, hg, hs, -, hy⟩ := hF.base hσ h
  by_cases hm : y ∈ σ.2
  · have hsub : Sub (τ.1, y :: τ.2) σ :=
      ⟨hs.1, fun z hz => (List.mem_cons.1 hz).elim (· ▸ hm) (hs.2 z)⟩
    have he : g.exHolds (τ.1, y :: τ.2) = true := Guard.exHolds_mono (τ := τ)
      ⟨fun _ => id, fun z hz => List.mem_cons_of_mem _ hz⟩ (Guard.holds_iff.1 hg).2.2
    exact ⟨_, hy y hm, Guard.holds_of_sub h hsub he, hsub, by simp [hm]⟩
  · exact ⟨τ, hτ, hg, hs, ⟨fun hτy => absurd (hs.2 y hτy) hm, fun hσy => absurd hσy hm⟩⟩

/-- A guard enabled wherever `g` is, on the members of a family supporting `g`, is enabled
wherever `g` is. -/
theorem Supports.transfer {g g' : Guard A B} {as : List A} {bs : List B} {F : List (St A B)}
    (hF : Supports g as bs F) (himp : ∀ τ ∈ F, g.holds τ = true → g'.holds τ = true)
    {σ : St A B} (hσ : Within as bs σ) (h : g.holds σ = true) : g'.holds σ = true := by
  refine Guard.holds_iff.2 ⟨fun x hx => ?_, fun y hy => ?_, ?_⟩
  · obtain ⟨τ, hτ, hg, -, hm⟩ := hF.left hσ h x
    exact (Guard.holds_iff.1 (himp τ hτ hg)).1 x (hm.2 hx)
  · obtain ⟨τ, hτ, hg, -, hm⟩ := hF.right hσ h y
    exact (Guard.holds_iff.1 (himp τ hτ hg)).2.1 y (hm.2 hy)
  · obtain ⟨τ, hτ, hg, hs, -⟩ := hF.base hσ h
    exact Guard.exHolds_mono hs (Guard.holds_iff.1 (himp τ hτ hg)).2.2

theorem optSetEq_step (sh sh' : Shape A B) (σ : St A B) :
    OptSetEq (sh.step σ) (sh'.step σ) ↔
      (sh.guard.holds σ = true ↔ sh'.guard.holds σ = true) ∧
        (sh.guard.holds σ = true → SetEq (sh.next σ) (sh'.next σ)) := by
  unfold Shape.step
  cases sh.guard.holds σ <;> cases sh'.guard.holds σ <;> simp [OptSetEq]

theorem mem_apply_congr (u : Update E) {l l' : List E} {e : E} (h : e ∈ l ↔ e ∈ l') :
    e ∈ u.apply l ↔ e ∈ u.apply l' := by
  simp [Update.apply, h]

/-- Shapes that agree on the probe family of `sh` agree on every state over its universes. -/
theorem determined (sh sh' : Shape A B) (as : List A) (bs : List B)
    (h : ∀ σ ∈ family sh as bs, OptSetEq (sh.step σ) (sh'.step σ)) :
    ∀ σ : St A B, (∀ x ∈ σ.1, x ∈ as) → (∀ y ∈ σ.2, y ∈ bs) →
      OptSetEq (sh.step σ) (sh'.step σ) := by
  intro σ ha hb
  have hσ : Within as bs σ := ⟨ha, hb⟩
  have agree τ (hτ : τ ∈ family sh as bs) := (optSetEq_step sh sh' τ).1 (h τ hτ)
  have hF := family_supports sh as bs
  have hF' : Supports sh'.guard as bs (family sh as bs) := by
    refine ⟨hF.singles, fun w hw he' hg' => hF.pairs w hw ?_ ((agree w (hF.singles w hw)).1.2 hg')⟩
    cases he : sh.guard.ex
    · have h0 := (agree _ (hF.singles _ (mem_singletons.2 (.inl rfl)))).1.1
        (by simp [Guard.holds, Guard.exHolds, he])
      simp only [Guard.holds, Guard.exHolds] at h0
      split at h0 <;> simp_all
    · rfl
  refine (optSetEq_step sh sh' σ).2 ⟨⟨hF.transfer (fun τ hτ => (agree τ hτ).1.1) hσ,
    hF'.transfer (fun τ hτ => (agree τ hτ).1.2) hσ⟩, fun hg => ⟨fun x => ?_, fun y => ?_⟩⟩
  · obtain ⟨τ, hτ, hgτ, -, hm⟩ := hF.left hσ hg x
    exact (mem_apply_congr _ hm.symm).trans
      (((agree τ hτ).2 hgτ).1 x |>.trans (mem_apply_congr _ hm))
  · obtain ⟨τ, hτ, hgτ, -, hm⟩ := hF.right hσ hg y
    exact (mem_apply_congr _ hm.symm).trans
      (((agree τ hτ).2 hgτ).2 y |>.trans (mem_apply_congr _ hm))

/-- Negative control: the singletons alone do not determine a shape. The guards `∃x∈X. x` and
`(∀x∈X. x) ∧ X ≠ ∅` agree on every singleton and differ on `{false, true}`, a witness pair of
the first. -/
theorem singletons_insufficient :
    ∃ (sh sh' : Shape Bool Unit) (σ : St Bool Unit),
      (∀ τ ∈ singletons [false, true] [()], OptSetEq (sh.step τ) (sh'.step τ)) ∧
      ¬ OptSetEq (sh.step σ) (sh'.step σ) := by
  let same : Update Bool := ⟨fun _ => true, []⟩
  let same' : Update Unit := ⟨fun _ => true, []⟩
  refine ⟨⟨⟨fun _ => true, fun _ => true, some (.inl id)⟩, same, same'⟩,
    ⟨⟨id, fun _ => true, some (.inl fun _ => true)⟩, same, same'⟩, ([false, true], []), ?_, ?_⟩
  · intro τ hτ
    simp only [singletons, List.map_cons, List.map_nil, List.cons_append, List.nil_append,
      List.mem_cons, List.not_mem_nil, or_false] at hτ
    rcases hτ with rfl | rfl | rfl | rfl <;> simp [Shape.step, Shape.next, Update.apply,
      Guard.holds, Guard.exHolds, OptSetEq, SetEq, same, same']
  · simp [Shape.step, Guard.holds, Guard.exHolds, OptSetEq]

/-! ## The grammar's semantics, pinned

`determined` compares two shapes under the one `Shape.step`, so it holds whatever that step
means. These examples tie `Shape.step` to the grammar on `Bool × Unit`. -/

/-- The identity update, under `g`. -/
def guarded (g : Guard Bool Unit) : Shape Bool Unit := ⟨g, ⟨fun _ => true, []⟩, ⟨fun _ => true, []⟩⟩

-- `X′ = {x∈X | ¬x}`, `Y′ = {y∈Y | ⊥} ∪ {()}`, then `X′ = {x∈X | x} ∪ {false}`, `Y′ = {y∈Y | ⊥}`:
-- each component is filtered by `keep`, then `add` is added to it.
example : Shape.step ⟨⟨fun _ => true, fun _ => true, none⟩, ⟨(!·), []⟩, ⟨fun _ => false, [()]⟩⟩
    ([true, false], []) = some ([false], [()]) := by decide
example : Shape.step ⟨⟨fun _ => true, fun _ => true, none⟩, ⟨id, [false]⟩, ⟨fun _ => false, []⟩⟩
    ([true], [()]) = some ([true, false], []) := by decide

-- `∀x∈X. ¬x`, and `∀y∈Y. ⊥`, refuse a state with one failing element.
example : (guarded ⟨(!·), fun _ => true, none⟩).step ([false], [()]) = some ([false], [()]) := by
  decide
example : (guarded ⟨(!·), fun _ => true, none⟩).step ([false, true], []) = none := by decide
example : (guarded ⟨fun _ => true, fun _ => false, none⟩).step ([true], [()]) = none := by decide

-- `∃x∈X. x`, and `∃y∈Y. ⊤`, need a witness.
example : (guarded ⟨fun _ => true, fun _ => true, some (.inl id)⟩).step ([false, true], []) =
    some ([false, true], []) := by decide
example : (guarded ⟨fun _ => true, fun _ => true, some (.inl id)⟩).step ([false], [()]) = none := by
  decide
example : (guarded ⟨fun _ => true, fun _ => true, some (.inr fun _ => true)⟩).step ([true], []) =
    none := by decide

/-! ## Width-2 invariants -/

/-- Every state of two elements across both components, an element possibly twice (`[x, x]`
is `{x}`), so every state of at most two elements but `(∅,∅)`. -/
def pairs (as : List A) (bs : List B) : List (St A B) :=
  (as.flatMap fun x => as.map fun x' => ([x, x'], [])) ++
    (as.flatMap fun x => bs.map fun y => ([x], [y])) ++
    bs.flatMap fun y => bs.map fun y' => ([], [y, y'])

/-- The sets of at most two elements of `l`, each once. -/
def upToTwoOf (l : List E) : List (List E) :=
  [] :: (l.zipIdx.flatMap fun (x, i) => [x] :: (l.drop (i + 1)).map ([x, ·]))

/-- `pairs` with `(∅,∅)`, each state once: every state of at most two elements across both
components. Its states are those of `pairs` up to `SetEq`; the sameness link `local` checks a
width-2 invariant on them. -/
def upToTwo (as : List A) (bs : List B) : List (St A B) :=
  (upToTwoOf as).map (·, []) ++ (as.flatMap fun x => bs.map fun y => ([x], [y])) ++
    ((upToTwoOf bs).drop 1).map ([], ·)

#guard upToTwo [1, 2] [true] ==
  [([], []), ([1], []), ([1, 2], []), ([2], []), ([1], [true]), ([2], [true]), ([], [true])]

/-- `φ` holds of a state iff it holds of each restriction of the state to two elements. -/
def Local2 (φ : St A B → Prop) : Prop :=
  ∀ σ : St A B, φ σ ↔ (∀ x ∈ σ.1, ∀ x' ∈ σ.1, φ ([x, x'], [])) ∧
    (∀ x ∈ σ.1, ∀ y ∈ σ.2, φ ([x], [y])) ∧ ∀ y ∈ σ.2, ∀ y' ∈ σ.2, φ ([], [y, y'])

/-- Two width-2 local predicates that agree on `pairs` agree on every state over the universes. -/
theorem Local2.determined {φ ψ : St A B → Prop} (hφ : Local2 φ) (hψ : Local2 ψ) (as : List A)
    (bs : List B) (h : ∀ σ ∈ pairs as bs, φ σ ↔ ψ σ) :
    ∀ σ : St A B, (∀ x ∈ σ.1, x ∈ as) → (∀ y ∈ σ.2, y ∈ bs) → (φ σ ↔ ψ σ) := by
  intro σ ha hb
  rw [hφ σ, hψ σ]
  refine and_congr (forall₂_congr fun x hx => forall₂_congr fun x' hx' => h _ ?_)
    (and_congr (forall₂_congr fun x hx => forall₂_congr fun y hy => h _ ?_)
      (forall₂_congr fun y hy => forall₂_congr fun y' hy' => h _ ?_)) <;> simp [pairs] <;> grind

/-- An invariant `⋀ ∀x∈X. ∀x'∈X. aa x x' ∧ ∀x∈X. ∀y∈Y. ab x y ∧ ∀y∈Y. ∀y'∈Y. bb y y'`: the
§1.8 grammar `Inv`, its clauses over each pair of components conjoined. -/
structure Inv2 (A B : Type) where
  aa : A → A → Bool
  ab : A → B → Bool
  bb : B → B → Bool

def Inv2.holds (φ : Inv2 A B) (σ : St A B) : Bool :=
  σ.1.all (fun x => σ.1.all (φ.aa x)) && σ.1.all (fun x => σ.2.all (φ.ab x)) &&
    σ.2.all fun y => σ.2.all (φ.bb y)

theorem Inv2.holds_local (φ : Inv2 A B) : Local2 fun σ => φ.holds σ = true := by
  intro σ
  simp only [Inv2.holds, Bool.and_eq_true, List.all_eq_true, List.mem_cons, List.not_mem_nil,
    or_false]
  constructor
  · rintro ⟨⟨h1, h2⟩, h3⟩
    refine ⟨fun x hx x' hx' => ⟨⟨?_, ?_⟩, ?_⟩, fun x hx y hy => ⟨⟨?_, ?_⟩, ?_⟩,
      fun y hy y' hy' => ⟨⟨?_, ?_⟩, ?_⟩⟩ <;> simp_all
  · rintro ⟨h1, h2, h3⟩
    exact ⟨⟨fun x hx x' hx' => (h1 x hx x' hx').1.1 x (.inl rfl) x' (.inr rfl),
        fun x hx y hy => (h2 x hx y hy).1.2 x rfl y rfl⟩,
      fun y hy y' hy' => (h3 y hy y' hy').2 y (.inl rfl) y' (.inr rfl)⟩

end BizKitSetModel

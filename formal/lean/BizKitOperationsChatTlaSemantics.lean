import BizKitOperationsChatTlaModel
import BizKitOperationsChatReturns

/-! Extensional semantic certificate on the typed carrier, for every place
    type with decidable equality and both bug flags (not a TLC-sized sample).
    The source formulas are evaluated as relations on pre/post states.
    No field is assigned by a sequential imperative interpreter. -/
namespace BizKitOperationsChatTlaSemantics
open BizKitOperationsChat
open BizKitTlaChatAST
open BizKitOperationsChatTlaModel
open BizKitOperationsChatCorrespondence
open BizKitRestrictedSemantics
set_option linter.unusedSectionVars false
variable {P : Type} [DecidableEq P]

@[simp] theorem targetAtom_inj (a b : Option P) :
    targetAtom a = targetAtom b ↔ a = b := by
  cases a <;> cases b <;> simp [targetAtom]

@[simp] theorem parentAtom_inj (a b : Parent P) :
    parentAtom a = parentAtom b ↔ a = b := by
  cases a <;> cases b <;> simp [parentAtom]

@[simp] theorem atomSet_inj (a b : P → Bool) :
    atomSet a = atomSet b ↔ a = b := by
  constructor
  · intro h
    funext p
    exact congrFun h (.place p)
  · intro h
    rw [h]

theorem atomSet_empty : atomSet (fun _ : P => false) = fun _ => false := by
  funext x
  cases x <;> rfl

theorem state_eq_fields (s t : State P) : s = t ↔
    s.chatAt = t.chatAt ∧ s.expanded = t.expanded ∧ s.snapshot = t.snapshot ∧
      s.slots = t.slots ∧ s.parent = t.parent ∧ s.lost = t.lost := by
  cases s
  cases t
  simp

theorem vector_eq (s t : State P) : vectorSame s t vars ↔ t = s := by
  simp only [vars, allFields, vectorSame, Field.get, Field.sort, Val, targetAtom_inj, atomSet_inj, parentAtom_inj, and_true, state_eq_fields]

def initialHolds (b : Bugs) (s : State P) : Prop :=
  initial.holds b noRender s s (emptyEnv P)

theorem initial_eq (b : Bugs) (s : State P) : initialHolds b s ↔ s = sourceInit := by
  change ((targetAtom s.chatAt = targetAtom (none : Option P) ∧
    atomSet s.expanded = (fun _ => false)) ∧ s.snapshot = true) ∧
    ((atomSet s.slots = (fun _ => false) ∧
      parentAtom s.parent = parentAtom (Parent.tile : Parent P)) ∧ s.lost = false) ↔ _
  rw [← atomSet_empty (P := P)]
  simp [state_eq_fields, sourceInit, and_assoc]

-- The source's set-valued LET can temporarily mention a sentinel. Keep
-- atom sets in the evaluator; prove that the guarded singleton is a place
-- set, rather than silently projecting a possible sentinel out of it.
def freshSlots (target : Atom P) (exp : Atom P → Bool) (snap : Bool) : Atom P → Bool :=
  if snap && exp target then fun x => decide (x = target) else fun _ => false

theorem freshSlots_eq (target : Option P) (exp : P → Bool) (snap : Bool) :
    freshSlots (targetAtom target) (atomSet exp) snap =
      atomSet (fun q => snap && decide (target = some q) && exp q) := by
  cases target with
  | none =>
    funext x
    cases x <;> simp [freshSlots, targetAtom, atomSet]
  | some p =>
    funext x
    cases x with
    | absent => cases snap <;> cases he : exp p <;> simp [freshSlots, targetAtom, atomSet, *]
    | tile => cases snap <;> cases he : exp p <;> simp [freshSlots, targetAtom, atomSet, *]
    | detached => cases snap <;> cases he : exp p <;> simp [freshSlots, targetAtom, atomSet, *]
    | place q =>
      by_cases h : q = p
      · subst q
        cases snap <;> cases he : exp p <;> simp [freshSlots, targetAtom, atomSet, *]
      · cases snap <;> cases he : exp p <;> simp [freshSlots, targetAtom, atomSet, Ne.symm h, *]

theorem atomSet_ite (c : Bool) (a b : P → Bool) :
    atomSet (if c then a else b) = (if c then atomSet a else atomSet b) := by
  cases c <;> rfl

theorem parentAtom_ite (c : Bool) (a b : Parent P) :
    parentAtom (if c then a else b) = (if c then parentAtom a else parentAtom b) := by
  cases c <;> rfl

theorem targetAtom_ite (c : Bool) (a b : Option P) :
    targetAtom (if c then a else b) = (if c then targetAtom a else targetAtom b) := by
  cases c <;> rfl

def panelTest : Parent P → Bool
  | .panel _ => true | _ => false

theorem places_parent (p : Parent P) : places (parentAtom p) = panelTest p := by
  cases p <;> rfl

theorem rawTorn_eq (r : Bool) (p : Parent P) :
    (if r && places (parentAtom p) then (Atom.detached : Atom P) else parentAtom p) =
      parentAtom (if r && panelTest p then Parent.detached else p) := by
  cases r <;> cases p <;> rfl

theorem rawHome_eq (target : Option P) (slots : P → Bool) :
    (if atomSet slots (targetAtom target) then targetAtom target else Atom.tile) =
      parentAtom (match target with
        | some p => if slots p then Parent.panel p else .tile
        | none => .tile) := by
  cases target with
  | none => rfl
  | some p => cases he : slots p <;> simp [targetAtom, atomSet, parentAtom, he]

theorem isDetached_eq (p : Parent P) :
    decide (parentAtom p = Atom.detached) = decide (p = Parent.detached) := by
  cases p <;> rfl

def rawResult (b : Bugs) (s : State P) (target : Atom P) (exp : Atom P → Bool) (snap : Bool) :
    (Atom P → Bool) × Atom P × Bool :=
  let rebuilt := snap || !b.earlyReturn
  let torn := if rebuilt && places (parentAtom s.parent) then Atom.detached else parentAtom s.parent
  let newSlots := if !rebuilt then atomSet s.slots else freshSlots target exp snap
  let home := if newSlots target then target else Atom.tile
  let found := !(b.lookup && decide (torn = Atom.detached))
  (newSlots, if found then home else torn, s.lost || !found)

def renderHolds (b : Bugs) : RenderMeaning P :=
  fun s t target exp snap => renderBody.holds b noRender s t (renderEnv target exp snap)

theorem render_unfold (b : Bugs) (s t : State P) (target : Atom P) (exp : Atom P → Bool) (snap : Bool) :
    renderHolds b s t target exp snap ↔
      let result := rawResult b s target exp snap
      (atomSet t.slots = result.1 ∧ parentAtom t.parent = result.2.1) ∧ t.lost = result.2.2 := by
  rfl

theorem rawResult_eq (b : Bugs) (s : State P) (target : Option P) (exp : P → Bool) (snap : Bool) :
    rawResult b s (targetAtom target) (atomSet exp) snap =
      let u := sourceRender b s target exp snap
      (atomSet u.slots, parentAtom u.parent, u.lost) := by
  unfold rawResult sourceRender
  dsimp only
  rw [freshSlots_eq, ← atomSet_ite, rawTorn_eq, rawHome_eq, isDetached_eq, ← parentAtom_ite]
  simp only [panelTest] <;> rfl

theorem render_holds (b : Bugs) (s t : State P) (target : Option P) (exp : P → Bool) (snap : Bool) :
    renderHolds b s t (targetAtom target) (atomSet exp) snap ↔
      t.slots = (sourceRender b s target exp snap).slots ∧
      t.parent = (sourceRender b s target exp snap).parent ∧
      t.lost = (sourceRender b s target exp snap).lost := by
  rw [render_unfold, rawResult_eq]
  simp [and_assoc]

theorem atom_union_place (es : P → Bool) (p : P) :
    (fun x => atomSet es x || decide (x = Atom.place p)) =
      atomSet (fun q => es q || decide (q = p)) := by
  funext x
  cases x <;> simp [atomSet]

theorem atom_diff_place (es : P → Bool) (p : P) :
    (fun x => atomSet es x && !decide (x = Atom.place p)) =
      atomSet (fun q => es q && !decide (q = p)) := by
  funext x
  cases x <;> simp [atomSet]

theorem target_eq_place (x : Option P) (p : P) :
    decide (targetAtom x = Atom.place p) = decide (x = some p) := by
  cases x <;> simp [targetAtom]

def paramHolds (b : Bugs) (s t : State P) (a : ParamAction) (p : P) : Prop :=
  (paramFormula a).holds b (renderHolds b) s t (placeEnv p)

def plainHolds (b : Bugs) (s t : State P) (a : NullaryAction) : Prop :=
  (plainFormula a).holds b (renderHolds b) s t (emptyEnv P)

def paramAction {P : Type} (a : ParamAction) (p : P) : Action P :=
  match a with | .expand => .expand p | .collapse => .collapse p | .ask => .ask p

def plainAction (P : Type) : NullaryAction → Action P
  | .dock => .dock | .refreshWithout => .refreshWithout | .refreshWith => .refreshWith


theorem complete_render (b : Bugs) (s t : State P) (target : Option P)
    (exp : P → Bool) (snap : Bool) :
    (t.chatAt = target ∧ t.expanded = exp ∧ t.snapshot = snap ∧
      renderHolds b s t (targetAtom target) (atomSet exp) snap) ↔
      t = sourceRender b s target exp snap := by
  rw [render_holds, state_eq_fields t (sourceRender b s target exp snap)]
  rfl

theorem param_holds (b : Bugs) (s t : State P) (a : ParamAction) (p : P) :
    paramHolds b s t a p ↔
      sourceGuard s (paramAction a p) = true ∧ t = sourceNext b s (paramAction a p) := by
  cases a with
  | expand =>
    change ((((s.snapshot = true ∧ !s.expanded p = true) ∧
      atomSet t.expanded = (fun x => atomSet s.expanded x || decide (x = Atom.place p))) ∧
      renderHolds b s t (targetAtom s.chatAt) (atomSet t.expanded) s.snapshot) ∧
      (targetAtom t.chatAt = targetAtom s.chatAt ∧ t.snapshot = s.snapshot ∧ True)) ↔
      (s.snapshot && !s.expanded p) = true ∧
        t = sourceRender b s s.chatAt (fun q => s.expanded q || decide (q = p)) s.snapshot
    rw [atom_union_place, atomSet_inj, targetAtom_inj]
    simp only [Bool.and_eq_true, and_true]
    constructor
    · rintro ⟨⟨⟨hg, he⟩, hr⟩, ha, hs⟩
      rw [he] at hr
      exact ⟨hg, (complete_render _ _ _ _ _ _).mp ⟨ha,he,hs,hr⟩⟩
    · rintro ⟨hg, hn⟩
      obtain ⟨ha,he,hs,hr⟩ := (complete_render _ _ _ _ _ _).mpr hn
      rw [← he] at hr
      exact ⟨⟨⟨hg,he⟩,hr⟩,ha,hs⟩
  | collapse =>
    change (((((s.snapshot = true ∧ s.expanded p = true) ∧
      atomSet t.expanded = (fun x => atomSet s.expanded x && !decide (x = Atom.place p))) ∧
      targetAtom t.chatAt = (if decide (targetAtom s.chatAt = Atom.place p)
        then Atom.absent else targetAtom s.chatAt)) ∧
      renderHolds b s t (targetAtom t.chatAt) (atomSet t.expanded) s.snapshot) ∧
      t.snapshot = s.snapshot) ↔
      (s.snapshot && s.expanded p) = true ∧
        t = sourceRender b s (if s.chatAt = some p then none else s.chatAt)
          (fun q => s.expanded q && !decide (q = p)) s.snapshot
    rw [atom_diff_place, atomSet_inj, target_eq_place]
    change (((((s.snapshot = true ∧ s.expanded p = true) ∧
      t.expanded = (fun q => s.expanded q && !decide (q = p))) ∧
      targetAtom t.chatAt = (if decide (s.chatAt = some p)
        then targetAtom none else targetAtom s.chatAt)) ∧
      renderHolds b s t (targetAtom t.chatAt) (atomSet t.expanded) s.snapshot) ∧
      t.snapshot = s.snapshot) ↔ _
    rw [← targetAtom_ite, targetAtom_inj]
    simp only [Bool.and_eq_true, decide_eq_true_eq]
    constructor
    · rintro ⟨⟨⟨⟨hg,he⟩,ha⟩,hr⟩,hs⟩
      rw [ha,he] at hr
      exact ⟨hg, (complete_render _ _ _ _ _ _).mp ⟨ha,he,hs,hr⟩⟩
    · rintro ⟨hg,hn⟩
      obtain ⟨ha,he,hs,hr⟩ := (complete_render _ _ _ _ _ _).mpr hn
      rw [← ha, ← he] at hr
      exact ⟨⟨⟨⟨hg,he⟩,ha⟩,hr⟩,hs⟩
  | ask =>
    change ((((s.snapshot = true ∧ s.expanded p = true) ∧
      targetAtom t.chatAt = targetAtom (some p)) ∧
      renderHolds b s t (targetAtom (some p)) (atomSet s.expanded) s.snapshot) ∧
      (atomSet t.expanded = atomSet s.expanded ∧ t.snapshot = s.snapshot ∧ True)) ↔
      (s.snapshot && s.expanded p) = true ∧
        t = sourceRender b s (some p) s.expanded s.snapshot
    rw [targetAtom_inj, atomSet_inj]
    simp only [Bool.and_eq_true, and_true]
    constructor
    · rintro ⟨⟨⟨hg,ha⟩,hr⟩,he,hs⟩
      exact ⟨hg, (complete_render _ _ _ _ _ _).mp ⟨ha,he,hs,hr⟩⟩
    · rintro ⟨hg,hn⟩
      obtain ⟨ha,he,hs,hr⟩ := (complete_render _ _ _ _ _ _).mpr hn
      exact ⟨⟨⟨hg,ha⟩,hr⟩,he,hs⟩

theorem plain_holds (b : Bugs) (s t : State P) (a : NullaryAction) :
    plainHolds b s t a ↔
      sourceGuard s (plainAction P a) = true ∧ t = sourceNext b s (plainAction P a) := by
  cases a with
  | dock =>
    change (((places (parentAtom s.parent) = true ∧ targetAtom t.chatAt = targetAtom none) ∧
      renderHolds b s t (targetAtom none) (atomSet s.expanded) s.snapshot) ∧
      (atomSet t.expanded = atomSet s.expanded ∧ t.snapshot = s.snapshot ∧ True)) ↔
      panelTest s.parent = true ∧ t = sourceRender b s none s.expanded s.snapshot
    rw [places_parent, targetAtom_inj, atomSet_inj]
    simp only [and_true]
    constructor
    · rintro ⟨⟨⟨hg,ha⟩,hr⟩,he,hs⟩
      exact ⟨hg, (complete_render _ _ _ _ _ _).mp ⟨ha,he,hs,hr⟩⟩
    · rintro ⟨hg,hn⟩
      obtain ⟨ha,he,hs,hr⟩ := (complete_render _ _ _ _ _ _).mpr hn
      exact ⟨⟨⟨hg,ha⟩,hr⟩,he,hs⟩
  | refreshWithout =>
    change ((t.snapshot = false ∧ renderHolds b s t (targetAtom s.chatAt) (atomSet s.expanded) false) ∧
      (targetAtom t.chatAt = targetAtom s.chatAt ∧ atomSet t.expanded = atomSet s.expanded ∧ True)) ↔
      true = true ∧ t = sourceRender b s s.chatAt s.expanded false
    rw [targetAtom_inj, atomSet_inj]
    simp only [and_true, true_and]
    constructor
    · rintro ⟨⟨hs,hr⟩,ha,he⟩
      exact (complete_render _ _ _ _ _ _).mp ⟨ha,he,hs,hr⟩
    · intro hn
      obtain ⟨ha,he,hs,hr⟩ := (complete_render _ _ _ _ _ _).mpr hn
      exact ⟨⟨hs,hr⟩,ha,he⟩
  | refreshWith =>
    change ((t.snapshot = true ∧ renderHolds b s t (targetAtom s.chatAt) (atomSet s.expanded) true) ∧
      (targetAtom t.chatAt = targetAtom s.chatAt ∧ atomSet t.expanded = atomSet s.expanded ∧ True)) ↔
      true = true ∧ t = sourceRender b s s.chatAt s.expanded true
    rw [targetAtom_inj, atomSet_inj]
    simp only [and_true, true_and]
    constructor
    · rintro ⟨⟨hs,hr⟩,ha,he⟩
      exact (complete_render _ _ _ _ _ _).mp ⟨ha,he,hs,hr⟩
    · intro hn
      obtain ⟨ha,he,hs,hr⟩ := (complete_render _ _ _ _ _ _).mpr hn
      exact ⟨⟨hs,hr⟩,ha,he⟩

def nextHolds (b : Bugs) (s t : State P) : Prop :=
  nextChoice.holds (paramHolds b s t) (plainHolds b s t)

theorem next_holds (b : Bugs) (s t : State P) :
    nextHolds b s t ↔ (source b).step s t := by
  change (∃ p : P, (paramHolds b s t .expand p ∨ paramHolds b s t .collapse p) ∨
     paramHolds b s t .ask p) ∨
    ((plainHolds b s t .dock ∨ plainHolds b s t .refreshWithout) ∨ plainHolds b s t .refreshWith) ↔
    ∃ a, sourceGuard s a = true ∧ t = sourceNext b s a
  constructor
  · rintro (⟨p,(h|h)|h⟩|((h|h)|h))
    · exact ⟨.expand p,(param_holds b s t .expand p).mp h⟩
    · exact ⟨.collapse p,(param_holds b s t .collapse p).mp h⟩
    · exact ⟨.ask p,(param_holds b s t .ask p).mp h⟩
    · exact ⟨.dock,(plain_holds b s t .dock).mp h⟩
    · exact ⟨.refreshWithout,(plain_holds b s t .refreshWithout).mp h⟩
    · exact ⟨.refreshWith,(plain_holds b s t .refreshWith).mp h⟩
  · rintro ⟨a,h⟩
    cases a with
    | expand p => exact Or.inl ⟨p, Or.inl (Or.inl ((param_holds b s t .expand p).mpr h))⟩
    | collapse p => exact Or.inl ⟨p, Or.inl (Or.inr ((param_holds b s t .collapse p).mpr h))⟩
    | ask p => exact Or.inl ⟨p, Or.inr ((param_holds b s t .ask p).mpr h)⟩
    | dock => exact Or.inr (Or.inl (Or.inl ((plain_holds b s t .dock).mpr h)))
    | refreshWithout => exact Or.inr (Or.inl (Or.inr ((plain_holds b s t .refreshWithout).mpr h)))
    | refreshWith => exact Or.inr (Or.inr ((plain_holds b s t .refreshWith).mpr h))

def parsedSystem (b : Bugs) : System (State P) where
  initial := initialHolds b
  step := nextHolds b

theorem system_eq (b : Bugs) : parsedSystem (P := P) b = source b := by
  have hi : initialHolds (P := P) b = (source (P := P) b).initial := by
    funext s; exact propext (initial_eq b s)
  have hn : nextHolds (P := P) b = (source (P := P) b).step := by
    funext s t; exact propext (next_holds b s t)
  change System.mk (initialHolds b) (nextHolds b) = _
  rw [hi,hn]


def parsedBehavior (b : Bugs) (σ : Behavior (State P)) : Prop :=
  initialHolds b (σ 0) ∧ ∀ n, nextHolds b (σ n) (σ (n+1)) ∨ vectorSame (σ n) (σ (n+1)) vars

theorem parsed_behavior_eq (b : Bugs) (σ : Behavior (State P)) :
    parsedBehavior b σ ↔ IsBehavior (source b) σ := by
  unfold parsedBehavior IsBehavior StutterStep
  rw [initial_eq]
  simp only [next_holds, vector_eq]
  rfl

-- WF_vars(A) is weak fairness of <A>_vars. ENABLED quantifies a successor
-- satisfying the particular action and CHANGING the parsed vector. A
-- state-preserving RefreshWith is not a fair occurrence.
def parsedOccurrence (b : Bugs) (a : NullaryAction) (s t : State P) : Prop :=
  plainHolds b s t a ∧ ¬ vectorSame s t vars

def parsedEnabled (b : Bugs) (a : NullaryAction) (s : State P) : Prop :=
  ∃ t, parsedOccurrence b a s t

def parsedFair (b : Bugs) (a : NullaryAction) (σ : Behavior (State P)) : Prop :=
  ∀ n, (∀ m, n ≤ m → parsedEnabled b a (σ m)) →
    ∃ m, n ≤ m ∧ parsedOccurrence b a (σ m) (σ (m+1))

theorem parsed_stutter_not_occurrence (b : Bugs) (a : NullaryAction) (s : State P) :
    ¬ parsedOccurrence b a s s := by
  intro h
  exact h.2 ((vector_eq s s).mpr rfl)

theorem refresh_relation (s t : State P) :
    plainHolds fixed s t .refreshWith ↔ BizKitOperationsChatReturns.Refresh s t := by
  rw [plain_holds]
  change true = true ∧ _ ↔ _
  simp [BizKitOperationsChatReturns.Refresh, plainAction]

theorem refresh_occurrence (s t : State P) :
    parsedOccurrence fixed .refreshWith s t ↔
      NonStutter BizKitOperationsChatReturns.Refresh s t := by
  simp only [parsedOccurrence, refresh_relation, vector_eq, NonStutter]

theorem refresh_enabled (s : State P) :
    parsedEnabled fixed .refreshWith s ↔ Enabled BizKitOperationsChatReturns.Refresh s := by
  simp only [parsedEnabled, Enabled, refresh_occurrence]

theorem weak_fair_eq (σ : Behavior (State P)) :
    parsedFair fixed .refreshWith σ ↔ WeakFair BizKitOperationsChatReturns.Refresh σ := by
  simp only [parsedFair, WeakFair, refresh_enabled, refresh_occurrence]

def parsedSpec (x : BehaviorSpec) (b : Bugs) (σ : Behavior (State P)) : Prop :=
  parsedBehavior b σ ∧
    match x.fair with
    | none => True
    | some a => parsedFair b a σ

theorem fair_spec_eq (σ : Behavior (State P)) :
    parsedSpec fairSpec fixed σ ↔ BizKitOperationsChatReturns.Spec σ := by
  change parsedBehavior fixed σ ∧ parsedFair fixed .refreshWith σ ↔ _
  rw [parsed_behavior_eq, weak_fair_eq]
  rfl

theorem unfair_spec_eq (σ : Behavior (State P)) :
    parsedSpec unfairSpec fixed σ ↔ IsBehavior (source fixed) σ := by
  change parsedBehavior fixed σ ∧ True ↔ _
  rw [and_true, parsed_behavior_eq]

def parsedWaiting (b : Bugs) (p : P) (s : State P) : Prop :=
  returns.waiting.holds b noRender s s (placeEnv p)

def parsedReturned (b : Bugs) (p : P) (s : State P) : Prop :=
  returns.returned.holds b noRender s s (placeEnv p)

theorem waiting_eq (b : Bugs) (p : P) (s : State P) :
    parsedWaiting b p s ↔ BizKitOperationsChatReturns.Waiting p s := by
  change (targetAtom s.chatAt = targetAtom (some p) ∧ s.expanded p = true) ∧
    (!s.snapshot) = true ↔ _
  rw [targetAtom_inj]
  simp [BizKitOperationsChatReturns.Waiting, and_assoc]

theorem returned_eq (b : Bugs) (p : P) (s : State P) :
    parsedReturned b p s ↔ BizKitOperationsChatReturns.Returned p s := by
  change (parentAtom s.parent = parentAtom (.panel p) ∨ targetAtom s.chatAt ≠ targetAtom (some p)) ∨
    (!s.expanded p) = true ↔ _
  simp [parentAtom_inj, targetAtom_inj, BizKitOperationsChatReturns.Returned, or_assoc]

-- The ∀ p ∈ Places is semantic quantification over every p of type P,
-- not over a hard-coded list of the fixture's two names.
def parsedReturns (b : Bugs) (σ : Behavior (State P)) : Prop :=
  ∀ p : P, LeadsTo (parsedWaiting b p) (parsedReturned b p) σ

theorem returns_eq (b : Bugs) (σ : Behavior (State P)) :
    parsedReturns b σ ↔ BizKitOperationsChatReturns.Returns σ := by
  simp only [parsedReturns, BizKitOperationsChatReturns.Returns, LeadsTo, waiting_eq, returned_eq]

theorem parsed_spec_returns (σ : Behavior (State P)) (h : parsedSpec fairSpec fixed σ) :
    parsedReturns fixed σ :=
  (returns_eq fixed σ).mpr (BizKitOperationsChatReturns.spec_returns σ ((fair_spec_eq σ).mp h))

-- The original state predicates are independently obtained from their
-- admitted formulas. TypeOK is satisfied on the typed carrier by construction.
def stateFormula (f : Formula false []) (s : State P) : Prop :=
  f.holds fixed noRender s s (emptyEnv P)

theorem typed_typeOK (s : State P) : stateFormula typeOK s := by
  change (((((places (targetAtom s.chatAt) || decide (targetAtom s.chatAt = Atom.absent)) = true ∧
    (∀ x, atomSet s.expanded x = true → places x = true)) ∧ (true = true)) ∧
    (∀ x, atomSet s.slots x = true → places x = true)) ∧
    (places (parentAtom s.parent) || (decide (parentAtom s.parent = Atom.tile) ||
      decide (parentAtom s.parent = Atom.detached))) = true) ∧ (true = true)
  have ha : (places (targetAtom s.chatAt) || decide (targetAtom s.chatAt = Atom.absent)) = true := by
    cases s.chatAt <;> rfl
  have hp : (places (parentAtom s.parent) || (decide (parentAtom s.parent = Atom.tile) ||
      decide (parentAtom s.parent = Atom.detached))) = true := by cases s.parent <;> rfl
  have hs (es : P → Bool) : ∀ x, atomSet es x = true → places x = true := by
    intro x h; cases x <;> simp [places, atomSet] at *
  exact ⟨⟨⟨⟨⟨ha,hs _⟩,rfl⟩,hs _⟩,hp⟩,rfl⟩

/-- Raw valuations of the admitted, many-sorted value universe. In
    particular an atom-valued field is NOT assumed to have the correct
    particular sentinel domain, and an atom set may contain sentinels. -/
abbrev RawValuation (P : Type) := (f : Field) → Val P f.sort

def rawTypeOK (v : RawValuation P) : Prop :=
  let target : Atom P := v .chatAt
  let par : Atom P := v .parent
  (places target || decide (target = Atom.absent)) = true ∧
  (∀ x, v .expanded x = true → places x = true) ∧
  (∀ x, v .slots x = true → places x = true) ∧
  (places par ||
    (decide (par = Atom.tile) || decide (par = Atom.detached))) = true

theorem encode_typeOK (s : State P) : rawTypeOK (Field.get s) := by
  have h := typed_typeOK s
  rcases h with ⟨⟨⟨⟨⟨ha,he⟩,_⟩,hs⟩,hp⟩,_⟩
  exact ⟨ha,he,hs,hp⟩

theorem target_domain_coverage (x : Atom P)
    (h : (places x || decide (x = Atom.absent)) = true) :
    ∃ a : Option P, targetAtom a = x := by
  cases x with
  | absent => exact ⟨none,rfl⟩
  | tile => contradiction
  | detached => contradiction
  | place p => exact ⟨some p,rfl⟩

theorem parent_domain_coverage (x : Atom P)
    (h : (places x || (decide (x = Atom.tile) || decide (x = Atom.detached))) = true) :
    ∃ a : Parent P, parentAtom a = x := by
  cases x with
  | absent => contradiction
  | tile => exact ⟨.tile,rfl⟩
  | detached => exact ⟨.detached,rfl⟩
  | place p => exact ⟨.panel p,rfl⟩

theorem set_domain_coverage (es : Atom P → Bool)
    (h : ∀ x, es x = true → places x = true) :
    ∃ f : P → Bool, atomSet f = es := by
  refine ⟨fun p => es (.place p), ?_⟩
  funext x
  cases x with
  | absent =>
    change false = es Atom.absent
    cases hx : es Atom.absent
    · rfl
    · exact False.elim (Bool.noConfusion (h _ hx))
  | tile =>
    change false = es Atom.tile
    cases hx : es Atom.tile
    · rfl
    · exact False.elim (Bool.noConfusion (h _ hx))
  | detached =>
    change false = es Atom.detached
    cases hx : es Atom.detached
    · rfl
    · exact False.elim (Bool.noConfusion (h _ hx))
  | place p => rfl

theorem valuation_injective (s t : State P) (h : Field.get s = Field.get t) : s = t := by
  apply (state_eq_fields s t).mpr
  exact ⟨(targetAtom_inj _ _).mp (congrFun h Field.chatAt),
    (atomSet_inj _ _).mp (congrFun h Field.expanded),
    congrFun h Field.snapshot,
    (atomSet_inj _ _).mp (congrFun h Field.slots),
    (parentAtom_inj _ _).mp (congrFun h Field.parent),
    congrFun h Field.lost⟩

/-- Every raw valuation satisfying the parsed TypeOK domains has exactly one
    typed representation. This is a carrier result in the admitted sorts,
    not a theorem about the unrestricted TLA+ universe of values. -/
theorem raw_typeOK_exact (v : RawValuation P) :
    rawTypeOK v ↔ ∃ s : State P, Field.get s = v ∧
      ∀ t : State P, Field.get t = v → t = s := by
  constructor
  · rintro ⟨ha,he,hs,hp⟩
    obtain ⟨target,ht⟩ := target_domain_coverage _ ha
    obtain ⟨exp,hExp⟩ := set_domain_coverage _ he
    obtain ⟨slots,hSlots⟩ := set_domain_coverage _ hs
    obtain ⟨par,hPar⟩ := parent_domain_coverage _ hp
    let s : State P := ⟨target,exp,v .snapshot,slots,par,v .lost⟩
    have hEnc : Field.get s = v := by
      funext f
      cases f
      · exact ht
      · exact hExp
      · rfl
      · exact hSlots
      · exact hPar
      · rfl
    exact ⟨s,hEnc,fun t h => valuation_injective t s (h.trans hEnc.symm)⟩
  · rintro ⟨s,hEnc,_⟩
    rw [← hEnc]
    exact encode_typeOK s

theorem raw_slot_sentinel_refused (v : RawValuation P)
    (h : v .slots Atom.absent = true) : ¬ rawTypeOK v := by
  intro hc
  exact Bool.noConfusion (hc.2.2.1 Atom.absent h)

theorem raw_target_tile_refused (v : RawValuation P)
    (h : (v .chatAt : Atom P) = Atom.tile) : ¬ rawTypeOK v := by
  intro hc
  unfold rawTypeOK at hc
  dsimp only at hc
  have ha := hc.1
  rw [h] at ha
  contradiction

theorem parsed_attached (s : State P) (h : SourceInvariant s) : stateFormula chatAttached s := by
  change (!s.lost) = true ∧ parentAtom s.parent ≠ parentAtom (Parent.detached : Parent P)
  simp [h.1, parentAtom_inj, h.2.1]

theorem parsed_no_orphan (s : State P) (h : SourceInvariant s) : stateFormula noOrphanSlot s := by
  change ∀ x, atomSet s.slots x = true → decide (x = targetAtom s.chatAt) = true
  intro x hx
  cases x with
  | absent => contradiction
  | tile => contradiction
  | detached => contradiction
  | place p =>
    change s.slots p = true at hx
    rw [h.2.2.1 p hx]
    simp [targetAtom]

theorem parsed_where (s : State P) (h : SourceInvariant s) : stateFormula chatWhereAsked s := by
  change ((targetAtom s.chatAt ≠ targetAtom none ∧
      atomSet s.slots (targetAtom s.chatAt) = true) → parentAtom s.parent = targetAtom s.chatAt) ∧
    ((targetAtom s.chatAt = targetAtom none ∨ !(atomSet s.slots (targetAtom s.chatAt)) = true) →
      parentAtom s.parent = parentAtom Parent.tile)
  cases ha : s.chatAt with
  | none =>
    have hp := h.2.2.2.2 (by intro p he; rw [ha] at he; contradiction)
    simp [targetAtom, atomSet, hp]
  | some p =>
    constructor
    · intro hp
      have hh := h.2.2.2.1 p ha hp.2
      rw [hh]
      rfl
    · intro hh
      apply (parentAtom_inj _ _).mpr
      apply h.2.2.2.2
      intro q hq
      rw [ha] at hq
      have eq : p=q := Option.some.inj hq
      subst q
      rcases hh with hn | hs
      · contradiction
      · change (!s.slots p) = true at hs
        simpa using hs

theorem parsed_safety (σ : Behavior (State P)) (h : parsedBehavior fixed σ) (n : Nat) :
    stateFormula typeOK (σ n) ∧ stateFormula chatAttached (σ n) ∧
    stateFormula chatWhereAsked (σ n) ∧ stateFormula noOrphanSlot (σ n) := by
  have hs := BizKitOperationsChatReturns.safety_along_behavior σ ((parsed_behavior_eq fixed σ).mp h) n
  exact ⟨typed_typeOK _, parsed_attached _ hs, parsed_where _ hs, parsed_no_orphan _ hs⟩

-- Controls on actual interpreted temporal syntax, not just the older twin.
theorem unfair_counterexample :
    parsedSpec unfairSpec fixed BizKitOperationsChatReturns.Controls.unfair ∧
    ¬ parsedReturns fixed BizKitOperationsChatReturns.Controls.unfair :=
  ⟨(unfair_spec_eq _).mpr BizKitOperationsChatReturns.Controls.unfair_behavior,
    fun h => BizKitOperationsChatReturns.Controls.unfair_not_returns ((returns_eq fixed _).mp h)⟩

theorem healthy_stutter :
    parsedSpec fairSpec fixed (fun _ => (sourceInit : State Bool)) := by
  apply (fair_spec_eq _).mpr
  exact ⟨BizKitOperationsChatReturns.Controls.healthy_stutter_behavior,
    BizKitOperationsChatReturns.Controls.healthy_stutter_fair⟩

-- The nullary part of Next does not disappear for empty Places.
theorem empty_places_refresh (s : State Empty) :
    nextHolds fixed s (sourceNext fixed s .refreshWith) := by
  exact (next_holds _ _ _).mpr ⟨.refreshWith,rfl,rfl⟩

end BizKitOperationsChatTlaSemantics

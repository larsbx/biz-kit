import BizKitQuintAssistantBodyBinding

/-! Relational correspondence for the closed typed Quint fragment. No
    finite bound on either Int counter, no finite trace assumption, and
    no loss of the source label in this relation. -/
namespace BizKitQuintAssistantBodySemantics
open BizKitAssistantEffects
open BizKitAssistantEffectsCorrespondence
open BizKitQuintAssistantBodyAST
open BizKitQuintAssistantBodyBinding
open BizKitQuintAssistantBoundary (choices Choice selectedSystem selectedStep
  boundaryObligation boundaryWitness selected_safe selected_witness selected_control)
open BizKitRestrictedSemantics (System Certificate Reachable)

def embed (q : QState) : ZState :=
  let s := q.data
  { live := s.live
    answer := ⟨s.answer.active,s.answer.who,s.answer.sel,s.answer.seen,(s.answer.rounds : Int)⟩
    shown := s.shown
    prefilled := s.prefilled
    appended := (s.appended : Int)
    leaked := s.leaked
    unverified := s.unverified
    stale := s.stale
    unsigned := s.unsigned
    refused := s.refused
    label := q.label }

def decode (s : ZState) : QState :=
  ⟨{ live := s.live
     answer := ⟨s.answer.active,s.answer.who,s.answer.sel,s.answer.seen,s.answer.rounds.toNat⟩
     shown := s.shown
     prefilled := s.prefilled
     appended := s.appended.toNat
     leaked := s.leaked
     unverified := s.unverified
     stale := s.stale
     unsigned := s.unsigned
     refused := s.refused }, s.label⟩

def Nonnegative (s : ZState) : Prop := 0 ≤ s.answer.rounds ∧ 0 ≤ s.appended

@[simp] theorem decode_embed (s : QState) : decode (embed s) = s := by
  rcases s with ⟨⟨_,⟨_,_,_,_,_⟩,_,_,_,_,_,_,_,_⟩,_⟩
  rfl

theorem embed_nonnegative (s : QState) : Nonnegative (embed s) :=
  ⟨Int.natCast_nonneg _, Int.natCast_nonneg _⟩

theorem embed_decode (s : ZState) (h : Nonnegative s) : embed (decode s) = s := by
  obtain ⟨hr,ha⟩ := h
  rcases s with ⟨_,⟨_,_,_,_,_⟩,_,_,_,_,_,_,_,_,_⟩
  dsimp only at hr ha
  simp only [embed, decode, Int.toNat_of_nonneg hr, Int.toNat_of_nonneg ha]

theorem embed_inj (a b : QState) : embed a = embed b ↔ a = b := by
  constructor
  · intro h
    simpa only [decode_embed] using congrArg decode h
  · intro h; rw [h]

theorem nonnegative_image (s : ZState) : Nonnegative s ↔ ∃ q, s = embed q := by
  constructor
  · intro h
    exact ⟨decode s, (embed_decode s h).symm⟩
  · rintro ⟨q,rfl⟩
    exact embed_nonnegative q

-- Denote actual extracted helper expressions on every member of each
-- checked finite carrier; these are the functions used by all action calls.
theorem reads_eq (who : Person) (w : Ws) : program.helpers.reads who w = acl who w := by
  cases who <;> cases w <;> rfl

theorem tasksIn_eq (w : Ws) : program.helpers.tasksIn w = inWorkspace w := by
  cases w <;> rfl

theorem home_eq (t : Task) : program.helpers.home t = taskHome t := by
  cases t <;> rfl

theorem helpers_eq : program.helpers = ⟨acl,inWorkspace,taskHome⟩ := by
  change Helpers.mk program.helpers.reads program.helpers.tasksIn program.helpers.home = _
  rw [show program.helpers.reads = acl from funext (fun who => funext (reads_eq who)),
      show program.helpers.tasksIn = inWorkspace from funext tasksIn_eq,
      show program.helpers.home = taskHome from funext home_eq]

-- The admitted operators are extensional, not representation comparisons.
theorem set_equality (a b : TSet) : EqSort.test .tasks a b = true ↔ a = b := by
  simp only [EqSort.test, Bool.and_eq_true, beq_iff_eq]
  constructor
  · rintro ⟨h1,h2⟩
    funext t
    cases t
    · exact h1
    · exact h2
  · intro h; rw [h]; exact ⟨rfl,rfl⟩

theorem subset_semantics (a b : TSet) :
    setSubset a b = true ↔ ∀ t, a t = true → b t = true :=
  BizKitAssistantEffectsCorrespondence.subset_semantics a b

private theorem round_lt (n : Nat) :
    decide ((n : Int) < 3) = decide (n < 3) := by
  apply Bool.eq_iff_iff.mpr
  simp only [decide_eq_true_eq]
  omega

theorem init_run_eq :
    program.runInit = (true,embed ⟨sourceInit,"init"⟩) := by rfl

-- Convenient projection equalities avoid unfolding the helper ASTs while
-- proving the action bodies. The helper equations above are used instead.
private theorem prog_ask : program.ask = askAST := rfl
private theorem prog_tool : program.tool = toolAST := rfl
private theorem prog_finish : program.finish = finishAST := rfl
private theorem prog_revoke : program.revoke = revokeAST := rfl
private theorem prog_prefill : program.prefill = prefillAST := rfl
private theorem prog_sign : program.sign = signAST := rfl

/-- For each action, BOTH its enablement and all eleven post-state values
    are equal to the reviewed labelled transition, on every nonnegative
    valuation and for both values of GUARDED. -/
theorem runAction_eq (g : Bool) (s : QState) (a : Action) :
    program.runAction g (embed s) a =
      (sourceGuard s.data a, embed ⟨sourceNext g s.data a, sourceLabel s.data a⟩) := by
  cases a <;> cases g <;>
    simp [Program.runAction, prog_ask, prog_tool, prog_finish, prog_revoke,
      prog_prefill, prog_sign, helpers_eq, askAST, toolAST, finishAST, revokeAST,
      prefillAST, signAST, Body.run, Updates.eval, frame, Expr.ref, Expr.state,
      Expr.project, Expr.eval, answerField, liveAt, useLocal, AnswerField.get,
      AnswerField.set, Field.get, EqSort.test, embed, BizKitQuintAssistantBodyAST.bind,
      sourceGuard, sourceNext, sourceLabel, setSubset, subset, empty, Bool.and_assoc]
  all_goals
    first
    | rfl
    | constructor
      · change (s.data.answer.active && decide ((s.data.answer.rounds : Int) < 3)) =
          (s.data.answer.active && decide (s.data.answer.rounds < 3))
        rw [round_lt]
      · exact ⟨rfl,rfl⟩

theorem action_holds (g : Bool) (s : QState) (z : ZState) (a : Action) :
    program.runAction g (embed s) a = (true,z) ↔
      sourceGuard s.data a = true ∧ z = embed ⟨sourceNext g s.data a, sourceLabel s.data a⟩ := by
  rw [runAction_eq]
  simp only [Prod.mk.injEq, eq_comm (a := embed _)]

theorem assignment_eq (g : Bool) (s : QState) (a : Action) (f : Field) :
    f.get (program.runAction g (embed s) a).2 =
      f.get (embed ⟨sourceNext g s.data a, sourceLabel s.data a⟩) := by
  rw [runAction_eq]

/-- The relation on signed source valuations uses the certified nondeterministic
    choices of #502. Choice arguments range over the entire declared carriers
    and the full task powerset, not just committed trace choices. -/
def bodySystem (p : Program) (g : Bool) : System ZState where
  initial z := p.runInit = (true,z)
  step s z := ∃ c ∈ choices, ∃ who w t ids,
    p.runAction g s (c.action who w t ids) = (true,z)

theorem initial_eq (g : Bool) (z : ZState) :
    (bodySystem program g).initial z ↔ z = embed ⟨sourceInit,"init"⟩ := by
  change program.runInit = (true,z) ↔ _
  rw [init_run_eq]
  simp [eq_comm]

theorem step_image (g : Bool) (s : QState) (z : ZState) :
    (bodySystem program g).step (embed s) z ↔
      ∃ t, (selectedSystem g).step s t ∧ z = embed t := by
  constructor
  · rintro ⟨c,hc,who,w,t,ids,h⟩
    obtain ⟨hg,hz⟩ := (action_holds g s z (c.action who w t ids)).mp h
    exact ⟨⟨sourceNext g s.data (c.action who w t ids), sourceLabel s.data (c.action who w t ids)⟩,
      ⟨c,hc,who,w,t,ids,hg,rfl⟩, hz⟩
  · rintro ⟨post,⟨c,hc,who,w,t,ids,hg,hz⟩,rfl⟩
    exact ⟨c,hc,who,w,t,ids,(action_holds g s (embed post) (c.action who w t ids)).mpr
      ⟨hg,congrArg embed hz⟩⟩

theorem labelled_initial_iff (g : Bool) (s : QState) :
    (bodySystem program g).initial (embed s) ↔ (selectedSystem g).initial s := by
  rw [initial_eq, embed_inj]
  rfl

theorem labelled_step_iff (g : Bool) (s t : QState) :
    (bodySystem program g).step (embed s) (embed t) ↔ (selectedSystem g).step s t := by
  rw [step_image]
  constructor
  · rintro ⟨u,hu,he⟩
    have h := (embed_inj t u).mp he
    rwa [h]
  · intro h
    exact ⟨t,h,rfl⟩

-- True closure on integer states, not an assumption from using Nat.
theorem init_nonnegative (g : Bool) {s : ZState} (h : (bodySystem program g).initial s) :
    Nonnegative s := by
  rw [(initial_eq g s).mp h]
  exact embed_nonnegative _

theorem action_nonnegative (g : Bool) (s : ZState) (a : Action) (h : Nonnegative s) :
    Nonnegative (program.runAction g s a).2 := by
  rw [← embed_decode s h, runAction_eq]
  exact embed_nonnegative _

theorem step_nonnegative (g : Bool) {s t : ZState}
    (h : Nonnegative s) (hs : (bodySystem program g).step s t) : Nonnegative t := by
  obtain ⟨c,_,who,w,task,ids,he⟩ := hs
  have closed := action_nonnegative g s (c.action who w task ids) h
  rw [he] at closed
  exact closed

theorem reachable_nonnegative (g : Bool) {s : ZState}
    (h : Reachable (bodySystem program g) s) : Nonnegative s := by
  induction h with
  | initial hi => exact init_nonnegative g hi
  | step _ hs ih => exact step_nonnegative g ih hs

/-- Both directions of arbitrary finite histories, preserving the exact
    source label and integer valuation. The forward direction rules out
    additional reachable source states, including negative counters. -/
theorem reachable_image (g : Bool) (z : ZState) :
    Reachable (bodySystem program g) z ↔
      ∃ s, Reachable (selectedSystem g) s ∧ z = embed s := by
  constructor
  · intro h
    induction h with
    | initial hi =>
      exact ⟨⟨sourceInit,"init"⟩,.initial rfl,(initial_eq g _).mp hi⟩
    | step _ hs ih =>
      obtain ⟨s,hr,he⟩ := ih
      rw [he] at hs
      obtain ⟨t,ht,hz⟩ := (step_image g s _).mp hs
      exact ⟨t,.step hr ht,hz⟩
  · rintro ⟨s,hs,rfl⟩
    induction hs with
    | initial hi => exact .initial ((labelled_initial_iff g _).mpr hi)
    | step _ ht ih => exact .step ih ((labelled_step_iff g _ _).mpr ht)

def intObligation (s : ZState) : Prop :=
  s.leaked = false ∧ s.unverified = false ∧ s.stale = false ∧ s.unsigned = false ∧ s.answer.rounds ≤ 3

def intWitness (s : ZState) : Prop := ¬ s.appended > 0

theorem obligation_eq (s : QState) : intObligation (embed s) ↔ boundaryObligation s := by
  rw [BizKitQuintAssistantBoundary.boundaryObligation_eq]
  simp only [intObligation, embed, SourceInvariant, and_congr_right_iff]
  intros
  omega

theorem witness_eq (s : QState) : intWitness (embed s) ↔ boundaryWitness s := by
  change (¬ (s.data.appended : Int) > 0) ↔ ¬ s.data.appended > 0
  omega

theorem body_safe {s : ZState} (h : Reachable (bodySystem program true) s) : intObligation s := by
  obtain ⟨q,hq,rfl⟩ := (reachable_image true s).mp h
  exact (obligation_eq q).mpr (selected_safe hq)

theorem body_witness : ∃ s, Reachable (bodySystem program true) s ∧ ¬ intWitness s := by
  obtain ⟨q,hq,hw⟩ := selected_witness
  exact ⟨embed q,(reachable_image true _).mpr ⟨q,hq,rfl⟩, fun h => hw ((witness_eq q).mp h)⟩

theorem body_control : ∃ s, Reachable (bodySystem program false) s ∧ ¬ intObligation s := by
  obtain ⟨q,hq,hw⟩ := selected_control
  exact ⟨embed q,(reachable_image false _).mpr ⟨q,hq,rfl⟩, fun h => hw ((obligation_eq q).mp h)⟩

end BizKitQuintAssistantBodySemantics

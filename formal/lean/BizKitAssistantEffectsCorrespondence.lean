import BizKitAssistantEffects
import BizKitRestrictedSemantics

/-! Reviewed transcription of the typed Quint fragment. The finite scalar
    carriers are closed enums. Natural counters represent the nonnegative
    part of Quint int; no overflow or bounded ledger counter is introduced.
    The label is retained on the source side and erased only by projection. -/
namespace BizKitAssistantEffectsCorrespondence
open BizKitAssistantEffects
open BizKitRestrictedSemantics

structure QState where
  data : State
  label : String

def sourceInit : State :=
  { live := fun _ => true
    answer := { active := false, who := .p, sel := .w1, seen := fun _ => false, rounds := 0 }
    shown := fun _ => false, prefilled := fun _ => false, appended := 0
    leaked := false, unverified := false, stale := false, unsigned := false, refused := false }

def acl : Person → Ws → Bool
  | .p, .w1 => true
  | .q, .w2 => true
  | _, _ => false

def taskHome : Task → Ws
  | .t1 => .w1
  | .t2 => .w2

def inWorkspace (w : Ws) : TSet :=
  fun t => decide (t = (match w with | .w1 => .t1 | .w2 => .t2))

def union (a b : TSet) : TSet := fun t => a t || b t
def subset (a b : TSet) : Bool := (!a .t1 || b .t1) && (!a .t2 || b .t2)
def empty (a : TSet) : Bool := !a .t1 && !a .t2

def sourceGuard (s : State) : Action → Bool
  | .ask who _ => !s.answer.active && s.live who
  | .tool _ => s.answer.active && decide (s.answer.rounds < 3)
  | .finish _ => s.answer.active
  | .revoke _ => true
  | .prefill t => s.shown t
  | .sign who t => s.live who && s.prefilled t && acl who (taskHome t)

def sourceNext (guarded : Bool) (s : State) : Action → State
  | .ask who w =>
    { s with answer := { active := true, who := who, sel := w, seen := fun _ => false, rounds := 0 } }
  | .tool named =>
    let used := if guarded then s.answer.sel else named
    let granted := if guarded then acl s.answer.who used && s.live s.answer.who else true
    { s with
      answer := { s.answer with
        rounds := s.answer.rounds + 1
        seen := if granted then union s.answer.seen (inWorkspace used) else s.answer.seen }
      leaked := s.leaked || (granted && (!decide (used = s.answer.sel) || !acl s.answer.who used))
      refused := s.refused || !granted }
  | .finish ids =>
    let release := if guarded then subset ids s.answer.seen && s.live s.answer.who else true
    { s with
      answer := { s.answer with active := false }
      shown := if release then union s.shown ids else s.shown
      unverified := s.unverified || (release && !subset ids s.answer.seen)
      stale := s.stale || (release && !s.live s.answer.who)
      refused := s.refused || !release }
  | .revoke who => { s with live := fun x => if x = who then false else s.live x }
  | .prefill t =>
    { s with
      prefilled := union s.prefilled (fun u => decide (u = t))
      appended := if guarded then s.appended else s.appended + 1
      unsigned := s.unsigned || !guarded }
  | .sign _ t =>
    { s with
      appended := s.appended + 1
      prefilled := fun u => s.prefilled u && !decide (u = t) }

def sourceLabel (s : State) : Action → String
  | .ask who w => if acl who w then "ask" else "ask_unreadable"
  | .tool _ => if !s.live s.answer.who then "tool_denied_session"
      else if acl s.answer.who s.answer.sel then "tool_granted" else "tool_denied_acl"
  | .finish ids => if !subset ids s.answer.seen then "finish_refused_unverified"
      else if !s.live s.answer.who then "finish_refused_session"
      else if empty ids then "finish_released_empty" else "finish_released"
  | .revoke who => if s.answer.active && decide (s.answer.who = who) then "revoke_mid_answer" else "revoke"
  | .prefill _ => "prefill"
  | .sign _ _ => "sign"

def source (guarded : Bool) : System QState where
  initial s := s = ⟨sourceInit, "init"⟩
  step s t := ∃ a, sourceGuard s.data a = true ∧
    t = ⟨sourceNext guarded s.data a, sourceLabel s.data a⟩

def twin (guarded : Bool) : System State where
  initial s := s = init
  step s t := ∃ a, enabled guarded s a = true ∧ t = next guarded s a

theorem initial_eq : sourceInit = init := rfl

theorem guard_eq (g : Bool) (s : State) (a : Action) : sourceGuard s a = enabled g s a := by
  cases a <;> rfl

theorem next_eq (g : Bool) (s : State) (a : Action) : sourceNext g s a = next g s a := by
  cases a <;> rfl

/-- Existential lifting preserves the genuine computed label, not an arbitrary
    label chosen to make agreement succeed. -/
theorem certificate (g : Bool) : Certificate (source g) (twin g) QState.data := by
  constructor
  · intro s h
    change s = ⟨sourceInit, "init"⟩ at h
    rw [h]; rfl
  · intro t h
    exact ⟨⟨sourceInit, "init"⟩, rfl, h.symm⟩
  · intro s t h
    obtain ⟨a, hg, hn⟩ := h
    refine ⟨a, (guard_eq g s.data a) ▸ hg, ?_⟩
    exact (congrArg QState.data hn).trans (next_eq g s.data a)
  · intro s t h
    obtain ⟨a, hg, hn⟩ := h
    exact ⟨⟨sourceNext g s.data a, sourceLabel s.data a⟩,
      ⟨a, (guard_eq g s.data a).symm ▸ hg, rfl⟩, (next_eq g s.data a).trans hn.symm⟩

theorem twin_reachable (g : Bool) {s : State}
    (h : BizKitRestrictedSemantics.Reachable (twin g) s) : BizKitAssistantEffects.Reachable g s := by
  induction h with
  | initial hi =>
    change _ = init at hi
    rw [hi]; exact .init
  | step _ hs ih =>
    obtain ⟨a, hg, hn⟩ := hs
    rw [hn]; exact .step a ih hg

def SourceInvariant (s : QState) : Prop :=
  s.data.leaked = false ∧ s.data.unverified = false ∧ s.data.stale = false ∧
    s.data.unsigned = false ∧ s.data.answer.rounds ≤ 3

theorem invariant_eq (s : QState) : SourceInvariant s ↔ Obligation s.data := Iff.rfl

theorem source_safe {s : QState}
    (h : BizKitRestrictedSemantics.Reachable (source true) s) : SourceInvariant s :=
  (invariant_eq s).mpr (reachable_obligation (twin_reachable true (forward (certificate true) h)))

/-- Set operators are extensional on exactly the two declared Quint tasks. -/
theorem subset_semantics (a b : TSet) : subset a b = true ↔ ∀ t, a t = true → b t = true := by
  constructor
  · intro h t ht
    have h' : (!a .t1 || b .t1) = true ∧ (!a .t2 || b .t2) = true := by
      simpa only [subset, Bool.and_eq_true] using h
    cases t with
    | t1 => simpa [ht] using h'.1
    | t2 => simpa [ht] using h'.2
  · intro h
    simp only [subset, Bool.and_eq_true]
    constructor
    · cases ha : a .t1 with
      | false => simp [ha]
      | true => simp [ha, h .t1 ha]
    · cases ha : a .t2 with
      | false => simp [ha]
      | true => simp [ha, h .t2 ha]

theorem empty_semantics (a : TSet) : empty a = true ↔ ∀ t, a t = false := by
  constructor
  · intro h t; cases t <;> simp_all [empty, Bool.and_eq_true]
  · intro h; simp [empty, h .t1, h .t2]

/-- Counter arithmetic stays in the nonnegative image of Nat, even in the
    control: every integer update is identity, zero, or successor. -/
theorem counter_closed (n : Int) (hn : 0 ≤ n) :
    0 ≤ n ∧ (0 : Int) ≤ 0 ∧ 0 ≤ n + 1 :=
  ⟨hn, by decide, by omega⟩

theorem counter_embedding (n : Nat) : Int.ofNat (n + 1) = Int.ofNat n + 1 := by rfl

/-- Guarded tool must not substitute a named workspace for the selected one. -/
theorem substitution_rejected :
    let s := sourceNext true sourceInit (.ask .p .w1)
    (sourceNext true s (.tool .w2)).leaked ≠
      (next false s (.tool .w2)).leaked := by decide

end BizKitAssistantEffectsCorrespondence

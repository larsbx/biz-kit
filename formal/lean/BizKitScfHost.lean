/-!
# SCF host: granted writes and exact retries (abstract model)

`ScfHost.Router.submit/3` is the one write path of the console, the JSON API
and the MCP tools. This models it over the book's Log: a command carries an
id, its exact bytes (as a digest) and whether it is signed under the
accountant's current grant. An ungranted command is refused; a new id is
appended once; an exact retry (same id, same bytes) returns the original
receipt and appends nothing; the same id with other bytes is refused.

Abstract: signature verification, grant currency, the Log's own admission
rules, persistence and the Elixir refinement are not proved.
-/

namespace BizKitScfHost

structure Command where
  id : Nat
  body : Nat
  granted : Bool
  deriving DecidableEq, Repr

inductive Outcome where
  | appended (receipt : Command)
  | replayed (receipt : Command)
  | refused
  deriving DecidableEq, Repr

/-- The book's Log, oldest first. -/
abbrev Log := List Command

/-- The host's write path. `guarded := false` is the control: it appends without
looking up the id. -/
def submit (log : Log) (c : Command) (guarded : Bool := true) : Log × Outcome :=
  if !c.granted then (log, .refused)
  else if !guarded then (log ++ [c], .appended c)
  else match log.find? (·.id == c.id) with
    | some o => (log, if o = c then .replayed o else .refused)
    | none => (log ++ [c], .appended c)

inductive Reachable (guarded : Bool) : Log → Prop
  | nil : Reachable guarded []
  | step {log} : Reachable guarded log → (c : Command) → Reachable guarded (submit log c guarded).1

/-- Every logged command was granted, and no command id is logged twice. -/
def Obligation (log : Log) : Prop :=
  (∀ c ∈ log, c.granted = true) ∧ (log.map Command.id).Nodup

theorem step_preserves {log : Log} (c : Command) (h : Obligation log) :
    Obligation (submit log c).1 := by
  obtain ⟨hg, hn⟩ := h
  unfold submit
  by_cases hc : c.granted = true
  · simp only [hc, Bool.not_true, Bool.false_eq_true, if_false]
    split
    · exact ⟨hg, hn⟩
    · rename_i hnone
      have hfresh : ∀ x ∈ log, x.id ≠ c.id := by
        intro x hx he
        have := List.find?_eq_none.mp hnone x hx
        simp [he] at this
      refine ⟨?_, ?_⟩
      · intro x hx
        rcases List.mem_append.mp hx with hx | hx
        · exact hg x hx
        · simp at hx; subst hx; exact hc
      · rw [List.map_append, List.nodup_append]
        refine ⟨hn, by simp, ?_⟩
        intro a ha b hb
        simp at hb; subst hb
        obtain ⟨x, hx, rfl⟩ := List.mem_map.mp ha
        exact hfresh x hx
  · simp only [Bool.not_eq_true] at hc
    simp only [hc, Bool.not_false, if_true]
    exact ⟨hg, hn⟩

theorem reachable_obligation {log : Log} (h : Reachable true log) : Obligation log := by
  induction h with
  | nil => exact ⟨by simp, List.nodup_nil⟩
  | step _ c ih => exact step_preserves c ih

/-- An exact retry of an appended command returns its receipt and leaves the Log as it was. -/
theorem exact_retry (log : Log) (c : Command) (h : (submit log c).2 = .appended c) :
    submit (submit log c).1 c = ((submit log c).1, .replayed c) := by
  unfold submit at h ⊢
  by_cases hc : c.granted = true
  · simp only [hc, Bool.not_true, Bool.false_eq_true, if_false] at h ⊢
    split at h
    · split at h <;> simp at h
    · rename_i hnone
      simp [List.find?_append, hnone]
  · simp only [Bool.not_eq_true] at hc
    simp [hc] at h

theorem obligation :
    (∀ {log : Log}, Reachable true log → Obligation log) ∧
    (∀ (log : Log) (c : Command), (submit log c).2 = .appended c →
      submit (submit log c).1 c = ((submit log c).1, .replayed c)) :=
  ⟨reachable_obligation, exact_retry⟩

namespace Instances

def cmd : Command := ⟨1, 7, true⟩

/-- Witness: a granted command is appended, its exact retry replays it, a conflicting
body under its id and an ungranted command are refused; the Log holds it once. -/
theorem witness_reachable :
    Reachable true [cmd] ∧
    submit [cmd] cmd = ([cmd], .replayed cmd) ∧
    (submit [cmd] ⟨1, 8, true⟩).2 = .refused ∧
    (submit [] ⟨2, 7, false⟩).2 = .refused :=
  ⟨by simpa [submit, cmd] using Reachable.step (guarded := true) .nil cmd, by decide, by decide, by decide⟩

/-- Control: without the id lookup, a retry is appended twice. -/
theorem control_violates : Reachable false [cmd, cmd] ∧ ¬ Obligation [cmd, cmd] := by
  refine ⟨?_, ?_⟩
  · have h := Reachable.step (Reachable.step (guarded := false) .nil cmd) cmd
    simpa [submit, cmd] using h
  · intro ⟨_, hn⟩
    simp [cmd] at hn

end Instances

end BizKitScfHost

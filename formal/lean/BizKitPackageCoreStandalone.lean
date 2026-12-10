import Init

/-!
# package_core.standalone: the Lean twin of formal/quint/obligations/package_core_standalone.qnt

The same buyers, products, actions, guards and updates, and the same
obligation: a standalone product is built only while its seller is a member
and with its exact bundle (K1); a buyer installs it only when the lock, every
component, its own entitlement and its own runtime licence check (K2-K5),
which exist only once sold to it; an install permits running only (K6); and
nothing the seller does, lapsing included, removes an install (K7).

`reachable_obligation` proves it for every reachable state of the guarded
system, for histories of any length. `installed_stays` is K7 for any single
step, `install_only_genuine` K2-K5, and `use_runs_only` K6. `Instances`
proves the Quint witness reachable (a buyer runs a product after its seller
lapsed) and the control broken two ways.
`formal/link/lean/PackageCoreStandaloneAgreement.lean` replays the committed
Quint traces through `enabled` and `next` (formal/link stage I6).
-/

namespace BizKitPackageCoreStandalone

inductive Buyer | b1 | b2
  deriving DecidableEq, Repr

inductive Product | p1 | p2
  deriving DecidableEq, Repr

inductive Bundle | exact | «partial»
  deriving DecidableEq, Repr

inductive Lock | «match» | other
  deriving DecidableEq, Repr

inductive Components | genuine | swapped
  deriving DecidableEq, Repr

inductive Ent | own | otherHolder | forged
  deriving DecidableEq, Repr

inductive Lic | own | otherHolder | otherProduct | forged
  deriving DecidableEq, Repr

inductive Use | run | build
  deriving DecidableEq, Repr

structure State where
  active : Bool
  built : Product → Bool
  sold : Buyer → Product → Bool
  installed : Buyer → Product → Bool
  ranAfterLapse : Bool
  violated : Bool

def init : State :=
  { active := true, built := fun _ => false, sold := fun _ _ => false,
    installed := fun _ _ => false, ranAfterLapse := false, violated := false }

inductive Action
  | build (p : Product) (bundle : Bundle)
  | sell (b : Buyer) (p : Product)
  | lapse
  | install (b : Buyer) (p : Product) (lock : Lock) (components : Components) (ent : Ent) (lic : Lic)
  | use (b : Buyer) (p : Product) (u : Use)

/-- A buyer's own entitlement and licence exist only once sold to it. -/
def enabled (s : State) : Action → Bool
  | .install b p _ _ ent lic => (ent != .own || s.sold b p) && (lic != .own || s.sold b p)
  | _ => true

/-- K2-K5: every check passes. -/
def genuine (lock : Lock) (components : Components) (ent : Ent) (lic : Lic) : Bool :=
  lock == .match && components == .genuine && ent == .own && lic == .own

def set2 (f : Buyer → Product → Bool) (b : Buyer) (p : Product) : Buyer → Product → Bool :=
  fun b' p' => (b' == b && p' == p) || f b' p'

def permitted (guarded : Bool) (s : State) (b : Buyer) (p : Product) (u : Use) : Bool :=
  s.installed b p && (u == .run || !guarded)

def next (guarded : Bool) (s : State) : Action → State
  | .build p bundle =>
    { s with built := fun p' => (p' == p && s.active && bundle == .exact) || s.built p' }
  | .sell b p =>
    if s.active && s.built p then { s with sold := set2 s.sold b p } else s
  | .lapse =>
    let after := if guarded then s.installed else fun _ _ => false
    let removed := !guarded && [Buyer.b1, Buyer.b2].any fun b =>
      [Product.p1, Product.p2].any fun p => s.installed b p
    { s with active := false, installed := after, violated := s.violated || removed }
  | .install b p lock components ent lic =>
    if genuine lock components ent lic then
      { s with installed := set2 s.installed b p, violated := s.violated || !s.sold b p }
    else s
  | .use b p u =>
    let ok := permitted guarded s b p u
    { s with
      ranAfterLapse := s.ranAfterLapse || (ok && u == .run && !s.active),
      violated := s.violated || (ok && u != .run) }

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s : State} (a : Action) : Reachable guarded s → enabled s a = true →
      Reachable guarded (next guarded s a)

/-- Quint `obligation`: no rule broken, and every install was sold to its buyer. -/
def Obligation (s : State) : Prop :=
  s.violated = false ∧ ∀ b p, s.installed b p = true → s.sold b p = true

theorem set2_true {f : Buyer → Product → Bool} {b : Buyer} {p : Product} {b' : Buyer}
    {p' : Product} (h : f b' p' = true) : set2 f b p b' p' = true := by
  simp [set2, h]

theorem step_preserves {s : State} (a : Action) (he : enabled s a = true) (h : Obligation s) :
    Obligation (next true s a) := by
  obtain ⟨hv, hi⟩ := h
  cases a with
  | build p bundle => exact ⟨hv, hi⟩
  | sell b p =>
    simp only [next]
    split
    · exact ⟨hv, fun b' p' h' => set2_true (hi b' p' h')⟩
    · exact ⟨hv, hi⟩
  | lapse => exact ⟨by simp [next, hv], fun b p h' => hi b p (by simpa [next] using h')⟩
  | install b p lock components ent lic =>
    simp only [next]
    split
    · rename_i hg
      have hown : ent = .own ∧ lic = .own := by
        cases ent <;> cases lic <;> simp [genuine] at hg <;> exact ⟨rfl, rfl⟩
      have hsold : s.sold b p = true := by
        simp [enabled, hown.1] at he; exact he.1
      refine ⟨by simp [hv, hsold], fun b' p' h' => ?_⟩
      simp only [set2, Bool.or_eq_true, Bool.and_eq_true, beq_iff_eq] at h'
      rcases h' with ⟨rfl, rfl⟩ | h'
      · exact hsold
      · exact hi b' p' h'
    · exact ⟨hv, hi⟩
  | use b p u =>
    refine ⟨?_, hi⟩
    simp only [next, permitted, Bool.not_true, Bool.or_false, hv, Bool.false_or]
    cases u <;> simp

/-- The model theorem: every reachable state of the guarded system satisfies the obligation. -/
theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => exact ⟨rfl, fun _ _ h => by simp [init] at h⟩
  | step a _ he ih => exact step_preserves a he ih

/-- K7, S4: no guarded step, a lapse included, removes an install. -/
theorem installed_stays {s : State} (a : Action) (b : Buyer) (p : Product)
    (h : s.installed b p = true) : (next true s a).installed b p = true := by
  cases a with
  | sell => simp only [next]; split <;> exact h
  | install => simp only [next]; split <;> simp [set2, h]
  | _ => simp [next, h]

/-- K2-K5: a guarded install records a pair only when every check is genuine. -/
theorem install_only_genuine {s : State} (b : Buyer) (p : Product) (lock : Lock)
    (components : Components) (ent : Ent) (lic : Lic)
    (h : (next true s (.install b p lock components ent lic)).installed b p = true)
    (hn : s.installed b p = false) : genuine lock components ent lic = true := by
  simp only [next] at h
  split at h
  · assumption
  · simp [hn] at h

/-- K6: a guarded install permits running only. -/
theorem use_runs_only (s : State) (b : Buyer) (p : Product) (u : Use)
    (h : permitted true s b p u = true) : u = .run := by
  simp [permitted] at h; exact h.2

namespace Instances

/-- Quint `obligationWitness` is violated: p1 is built and sold to b1, b1 installs it, the
seller lapses, and b1 still runs it. -/
theorem witness_reachable : ∃ s, Reachable true s ∧ s.ranAfterLapse = true :=
  ⟨_, .step (.use .b1 .p1 .run) (.step .lapse (.step (.install .b1 .p1 .«match» .genuine .own .own)
      (.step (.sell .b1 .p1) (.step (.build .p1 .exact) .init rfl) rfl) rfl) rfl) rfl, by decide⟩

/-- The control permits using an install to build. -/
theorem control_violates : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step (.use .b1 .p1 .build) (.step (.install .b1 .p1 .«match» .genuine .own .own)
      (.step (.sell .b1 .p1) (.step (.build .p1 .exact) .init rfl) rfl) rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

/-- The control's lapse uninstalls what the seller sold. -/
theorem control_uninstalls : ∃ s, Reachable false s ∧ ¬ Obligation s :=
  ⟨_, .step .lapse (.step (.install .b1 .p1 .«match» .genuine .own .own)
      (.step (.sell .b1 .p1) (.step (.build .p1 .exact) .init rfl) rfl) rfl) rfl,
    fun h => absurd h.1 (by decide)⟩

end Instances

end BizKitPackageCoreStandalone

/-!
# Console sessions: grant, credential and expiry binding (abstract model)

`BizKit.Console.Session` is the session rule of the SCF and procurement
consoles. `open/5` replaces whatever the cookie held with one entry
(grant, expiry, credential); `check/5` answers `{:ok, expires}` only while the
entry's grant and credential equal the host's current ones and `now < expires`;
`close/1` drops the entry. `BizKit.Console.Credential.matches?/2` admits a
token only when its digest is the stored digest.

This models a console as the cookie entry, the host's current grant and
credential (which rotate: a revoked grant or a new login secret), and the log
of admitted requests. The obligation: every admitted request was made under
the grant and credential current at that moment, before the entry's expiry.

Abstract: SHA-256 is modelled as a function `digest` assumed collision-free
only where stated; cookie signing, CSRF, `Plug.Crypto.secure_compare`'s
timing, the clock and the Elixir refinement are not proved.
-/

namespace BizKitConsoleSession

structure Entry where
  grant : Nat
  expires : Nat
  credential : Nat
  deriving DecidableEq, Repr

inductive Check where
  | ok (expires : Nat)
  | expired
  | required
  deriving DecidableEq, Repr

/-- `Session.check/5`. `guarded := false` is the control: it ignores the credential. -/
def check (entry : Option Entry) (grant credential now : Nat) (guarded : Bool := true) : Check :=
  match entry with
  | some e =>
    if e.grant = grant ∧ (!guarded ∨ e.credential = credential) ∧ now < e.expires then .ok e.expires
    else .expired
  | none => .required

/-- An admitted request: the host's grant and credential at that moment, the
entry it was admitted on, and the time. -/
structure Admitted where
  grant : Nat
  credential : Nat
  entry : Entry
  now : Nat
  deriving DecidableEq, Repr

structure State where
  entry : Option Entry
  grant : Nat
  credential : Nat
  admitted : List Admitted
  deriving DecidableEq, Repr

inductive Step where
  /-- `Session.open/5` after a successful login under the current grant and credential. -/
  | login (expires : Nat)
  | close
  /-- The host's grant or credential changes (revocation, rotated secret). -/
  | rotate (grant credential : Nat)
  | request (now : Nat)
  deriving DecidableEq, Repr

/-- A request is logged only when `check` admits it, against the entry it was admitted on. -/
def request (s : State) (guarded : Bool) (now : Nat) : State :=
  match s.entry with
  | some e =>
    if check (some e) s.grant s.credential now guarded = .ok e.expires then
      { s with admitted := s.admitted ++ [⟨s.grant, s.credential, e, now⟩] }
    else s
  | none => s

def step (s : State) (guarded : Bool) : Step → State
  | .login e => { s with entry := some ⟨s.grant, e, s.credential⟩ }
  | .close => { s with entry := none }
  | .rotate g c => { s with grant := g, credential := c }
  | .request now => request s guarded now

def init : State := ⟨none, 0, 0, []⟩

inductive Reachable (guarded : Bool) : State → Prop
  | init : Reachable guarded init
  | step {s} : Reachable guarded s → (a : Step) → Reachable guarded (step s guarded a)

/-- Every admitted request carried the host's then-current grant and credential, before expiry. -/
def Obligation (s : State) : Prop :=
  ∀ a ∈ s.admitted, a.entry.grant = a.grant ∧ a.entry.credential = a.credential ∧ a.now < a.entry.expires

theorem check_ok {entry : Option Entry} {g c now x : Nat} (h : check entry g c now = .ok x) :
    ∃ e, entry = some e ∧ e.grant = g ∧ e.credential = c ∧ now < e.expires ∧ x = e.expires := by
  unfold check at h
  split at h
  · rename_i e
    split at h
    · rename_i hc
      obtain ⟨hg, hcred, hn⟩ := hc
      simp at hcred
      cases h
      exact ⟨e, rfl, hg, hcred, hn, rfl⟩
    · cases h
  · cases h

theorem step_preserves {s : State} (a : Step) (h : Obligation s) : Obligation (step s true a) := by
  cases a with
  | login e => exact h
  | close => exact h
  | rotate g c => exact h
  | request now =>
    simp only [step, request]
    split
    · rename_i e _
      split
      · rename_i hok
        obtain ⟨e', he', hg, hc, hn, _⟩ := check_ok hok
        cases he'
        intro adm hadm
        rcases List.mem_append.mp hadm with hadm | hadm
        · exact h adm hadm
        · simp at hadm; subst hadm
          exact ⟨hg, hc, hn⟩
      · exact h
    · exact h

theorem reachable_obligation {s : State} (h : Reachable true s) : Obligation s := by
  induction h with
  | init => intro a ha; simp [init] at ha
  | step _ a ih => exact step_preserves a ih

/-- After `close`, no request is admitted until the next login. -/
theorem close_denies (s : State) (now : Nat) :
    step (step s true .close) true (.request now) = step s true .close := by
  simp [step, request]

/-- Rotating the credential ends every open session: none is admitted on the old entry. -/
theorem rotate_denies (e : Entry) (g c now : Nat) (h : e.credential ≠ c) :
    check (some e) g c now = .expired ∨ check (some e) g c now = .required := by
  left; simp [check, h]

/-- `Credential.matches?/2`: a token is admitted only when its digest is the stored one;
under a collision-free digest, only one token is. -/
def tokenMatches (digest : Nat → Nat) (token stored : Nat) : Bool := digest token == stored

theorem matches_only (digest : Nat → Nat) (inj : ∀ a b, digest a = digest b → a = b)
    {t u stored : Nat} (ht : tokenMatches digest t stored) (hu : tokenMatches digest u stored) : t = u := by
  simp [tokenMatches] at ht hu
  exact inj t u (ht.trans hu.symm)

theorem obligation :
    (∀ {s : State}, Reachable true s → Obligation s) ∧
    (∀ (s : State) (now : Nat), step (step s true .close) true (.request now) = step s true .close) :=
  ⟨reachable_obligation, close_denies⟩

namespace Instances

/-- Witness: a login, an admitted request, a rotation, a refused request. -/
def trace : State :=
  step (step (step (step init true (.login 10)) true (.request 3)) true (.rotate 0 1)) true (.request 4)

theorem witness_reachable :
    Reachable true trace ∧ trace.admitted.length = 1 := by
  refine ⟨?_, by decide⟩
  exact .step (.step (.step (.step .init _) _) _) _

/-- Control: a check that ignores the credential admits a request on a rotated-away credential. -/
def stale : State :=
  step (step (step init false (.login 10)) false (.rotate 0 1)) false (.request 4)

theorem control_violates : Reachable false stale ∧ ¬ Obligation stale := by
  refine ⟨.step (.step (.step .init _) _) _, ?_⟩
  intro h
  have := h ⟨0, 1, ⟨0, 10, 0⟩, 4⟩ (by decide)
  simp at this

end Instances

end BizKitConsoleSession

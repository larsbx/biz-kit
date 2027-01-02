import Init

/-!
N4, one buyer and one actor after bootstrap. A key is (seller id, fingerprint).
List position, starting at one, denotes the signed epoch. Receipt identity
abstracts the entire signed purchase including its holder, actor and lock.
The two external verdicts include canonical decoding, authentic signatures,
actor binding, policy and (for a move) feed validation. No global clock or
oracle for the latest certificate is available to the buyer.
-/
namespace BizKitStorefrontRotation

abbrev Key := Nat × Nat
abbrev Receipt := Key × Nat

structure Buyer where
  history : List Key
  evidence : List Receipt
  installed : List Receipt

structure Offer where
  epoch : Nat
  rows : List Key
  signer : Key
  verified : Bool

def advance (s : Buyer) (c : Offer) : Option Buyer :=
  if c.verified = true ∧ c.epoch = c.rows.length ∧
      s.history.length < c.epoch ∧ c.rows.take s.history.length = s.history ∧
      c.rows.getLast? = some c.signer ∧
      (c.rows.map Prod.fst).Nodup ∧ (c.rows.map Prod.snd).Nodup then
    some { s with history := c.rows }
  else none

def Extends (s t : Buyer) : Prop :=
  s.history.length < t.history.length ∧
  t.history.take s.history.length = s.history ∧
  (t.history.map Prod.fst).Nodup ∧ (t.history.map Prod.snd).Nodup ∧
  t.evidence = s.evidence ∧ t.installed = s.installed

theorem obligation (s t : Buyer) (c : Offer) (h : advance s c = some t) :
    Extends s t := by
  unfold advance at h
  split at h
  · rename_i ok
    obtain ⟨_, size, lt, initial, _, ids, keys⟩ := ok
    have eq := Option.some.inj h
    subst t
    rw [size] at lt
    exact ⟨lt, initial, ids, keys, rfl, rfl⟩
  · cases h

theorem transitive {s t u : Buyer} (a : Extends s t) (b : Extends t u) :
    Extends s u := by
  obtain ⟨lt, st, _, _, es, is₁⟩ := a
  obtain ⟨gt, tu, ids, keys, et, is₂⟩ := b
  refine ⟨Nat.lt_trans lt gt, ?_, ids, keys, et.trans es, is₂.trans is₁⟩
  have ab := List.prefix_iff_eq_take.mpr st.symm
  have bc := List.prefix_iff_eq_take.mpr tu.symm
  exact (List.prefix_iff_eq_take.mp (List.IsPrefix.trans ab bc)).symm

/-- Even an intermediate row that was never the local head is retained. -/
theorem retains_skipped {s t : Buyer} (h : Extends s t) (k : Key)
    (mem : k ∈ s.history) : k ∈ t.history := by
  have same := h.2.1
  rw [← same] at mem
  exact List.mem_of_mem_take mem

/-- Every key added by any later extension differs from every earlier row
    under both projections, even if neither key was individually pinned. -/
theorem no_reuse {s t : Buyer} (h : Extends s t) (old fresh : Key)
    (a : old ∈ s.history) (b : fresh ∈ t.history.drop s.history.length) :
    old.1 ≠ fresh.1 ∧ old.2 ≠ fresh.2 := by
  obtain ⟨_, same, ids, keys, _, _⟩ := h
  have parts := List.take_append_drop s.history.length t.history
  rw [same] at parts
  rw [← parts, List.map_append, List.nodup_append] at ids keys
  exact ⟨ids.2.2 old.1 (List.mem_map_of_mem (f := Prod.fst) a)
      fresh.1 (List.mem_map_of_mem (f := Prod.fst) b),
    keys.2.2 old.2 (List.mem_map_of_mem (f := Prod.snd) a)
      fresh.2 (List.mem_map_of_mem (f := Prod.snd) b)⟩

def record (s : Buyer) (r : Receipt) (verified : Bool) : Buyer :=
  if verified = true ∧ s.history.getLast? = some r.1 then
    { s with evidence := r :: s.evidence }
  else s

def install (s : Buyer) (r : Receipt) : Buyer :=
  if r ∈ s.evidence then { s with installed := r :: s.installed } else s

theorem no_new_retired (s : Buyer) (r : Receipt) (verified : Bool)
    (old : s.history.getLast? ≠ some r.1) (unknown : r ∉ s.evidence) :
    install (record s r verified) r = s := by
  simp [record, install, old, unknown]

theorem preserves_purchase {s t : Buyer} (h : Extends s t) (r : Receipt)
    (paid : r ∈ s.evidence) : r ∈ (install t r).installed := by
  have saved : r ∈ t.evidence := by
    rw [h.2.2.2.2.1]
    exact paid
  simp [install, saved]

theorem installs_persist (s : Buyer) (r prior : Receipt) (h : prior ∈ s.installed) :
    prior ∈ (install s r).installed := by
  unfold install
  split
  · simp [h]
  · exact h

def genesis : Buyer := ⟨[(1, 11)], [], []⟩
def middle : Offer := ⟨2, [(1, 11), (2, 22)], (2, 22), true⟩
def latest : Offer := ⟨3, [(1, 11), (2, 22), (3, 33)], (3, 33), true⟩
def paid : Receipt := ((1, 11), 7)
def saved := record genesis paid true
def caughtUp : Buyer := { saved with history := latest.rows }

theorem witness :
    (advance saved latest).isSome = true ∧
    (2, 22) ∈ caughtUp.history ∧
    paid ∈ (install caughtUp paid).installed ∧
    (advance caughtUp middle).isSome = false := by decide

/-- A legitimate prefix cannot reveal the unseen last rotation. -/
theorem partition :
    (advance genesis middle).isSome = true ∧ middle.epoch < latest.epoch ∧
    latest.rows.take middle.epoch = middle.rows := by decide

def loose (s : Buyer) (c : Offer) : Buyer :=
  if c.verified then { s with history := c.rows } else s

theorem control :
    (loose caughtUp middle).history.length < caughtUp.history.length ∧
    (advance caughtUp middle).isSome = false ∧
    (advance genesis { latest with rows := [(1, 11), (3, 33)] }).isSome = false ∧
    (advance genesis { latest with rows := [(1, 11), (2, 11), (3, 33)] }).isSome = false ∧
    (advance genesis { latest with rows := [(1, 12), (2, 22), (3, 33)] }).isSome = false := by
  decide

end BizKitStorefrontRotation

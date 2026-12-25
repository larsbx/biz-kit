import BizKitDispatchCoreAssignments
import BizKitDispatchAssignmentsV1

/-!
# The approved document says what the Dispatch model says

`BizKitDispatchAssignmentsV1.spec` is generated from the document a person reads
(apps/dispatch_core/priv/spec/assignments.json). `BizKitDispatchCoreAssignments.domain` was
written by hand, before the format existed. `same_verdicts`: no history tells them apart, so
what is proved of the one (`reachable_obligation`, `indexed_satisfies`) speaks of the other.
-/

namespace BizKitDispatchAssignmentsWritten
open BizKitDomainSpec
open BizKitDomainSpecV1 (agree exactly put)
open BizKitDispatchCoreAssignments (Holds Row Grant Status Thing moves)

abbrev written := BizKitDispatchAssignmentsV1.spec.domain
abbrev byHand := BizKitDispatchCoreAssignments.domain true

/-- How the model's numbers are written: any way that keeps them apart. Governance signs with a
key that is no dispatcher's, which the host's key fence sees to. -/
structure Names where
  name : Nat → String
  inj : ∀ {a b}, name a = name b → a = b
  gov : String
  gov_ne : ∀ n, name n ≠ gov
  /-- The dispatcher id a grant carries, which nothing reads. -/
  who : String

variable (N : Names)

def actor : BizKitDispatchCoreAssignments.Actor → BizKitDomainSpecV1.Actor
  | .governance => ⟨["governance"], N.gov, N.gov⟩
  | .key k p => ⟨[], N.name k, N.name p⟩

def res : BizKitDispatchCoreAssignments.Res → String
  | .dispatcher => "dispatcher" | .assignment => "assignment"

def act : BizKitDispatchCoreAssignments.Act → String
  | .grant => "grant" | .plan => "plan" | .activate => "activate" | .complete => "complete"
  | .cancel => "cancel" | .unknown => "unknown"

def status : Status → String
  | .planned => "PLANNED" | .active => "ACTIVE" | .completed => "COMPLETED"
  | .cancelled => "CANCELLED"

def grantFields (t k p : Nat) : BizKitDomainSpecV1.Fields :=
  [("tenant_id", N.name t), ("key_id", N.name k), ("dispatcher_id", N.who), ("pubkey", N.name p)]

def maybe (f : String) (v : Option Nat) : BizKitDomainSpecV1.Fields :=
  (v.map fun n => (f, N.name n)).toList

def planFields (t id l : Nat) (h : Holds) : BizKitDomainSpecV1.Fields :=
  [("tenant_id", N.name t), ("assignment_id", N.name id), ("load_id", N.name l),
    ("operator_id", N.name h.operator)] ++ maybe N "vehicle_id" h.vehicle ++
    maybe N "trailer_id" h.trailer

def input : BizKitDispatchCoreAssignments.In → BizKitDomainSpecV1.In
  | .grant t k p => ⟨grantFields N t k p, none⟩
  | .plan t id l h => ⟨planFields N t id l h, none⟩
  | .move t id v => ⟨[("tenant_id", N.name t), ("assignment_id", N.name id)], some v⟩

def request (r : BizKitDispatchCoreAssignments.Req) : BizKitDomainSpecV1.Req :=
  ⟨actor N r.actor, res r.res, act r.act, input N r.input⟩

def grantRecord (g : Grant) : BizKitDomainSpecV1.Record := ⟨grantFields N g.tenant g.key g.pub, "GRANTED", 0⟩
def rowRecord (r : Row) : BizKitDomainSpecV1.Record :=
  ⟨planFields N r.tenant r.id r.load r.holds, status r.status, r.version⟩

def state (s : BizKitDispatchCoreAssignments.State) : BizKitDomainSpecV1.State := fun n =>
  if n = "dispatcher" then s.grants.map (grantRecord N)
  else if n = "assignment" then s.rows.map (rowRecord N) else []

/-! ## Reading the fields back -/

@[simp] theorem name_beq (a b : Nat) : (N.name a == N.name b) = (a == b) := by
  rw [Bool.eq_iff_iff]; simp; exact ⟨N.inj, congrArg _⟩

@[simp] theorem name_eq (a b : Nat) : (N.name a = N.name b) = (a = b) :=
  propext ⟨N.inj, congrArg _⟩

section Lookup
variable (t id l : Nat) (h : Holds)

@[simp] theorem plan_tenant : (planFields N t id l h).lookup "tenant_id" = some (N.name t) := rfl
@[simp] theorem plan_id : (planFields N t id l h).lookup "assignment_id" = some (N.name id) := rfl
@[simp] theorem plan_load : (planFields N t id l h).lookup "load_id" = some (N.name l) := rfl
@[simp] theorem plan_operator :
    (planFields N t id l h).lookup "operator_id" = some (N.name h.operator) := rfl
@[simp] theorem plan_vehicle :
    (planFields N t id l h).lookup "vehicle_id" = h.vehicle.map N.name := by
  obtain ⟨o, v, r⟩ := h; cases v <;> cases r <;> rfl
@[simp] theorem plan_trailer :
    (planFields N t id l h).lookup "trailer_id" = h.trailer.map N.name := by
  obtain ⟨o, v, r⟩ := h; cases v <;> cases r <;> rfl
end Lookup

/-! ## The document's parts, as Lean finds them -/

abbrev assignmentR : BizKitDomainSpecV1.ResourceSpec := BizKitDispatchAssignmentsV1.spec.resources[1]
abbrev dispatcherR : BizKitDomainSpecV1.ResourceSpec := BizKitDispatchAssignmentsV1.spec.resources[0]

variable {N}

theorem dispatches {s : BizKitDispatchCoreAssignments.State} {t : Nat} {a} {v : BizKitDomainSpecV1.Fields}
    (hv : v.lookup "tenant_id" = some (N.name t)) :
    (BizKitDomainSpecV1.By.holder "dispatcher" ["GRANTED"] ["tenant_id"]).allows
      BizKitDispatchAssignmentsV1.spec (state N s) (actor N a) v = s.dispatches t a := by
  have e : (BizKitDispatchAssignmentsV1.spec.resource? "dispatcher").bind (·.signer) =
      some ("key_id", "pubkey") := by decide
  rw [Bool.eq_iff_iff]
  simp only [BizKitDomainSpecV1.By.allows, e, state, ite_true, List.any_map, List.any_eq_true]
  cases a with
  | governance =>
    simp [BizKitDispatchCoreAssignments.State.dispatches, grantRecord, grantFields, actor,
      List.lookup, N.gov_ne]
  | key k p =>
    simp [BizKitDispatchCoreAssignments.State.dispatches, grantRecord, grantFields, actor,
      List.lookup, agree, hv]
    constructor
    · rintro ⟨⟨_, _, _⟩, hg, ⟨rfl, rfl⟩, rfl⟩; exact hg
    · exact fun h => ⟨_, h, ⟨rfl, rfl⟩, rfl⟩

theorem row_find (rows : List Row) {t id : Nat} {v : BizKitDomainSpecV1.Fields}
    (ht : v.lookup "tenant_id" = some (N.name t)) (hi : v.lookup "assignment_id" = some (N.name id)) :
    assignmentR.row? (rows.map (rowRecord N)) v = (rows.find? (Row.is t id)).map (rowRecord N) := by
  rw [BizKitDomainSpecV1.ResourceSpec.row?, List.find?_map]
  congr 2
  funext r
  simp [agree, assignmentR, BizKitDispatchAssignmentsV1.spec, rowRecord, ht, hi, Row.is]

theorem grant_find (grants : List Grant) (t k p : Nat) :
    (dispatcherR.row? (grants.map (grantRecord N)) (grantFields N t k p)).isNone =
      !grants.any fun g => g.tenant == t && g.key == k := by
  rw [Bool.eq_iff_iff]
  simp [BizKitDomainSpecV1.ResourceSpec.row?, agree, dispatcherR, BizKitDispatchAssignmentsV1.spec,
    grantRecord, grantFields, List.lookup]

theorem exactly_plan (t id l : Nat) (h : Holds) :
    exactly ["tenant_id", "assignment_id", "load_id", "operator_id"] ["vehicle_id", "trailer_id"]
      (planFields N t id l h) = true := by
  obtain ⟨o, v, r⟩ := h
  cases v <;> cases r <;> simp [exactly, planFields, maybe, List.lookup]

theorem things_meet (x o : Holds) (t t' id id' l l' : Nat) :
    (["operator_id", "vehicle_id", "trailer_id"].any fun f =>
        ((planFields N t id l x).lookup f).isSome &&
          (planFields N t' id' l' o).lookup f == (planFields N t id l x).lookup f) = true ↔
      ∃ k ∈ x.things, k ∈ o.things := by
  simp only [List.any_cons, List.any_nil, plan_operator, plan_vehicle, plan_trailer]
  obtain ⟨a, v, r⟩ := x
  obtain ⟨a', v', r'⟩ := o
  cases v <;> cases r <;> cases v' <;> cases r' <;> simp [Holds.things] <;> grind

/-- The document's `exclusive` is the model's `free`. -/
theorem fits_move {s : BizKitDispatchCoreAssignments.State}
    (ho : BizKitDispatchCoreAssignments.Obligation s) {x : Row} (hx : x ∈ s.rows)
    {to : Status} (hs : x.status ≠ .active ∨ to ≠ .active) :
    assignmentR.fits (s.rows.map (rowRecord N)) ((rowRecord N x).moved (status to)) =
      (to != .active || x.holds.things.all (s.free x.tenant)) := by
  have hact (o : Status) : (["ACTIVE"].contains (status o)) = (o == .active) := by cases o <;> decide
  rcases hs with hs | hs
  case inr =>
    have hn : (to == .active) = false := by simpa using hs
    simp only [BizKitDomainSpecV1.ResourceSpec.fits, assignmentR, BizKitDispatchAssignmentsV1.spec,
      List.getElem_cons_succ, List.getElem_cons_zero, List.all_cons, List.all_nil,
      BizKitDomainSpecV1.Record.moved, hact, bne, hn, Bool.not_false, Bool.true_or, Bool.and_true]
  rw [Bool.eq_iff_iff]
  simp only [BizKitDomainSpecV1.ResourceSpec.fits, assignmentR, BizKitDispatchAssignmentsV1.spec,
    List.getElem_cons_succ, List.getElem_cons_zero, List.all_cons, List.all_nil, Bool.and_true,
    BizKitDomainSpecV1.Record.moved, hact, List.all_map, BizKitDomainSpecV1.Exclusive.clash,
    Bool.or_eq_true, bne, List.all_eq_true]
  refine or_congr Iff.rfl ⟨fun h k hk => ?_, fun h o ho' => ?_⟩
  · refine BizKitDispatchCoreAssignments.free_iff.2 fun o hoin ht ha hko => ?_
    have := h o hoin
    simp only [Function.comp, Bool.or_eq_true, rowRecord, hact, Bool.not_eq_true', ha] at this
    rcases this with e | e
    · have e : o.tenant = x.tenant ∧ o.id = x.id := by simpa [agree] using e
      exact hs (ho.identity o hoin x hx e.1 e.2 ▸ ha)
    · have := (things_meet (N := N) x.holds o.holds x.tenant o.tenant x.id o.id x.load o.load).2 ⟨k, hk, hko⟩
      rw [this] at e
      simp [agree, ht] at e
  · simp only [Function.comp, Bool.or_eq_true, Bool.not_eq_true', rowRecord, hact]
    refine .inr (Bool.eq_false_iff.2 fun hc => ?_)
    simp only [Bool.and_eq_true, beq_iff_eq] at hc
    obtain ⟨⟨ha, hw⟩, hm⟩ := hc
    obtain ⟨k, hk, hko⟩ := (things_meet x.holds o.holds ..).1 hm
    exact BizKitDispatchCoreAssignments.free_iff.1 (h k hk) o ho' (by simpa [agree] using hw) ha hko

theorem fits_plan (rows : List BizKitDomainSpecV1.Record) (v : BizKitDomainSpecV1.Fields) :
    assignmentR.fits rows ⟨v, "PLANNED", 0⟩ = true := by
  simp [BizKitDomainSpecV1.ResourceSpec.fits, assignmentR, BizKitDispatchAssignmentsV1.spec]

/-! ## The two agree -/

theorem admits_moving {s : BizKitDispatchCoreAssignments.State}
    (ho : BizKitDispatchCoreAssignments.Obligation s) {a i} {ac} {from_ to}
    {A : BizKitDomainSpecV1.ActionSpec} (hA : assignmentR.action? (act ac) = some A)
    (hm : moves ac = some (from_, to)) (hf : .active ∉ from_ ∨ to ≠ .active)
    (hs : A.step = .move (from_.map status) (status to))
    (hb : A.by_ = [.holder "dispatcher" ["GRANTED"] ["tenant_id"]]) :
    written.admits (state N s) (request N ⟨a, .assignment, ac, i⟩) =
      byHand.admits s ⟨a, .assignment, ac, i⟩ := by
  have hr : (request N ⟨a, .assignment, ac, i⟩).res = "assignment" := rfl
  have he : (byHand.resource .assignment).action ac = some (BizKitDispatchCoreAssignments.move true from_ to) := by
    cases ac <;> simp [moves] at hm <;> obtain ⟨rfl, rfl⟩ := hm <;> rfl
  have hst (x : Status) : (from_.map status).contains (status x) = from_.contains x := by
    have (x y : Status) : status x = status y ↔ x = y := by cases x <;> cases y <;> decide
    rw [Bool.eq_iff_iff]; simp [this]
  rw [BizKitDomainSpecV1.admits_eq (R := assignmentR) (A := A) rfl hA, hs, hb]
  simp only [Domain.admits, he]
  cases i with
  | grant => rfl
  | plan => simp [BizKitDomainSpecV1.ResourceSpec.action, request, input, BizKitDispatchCoreAssignments.move]
  | move t id v =>
    have hv : exactly assignmentR.key [] (input N (.move t id v)).fields = true := by
      simp [exactly, input, List.lookup, assignmentR, BizKitDispatchAssignmentsV1.spec]
    have hd := dispatches (N := N) (s := s) (t := t) (a := a) (v := (input N (.move t id v)).fields) rfl
    have hf' : state N s "assignment" = s.rows.map (rowRecord N) := rfl
    simp only [request, List.any_cons, List.any_nil, Bool.or_false, hd,
      BizKitDomainSpecV1.ResourceSpec.action, hv, res, hf',
      row_find (N := N) s.rows (t := t) (id := id) (v := (input N (.move t id v)).fields) rfl rfl]
    simp only [Domain.allows, BizKitDispatchCoreAssignments.domain, authorized, verdict, Policy.holds,
      BizKitDispatchCoreAssignments.move, BizKitDispatchCoreAssignments.State.row?,
      BizKitDispatchCoreAssignments.In.tenant, input]
    cases hx : s.rows.find? (Row.is t id) with
    | none => simp
    | some x =>
      obtain ⟨hxm, hxt, -⟩ := BizKitDispatchCoreAssignments.row?_some (s := s) hx
      have e1 : (rowRecord N x).status = status x.status := rfl
      have e2 : (rowRecord N x).version = x.version := rfl
      simp only [Option.map_some, Option.any_some, e1, e2, hst]
      cases hc : from_.contains x.status with
      | false => simp
      | true =>
        have hin : x.status ∈ from_ := by simpa using hc
        rw [fits_move ho hxm (hf.imp (fun h e => h (e ▸ hin)) fun h => h), hxt]
        simp [Bool.beq_comm (a := v), passes]

theorem admits_grant (s : BizKitDispatchCoreAssignments.State) (a t k p) :
    written.admits (state N s) (request N ⟨a, .dispatcher, .grant, .grant t k p⟩) =
      byHand.admits s ⟨a, .dispatcher, .grant, .grant t k p⟩ := by
  rw [BizKitDomainSpecV1.admits_eq (R := dispatcherR) (A := dispatcherR.actions[0]) rfl rfl]
  have hv : exactly (dispatcherR.key ++ dispatcherR.required) dispatcherR.optional (grantFields N t k p) = true := by
    simp [exactly, grantFields, List.lookup, dispatcherR, BizKitDispatchAssignmentsV1.spec]
  show (true && exactly (dispatcherR.key ++ dispatcherR.required) dispatcherR.optional (grantFields N t k p)
    && ((actor N a).roles.contains "governance" || false) &&
    ((dispatcherR.row? (s.grants.map (grantRecord N)) (grantFields N t k p)).isNone && true)) = _
  rw [hv, grant_find]
  cases a <;> simp [actor, Domain.admits, Domain.allows, BizKitDispatchCoreAssignments.domain,
    BizKitDispatchCoreAssignments.grant, authorized, verdict, Policy.holds, passes]

theorem admits_plan (s : BizKitDispatchCoreAssignments.State) (a t id l h) :
    written.admits (state N s) (request N ⟨a, .assignment, .plan, .plan t id l h⟩) =
      byHand.admits s ⟨a, .assignment, .plan, .plan t id l h⟩ := by
  rw [BizKitDomainSpecV1.admits_eq (R := assignmentR) (A := assignmentR.actions[0]) rfl rfl]
  show (true && exactly ["tenant_id", "assignment_id", "load_id", "operator_id"]
      ["vehicle_id", "trailer_id"] (planFields N t id l h) &&
    ((BizKitDomainSpecV1.By.holder "dispatcher" ["GRANTED"] ["tenant_id"]).allows
      BizKitDispatchAssignmentsV1.spec (state N s) (actor N a) (planFields N t id l h) || false) &&
    ((assignmentR.row? (s.rows.map (rowRecord N)) (planFields N t id l h)).isNone &&
      assignmentR.fits (s.rows.map (rowRecord N)) ⟨planFields N t id l h, "PLANNED", 0⟩)) = _
  rw [exactly_plan, dispatches rfl, row_find s.rows (t := t) (id := id) rfl rfl, fits_plan]
  simp [Domain.admits, Domain.allows, BizKitDispatchCoreAssignments.domain,
    BizKitDispatchCoreAssignments.plan, authorized, verdict, Policy.holds, passes,
    BizKitDispatchCoreAssignments.In.tenant, BizKitDispatchCoreAssignments.State.row?]

theorem admits (s : BizKitDispatchCoreAssignments.State)
    (ho : BizKitDispatchCoreAssignments.Obligation s) (r : BizKitDispatchCoreAssignments.Req) :
    written.admits (state N s) (request N r) = byHand.admits s r := by
  obtain ⟨a, rs, ac, i⟩ := r
  have no (h) : written.admits (state N s) (request N ⟨a, rs, ac, i⟩) = false :=
    BizKitDomainSpecV1.unlisted h
  cases rs with
  | dispatcher =>
    cases ac with
    | grant =>
      cases i with
      | grant t k p => exact admits_grant s a t k p
      | plan t id l h =>
        rw [BizKitDomainSpecV1.admits_eq (R := dispatcherR) (A := dispatcherR.actions[0]) rfl rfl]
        have : exactly (dispatcherR.key ++ dispatcherR.required) dispatcherR.optional
            (planFields N t id l h) = false := by
          simp [exactly, planFields, dispatcherR, BizKitDispatchAssignmentsV1.spec]
        show (true && exactly (dispatcherR.key ++ dispatcherR.required) dispatcherR.optional
          (planFields N t id l h) && _ && _) = false
        rw [this]; rfl
      | move => rfl
    | _ => exact no rfl
  | assignment =>
    cases ac with
    | plan =>
      cases i with
      | plan t id l h => exact admits_plan s a t id l h
      | grant t k p =>
        rw [BizKitDomainSpecV1.admits_eq (R := assignmentR) (A := assignmentR.actions[0]) rfl rfl]
        have : exactly (assignmentR.key ++ assignmentR.required) assignmentR.optional
            (grantFields N t k p) = false := by
          simp [exactly, grantFields, assignmentR, BizKitDispatchAssignmentsV1.spec]
        show (true && exactly (assignmentR.key ++ assignmentR.required) assignmentR.optional
          (grantFields N t k p) && _ && _) = false
        rw [this]; rfl
      | move => rfl
    | grant => exact no rfl
    | unknown => exact no rfl
    | activate => exact admits_moving ho (A := assignmentR.actions[1]) rfl rfl (.inl (by decide)) rfl rfl
    | complete => exact admits_moving ho (A := assignmentR.actions[2]) rfl rfl (.inr (by decide)) rfl rfl
    | cancel => exact admits_moving ho (A := assignmentR.actions[3]) rfl rfl (.inr (by decide)) rfl rfl

theorem effect (s : BizKitDispatchCoreAssignments.State) (r : BizKitDispatchCoreAssignments.Req)
    (h : byHand.admits s r = true) :
    written.effect (state N s) (request N r) = state N (byHand.effect s r) := by
  obtain ⟨a, rs, ac, i⟩ := r
  cases rs with
  | dispatcher =>
    cases ac <;> try cases h
    obtain ⟨-, t, k, p, rfl, -⟩ := BizKitDispatchCoreAssignments.admits_grant.1 h
    funext n
    show put (state N s) "dispatcher" _ n = _
    by_cases e : n = "dispatcher"
    · subst e; rfl
    · simp [put, state, e, BizKitDispatchCoreAssignments.domain, Domain.effect,
        BizKitDispatchCoreAssignments.grant]
  | assignment =>
    by_cases hp : ac = .plan
    · subst hp
      obtain ⟨-, t, id, l, hs, rfl, -⟩ := BizKitDispatchCoreAssignments.admits_plan.1 h
      funext n
      show put (state N s) "assignment" _ n = _
      by_cases e : n = "assignment"
      · subst e; rfl
      · simp [put, state, e, BizKitDispatchCoreAssignments.domain, Domain.effect,
          BizKitDispatchCoreAssignments.plan]
    · obtain ⟨-, from_, to, t, id, v, x, hm, rfl, -⟩ := (BizKitDispatchCoreAssignments.admits_move hp).1 h
      rw [BizKitDispatchCoreAssignments.effect_move hm]
      have e : written.effect (state N s) (request N ⟨a, .assignment, ac, .move t id v⟩) =
          put (state N s) "assignment" ((state N s "assignment").map
            (assignmentR.moveRow (input N (.move t id v)).fields (status to))) := by
        cases ac <;> simp [moves] at hm <;> obtain ⟨-, rfl⟩ := hm <;> rfl
      rw [e]
      funext n
      by_cases e : n = "assignment"
      · subst e
        show (s.rows.map (rowRecord N)).map _ = (s.rows.map _).map (rowRecord N)
        rw [List.map_map, List.map_map]
        refine List.map_congr_left fun y _ => ?_
        have hk : agree assignmentR.key (rowRecord N y).fields (input N (.move t id v)).fields =
            y.is t id := by
          simp [agree, assignmentR, BizKitDispatchAssignmentsV1.spec, rowRecord, input, Row.is, List.lookup]
        simp only [Function.comp, BizKitDomainSpecV1.ResourceSpec.moveRow, hk, Row.moveTo]
        split <;> rfl
      · simp [put, state, e]

theorem next (s : BizKitDispatchCoreAssignments.State)
    (ho : BizKitDispatchCoreAssignments.Obligation s) (r : BizKitDispatchCoreAssignments.Req) :
    written.next (state N s) (request N r) = state N (byHand.next s r) := by
  unfold Domain.next
  rw [admits s ho r]
  split
  · exact effect s r ‹_›
  · rfl

/-- No history tells the document from the model: the same requests are admitted, and the
records are the same after each. -/
theorem same_verdicts (h : List BizKitDispatchCoreAssignments.Req) :
    (direct written).verdicts written.init (h.map (request N)) =
      (direct byHand).verdicts byHand.init h := by
  suffices ∀ s, byHand.Reachable s →
      (direct written).verdicts (state N s) (h.map (request N)) = (direct byHand).verdicts s h by
    have e : state N byHand.init = written.init := by
      funext n; simp [state, BizKitDispatchCoreAssignments.domain, BizKitDomainSpecV1.Spec.domain]
    rw [← e]; exact this _ .init
  induction h with
  | nil => intros; rfl
  | cons r h ih =>
    intro s hs
    have ho := BizKitDispatchCoreAssignments.reachable_obligation hs
    have hv : (direct written).check (state N s) (request N r) = (direct byHand).check s r := admits s ho r
    have hn : (direct written).next (state N s) (request N r) = state N ((direct byHand).next s r) :=
      next s ho r
    simp only [List.map_cons, Impl.verdicts, hv, hn]
    exact congrArg _ (ih _ (.step r hs))

/-- There is such a way to write numbers, so `same_verdicts` is about something. -/
def digits : Names where
  name n := String.ofList (List.replicate n 'x')
  inj := by
    intro a b h
    simpa using congrArg String.length h
  gov := "governance"
  gov_ne n h := by
    have e : List.replicate n 'x' = "governance".toList := by simpa using congrArg String.toList h
    have : 'g' ∈ List.replicate n 'x' := by rw [e]; decide
    exact absurd (List.eq_of_mem_replicate this) (by decide)
  who := ""

/-- And so the Elixir code's shape, index and all, answers every history as the document does. -/
theorem indexed_same_verdicts (h : List BizKitDispatchCoreAssignments.Req) :
    (direct written).verdicts written.init (h.map (request N)) =
      BizKitDispatchCoreAssignments.indexed.verdicts BizKitDispatchCoreAssignments.indexed.init h :=
  (same_verdicts h).trans
    (direct_satisfies.same_verdicts BizKitDispatchCoreAssignments.indexed_satisfies h)

end BizKitDispatchAssignmentsWritten

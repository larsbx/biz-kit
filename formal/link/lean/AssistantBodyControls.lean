import BizKitQuintAssistantBodyCertified

/-! These substitutions are in-memory, finite abstract model inputs. The
    pinned Quint file (and the existing #502 scope controls) stay unchanged.
    The old boundary deliberately accepts well-formed body substitutions;
    this gate must refuse them after actual typed extraction. -/
namespace AssistantBodyControls
open BizKitQuintAssistantBoundary (Input checkInput checkRows ok)
open BizKitQuintAssistantBodyAST
open BizKitQuintAssistantBodyExtract
open BizKitQuintAssistantBodyBinding (program)
open BizKitQuintAssistantBodyCertified (accepted acceptedRows bindCertificate)
open BizKitAssistantEffects

def original := BizKitQuintAssistantSourceText.input

structure Edit where
  name : String
  decl : Nat
  fromText : String
  toText : String

def edit (e : Edit) : Input :=
  { original with decls := original.decls.mapIdx fun n rows =>
      if n == e.decl then rows.map (fun row => row.replace e.fromText e.toText) else rows }

-- Well-typed changes; test that they parse, differ in semantics, and do not
-- receive a certificate. These are model-only reductions or diagnostic/
-- counting alternatives, not changes to implementation or live authority.
def semanticEdits : List Edit :=
  [⟨"helper reads",5,"who == \"p\" and w == \"w1\"","who == \"p\" and w == \"w1\" and false"⟩,
   ⟨"helper tasksIn",6,"Set(\"t1\")","Set()"⟩,
   ⟨"helper home",7,"else \"w2\"","else \"w1\""⟩,
   ⟨"init label",19,"label' = \"init\"","label' = \"init_other\""⟩,
   ⟨"init counter",19,"rounds: 0","rounds: 1"⟩,
   ⟨"ask guard",20,"not(answer.active), live.get(who),","not(answer.active), live.get(who), false,"⟩,
   ⟨"tool local binding",21,"else named","else answer.sel"⟩,
   ⟨"tool authorization local",21,"else true","else false"⟩,
   ⟨"tool round guard",21,"answer.rounds < MAX_ROUNDS","answer.rounds < 1"⟩,
   ⟨"tool record update",21,"answer.rounds + 1","answer.rounds + 2"⟩,
   ⟨"tool set operation",21,"answer.seen.union(tasksIn(used))","answer.seen.exclude(tasksIn(used))"⟩,
   ⟨"tool label",21,"\"tool_granted\"","\"tool_other\""⟩,
   ⟨"finish set update",22,"shown.union(ids)","shown.exclude(ids)"⟩,
   ⟨"revoke map update",23,"live.set(who, false)","live.set(who, false).set(\"q\", false)"⟩,
   ⟨"prefill set update",24,"prefilled.union(Set(t))","prefilled.exclude(Set(t))"⟩,
   ⟨"sign counter",25,"appended + 1","appended + 2"⟩,
   ⟨"sign frame assignment",25,"refused' = refused","refused' = false"⟩]

def rejectedEdits : List Edit :=
  [⟨"wrong state signature",12,"var appended: int","var appended: bool"⟩,
   ⟨"wrong helper signature",5,"w: str","w: bool"⟩,
   ⟨"state read in init",19,"appended' = 0","appended' = appended"⟩,
   ⟨"state read in pure helper",5,"(who == \"p\" and w == \"w1\")","live.get(who)"⟩,
   ⟨"recursive helper",7,"if (t == \"t1\") \"w1\" else \"w2\"","home(t)"⟩,
   ⟨"unbound local",21,"else named","else sel"⟩,
   ⟨"forward binding",21,"if (GUARDED) answer.sel else named","if (granted) answer.sel else named"⟩,
   ⟨"shadowed parameter",21,"val used =","val named ="⟩,
   ⟨"record field sort",21,"answer.rounds + 1","true"⟩,
   ⟨"unrecognized record field",21,"\"rounds\"","\"other\""⟩,
   ⟨"duplicate record entry",19,"rounds: 0","seen: Set()"⟩,
   ⟨"outside task carrier",6,"Set(\"t2\")","Set(\"t3\")"⟩,
   ⟨"wrong map key sort",23,"live.set(who, false)","live.set(\"w1\", false)"⟩,
   ⟨"wrong set element sort",24,"Set(t)","Set(\"w1\")"⟩,
   ⟨"missing assignment",20,"live' = live, ",""⟩,
   ⟨"duplicate assignment",20,"shown' = shown","live' = live"⟩,
   ⟨"extra assignment",25,"label' = \"sign\",","label' = \"sign\", extra' = false,"⟩,
   ⟨"primed RHS",25,"appended' = appended + 1","appended' = appended' + 1"⟩,
   ⟨"trailing unsupported expression",25,"label' = \"sign\",","label' = \"sign\", nonsense(),"⟩]

abbrev Snapshot := List Bool × Person × Ws × Int × Int × String

def snapshot (s : ZState) : Snapshot :=
  ([s.live .p,s.live .q,s.answer.active,s.answer.seen .t1,s.answer.seen .t2,
    s.shown .t1,s.shown .t2,s.prefilled .t1,s.prefilled .t2,
    s.leaked,s.unverified,s.stale,s.unsigned,s.refused],
   s.answer.who,s.answer.sel,s.answer.rounds,s.appended,s.label)

def observe (p : Program) (g : Bool) (s : ZState) (a : Action) : Option Snapshot :=
  let (enabled,after) := p.runAction g s a
  if enabled then some (snapshot after) else none

def helperObservation (p : Program) : List Bool × List Ws :=
  ([p.helpers.reads .p .w1,p.helpers.reads .p .w2,p.helpers.reads .q .w1,p.helpers.reads .q .w2,
    p.helpers.tasksIn .w1 .t1,p.helpers.tasksIn .w1 .t2,
    p.helpers.tasksIn .w2 .t1,p.helpers.tasksIn .w2 .t2],
    [p.helpers.home .t1,p.helpers.home .t2])

def initialObservation (p : Program) : Bool × Snapshot := (p.runInit.1,snapshot p.runInit.2)

def sampleInit : ZState := program.runInit.2
def rich : ZState :=
  { sampleInit with
    answer := { sampleInit.answer with active := true, seen := fun _ => true, rounds := 2 }
    shown := fun _ => true
    prefilled := fun _ => true
    appended := 100000000000000000000000000000000000000000
    refused := true }

def samples : List ZState :=
  [sampleInit, { sampleInit with answer := { sampleInit.answer with active := true } },
   rich, { rich with live := fun _ => false },
   { rich with answer := { rich.answer with who := .q, sel := .w2, rounds := 3 } },
   { rich with answer := { rich.answer with rounds := -1 }, appended := -2 }]

def actions : List Action :=
  [.ask .p .w1,.ask .p .w2,.ask .q .w1,.ask .q .w2,.tool .w1,.tool .w2,
   .finish (fun _ => false), .finish (fun t => decide (t = .t1)),
   .finish (fun t => decide (t = .t2)), .finish (fun _ => true),
   .revoke .p,.revoke .q,.prefill .t1,.prefill .t2,
   .sign .p .t1,.sign .p .t2,.sign .q .t1,.sign .q .t2]

def changedMeaning (p : Program) : Bool :=
  decide (initialObservation p ≠ initialObservation program) ||
  decide (helperObservation p ≠ helperObservation program) ||
  [false,true].any fun g => samples.any fun s =>
    actions.any fun a => decide (observe p g s a ≠ observe program g s a)

def requireControl (condition : Bool) (msg : String) : IO Unit :=
  if condition then pure () else throw (IO.userError msg)

def requireExtract (r : Except String Program) (name : String) : IO Program :=
  match r with
  | .ok p => pure p
  | .error why => throw (IO.userError (name ++ " failed to extract: " ++ why))

def refuses (i : Input) : Bool :=
  !accepted i && !acceptedRows i.rows && (bindCertificate i).isNone

def checkPositive (name : String) (i : Input) : IO Unit := do
  requireControl (accepted i && acceptedRows i.rows && (bindCertificate i).isSome) ("positive refused: " ++ name)
  IO.println ("PASS positive: " ++ name)

def runControls : IO Unit := do
  checkPositive "exact pinned bytes" original
  checkPositive "comment" { original with tail := original.tail ++ ["// inert comment"] }
  let swapped := edit ⟨"assignment permutation",19,
    "shown' = Set(), prefilled' = Set(), appended' = 0,",
    "appended' = 0, prefilled' = Set(), shown' = Set(),"⟩
  requireControl (swapped.rows != original.rows) "assignment permutation unchanged"
  checkPositive "simultaneous assignment order" swapped
  let recordOrder := edit ⟨"record permutation",19,"active: false, who: \"p\"","who: \"p\", active: false"⟩
  requireControl (recordOrder.rows != original.rows) "record permutation unchanged"
  checkPositive "record field order" recordOrder
  for e in semanticEdits do
    let candidate := edit e
    requireControl (candidate.rows != original.rows) ("unchanged substitution: " ++ e.name)
    requireControl (checkInput candidate && ok (checkRows candidate.rows)) ("not a body-only substitution: " ++ e.name)
    let a ← requireExtract (extractChecked candidate) e.name
    let b ← requireExtract (extractRows candidate.rows) e.name
    requireControl (decide (a = b)) ("extraction paths disagree: " ++ e.name)
    requireControl (changedMeaning a && refuses candidate) ("semantic substitution not refused: " ++ e.name)
    IO.println ("PASS semantic substitution: " ++ e.name)
  for e in rejectedEdits do
    let candidate := edit e
    requireControl (candidate.rows != original.rows) ("unchanged rejection: " ++ e.name)
    let a := match extractChecked candidate with | .error _ => true | .ok _ => false
    let b := match extractRows candidate.rows with | .error _ => true | .ok _ => false
    requireControl (a && b && refuses candidate) ("invalid fragment accepted: " ++ e.name)
    IO.println ("PASS syntax/type/scope control: " ++ e.name)
  -- One targeted malformed assignment for EVERY source target, not just
  -- a representative omission: seven complete blocks times eleven fields.
  let mutCount := (7 * allFields.length)
  for n in [19,20,21,22,23,24,25] do
    for f in allFields do
      let target := f.name ++ "' ="
      let candidate := edit ⟨"field target",n,target,"foreign_" ++ target⟩
      requireControl (candidate.rows != original.rows) ("missing target in block " ++ toString n ++ ": " ++ f.name)
      let a := match extractChecked candidate with | .error _ => true | .ok _ => false
      let b := match extractRows candidate.rows with | .error _ => true | .ok _ => false
      requireControl (a && b && refuses candidate) ("foreign assignment accepted: " ++ toString n ++ "/" ++ f.name)
  IO.println ("PASS: all " ++ toString mutCount ++ " individual assignment-target substitutions refused")
  let forged : Input := ⟨original.head ++ original.decls.head!, original.decls.drop 1, original.tail⟩
  requireControl (forged.rows == original.rows && !accepted forged && acceptedRows forged.rows)
    "forged partition accepted or original rows lost"
  IO.println "PASS forged segmentation"
  let (enabled,after) := program.runAction true rich (.sign .p .t1)
  requireControl (enabled && decide (after.appended = rich.appended + 1)) "large integer successor lost"
  let neg := { rich with appended := -2, answer := { rich.answer with rounds := -1 } }
  let (enabled,after) := program.runAction true neg (.sign .p .t1)
  requireControl (enabled && decide (after.appended = -1)) "interpreter silently truncated negative Int"
  let (enabled,after) := program.runAction true neg (.tool .w1)
  requireControl (enabled && decide (after.answer.rounds = 0)) "signed round arithmetic lost"
  IO.println "PASS unbounded counter and signed-integer calibration"
  IO.println ("PASS: " ++ toString semanticEdits.length ++ " semantic, " ++
    toString rejectedEdits.length ++ " syntax/type/scope, " ++ toString mutCount ++
    " assignment targets, four positive and two additional controls")

#eval runControls
end AssistantBodyControls

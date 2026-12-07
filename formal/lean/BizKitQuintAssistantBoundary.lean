import BizKitAssistantEffectsCorrespondence

/-! Restricted lexical and module-boundary recognizer. Only the closed
    selection/import/obligation fragment is denoted here. Other declarations
    remain opaque balanced token lists: this is not a full Quint parser. -/
namespace BizKitQuintAssistantBoundary
open BizKitAssistantEffects
open BizKitAssistantEffectsCorrespondence
open BizKitRestrictedSemantics

abbrev R := Except String
def require (b : Bool) (msg : String) : R Unit := if b then .ok () else .error msg
def identRest (c : Char) : Bool := c.isAlphanum || c == '_'
def lexLineAux : Nat → List Char → R (List String)
  | _, [] => .ok []
  | 0, _ => .error "lexer fuel"
  | n+1, c :: cs => do
    let emit := fun (tok : String) rest => do
      pure (tok :: (← lexLineAux n rest))
    if c == ' ' || c == '\t' then lexLineAux n cs
    else match c :: cs with
    | '/' :: '/' :: _ => pure []
    | '"' :: rest =>
      let word := rest.takeWhile (fun x => x != '"' && x != '\\')
      match rest.drop word.length with
      | '"' :: tail => emit (String.ofList ('"' :: word ++ ['"'])) tail
      | _ => .error "unsupported string"
    | '=' :: '=' :: rest => emit "==" rest
    | '!' :: '=' :: rest => emit "!=" rest
    | '<' :: '=' :: rest => emit "<=" rest
    | '=' :: '>' :: rest => emit "=>" rest
    | '-' :: '>' :: rest => emit "->" rest
    | _ =>
      if c.isAlpha || c == '_' then
        let word := cs.takeWhile identRest
        emit (String.ofList (c :: word)) (cs.drop word.length)
      else if c.isDigit then
        let word := cs.takeWhile Char.isDigit
        emit (String.ofList (c :: word)) (cs.drop word.length)
      else if ['(', ')', '[', ']', '{', '}', ':', ',', '.', '=', '\'', '+', '<', '>', '*'].contains c then
        emit (String.singleton c) cs
      else .error "unsupported token"

def lexLine (s : String) : R (List String) := lexLineAux (s.toList.length+1) s.toList
def lexRows (rows : List String) : R (List String) := do
  pure ((← rows.mapM lexLine).flatten)

def closing (t : String) : Option String :=
  if t == "(" then some ")" else if t == "[" then some "]" else if t == "{" then some "}" else none

/-- Split the spec's body into declarations at depth zero. A nested val
    inside an action cannot masquerade as a top-level declaration. -/
def splitAux : Nat → List String → List String → List String → List (List String) →
    R (List (List String) × List String)
  | 0, _, _, _, _ => .error "split fuel"
  | _, [], _, _, _ => .error "unterminated spec"
  | n+1, t :: ts, stack, cur, out => do
    if stack.isEmpty && t == "}" then
      require (!cur.isEmpty) "empty declaration"
      pure ((cur.reverse :: out).reverse, ts)
    else if stack.isEmpty && ["const", "val", "pure", "var", "action"].contains t then
      splitAux n ts [] [t] (if cur.isEmpty then out else cur.reverse :: out)
    else if let some close := closing t then
      splitAux n ts (close :: stack) (t :: cur) out
    else if [")", "]", "}"].contains t then
      match stack with
      | top :: tail =>
        require (top == t) "mismatched delimiter"
        splitAux n ts tail (t :: cur) out
      | [] => .error "unmatched delimiter"
    else splitAux n ts stack (t :: cur) out

def header : List String := ["module", "task_host_assistant_spec", "{"]

def declName (d : List String) : R String :=
  match d with
  | "pure" :: "def" :: name :: _ => .ok name
  | kind :: name :: _ => if ["const", "val", "var", "action"].contains kind
      then .ok name else .error "unknown declaration"
  | _ => .error "short declaration"

def names : List String :=
  ["GUARDED", "MAX_ROUNDS", "People", "Workspaces", "Tasks", "reads", "tasksIn", "home",
   "live", "answer", "shown", "prefilled", "appended", "leaked", "unverified",
   "stale", "unsigned", "refused", "label", "init", "ask", "tool", "finish", "revoke",
   "prefill", "sign", "step", "obligation", "obligationWitness"]

inductive Choice | ask | tool | finish | revoke | prefill | sign
  deriving DecidableEq, Repr

def Choice.tokens : Choice → List String
  | .ask => ["ask","(","who",",","w",")"]
  | .tool => ["tool","(","w",")"]
  | .finish => ["finish","(","ids",")"]
  | .revoke => ["revoke","(","who",")"]
  | .prefill => ["prefill","(","t",")"]
  | .sign => ["sign","(","who",",","t",")"]

def choices : List Choice := [.ask,.tool,.finish,.revoke,.prefill,.sign]

def stepTokens (cs : List Choice) : List String :=
  ["action","step","=","any","{",
   "nondet","who","=","People",".","oneOf","(",")",
   "nondet","w","=","Workspaces",".","oneOf","(",")",
   "nondet","t","=","Tasks",".","oneOf","(",")",
   "nondet","ids","=","Tasks",".","powerset","(",")",".","oneOf","(",")",
   "any","{"] ++ ((cs.map Choice.tokens).intersperse [","]).flatten ++ ["}",",","}"]

inductive Clause | leaked | unverified | stale | unsigned | rounds
  deriving DecidableEq, Repr

def Clause.tokens : Clause → List String
  | .leaked => ["not","(","leaked",")"]
  | .unverified => ["not","(","unverified",")"]
  | .stale => ["not","(","stale",")"]
  | .unsigned => ["not","(","unsigned",")"]
  | .rounds => ["answer",".","rounds","<=","MAX_ROUNDS"]

def Clause.holds (s : QState) : Clause → Prop
  | .leaked => s.data.leaked = false
  | .unverified => s.data.unverified = false
  | .stale => s.data.stale = false
  | .unsigned => s.data.unsigned = false
  | .rounds => s.data.answer.rounds ≤ 3

def clauses : List Clause := [.leaked,.unverified,.stale,.unsigned,.rounds]

def obligationTokens : List String :=
  ["val","obligation","="] ++ ((clauses.map Clause.tokens).intersperse ["and"]).flatten

inductive Witness | noAppend

def Witness.tokens : Witness → List String
  | .noAppend => ["not","(","appended",">","0",")"]

def Witness.holds (s : QState) : Witness → Prop
  | .noAppend => ¬ s.data.appended > 0

def witnessTokens : List String :=
  ["val","obligationWitness","="] ++ Witness.noAppend.tokens
def wrapper (name : String) (g : Bool) : List String :=
  ["module",name,"{","import","task_host_assistant_spec","(","GUARDED","=",
   if g then "true" else "false",")",".","*","}"]

def carriers : List (List String) :=
  [["const","GUARDED",":","bool"], ["val","MAX_ROUNDS","=","3"],
   ["val","People","=","Set","(","\"p\"",",","\"q\"",")"],
   ["val","Workspaces","=","Set","(","\"w1\"",",","\"w2\"",")"],
   ["val","Tasks","=","Set","(","\"t1\"",",","\"t2\"",")"]]

/-- A success is a checked boundary certificate. It is not an acceptance
    of the semantics of the opaque declarations. -/
def checkTokens (ts : List String) : R Unit := do
  require (ts.take 3 == header) "wrong module header"
  let (ds, tail) ← splitAux (ts.length+1) (ts.drop 3) [] [] []
  require ((← ds.mapM declName) == names) "declaration inventory"
  require (ds.take 5 == carriers) "carrier substitution"
  require (ds.drop 26 == [stepTokens choices, obligationTokens, witnessTokens]) "boundary substitution"
  require (tail == wrapper "task_host_assistant" true ++
    wrapper "task_host_assistant_control" false) "module-instance substitution"

def checkRows (rows : List String) : R Unit := do checkTokens (← lexRows rows)

-- Exact lines are segmented by an untrusted generator; each segment must
-- independently close its delimiters and comprise exactly its own declaration.
structure Input where
  head : List String
  decls : List (List String)
  tail : List String

def Input.rows (i : Input) : List String := i.head ++ i.decls.flatten ++ i.tail

def ok (r : R Unit) : Bool :=
  match r with | .ok () => true | .error _ => false

def headOK (rows : List String) : Bool := ok (do
  require ((← lexRows rows) == header) "header")

def tailOK (rows : List String) : Bool := ok (do
  require ((← lexRows rows) == ["}"] ++ wrapper "task_host_assistant" true ++
    wrapper "task_host_assistant_control" false) "instances")

def declOK (n : Nat) (rows : List String) : Bool := ok (do
  let ts ← lexRows rows
  let (ds, tail) ← splitAux (ts.length+2) (ts ++ ["}"]) [] [] []
  match ds with
  | [d] =>
    require tail.isEmpty "trailing tokens"
    require (some (← declName d) == names[n]?) "declaration name"
    if n < 5 then require (some d == carriers[n]?) "carrier"
    else if n == 26 then require (d == stepTokens choices) "step"
    else if n == 27 then require (d == obligationTokens) "obligation"
    else if n == 28 then require (d == witnessTokens) "witness"
  | _ => .error "multiple declarations")

def checkDecls : Nat → List (List String) → Bool
  | n, [] => n == names.length
  | n, d :: ds => declOK n d && checkDecls (n+1) ds

def checkInput (i : Input) : Bool :=
  headOK i.head && checkDecls 0 i.decls && tailOK i.tail

/-- Typed denotation of the six selected choices. Nondeterministic values
    range independently over the declared two-element carriers and their
    full powerset (all membership functions). -/
def Choice.action (c : Choice) (who : Person) (w : Ws) (t : Task) (ids : TSet) : Action :=
  match c with
  | .ask => .ask who w | .tool => .tool w | .finish => .finish ids
  | .revoke => .revoke who | .prefill => .prefill t | .sign => .sign who t

theorem choice_complete (a : Action) :
    ∃ c ∈ choices, ∃ p w t ids, c.action p w t ids = a := by
  cases a with
  | ask p w => exact ⟨.ask, by decide, p,w,.t1,TSet.empty,rfl⟩
  | tool w => exact ⟨.tool, by decide,.p,w,.t1,TSet.empty,rfl⟩
  | finish ids => exact ⟨.finish, by decide,.p,.w1,.t1,ids,rfl⟩
  | revoke p => exact ⟨.revoke, by decide,p,.w1,.t1,TSet.empty,rfl⟩
  | prefill t => exact ⟨.prefill, by decide,.p,.w1,t,TSet.empty,rfl⟩
  | sign p t => exact ⟨.sign, by decide,p,.w1,t,TSet.empty,rfl⟩

def selectedStep (g : Bool) (s t : QState) : Prop :=
  ∃ c ∈ choices, ∃ p w task ids,
    let a := c.action p w task ids
    sourceGuard s.data a = true ∧
      t = ⟨sourceNext g s.data a, sourceLabel s.data a⟩

theorem selectedStep_eq (g : Bool) (s t : QState) :
    selectedStep g s t ↔ (source g).step s t := by
  constructor
  · rintro ⟨c, _, p,w,task,ids,h⟩
    exact ⟨c.action p w task ids,h⟩
  · rintro ⟨a,h⟩
    obtain ⟨c,hc,p,w,task,ids,ha⟩ := choice_complete a
    exact ⟨c,hc,p,w,task,ids,ha.symm ▸ h⟩

def selectedSystem (g : Bool) : System QState :=
  ⟨(source g).initial, selectedStep g⟩

theorem selectedSystem_eq (g : Bool) : selectedSystem g = source g := by
  have h : selectedStep g = (source g).step := by
    funext s t
    exact propext (selectedStep_eq g s t)
  unfold selectedSystem
  rw [h]

/-- The parsed obligation boundary has the same predicate as the reviewed
    transcription; action body semantics remain those of the transcription. -/
def boundaryObligation (s : QState) : Prop :=
  clauses.foldr (fun c acc => Clause.holds s c ∧ acc) True

def boundaryWitness (s : QState) : Prop := Witness.noAppend.holds s

theorem boundaryObligation_eq (s : QState) : boundaryObligation s ↔ SourceInvariant s := by
  simp [boundaryObligation, clauses, Clause.holds, SourceInvariant]

theorem selected_safe {s : QState} (h : Reachable (selectedSystem true) s) :
    boundaryObligation s := by
  rw [selectedSystem_eq] at h
  exact (boundaryObligation_eq s).mpr (source_safe h)

theorem selected_certificate (g : Bool) : Certificate (selectedSystem g) (twin g) QState.data := by
  rw [selectedSystem_eq]
  exact certificate g

theorem twin_of_reachable (g : Bool) {s : State}
    (h : BizKitAssistantEffects.Reachable g s) :
    BizKitRestrictedSemantics.Reachable (twin g) s := by
  induction h with
  | init => exact .initial rfl
  | step a _ en ih => exact .step ih ⟨a,en,rfl⟩

theorem selected_witness :
    ∃ s, Reachable (selectedSystem true) s ∧ ¬ boundaryWitness s := by
  obtain ⟨t,ht,hpos⟩ := Instances.witness_reachable
  obtain ⟨s,hs,he⟩ := backward (selected_certificate true) (twin_of_reachable true ht)
  exact ⟨s,hs,fun h => h (he.symm ▸ hpos)⟩

theorem selected_control :
    ∃ s, Reachable (selectedSystem false) s ∧ ¬ boundaryObligation s := by
  obtain ⟨t,ht,hbad⟩ := Instances.control_violates
  obtain ⟨s,hs,he⟩ := backward (selected_certificate false) (twin_of_reachable false ht)
  refine ⟨s,hs,?_⟩
  intro h
  have good := (invariant_eq s).mp ((boundaryObligation_eq s).mp h)
  exact hbad (he ▸ good)

end BizKitQuintAssistantBoundary

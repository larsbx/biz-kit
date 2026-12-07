import BizKitQuintAssistantBodyAST

/-! Bidirectional elaboration from parsed syntax to a sort-indexed AST.
    The str refinement is closed over the checked People/Workspaces/Tasks
    declarations; labels retain their exact (unescaped) strings. Require all
    variable/helper/action signatures, scoped bindings, and total assignments.
    Reject unsupported syntax rather than projecting it out of the AST. -/
namespace BizKitQuintAssistantBodyExtract
open BizKitQuintAssistantBoundary (R require lexRows Input)
open BizKitQuintAssistantBodyParser
open BizKitQuintAssistantBodyAST

inductive Mode | closed | action
  deriving DecidableEq

def castExpr {Γ k} (want : Ty) (e : Expr Γ k) : R (Expr Γ want) :=
  if h : k = want then .ok (h ▸ e) else .error ("sort mismatch: expected " ++ reprStr want ++ ", got " ++ reprStr k)

def firstOK : List (R α) → R α
  | [] => .error "no common equality sort"
  | .ok a :: _ => .ok a
  | .error _ :: rest => firstOK rest

def typeIdent (Γ : List Local) (mode : Mode) (k : Ty) (n : String) : R (Expr Γ k) := do
  if n == "true" || n == "false" then castExpr k (.flag (n == "true"))
  else if n == "MAX_ROUNDS" then castExpr k .maxRounds
  else if n == "GUARDED" then
    require (mode == .action) "GUARDED in closed expression"
    castExpr k .guarded
  else if let some l := allLocals.find? (fun l => l.name == n) then
    if h : l ∈ Γ then castExpr k (.ref l h) else .error ("unbound local: " ++ n)
  else if let some f := allFields.find? (fun f => f.name == n) then
    require (mode == .action) "state read in closed expression"
    castExpr k (.state f)
  else .error ("unknown identifier: " ++ n)

def typeString (Γ : List Local) (k : Ty) (s : String) : R (Expr Γ k) :=
  match k, s with
  | .person, "p" => .ok (.person .p)
  | .person, "q" => .ok (.person .q)
  | .workspace, "w1" => .ok (.workspace .w1)
  | .workspace, "w2" => .ok (.workspace .w2)
  | .task, "t1" => .ok (.task .t1)
  | .task, "t2" => .ok (.task .t2)
  | .label, s => .ok (.label s)
  | _, _ => .error ("literal outside expected carrier: " ++ s)

def lookupRhs (nm : String) (fs : List (String × Raw)) : R Raw :=
  match fs.find? (fun f => f.1 == nm) with
  | some (_, r) => .ok r
  | none => .error ("missing field: " ++ nm)

def typeExpr : Nat → (Γ : List Local) → Mode → (k : Ty) → Raw → R (Expr Γ k)
  | 0, _, _, _, _ => .error "type expression fuel"
  | fuel+1, Γ, mode, k, raw => do
    let E := fun sort r => typeExpr fuel Γ mode sort r
    match raw with
    | .ident n => typeIdent Γ mode k n
    | .str s => typeString Γ k s
    | .num n => castExpr k (.integer (Int.ofNat n))
    | .cond c a b => pure (.ite (← E .flag c) (← E k a) (← E k b))
    | .bin op a b =>
      match op with
      | "and" => castExpr k (.conj (← E .flag a) (← E .flag b))
      | "or" => castExpr k (.disj (← E .flag a) (← E .flag b))
      | "+" => castExpr k (.plus (← E .integer a) (← E .integer b))
      | "<" => castExpr k (.less (← E .integer a) (← E .integer b))
      | ">" => castExpr k (.less (← E .integer b) (← E .integer a))
      | "<=" => castExpr k (.le (← E .integer a) (← E .integer b))
      | "==" | "!=" =>
        let eq := fun (sort : Ty) (tag : EqSort sort) => do
          let x ← E sort a
          let y ← E sort b
          let v : Expr Γ .flag := .equal tag x y
          pure (if op == "!=" then Expr.neg v else v)
        let test ← firstOK [eq .person .person, eq .workspace .workspace,
          eq .task .task, eq .tasks .tasks, eq .integer .integer, eq .flag .flag]
        castExpr k test
      | _ => .error ("unsupported binary operator: " ++ op)
    | .call "not" [x] => castExpr k (.neg (← E .flag x))
    | .call "Set" [] => castExpr k .empty
    | .call "Set" [x] => castExpr k (.singleton (← E .task x))
    | .call "reads" [who,w] =>
      require (mode == .action) "helper call in closed expression"
      castExpr k (.reads (← E .person who) (← E .workspace w))
    | .call "tasksIn" [w] =>
      require (mode == .action) "helper call in closed expression"
      castExpr k (.tasksIn (← E .workspace w))
    | .call "home" [t] =>
      require (mode == .action) "helper call in closed expression"
      castExpr k (.home (← E .task t))
    | .method (.ident "People") "mapBy" [.ignoreLambda v] =>
      castExpr k (.mapPeople (← E .flag v))
    | .method a "get" [who] => castExpr k (.getLive (← E .live a) (← E .person who))
    | .method a "set" [who,v] =>
      castExpr k (.setLive (← E .live a) (← E .person who) (← E .flag v))
    | .method a "union" [b] => castExpr k (.union (← E .tasks a) (← E .tasks b))
    | .method a "exclude" [b] => castExpr k (.exclude (← E .tasks a) (← E .tasks b))
    | .method a "subseteq" [b] => castExpr k (.subset (← E .tasks a) (← E .tasks b))
    | .method a "contains" [b] => castExpr k (.contains (← E .tasks a) (← E .task b))
    | .method a "with" [.str n,v] =>
      match answerFields.find? (fun f => f.name == n) with
      | none => .error ("unknown record update: " ++ n)
      | some f => castExpr k (.withField f (← E .answer a) (← E f.sort v))
    | .field a n =>
      match answerFields.find? (fun f => f.name == n) with
      | none => .error ("unknown record field: " ++ n)
      | some f => castExpr k (.project f (← E .answer a))
    | .record fs =>
      require (fs.length == answerFields.length &&
        answerFields.all (fun f => fs.any (fun p => p.1 == f.name))) "record coverage/duplication"
      let field : (f : AnswerField) → R (Expr Γ f.sort) := fun f => do E f.sort (← lookupRhs f.name fs)
      castExpr k (.record (← field .active) (← field .who) (← field .sel)
        (← field .seen) (← field .rounds))
    | _ => .error "unsupported call, method, literal or lambda"

def guardRaws (ss : List Statement) : List Raw :=
  ss.filterMap fun s => match s with | .guard r => some r | .assign _ _ => none

def assignRaws (ss : List Statement) : List (String × Raw) :=
  ss.filterMap fun s => match s with | .assign n r => some (n,r) | .guard _ => none

def typeUpdates (fuel : Nat) (Γ : List Local) (mode : Mode) (ss : List Statement) : R (Updates Γ) := do
  let fs := assignRaws ss
  -- Equal length plus membership of every distinct required field entails
  -- exactly one assignment to every field; none can be foreign or duplicate.
  require (fs.length == allFields.length &&
    allFields.all (fun f => fs.any (fun p => p.1 == f.name))) "assignment coverage/duplication"
  let rhs : (f : Field) → R (Expr Γ f.sort) := fun f => do typeExpr fuel Γ mode f.sort (← lookupRhs f.name fs)
  pure ⟨← rhs .live, ← rhs .answer, ← rhs .shown, ← rhs .prefilled,
    ← rhs .appended, ← rhs .leaked, ← rhs .unverified, ← rhs .stale,
    ← rhs .unsigned, ← rhs .refused, ← rhs .label⟩

def typeBody : Nat → (Γ : List Local) → Mode → RawBody → R (Body Γ)
  | 0, _, _, _ => .error "type body fuel"
  | fuel+1, Γ, mode, .all ss => do
    let guards ← (guardRaws ss).mapM (typeExpr fuel Γ mode .flag)
    pure (.all guards (← typeUpdates fuel Γ mode ss))
  | fuel+1, Γ, mode, .letVal name rhs body => do
    require (mode == .action) "local val outside action"
    match allLocals.find? (fun l => l.name == name) with
    | none => .error ("unknown local val: " ++ name)
    | some l =>
      if fresh : l ∉ Γ then
        let v ← typeExpr fuel Γ mode l.sort rhs
        pure (.letVal l fresh v (← typeBody fuel (l :: Γ) mode body))
      else .error ("shadowed local: " ++ name)

def helperDecl (Γ : List Local) (k : Ty) (headerTokens ts : Tokens) : R (Expr Γ k) := do
  let raw ← parseHelper headerTokens ts
  typeExpr (48) Γ .closed k raw

def bodyDecl (Γ : List Local) (mode : Mode) (headerTokens ts : Tokens) : R (Body Γ) := do
  let raw ← parseBody headerTokens ts
  typeBody (48) Γ mode raw

def stateDecls : List Tokens :=
  [["var","live",":","str","->","bool"],
   ["var","answer",":","{","active",":","bool",",","who",":","str",",","sel",":","str",",",
     "seen",":","Set","[","str","]",",","rounds",":","int","}"],
   ["var","shown",":","Set","[","str","]"],
   ["var","prefilled",":","Set","[","str","]"],
   ["var","appended",":","int"],
   ["var","leaked",":","bool"], ["var","unverified",":","bool"], ["var","stale",":","bool"],
   ["var","unsigned",":","bool"], ["var","refused",":","bool"], ["var","label",":","str"]]

def readsHeader : Tokens :=
  ["pure","def","reads","(","who",":","str",",","w",":","str",")",":","bool","="]
def tasksInHeader : Tokens :=
  ["pure","def","tasksIn","(","w",":","str",")",":","Set","[","str","]","="]
def homeHeader : Tokens := ["pure","def","home","(","t",":","str",")",":","str","="]
def initHeader : Tokens := ["action","init","="]
def askHeader : Tokens := ["action","ask","(","who",":","str",",","sel",":","str",")",":","bool","="]
def toolHeader : Tokens := ["action","tool","(","named",":","str",")",":","bool","="]
def finishHeader : Tokens := ["action","finish","(","ids",":","Set","[","str","]",")",":","bool","="]
def revokeHeader : Tokens := ["action","revoke","(","who",":","str",")",":","bool","="]
def prefillHeader : Tokens := ["action","prefill","(","t",":","str",")",":","bool","="]
def signHeader : Tokens := ["action","sign","(","who",":","str",",","t",":","str",")",":","bool","="]

def declAt (ds : List Tokens) (n : Nat) : R Tokens :=
  match ds[n]? with | some ts => .ok ts | none => .error "missing declaration"

abbrev DeclSource := Nat → R Tokens

def checkSchema (get : DeclSource) : R Unit := do
  let ds ← (List.range 11).mapM (fun n => get (8 + n))
  require (ds == stateDecls) "state signature substitution"

def extractReads (get : DeclSource) : R (Expr [.who,.w] .flag) :=
  get 5 >>= helperDecl [.who,.w] .flag readsHeader
def extractTasksIn (get : DeclSource) : R (Expr [.w] .tasks) :=
  get 6 >>= helperDecl [.w] .tasks tasksInHeader
def extractHome (get : DeclSource) : R (Expr [.t] .workspace) :=
  get 7 >>= helperDecl [.t] .workspace homeHeader
def extractInit (get : DeclSource) : R (Body []) :=
  get 19 >>= bodyDecl [] .closed initHeader
def extractAsk (get : DeclSource) : R (Body [.who,.sel]) :=
  get 20 >>= bodyDecl [.who,.sel] .action askHeader
def extractTool (get : DeclSource) : R (Body [.named]) :=
  get 21 >>= bodyDecl [.named] .action toolHeader
def extractFinish (get : DeclSource) : R (Body [.ids]) :=
  get 22 >>= bodyDecl [.ids] .action finishHeader
def extractRevoke (get : DeclSource) : R (Body [.who]) :=
  get 23 >>= bodyDecl [.who] .action revokeHeader
def extractPrefill (get : DeclSource) : R (Body [.t]) :=
  get 24 >>= bodyDecl [.t] .action prefillHeader
def extractSign (get : DeclSource) : R (Body [.who,.t]) :=
  get 25 >>= bodyDecl [.who,.t] .action signHeader

/-- The internal elaborator is called only after the existing module,
    declaration, finite-carrier, choice, predicate and instance checks.
    Separate declaration queries permit small kernel conversion receipts. -/
def extractFrom (get : DeclSource) : R Program := do
  checkSchema get
  pure ⟨← extractReads get, ← extractTasksIn get, ← extractHome get,
    ← extractInit get, ← extractAsk get, ← extractTool get, ← extractFinish get,
    ← extractRevoke get, ← extractPrefill get, ← extractSign get⟩

def extractDecls (ds : List Tokens) : R Program := extractFrom (declAt ds)

def inputDecl (i : Input) : DeclSource := fun n =>
  match i.decls[n]? with
  | some rows => lexRows rows
  | none => .error "missing chunk"

def extractChecked (i : Input) : R Program := do
  require (BizKitQuintAssistantBoundary.checkInput i) "invalid source boundary"
  extractFrom (inputDecl i)

/-- Unsegmented extraction for the independent executable receipt and for
    testing that the untrusted embedding partition cannot hide source. -/
def extractRows (rows : List String) : R Program := do
  let ts ← lexRows rows
  BizKitQuintAssistantBoundary.checkTokens ts
  let (ds, _) ← BizKitQuintAssistantBoundary.splitAux (ts.length+1) (ts.drop 3) [] [] []
  extractDecls ds


/-- A successful structural receipt compares the entire typed term (including
    every operator, target, literal, binder and branch), not a hash. -/
def agreesWith {α : Type} [DecidableEq α] (r : R α) (expected : α) : Bool :=
  match r with
  | .ok x => decide (x = expected)
  | .error _ => false

theorem agreesWith_iff {α : Type} [DecidableEq α] (r : R α) (expected : α) :
    agreesWith r expected = true ↔ r = .ok expected := by
  cases r <;> simp [agreesWith]

end BizKitQuintAssistantBodyExtract

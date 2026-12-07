import BizKitQuintAssistantBoundary

/-! Total parser for the expression/body fragment of task_host_assistant.
    Reuse the pinned ASCII lexer, but do not treat any action/helper body
    as an opaque token list. Fuel exhaustion and unconsumed tokens fail.
    This is a deliberately restricted grammar, not the Quint frontend. -/
namespace BizKitQuintAssistantBodyParser
open BizKitQuintAssistantBoundary (R require lexRows)

abbrev Tokens := List String

inductive Raw where
  | ident (name : String)
  | str (value : String)
  | num (value : Nat)
  | call (name : String) (args : List Raw)
  | method (base : Raw) (name : String) (args : List Raw)
  | field (base : Raw) (name : String)
  | record (fields : List (String × Raw))
  | cond (test yes no : Raw)
  | bin (op : String) (left right : Raw)
  | ignoreLambda (body : Raw)

inductive Statement where
  | guard (test : Raw)
  | assign (field : String) (rhs : Raw)

inductive RawBody where
  | letVal (name : String) (rhs : Raw) (body : RawBody)
  | all (statements : List Statement)

def peek (ts : Tokens) : String := ts.headD ""
def pop : Tokens → R (String × Tokens)
  | [] => .error "unexpected end of input"
  | t :: ts => .ok (t, ts)

def expect (word : String) (ts : Tokens) : R Tokens := do
  let (t, rest) ← pop ts
  require (t == word) ("expected " ++ word ++ ", got " ++ t)
  pure rest

def expectAll (words : Tokens) (ts : Tokens) : R Tokens :=
  words.foldlM (fun rest w => expect w rest) ts

def isName (t : String) : Bool :=
  match t.toList with
  | [] => false
  | c :: cs => (c.isAlpha || c == '_') &&
      cs.all BizKitQuintAssistantBoundary.identRest &&
      !(["if", "else", "val", "all", "any", "action", "pure", "def", "var",
         "const", "nondet", "module", "import", "and", "or"].contains t)

def readName (ts : Tokens) : R (String × Tokens) := do
  let (t, rest) ← pop ts
  require (isName t) ("expected identifier, got " ++ t)
  pure (t, rest)

-- ASCII decimal recognition uses the same character operations as the
-- kernel-computable boundary lexer; no library string parser with opaque
-- termination/conversion proofs is needed.
def decimal? (t : String) : Option Nat :=
  match t.toList with
  | [] => none
  | cs => if cs.all Char.isDigit then
      some (cs.foldl (fun n c => 10*n + (c.toNat - '0'.toNat)) 0)
    else none

def precedence (op : String) : Nat :=
  if op == "or" then 1
  else if op == "and" then 2
  else if ["==", "!=", "<", "<=", ">"].contains op then 3
  else if op == "+" then 4
  else 0

mutual
  def expression : Nat → Nat → Tokens → R (Raw × Tokens)
    | 0, _, _ => .error "expression fuel"
    | fuel+1, prec, ts => do
      let (head, rest) ← parsePrefix fuel ts
      let (head, rest) ← parsePostfix fuel head rest
      infixTail fuel prec head rest

  def parsePrefix : Nat → Tokens → R (Raw × Tokens)
    | 0, _ => .error "prefix fuel"
    | fuel+1, ts => do
      let (t, rest) ← pop ts
      match t with
      | "if" => do
        let rest ← expect "(" rest
        let (test, rest) ← expression fuel 1 rest
        let rest ← expect ")" rest
        let (yes, rest) ← expression fuel 1 rest
        let rest ← expect "else" rest
        let (no, rest) ← expression fuel 1 rest
        pure (.cond test yes no, rest)
      | "(" => do
        let (v, rest) ← expression fuel 1 rest
        pure (v, ← expect ")" rest)
      | "{" => do
        let (fs, rest) ← recordFields fuel rest
        pure (.record fs, rest)
      | "_" => do
        let rest ← expect "=>" rest
        let (v, rest) ← expression fuel 1 rest
        pure (.ignoreLambda v, rest)
      | _ =>
        if t.startsWith "\"" && t.endsWith "\"" then
          pure (.str (String.ofList (t.toList.drop 1 |>.take (t.toList.length - 2))), rest)
        else if let some n := decimal? t then pure (.num n, rest)
        else do
          require (isName t) ("unsupported expression prefix: " ++ t)
          if peek rest == "(" then
            let (args, rest) ← arguments fuel (rest.drop 1)
            pure (.call t args, rest)
          else pure (.ident t, rest)

  def parsePostfix : Nat → Raw → Tokens → R (Raw × Tokens)
    | 0, _, _ => .error "postfix fuel"
    | fuel+1, base, "." :: ts => do
      let (name, rest) ← readName ts
      if peek rest == "(" then
        let (args, rest) ← arguments fuel (rest.drop 1)
        parsePostfix fuel (.method base name args) rest
      else parsePostfix fuel (.field base name) rest
    | _+1, base, ts => .ok (base, ts)

  def infixTail : Nat → Nat → Raw → Tokens → R (Raw × Tokens)
    | 0, _, _, _ => .error "infix fuel"
    | fuel+1, prec, left, ts => do
      let op := peek ts
      let p := precedence op
      if p == 0 || p < prec then pure (left, ts)
      else
        let (right, rest) ← expression fuel (p+1) (ts.drop 1)
        infixTail fuel prec (.bin op left right) rest

  def arguments : Nat → Tokens → R (List Raw × Tokens)
    | 0, _ => .error "arguments fuel"
    | _+1, ")" :: ts => .ok ([], ts)
    | fuel+1, ts => do
      let (arg, rest) ← expression fuel 1 ts
      match rest with
      | ")" :: tail => pure ([arg], tail)
      | "," :: tail =>
        require (peek tail != ")") "trailing call comma"
        let (args, tail) ← arguments fuel tail
        pure (arg :: args, tail)
      | _ => .error "expected closing argument delimiter"

  def recordFields : Nat → Tokens → R (List (String × Raw) × Tokens)
    | 0, _ => .error "record fuel"
    | _+1, "}" :: ts => .ok ([], ts)
    | fuel+1, ts => do
      let (name, rest) ← readName ts
      let rest ← expect ":" rest
      let (rhs, rest) ← expression fuel 1 rest
      match rest with
      | "}" :: tail => pure ([(name, rhs)], tail)
      | "," :: tail =>
        let (fs, tail) ← recordFields fuel tail
        pure ((name,rhs) :: fs, tail)
      | _ => .error "expected closing record delimiter"
end

def statement (fuel : Nat) (ts : Tokens) : R (Statement × Tokens) :=
  match ts with
  | name :: "'" :: "=" :: rest => do
    require (isName name) "invalid primed target"
    let (rhs, rest) ← expression fuel 1 rest
    pure (.assign name rhs, rest)
  | _ => do
    let (test, rest) ← expression fuel 1 ts
    pure (.guard test, rest)

def statements : Nat → Tokens → R (List Statement × Tokens)
  | 0, _ => .error "all statements fuel"
  | _+1, "}" :: ts => .ok ([], ts)
  | fuel+1, ts => do
    let (st, rest) ← statement fuel ts
    match rest with
    | "}" :: tail => pure ([st], tail)
    | "," :: tail => do
      let (sts, rest) ← statements fuel tail
      pure (st :: sts, rest)
    | _ => .error "expected comma or end of all block"

-- The only body form is all {...}, optionally preceded by sequential,
-- lexically scoped val bindings inside one outer brace pair.
def scopedBody : Nat → Tokens → R (RawBody × Tokens)
  | 0, _ => .error "body fuel"
  | fuel+1, "val" :: ts => do
    let (name, rest) ← readName ts
    let rest ← expect "=" rest
    let (rhs, rest) ← expression fuel 1 rest
    let (body, rest) ← scopedBody fuel rest
    pure (.letVal name rhs body, rest)
  | fuel+1, "all" :: "{" :: ts => do
    let (sts, rest) ← statements fuel ts
    pure (.all sts, rest)
  | _+1, _ => .error "expected val or all"

def parseBody (headerTokens : Tokens) (ts : Tokens) : R RawBody := do
  let ts ← expectAll headerTokens ts
  let fuel := 48
  let (body, rest) ←
    if peek ts == "{" then do
      let (body, rest) ← scopedBody fuel (ts.drop 1)
      pure (body, ← expect "}" rest)
    else do
      require (peek ts == "all") "unscoped body"
      scopedBody fuel ts
  require rest.isEmpty "unconsumed action tokens"
  pure body

def parseHelper (headerTokens : Tokens) (ts : Tokens) : R Raw := do
  let ts ← expectAll headerTokens ts
  let (rhs, rest) ← expression (48) 1 ts
  require rest.isEmpty "unconsumed helper tokens"
  pure rhs

end BizKitQuintAssistantBodyParser

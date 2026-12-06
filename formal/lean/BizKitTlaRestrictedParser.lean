import Init

/-! A deliberately small, total recognizer for the OperationsChat fragment.
    Parse the actual text, not a source hash or a Python-supplied AST.
    Columns delimit the supported leading-junction and LET lists.
    No general TLA+ front-end or unsupported-syntax recovery is claimed. -/
namespace BizKitTlaRestrictedParser

structure Token where
  text : String
  line : Nat
  col : Nat
  deriving Repr, DecidableEq

inductive Raw where
  | id (name : String)
  | str (value : String)
  | tree (kind : String) (args : Raw)
  | nil
  | cons (head tail : Raw)
  deriving Repr, DecidableEq

def Raw.node (kind : String) (args : List Raw) : Raw :=
  .tree kind (args.foldr Raw.cons Raw.nil)

abbrev Result := Except String
abbrev Tokens := List Token

def err (msg : String) : Result α := .error msg

def need (b : Bool) (msg : String) : Result Unit :=
  if b then .ok () else err msg

def chars (xs : List Char) := String.ofList xs
def identStart (c : Char) := c.isAlpha
def identRest (c : Char) := c.isAlphanum || c == '_'
def identifier (s : String) : Bool :=
  match s.toList with
  | [] => false
  | c :: cs => identStart c && cs.all identRest

def symbol (s : String) (line col : Nat) : Token := ⟨s, line, col⟩

-- Lexical scope is ASCII names, unescaped string literals, and the listed
-- operators. Comment scanning does not mistake comment delimiters in strings
-- for comments; comments preserve line/column boundaries.
def lexAux : Nat → List Char → Nat → Nat → Nat → Result (Tokens × Nat)
  | _, [], _, _, depth => .ok ([],depth)
  | 0, _ :: _, _, _, _ => err "lexer fuel"
  | fuel+1, c :: cs, line, col, depth => do
    if depth != 0 then
      match c :: cs with
      | '(' :: '*' :: rest => lexAux fuel rest line (col+2) (depth+1)
      | '*' :: ')' :: rest => lexAux fuel rest line (col+2) (depth-1)
      | '\n' :: rest => lexAux fuel rest (line+1) 0 depth
      | _ => lexAux fuel cs line (col+1) depth
    else if c == '\n' then lexAux fuel cs (line+1) 0 0
    else if c == ' ' then lexAux fuel cs line (col+1) 0
    else
      let emit := fun (s : String) (rest : List Char) (width : Nat) => do
        let (tail, depth) ← lexAux fuel rest line (col+width) 0
        pure (symbol s line col :: tail, depth)
      match c :: cs with
      | '(' :: '*' :: rest => lexAux fuel rest line (col+2) 1
      | '\\' :: '*' :: rest =>
        let skipped := rest.takeWhile (· != '\n')
        lexAux fuel (rest.drop skipped.length) line (col+2+skipped.length) 0
      | '"' :: rest =>
        let value := rest.takeWhile (fun x => x != '"' && x != '\n' && x != '\\')
        match rest.drop value.length with
        | '"' :: tail => emit (chars ('"' :: value ++ ['"'])) tail (value.length+2)
        | _ => err "unsupported or unclosed string literal"
      | '/' :: '\\' :: rest => emit "/\\" rest 2
      | '\\' :: '/' :: rest => emit "\\/" rest 2
      | '<' :: '<' :: rest => emit "<<" rest 2
      | '>' :: '>' :: rest => emit ">>" rest 2
      | '=' :: '>' :: rest => emit "=>" rest 2
      | '~' :: '>' :: rest => emit "~>" rest 2
      | '[' :: ']' :: rest => emit "[]" rest 2
      | '\\' :: rest =>
        let word := rest.takeWhile Char.isAlpha
        let op := chars ('\\' :: word)
        need (["\\", "\\in", "\\notin", "\\subseteq", "\\cup", "\\A", "\\E"].contains op)
          ("unsupported slash operator: " ++ op)
        emit op (rest.drop word.length) (1+word.length)
      | '-' :: _ =>
        let run := (c :: cs).takeWhile (· == '-')
        need (run.length ≥ 4) "short module divider"
        emit "---" ((c :: cs).drop run.length) run.length
      | '=' :: _ =>
        let run := (c :: cs).takeWhile (· == '=')
        let len := run.length
        need (len == 1 || len == 2 || len ≥ 4) "unsupported equals run"
        emit (if len ≥ 4 then "===" else chars run) ((c :: cs).drop len) len
      | _ =>
        if identStart c then
          let restName := cs.takeWhile identRest
          let tail := cs.drop restName.length
          let nm := c :: restName
          match tail with
          | '\'' :: tail' => emit (chars (nm ++ ['\''])) tail' (nm.length+1)
          | _ => emit (chars nm) tail nm.length
        else if ['(', ')', '{', '}', ',', '#', '~', ':', '[', ']', '_'].contains c then
          emit (chars [c]) cs 1
        else err ("unsupported character at " ++ toString line ++ ":" ++ toString col)

def lex (source : String) : Result Tokens := do
  let (ts, depth) ← lexAux (source.toList.length+1) source.toList 1 0 0
  need (depth == 0) "unclosed comment"
  pure ts

/-- The exact line list (including a final empty line, if any) comes from
    splitting the pinned ASCII bytes at LF. Carry the lexical comment state
    across lines. No independently supplied AST or comments are discarded
    by the embedding script. -/
def lexLine (line depth : Nat) (text : String) : Result (Tokens × Nat) :=
  lexAux (text.toList.length+1) text.toList line 0 depth

def lexLines : List String → Nat → Nat → Result (Tokens × Nat)
  | [], _, depth => .ok ([],depth)
  | row :: rows, line, depth => do
    let (ts,d) ← lexLine line depth row
    let (tail,fin) ← lexLines rows (line+1) d
    pure (ts ++ tail,fin)

def lexSource (lines : List String) : Result Tokens := do
  let (ts, depth) ← lexLines lines 1 0
  need (depth == 0) "unclosed comment"
  pure ts

def peek (ts : Tokens) : String :=
  match ts with | [] => "" | t :: _ => t.text

def pop (ts : Tokens) : Result (Token × Tokens) :=
  match ts with | [] => err "unexpected end of input" | t :: rest => .ok (t, rest)

def expect (word : String) (ts : Tokens) : Result Tokens := do
  let (tok, rest) ← pop ts
  need (tok.text == word) ("expected " ++ word ++ ", got " ++ tok.text)
  pure rest

def expectations (words : List String) (ts : Tokens) : Result Tokens :=
  words.foldlM (fun ts word => expect word ts) ts

def readId (ts : Tokens) : Result (String × Tokens) := do
  let (t, rest) ← pop ts
  need (identifier t.text) ("expected identifier: " ++ t.text)
  pure (t.text, rest)

def isString (s : String) : Bool :=
  s.startsWith "\"" && s.endsWith "\""

def unquote (s : String) : String := chars (s.toList.drop 1 |>.take (s.toList.length-2))

def unary (op : String) (v : Raw) := Raw.node op [v]
def binary (op : String) (l r : Raw) := Raw.node op [l,r]
def call (n : String) (xs : List Raw) := Raw.node "call" (.id n :: xs)
def conj (l r : Raw) := binary "/\\" l r
def disj (l r : Raw) := binary "\\/" l r

-- Only the fixities used in the reviewed fragment. The grammar/certificate
-- does not claim a parse for arbitrary mixed or chained TLA+ operators.
def precedence (op : String) : Nat :=
  if op == "~>" then 1
  else if op == "=>" then 2
  else if op == "\\/" then 3
  else if op == "/\\" then 4
  else if ["=", "#", "\\in", "\\notin", "\\subseteq"].contains op then 5
  else if ["\\cup", "\\"].contains op then 6
  else 0

mutual
  def expression : Nat → Nat → Tokens → Result (Raw × Tokens)
    | 0, _, _ => err "expression fuel"
    | fuel+1, prec, ts => do
      let (head, rest) ← parsePrefix fuel ts
      infixTail fuel prec head rest

  def parsePrefix : Nat → Tokens → Result (Raw × Tokens)
    | 0, _ => err "prefix fuel"
    | fuel+1, ts => do
      let (t, rest) ← pop ts
      match t.text with
      | "IF" => do
        let (c, rest) ← expression fuel 1 rest
        let rest ← expect "THEN" rest
        let (a, rest) ← expression fuel 1 rest
        let rest ← expect "ELSE" rest
        let (b, rest) ← expression fuel 1 rest
        pure (.node "if" [c,a,b], rest)
      | "~" => do
        let (v, rest) ← expression fuel 7 rest
        pure (unary "~" v, rest)
      | "(" => do
        let (v, rest) ← expression fuel 1 rest
        let rest ← expect ")" rest
        pure (v, rest)
      | "{" | "<<" => do
        let (xs, rest) ← arguments fuel (if t.text == "{" then "}" else ">>") rest
        pure (.node (if t.text == "{" then "set" else "tuple") xs, rest)
      | "\\A" | "\\E" => do
        let (n, rest) ← readId rest
        let rest ← expect "\\in" rest
        let (dom, rest) ← expression fuel 1 rest
        let rest ← expect ":" rest
        let (body, rest) ← expression fuel 1 rest
        pure (.node t.text [.id n, dom, body], rest)
      | "UNCHANGED" => do
        let (v, rest) ← expression fuel 7 rest
        pure (unary "UNCHANGED" v, rest)
      | "[]" => do
        let rest ← expect "[" rest
        let (n, rest) ← readId rest
        let rest ← expect "]" rest
        let rest ← expect "_" rest
        let (v, rest) ← readId rest
        pure (.node "alwaysBox" [.id n, .id v], rest)
      | s =>
        if isString s then pure (.str (unquote s), rest)
        else do
          need ((identifier s || (s.endsWith "'" && identifier (chars (s.toList.take (s.toList.length-1))))) &&
            !(["LET", "IN", "THEN", "ELSE", "MODULE", "CONSTANTS", "VARIABLES"].contains s))
            ("unsupported prefix: " ++ s)
          if peek rest == "(" then
            let (xs, rest) ← arguments fuel ")" (rest.drop 1)
            pure (call s xs, rest)
          else pure (.id s, rest)

  def arguments : Nat → String → Tokens → Result (List Raw × Tokens)
    | 0, _, _ => err "argument fuel"
    | fuel+1, close, ts => do
      if peek ts == close then pure ([], ts.drop 1)
      else
        let (e, rest) ← expression fuel 1 ts
        if peek rest == close then pure ([e], rest.drop 1)
        else
          let rest ← expect "," rest
          need (peek rest != close) "trailing comma"
          let (es, rest) ← arguments fuel close rest
          pure (e :: es, rest)

  def infixTail : Nat → Nat → Raw → Tokens → Result (Raw × Tokens)
    | 0, _, _, _ => err "infix fuel"
    | fuel+1, prec, l, ts => do
      let op := peek ts
      let p := precedence op
      if p == 0 || p < prec then pure (l, ts)
      else
        let (r, rest) ← expression fuel (p+1) (ts.drop 1)
        infixTail fuel prec (binary op l r) rest
end

def completeExpression (ts : Tokens) : Result Raw := do
  let (e, rest) ← expression 64 1 ts
  need rest.isEmpty ("unconsumed expression: " ++ peek rest)
  pure e

-- Leading junction lists have an alignment and scope distinct from inline
-- infix connectives. In particular, the second bullet of Next is OUTSIDE
-- the existential over Places, including when Places is empty.
def junctionParts (op : String) (col : Nat) (line : Nat) :
    Tokens → Tokens → List Tokens
  | [], acc => [acc.reverse]
  | t :: ts, acc =>
    if t.text == op && t.col == col && t.line > line then
      acc.reverse :: junctionParts op col t.line ts []
    else junctionParts op col line ts (t :: acc)

def clauses (ts : Tokens) : Result Raw := do
  match ts with
  | [] => err "empty body"
  | t :: tail =>
    if t.text == "/\\" || t.text == "\\/" then
      let parts := junctionParts t.text t.col t.line tail []
      let es ← parts.mapM completeExpression
      match es with
      | [] => err "empty junction"
      | e :: es => pure (es.foldl (binary t.text) e)
    else completeExpression ts

-- The supported LET bindings are aligned, sequential, nonrecursive
-- zero-argument definitions. The typed certificate checks their names,
-- scope and use. No general LET/operator-parameter grammar is assumed.
def bindingParts (col : Nat) (line : Nat) :
    Tokens → Tokens → List Tokens
  | [], acc => [acc.reverse]
  | t :: ts, acc =>
    if identifier t.text && peek ts == "==" && t.col == col && t.line > line then
      acc.reverse :: bindingParts col t.line ts [t]
    else bindingParts col line ts (t :: acc)

def parseBinding (ts : Tokens) : Result (String × Raw) := do
  let (n, tail) ← readId ts
  let tail ← expect "==" tail
  let rhs ← completeExpression tail
  pure (n, rhs)

def body (ts : Tokens) : Result Raw := do
  if peek ts != "LET" then clauses ts
  else
    let rest := ts.drop 1
    let bs := rest.takeWhile (fun t => t.text != "IN")
    let tail ← expect "IN" (rest.drop bs.length)
    let (first, _) ← pop bs
    let bindings ← (bindingParts first.col first.line bs []).mapM parseBinding
    need (!bindings.isEmpty) "empty LET"
    let e ← clauses tail
    pure (bindings.foldr (fun (n,rhs) acc => .node "let" [.id n,rhs,acc]) e)

structure Definition where
  name : String
  params : List String
  expr : Raw
  deriving Repr, DecidableEq

def fields : List String := ["chatAt", "expanded", "snapshot", "slots", "parent", "lost"]

def identifiers : Nat → String → Tokens → Result (List String × Tokens)
  | 0, _, _ => err "identifier list fuel"
  | fuel+1, close, ts => do
    let (n, rest) ← readId ts
    if peek rest == close then pure ([n], rest.drop 1)
    else
      let rest ← expect "," rest
      let (ns, rest) ← identifiers fuel close rest
      pure (n :: ns, rest)

def definitions : Nat → Tokens → Result (List Definition)
  | 0, _ => err "definition fuel"
  | fuel+1, ts => do
    let (tok, rest) ← pop ts
    need (tok.col == 0) "top-level definition must start at column zero"
    if tok.text == "===" then
      need rest.isEmpty "trailing module content"
      pure []
    else if tok.text == "---" then definitions fuel rest
    else
      need (identifier tok.text) ("bad definition: " ++ tok.text)
      let (params, rest) ← if peek rest == "(" then identifiers fuel ")" (rest.drop 1)
        else pure ([],rest)
      let rest ← expect "==" rest
      -- Same-line tokens belong to the RHS. Continuations are indented.
      let rhs := rest.takeWhile (fun t => t.col != 0 || t.line == tok.line)
      let expr ← body rhs
      let others ← definitions fuel (rest.drop rhs.length)
      pure (⟨tok.text,params,expr⟩ :: others)

def parseSentinel (ts : Tokens) : Result (Definition × Tokens) := do
  let (n, rest) ← readId ts
  let rest ← expect "==" rest
  let (value, rest) ← pop rest
  need (isString value.text) "sentinel must be a literal string"
  pure (⟨n,[],.str (unquote value.text)⟩, rest)

def parseHeaderTokens (ts : Tokens) : Result (List Definition × Tokens) := do
  let rest ← expectations ["---","MODULE","OperationsChat","---","EXTENDS","FiniteSets",
    "CONSTANTS","Places",",","BugLookup",",","BugEarlyReturn"] ts
  let (n, rest) ← parseSentinel rest
  let (t, rest) ← parseSentinel rest
  let (d, rest) ← parseSentinel rest
  let rest ← expectations ["VARIABLES","chatAt",",","expanded",",","snapshot",",","slots",",","parent",",","lost"] rest
  pure ([n,t,d],rest)

def parseModuleTokens (ts : Tokens) : Result (List Definition) := do
  let (header, rest) ← parseHeaderTokens ts
  let ds ← definitions (rest.length+1) rest
  let ds := header ++ ds
  need ((ds.map Definition.name).eraseDups.length == ds.length) "duplicate definition"
  pure ds

def parseUnchunkedModule (source : List String) : Result (List Definition) := do
  let ts ← lexSource source
  parseModuleTokens ts

-- Chunk receipts keep normalization small. Each chunk starts and ends on
-- whole lines with outside-comment lexical state. A claimed token list is
-- accepted only with a kernel proof of every line's scanner result.
inductive ScanCert : List String → Nat → Nat → Tokens → Nat → Prop
  | nil (line depth : Nat) : ScanCert [] line depth [] depth
  | cons {row rows line depth middle nextDepth ts tail}
      (head : lexLine line depth row = .ok (ts,middle))
      (rest : ScanCert rows (line+1) middle tail nextDepth) :
      ScanCert (row :: rows) line depth (ts ++ tail) nextDepth

theorem ScanCert.sound {rows line depth ts final}
    (h : ScanCert rows line depth ts final) :
    lexLines rows line depth = .ok (ts,final) := by
  induction h with
  | nil => rfl
  | cons head _ ih =>
    simp only [lexLines, head, bind, Except.bind, ih, pure, Except.pure]

theorem ScanCert.closed {rows ts} (h : ScanCert rows 1 0 ts 0) :
    lexSource rows = .ok ts := by
  unfold lexSource
  rw [h.sound]
  rfl

structure ModuleInput where
  header : List String
  definitions : List (List String)
  footer : List String

def ModuleInput.lines (x : ModuleInput) : List String :=
  x.header ++ x.definitions.flatten ++ x.footer

def parseHeader (ts : Tokens) : Result (List Definition) := do
  let (ds, rest) ← parseHeaderTokens ts
  need rest.isEmpty "trailing header content"
  pure ds

def parseSingle (ts : Tokens) : Result Definition := do
  -- The same definition parser used by the unchunked path. Supply an
  -- internal end delimiter; the original chunk must consist of exactly
  -- one whole definition (optional separator/comments carry no semantics).
  need (ts.all (fun t => t.text != "===")) "unexpected module end"
  let ds ← definitions 5 (ts ++ [⟨"===",99999,0⟩])
  match ds with
  | [d] => pure d
  | _ => err "expected one complete definition"

def parseHeaderText (rows : List String) : Result (List Definition) :=
  lexSource rows >>= parseHeader

def parseSingleText (rows : List String) : Result Definition :=
  lexSource rows >>= parseSingle

def parseFooterText (rows : List String) : Result Unit := do
  let ts ← lexSource rows
  let rest ← expect "===" ts
  need rest.isEmpty "trailing footer content"

def parseModule (source : ModuleInput) : Result (List Definition) := do
  let hs ← parseHeaderText source.header
  let ds ← source.definitions.mapM parseSingleText
  parseFooterText source.footer
  let ds := hs ++ ds
  need ((ds.map Definition.name).eraseDups.length == ds.length) "duplicate definition"
  pure ds

structure Config where
  spec : String
  places : List String
  lookup : Bool
  earlyReturn : Bool
  invariants : List String
  property : String
  deriving Repr, BEq, DecidableEq

def readFlag (ts : Tokens) : Result (Bool × Tokens) := do
  let (t, rest) ← pop ts
  need (t.text == "TRUE" || t.text == "FALSE") "expected Boolean constant"
  pure (t.text == "TRUE", rest)

def stringSet : Nat → Tokens → Result (List String × Tokens)
  | 0, _ => err "config set fuel"
  | fuel+1, ts => do
    if peek ts == "}" then pure ([],ts.drop 1)
    else
      let (t, rest) ← pop ts
      need (isString t.text) "expected place string"
      let x := unquote t.text
      if peek rest == "}" then pure ([x],rest.drop 1)
      else
        let rest ← expect "," rest
        need (peek rest != "}") "trailing config comma"
        let (xs, rest) ← stringSet fuel rest
        pure (x :: xs, rest)

def parseConfig (source : String) : Result Config := do
  let ts ← lex source
  let rest ← expect "SPECIFICATION" ts
  let (spec, rest) ← readId rest
  let rest ← expectations ["CONSTANTS","Places","=","{"] rest
  let (ps, rest) ← stringSet (rest.length+1) rest
  need (ps.eraseDups.length == ps.length) "duplicate place"
  need (ps.all (fun p => !(["none","tile","detached"].contains p))) "sentinel collision"
  let rest ← expectations ["BugLookup","="] rest
  let (lookup, rest) ← readFlag rest
  let rest ← expectations ["BugEarlyReturn","="] rest
  let (early, rest) ← readFlag rest
  let (inv, rest) ← if peek rest == "INVARIANTS" then
      let xs := (rest.drop 1).takeWhile (fun t => t.text != "PROPERTY")
      do
        need (!xs.isEmpty && xs.all (fun t => identifier t.text)) "invalid invariant list"
        pure (xs.map Token.text, rest.drop (xs.length+1))
    else pure ([],rest)
  let rest ← expect "PROPERTY" rest
  let (property, rest) ← readId rest
  need rest.isEmpty "trailing configuration content"
  pure ⟨spec,ps,lookup,early,inv,property⟩

end BizKitTlaRestrictedParser

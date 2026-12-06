import BizKitTlaRestrictedParser
import BizKitOperationsChat

/-! The typed relational fragment used by OperationsChat. Values are
    separated by sort. Sets are extensional membership predicates, not
    finite samples. Source atoms keep all three sentinels distinct from
    each other and from Places. Primed reads inspect the AFTER valuation,
    independently of the order of conjuncts. -/
namespace BizKitTlaChatAST

open BizKitOperationsChat
open BizKitTlaRestrictedParser (Raw binary unary call)

inductive Ty | flag | atom | atoms | flags
  deriving DecidableEq, Repr

inductive Atom (P : Type)
  | absent | tile | detached | place (p : P)
  deriving DecidableEq, Repr

inductive Sentinel | absent | tile | detached
  deriving DecidableEq, Repr

def Sentinel.name : Sentinel → String
  | .absent => "None" | .tile => "Tile" | .detached => "Detached"

def Sentinel.literal : Sentinel → String
  | .absent => "none" | .tile => "tile" | .detached => "detached"

def Sentinel.atom (P : Type) : Sentinel → Atom P
  | .absent => .absent | .tile => .tile | .detached => .detached

abbrev Val (P : Type) : Ty → Type
  | .flag => Bool
  | .atom => Atom P
  | .atoms => Atom P → Bool
  | .flags => Bool → Bool

inductive Field | chatAt | expanded | snapshot | slots | parent | lost
  deriving DecidableEq, Repr

def Field.name : Field → String
  | .chatAt => "chatAt" | .expanded => "expanded" | .snapshot => "snapshot"
  | .slots => "slots" | .parent => "parent" | .lost => "lost"

def Field.sort : Field → Ty
  | .chatAt | .parent => .atom
  | .expanded | .slots => .atoms
  | .snapshot | .lost => .flag

def allFields : List Field := [.chatAt,.expanded,.snapshot,.slots,.parent,.lost]

def targetAtom {P : Type} : Option P → Atom P
  | none => .absent | some p => .place p

def parentAtom {P : Type} : Parent P → Atom P
  | .tile => .tile | .detached => .detached | .panel p => .place p

def atomSet {P : Type} (f : P → Bool) : Atom P → Bool
  | .place p => f p
  | _ => false

def places {P : Type} : Atom P → Bool := atomSet (fun _ => true)

def Field.get {P : Type} (s : State P) : (f : Field) → Val P f.sort
  | .chatAt => targetAtom s.chatAt
  | .expanded => atomSet s.expanded
  | .snapshot => s.snapshot
  | .slots => atomSet s.slots
  | .parent => parentAtom s.parent
  | .lost => s.lost

-- Local identifiers have disjoint, reviewed lexical names and fixed sorts.
-- Membership witnesses prohibit free references; freshness prohibits shadowed
-- names in the reviewed fragment (general TLA+ shadowing is not admitted).
inductive Local | p | at | exp | snap | rebuilt | torn | newSlots | home | found
  deriving DecidableEq, Repr

def Local.name : Local → String
  | .p => "p" | .at => "at" | .exp => "exp" | .snap => "snap"
  | .rebuilt => "rebuilt" | .torn => "detached" | .newSlots => "newSlots"
  | .home => "home" | .found => "found"

def Local.sort : Local → Ty
  | .p | .at | .torn | .home => .atom
  | .exp | .newSlots => .atoms
  | .snap | .rebuilt | .found => .flag

abbrev Env (P : Type) := (l : Local) → Val P l.sort

def emptyEnv (P : Type) : Env P
  | .p | .at | .torn | .home => .absent
  | .exp | .newSlots => fun _ => false
  | .snap | .rebuilt | .found => false

def bind {P : Type} (e : Env P) (l : Local) (v : Val P l.sort) : Env P :=
  fun k => if h : l = k then h ▸ v else e k

def renderEnv {P : Type} (target : Atom P) (exp : Atom P → Bool) (snap : Bool) : Env P :=
  bind (bind (bind (emptyEnv P) .at target) .exp exp) .snap snap

def placeEnv {P : Type} (p : P) : Env P := bind (emptyEnv P) .p (.place p)

inductive Bug | lookup | earlyReturn
  deriving DecidableEq, Repr

def Bug.name : Bug → String
  | .lookup => "BugLookup" | .earlyReturn => "BugEarlyReturn"

def Bug.get (b : Bugs) : Bug → Bool
  | .lookup => b.lookup | .earlyReturn => b.earlyReturn

inductive Expr (Γ : List Local) : Ty → Type
  | flag (b : Bool) : Expr Γ .flag
  | sentinel (t : Sentinel) : Expr Γ .atom
  | field (f : Field) (prime : Bool := false) : Expr Γ f.sort
  | local (l : Local) (bound : l ∈ Γ) : Expr Γ l.sort
  | bug (b : Bug) : Expr Γ .flag
  | places : Expr Γ .atoms
  | booleans : Expr Γ .flags
  | empty : Expr Γ .atoms
  | singleton : Expr Γ .atom → Expr Γ .atoms
  | pair : Expr Γ .atom → Expr Γ .atom → Expr Γ .atoms
  | union : Expr Γ .atoms → Expr Γ .atoms → Expr Γ .atoms
  | diff : Expr Γ .atoms → Expr Γ .atoms → Expr Γ .atoms
  | member : Expr Γ .atom → Expr Γ .atoms → Expr Γ .flag
  | notMember : Expr Γ .atom → Expr Γ .atoms → Expr Γ .flag
  | flagMember : Expr Γ .flag → Expr Γ .flags → Expr Γ .flag
  | eqAtom : Expr Γ .atom → Expr Γ .atom → Expr Γ .flag
  | neg : Expr Γ .flag → Expr Γ .flag
  | conj : Expr Γ .flag → Expr Γ .flag → Expr Γ .flag
  | disj : Expr Γ .flag → Expr Γ .flag → Expr Γ .flag
  | ite {k} : Expr Γ .flag → Expr Γ k → Expr Γ k → Expr Γ k

def Expr.erase {Γ k} : Expr Γ k → Raw
  | .flag b => .id (if b then "TRUE" else "FALSE")
  | .sentinel a => .id a.name
  | .field f p => .id (f.name ++ if p then "'" else "")
  | .local l _ => .id l.name
  | .bug b => .id b.name
  | .places => .id "Places"
  | .booleans => .id "BOOLEAN"
  | .empty => .node "set" []
  | .singleton a => .node "set" [a.erase]
  | .pair a b => .node "set" [a.erase,b.erase]
  | .union a b => binary "\\cup" a.erase b.erase
  | .diff a b => binary "\\" a.erase b.erase
  | .member a b | .flagMember a b => binary "\\in" a.erase b.erase
  | .notMember a b => binary "\\notin" a.erase b.erase
  | .eqAtom a b => binary "=" a.erase b.erase
  | .neg a => unary "~" a.erase
  | .conj a b => binary "/\\" a.erase b.erase
  | .disj a b => binary "\\/" a.erase b.erase
  | .ite a b c => .node "if" [a.erase,b.erase,c.erase]

def Expr.eval {P : Type} [DecidableEq P] {Γ k}
    (b : Bugs) (s t : State P) (e : Env P) : Expr Γ k → Val P k
  | .flag x => x
  | .sentinel a => a.atom P
  | .field f p => f.get (if p then t else s)
  | .local l _ => e l
  | .bug x => x.get b
  | .places => BizKitTlaChatAST.places
  | .booleans => fun _ => true
  | .empty => fun _ => false
  | .singleton a => fun x => decide (x = a.eval b s t e)
  | .pair a c => fun x => decide (x = a.eval b s t e) || decide (x = c.eval b s t e)
  | .union a c => fun x => a.eval b s t e x || c.eval b s t e x
  | .diff a c => fun x => a.eval b s t e x && !c.eval b s t e x
  | .member a c => c.eval b s t e (a.eval b s t e)
  | .notMember a c => !c.eval b s t e (a.eval b s t e)
  | .flagMember a c => c.eval b s t e (a.eval b s t e)
  | .eqAtom a c => decide (a.eval b s t e = c.eval b s t e)
  | .neg a => !a.eval b s t e
  | .conj a c => a.eval b s t e && c.eval b s t e
  | .disj a c => a.eval b s t e || c.eval b s t e
  | .ite a c d => if a.eval b s t e then c.eval b s t e else d.eval b s t e

inductive Frame | one (f : Field) | tuple (fs : List Field)

def Frame.erase : Frame → Raw
  | .one f => .id f.name
  | .tuple fs => .node "tuple" (fs.map fun f => .id f.name)

def vectorSame {P : Type} (s t : State P) : List Field → Prop
  | [] => True
  | f :: fs => f.get t = f.get s ∧ vectorSame s t fs

def Frame.holds {P : Type} (s t : State P) : Frame → Prop
  | .one f => f.get t = f.get s
  | .tuple fs => vectorSame s t fs

abbrev RenderMeaning (P : Type) := State P → State P → Atom P → (Atom P → Bool) → Bool → Prop

-- The Boolean index prohibits calls to Render inside Render. Formulae have
-- a relational denotation; equality of sets means extensional equality.
inductive Formula : Bool → List Local → Type
  | test {c Γ} : Expr Γ .flag → Formula c Γ
  | equal {c Γ k} : Expr Γ k → Expr Γ k → Formula c Γ
  | unequal {c Γ k} : Expr Γ k → Expr Γ k → Formula c Γ
  | subset {c Γ} : Expr Γ .atoms → Expr Γ .atoms → Formula c Γ
  | conj {c Γ} : Formula c Γ → Formula c Γ → Formula c Γ
  | disj {c Γ} : Formula c Γ → Formula c Γ → Formula c Γ
  | implies {c Γ} : Formula c Γ → Formula c Γ → Formula c Γ
  | letE {c Γ} (l : Local) (fresh : l ∉ Γ) :
      Expr Γ l.sort → Formula c (l :: Γ) → Formula c Γ
  | unchanged {c Γ} : Frame → Formula c Γ
  | renderCall {Γ} : Expr Γ .atom → Expr Γ .atoms → Expr Γ .flag → Formula true Γ

def Formula.erase {c Γ} : Formula c Γ → Raw
  | .test x => x.erase
  | .equal a b => binary "=" a.erase b.erase
  | .unequal a b => binary "#" a.erase b.erase
  | .subset a b => binary "\\subseteq" a.erase b.erase
  | .conj a b => binary "/\\" a.erase b.erase
  | .disj a b => binary "\\/" a.erase b.erase
  | .implies a b => binary "=>" a.erase b.erase
  | .letE l _ rhs body => .node "let" [.id l.name,rhs.erase,body.erase]
  | .unchanged fs => unary "UNCHANGED" fs.erase
  | .renderCall a e s => call "Render" [a.erase,e.erase,s.erase]

def noRender {P : Type} : RenderMeaning P := fun _ _ _ _ _ => False

def Formula.holds {P : Type} [DecidableEq P] {c Γ}
    (b : Bugs) (render : RenderMeaning P) (s t : State P) (e : Env P) :
    Formula c Γ → Prop
  | .test x => x.eval b s t e = true
  | .equal a z => a.eval b s t e = z.eval b s t e
  | .unequal a z => a.eval b s t e ≠ z.eval b s t e
  | .subset a z => ∀ x, a.eval b s t e x = true → z.eval b s t e x = true
  | .conj a z => a.holds b render s t e ∧ z.holds b render s t e
  | .disj a z => a.holds b render s t e ∨ z.holds b render s t e
  | .implies a z => a.holds b render s t e → z.holds b render s t e
  | .letE l _ rhs body => body.holds b render s t (bind e l (rhs.eval b s t e))
  | .unchanged fs => fs.holds s t
  | .renderCall a exp snap => render s t (a.eval b s t e) (exp.eval b s t e) (snap.eval b s t e)

-- Explicit action-selection and temporal syntax for the admitted fragment.
inductive ParamAction | expand | collapse | ask
  deriving DecidableEq, Repr

def ParamAction.name : ParamAction → String
  | .expand => "Expand" | .collapse => "Collapse" | .ask => "Ask"

inductive NullaryAction | dock | refreshWithout | refreshWith
  deriving DecidableEq, Repr

def NullaryAction.name : NullaryAction → String
  | .dock => "Dock" | .refreshWithout => "RefreshWithout" | .refreshWith => "RefreshWith"

inductive PlaceChoice
  | action (a : ParamAction)
  | disj (l r : PlaceChoice)

def PlaceChoice.erase : PlaceChoice → Raw
  | .action a => call a.name [.id "p"]
  | .disj l r => binary "\\/" l.erase r.erase

def PlaceChoice.holds {P : Type} (acts : ParamAction → P → Prop) : PlaceChoice → P → Prop
  | .action a, p => acts a p
  | .disj l r, p => l.holds acts p ∨ r.holds acts p

inductive NextChoice
  | existsPlace (choices : PlaceChoice)
  | action (a : NullaryAction)
  | disj (l r : NextChoice)

def NextChoice.erase : NextChoice → Raw
  | .existsPlace c => .node "\\E" [.id "p",.id "Places",c.erase]
  | .action a => .id a.name
  | .disj l r => binary "\\/" l.erase r.erase

def NextChoice.holds {P : Type} (param : ParamAction → P → Prop) (plain : NullaryAction → Prop) :
    NextChoice → Prop
  | .existsPlace c => ∃ p : P, c.holds param p
  | .action a => plain a
  | .disj l r => l.holds param plain ∨ r.holds param plain

structure BehaviorSpec where
  fair : Option NullaryAction

def BehaviorSpec.erase (x : BehaviorSpec) : Raw :=
  let base := binary "/\\" (.id "Init") (.node "alwaysBox" [.id "Next",.id "vars"])
  match x.fair with
  | none => base
  | some a => binary "/\\" base (call "WF_vars" [.id a.name])

structure ReturnsSpec where
  waiting : Formula false [.p]
  returned : Formula false [.p]

def ReturnsSpec.erase (x : ReturnsSpec) : Raw :=
  .node "\\A" [.id "p",.id "Places",binary "~>" x.waiting.erase x.returned.erase]

end BizKitTlaChatAST

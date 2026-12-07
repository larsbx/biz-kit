import BizKitQuintAssistantBodyParser

/-! Typed, closed-carrier denotation. Unlike the reviewed twin, the source
    valuation has genuine signed Int counters. Each primed assignment reads
    the same pre-state; only a sequential local val extends the environment.
    The label is the eleventh field, not an observation supplied by a caller. -/
namespace BizKitQuintAssistantBodyAST
open BizKitAssistantEffects

inductive Ty | flag | integer | person | workspace | task | tasks | live | answer | label
  deriving DecidableEq, Repr

structure ZAnswer where
  active : Bool
  who : Person
  sel : Ws
  seen : TSet
  rounds : Int

structure ZState where
  live : Person → Bool
  answer : ZAnswer
  shown : TSet
  prefilled : TSet
  appended : Int
  leaked : Bool
  unverified : Bool
  stale : Bool
  unsigned : Bool
  refused : Bool
  label : String

abbrev Val : Ty → Type
  | .flag => Bool
  | .integer => Int
  | .person => Person
  | .workspace => Ws
  | .task => Task
  | .tasks => TSet
  | .live => Person → Bool
  | .answer => ZAnswer
  | .label => String

inductive Field | live | answer | shown | prefilled | appended | leaked | unverified | stale | unsigned | refused | label
  deriving DecidableEq, Repr

def Field.name : Field → String
  | .live => "live" | .answer => "answer" | .shown => "shown"
  | .prefilled => "prefilled" | .appended => "appended" | .leaked => "leaked"
  | .unverified => "unverified" | .stale => "stale" | .unsigned => "unsigned"
  | .refused => "refused" | .label => "label"

abbrev Field.sort : Field → Ty
  | .live => .live | .answer => .answer
  | .shown | .prefilled => .tasks
  | .appended => .integer | .label => .label
  | _ => .flag

def allFields : List Field :=
  [.live,.answer,.shown,.prefilled,.appended,.leaked,.unverified,.stale,.unsigned,.refused,.label]

theorem all_fields_inventory : allFields.length = 11 ∧ allFields.Nodup := by decide

def Field.get (s : ZState) : (f : Field) → Val f.sort
  | .live => s.live | .answer => s.answer | .shown => s.shown
  | .prefilled => s.prefilled | .appended => s.appended | .leaked => s.leaked
  | .unverified => s.unverified | .stale => s.stale | .unsigned => s.unsigned
  | .refused => s.refused | .label => s.label

inductive AnswerField | active | who | sel | seen | rounds
  deriving DecidableEq, Repr

def AnswerField.name : AnswerField → String
  | .active => "active" | .who => "who" | .sel => "sel" | .seen => "seen" | .rounds => "rounds"

abbrev AnswerField.sort : AnswerField → Ty
  | .active => .flag | .who => .person | .sel => .workspace | .seen => .tasks | .rounds => .integer

def answerFields : List AnswerField := [.active,.who,.sel,.seen,.rounds]

def AnswerField.get (a : ZAnswer) : (f : AnswerField) → Val f.sort
  | .active => a.active | .who => a.who | .sel => a.sel | .seen => a.seen | .rounds => a.rounds

def AnswerField.set (a : ZAnswer) : (f : AnswerField) → Val f.sort → ZAnswer
  | .active, v => { a with active := v } | .who, v => { a with who := v }
  | .sel, v => { a with sel := v } | .seen, v => { a with seen := v }
  | .rounds, v => { a with rounds := v }

inductive Local | who | sel | named | ids | t | w | used | granted | release
  deriving DecidableEq, Repr

def Local.name : Local → String
  | .who => "who" | .sel => "sel" | .named => "named" | .ids => "ids" | .t => "t"
  | .w => "w" | .used => "used" | .granted => "granted" | .release => "release"

abbrev Local.sort : Local → Ty
  | .who => .person
  | .sel | .named | .w | .used => .workspace
  | .t => .task | .ids => .tasks | .granted | .release => .flag

def allLocals : List Local := [.who,.sel,.named,.ids,.t,.w,.used,.granted,.release]

abbrev Env := (l : Local) → Val l.sort

def emptyEnv : Env
  | .who => .p | .sel | .named | .w | .used => .w1 | .t => .t1
  | .ids => TSet.empty | .granted | .release => false

def bind (e : Env) (l : Local) (v : Val l.sort) : Env :=
  fun k => if h : l = k then h ▸ v else e k

-- Equality is available only on the sorts used by the reviewed fragment.
-- Task-set equality is extensional over the whole declared task carrier.
inductive EqSort : Ty → Type
  | person : EqSort .person
  | workspace : EqSort .workspace
  | task : EqSort .task
  | tasks : EqSort .tasks
  | integer : EqSort .integer
  | flag : EqSort .flag
  deriving DecidableEq

def EqSort.test : {k : Ty} → EqSort k → Val k → Val k → Bool
  | _, .person, a, b => decide (a = b)
  | _, .workspace, a, b => decide (a = b)
  | _, .task, a, b => decide (a = b)
  | _, .tasks, a, b => (a .t1 == b .t1) && (a .t2 == b .t2)
  | _, .integer, a, b => decide (a = b)
  | _, .flag, a, b => a == b

def setSingleton (t : Task) : TSet := fun x => decide (x = t)
def setUnion (a b : TSet) : TSet := fun x => a x || b x
def setExclude (a b : TSet) : TSet := fun x => a x && !b x
def setSubset (a b : TSet) : Bool := (!a .t1 || b .t1) && (!a .t2 || b .t2)

structure Helpers where
  reads : Person → Ws → Bool
  tasksIn : Ws → TSet
  home : Task → Ws

-- The elaborator has a pure mode: helper definitions cannot read state,
-- GUARDED, or invoke other helpers. Action calls use the extracted helpers.
inductive Expr (Γ : List Local) : Ty → Type
  | flag (b : Bool) : Expr Γ .flag
  | integer (n : Int) : Expr Γ .integer
  | person (who : Person) : Expr Γ .person
  | workspace (w : Ws) : Expr Γ .workspace
  | task (t : Task) : Expr Γ .task
  | label (l : String) : Expr Γ .label
  | refAt {k} (l : Local) (bound : l ∈ Γ) (ty : l.sort = k) : Expr Γ k
  | stateAt {k} (f : Field) (ty : f.sort = k) : Expr Γ k
  | guarded : Expr Γ .flag
  | maxRounds : Expr Γ .integer
  | ite {k} : Expr Γ .flag → Expr Γ k → Expr Γ k → Expr Γ k
  | neg : Expr Γ .flag → Expr Γ .flag
  | conj : Expr Γ .flag → Expr Γ .flag → Expr Γ .flag
  | disj : Expr Γ .flag → Expr Γ .flag → Expr Γ .flag
  | equal {k} : EqSort k → Expr Γ k → Expr Γ k → Expr Γ .flag
  | less : Expr Γ .integer → Expr Γ .integer → Expr Γ .flag
  | le : Expr Γ .integer → Expr Γ .integer → Expr Γ .flag
  | plus : Expr Γ .integer → Expr Γ .integer → Expr Γ .integer
  | empty : Expr Γ .tasks
  | singleton : Expr Γ .task → Expr Γ .tasks
  | union : Expr Γ .tasks → Expr Γ .tasks → Expr Γ .tasks
  | exclude : Expr Γ .tasks → Expr Γ .tasks → Expr Γ .tasks
  | subset : Expr Γ .tasks → Expr Γ .tasks → Expr Γ .flag
  | contains : Expr Γ .tasks → Expr Γ .task → Expr Γ .flag
  | mapPeople : Expr Γ .flag → Expr Γ .live
  | getLive : Expr Γ .live → Expr Γ .person → Expr Γ .flag
  | setLive : Expr Γ .live → Expr Γ .person → Expr Γ .flag → Expr Γ .live
  | record : Expr Γ .flag → Expr Γ .person → Expr Γ .workspace →
      Expr Γ .tasks → Expr Γ .integer → Expr Γ .answer
  | projectAt {k} (f : AnswerField) (ty : f.sort = k) : Expr Γ .answer → Expr Γ k
  | withField (f : AnswerField) : Expr Γ .answer → Expr Γ f.sort → Expr Γ .answer
  | reads : Expr Γ .person → Expr Γ .workspace → Expr Γ .flag
  | tasksIn : Expr Γ .workspace → Expr Γ .tasks
  | home : Expr Γ .task → Expr Γ .workspace
  deriving DecidableEq

-- Keep computed-sort constructors convenient while using explicit equality
-- witnesses in the AST. The generated structural equality decision can
-- compare dependent references and ignores only proof-irrelevant witnesses.
def Expr.ref {Γ} (l : Local) (bound : l ∈ Γ) : Expr Γ l.sort := .refAt l bound rfl
def Expr.state {Γ} (f : Field) : Expr Γ f.sort := .stateAt f rfl
def Expr.project {Γ} (f : AnswerField) (a : Expr Γ .answer) : Expr Γ f.sort := .projectAt f rfl a

def Expr.eval {Γ k} (g : Bool) (h : Helpers) (s : ZState) (e : Env) : Expr Γ k → Val k
  | .flag b => b | .integer n => n | .person who => who | .workspace w => w
  | .task t => t | .label l => l | .refAt l _ h => h ▸ e l | .stateAt f h => h ▸ f.get s
  | .guarded => g | .maxRounds => 3
  | .ite c a b => if c.eval g h s e then a.eval g h s e else b.eval g h s e
  | .neg x => !x.eval g h s e
  | .conj a b => a.eval g h s e && b.eval g h s e
  | .disj a b => a.eval g h s e || b.eval g h s e
  | .equal k a b => k.test (a.eval g h s e) (b.eval g h s e)
  | .less a b => decide (a.eval g h s e < b.eval g h s e)
  | .le a b => decide (a.eval g h s e ≤ b.eval g h s e)
  | .plus a b => a.eval g h s e + b.eval g h s e
  | .empty => fun _ => false
  | .singleton a => setSingleton (a.eval g h s e)
  | .union a b => setUnion (a.eval g h s e) (b.eval g h s e)
  | .exclude a b => setExclude (a.eval g h s e) (b.eval g h s e)
  | .subset a b => setSubset (a.eval g h s e) (b.eval g h s e)
  | .contains a t => a.eval g h s e (t.eval g h s e)
  | .mapPeople a => fun _ => a.eval g h s e
  | .getLive a b => a.eval g h s e (b.eval g h s e)
  | .setLive a p v => fun x => if x = p.eval g h s e then v.eval g h s e else a.eval g h s e x
  | .record a b c d n => ⟨a.eval g h s e,b.eval g h s e,c.eval g h s e,d.eval g h s e,n.eval g h s e⟩
  | .projectAt f ty a => ty ▸ f.get (a.eval g h s e)
  | .withField f a v => f.set (a.eval g h s e) (v.eval g h s e)
  | .reads a b => h.reads (a.eval g h s e) (b.eval g h s e)
  | .tasksIn a => h.tasksIn (a.eval g h s e)
  | .home a => h.home (a.eval g h s e)

-- Exactly one typed RHS for each of the eleven fields. Extraction validates
-- coverage/uniqueness before constructing this product, independently of
-- statement order. There is no default frame or ignored extra assignment.
structure Updates (Γ : List Local) where
  live : Expr Γ .live
  answer : Expr Γ .answer
  shown : Expr Γ .tasks
  prefilled : Expr Γ .tasks
  appended : Expr Γ .integer
  leaked : Expr Γ .flag
  unverified : Expr Γ .flag
  stale : Expr Γ .flag
  unsigned : Expr Γ .flag
  refused : Expr Γ .flag
  label : Expr Γ .label
  deriving DecidableEq

def Updates.eval {Γ} (u : Updates Γ) (g : Bool) (h : Helpers) (s : ZState) (e : Env) : ZState :=
  ⟨u.live.eval g h s e, u.answer.eval g h s e, u.shown.eval g h s e,
   u.prefilled.eval g h s e, u.appended.eval g h s e, u.leaked.eval g h s e,
   u.unverified.eval g h s e, u.stale.eval g h s e, u.unsigned.eval g h s e,
   u.refused.eval g h s e, u.label.eval g h s e⟩

def Updates.rhs {Γ} (u : Updates Γ) : (f : Field) → Expr Γ f.sort
  | .live => u.live | .answer => u.answer | .shown => u.shown
  | .prefilled => u.prefilled | .appended => u.appended | .leaked => u.leaked
  | .unverified => u.unverified | .stale => u.stale | .unsigned => u.unsigned
  | .refused => u.refused | .label => u.label

theorem eval_field {Γ} (u : Updates Γ) (g : Bool) (h : Helpers) (s : ZState) (e : Env) (f : Field) :
    f.get (u.eval g h s e) = (u.rhs f).eval g h s e := by
  cases f <;> rfl

inductive Body : List Local → Type
  | all {Γ} (guards : List (Expr Γ .flag)) (updates : Updates Γ) : Body Γ
  | letVal {Γ} (l : Local) (fresh : l ∉ Γ) (rhs : Expr Γ l.sort)
      (body : Body (l :: Γ)) : Body Γ
  deriving DecidableEq

def Body.run {Γ} (g : Bool) (h : Helpers) (s : ZState) (e : Env) : Body Γ → Bool × ZState
  | .all tests updates => (tests.all (Expr.eval g h s e), updates.eval g h s e)
  | .letVal l _ rhs body => body.run g h s (bind e l (rhs.eval g h s e))

def Body.holds {Γ} (g : Bool) (h : Helpers) (s t : ZState) (e : Env) (b : Body Γ) : Prop :=
  b.run g h s e = (true,t)

structure Program where
  reads : Expr [.who,.w] .flag
  tasksIn : Expr [.w] .tasks
  home : Expr [.t] .workspace
  init : Body []
  ask : Body [.who,.sel]
  tool : Body [.named]
  finish : Body [.ids]
  revoke : Body [.who]
  prefill : Body [.t]
  sign : Body [.who,.t]
  deriving DecidableEq

def dummy : ZState :=
  ⟨fun _ => false, ⟨false,.p,.w1,fun _ => false,0⟩, fun _ => false, fun _ => false,
   0,false,false,false,false,false,""⟩

def noHelpers : Helpers := ⟨fun _ _ => false, fun _ _ => false, fun _ => .w1⟩

def Program.helpers (p : Program) : Helpers where
  reads who w := p.reads.eval false noHelpers dummy (bind (bind emptyEnv .who who) .w w)
  tasksIn w := p.tasksIn.eval false noHelpers dummy (bind emptyEnv .w w)
  home t := p.home.eval false noHelpers dummy (bind emptyEnv .t t)

def Program.runInit (p : Program) : Bool × ZState :=
  p.init.run false p.helpers dummy emptyEnv

def Program.runAction (p : Program) (g : Bool) (s : ZState) : Action → Bool × ZState
  | .ask who sel => p.ask.run g p.helpers s (bind (bind emptyEnv .who who) .sel sel)
  | .tool named => p.tool.run g p.helpers s (bind emptyEnv .named named)
  | .finish ids => p.finish.run g p.helpers s (bind emptyEnv .ids ids)
  | .revoke who => p.revoke.run g p.helpers s (bind emptyEnv .who who)
  | .prefill t => p.prefill.run g p.helpers s (bind emptyEnv .t t)
  | .sign who t => p.sign.run g p.helpers s (bind (bind emptyEnv .who who) .t t)

end BizKitQuintAssistantBodyAST

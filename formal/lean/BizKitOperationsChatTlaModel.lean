import BizKitTlaChatAST

/-! A reviewed *typed certificate* for the source. No generator produces
    semantic functions. The certificate erases to the parser's raw syntax;
    the following kernel theorems compare it to parsing the actual text. -/
namespace BizKitOperationsChatTlaModel
open BizKitTlaChatAST
open BizKitTlaRestrictedParser (Raw Definition Config ModuleInput parseModule parseConfig)

def before {Γ} (f : Field) : Expr Γ f.sort := .field f false
def after {Γ} (f : Field) : Expr Γ f.sort := .field f true
def loc {Γ} (l : Local) (h : l ∈ Γ := by decide) : Expr Γ l.sort := .local l h

def andF {c Γ} (x : Formula c Γ) (xs : List (Formula c Γ)) : Formula c Γ :=
  xs.foldl Formula.conj x

def disjF {c Γ} (x : Formula c Γ) (xs : List (Formula c Γ)) : Formula c Γ :=
  xs.foldl Formula.disj x

def vars : List Field := allFields

def typeOK : Formula false [] :=
  andF (.test (.member (before .chatAt) (.union .places (.singleton (.sentinel .absent)))))
    [.subset (before .expanded) .places,
     .test (.flagMember (before .snapshot) .booleans),
     .subset (before .slots) .places,
     .test (.member (before .parent) (.union .places (.pair (.sentinel .tile) (.sentinel .detached)))),
     .test (.flagMember (before .lost) .booleans)]

def initial : Formula false [] :=
  .conj
    (andF (.equal (before .chatAt) (.sentinel .absent))
      [.equal (before .expanded) .empty, .equal (before .snapshot) (.flag true)])
    (andF (.equal (before .slots) .empty)
      [.equal (before .parent) (.sentinel .tile), .equal (before .lost) (.flag false)])

def renderBody : Formula false [.snap,.exp,.at] :=
  .letE .rebuilt (by decide) (.disj (loc .snap) (.neg (.bug .earlyReturn)))
  (.letE .torn (by decide)
    (.ite (.conj (loc .rebuilt) (.member (before .parent) .places))
      (.sentinel .detached) (before .parent))
  (.letE .newSlots (by decide)
    (.ite (.neg (loc .rebuilt)) (before .slots)
      (.ite (.conj (loc .snap) (.member (loc .at) (loc .exp)))
        (.singleton (loc .at)) .empty))
  (.letE .home (by decide)
    (.ite (.member (loc .at) (loc .newSlots)) (loc .at) (.sentinel .tile))
  (.letE .found (by decide)
    (.neg (.conj (.bug .lookup) (.eqAtom (loc .torn) (.sentinel .detached))))
  (andF (.equal (after .slots) (loc .newSlots))
    [.equal (after .parent) (.ite (loc .found) (loc .home) (loc .torn)),
     .equal (after .lost) (.disj (before .lost) (.neg (loc .found)))])))))

def paramFormula : ParamAction → Formula true [.p]
  | .expand =>
    andF (.conj (.test (before .snapshot))
      (.test (.notMember (loc .p) (before .expanded))))
      [.equal (after .expanded) (.union (before .expanded) (.singleton (loc .p))),
       .renderCall (before .chatAt) (after .expanded) (before .snapshot),
       .unchanged (.tuple [.chatAt,.snapshot])]
  | .collapse =>
    andF (.conj (.test (before .snapshot))
      (.test (.member (loc .p) (before .expanded))))
      [.equal (after .expanded) (.diff (before .expanded) (.singleton (loc .p))),
       .equal (after .chatAt)
        (.ite (.eqAtom (before .chatAt) (loc .p)) (.sentinel .absent) (before .chatAt)),
       .renderCall (after .chatAt) (after .expanded) (before .snapshot),
       .unchanged (.one .snapshot)]
  | .ask =>
    andF (.conj (.test (before .snapshot))
      (.test (.member (loc .p) (before .expanded))))
      [.equal (after .chatAt) (loc .p),
       .renderCall (loc .p) (before .expanded) (before .snapshot),
       .unchanged (.tuple [.expanded,.snapshot])]

def plainFormula : NullaryAction → Formula true []
  | .dock =>
    andF (.test (.member (before .parent) .places))
      [.equal (after .chatAt) (.sentinel .absent),
       .renderCall (.sentinel .absent) (before .expanded) (before .snapshot),
       .unchanged (.tuple [.expanded,.snapshot])]
  | .refreshWithout =>
    andF (.equal (after .snapshot) (.flag false))
      [.renderCall (before .chatAt) (before .expanded) (.flag false),
       .unchanged (.tuple [.chatAt,.expanded])]
  | .refreshWith =>
    andF (.equal (after .snapshot) (.flag true))
      [.renderCall (before .chatAt) (before .expanded) (.flag true),
       .unchanged (.tuple [.chatAt,.expanded])]

def nextChoice : NextChoice :=
  .disj (.existsPlace (.disj (.disj (.action .expand) (.action .collapse)) (.action .ask)))
    (.disj (.disj (.action .dock) (.action .refreshWithout)) (.action .refreshWith))

def fairSpec : BehaviorSpec := ⟨some .refreshWith⟩
def unfairSpec : BehaviorSpec := ⟨none⟩

def chatAttached : Formula false [] :=
  .conj (.test (.neg (before .lost))) (.unequal (before .parent) (.sentinel .detached))

def chatWhereAsked : Formula false [] :=
  .conj
    (.implies (.conj (.unequal (before .chatAt) (.sentinel .absent))
      (.test (.member (before .chatAt) (before .slots))))
      (.equal (before .parent) (before .chatAt)))
    (.implies (.disj (.equal (before .chatAt) (.sentinel .absent))
      (.test (.notMember (before .chatAt) (before .slots))))
      (.equal (before .parent) (.sentinel .tile)))

def noOrphanSlot : Formula false [] :=
  .subset (before .slots) (.singleton (before .chatAt))

def returns : ReturnsSpec :=
  ⟨andF (.equal (before .chatAt) (loc .p))
      [.test (.member (loc .p) (before .expanded)), .test (.neg (before .snapshot))],
    disjF (.equal (before .parent) (loc .p))
      [.unequal (before .chatAt) (loc .p), .test (.notMember (loc .p) (before .expanded))]⟩

def neverInline : Formula false [] := .test (.notMember (before .parent) .places)

def sentinelDef (t : Sentinel) : Definition := ⟨t.name, [], .str t.literal⟩

def expectedDefinitions : List Definition :=
  [sentinelDef .absent, sentinelDef .tile, sentinelDef .detached,
   ⟨"vars",[],(Frame.tuple vars).erase⟩,
   ⟨"TypeOK",[],typeOK.erase⟩,
   ⟨"Init",[],initial.erase⟩,
   ⟨"Render",["at","exp","snap"],renderBody.erase⟩] ++
  ([ParamAction.expand,.collapse,.ask].map fun a => ⟨a.name,["p"],(paramFormula a).erase⟩) ++
  ([NullaryAction.dock,.refreshWithout,.refreshWith].map fun a => ⟨a.name,[],(plainFormula a).erase⟩) ++
  [⟨"Next",[],nextChoice.erase⟩,
   ⟨"Spec",[],fairSpec.erase⟩,
   ⟨"SpecUnfair",[],unfairSpec.erase⟩,
   ⟨"ChatAttached",[],chatAttached.erase⟩,
   ⟨"ChatWhereAsked",[],chatWhereAsked.erase⟩,
   ⟨"NoOrphanSlot",[],noOrphanSlot.erase⟩,
   ⟨"Returns",[],returns.erase⟩,
   ⟨"NeverInline",[],neverInline.erase⟩]

def accepted (text : ModuleInput) : Bool :=
  match parseModule text with
  | .ok ds => decide (ds = expectedDefinitions)
  | .error _ => false

theorem accepted_sound (text : ModuleInput) (h : accepted text = true) :
    parseModule text = .ok expectedDefinitions := by
  unfold accepted at h
  split at h
  · rename_i ds he
    have hd := of_decide_eq_true h
    subst ds
    exact he
  · contradiction

def expectedFairConfig : Config :=
  ⟨"Spec",["overdue","work"],false,false,
    ["TypeOK","ChatAttached","ChatWhereAsked","NoOrphanSlot"],"Returns"⟩

def expectedUnfairConfig : Config :=
  ⟨"SpecUnfair",["overdue","work"],false,false,[],"Returns"⟩

def configAccepted (text : String) (fair : Bool) : Bool :=
  match parseConfig text with
  | .ok c => decide (c = if fair then expectedFairConfig else expectedUnfairConfig)
  | .error _ => false

theorem configAccepted_sound (text : String) (fair : Bool)
    (h : configAccepted text fair = true) :
    parseConfig text = .ok (if fair then expectedFairConfig else expectedUnfairConfig) := by
  unfold configAccepted at h
  split at h
  · rename_i c he
    have hc := of_decide_eq_true h
    subst c
    exact he
  · contradiction

end BizKitOperationsChatTlaModel

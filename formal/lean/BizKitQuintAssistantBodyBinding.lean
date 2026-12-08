import BizKitQuintAssistantBodyExtract

/-! Explicit typed proof terms for the extracted source. These are not
    accepted on review alone: the kernel must reduce the actual parsing and
    elaboration of the embedded text to exactly this Program. No generated
    AST, source hash, native decision or fallback Program is trusted. -/
namespace BizKitQuintAssistantBodyBinding
open BizKitQuintAssistantBodyAST
open BizKitQuintAssistantBodyExtract
open BizKitQuintAssistantBoundary (lexRows require)

def useLocal {Γ : List Local} (l : Local) (bound : l ∈ Γ := by decide) : Expr Γ l.sort :=
  .ref l bound

def frame (Γ : List Local) : Updates Γ where
  live := .state .live
  answer := .state .answer
  shown := .state .shown
  prefilled := .state .prefilled
  appended := .state .appended
  leaked := .state .leaked
  unverified := .state .unverified
  stale := .state .stale
  unsigned := .state .unsigned
  refused := .state .refused
  label := .state .label

def answerField {Γ} (f : AnswerField) : Expr Γ f.sort := .project f (.state .answer)
def liveAt {Γ} (who : Expr Γ .person) : Expr Γ .flag := .getLive (.state .live) who

def readsAST : Expr [.who,.w] .flag :=
  .disj
    (.conj (.equal .person (useLocal .who) (.person .p))
      (.equal .workspace (useLocal .w) (.workspace .w1)))
    (.conj (.equal .person (useLocal .who) (.person .q))
      (.equal .workspace (useLocal .w) (.workspace .w2)))

def tasksInAST : Expr [.w] .tasks :=
  .ite (.equal .workspace (useLocal .w) (.workspace .w1))
    (.singleton (.task .t1)) (.singleton (.task .t2))

def homeAST : Expr [.t] .workspace :=
  .ite (.equal .task (useLocal .t) (.task .t1)) (.workspace .w1) (.workspace .w2)

def initAST : Body [] := .all []
  { live := .mapPeople (.flag true)
    answer := .record (.flag false) (.person .p) (.workspace .w1) .empty (.integer 0)
    shown := .empty
    prefilled := .empty
    appended := .integer 0
    leaked := .flag false
    unverified := .flag false
    stale := .flag false
    unsigned := .flag false
    refused := .flag false
    label := .label "init" }

def askAST : Body [.who,.sel] :=
  .all [.neg (answerField .active), liveAt (useLocal .who)]
    { frame _ with
      answer := .record (.flag true) (useLocal .who) (useLocal .sel) .empty (.integer 0)
      label := .ite (.reads (useLocal .who) (useLocal .sel)) (.label "ask") (.label "ask_unreadable") }

def toolAST : Body [.named] :=
  .letVal .used (by decide) (.ite .guarded (answerField .sel) (useLocal .named))
    (.letVal .granted (by decide)
      (.ite .guarded (.conj (.reads (answerField .who) (useLocal .used))
        (liveAt (answerField .who))) (.flag true))
      (.all [answerField .active, .less (answerField .rounds) .maxRounds]
        { frame _ with
          answer := .withField .seen
            (.withField .rounds (.state .answer) (.plus (answerField .rounds) (.integer 1)))
            (.ite (useLocal .granted) (.union (answerField .seen) (.tasksIn (useLocal .used))) (answerField .seen))
          leaked := .disj (.state .leaked) (.conj (useLocal .granted)
            (.disj (.neg (.equal .workspace (useLocal .used) (answerField .sel)))
              (.neg (.reads (answerField .who) (useLocal .used)))))
          refused := .disj (.state .refused) (.neg (useLocal .granted))
          label := .ite (.neg (liveAt (answerField .who))) (.label "tool_denied_session")
            (.ite (.reads (answerField .who) (answerField .sel)) (.label "tool_granted") (.label "tool_denied_acl")) }))

def finishAST : Body [.ids] :=
  .letVal .release (by decide)
    (.ite .guarded (.conj (.subset (useLocal .ids) (answerField .seen))
      (liveAt (answerField .who))) (.flag true))
    (.all [answerField .active]
      { frame _ with
        answer := .withField .active (.state .answer) (.flag false)
        shown := .ite (useLocal .release) (.union (.state .shown) (useLocal .ids)) (.state .shown)
        unverified := .disj (.state .unverified) (.conj (useLocal .release)
          (.neg (.subset (useLocal .ids) (answerField .seen))))
        stale := .disj (.state .stale) (.conj (useLocal .release) (.neg (liveAt (answerField .who))))
        refused := .disj (.state .refused) (.neg (useLocal .release))
        label := .ite (.neg (.subset (useLocal .ids) (answerField .seen))) (.label "finish_refused_unverified")
          (.ite (.neg (liveAt (answerField .who))) (.label "finish_refused_session")
            (.ite (.equal .tasks (useLocal .ids) .empty) (.label "finish_released_empty") (.label "finish_released"))) })

def revokeAST : Body [.who] :=
  .all []
    { frame _ with
      live := .setLive (.state .live) (useLocal .who) (.flag false)
      label := .ite (.conj (answerField .active) (.equal .person (answerField .who) (useLocal .who)))
        (.label "revoke_mid_answer") (.label "revoke") }

def prefillAST : Body [.t] :=
  .all [.contains (.state .shown) (useLocal .t)]
    { frame _ with
      prefilled := .union (.state .prefilled) (.singleton (useLocal .t))
      appended := .ite .guarded (.state .appended) (.plus (.state .appended) (.integer 1))
      unsigned := .disj (.state .unsigned) (.neg .guarded)
      label := .label "prefill" }

def signAST : Body [.who,.t] :=
  .all [liveAt (useLocal .who), .contains (.state .prefilled) (useLocal .t),
    .reads (useLocal .who) (.home (useLocal .t))]
    { frame _ with
      appended := .plus (.state .appended) (.integer 1)
      prefilled := .exclude (.state .prefilled) (.singleton (useLocal .t))
      label := .label "sign" }

def program : Program :=
  ⟨readsAST,tasksInAST,homeAST,initAST,askAST,toolAST,finishAST,revokeAST,prefillAST,signAST⟩

end BizKitQuintAssistantBodyBinding

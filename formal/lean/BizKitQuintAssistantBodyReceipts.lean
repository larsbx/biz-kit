import BizKitQuintAssistantBodyBinding
import BizKitQuintAssistantBodyTokens

/-! Kernel conversion receipts for the exact embedded source. Each lexer
    receipt checks a declaration's actual tokens. Use small closed decisions
    for the typed parser, and compose them with lemmas over abstract inputs
    so elaboration/replay does not re-run large closed computations. -/
namespace BizKitQuintAssistantBodyReceipts
open BizKitQuintAssistantBodyBinding
open BizKitQuintAssistantBodyAST
open BizKitQuintAssistantBodyExtract
open BizKitQuintAssistantBodyTokens
open BizKitQuintAssistantBoundary (R checkInput require Input)
open BizKitQuintAssistantSourceText (input input_checked)

set_option maxRecDepth 4096
set_option maxHeartbeats 1000000

private theorem bind_ok {α β : Type} (m : R α) (f : α → R β) (a : α) (b : β)
    (hm : m = .ok a) (hf : f a = .ok b) : m >>= f = .ok b := by
  rw [hm]
  exact hf

private theorem schema_of_parts (src : DeclSource)
    (h8 : src 8 = .ok tokens8)
    (h9 : src 9 = .ok tokens9)
    (h10 : src 10 = .ok tokens10)
    (h11 : src 11 = .ok tokens11)
    (h12 : src 12 = .ok tokens12)
    (h13 : src 13 = .ok tokens13)
    (h14 : src 14 = .ok tokens14)
    (h15 : src 15 = .ok tokens15)
    (h16 : src 16 = .ok tokens16)
    (h17 : src 17 = .ok tokens17)
    (h18 : src 18 = .ok tokens18)
    : checkSchema src = .ok () := by
  unfold checkSchema
  change (do
    let ds ← ([0,1,2,3,4,5,6,7,8,9,10] : List Nat).mapM (fun n => src (8+n))
    require (ds == stateDecls) "state signature substitution") = .ok ()
  simp only [List.mapM_cons, List.mapM_nil, Nat.reduceAdd, h8, h9, h10, h11, h12, h13,
    h14, h15, h16, h17, h18]
  rfl

theorem schema_checked : checkSchema get = .ok () :=
  schema_of_parts get tokens8_checked tokens9_checked tokens10_checked tokens11_checked
    tokens12_checked tokens13_checked tokens14_checked tokens15_checked tokens16_checked
    tokens17_checked tokens18_checked

private theorem reads_decision :
    agreesWith (helperDecl [.who,.w] .flag readsHeader tokens5) readsAST = true := by decide +kernel

theorem reads_checked : extractReads get = .ok readsAST :=
  bind_ok (get 5) (helperDecl [.who,.w] .flag readsHeader) tokens5 readsAST
    tokens5_checked ((agreesWith_iff (helperDecl [.who,.w] .flag readsHeader tokens5) readsAST).mp reads_decision)

private theorem tasks_decision :
    agreesWith (helperDecl [.w] .tasks tasksInHeader tokens6) tasksInAST = true := by decide +kernel

theorem tasks_checked : extractTasksIn get = .ok tasksInAST :=
  bind_ok (get 6) (helperDecl [.w] .tasks tasksInHeader) tokens6 tasksInAST
    tokens6_checked ((agreesWith_iff (helperDecl [.w] .tasks tasksInHeader tokens6) tasksInAST).mp tasks_decision)

private theorem home_decision :
    agreesWith (helperDecl [.t] .workspace homeHeader tokens7) homeAST = true := by decide +kernel

theorem home_checked : extractHome get = .ok homeAST :=
  bind_ok (get 7) (helperDecl [.t] .workspace homeHeader) tokens7 homeAST
    tokens7_checked ((agreesWith_iff (helperDecl [.t] .workspace homeHeader tokens7) homeAST).mp home_decision)

private theorem init_decision :
    agreesWith (bodyDecl [] .closed initHeader tokens19) initAST = true := by decide +kernel

theorem init_checked : extractInit get = .ok initAST :=
  bind_ok (get 19) (bodyDecl [] .closed initHeader) tokens19 initAST
    tokens19_checked ((agreesWith_iff (bodyDecl [] .closed initHeader tokens19) initAST).mp init_decision)

private theorem ask_decision :
    agreesWith (bodyDecl [.who,.sel] .action askHeader tokens20) askAST = true := by decide +kernel

theorem ask_checked : extractAsk get = .ok askAST :=
  bind_ok (get 20) (bodyDecl [.who,.sel] .action askHeader) tokens20 askAST
    tokens20_checked ((agreesWith_iff (bodyDecl [.who,.sel] .action askHeader tokens20) askAST).mp ask_decision)

private theorem tool_decision :
    agreesWith (bodyDecl [.named] .action toolHeader tokens21) toolAST = true := by decide +kernel

theorem tool_checked : extractTool get = .ok toolAST :=
  bind_ok (get 21) (bodyDecl [.named] .action toolHeader) tokens21 toolAST
    tokens21_checked ((agreesWith_iff (bodyDecl [.named] .action toolHeader tokens21) toolAST).mp tool_decision)

private theorem finish_decision :
    agreesWith (bodyDecl [.ids] .action finishHeader tokens22) finishAST = true := by decide +kernel

theorem finish_checked : extractFinish get = .ok finishAST :=
  bind_ok (get 22) (bodyDecl [.ids] .action finishHeader) tokens22 finishAST
    tokens22_checked ((agreesWith_iff (bodyDecl [.ids] .action finishHeader tokens22) finishAST).mp finish_decision)

private theorem revoke_decision :
    agreesWith (bodyDecl [.who] .action revokeHeader tokens23) revokeAST = true := by decide +kernel

theorem revoke_checked : extractRevoke get = .ok revokeAST :=
  bind_ok (get 23) (bodyDecl [.who] .action revokeHeader) tokens23 revokeAST
    tokens23_checked ((agreesWith_iff (bodyDecl [.who] .action revokeHeader tokens23) revokeAST).mp revoke_decision)

private theorem prefill_decision :
    agreesWith (bodyDecl [.t] .action prefillHeader tokens24) prefillAST = true := by decide +kernel

theorem prefill_checked : extractPrefill get = .ok prefillAST :=
  bind_ok (get 24) (bodyDecl [.t] .action prefillHeader) tokens24 prefillAST
    tokens24_checked ((agreesWith_iff (bodyDecl [.t] .action prefillHeader tokens24) prefillAST).mp prefill_decision)

private theorem sign_decision :
    agreesWith (bodyDecl [.who,.t] .action signHeader tokens25) signAST = true := by decide +kernel

theorem sign_checked : extractSign get = .ok signAST :=
  bind_ok (get 25) (bodyDecl [.who,.t] .action signHeader) tokens25 signAST
    tokens25_checked ((agreesWith_iff (bodyDecl [.who,.t] .action signHeader tokens25) signAST).mp sign_decision)

private theorem assemble (src : DeclSource) (p : Program)
    (hs : checkSchema src = .ok ())
    (hreads : extractReads src = .ok p.reads)
    (htasks : extractTasksIn src = .ok p.tasksIn)
    (hhome : extractHome src = .ok p.home)
    (hinit : extractInit src = .ok p.init)
    (hask : extractAsk src = .ok p.ask)
    (htool : extractTool src = .ok p.tool)
    (hfinish : extractFinish src = .ok p.finish)
    (hrevoke : extractRevoke src = .ok p.revoke)
    (hprefill : extractPrefill src = .ok p.prefill)
    (hsign : extractSign src = .ok p.sign)
    : extractFrom src = .ok p := by
  unfold extractFrom
  rw [hs, hreads, htasks, hhome, hinit, hask, htool, hfinish, hrevoke, hprefill, hsign]
  cases p
  rfl

private theorem from_boundary (i : Input) (p : Program) (hi : checkInput i = true)
    (hp : extractFrom (inputDecl i) = .ok p) : extractChecked i = .ok p := by
  unfold extractChecked
  rw [hi]
  exact hp

theorem pinned_extracted : extractChecked input = .ok program :=
  from_boundary input program input_checked
    (assemble get program schema_checked reads_checked tasks_checked home_checked
      init_checked ask_checked tool_checked finish_checked revoke_checked prefill_checked sign_checked)

end BizKitQuintAssistantBodyReceipts

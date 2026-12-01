import Lean
import BizKitVectors

/-!
# BizKitVectorFile — a committed vector file as a kernel term

`vector_lines% "f"` elaborates to the lines of tokens `BizKitVectors.tokenize` reads from
the file `f`, a path relative to the Lean source that uses it, as a literal. `vector_parts% "f" n`
elaborates to the same lines as `BizKitVectors.parts n` splits them, the header and then runs
of `n` whole vectors (`BizKitVectors.flatten_parts`: the parts are the lines), so that
`check_parts` can prove `BizKitVectors.PartsHold` one kernel check per part. This is the only
meta code the vector theorems depend on; what the tokens mean is `BizKitVectors.checkAll`,
ordinary kernel-reducible Lean. Each literal is a `List.flatten` of chunks of at most 128 lines: an
11.8 k-line list literal is too deep for the kernel ("(kernel) deep recursion", measured).
A module that uses one declares it `noncomputable`: compiling it panicked (measured).
-/

namespace BizKitVectorFile

/-- `l` in consecutive chunks of `n` elements, the last one possibly shorter. -/
def chunks (n : Nat) (l : List α) : List (List α) :=
  if _ : l.length ≤ n ∨ n = 0 then [l] else l.take n :: chunks n (l.drop n)
termination_by l.length
decreasing_by simp only [List.length_drop]; omega

open Lean Elab Term Meta

/-- The tokenized lines of the file at `path`, relative to the Lean source. -/
def fileLines (path : TSyntax `str) : TermElabM BizKitVectors.Lines := do
  let file := ((System.FilePath.mk (← getFileName)).parent.getD ".") / path.getString
  match BizKitVectors.tokenize (← IO.FS.readFile file) with
  | .ok lines => pure lines
  | .error e => throwError "{file}: {e}"

def literal (lines : BizKitVectors.Lines) : TermElabM Expr := mkAppM ``List.flatten #[toExpr (chunks 128 lines)]

elab "vector_lines% " path:str : term => do literal (← fileLines path)

elab "vector_parts% " path:str n:num : term => do
  mkListLit (toTypeExpr BizKitVectors.Lines) (← ((BizKitVectors.parts n.getNat (← fileLines path)).mapM literal))

/-- Proves `BizKitVectors.PartsHold spec parts`, `parts` a literal list, by `decide +kernel` on
each part: an auxiliary lemma, and so one kernel check, each. -/
macro "check_parts" : tactic =>
  `(tactic| ((repeat' apply And.intro) <;> first | exact True.intro | decide +kernel))

end BizKitVectorFile

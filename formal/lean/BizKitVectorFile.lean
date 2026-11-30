import Lean
import BizKitVectors

/-!
# BizKitVectorFile — a committed vector file as a kernel term

`vector_lines% "f"` elaborates to the lines of tokens `BizKitVectors.tokenize` reads from
the file `f`, a path relative to the Lean source that uses it, as a literal. It is the
layer's only meta code; what the tokens mean is `BizKitVectors.checkAll`, ordinary
kernel-reducible Lean. The literal is a `List.flatten` of chunks of at most 128 lines: an
11.8 k-line list literal is too deep for the kernel ("(kernel) deep recursion", measured).
A module that uses it declares the literal `noncomputable`: compiling it panicked (measured).
-/

namespace BizKitVectorFile

/-- `l` in consecutive chunks of `n` elements, the last one possibly shorter. -/
def chunks (n : Nat) (l : List α) : List (List α) :=
  if _ : l.length ≤ n ∨ n = 0 then [l] else l.take n :: chunks n (l.drop n)
termination_by l.length
decreasing_by simp only [List.length_drop]; omega

open Lean Elab Term Meta in
elab "vector_lines% " path:str : term => do
  let file := ((System.FilePath.mk (← getFileName)).parent.getD ".") / path.getString
  match BizKitVectors.tokenize (← IO.FS.readFile file) with
  | .ok lines => mkAppM ``List.flatten #[toExpr (chunks 128 lines)]
  | .error e => throwError "{file}: {e}"

end BizKitVectorFile

import Lean
import Lean.Replay

/-!
Direct entry to the same fresh-kernel replay body shipped with Lean 4.35.0 in
`src/lean/LeanChecker.lean` (`replayFromFresh`). This avoids that CLI's recursive
enumeration of every .olean on its search path; it does not change the kernel,
module imports, replay inputs, or any trust setting. It is a verifier executable,
not an axiom or part of the mathematical model.
-/

open Lean

unsafe def main : IO Unit := do
  initSearchPath (← findSysroot)
  IO.println "direct fresh replay: BizKitDeliverySafety"
  Lean.withImportModules #[{module := `BizKitDeliverySafety}] {} fun env => do
    discard <| (← mkEmptyEnvironment).toKernelEnv.replay env.constants.map₁
  IO.println "direct fresh replay: passed"

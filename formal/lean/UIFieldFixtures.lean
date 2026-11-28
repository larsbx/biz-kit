import BizKitUI

open BizKitUI

def ctx : Field := ⟨"merchant", .text, true, .context⟩
def qty : Field := ⟨"quantity", .positiveInteger, true, .input⟩
def rules : List Field := [ctx, qty]

def fixtureCases : List (String × List Field × List Field) :=
  [("exact", rules, rules),
   ("missing", [ctx], rules),
   ("extra", [{qty with name := "extra"}, ctx, qty], rules),
   ("scope_input", [{ctx with mode := .input}, qty], rules),
   ("wrong_type", [ctx, {qty with kind := .integer}], rules),
   ("optional", [ctx, {qty with required := false}], rules),
   ("required_hidden", [{ctx with mode := .internal}], [{ctx with mode := .internal}]),
   ("empty_name", [{ctx with name := ""}], [{ctx with name := ""}])]

example : check [ctx, qty, qty] rules = false := by decide

def main : IO Unit := do
  for (label, ds, rs) in fixtureCases do
    IO.println (label ++ "\t" ++ (if check ds rs then "1" else "0"))

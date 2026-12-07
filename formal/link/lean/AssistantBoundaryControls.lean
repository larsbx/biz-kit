import BizKitQuintAssistantBoundaryCertified

open BizKitQuintAssistantBoundary
open BizKitQuintAssistantBoundaryCertified

def pinned := BizKitQuintAssistantSourceText.input

def mutate (old replacement : String) (i : Input) : Input :=
  let edit := List.map (fun row : String => row.replace old replacement)
  ⟨edit i.head, i.decls.map edit, edit i.tail⟩

def controls : List (String × Input) :=
  [("carrier", mutate "Set(\"p\", \"q\")" "Set(\"p\", \"r\")" pinned),
   ("round bound", mutate "MAX_ROUNDS = 3" "MAX_ROUNDS = 4" pinned),
   ("wrong nondeterministic carrier", mutate "w = Workspaces.oneOf()" "w = People.oneOf()" pinned),
   ("remove powerset", mutate "Tasks.powerset().oneOf()" "Tasks.oneOf()" pinned),
   ("omit choice", mutate "prefill(t), sign(who, t)" "prefill(t)" pinned),
   ("substitute argument", mutate "ask(who, w)" "ask(who, t)" pinned),
   ("selection conjunction", mutate "any { ask" "all { ask" pinned),
   ("property omitted", mutate " and not(unsigned)" "" pinned),
   ("property inequality", mutate "rounds <= MAX_ROUNDS" "rounds < MAX_ROUNDS" pinned),
   ("witness substitution", mutate "appended > 0" "appended > 1" pinned),
   ("guarded import", mutate "GUARDED = true" "GUARDED = false" pinned),
   ("control import", mutate "GUARDED = false" "GUARDED = true" pinned),
   ("additional module", { pinned with tail := pinned.tail ++ ["module extra {}"] }),
   ("wrong header", mutate "module task_host_assistant_spec {" "module another_spec {" pinned),
   ("broken delimiter", mutate "any { ask(who, w)" "any [ ask(who, w)" pinned),
   ("declaration duplication", mutate "val MAX_ROUNDS = 3" "val MAX_ROUNDS = 3 val MAX_ROUNDS = 3" pinned)]

def runControls : IO Unit := do
  if !accepted pinned.rows || !checkInput pinned then throw (IO.userError "pinned boundary refused")
  for (name, candidate) in controls do
    if candidate.rows == pinned.rows then throw (IO.userError ("mutation did not change source: " ++ name))
    if accepted candidate.rows || checkInput candidate then
      throw (IO.userError ("boundary substitution accepted: " ++ name))
    IO.println ("PASS: " ++ name)
  let comment := { pinned with tail := pinned.tail ++ ["// harmless comment"] }
  if !accepted comment.rows || !checkInput comment then
    throw (IO.userError "comment-only positive control refused")
  -- Precisely exposes the remaining obligation: body changes are not denoted
  -- by this boundary recognizer. The independent pin/embedding gate rejects them.
  let bodyChanged := mutate "appended' = appended + 1," "appended' = appended + 2," pinned
  if bodyChanged.rows == pinned.rows || !accepted bodyChanged.rows || !checkInput bodyChanged then
    throw (IO.userError "opaque body boundary control unexpectedly changed")
  -- A forged segmentation of otherwise unaltered bytes must be refused.
  let forged : Input := ⟨pinned.head ++ pinned.decls.head!, pinned.decls.drop 1, pinned.tail⟩
  if forged.rows != pinned.rows || checkInput forged then
    throw (IO.userError "forged chunk boundary accepted")
  IO.println "PASS: comment positive, opaque-body scope and forged segmentation controls"

#eval runControls

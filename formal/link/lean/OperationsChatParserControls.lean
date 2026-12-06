import BizKitOperationsChatTlaCertified

/-! Executable negative controls. These run against actual source/config
    text independently of the byte pins, and do not introduce axioms. -/
open BizKitTlaRestrictedParser BizKitOperationsChatSourceText
open BizKitOperationsChatTlaModel BizKitOperationsChatTlaParts1
open BizKitOperationsChatTlaBinding BizKitOperationsChatTlaCertified

def replaceSource (input : ModuleInput) (old replacement : String) : ModuleInput :=
  let f := fun rows : List String => rows.map (fun row => row.replace old replacement)
  ⟨f input.header,input.definitions.map f,f input.footer⟩

def sourceMutations : List (String × String × String) :=
  [("refresh assignment", "snapshot' = TRUE", "snapshot' = FALSE"),
   ("render refresh argument", "Render(chatAt, expanded, TRUE)", "Render(chatAt, expanded, FALSE)"),
   ("render primed read", "Render(chatAt', expanded', snapshot)", "Render(chatAt, expanded', snapshot)"),
   ("LET binding", "newSlots == IF ~rebuilt THEN slots", "newSlots == IF ~rebuilt THEN expanded"),
   ("IF branch", "IF at \\in newSlots THEN at ELSE Tile", "IF at \\in newSlots THEN Tile ELSE at"),
   ("free local", "IF at \\in newSlots", "IF unknownLocal \\in newSlots"),
   ("frame omission", "UNCHANGED <<chatAt, expanded>>", "UNCHANGED chatAt"),
   ("frame substitution", "UNCHANGED <<expanded, snapshot>>", "UNCHANGED <<expanded, lost>>"),
   ("state vector omission", "slots, parent, lost>>", "slots, parent>>"),
   ("state vector reordering", "slots, parent, lost>>", "slots, lost, parent>>"),
   ("fairness action", "WF_vars(RefreshWith)", "WF_vars(RefreshWithout)"),
   ("fairness removed", " /\\ WF_vars(RefreshWith)", ""),
   ("quantified Next domain", "\\E p \\in Places :", "\\E p \\in {None} :"),
   ("quantified Next scope", "  \\/ Dock \\/", "    \\/ Dock \\/"),
   ("quantified Returns", "\\A p \\in Places :", "\\E p \\in Places :"),
   ("Returns consequent", "parent = p \\/ chatAt # p", "parent = p /\\ chatAt # p"),
   ("sentinel alias", "None == \"none\"", "None == \"tile\""),
   ("typed carrier", "expanded \\subseteq Places", "expanded \\in Places"),
   ("malformed syntax", "Render(p, expanded, snapshot)", "Render(p, expanded, snapshot"),
   ("unknown operator", "expanded \\cup {p}", "expanded \\intersect {p}")]

def configMutations : List (String × String × String) :=
  [("fair/unfair spec substitution", "SPECIFICATION Spec\n", "SPECIFICATION SpecUnfair\n"),
   ("property", "PROPERTY Returns", "PROPERTY ChatAttached"),
   ("lookup flag", "BugLookup = FALSE", "BugLookup = TRUE"),
   ("early-return flag", "BugEarlyReturn = FALSE", "BugEarlyReturn = TRUE"),
   ("place replacement", "\"work\"", "\"other\""),
   ("sentinel collision", "\"work\"", "\"tile\""),
   ("duplicate place", "\"work\"", "\"overdue\""),
   ("invariant omission", "ChatAttached ", ""),
   ("extra property directive", "PROPERTY Returns", "PROPERTY Returns\nPROPERTY NeverInline"),
   ("duplicate constant", "BugLookup = FALSE", "BugLookup = FALSE\n  BugLookup = FALSE")]

def assertControl (label : String) (ok : Bool) : IO Unit :=
  if ok then IO.println ("PASS: " ++ label)
  else throw (IO.userError ("FAILED certificate control: " ++ label))

def boundKind (input : ModuleInput) (cfg : String) : Option Bool :=
  match bindInput input cfg with
  | .ok cert => some cert.fair
  | .error _ => none

def runControls : IO Unit := do
  assertControl "pinned module accepted" (accepted source)
  assertControl "flat source parser agrees with chunk receipts"
    (resultMatches (parseUnchunkedModule source.lines) expectedDefinitions)
  assertControl "fair configuration accepted" (configAccepted fairConfig true)
  assertControl "unfair configuration accepted" (configAccepted unfairConfig false)
  assertControl "proof-carrying gate selects fair" (boundKind source fairConfig == some true)
  assertControl "proof-carrying gate selects unfair" (boundKind source unfairConfig == some false)
  for (label,old,replacement) in sourceMutations do
    let mutated := replaceSource source old replacement
    assertControl ("source " ++ label)
      (mutated.lines != source.lines && !accepted mutated && (boundKind mutated fairConfig).isNone)
  let duplicate := { source with definitions := source.definitions ++ [part1] }
  assertControl "source extra/duplicate definition" (!accepted duplicate)
  let trailing := { source with footer := source.footer ++ ["Extra == TRUE"] }
  assertControl "source trailing content" (!accepted trailing)
  let brokenComment := { source with header := source.header ++ ["(*"] }
  assertControl "source incomplete comment" (!accepted brokenComment)
  -- A syntax-preserving change is accepted by the syntactic checker, not by
  -- the external byte pin. This distinguishes the two independent checks.
  let decorated := { source with header := "\\* additional comment" :: source.header }
  assertControl "source comment-only positive control" (accepted decorated)
  for (label,old,replacement) in configMutations do
    let changed := fairConfig.replace old replacement
    assertControl ("configuration " ++ label)
      (changed != fairConfig && !configAccepted changed true &&
        (boundKind source changed).isNone)
  assertControl "fair and unfair configurations not interchangeable"
    (!configAccepted unfairConfig true && !configAccepted fairConfig false)
  IO.println ("PASS: " ++ toString (sourceMutations.length+3) ++
    " source refusals; " ++ toString (configMutations.length+2) ++ " configuration refusals")

#eval runControls

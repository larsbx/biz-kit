import BizKitDomainSpecV1

/-! Generated from `dispatch.assignments` revision 1, digest
`c42f009b2d41dce73b42b475250663b1e340ce5cd98c1c37eb68230380d7ba7f`,
by `ProofBankCore.DomainSpec.Lean`. Do not edit: change the document. -/

namespace BizKitDispatchAssignmentsV1
open BizKitDomainSpecV1

def spec : Spec where
  resources := [
    { name := "dispatcher"
      key := ["tenant_id", "key_id"]
      required := ["dispatcher_id", "pubkey"]
      optional := []
      signer := some ("key_id", "pubkey")
      exclusive := []
      actions := [
        ⟨"grant", [.role "governance"], .create "GRANTED"⟩] },
    { name := "assignment"
      key := ["tenant_id", "assignment_id"]
      required := ["load_id", "operator_id"]
      optional := ["vehicle_id", "trailer_id"]
      signer := none
      exclusive := [
        ⟨["operator_id", "vehicle_id", "trailer_id"], ["tenant_id"], ["ACTIVE"]⟩]
      actions := [
        ⟨"plan", [.holder "dispatcher" ["GRANTED"] ["tenant_id"]], .create "PLANNED"⟩,
        ⟨"activate", [.holder "dispatcher" ["GRANTED"] ["tenant_id"]], .move ["PLANNED"] "ACTIVE"⟩,
        ⟨"complete", [.holder "dispatcher" ["GRANTED"] ["tenant_id"]], .move ["ACTIVE"] "COMPLETED"⟩,
        ⟨"cancel", [.holder "dispatcher" ["GRANTED"] ["tenant_id"]], .move ["PLANNED", "ACTIVE"] "CANCELLED"⟩] }]
  tools := []

end BizKitDispatchAssignmentsV1

import BizKitDomainSpecV1

/-! Generated from `proof-bank.approvals` revision 1, digest
`a71beda5748a156adf015740b5dfb12874a16257ed4d10cef0fc383ff326c2c1`,
by `ProofBankCore.DomainSpec.Lean`. Do not edit: change the document. -/

namespace BizKitSpecificationApprovalsV1
open BizKitDomainSpecV1

def spec : Spec where
  resources := [
    { name := "specification"
      key := ["tenant_id", "digest"]
      required := ["spec_id", "revision"]
      optional := []
      signer := none
      exclusive := [
        ⟨["spec_id"], ["tenant_id"], ["PROPOSED"]⟩,
        ⟨["spec_id"], ["tenant_id"], ["APPROVED"]⟩,
        ⟨["revision"], ["tenant_id", "spec_id"], ["PROPOSED", "APPROVED", "REJECTED", "REVOKED"]⟩]
      actions := [
        ⟨"propose", [.role "governance"], .create "PROPOSED"⟩,
        ⟨"approve", [.role "governance"], .move ["PROPOSED"] "APPROVED"⟩,
        ⟨"reject", [.role "governance"], .move ["PROPOSED"] "REJECTED"⟩,
        ⟨"revoke", [.role "governance"], .move ["APPROVED"] "REVOKED"⟩] }]
  tools := []

end BizKitSpecificationApprovalsV1

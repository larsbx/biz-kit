# Signed approval of written specifications

Refs #237, #225. Status: **delivered on the ledger, over HTTP and as `mix specification`**.
There is no page for it yet, and nothing asks for an approval yet.

A [`domain-spec.v1`](2026-12-22-domain-spec-v1.md) document says what a business domain does.
This records which exact text its owner approved, so that whatever is later built, sold or
switched on can be held to that text and no other.

## Rules

Approval is a small business domain, so its rules are a document in the format it approves:
[`approvals.json`](../../apps/proof_bank_core/priv/spec/approvals.json), read as
[`approvals.md`](../../apps/proof_bank_core/priv/spec/approvals.md).

```text
propose ──> PROPOSED ──approve──> APPROVED ──revoke──> REVOKED
                └──────reject───> REJECTED
```

| Rule | Statement |
| --- | --- |
| A1 | Only declared governance proposes or decides |
| A2 | A decision names the text by its digest. A text is proposed once, so a rejected or revoked one never comes back |
| A3 | One open proposal per specification: nobody approves a text while another is waiting |
| A4 | One approved text per specification |
| A5 | A revision number is used for one text |
| A6 | A decision names the version its signer saw, and is refused if that changed |

## Decisions

| Question | Decision |
| --- | --- |
| Where does it live? | `ProofBankCore.Approvals`, the second domain on the [domain port](2026-12-22-domain-port.md), in the slot `:specifications`. The core does not name it |
| Is the document on the ledger, or only its digest? | The document, in its one spelling, at most 64 KiB. What was approved can then always be read from the ledger alone. Its id, revision and digest are read from it, never stated beside it |
| Who may approve? | A governance key of the chapter. An agent holds none, so it cannot approve its own proposal. Losing the key's role ends its authority at once; what it approved stands until revoked |
| How does a new revision replace the old? | One signed batch: revoke the old, approve the new. All or nothing, so there is never a moment with two approved texts, or with none |
| What if a later parser is stricter? | A document is judged when it is proposed and when it is about to be approved, not on replay. Old ones stay readable and revocable |
| Does it touch the key fence? | No. Neither event has a `:pubkey` field: a signer is only looked up among declared governance keys, and no key is bound. The reviewed type inventory hash of `coop_substrate.key_fence` is re-pinned in `formal/registry.json` for exactly these two added types |
| What does the signer trust? | Only documents and statuses come from the server. The administrator's side recomputes digests, renders the text itself, and signs only the exact commands that follow from what it showed |

## Use

```sh
mix specification propose my.json --chapter C --tenant T
mix specification approve DIGEST  --chapter C --tenant T   # shows the text, then asks
mix specification list            --chapter C --tenant T
```

It runs from a checkout, with the governance key in `HARNESS_KEYS_DIR`, like
`mix coop.offboard`. The routes are in
[`SpecificationController`](../../apps/task_host/lib/task_host/web/specification_controller.ex).

Anything that acts on a specification asks first:

```elixir
Approvals.approved(Log.gate().specifications, chapter, tenant, digest)
# {:ok, document} | {:error, {:specification_is, :REVOKED}} | {:error, :unknown_specification}
```

To hold *while* something is written, ask inside the append (`Log.append_if/3`), not before it.

## Evidence

- [Conformance](../../apps/proof_bank_core/test/approvals_test.exs): the code gives the
  document's verdicts on 24,000 requests made from it. The five guarantees proved in Lean for
  every document hold of this one, with no Lean written for it.
- 15 deliberate breaks of `ProofBankCore.Approvals` each fail those tests. One, a signer using
  a governance key's name with another key, survived the first run; a test was added. The
  breaks are not in the tree.
- [On the ledger](../../apps/coop_substrate/test/specification_approvals_test.exs): restart,
  the atomic replacement, competing decisions, and revoked or undeclared keys.
- [Over HTTP](../../apps/task_host/test/task_host/web/specifications_test.exs): including a
  server that asks for a signature on something other than what was shown.

## Limits

- **An approval says that a key signed, not that a person understood.** Nor does it say the
  specification is right, or that any code satisfies it.
- One thing consults it: [enabling an extension](2026-12-23-extension-activation.md). Revoking
  an approval does not stop an extension already enabled.
- The proposer and the approver may be the same key. Requiring two people needs a rule the
  format cannot state.
- Revision numbers need not increase; they are only never reused.
- A document stays on the ledger for good: no personal data or secrets belong in one.
- Where a draft came from (an interview, an agent) is not recorded.
- `tenant_id` is a name governance chooses, as in Dispatch; no registry of tenants checks it.

## Deployment

Every release that opens a shared ledger lists the same domains. Once one specification is
proposed, a release without `proof_bank_core` does not start on that ledger (rule P9). Upgrade
every such release before the first proposal.

## Verify

```sh
(cd apps/proof_bank_core && mix test --no-start)
(cd apps/coop_substrate && mix test test/specification_approvals_test.exs)
(cd apps/task_host && mix test test/task_host/web/specifications_test.exs)
```

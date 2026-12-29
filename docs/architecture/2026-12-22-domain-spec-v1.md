# `domain-spec.v1`: a business domain as a document a person approves

Refs #237, #225. Status: **the format is delivered**, with Dispatch's assignments as the
worked example. The [signed approval](2026-12-23-specification-approvals.md) of a document came next;
the interview that produces one is not built.

The [domain specification](2026-12-22-domain-specification.md) says in Lean what a domain
is. This is its written form: a JSON document that a person can approve as text, that has
one meaning in Lean, and that yields the tests an implementation must pass.

```text
document (JSON) ─┬─> text a person reads ──> approval of its digest
                 ├─> Lean term ──> what is proved for every document, and of this one
                 └─> histories ──> any implementation, compared request by request
```

## Decision

**A small fixed vocabulary, not an expression language.** Every part has one English
sentence and one meaning in Lean. What it cannot say is refused, not approximated. The
gain is that guarantees are proved once, for all documents: an author needs no Lean.

| Part | Says |
| --- | --- |
| `rules` | The owner's rules in their own words. Each must be cited by a part that enforces it |
| `roles` | Signers the host vouches for |
| `resources[].key`, `required`, `optional` | What identifies a record, and its other fields. All are text and never change |
| `resources[].signer` | The fields that name a signer by key id and public key, or `null` |
| `resources[].statuses` | The statuses a record can have |
| `actions[].create` | Makes a record in a status |
| `actions[].move` | `from` some statuses `to` one, at the version the asker saw |
| `actions[].by` | Any of: a `role`; or the signer named by a record of `holder`, `during` some statuses, with the `same` values |
| `exclusive[]` | `each` of these fields has a value on at most one record, `within` equal fields, `during` some statuses |
| `tools` | Names an agent may call, each for one action |

`ProofBankCore.DomainSpec.parse/1` also refuses unknown or repeated fields, names that refer
to nothing, hidden characters in text, a rule or role nothing uses, a status nothing reaches,
and an action nobody could ever take. An approval names the `digest`: SHA-256 of the document
with sorted keys and no spaces.

## What holds of every document

Proved in [`BizKitDomainSpecV1`](../../formal/lean/BizKitDomainSpecV1.lean), for any history:

| Theorem | Statement |
| --- | --- |
| `identity` | A key names one record |
| `exclusive` | What is said to be held once is never held twice |
| `admitted_is_allowed` | Nobody acts whom the action does not name |
| `final_stays` | A record in a status no action leaves never changes |
| `others_stay` | A request changes no record but the one it names |

## Dispatch

| | |
| --- | --- |
| The document | [`assignments.json`](../../apps/dispatch_core/priv/spec/assignments.json) |
| What a person reads | [`assignments.md`](../../apps/dispatch_core/priv/spec/assignments.md), generated |
| It says what the model says | [`same_verdicts`](../../formal/lean/BizKitDispatchAssignmentsWritten.lean): no history tells it from the domain written by hand before the format existed |
| So does the code's shape | `indexed_same_verdicts`: nor from the transcription of the Elixir module, index included |
| The code itself | [Conformance](../../apps/dispatch_core/test/dispatch_core/formal/written_specification_test.exs) on 24,000 requests made from the document. All 15 mutants of the module fail it |

## Holding your own code to a document

```sh
cd apps/proof_bank_core
mix domain_spec my.json --text my.md --lean My.lean --histories my-histories.json
```

In Elixir, give `Conformance.check/3` an initial state, a `step` and a `read`. In any other
language, replay the histories file: each request carries the records expected after it, or
`null` if it must be refused. The histories must reach every action, admitted and refused
for each reason the document gives, or the check fails.

## Limits

- **Conformance is testing**, on finitely many histories with few distinct values. It does
  not prove an implementation correct for every history.
- **That the rules in words match the parts that cite them is the reader's judgement.** The
  text puts them side by side; nothing checks it.
- Not expressible: amounts and arithmetic, dates and deadlines, fields that change, links
  that must exist between records, limits other than one, revoking a role, and reads (who may
  see what). Such a rule needs a later version of the format or a specification in Lean.
- The Elixir machine is a hand transcription of the Lean meaning, compared on 12,000 requests
  from three documents, not proved equal.
- *Which* refusal is given is not specified.
- `same_verdicts` assumes governance's key is never also a dispatcher's, which the key fence
  sees to and this model does not have.

## Next, for #237

1. The interview that proposes a document, keeping each answer's provenance (`IdeaV1`, `InterviewV1`).
2. Done: [signed approval](2026-12-23-specification-approvals.md) of a digest on the ledger,
   itself the second real domain written in this format.
3. A third, with amounts or dates. What it cannot say decides what `v2` adds.

## Verify

```sh
(cd apps/proof_bank_core && mix test --no-start)
(cd apps/dispatch_core && mix test test/dispatch_core/formal/written_specification_test.exs)
(cd formal/lean && lake build BizKitDispatchAssignmentsWritten)
```

[The workflow](../../.github/workflows/domain-spec-v1.yml) also runs the agreement and the mutants.

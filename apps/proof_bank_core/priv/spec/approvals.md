# Approval of written specifications

Record which exact text of a specification its owner approved, so that nothing is built or sold against another one.

`proof-bank.approvals`, revision 1. Digest `a71beda5748a156adf015740b5dfb12874a16257ed4d10cef0fc383ff326c2c1`.

## The rules, in the owner's words

- **A1**: Only declared governance proposes a specification or decides on one.
- **A2**: A decision names the exact text by its digest. The same text is proposed once, so what was rejected or revoked never comes back.
- **A3**: A specification has at most one open proposal, so nobody approves a text while another one is waiting.
- **A4**: A specification has at most one approved text.
- **A5**: A revision number is used for one text only.
- **A6**: A decision names the state its signer saw, and is refused if that has changed. Rejecting and revoking are final.

## What will be enforced

Whatever is not listed here is refused, and a refused request changes nothing. Fields never change once written. Every change of status names the version it saw, and is refused if the record has changed since.

- Role **governance**: a signer the chapter's governance declared.

### specification

One exact text of a specification, named by its digest.

- Identified by `tenant_id` and `digest`. That combination is used once and never again.
- Always has `spec_id` and `revision`.
- Final once `REJECTED` or `REVOKED`.

What can happen to it:

- **propose** makes a new specification, PROPOSED. Allowed for the role governance. (A1, A2, A3, A5)
- **approve** takes it from PROPOSED to APPROVED. Allowed for the role governance. (A1, A2, A4, A6)
- **reject** takes it from PROPOSED to REJECTED. Allowed for the role governance. (A1, A2, A6)
- **revoke** takes it from APPROVED to REVOKED. Allowed for the role governance. (A1, A2, A6)
- The same `spec_id` is never on two records of specification with the same `tenant_id` while both are PROPOSED. What would break this is refused. (A3)
- The same `spec_id` is never on two records of specification with the same `tenant_id` while both are APPROVED. What would break this is refused. (A4)
- The same `revision` is never on two records of specification with the same `tenant_id` and `spec_id` while both are PROPOSED or APPROVED or REJECTED or REVOKED. What would break this is refused. (A5)

### Tools an agent may call

None.

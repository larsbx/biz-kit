# Cooperative evidence and vendor certificates · review proposal

D3 and Q7 of the [owned software ADR](2026-12-09-owned-software-membership-marketplace.md)
control the wire contract. Only the vendor signs membership v1. A cooperative
may record dues. A seller signs its own feed and entitlement. A vendor also
signs licences, which remain independent of dues. The contribution, membership,
licence and seller revenue remain separate. This proposal settles no further
part of Q4 and grants no new signing authority.

For an explicitly configured business, a vendor can call
`StorefrontHost.VendorMembership.issue/5` with a trusted replay and a vendor
registration binding its actor to a chapter, entity and seller fingerprint.
C1 counts confirmed members with dues, C2 defaults to lapsed, and C3 uses the
latest paid boundary and latest grace end independently. C4 uses the existing
gate. A missing registration or a lapsed business gets no new certificate.
The adapter expects verified records from the vendor's own replay. The pure
derivation and its Lean model do not verify signatures, registration, time
or completeness. v1 carries the actor and fingerprint, not the chapter or
entity. The vendor remains responsible for that mapping. No public issuance
service or additional trust root is enabled.

D3 requires early revocation to stop new listings and sales only. Signed
revocation distribution, freshness and key custody remain N4 work. A change
to the projection alone cannot invalidate a v1 already held by a buyer.

## Host migration proposal

Keep the vendor v1 wire contract. A v1 snapshot with vendor trust keeps
its cached assertion and V4 install path. A snapshot with a cooperative
field, even if mixed, keeps the holder, follows, feed sequence and installs
but loses all membership assertions and keys of the issuing authority.
The operator can run `peer provision DIR TRUST_FILE` with independent vendor
keys, then sync a newer vendor-certified feed. Reinitializing over state is
refused. Back up the directory before upgrading. A v2-only purchase with
no prior install or vendor evidence needs reconciliation, never an
automatic v2-to-v1 conversion.

Local installs ignore `cooperative.json` and unsigned dues. Only an optional
vendor v1 for the home (actor equal to the configured home id) opens the
relay gate. A missing or invalid proof lapses membership. Restore rechecks
the file under the saved vendor trust. Local licence and entitlement checks
still apply. The test fixture uses a fresh vendor and a separate example
certificate. Issuing a real certificate requires a registered seller key.

## What a date establishes

Live federation records the signed receipt, pinned key, lock and buyer's
observation day while the seller is live. It syncs this state before
installing. `peer recover DIR` rechecks the receipt offline and is idempotent,
even after unfollow. The buyer directory is trusted and commands assume a
single writer. An interruption before the observation is durable, including
delivery across a lapse boundary, still needs independent purchase evidence.
The observation establishes receipt by that day, not a payment timestamp.

The legacy `Peers.accept/5` still admits a valid seller-signed, in-window
date for delayed installation. Without a buyer observation, the same bytes
can describe a real old sale or a backdated new one. The held certificate
has no history of gaps. The live path never falls back to legacy acceptance.
The model for V4 is unchanged and does not prove the observation protocol.

## Proposed Log support · requires key-fence review

A steward records dues using `MembershipDuesPaid`. The append gate rejects
unknown and terminal memberships, malformed amounts and any extension
past 9999-12-31 including grace. The projection preserves dues through
lifecycle transitions. A payment extends from the later of its stated
day and the prior paid boundary. This is evidence of a payment elsewhere.
Neither ledger settlement nor pricing policy is introduced. The existing
role-key bootstrap rules still apply. This event adds one name to the
reviewed inventory and cannot ship under the old key-fence digest.

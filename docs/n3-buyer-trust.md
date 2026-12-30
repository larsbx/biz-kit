# N3 buyer verification and offline recovery

A seller supplies JSON data. The buyer supplies the verifier, vendor authority,
expected seller and purchase details. This extends the Node acceptance gate in
[#585](https://github.com/larsbx/biz-kit/pull/585) at
`4d43fbc5a29d675fe7d8a12849a3a36b3f05628e`. The page-based instructions in the historical marketplace ADR describe the earlier demo. The server API and browser
page are unchanged. The seller-hosted page is outside this trust boundary.

## Establish identity before running code

1. Obtain the five buyer tools and an **independently authenticated** copy of
   `scripts/buyer-tools.sha256` from a reviewed buyer release. For instance,
   an administrator can approve and provision the manifest over the buyer's
   existing authenticated management channel. Use a buyer-controlled, private
   directory. Run the following from its root **before executing any JS**.

   ```sh
   sha256sum --check --strict scripts/buyer-tools.sha256
   ```

   Stop on any failure. The manifest in a checkout checks consistency only.
   A seller-provided replacement manifest or a hash beside a download cannot
   establish trust. The local loader rechecks the core digest before importing
   that same buffer. No imports from a seller path, HTML evaluation or network
   requests occur. Review a new core and regenerate both identities explicitly
   on updates. Keep the prior approved tools available for offline recovery.
2. Independently provision the expected vendor key ID and raw 32-byte Ed25519
   public key in canonical standard Base64. Obtain the expected actor and
   SHA-256 of its raw key from a previously authenticated follow or an
   independent operator channel. Retain the buyer's checkout ID, release,
   accepted manifest lock and holder. Never derive expectations from the
   bundle being tested. No automatic first-use or rotation fallback exists.
3. Save the seller's `/member.json`, `/keys.json`, delivered entitlement and
   bundle. At purchase run the following with those independent expectations.

   ```sh
   digest=$(node scripts/pin-purchase.mjs member.json keys.json entitlement.json \
     "$vendor_id" "$vendor_public" "$seller" "$fingerprint" "$order" \
     "$release" "$lock" "$holder" purchase.json) || exit 1
   ```

   Retain **the printed digest separately** in the buyer's authenticated order
   record. Archive the exact purchase file, bundle, receipt and approved tools.
   Back them up before discarding any delivery evidence. The record contains
   public verification material and order metadata. It needs privacy and
   integrity protection. It contains no checkout token or signing secret.
4. Offline, recover `digest` from that order record. Use a fresh target in a
   private parent with exclusive access. Use these commands for the receipt
   and the standalone install, respectively.

   ```sh
   node scripts/verify-entitlement.mjs --purchase purchase.json "$digest" \
     entitlement.json "$holder" "$lock"
   node scripts/install-standalone.mjs --purchase purchase.json "$digest" \
     bundle.json "$holder" "$dir"
   ```

   The old page-based CLI is deliberately rejected. Existing installs remain
   untouched. A legacy buyer with authenticated historical evidence can pin
   the original purchase offline using step 3. A legacy bundle and keys from
   the same download alone cannot establish who issued it. Recover prior
   evidence through an independent channel. Lack of evidence is a verification
   failure and makes no determination about ownership.

## Contract

| Boundary | Acceptance condition | Refusal or effect |
| --- | --- | --- |
| Verifier | Authenticated local launchers and bootstrap, exact core SHA-256 before import | No fallback to a seller page, including for receipt checks |
| Vendor | Exact v1 MemberCert fields, verified vendor signature and expected issuer, actor and fingerprint | No certificate authority inferred from dues, a cooperative projection, a seller key, or a key ID alone |
| Seller | Exactly one key in v1, raw-key SHA-256 matches both the certificate and buyer expectation | Extra keys fail closed, including a second licence key |
| Purchase | Receipt signature, actor, holder, order, release and lock match. Certificate and sale are no later than buyer observation. Sale precedes paid-through plus grace | Save once with exclusive creation. Recheck the retained evidence against its original observation and digest |
| Install | Same signed receipt. K2–K5 from the reviewed core. Licence names the same seller, key ID, order and issue day. Safe component names | Exclusive staging after acceptance, then rename. K6 permits only running the product. The installed record includes order, verifier, seller and purchase identities |
| Time and authority | No live network, current clock, current membership, live key lookup or cooperative vote on replay | Later lapse, withdrawal and rotation do not alter the saved evidence. No listing, sale, membership, delegation or cooperative authority is issued |

The vendor signature uses the existing `biz-kit.member.v1` tag followed by
actor, fingerprint, paid-through, decimal grace days, issue day and vendor
key ID, each prefixed by a four-byte big-endian UTF-8 byte count. The
fingerprint is lowercase hexadecimal. The paid-through day starts grace.
V4 uses the seller's signed date. Certificate issue is not a new lower bound
on historic purchases. A fresh certificate alone cannot prove when a sale
occurred. In particular a seller's backdate and delayed delivery can remain
indistinguishable. No trusted timestamp or revocation service is claimed.

The demo gates provide a known test vendor public key and obtain the
fingerprint via the harness's out-of-band home info. The demo signing seed is
public. The gate tests the protocol wiring only. Production release signing,
vendor and home key custody, early revocation distribution, authenticated
checkout transport, recovery after loss of the buyer archive and independent
sale-time evidence remain open. N4 must preserve prior purchases. A valid
signature gives no assurance about the behavior of component code. No program
is launched here.

## Proof boundary and replay

Run from the repository root with Node 22+ and the pinned Lean toolchain.

```sh
sha256sum --check --strict scripts/buyer-tools.sha256
node --test apps/storefront_core/test/js/verify.test.mjs \
  apps/storefront_host/test/js/{package,buyer}.test.mjs
scripts/check-buyer-trust.sh
```

`BizKitBuyerTrust` imports the existing guarded standalone machine.
It proves substitution refusal, identity equalities, refusal without state
change, a frame property for cooperative state, preservation of the original
obligation under its sale premise, run-only replay and retention over arbitrary
finite action lists. The acceptance witness includes a grace-day sale and
installation after lapse. The model abstracts hashes, keys, signatures,
the authentic archive and the result of package checks. The Lean proof does
not establish the Node implementation, the truth of the sale or filesystem
atomicity under a hostile local writer. The fixture tests exercise that
implementation separately. No formal registry level or protected evidence
digest changes. The new Lake target participates in the existing
proof shards. The supplemental shell check also runs locally.

For full integration also run `scripts/network-home-release.sh`,
`scripts/marketplace-separate-homes.sh` and `scripts/standalone-delivery.sh`
with the workflow's BEAM toolchain and locked dependencies. Tests compare
the local shared region byte-for-byte to the repository page and replay both
fixture sets. Approval of a changed verifier still requires independent
review of the entire buyer release.

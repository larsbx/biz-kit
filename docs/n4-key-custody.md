# N4 key custody, rotation and recovery

Gate N4 of the [roadmap](roadmap.md). Decision D3 says each home controls its
own keys and the vendor's certificates can be revoked early. Two kinds of key
sign anything a buyer relies on:

| Key | Signs | Held by | Code |
| --- | --- | --- | --- |
| Vendor key | membership certificates (`/member.json`), revocation lists (`/revocations.json`) | Biz-kit as vendor, offline | `StorefrontHost.Vendor` |
| Home key | feeds (`/feed.json`), entitlements, runtime licences | each seller home, in its own directory | `StorefrontHost.Durable` |

A buyer home holds no private key: it pins public keys and checks signatures.
Revocation is covered in the [marketplace decision record](architecture/2026-12-09-owned-software-membership-marketplace.md)
(D3, `StorefrontHost.Revocations`).

## Vendor key

**Generate it outside this repository**, on the machine that will keep it:

```sh
bin/home eval 'StorefrontHost.CLI.main(["vendor", "keygen", "/srv/vendor", "vendor-2027"])'
```

This writes two files:

- `/srv/vendor/vendor-2027.key`: the private key's 32-byte seed, mode 0600.
  It is created exclusively, so an existing key is never overwritten.
- `/srv/vendor/trust.json` contains the public keys buyers provision.
  Only public trust data and signed documents leave the vendor machine.

Back up the `.key` file to offline media. Anyone who reads it can certify any
seller.

**Certify a home** once it has given its key fingerprint (printed by `home`,
and in its `--info` file):

```sh
bin/home eval 'StorefrontHost.CLI.main(["vendor", "certify", "/srv/vendor/vendor-2027.key",
  "https://alpha.example/actor", "<fingerprint>", "2027-12-31", "member.json",
  "--seller-key-id", "demo-1", "--epoch", "1"])'
```

Use the actual seller key id from the home (`demo-1` for its initial key).
Keep a **single authoritative directory** for all issuers. Back up its
`rotation-<actor SHA-256>.json` journals together with the keys and trust
file. Each journal is the last signed checkpoint. The command verifies it
and persists the next checkpoint before writing the public output. Retry
the same epoch and key after an interrupted export. Publishing a renewal
keeps the current epoch, id and fingerprint. Replacing a key requires the
next integer and fresh values for both identifiers. Never start a new
journal for a known actor or restore an older journal as current.

The home serves that file with `home ... --member-cert member.json --trust trust.json`.
`--trust` is what the home checks its own certificate against before it builds
a standalone package.

**Revoke a home** with `vendor revoke --key /srv/vendor/vendor-2027.key OUT SEQ ACTOR FROM ...`.
Each list must keep every entry of the last one and have a higher number.
Without `--key`, `vendor revoke` signs with the public demo key, which is for
tests and the virtual network only.

**Rotate** by generating a new key id in the same directory:
`vendor keygen /srv/vendor vendor-2028`. That adds the new key to `trust.json`
beside the old one. Publish the new `trust.json`, certify with the new key from
then on. Reissue each actor's current checkpoint under the new vendor
key while both public keys are provisioned. Destroy the old `.key` once
every certificate it signed has expired. If the prior issuer was compromised,
freeze issuance and reconcile the journal against independently retained
records first. A journal signed only by a removed issuer fails closed.

**Withdraw a compromised key** by publishing a `trust.json` without it. A buyer
that takes the new file (`peer trust DIR trust.json`, `Peers.trust/2`) drops
every membership it holds. A seller's next feed restores its membership if its
certificate is signed by a key still trusted. Nothing the withdrawn key vouched
for counts any more, and nothing already installed is removed.

## How a buyer comes to trust the vendor key

A buyer home trusts exactly the keys in the `trust.json` it was given:

```sh
bin/home eval 'StorefrontHost.CLI.main(["peer", "init", "buyer", "Beta Home", "trust.json"])'
```

Get `trust.json` over a channel you already trust, such as Biz-kit's release
notes signed by its maintainers, or by hand from an operator. Never take it
from a seller, and never from the network on first use. Without a trust file,
`peer init` trusts only the public demo key.

A buyer with no Biz-kit, using the Node tools, provisions the vendor key the
same way ([N3 buyer trust](n3-buyer-trust.md), step 2). Its purchase record
keeps the seller key it bought under, so a later rotation changes nothing for
that purchase.

## Home key

**Custody.** A seller home makes its key the first time it starts on a
directory (`home ... --dir DIR`). It is kept in `DIR/key.bin`, mode 0600, and
never sent anywhere; the home serves only the public key. Back up the whole
directory while the home is stopped: `key.bin`, `retired.bin`, `store.bin` and
`package.bin` together are the home.

**Rotation.** Stop the home, then run:

```sh
bin/home eval 'StorefrontHost.CLI.main(["rotate", "DIR"])'
```

This makes a new key with a new key id (`key-…`) and prints its fingerprint.
The old public key moves to `DIR/retired.bin`, and the old private key is not
kept. Give the vendor the new id and fingerprint through an authenticated
channel. Repeat the certification command with that id, fingerprint and
the next epoch, then start the home with the resulting certificate.

From then on the home signs with the new key. It still serves the old public
key in `/keys.json`, so everything the old key signed still verifies.

### What a buyer checks

K1 uses a `biz-kit.rotation.v1` envelope at `/member.json` and in the feed.
Its five fields are `schema`, `member`, `epoch`, `history` and `signature`.
The nested v1 membership binds the actor, fingerprint, membership dates and
vendor id. The same vendor signs the length-prefixed v1 payload, its Base64
signature, the decimal epoch and each ordered row's decimal index, seller
key id and lowercase SHA-256 fingerprint, under the rotation domain.
A checkpoint re-attests the whole prefix in one signature. Storage and
wire size grow linearly with the number of rotations.

- Rows start at 1, end at the declared integer epoch and have no gaps or
  duplicate ids or fingerprints. The final row must identify the key being
  pinned. A higher number with a different saved prefix fails.
- A buyer at A can jump to C on the complete signed history A, B, C.
  It remembers B even if B's public key is unavailable. A genuine B
  certificate, a later feed sequence or a new alias cannot move it back.
- Active peers still require a valid new-key feed, advancing sequence,
  valid membership, grace policy and revocation checks. Future certificates
  fail. A same-key certificate cannot change the saved history. Replacing
  vendor trust drops membership while retaining the local history.
  Unfollowing preserves the last sequence and key history. Following again
  can only reuse that pin or establish a verified extension before the next
  feed. Reinitializing an existing buyer directory fails.
- Legacy v1 certificates can bootstrap or renew a legacy pin. They cannot
  rotate one or replace an authenticated history. For migration, reconstruct
  the history in order from independently verified vendor records, including
  earlier retired keys. The first checkpoint must contain the legacy pin
  after all locally known retired keys. The buyer cannot detect omissions
  it never observed before migration. The original command without the two
  new options still produces a v1 certificate for legacy consumers.

K2 uses **local purchase evidence**. `Peers.accept/5` verifies and records
the exact signed receipt before installing. `Peers.remember/5` performs
the same admission without installation. Save its returned state before
deferring delivery. A replay checks the original signing key, holder,
actor, release, lock, receipt identity, date and signature against the
recorded purchase. Revocation on the sale date still applies. Subsequent
catalogue changes and membership lapse do not erase that record.

After local retirement even a correctly signed, backdated or same-day
receipt is insufficient on its own. Signing an epoch with a stolen seller
key would have the same problem. A genuine claim first presented after
retirement requires independent reconciliation. Do not manufacture prior
observation from an order number, date or installed release.

Existing installs and offline receipt/key files survive upgrade. Older
state files lack exact receipt evidence. They keep their installs without
automatically admitting new claims. Each subsequent purchase archives
the signed receipt with its own public key under `entitlements/.../history/`,
including an older export before replacement. Offline verification
establishes the signature against the retained key, not current authority.

The N3 Node verifier still consumes a single v1 certificate and exactly
one key. For a new standalone purchase use the nested `member` object and
only the purchase key selected against the independently expected fingerprint.
Keep previously pinned purchase records unchanged. Node does not track K1.

**Recovery.** If `key.bin` is lost or exposed, rotate: there is no other way
to replace a home key.
- **Lost:** a home whose `key.bin` is missing will not start (`:no_key`).
  Rather than make up a key under the old id, it waits for `rotate DIR`, which
  gives it a new key and keeps `store.bin` and `retired.bin`, so its sales and
  its retired public keys survive. The lost key's public half is gone, so what
  it signed verifies only where a buyer kept it, as every buyer home does under
  `entitlements/`.
- **Exposed:** rotate at once, and ask the vendor to certify only the new
  fingerprint.

Buyers that sync follow the new key. Until they do, they still accept the old
key, as they would any key they pinned.

## Partitions and recovery boundaries

Continuity is relative to the last durable local state. During a partition
the same A, B prefix is possible whether the vendor stopped at B or already
issued C. Buyers may accept B and its sales until they learn C. Delayed
revocations have the same limitation. A malicious issuer can equivocate
between isolated buyers. A trusted fresh checkpoint or an online authority
would be needed for a stronger freshness requirement. Neither is assumed.
Copying an old buyer directory over a newer one can also undo its floor.

Vendor commands use an exclusive journal lock. Buyer writes use
`peers.lock` across the read, checks and save. If a writer dies, stop all
writers and inspect the last committed state and any partial exports before
removing a stranded lock directory. Preserve a backup first. These are
local file locks. No hardware module or distributed consensus is involved.

## Replaying the checks

```sh
(cd apps/storefront_host && mix test --warnings-as-errors)
(cd formal/lean && lake build BizKitStorefrontRotation)
python3 -I scripts/formal_registry_audit.py --plan quint | grep storefront_host_rotation > /tmp/n4.plan
bash formal/check_coverage.sh /tmp/n4.plan
node formal/quint/check-storefront-rotation.mjs
bash scripts/virtual-network.sh
```

The [Lean model](../formal/lean/BizKitStorefrontRotation.lean) abstracts
authenticated inputs and exact receipt identity. The [Quint model](../formal/quint/obligations/storefront_host_rotation.qnt)
bounds a single buyer to three same-day epochs. Its control removes the
continuity and prior-evidence checks. Its witnesses cover catching up and
installing a deferred purchase, and accepting a stale prefix. The JavaScript
enumeration is an independent finite cross-check. None proves that the
Elixir implementation refines the models. The network test uses the public
demo vendor and requires Linux network namespaces.

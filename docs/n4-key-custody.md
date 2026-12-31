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
- `/srv/vendor/trust.json`: every vendor public key by key id. This is the
  only file that leaves the machine.

Back up the `.key` file to offline media. Anyone who reads it can certify any
seller.

**Certify a home** once it has given its key fingerprint (printed by `home`,
and in its `--info` file):

```sh
bin/home eval 'StorefrontHost.CLI.main(["vendor", "certify", "/srv/vendor/vendor-2027.key",
  "https://alpha.example/actor", "<fingerprint>", "2027-12-31", "member.json"])'
```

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
then on, and destroy the old `.key` once every certificate it signed has
expired.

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
kept. Have the vendor certify the new fingerprint, then start the home with
that certificate.

From then on the home signs with the new key. It still serves the old public
key in `/keys.json`, so everything the old key signed still verifies.

A buyer home follows the new key when it next syncs, on rule K1
(`Peers.rotate/5`): it moves its pin only if the feed carries a certificate
that meets all of these:
- signed by a vendor key it trusts;
- for the same actor;
- vouching for the new key;
- dated no earlier than the certificate its pin rests on;

and only to a key it has never pinned before.

Under rule K2, an entitlement signed under the old key installs only if it is
dated no later than the day of the new certificate. What was bought before
the rotation stays installable, and a stolen old key cannot take the pin back.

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

## What this does not cover

- A buyer that skips a key, because the seller rotated twice between two of its
  syncs, has no record of the middle key. Stolen together with its genuine
  certificate, that key could take the pin. Sync at least as often as sellers
  rotate.
- Dates are days. On the day of a rotation both keys sign, so a stolen old key
  can sign an entitlement dated that day.
- No hardware security module or key-sharing scheme is used. Custody is a file
  readable only by its owner, on a machine its owner controls.

The model is [`storefront_host_rotation.qnt`](../formal/quint/obligations/storefront_host_rotation.qnt)
(obligation `storefront_host.rotation`).

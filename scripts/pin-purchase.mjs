#!/usr/bin/env node
// Run once with the buyer's own expectations and vendor public key.
// Retain the printed digest in the buyer's trusted order record.
import { writeFileSync } from "node:fs";
import { invalid, load, readJson, refuse, sha256 } from "./buyer-bootstrap.mjs";

const args = process.argv.slice(2);
if (args.length !== 12) {
  console.error("usage: pin-purchase.mjs MEMBER KEYS ENTITLEMENT VENDOR_ID VENDOR_KEY SELLER FINGERPRINT ORDER RELEASE LOCK HOLDER OUT");
  process.exit(2);
}
const [member, keys, entitlement, vendorId, vendorKey, seller, fingerprint, order, release, lock, holder, out] = args;
try {
  const { receipt } = await load();
  const e = readJson(entitlement);
  const p = {
    schema: "biz-kit.buyer-purchase.v1", vendorId, vendorKey, seller, fingerprint, order, release, lock,
    observedOn: new Date().toISOString().slice(0, 10),
    member: readJson(member), keys: readJson(keys), receiptSignature: e.signature,
  };
  const verdict = await receipt(p, e, holder, lock);
  if (verdict !== "ok") refuse(verdict);
  const bytes = Buffer.from(JSON.stringify(p) + "\n");
  writeFileSync(out, bytes, { flag: "wx", mode: 0o600 });
  console.log(sha256(bytes));
} catch (error) {
  invalid(error);
}

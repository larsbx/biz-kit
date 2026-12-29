#!/usr/bin/env node
// A buyer with no Biz-kit checks an entitlement: it runs the check of the
// one-file verifier page it downloaded from the seller (GET /verify), the
// same code a browser runs, under Node instead of a browser. Nothing else
// from Biz-kit is used, and nothing is fetched.
//
//   node scripts/verify-entitlement.mjs verify.html entitlement.json keys.json HOLDER LOCK
//
// Prints the verdict (ok, forged, tampered, wrong_holder, lock_mismatch or
// malformed) and exits 0 only for ok.
import { load, readJson } from "./verify-core.mjs";

const [page, entitlement, keys, holder, lock] = process.argv.slice(2);
if (lock === undefined) {
  console.error("usage: verify-entitlement.mjs verify.html entitlement.json keys.json HOLDER LOCK");
  process.exit(2);
}

const { BizKitReceipt } = load(page);
const verdict = await BizKitReceipt.verify(readJson(entitlement), readJson(keys), holder, lock);
console.log(verdict);
process.exit(verdict === "ok" ? 0 : 1);

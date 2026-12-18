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
import { readFileSync } from "node:fs";
import vm from "node:vm";

const [page, entitlement, keys, holder, lock] = process.argv.slice(2);
if (lock === undefined) {
  console.error("usage: verify-entitlement.mjs verify.html entitlement.json keys.json HOLDER LOCK");
  process.exit(2);
}

const core = /<script id="verify-core">([\s\S]*?)<\/script>/.exec(readFileSync(page, "utf8"));
if (!core) {
  console.error("no verifier in " + page);
  process.exit(2);
}

const context = vm.createContext({ crypto: globalThis.crypto, atob, TextEncoder, Uint8Array, DataView, Date });
vm.runInContext(core[1], context);
const read = (path) => JSON.parse(readFileSync(path, "utf8"));
const verdict = await context.BizKitReceipt.verify(read(entitlement), read(keys), holder, lock);
console.log(verdict);
process.exit(verdict === "ok" ? 0 : 1);

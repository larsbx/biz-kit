#!/usr/bin/env node
import { invalid, load, purchase, readJson, refuse } from "./buyer-bootstrap.mjs";

const args = process.argv.slice(2);
if (args.length !== 6 || args[0] !== "--purchase") {
  console.error("usage: verify-entitlement.mjs --purchase PURCHASE DIGEST ENTITLEMENT HOLDER LOCK");
  process.exit(2);
}
const [, path, id, entitlement, holder, lock] = args;
try {
  const { receipt } = await load();
  const verdict = await receipt(purchase(path, id), readJson(entitlement), holder, lock);
  if (verdict !== "ok") refuse(verdict);
  console.log("ok");
} catch (error) {
  invalid(error);
}

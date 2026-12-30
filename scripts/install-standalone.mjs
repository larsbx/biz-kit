#!/usr/bin/env node
// Gate N3: a buyer with no Biz-kit installs a standalone product it bought.
// The bundle is what the seller's POST /orders/:id/package answered: the
// package, a runtime licence and the entitlement. It is checked with the
// check of the seller's verifier page (GET /verify), the code a browser
// runs, against the seller's keys (GET /keys.json): the lock, every
// component's digest, the entitlement and the licence. Nothing is fetched.
//
//   node scripts/install-standalone.mjs verify.html bundle.json keys.json HOLDER DIR
//
// On ok it writes each component to DIR/components/APP and DIR/installed.json,
// which permits running that one product (K6), and exits 0. Otherwise it
// prints the verdict, writes nothing and exits 1. Neither DIR nor
// DIR.partial may exist yet.
import { existsSync, mkdirSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { load, readJson } from "./verify-core.mjs";

const [page, bundlePath, keysPath, holder, dir] = process.argv.slice(2);
if (dir === undefined) {
  console.error("usage: install-standalone.mjs verify.html bundle.json keys.json HOLDER DIR");
  process.exit(2);
}
// Written beside DIR and renamed into place, so DIR holds a whole install
// or nothing; a staging directory left by an interrupted install holds
// unchecked files, so it is never reused.
const staging = dir + ".partial";
for (const path of [dir, staging]) {
  if (existsSync(path)) {
    console.error(path + " exists");
    process.exit(2);
  }
}

const { BizKitPackage } = load(page);
const bundle = readJson(bundlePath);
let verdict = await BizKitPackage.check(bundle, readJson(keysPath), holder);
// A component is written under its pinned name, so only a plain name installs.
if (verdict === "ok" && !bundle.package.pins.every((p) => /^[a-z][a-z0-9_]{0,63}$/.test(p.app))) verdict = "unsafe_name";
console.log(verdict);
if (verdict !== "ok") process.exit(1);

mkdirSync(staging); // fails if it appeared meanwhile
mkdirSync(join(staging, "components"));
const { payloads } = BizKitPackage.decodePackage(bundle.package);
for (const [app, bytes] of payloads) writeFileSync(join(staging, "components", app), bytes);
const { holder: who, seller, product, lock, pins } = bundle.licence;
writeFileSync(join(staging, "installed.json"), JSON.stringify({ holder: who, seller, product, lock, pins, permits: ["run"] }, null, 2) + "\n");
renameSync(staging, dir);

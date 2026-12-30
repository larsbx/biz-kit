#!/usr/bin/env node
// Offline, with the buyer's purchase digest. Use a private parent directory.
import { lstatSync, mkdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { invalid, load, purchase, readJson, refuse, verifierId } from "./buyer-bootstrap.mjs";

const args = process.argv.slice(2);
if (args.length !== 6 || args[0] !== "--purchase") {
  console.error("usage: install-standalone.mjs --purchase PURCHASE DIGEST BUNDLE HOLDER DIR");
  process.exit(2);
}
const [, path, id, bundlePath, holder, dir] = args;
const staging = dir + ".partial";
let created = false;
try {
  for (const target of [dir, staging]) {
    if (lstatSync(target, { throwIfNoEntry: false })) refuse("exists");
  }
  const { install, BizKitPackage } = await load();
  const p = purchase(path, id), bundle = readJson(bundlePath);
  const verdict = await install(p, bundle, holder);
  if (verdict !== "ok") refuse(verdict);

  const { payloads } = BizKitPackage.decodePackage(bundle.package);
  const { seller, product, lock, pins } = bundle.licence;
  const installed = {
    holder, seller, product, lock, pins, permits: ["run"], order: p.order,
    verifier_sha256: verifierId, purchase_sha256: id, seller_fingerprint: p.fingerprint,
  };
  mkdirSync(staging, { mode: 0o700 });
  created = true;
  mkdirSync(join(staging, "components"));
  for (const [app, bytes] of payloads) writeFileSync(join(staging, "components", app), bytes, { flag: "wx" });
  writeFileSync(join(staging, "installed.json"), JSON.stringify(installed, null, 2) + "\n", { flag: "wx" });
  renameSync(staging, dir);
  created = false;
  console.log("ok");
} catch (error) {
  if (created) rmSync(staging, { recursive: true, force: true });
  invalid(error);
}

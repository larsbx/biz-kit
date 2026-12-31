// Buyer bootstrap. Distribute with the entry points over an authenticated
// channel. The seller supplies data only. No caller-selectable code path.
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

export const verifierId = "fafde10651dbff70d582a737a35d089127c9beee586ab24bee6634afdba530ac";
export const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");
const json = (bytes) => JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
export const readJson = (path) => json(readFileSync(path));

export async function load() {
  const bytes = readFileSync(new URL("./verify-core.mjs", import.meta.url));
  if (sha256(bytes) !== verifierId) throw new Error("verifier_identity");
  // Import the exact bytes checked, without reopening the path.
  return import("data:text/javascript;base64," + bytes.toString("base64"));
}

export function purchase(path, id) {
  const bytes = readFileSync(path);
  if (sha256(bytes) !== id) throw new Error("purchase_identity");
  return json(bytes);
}

export function refuse(verdict) {
  console.log(verdict);
  process.exit(1);
}

export function invalid(error) {
  refuse(["verifier_identity", "purchase_identity"].includes(error.message) ? error.message : "malformed");
}

// The check a seller's verifier page (GET /verify) carries, run under Node
// instead of a browser: the page's verify-core script, evaluated with only
// what it needs. Nothing is fetched.
import { readFileSync } from "node:fs";
import vm from "node:vm";

export function load(page) {
  const core = /<script id="verify-core">([\s\S]*?)<\/script>/.exec(readFileSync(page, "utf8"));
  if (!core) throw new Error("no verifier in " + page);
  const context = vm.createContext({ crypto: globalThis.crypto, atob, TextEncoder, Uint8Array, DataView, Date, Map });
  vm.runInContext(core[1], context);
  return context;
}

export const readJson = (path) => JSON.parse(readFileSync(path, "utf8"));

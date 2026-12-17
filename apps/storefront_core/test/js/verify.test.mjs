// W6 in the browser: the verifier page's check gives StorefrontCore.Receipt's
// verdict on every shared vector (test/fixtures/receipt_vectors.json).
// Run with: node --test apps/storefront_core/test/js/
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const here = (p) => new URL(p, import.meta.url);
const html = readFileSync(here("../../priv/static/verify.html"), "utf8");
const core = /<script id="verify-core">([\s\S]*?)<\/script>/.exec(html)[1];
const context = vm.createContext({ crypto: globalThis.crypto, atob, TextEncoder, Uint8Array, DataView, Date });
vm.runInContext(core, context);
const { verify } = context.BizKitReceipt;
const { cases } = JSON.parse(readFileSync(here("../fixtures/receipt_vectors.json"), "utf8"));

for (const c of cases) {
  test(c.name, async () => {
    assert.equal(await verify(c.entitlement, c.keys, c.holder, c.lock), c.verdict);
  });
}

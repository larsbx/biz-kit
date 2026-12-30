// Gate N3 in the browser: the verifier page's package check gives
// StorefrontHost.Standalone.check/3's verdict on every shared vector
// (test/fixtures/package_vectors.json).
// Run with: node --test apps/storefront_host/test/js/package.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const here = (p) => new URL(p, import.meta.url);
const html = readFileSync(here("../../../storefront_core/priv/static/verify.html"), "utf8");
const core = /<script id="verify-core">([\s\S]*?)<\/script>/.exec(html)[1];
const context = vm.createContext({ crypto: globalThis.crypto, atob, TextEncoder, Uint8Array, DataView, Date, Map });
vm.runInContext(core, context);
const { check } = context.BizKitPackage;
const { cases } = JSON.parse(readFileSync(here("../fixtures/package_vectors.json"), "utf8"));

for (const c of cases) {
  test(c.name, async () => {
    assert.equal(await check(c.bundle, c.keys, c.holder), c.verdict);
  });
}

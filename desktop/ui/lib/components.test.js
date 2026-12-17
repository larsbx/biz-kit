import { test } from "node:test";
import assert from "node:assert/strict";
import { toneOf, variantOf, validateProgress } from "./components.js";

test("component tones are a closed presentation vocabulary", () => {
  for (const t of ["neutral", "info", "ok", "warn", "bad"]) assert.equal(toneOf(t), t);
  for (const t of ["authorized", "accepted", undefined, null, {}, "__proto__"]) assert.equal(toneOf(t), "neutral");
});
test("button variants never infer permissions", () => {
  for (const v of ["default", "primary", "quiet", "compact"]) assert.equal(variantOf(v), v);
  assert.equal(variantOf("sign"), "default");
  assert.equal(variantOf("approve"), "default");
});
test("progress refuses fabricated or invalid measurements", () => {
  for (const [v, m] of [[0, 100], [100,100], [2.5, 5], [null,3]]) assert.doesNotThrow(() => validateProgress(v,m));
  for (const [v,m] of [[-1,100],[101,100],[1,0],[0,-1],[NaN,100],[1,Infinity],["1",100],[undefined,100],[null,0]]) assert.throws(() => validateProgress(v,m), RangeError);
});

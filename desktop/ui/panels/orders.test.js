import { test } from "node:test";
import assert from "node:assert/strict";
import { PANELS } from "../lib/panels.js";
import operations from "./operations.js";
import orders from "./orders.js";

test("Orders is a page of its own, beside Operations and Dispatch", () => {
  const ids = PANELS.map((p) => p.id);
  for (const id of ["operations", "orders", "dispatch"]) assert.equal(ids.filter((x) => x === id).length, 1, id);
  assert.equal(orders.single, true);
  assert.equal(orders.requiresHosts, false);
  assert.notEqual(orders.id, operations.id);
  assert.equal(orders.group, "Business");
});

test("each page panel reaches only its own commands", async () => {
  const calls = [];
  globalThis.__TAURI__ = { core: { invoke: async (cmd) => (calls.push(cmd), { url: null, problem: "x" }) } };
  const { ordersStatus, operationsStatus } = await import("../lib/api.js");
  await ordersStatus();
  await operationsStatus();
  assert.deepEqual(calls, ["orders_status", "operations_status"]);
  delete globalThis.__TAURI__;
});

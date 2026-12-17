// The desktop webviews' initialization script is what makes TaskHost pages tile.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("the shell's script sets the flag tiles.js tiles on", () => {
  const script = read("../../src-tauri/src/operations.rs").match(/SHELL_SCRIPT: &str = r#"(.*)"#;/)[1];
  const page = vm.createContext({});
  page.window = page;
  vm.runInContext(script, page);
  const condition = read("../../../apps/task_host/priv/static/app/tiles.js").match(/export const tiled = (.*);/)[1];
  assert.equal(vm.runInContext(condition, page), true);
  assert.equal(vm.runInContext(condition, vm.createContext({})), false);
});

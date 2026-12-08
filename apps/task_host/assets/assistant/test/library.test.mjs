// Differential check: OpenUI's own parser reads every canonical program the
// server's gate emits (test/fixtures/assistant-programs.json, pinned by
// lang_test.exs) into the same tree, with no errors or dropped parts.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createParser } from "@openuidev/react-lang";
import { buildLibrary } from "../src/library.js";

const read = (path) => JSON.parse(readFileSync(new URL(path, import.meta.url), "utf8"));
const spec = read("../../../priv/assistant/library.json");
const vectors = read("../../../test/fixtures/assistant-programs.json");
const library = buildLibrary(spec, Object.fromEntries(spec.components.map((c) => [c.name, () => null])));
const props = new Map(spec.components.map((c) => [c.name, c.props.map((p) => p.name)]));

// OpenUI's element tree in the gate's form: [name, positional args], trailing nulls dropped.
function tree(node) {
  if (Array.isArray(node)) return node.map(tree);
  if (node?.type !== "element") return node ?? null;
  const args = props.get(node.typeName).map((name) => tree(node.props[name]));
  while (args.length && args.at(-1) === null) args.pop();
  return [node.typeName, args];
}

test("the browser library has exactly the server's components", () => {
  assert.deepEqual(Object.keys(library.components).sort(), [...props.keys()].sort());
  assert.equal(library.root, spec.root);
});

for (const { canonical, tree: expected } of vectors) {
  test(`OpenUI agrees on ${canonical.slice(0, 60)}`, () => {
    const result = createParser(library.toJSONSchema(), spec.root).parse(canonical);
    assert.deepEqual(result.meta.errors, []);
    assert.equal(result.meta.incomplete, false);
    assert.deepEqual(result.meta.unresolved, []);
    assert.deepEqual(tree(result.root), expected);
  });
}

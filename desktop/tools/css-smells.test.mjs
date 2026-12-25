import { test } from "node:test";
import assert from "node:assert/strict";
import { cssSmells } from "./css-smells.mjs";

const ids = (css) => cssSmells(css).map((s) => s.id);

test("plain operational CSS raises no prompts", () => {
  assert.deepEqual(ids(`
    .card { border: 1px solid var(--line); border-radius: 8px; box-shadow: 0 2px 8px rgba(0,0,0,.08); }
    .btn:hover { background: var(--accent-2); transition: background-color 150ms ease; }
    .avatar { border-radius: 50%; }
    body { font-family: system-ui, -apple-system, "Segoe UI", sans-serif; }
  `), []);
});

test("each smell is detected once, with its block's line", () => {
  const cases = [
    [".hero { background: linear-gradient(#000, #111); }", "gradient"],
    [".x { background: repeating-conic-gradient(red 0 10%, blue 0 20%); }", "gradient"],
    [".pill { border-radius: 999px; }", "large-radius"],
    [".panel { border-radius: 8px 24px; }", "large-radius"],
    [".float { box-shadow: 0 12px 32px rgba(0,0,0,.4); }", "heavy-shadow"],
    [".card:hover { transform: translateY(-2px); }", "hover-transform"],
    [".glass { backdrop-filter: blur(12px); }", "glass"],
    [".eyebrow { text-transform: uppercase; letter-spacing: .12em; }", "eyebrow"],
    [".ok::before { content: ''; width: 8px; height: 8px; border-radius: 50%; }", "before-dot"],
    ["body { font-family: Arial, sans-serif; }", "font-stack"],
    ["h1 { font-family: 'Trebuchet MS'; }", "font-stack"],
  ];
  for (const [css, id] of cases) assert.deepEqual(ids(css), [id], css);
});

test("blocks nested in at-rules are scanned, comments are not", () => {
  const css = `/* .a { border-radius: 40px } */\n@media (min-width: 600px) {\n  .b:hover { transform: scale(1.02); }\n}`;
  assert.deepEqual(cssSmells(css).map(({ id, line }) => [id, line]), [["hover-transform", 3]]);
});

test("hover transforms that only appear outside :hover are not flagged", () => {
  assert.deepEqual(ids(".spin { transform: rotate(90deg); }"), []);
});

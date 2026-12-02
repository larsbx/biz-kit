// Builds the chat island into TaskHost's allowlisted static files. The
// output is committed; `node build.mjs --check` rebuilds in memory and fails
// if the committed bytes differ (run by CI after `npm ci --ignore-scripts`).
import { build } from "esbuild";
import { readFile } from "node:fs/promises";

const out = new URL("../../priv/static/app/", import.meta.url).pathname;
const check = process.argv.includes("--check");

const result = await build({
  entryPoints: { assistant: new URL("src/main.jsx", import.meta.url).pathname },
  bundle: true,
  external: ["/app/assistant-host.js"],
  format: "esm",
  minify: true,
  legalComments: "none",
  jsx: "automatic",
  target: "es2022",
  define: { "process.env.NODE_ENV": '"production"' },
  loader: { ".woff": "empty", ".woff2": "empty", ".ttf": "empty", ".svg": "dataurl", ".png": "dataurl" },
  outdir: out,
  write: !check,
  logLevel: "warning",
});

if (check) {
  let stale = [];
  for (const file of result.outputFiles) {
    const committed = await readFile(file.path).catch(() => null);
    if (!committed || Buffer.compare(committed, Buffer.from(file.contents)) !== 0) stale.push(file.path);
  }
  if (stale.length) {
    console.error(`Rebuild the assistant (node build.mjs); stale: ${stale.join(", ")}`);
    process.exit(1);
  }
}

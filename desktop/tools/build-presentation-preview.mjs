// Reproducible, dependency-free static component catalogue.
// Usage: node desktop/tools/build-presentation-preview.mjs OUTPUT_DIRECTORY
import { mkdirSync, copyFileSync, readFileSync, writeFileSync } from "node:fs";
import { resolve, join } from "node:path";
import { createHash } from "node:crypto";
if (process.argv.length !== 3) throw new Error("Specify an output directory");
const target = resolve(process.argv[2]);
mkdirSync(join(target, "lib"), {recursive: true});
const files = [
  ...["index.html", "preview.js", "preview.css"].map(file => [new URL("../presentation-preview/" + file, import.meta.url), file]),
  ...["presentation.js", "presentation.css", "components.js", "components.css"].map(file => [new URL("../ui/lib/" + file, import.meta.url), "lib/" + file]),
];
const evidence = {};
for (const [source, path] of files) {
  copyFileSync(source, join(target, path));
  evidence[path] = createHash("sha256").update(readFileSync(source)).digest("hex");
}
writeFileSync(join(target, "source-hashes.json"), JSON.stringify(evidence, null, 2) + "\n");

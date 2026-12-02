// The browser side of a model-to-code link (formal/link/README.md): clicks
// through every path of a committed sequences file against the real page,
// and after every step compares the page's state, read by the adapter's
// `alpha`, with the model's state.
//
// An adapter module (apps/<app>/test/browser/<name>.adapter.cjs) exports:
//   signIn(page, base)            sign in through the real identity endpoints
//   open(page, base, host)        load the page, ready for a path's first step
//   act(page, step, host)         perform one model step (step.action, step.args)
//   alpha(page) -> object         the page's state in the model's variables
//   expected(state) -> object     the model state alpha must equal (a projection)
// `host(stage)` asks the ExUnit side to change the server (it answers "ok").
//
// Usage: node browser_replay.cjs ADAPTER BASE SEQUENCES
// Prints one JSON line: {stage:"done", paths, steps} or {stage:"diverged", where, error}.
const { chromium } = require('playwright');
const fs = require('node:fs');
const readline = require('node:readline');
const [adapterPath, base, sequencesFile] = process.argv.slice(2);
const adapter = require(adapterPath);
const doc = JSON.parse(fs.readFileSync(sequencesFile, 'utf8'));
const say = (obj) => process.stdout.write(JSON.stringify(obj) + '\n');
const lines = readline.createInterface({ input: process.stdin });
const queue = [], waiting = [];
lines.on('line', (l) => (waiting.length ? waiting.shift()(l) : queue.push(l)));
const host = async (stage) => {
  say({ stage });
  const reply = await (queue.length ? queue.shift() : new Promise((r) => waiting.push(r)));
  if (reply !== 'ok') throw new Error(`host: ${reply}`);
};
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

(async () => {
  const browser = await chromium.launch();
  let where = 'start';
  try {
    const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage();
    const errors = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    await adapter.signIn(page, base);
    let steps = 0;
    for (const [i, path] of doc.paths.entries()) {
      where = `path ${i} start`;
      await adapter.open(page, base, host);
      const start = await adapter.alpha(page);
      if (!same(start, adapter.expected(doc.init, start)))
        throw new Error(`${where}: page ${JSON.stringify(start)} is not the model's initial state`);
      for (const [j, step] of path.entries()) {
        where = `path ${i} step ${j} ${step.action}(${step.args.join(', ')})`;
        await adapter.act(page, step, host);
        const got = await adapter.alpha(page);
        const want = adapter.expected(step.state, got);
        if (!same(got, want)) throw new Error(`${where}: page ${JSON.stringify(got)} but model ${JSON.stringify(want)}`);
        steps++;
      }
    }
    if (errors.length) throw new Error(`page errors: ${errors.join('; ')}`);
    say({ stage: 'done', paths: doc.paths.length, steps });
  } catch (error) {
    say({ stage: 'diverged', where, error: String(error.message || error).split('\n')[0] });
  } finally {
    await browser.close();
    process.exit(0);
  }
})();

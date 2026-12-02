// Model-to-code link for formal/tla/OperationsChat.tla: every path in
// test/fixtures/formal/operations_chat.paths.json (all edges of TLC's state
// graph) is clicked through against the real Operations page, and after
// every step the page's state, read by `alpha` below, must equal TLC's.
//
// Places: "overdue" is the late task's row in the Past due drawer; "work" is
// the release task's card in the main work list (All work). A refresh without
// a snapshot is a real failed GET /api/v1/operations: the host breaks and
// restores its operations configuration when asked on stdin.
//
// Usage: node chat_model.cjs BASE PATHS [MUTANT]   (MUTANT: see `mutants`)
const { chromium } = require('playwright');
const fs = require('node:fs');
const readline = require('node:readline');
const [base, pathsFile, mutant = ''] = process.argv.slice(2);
const doc = JSON.parse(fs.readFileSync(pathsFile, 'utf8'));
const say = (obj) => process.stdout.write(JSON.stringify(obj) + '\n');
const lines = readline.createInterface({ input: process.stdin });
const queue = [], waiting = [];
lines.on('line', (l) => (waiting.length ? waiting.shift()(l) : queue.push(l)));
const host = async (stage) => { say({ stage }); const reply = await (queue.length ? queue.shift() : new Promise((r) => waiting.push(r))); if (reply !== 'ok') throw new Error(`host: ${reply}`); };

// Each re-introduces a fault the model's controls describe, or removes a rule.
const mutants = {
  lookup: ['const chatRoot = () => chatRootNode;', 'const chatRoot = () => document.getElementById("assistant-root");'],
  early: ['$(`metric-${id}`).parentElement.querySelector(".metric-drill")?.remove();', ''],
  collapse: ['if (chatAt?.key === key && !expanded.has(key)) chatAt = null;', ''],
};

const place = {
  overdue: { panel: '[data-section="overdue"]', toggle: (p) => p.locator('.drill-row', { hasText: 'Chase late invoice' }) },
  work: { panel: '[data-section="work"]', toggle: (p) => p.locator('.task-card', { hasText: 'Task release' }).locator('.card-actions .drill-toggle') },
};
const detail = (page, p) => {
  const t = place[p].toggle(page.locator(place[p].panel));
  return p === 'overdue' ? t.locator('xpath=..').locator('.drill') : page.locator(place.work.panel).locator('.task-card', { hasText: 'Task release' }).locator('.drill');
};

// The page's state in the model's terms.
const alpha = (page) => page.evaluate(() => {
  const placeOf = (n) => n.closest('[data-section="overdue"]') ? 'overdue' : n.closest('[data-section="work"]') ? 'work' : 'other';
  const root = document.getElementById('assistant-root');
  const parent = !root ? 'detached' : root.closest('[data-chat-slot]') ? placeOf(root) : root.closest('#assistant-panel') ? 'tile' : 'other';
  const slots = [...document.querySelectorAll('[data-chat-slot]')].map(placeOf).sort();
  const metric = document.getElementById('metric-overdue')?.textContent.trim();
  const snapshot = metric !== undefined && metric !== '—';
  const expanded = [];
  const row = [...document.querySelectorAll('[data-section="overdue"] .drill-row')].find((b) => b.textContent.includes('Chase late invoice'));
  if (row?.getAttribute('aria-expanded') === 'true') expanded.push('overdue');
  const card = [...document.querySelectorAll('[data-section="work"] .task-card')].find((c) => c.textContent.includes('Task release'));
  if (card?.querySelector('.card-actions .drill-toggle')?.getAttribute('aria-expanded') === 'true') expanded.push('work');
  return { parent, slots, snapshot, expanded };
});

const unzoom = async (page) => { if (await page.locator('.tile-zoomed').count()) await page.keyboard.press('Escape'); };

async function act(page, step) {
  const { action, place: p } = step;
  if (action === 'Expand' || action === 'Collapse') await place[p].toggle(page.locator(place[p].panel)).click();
  else if (action === 'Ask') { await detail(page, p).getByRole('button', { name: 'Ask', exact: true }).click(); await unzoom(page); }
  else if (action === 'Dock') await page.locator('[data-chat-slot] button[aria-label="Back to the Assistant tile"]').click();
  else if (action === 'RefreshWithout' || action === 'RefreshWith') {
    await host(action === 'RefreshWith' ? 'fix' : 'break');
    const status = action === 'RefreshWith' ? /Updated/ : /unavailable/;
    await page.locator('#refresh').dispatchEvent('click');
    await page.waitForFunction((re) => new RegExp(re).test(document.getElementById('status').textContent), status.source);
  } else throw new Error(`unknown action ${action}`);
}

async function signIn(page) {
  const login = await page.request.get(`${base}/auth/second/login`, { maxRedirects: 0 });
  const state = new URL(login.headers().location).searchParams.get('state');
  await page.request.get(`${base}/auth/second/callback?${new URLSearchParams({ code: 'sub-chat-model', state })}`, { maxRedirects: 0 });
}

(async () => {
  const browser = await chromium.launch();
  let where = 'start';
  try {
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    if (mutant) {
      const [from, to] = mutants[mutant] ?? (() => { throw new Error(`unknown mutant ${mutant}`); })();
      await page.route('**/app/operations.js', async (route) => {
        const response = await route.fetch();
        const body = await response.text();
        if (!body.includes(from)) throw new Error(`mutant ${mutant} does not apply`);
        await route.fulfill({ response, body: body.replace(from, to) });
      });
    }
    await signIn(page);
    let steps = 0;
    for (const [i, path] of doc.paths.entries()) {
      await host('fix');
      await page.goto(`${base}/operations?provider=second&tab=all`);
      await page.locator('[data-section="assistant"] textarea').first().waitFor({ timeout: 20_000 });
      await page.locator('[data-section="overdue"] [data-toggle="metric:overdue"]').click();
      const start = await alpha(page);
      if (JSON.stringify(start) !== JSON.stringify({ parent: doc.init.parent, slots: doc.init.slots, snapshot: doc.init.snapshot, expanded: doc.init.expanded }))
        throw new Error(`path ${i}: initial page ${JSON.stringify(start)} is not the model's initial state`);
      for (const [j, step] of path.entries()) {
        where = `path ${i} step ${j} ${step.action}${step.place ? `(${step.place})` : ''}`;
        await act(page, step);
        const got = await alpha(page);
        const want = { parent: step.state.lost ? 'detached' : step.state.parent, slots: step.state.slots, snapshot: step.state.snapshot, expanded: step.state.expanded };
        if (!want.snapshot) { delete got.expanded; delete want.expanded; } // not on the page without a snapshot
        if (JSON.stringify(got) !== JSON.stringify(want))
          throw new Error(`${where}: page ${JSON.stringify(got)} but model ${JSON.stringify(want)}`);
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

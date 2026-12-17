// formal/link adapter for task_host.chat_placement (formal/tla/OperationsChat.tla):
// how each model step is performed on the real Operations page, and how the
// page's state is read in the model's variables.
//
// Places: "overdue" is the late task's row in the Past due drawer; "work" is
// the release task's card in the main work list (All work). A refresh without
// a snapshot is a real failed GET /api/v1/operations: the host breaks and
// restores its operations configuration when asked.

const place = {
  overdue: { panel: '[data-section="overdue"]', toggle: (p) => p.locator('.drill-row', { hasText: 'Chase late invoice' }) },
  work: { panel: '[data-section="work"]', toggle: (p) => p.locator('.task-card', { hasText: 'Task release' }).locator('.card-actions .drill-toggle') },
};
const toggle = (page, p) => place[p].toggle(page.locator(place[p].panel));
const detail = (page, p) => p === 'overdue'
  ? toggle(page, p).locator('xpath=..').locator('.drill')
  : page.locator(place.work.panel).locator('.task-card', { hasText: 'Task release' }).locator('.drill');

const { desktopShell } = require('./shell.cjs');

exports.signIn = async (page, base) => {
  await page.addInitScript(desktopShell); // the model's places are tiles
  const login = await page.request.get(`${base}/auth/second/login`, { maxRedirects: 0 });
  const state = new URL(login.headers().location).searchParams.get('state');
  await page.request.get(`${base}/auth/second/callback?${new URLSearchParams({ code: 'sub-chat-model', state })}`, { maxRedirects: 0 });
};

exports.open = async (page, base, host) => {
  await host('fix');
  await page.goto(`${base}/operations?provider=second&tab=all`);
  await page.locator('[data-section="assistant"] textarea').first().waitFor({ timeout: 20_000 });
  await page.locator('[data-section="overdue"] [data-toggle="metric:overdue"]').click();
};

exports.act = async (page, { action, args: [p] }, host) => {
  if (action === 'Expand' || action === 'Collapse') await toggle(page, p).click();
  else if (action === 'Ask') {
    await detail(page, p).getByRole('button', { name: 'Ask', exact: true }).click();
    if (await page.locator('.tile-zoomed').count()) await page.keyboard.press('Escape'); // zoom is not modelled
  } else if (action === 'Dock') await page.locator('[data-chat-slot] button[aria-label="Back to the Assistant tile"]').click();
  else if (action === 'RefreshWithout' || action === 'RefreshWith') {
    await host(action === 'RefreshWith' ? 'fix' : 'break');
    const status = action === 'RefreshWith' ? 'Updated' : 'unavailable';
    await page.locator('#refresh').dispatchEvent('click');
    await page.waitForFunction((s) => document.getElementById('status').textContent.includes(s), status);
  } else throw new Error(`unknown action ${action}`);
};

exports.alpha = (page) => page.evaluate(() => {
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
  return snapshot ? { parent, slots, snapshot, expanded } : { parent, slots, snapshot };
});

// chatAt is not on the page; without a snapshot neither are the toggles.
exports.expected = (s) => {
  const want = { parent: s.lost ? 'detached' : s.parent, slots: s.slots, snapshot: s.snapshot };
  return s.snapshot ? { ...want, expanded: s.expanded } : want;
};

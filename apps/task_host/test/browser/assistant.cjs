// Real identity cookie -> real Operations page -> real assistant endpoint
// (a scripted model behind the port) -> OpenUI chat in the page's tile.
// One real API response is delayed to exercise a workspace change in flight.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const { desktopShell } = require('./shell.cjs');
const [base, screenshot] = process.argv.slice(2);
const say = obj => process.stdout.write(JSON.stringify(obj) + '\n');

(async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: screenshot ? 2 : 1 });
    await page.addInitScript(desktopShell); // the chat's tile, zoom and dock
    const foreign = [];
    page.on('request', r => { if (!r.url().startsWith(base) && !r.url().startsWith('data:')) foreign.push(r.url()); });
    const errors = [];
    page.on('pageerror', e => errors.push(String(e)));

    const login = await page.request.get(`${base}/auth/second/login`, { maxRedirects: 0 });
    const state = new URL(login.headers().location).searchParams.get('state');
    const callback = await page.request.get(`${base}/auth/second/callback?${new URLSearchParams({ code: 'sub-assistant', state })}`, { maxRedirects: 0 });
    assert.equal(callback.status(), 302);
    await page.goto(`${base}/operations?provider=second`);

    // The tile appears beside the page's own sections once the host answers 204.
    const tile = page.locator('[data-section="assistant"]');
    await tile.waitFor({ state: 'visible' });
    const composer = tile.locator('textarea').first();
    await composer.waitFor({ state: 'visible', timeout: 20_000 });
    const select = id => page.locator(`.workspace-button[data-workspace="${id}"]`).click();
    await select('desk');
    await composer.fill('What is late?');
    await composer.press('Enter');

    const table = tile.locator('.bk-table');
    await table.waitFor({ timeout: 20_000 });
    assert.match(await table.innerText(), /Task release/);
    // Appearance is independent of the assistant conversation and chosen scope.
    const mode = page.locator('[data-biz-theme-toggle]');
    const reply = await table.innerText();
    const originalAccent = await table.evaluate(el => getComputedStyle(el).getPropertyValue('--openui-text-brand').trim());
    await mode.click();
    assert.equal(await page.locator('html').getAttribute('data-ui-theme'), 'evangelion');
    assert.notEqual(await table.evaluate(el => getComputedStyle(el).getPropertyValue('--openui-text-brand').trim()), originalAccent);
    assert.equal(await table.innerText(), reply);
    await mode.click();
    assert.equal(await table.innerText(), reply);
    assert.equal(await tile.locator('script, iframe, a[href^="http"]').count(), 0);
    if (screenshot) await page.screenshot({ path: screenshot });

    // A number in the chat expands into the tasks it counts.
    await tile.locator('.bk-metric-toggle').click();
    await tile.locator('.bk-expandable .bk-table', { hasText: 'Chase late invoice' }).waitFor();

    // A task row expands; "Show on page" opens the specific task without a work list.
    await tile.locator('.bk-row-toggle', { hasText: 'Task release' }).click();
    await tile.getByRole('button', { name: 'Show on page' }).click();
    const focused = page.locator('[data-section="task-detail"]');
    await focused.waitFor({ state: 'visible' });
    await focused.locator('.drill .drill-actions').waitFor();
    assert.equal(await focused.locator('h3').textContent(), 'Task release');
    assert.equal(await page.locator('[data-section="view-all"]').isVisible(), false);
    await focused.getByRole('button',{name:'Close task'}).click();

    // A number on the page expands into its tasks, a task into details and
    // next steps, and "Ask the assistant" asks the chat as the person.
    const overdue = page.locator('[data-section="overdue"] .metric');
    await overdue.locator('#metric-overdue').click();
    await overdue.locator('.drill-row', { hasText: 'Chase late invoice' }).click();
    const detail = overdue.locator('.drill');
    await detail.locator('dt', { hasText: 'Due' }).waitFor();
    assert.equal(await detail.locator('a', { hasText: 'Open' }).count(), 1);
    assert.equal(await detail.locator('a', { hasText: 'Cancel…' }).count(), 1);
    await detail.getByRole('button', { name: 'Ask' }).click();

    // The chat opens in the panel it was asked from, under that task.
    const inline = overdue.locator('.inline-chat');
    await inline.getByText('It is a day late.').waitFor({ timeout: 20_000 });
    assert.equal(await inline.locator('#assistant-root').count(), 1);
    assert.equal(await page.locator('#assistant-away').getAttribute('hidden'), null);
    // Past due is too short for the chat, so it fills the page until docked.
    assert.equal(await page.locator('[data-section="overdue"]').getAttribute('class').then((c) => c.includes('tile-zoomed')), true);
    if (screenshot) await page.screenshot({ path: screenshot.replace(/\.png$/, '-inline.png') });

    // It survives the page's refresh, and docks back into its tile.
    await page.locator('#refresh').dispatchEvent('click'); // its tile is behind the zoom
    await page.waitForTimeout(500);
    await inline.getByText('It is a day late.').waitFor();
    await inline.getByRole('button', { name: 'Back to the Assistant tile' }).click();
    await tile.getByText('It is a day late.').waitFor();
    assert.equal(await page.locator('.inline-chat').count(), 0);
    assert.equal(await page.locator('.tile-zoomed').count(), 0);
    if (screenshot) await page.screenshot({ path: screenshot.replace(/\.png$/, '-expanded.png') });

    // OpenSection opens the page's own section.
    await page.evaluate(() => document.querySelector('[data-section="overdue"]')?.setAttribute('data-was-hidden', String(document.querySelector('[data-section="overdue"]').hidden)));
    await tile.getByRole('button', { name: 'Show past-due work' }).click();
    await page.locator('[data-section="overdue"]').waitFor({ state: 'visible' });

    // A new answer invalidates the old prefill even in the same workspace.
    await tile.locator('.bk-prefill').click();
    assert.equal(new URL(page.url()).pathname, '/operations');
    assert.equal(await page.evaluate(() => sessionStorage.getItem('biz-kit.assistant.prefill.v1')), null);
    const ask = async () => {
      await composer.fill('What should I do now?');
      await composer.press('Enter');
    };
    const refuse = async () => {
      await tile.locator('.bk-prefill').last().click();
      await page.waitForTimeout(150);
      assert.equal(new URL(page.url()).pathname, '/operations');
      assert.equal(await page.evaluate(() => sessionStorage.getItem('biz-kit.assistant.prefill.v1')), null);
    };

    // Hold a real response; switch before delivery. Both projects contain release.
    let release, fetched;
    const hold = new Promise(resolve => { release = resolve; });
    const received = new Promise(resolve => { fetched = resolve; });
    let delayed = false;
    await page.route('**/api/v1/assistant', async route => {
      if (route.request().method() !== 'POST' || delayed) return route.continue();
      delayed = true;
      const response = await route.fetch();
      fetched(response.status());
      await hold;
      await route.fulfill({ response });
    });
    await ask();
    assert.equal(await received, 200);
    await select('other');
    release();
    await tile.locator('.bk-prefill').nth(1).waitFor({ timeout: 20_000 });
    await refuse();

    // Switch after generation and then back: the old receipt must not revive.
    await select('desk');
    await ask();
    await tile.locator('.bk-prefill').nth(2).waitFor({ timeout: 20_000 });
    await select('other');
    await refuse();
    await select('desk');
    await refuse();

    await ask();
    await tile.locator('.bk-prefill').nth(3).waitFor({ timeout: 20_000 });

    // A fresh prefill hands the text to the project page; nothing is submitted.
    await tile.locator('.bk-prefill').last().click();
    await page.waitForURL(/\/app\?.*focus=release/);
    const notice = page.locator('.assistant-prefill');
    await notice.waitFor();
    assert.match(await notice.innerText(), /Duplicate of another task/);
    assert.equal(await page.evaluate(() => sessionStorage.getItem('biz-kit.assistant.prefill.v1')), null);

    assert.deepEqual(foreign, []);
    assert.deepEqual(errors, []);
    say({ stage: 'done' });
  } catch (error) {
    say({ error: String(error.stack || error) });
    process.exitCode = 1;
  } finally {
    await browser.close();
  }
})();

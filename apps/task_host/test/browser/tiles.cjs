// UI acceptance with synthetic data. Exercises real browser layout/events;
// operations.cjs separately covers real identity and ledger authorization.
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');

const assets = path.resolve(__dirname, '../../priv/static/app');
const snapshot = {
  schema_version: 1, title: 'Operations fixture', principal: 'fixture', time_zone: 'UTC',
  workspaces: [{ id: 'work', label: 'Team workspace', category: 'General', chapter_id: 'chapter', tenant_id: 'tenant', project_id: 'project',
    view: { suggestions: {}, workflows: {}, tasks: {
      draft: { state: 'in_progress', title: 'Draft for review', timing: { due_ms: null, schedule: null }, dod: { submission: { event_id: 's1' } } },
    } },
  }],
};
let signedIn = true;
const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (url.pathname === '/api/v1/operations') {
    res.writeHead(signedIn ? 200 : 401, { 'content-type': 'application/json' });
    return res.end(JSON.stringify(signedIn ? snapshot : {}));
  }
  if (url.pathname.startsWith('/auth/')) { res.writeHead(401); return res.end('{}'); }
  const file = url.pathname === '/operations' ? 'operations.html' : url.pathname === '/operations/knowledge' ? 'knowledge.html' : url.pathname === '/app' ? 'index.html' : path.basename(url.pathname);
  const target = path.join(assets, file);
  if (!fs.existsSync(target) || !fs.statSync(target).isFile()) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { 'content-type': file.endsWith('.js') ? 'text/javascript' : file.endsWith('.css') ? 'text/css' : 'text/html',
    'content-security-policy': "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'" });
  res.end(fs.readFileSync(target));
});

(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const browser = await chromium.launch({ ...(process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH } : {}) });
  const errors = [];
  try {
    const context = await browser.newContext({ viewport: { width: 1800, height: 1100 } });
    const page = await context.newPage();
    page.on('pageerror', e => errors.push(e.stack || e.message));
    page.setDefaultTimeout(10000);
    const tile = id => page.locator(`.section-tile[data-section="${id}"]`);
    const add = id => page.getByRole('combobox', { name: 'Add section', exact: true }).selectOption(id);
    const control = (id, label) => tile(id).getByRole('button', { name: label, exact: true });
    await page.goto(base + '/operations');
    await page.locator('#task-list h3').filter({ hasText: 'Draft for review' }).waitFor();
    await page.locator('#search').fill('Draft');
    const mode = page.locator('[data-biz-theme-toggle]');
    assert.equal(await mode.getAttribute('aria-pressed'), 'false');
    const bridgeBg = await page.locator('body').evaluate(el => getComputedStyle(el).backgroundColor);
    const savedLayout = await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1'));
    const writes = [];
    page.on('request', req => { if (!['GET', 'HEAD'].includes(req.method())) writes.push(req.url()); });
    await page.evaluate(() => { window.savedModeForm = document.getElementById('search'); });
    await mode.focus();
    await mode.press('Space');
    assert.equal(await mode.getAttribute('aria-pressed'), 'true');
    assert.equal(await page.locator('html').getAttribute('data-ui-theme'), 'evangelion');
    assert.notEqual(await page.locator('body').evaluate(el => getComputedStyle(el).backgroundColor), bridgeBg);
    assert.equal(await page.locator('#search').inputValue(), 'Draft');
    assert.ok(await page.evaluate(() => window.savedModeForm === document.getElementById('search')));
    assert.equal(await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1')), savedLayout);
    assert.deepEqual(writes, []);
    await page.evaluate(() => { window.savedInput = document.getElementById('search'); window.savedWork = document.getElementById('task-list'); });
    await control('work', 'Split right').click();
    await control('today', 'Close tile').click();
    await control('work', 'Zoom').click();
    assert.equal(await page.locator('.section-tile:visible').count(), 1);
    await page.keyboard.press('Escape');
    await control('filters', 'Close tile').click();
    await add('filters');
    assert.equal(await page.locator('#search').inputValue(), 'Draft');
    assert.ok(await page.evaluate(() => savedInput === document.getElementById('search') && savedWork === document.getElementById('task-list')));
    // Pick an already open section: both DOM instances survive the swap.
    await tile('filters').getByRole('combobox', { name: 'Section in this tile', exact: true }).selectOption('overdue');
    assert.equal(await page.locator('#search').inputValue(), 'Draft');
    assert.equal(await page.locator('#search').count(), 1);

    const separator = page.getByRole('separator').first();
    await separator.focus();
    await page.keyboard.press('ArrowRight');
    assert.equal(await page.getByRole('separator').first().getAttribute('aria-valuenow'), '25');
    await page.keyboard.press('Enter');
    assert.equal(await page.getByRole('separator').first().getAttribute('aria-valuenow'), '50');
    const before = await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1'));
    const box = await page.getByRole('separator').first().boundingBox();
    await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
    await page.mouse.down();
    await page.mouse.move(box.x + box.width / 2 + 80, box.y + box.height / 2, { steps: 8 });
    await page.mouse.up();
    const saved = await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1'));
    assert.notEqual(saved, before);
    await page.reload();
    await tile('work').waitFor();
    assert.equal(await mode.getAttribute('aria-pressed'), 'true');
    assert.equal(await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1')), saved);

    await add('view-today');
    await add('view-review');
    assert.match(await tile('view-today').textContent(), /Draft for review/);
    assert.match(await tile('view-review').textContent(), /Draft for review/);
    // A failed/unauthorized refresh must clear every view, including closed DOM.
    signedIn = false;
    await page.locator('#refresh').click();
    await page.waitForFunction(() => !document.body.textContent.includes('Draft for review'));
    signedIn = true;
    await page.locator('#refresh').click();
    await page.locator('#task-list h3').waitFor();
    await page.getByRole('button', { name: 'Reset section layout' }).click();
    await page.screenshot({ path: process.env.TILES_SCREENSHOT || '/tmp/biz-kit-operations-tiles.png', fullPage: true });
    await page.setViewportSize({ width: 390, height: 844 });
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
    await control('work', 'Zoom').click();
    const mobile = await tile('work').boundingBox();
    assert.ok(mobile.width <= 390 && mobile.width > 300);
    await page.keyboard.press('Escape');

    // A sibling same-origin screen shares the mode and updates the open page.
    const sibling = await page.context().newPage();
    await sibling.goto(base + '/operations/knowledge');
    const libraryMode = sibling.locator('[data-biz-theme-toggle]');
    assert.equal(await libraryMode.getAttribute('aria-pressed'), 'true');
    await libraryMode.click();
    await page.waitForFunction(() => document.documentElement.dataset.uiTheme === 'openbridge');
    assert.equal(await mode.getAttribute('aria-pressed'), 'false');
    await libraryMode.click();
    await page.waitForFunction(() => document.documentElement.dataset.uiTheme === 'evangelion');
    await sibling.close();
    await page.setViewportSize({ width: 1800, height: 1100 });
    await page.goto(base + '/app');
    assert.equal(await mode.getAttribute('aria-pressed'), 'true');
    await tile('tasks-heading').waitFor();
    await control('tasks-heading', 'Close tile').click();
    await page.evaluate(() => { location.hash = 'tasks-heading'; });
    await tile('tasks-heading').waitFor({ state: 'visible' });
    // Simulate the existing app's permission visibility updates, not a grant.
    await page.evaluate(() => { document.getElementById('admin-section').hidden = false; });
    await add('admin-0');
    await page.locator('#approve-code').fill('unsent-draft');
    await mode.click();
    assert.equal(await mode.getAttribute('aria-pressed'), 'false');
    assert.equal(await page.locator('#approve-code').inputValue(), 'unsent-draft');
    assert.deepEqual(writes, []);
    await control('admin-0', 'Close tile').click();
    await add('admin-0');
    assert.equal(await page.locator('#approve-code').inputValue(), 'unsent-draft');
    await page.evaluate(() => { document.getElementById('admin-section').hidden = true; });
    await tile('admin-0').waitFor({ state: 'hidden' });
    assert.equal(await page.getByRole('combobox', { name: 'Add section', exact: true }).locator('option[value="admin-0"]').count(), 0);
    await page.evaluate(() => { document.getElementById('admin-section').hidden = false; });
    await tile('admin-0').waitFor({ state: 'visible' });
    assert.equal(await page.locator('#approve-code').inputValue(), 'unsent-draft');
    // The first-party library uses real native controls and explicit caller-owned state.
    // Use a disposable DOM island after application authorization/layout regressions.
    const observed = await page.evaluate(async () => {
      const ui = await import("/app/components.js");
      const fixture = document.createElement("div");
      document.body.append(fixture);
      let effects = 0, selected = null, entered = null, checked = null;
      const action = ui.button("Local action", {onClick: () => effects++});
      const disabled = ui.button("Disabled", {disabled: true, onClick: () => effects++});
      const f = ui.field("Search fixture", {type: "search", help: "Only a hint", onInput: v => entered = v});
      const r = ui.readout("Count", 2);
      const p = ui.progress("Checks", 1, {max: 3});
      const c = ui.choices("View", [{id:"a",label:"A"}, {id:"b",label:"B"}], {selected:"a", onSelect: id => selected = id});
      const cl = ui.checklist([{id:"c", label:"Check"}], {onChange: (id, value) => checked = [id, value]});
      const box = ui.panel("Fixture", [action, disabled, f, r, p, c, cl, ui.status("State", "warn"), ui.alert("Notice", "Test")]);
      const table = ui.table("Fixture rows", ["Name"], [["<b>literal</b>"]]);
      const measurement = ui.meter("Capacity", 8, {max:10, unit:"units"});
      const series = ui.barSeries("Comparison", [{label:"A",value:2},{label:"B",value:4}], {max:5});
      const popup = ui.dialog("Preview", [document.createTextNode("No submission")]);
      fixture.append(box, table, measurement, series, popup);
      const identity = ui.adopt(action, "button") === action;
      action.click(); disabled.click();
      f.querySelector("input").value = "draft";
      f.querySelector("input").dispatchEvent(new Event("input"));
      c.querySelector('[data-bk-choice="b"]').click();
      const callerOwnsSelection = c.querySelector('[data-bk-choice="a"]').getAttribute("aria-pressed") === "true";
      ui.setChoice(c, selected);
      cl.querySelector("input").click();
      ui.setReadout(r, 7, "ok"); ui.setProgress(p, null, 3);
      popup.showModal(); popup.querySelector("button").click();
      const result = {identity, effects, entered, selected, checked, callerOwnsSelection,
        meter: [measurement.querySelector("meter").value, measurement.querySelector("meter").max],
        series: [...series.querySelectorAll("meter")].map(el=>[el.value,el.max]), dialogClosed: !popup.open,
        pressed: c.querySelector('[data-bk-choice="b"]').getAttribute("aria-pressed"),
        nativeButton: action.type === "button", nativeField: f.querySelector("label").htmlFor === f.querySelector("input").id,
        label: box.getAttribute("aria-labelledby") === box.querySelector("h2").id,
        hint: document.getElementById(f.querySelector("input").getAttribute("aria-describedby")).textContent,
        value: r.querySelector("[data-bk-value]").textContent,
        unknown: !p.querySelector("progress").hasAttribute("value"),
        literal: table.querySelector("td").textContent === "<b>literal</b>" && table.querySelector("td b") === null,
        header: table.querySelector("th").scope};
      fixture.remove();
      return result;
    });
    assert.deepEqual(observed, {identity:true, effects:1, entered:"draft", selected:"b", checked:["c",true],
      callerOwnsSelection:true, meter:[8,10], series:[[2,5],[4,5]], dialogClosed:true, pressed:"true", nativeButton:true, nativeField:true, label:true, hint:"Only a hint",
      value:"7", unknown:true, literal:true, header:"col"});
    assert.deepEqual(writes, []);
    assert.deepEqual(errors, []);
    console.log('PASS: theme keyboard toggle, local preference and DOM/writes isolation; Operations and TaskHost split, swap, close/reopen, DOM drafts, keyboard/pointer resize, zoom, restore, parallel views, auth clearing, mobile bounds, deep links and permission visibility');
  } catch (error) {
    console.error("Browser errors:", errors);
    for (const context of browser.contexts()) for (const page of context.pages()) {
      console.error(await page.locator("body").innerText());
      await page.screenshot({ path: "/tmp/biz-kit-tiles-failure.png", fullPage: true });
    }
    throw error;
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; }).finally(() => server.close());

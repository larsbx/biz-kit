// UI acceptance with synthetic data. Exercises real browser layout/events;
// operations.cjs separately covers real identity and ledger authorization.
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFileSync } = require('node:child_process');
const { desktopShell } = require('./shell.cjs');
const preview = fs.mkdtempSync(path.join(os.tmpdir(), 'biz-kit-preview-'));
execFileSync(process.execPath, [path.resolve(__dirname, '../../../../desktop/tools/build-presentation-preview.mjs'), preview]);

const assets = path.resolve(__dirname, '../../priv/static/app');
const snapshot = {
  schema_version: 1, title: 'Operations fixture', principal: 'fixture', time_zone: 'UTC',
  workspaces: [{ id: 'work', label: 'Team workspace', category: 'General', chapter_id: 'chapter', tenant_id: 'tenant', project_id: 'project',
    view: { suggestions: {}, workflows: {}, tasks: {
      draft: { state: 'in_progress', title: 'Draft for review', description: 'Description visible only on request', timing: { due_ms: null, schedule: null }, dod: { submission: { event_id: 's1' } } },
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
  if (url.pathname.startsWith('/preview/')) {
    const relative = url.pathname.slice('/preview/'.length) || 'index.html';
    if (!['index.html', 'preview.js', 'preview.css', 'lib/components.js', 'lib/components.css', 'lib/presentation.js', 'lib/presentation.css'].includes(relative)) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { 'content-type': relative.endsWith('.js') ? 'text/javascript' : relative.endsWith('.css') ? 'text/css' : 'text/html' });
    return res.end(fs.readFileSync(path.join(preview, relative)));
  }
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
    await context.addInitScript(desktopShell);
    const page = await context.newPage();
    page.on('pageerror', e => errors.push(e.stack || e.message));
    page.setDefaultTimeout(10000);
    const tile = id => page.locator(`.section-tile[data-section="${id}"]`);
    const add = id => page.getByRole('combobox', { name: 'Add section', exact: true }).selectOption(id);
    const control = (id, label) => tile(id).getByRole('button', { name: label, exact: true });
    await page.goto(base + '/operations');
    await page.waitForFunction(()=>document.getElementById('metric-today').textContent==='1');
    assert.equal(await page.locator('#task-list').isVisible(),false);
    assert.equal(await page.locator('#task-list .task-card').count(),0);
    assert.equal(await page.locator('.section-tile:visible .task-card').count(),0);
    // The assistant's admitted focus destination is a single authorized record.
    assert.equal(await page.evaluate(async()=> (await import('/app/operations.js')).focusTask('draft')),true);
    const focused=tile('task-detail');
    await focused.waitFor({state:'visible'});
    assert.equal(await focused.locator('h3').textContent(),'Draft for review');
    await focused.getByText('Description visible only on request').waitFor();
    assert.equal(await page.locator('#task-list').isVisible(),false);
    assert.equal(await tile('view-all').isVisible(),false);
    await focused.getByRole('button',{name:'Close task'}).click();
    await focused.waitFor({state:'hidden'});
    await page.getByRole('button',{name:'Reset section layout'}).click();
    assert.equal(await focused.locator('.drill').count(),0);
    await page.locator('[data-tab="all"]').click();
    await page.locator('#task-list h3').filter({ hasText: 'Draft for review' }).waitFor();
    assert.equal(await page.locator('#task-list .task-description').count(),0);
    await page.locator('#task-list').getByRole('button',{name:'Details'}).click();
    await page.locator('#task-list').getByText('Description visible only on request').waitFor();
    await page.locator('#task-list').getByRole('button',{name:'Details'}).click();
    assert.equal(await page.locator('#task-list .task-description').count(),0);
    await page.locator('#hide-work').click();
    assert.equal(await page.locator('#task-list .task-card').count(),0);
    await page.locator('#search').fill('Draft');
    await page.locator('#task-list h3').filter({ hasText: 'Draft for review' }).waitFor();
    const mode = page.locator('[data-biz-theme-toggle]');
    assert.equal(await mode.getAttribute('aria-pressed'), 'false');
    const bridgeBg = await page.locator('body').evaluate(el => getComputedStyle(el).backgroundColor);
    const savedLayout = await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1'));
    const writes = [];
    page.on('request', req => { if (!['GET', 'HEAD'].includes(req.method())) writes.push(req.url()); });
    // The number itself is the button, not an unrelated tiny chevron.
    const today = tile('today').locator('[data-toggle="metric:today"]');
    const review = tile('review').locator('[data-toggle="metric:review"]');
    const overdue = tile('overdue').locator('[data-toggle="metric:overdue"]');
    await today.locator('strong').click();
    assert.equal(await today.getAttribute('aria-expanded'), 'true');
    assert.equal(await tile('today').locator('.metric-list > li').count(), Number(await today.locator('strong').textContent()));
    await tile('today').getByRole('button', {name:'Draft for review'}).waitFor();
    await today.press('Enter');
    assert.equal(await today.getAttribute('aria-expanded'), 'false');
    assert.equal(await tile('today').locator('.metric-list').count(), 0);
    await page.evaluate(() => { window.savedModeForm = document.getElementById('search'); });
    await mode.focus();
    await mode.press('Space');
    assert.equal(await mode.getAttribute('aria-pressed'), 'true');
    assert.equal(await page.locator('html').getAttribute('data-ui-theme'), 'evangelion');
    assert.notEqual(await page.locator('body').evaluate(el => getComputedStyle(el).backgroundColor), bridgeBg);
    assert.equal(await page.locator('#search').inputValue(), 'Draft');
    assert.ok(await page.evaluate(() => window.savedModeForm === document.getElementById('search')));
    assert.equal(await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1')), savedLayout);
    // Search narrows the queue, not the summary's authorized membership.
    await page.locator('#search').fill('no matching title');
    await review.press('Space');
    assert.equal(await review.getAttribute('aria-expanded'), 'true');
    assert.equal(await tile('review').locator('.metric-list > li').count(), Number(await review.locator('strong').textContent()));
    await tile('review').getByRole('button', {name:'Draft for review'}).waitFor();
    await review.press('Space');
    await overdue.locator('strong').click();
    await tile('overdue').getByText('No tasks match this summary.').waitFor();
    await overdue.press('Enter');
    await page.locator('#search').fill('Draft');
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
    // A previous request is not silently repeated on reload.
    assert.equal(await page.locator('#task-list').isVisible(),false);
    await page.locator('[data-tab="all"]').click();
    assert.equal(await mode.getAttribute('aria-pressed'), 'true');
    assert.equal(await page.evaluate(() => localStorage.getItem('biz-kit.operations.tiles.v1')), saved);

    await add('view-today');
    await add('view-review');
    assert.match(await tile('view-today').textContent(), /Draft for review/);
    assert.match(await tile('view-review').textContent(), /Draft for review/);
    // A failed/unauthorized refresh must clear every view, including closed DOM.
    await review.press('Enter');
    signedIn = false;
    await page.locator('#refresh').dispatchEvent('click'); // shown only after a failure
    await page.waitForFunction(() => !document.body.textContent.includes('Draft for review'));
    assert.equal(await review.isDisabled(), true);
    assert.equal(await review.getAttribute('aria-expanded'), 'false');
    assert.equal(await page.locator('.metric-list').count(), 0);
    signedIn = true;
    await page.locator('#refresh').dispatchEvent('click'); // shown only after a failure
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
    // Exercise the actual built preview at a desktop and touch viewport.
    const previewPage = await browser.newPage({viewport:{width:390,height:844},hasTouch:true});
    previewPage.on('pageerror', e => errors.push(e.stack || e.message));
    await previewPage.goto(base + '/preview/');
    const previewMetrics = previewPage.locator('#metrics .bk-readout-action');
    assert.equal(await previewMetrics.count(),4);
    const queue=previewPage.locator('#queue'), detailPanel=previewPage.locator('#detail');
    assert.equal(await queue.isVisible(),false);
    assert.equal(await detailPanel.isVisible(),false);
    assert.equal(await previewPage.locator('#task-table tbody tr').count(),0);
    await previewPage.locator('#views [data-bk-choice="All work"]').tap();
    assert.equal(await previewPage.locator('#task-table tbody tr').count(),6);
    await previewPage.locator('#task-table').getByRole('button',{name:'Inspect Verify dispatch handoff'}).tap();
    assert.equal(await queue.isVisible(),false);
    assert.equal(await detailPanel.isVisible(),true);
    assert.equal(await previewPage.locator('.detail-info h2').textContent(),'Verify dispatch handoff');
    await detailPanel.getByRole('button',{name:'Back to results'}).tap();
    assert.equal(await previewPage.locator('#task-table tbody tr').count(),6);
    assert.equal(await detailPanel.isVisible(),false);
    await previewPage.getByRole('searchbox').fill('no matching task');
    await queue.getByRole('button',{name:'Close list'}).tap();
    assert.equal(await queue.isVisible(),false);
    for (const modeName of ['openbridge','evangelion']) {
      if (modeName==='evangelion') await previewPage.locator('[data-biz-theme-toggle]').tap();
      assert.equal(await previewPage.locator('html').getAttribute('data-ui-theme'), modeName);
      assert.equal(await previewPage.evaluate(()=>document.documentElement.scrollWidth <= innerWidth),true);
      assert.equal(await queue.isVisible(),false);
      assert.equal(await detailPanel.isVisible(),false);
      for (const card of await previewMetrics.all()) {
        const value=Number(await card.locator('strong').textContent());
        await card.locator('strong').tap();
        const modal=previewPage.locator('dialog[open]');
        await modal.waitFor();
        assert.equal(await modal.locator('.summary-record').count(),value);
        assert.match(await modal.textContent(),/independent of queue filters/);
        assert.equal(await queue.isVisible(),false);
        assert.equal(await detailPanel.isVisible(),false);
        await previewPage.keyboard.press('Escape');
        assert.equal(await modal.count(),0);
        assert.equal(await card.evaluate(el=>el===document.activeElement),true);
      }
    }
    await previewMetrics.last().press('Enter');
    await previewPage.locator('dialog[open]').getByRole('button',{name:'Inspect Publish training procedure'}).click();
    assert.equal(await previewPage.locator('.detail-info h2').textContent(),'Publish training procedure');
    assert.equal(await queue.isVisible(),false);
    await detailPanel.getByRole('button',{name:'Back to results'}).tap();
    assert.equal(await previewPage.locator('dialog[open] .summary-record').count(),1);
    assert.equal(await detailPanel.isVisible(),false);
    await previewPage.keyboard.press('Escape');
    await previewPage.locator('#views [data-bk-choice="All work"]').tap();
    assert.equal(await previewPage.getByRole('searchbox').inputValue(),'no matching task');
    await previewPage.getByRole('searchbox').fill('');
    await previewPage.locator('#task-table').getByRole('button',{name:'Inspect Publish training procedure'}).tap();
    await detailPanel.getByRole('button',{name:'Close task'}).tap();
    assert.equal(await queue.isVisible(),false);
    assert.equal(await detailPanel.isVisible(),false);
    assert.equal(await previewPage.locator('.detail-info').count(),0);
    await previewPage.close();
    // Outside the desktop shell the page keeps its own layout: no section tiles.
    const plain = await (await browser.newContext({ viewport: { width: 1280, height: 900 } })).newPage();
    plain.on('pageerror', e => errors.push(e.stack || e.message));
    await plain.goto(base + '/operations');
    await plain.locator('#metric-review').filter({ hasText: '1' }).waitFor();
    assert.equal(await plain.locator('.section-tile, .tiles-toolbar').count(), 0);
    assert.equal(await plain.locator('#main').isVisible(), true);
    // Only what serves a task: no theme switch (OS/shared preference), no Today/Review tabs (their readouts open them),
    // Refresh only after a failure, and no workspace card without work in it.
    assert.equal(await plain.locator('[data-biz-theme-toggle], [data-tab="today"], [data-tab="review"], .workspace-card').count(), 0);
    assert.equal(await plain.locator('#refresh').isVisible(), false);
    const plainReview = plain.locator('[data-toggle="metric:review"]');
    await plainReview.click();
    await plain.locator('#metric-review-results').getByText('Draft for review').waitFor();
    assert.equal(await plainReview.getAttribute('aria-expanded'), 'true');
    await plain.close();
    assert.deepEqual(errors, []);
    console.log('PASS: Untiled pages outside the desktop shell; summary-first Operations, on-demand work lists and task details; theme-independent full-card metric navigation, exact preview drilldowns, keyboard and mobile touch, empty/unavailable records, local preference and DOM/writes isolation; Operations and TaskHost split, swap, close/reopen, DOM drafts, keyboard/pointer resize, zoom, restore, parallel views, auth clearing, mobile bounds, deep links and permission visibility');
  } catch (error) {
    console.error("Browser errors:", errors);
    for (const context of browser.contexts()) for (const page of context.pages()) {
      console.error(await page.locator("body").innerText());
      await page.screenshot({ path: "/tmp/biz-kit-tiles-failure.png", fullPage: true });
    }
    throw error;
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; }).finally(() => { server.close(); fs.rmSync(preview,{recursive:true,force:true}); });

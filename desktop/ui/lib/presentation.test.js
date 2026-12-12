import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const src = readFileSync(new URL("./presentation.js", import.meta.url), "utf8");
const css = readFileSync(new URL("./presentation.css", import.meta.url), "utf8");
const key = "biz-kit.presentation.v1";
function fixture(stored, unavailable = false) {
  const data = new Map([["other-state", "preserve"], [key, stored]]);
  const dataset = {};
  const button = { setAttribute(name, value) { this[name] = value; } };
  const events = {}, windowEvents = {};
  const localStorage = {
    getItem(k) { if (unavailable) throw Error("blocked"); return data.get(k); },
    setItem(k, v) { if (unavailable) throw Error("blocked"); data.set(k, v); },
  };
  const document = {
    documentElement: { dataset },
    querySelectorAll: () => [button],
    addEventListener: (type, fn) => { events[type] = fn; },
  };
  vm.runInNewContext(src, { document, localStorage, window: { addEventListener: (type, fn) => { windowEvents[type] = fn; } } });
  const click = (selector) => events.click({ target: { closest: (s) => s === selector } });
  return { data, dataset, button, click, events, windowEvents };
}

test("OpenBridge-inspired is default; unknown values are normalized; toggling is local only", () => {
  const f = fixture("untrusted");
  assert.equal(f.dataset.uiTheme, "openbridge");
  assert.equal(f.button["aria-pressed"], "false");
  f.click("[data-biz-theme-toggle]");
  assert.equal(f.dataset.uiTheme, "evangelion");
  assert.equal(f.button["aria-pressed"], "true");
  assert.equal(f.data.get(key), "evangelion");
  assert.equal(f.data.get("other-state"), "preserve");
  assert.equal(fixture(f.data.get(key)).dataset.uiTheme, "evangelion");
  f.click("[data-biz-theme-reset]");
  assert.equal(f.dataset.uiTheme, "openbridge");
  assert.equal(f.data.get(key), "openbridge");
});

test("blocked storage permits in-document switching; unrelated clicks do nothing", () => {
  const f = fixture(null, true);
  f.click("other");
  assert.equal(f.dataset.uiTheme, "openbridge");
  f.click("[data-biz-theme-toggle]");
  assert.equal(f.dataset.uiTheme, "evangelion");
  f.events.DOMContentLoaded();
  assert.equal(f.button["aria-pressed"], "true");
});

test("same-origin storage events synchronize tabs without changing other state", () => {
  const f = fixture("openbridge");
  f.windowEvents.storage({ key: "other-state", newValue: "evangelion" });
  assert.equal(f.dataset.uiTheme, "openbridge");
  f.windowEvents.storage({ key, newValue: "evangelion" });
  assert.equal(f.dataset.uiTheme, "evangelion");
  assert.equal(f.button["aria-pressed"], "true");
  f.windowEvents.storage({ key: null, newValue: null });
  assert.equal(f.dataset.uiTheme, "openbridge");
});

function luminance(hex) {
  const rgb = hex.slice(1).match(/../g).map(c => parseInt(c, 16) / 255)
    .map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  return rgb.reduce((sum, c, i) => sum + c * [0.2126, 0.7152, 0.0722][i], 0);
}
const contrast = (a, b) => {
  const [lo, hi] = [luminance(a), luminance(b)].sort((x, y) => x - y);
  return (hi + 0.05) / (lo + 0.05);
};
test("token foregrounds meet 4.5:1 on each operational surface in all palettes", () => {
  const blocks = [...css.matchAll(/:root[^{}]*\{([^{}]+)\}/g)].map(m =>
    Object.fromEntries([...m[1].matchAll(/--bk-([\w-]+):\s*(#[a-f\d]{6})/g)].map(m => [m[1], m[2]])));
  assert.ok(blocks.length >= 5);
  for (const p of blocks.filter(p => p.bg)) {
    for (const bg of ["bg", "panel", "raised"]) {
      for (const fg of ["ink", "muted", "accent", "ok", "warn", "bad", "info"]) {
        assert.ok(contrast(p[bg], p[fg]) >= 4.5, `${bg}/${fg} ${p[bg]} ${p[fg]}`);
      }
    }
    assert.ok(contrast(p.accent, p["accent-ink"]) >= 4.5);
    assert.ok(contrast(p.warn, p["warn-soft"]) >= 4.5);
    for (const bg of ["bg", "panel", "raised"]) assert.ok(contrast(p[bg], p.line) >= 3, `boundary ${bg}/${p.line}`);
  }
});

test("legacy stored appearance values migrate without assigning authority", () => {
  assert.equal(fixture("bridge").dataset.uiTheme, "openbridge");
  const f = fixture("command");
  assert.equal(f.dataset.uiTheme, "evangelion");
  f.click("[data-biz-theme-toggle]");
  assert.equal(f.data.get(key), "openbridge");
  assert.equal(f.data.get("other-state"), "preserve");
});

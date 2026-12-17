// Presentation is a local, non-authoritative preference. No network, credentials,
// native IPC, project identity, or operational state is involved.
(() => {
  "use strict";
  const key = "biz-kit.presentation.v1";
  const normalize = (value) => (value === "evangelion" || value === "command") ? "evangelion" : "openbridge";
  let theme = "openbridge";
  try { theme = normalize(localStorage.getItem(key)); } catch { /* storage unavailable */ }

  const root = document.documentElement;
  function render() {
    root.dataset.uiTheme = theme;
    for (const button of document.querySelectorAll("[data-biz-theme-toggle]")) {
      button.setAttribute("aria-pressed", String(theme === "evangelion"));
    }
  }
  function set(next) {
    theme = normalize(next);
    render();
    try { localStorage.setItem(key, theme); } catch { /* still switch in this document */ }
  }

  // Apply before first paint, then synchronize controls once the DOM exists.
  render();
  document.addEventListener("DOMContentLoaded", render, { once: true });
  document.addEventListener("click", (event) => {
    if (event.target.closest?.("[data-biz-theme-toggle]")) {
      set(theme === "openbridge" ? "evangelion" : "openbridge");
    } else if (event.target.closest?.("[data-biz-theme-reset]")) {
      set("openbridge");
    }
  });
  window.addEventListener("storage", (event) => {
    if (event.key === key || event.key === null) {
      theme = normalize(event.newValue);
      render();
    }
  });
})();

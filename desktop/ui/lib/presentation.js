// Presentation is a local, non-authoritative preference. No network, credentials,
// native IPC, project identity, or operational state is involved.
(() => {
  "use strict";
  const key = "biz-kit.presentation.v1";
  const normalize = (value) => value === "command" ? "command" : "bridge";
  let mode = "bridge";
  try { mode = normalize(localStorage.getItem(key)); } catch { /* storage unavailable */ }

  const root = document.documentElement;
  function render() {
    root.dataset.uiMode = mode;
    for (const button of document.querySelectorAll("[data-biz-mode-toggle]")) {
      button.setAttribute("aria-pressed", String(mode === "command"));
    }
  }
  function set(next) {
    mode = normalize(next);
    render();
    try { localStorage.setItem(key, mode); } catch { /* still switch in this document */ }
  }

  // Apply before first paint, then synchronize controls once the DOM exists.
  render();
  document.addEventListener("DOMContentLoaded", render, { once: true });
  document.addEventListener("click", (event) => {
    if (event.target.closest?.("[data-biz-mode-toggle]")) {
      set(mode === "bridge" ? "command" : "bridge");
    } else if (event.target.closest?.("[data-biz-mode-reset]")) {
      set("bridge");
    }
  });
  window.addEventListener("storage", (event) => {
    if (event.key === key || event.key === null) {
      mode = normalize(event.newValue);
      render();
    }
  });
})();

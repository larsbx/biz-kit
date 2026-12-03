// Operations: the task host's own /operations page, running inside the app
// in a webview of its own (lib/page-panel.js, src-tauri/src/operations.rs).
import { operationsHide, operationsPlace, operationsReload, operationsStatus } from "../lib/api.js";
import { pagePanel } from "../lib/page-panel.js";

export { placement, samePlace } from "../lib/page-panel.js";

export default pagePanel({
  id: "operations",
  label: "Operations",
  hint: "Today's work across projects",
  icon: "operations",
  page: { status: operationsStatus, place: operationsPlace, hide: operationsHide, reload: operationsReload },
});

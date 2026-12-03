// Orders: the restaurant host's kitchen board (the rebuilt eatsbot's /board),
// a separate page from Operations and Dispatch, in a webview of its own
// (lib/page-panel.js, src-tauri/src/orders.rs).
import { ordersHide, ordersPlace, ordersReload, ordersStatus } from "../lib/api.js";
import { pagePanel } from "../lib/page-panel.js";

export default pagePanel({
  id: "orders",
  label: "Orders",
  hint: "The kitchen board's open orders",
  icon: "orders",
  page: { status: ordersStatus, place: ordersPlace, hide: ordersHide, reload: ordersReload },
});

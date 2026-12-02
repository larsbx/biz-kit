// What the chat may ask of the Operations page, checked on both sides: the
// island only emits these shapes and the host (priv/static/app/assistant-host.js)
// admits only these shapes. Neither runs a command.
export const ACTION_EVENT = "bizkit:assistant-action";
export const CONTEXT_EVENT = "bizkit:assistant-context";

export const openSection = (section) => ({ type: "open-section", section });
export const prefill = (task_id, action, text) => ({ type: "prefill", task_id, action, text });

export function emit(node, detail) {
  node.dispatchEvent(new CustomEvent(ACTION_EVENT, { bubbles: true, detail }));
}

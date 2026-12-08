// What the chat may ask of the Operations page, checked on both sides: the
// island only emits these shapes and the host (priv/static/app/assistant-host.js)
// admits only these shapes. Neither runs a command.
export const ACTION_EVENT = "bizkit:assistant-action";
export const CONTEXT_EVENT = "bizkit:assistant-context";
// The page, or a chat row, asking the chat a question as the person.
export const ASK_EVENT = "bizkit:assistant-ask";

export const openSection = (section) => ({ type: "open-section", section });
export const prefill = (task_id, action, text, answer_id) => ({ type: "prefill", task_id, action, text, answer_id });
export const focusTask = (task_id) => ({ type: "focus-task", task_id });

export function ask(node, text) {
  node.dispatchEvent(new CustomEvent(ASK_EVENT, { bubbles: true, detail: { text } }));
}

export function emit(node, detail) {
  node.dispatchEvent(new CustomEvent(ACTION_EVENT, { bubbles: true, detail }));
}

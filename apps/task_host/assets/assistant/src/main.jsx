// The Operations assistant's chat, mounted into the page's "Assistant" tile
// (docs/architecture/2026-12-02-operations-assistant.md). OpenUI's chat
// interface over POST /api/v1/assistant; answers render with the closed
// library only.
import { createRoot } from "react-dom/client";
import { AgentInterface, fetchLLM } from "@openuidev/react-ui";
import { openAIAdapter, openAIMessageFormat, useThread } from "@openuidev/react-headless";
import { useEffect } from "react";
import "@openuidev/react-ui/components.css";
import "./assistant.css";
import spec from "../../../priv/assistant/library.json";
import { buildLibrary } from "./library.js";
import { renderers } from "./components.jsx";
import { ASK_EVENT, CONTEXT_EVENT } from "./actions.js";

const root = document.getElementById("assistant-root");
const library = buildLibrary(spec, renderers);

// The host page keeps the person's workspace selection on the root node.
let context = JSON.parse(root.dataset.context || "{}");
root.addEventListener(CONTEXT_EVENT, (event) => { context = event.detail; });
const workspace = () => context.selected || context.workspaces?.[0]?.id || "";

const llm = fetchLLM({
  url: "/api/v1/assistant",
  streamAdapter: openAIAdapter(),
  messageFormat: openAIMessageFormat,
  fetch: (url, init) =>
    fetch(url, {
      ...init,
      credentials: "same-origin",
      body: JSON.stringify({ ...JSON.parse(init.body), workspace_id: workspace() }),
    }),
});

// "Ask the assistant" from the page, or "Ask about this" in a reply, sends
// the question as the person's own next message.
function AskBridge() {
  const processMessage = useThread((t) => t.processMessage);
  useEffect(() => {
    const onAsk = (event) => {
      const text = event.detail?.text;
      if (typeof text === "string" && text.trim() && text.length <= 4000)
        processMessage({ role: "user", content: text });
    };
    root.addEventListener(ASK_EVENT, onAsk);
    return () => root.removeEventListener(ASK_EVENT, onAsk);
  }, [processMessage]);
  return null;
}

createRoot(root).render(
  <AgentInterface
    llm={llm}
    componentLibrary={library}
    agentName="Operations assistant"
    scrollVariant="always"
    disableThemeProvider={false}
    starters={[
      { displayText: "What is past due?", prompt: "What is past due in this workspace?" },
      { displayText: "Plan my day", prompt: "What should I work on today, and why?" },
    ]}
  >
    <AskBridge />
  </AgentInterface>,
);

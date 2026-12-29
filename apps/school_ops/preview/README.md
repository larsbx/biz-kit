# SchoolOps Tutor Lab — synthetic static preview

This standalone browser lab demonstrates a three-subject Grade 6 tutoring dialogue with guided feedback, hints, changing questions and ephemeral practice signals. **It is not a deployed AgentCore or LLM-backed tutor.** The deterministic checker is heuristic; it cannot reliably judge explanations, cannot grade learners and cannot assert mastery.

Open `index.html` locally; no build step or API keys. It makes no network requests, persists nothing, and sends no messages. Source belongs to BizKit's SchoolOps domain; curriculum source authority remains at `larsbx/school-ops`.

**Deployment:** for an isolated web preview, connect a static hosting provider (for example Vercel) and deploy this directory as the project root. Do not treat publishing as permission to collect real learner information.

**Required before operational tutor:** teacher/guardian and learner consent, authenticated scoped learner roles, private event store and retention, approved source revisions and assessments, agent execution profiles, durable launch leases/idempotency, prompt-injection and provider controls, accessibility audit, teacher review and qualified Islamic studies source/translation/hadith/fiqh gates. No additional course IDs, learner records or production access activated.

**Verification:** inspect only synthetic examples, link/navigation, accessibility and no-remote-request behavior. Hosted CI and deployment have not been confirmed.

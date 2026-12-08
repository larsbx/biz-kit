import { projectTiles } from "./project-tiles.js";
// The minimal web view (docs/architecture/2026-10-18-decide.md): a project's
// tasks and pending suggestions from the change feed; accept, edit then accept
// (docs/architecture/2026-10-19-amend.md), or decline; each task's next
// lifecycle step, revoking delegations, and the decided suggestions
// (docs/architecture/2026-10-19-lifecycle.md); after ready, starting,
// evidence, completion and, on a reviewer device, reviewing
// (docs/architecture/2026-10-19-execution.md); cancelling and sending back
// (docs/architecture/2026-10-19-cancel-reopen.md); and, in a browser holding
// a governance key, administration (docs/architecture/2026-10-19-administration.md)
// across the chapter's projects (docs/architecture/2026-10-19-chapter-projects.md),
// all following the ledger's feeds (docs/architecture/2026-10-19-live-view.md).
// Everything is signed by this
// device's key after decoding exactly what will be signed.
//
// Opened as /app?chapter=…&tenant=…&project=… (&provider=… to choose the
// sign-in provider, default workos).

import { decode, hex } from "./cbor.js";
import { takePrefill, prefilled } from "./prefill.js";
import * as device from "./device.js";
import {
  ProjectKnowledgeQueue, KnowledgeSuggestions, projectKnowledgePath,
  knowledgeReviewCommand, knowledgeReviewRequest,
} from "./project-knowledge.js";
import {
  applyFrame,
  base64url,
  cancelledBecause,
  chapterAdministrators,
  chapterOffboarding,
  chapterKinds,
  chapterProjects,
  changedKinds,
  deviceKind,
  decidedSuggestions,
  describeTiming,
  emptyView,
  formTiming,
  grantFor,
  newTodoId,
  nextStep,
  otherSteps,
  ownDevices,
  ownRevocation,
  ownerBackfillCommands,
  ownershipError,
  pendingSuggestions,
  projectSearch,
  projectsHeld,
  receiptFor,
  revocable,
  revocationType,
  runOf,
  runReadiness,
  runs,
  runTaskIds,
  taskSummary,
  timingForm,
  todoRows,
  toReview,
  workflows,
} from "./view.js";

const params = new URLSearchParams(location.search);
const scope = ["chapter", "tenant", "project"].map((k) => params.get(k));
const [chapter, tenant, project] = scope.map((s) => encodeURIComponent(s ?? ""));
const projectPath = `/api/v1/chapters/${chapter}/tenants/${tenant}/projects/${project}`;
// Text the Operations assistant proposed for one of this project's commands
// (prefill.js); it only fills a prompt, which the person edits and signs.
const assistantPrefill = {
  current: (() => {
    try {
      return takePrefill(sessionStorage, { chapter: scope[0], tenant: scope[1], project: scope[2] }, Date.now());
    } catch {
      return null;
    }
  })(),
};
if (assistantPrefill.current) {
  const { task_id, action, text } = assistantPrefill.current;
  const verb = { add_todo: "Add todo…", cancel: "Cancel…", reopen: "Send back…" }[action];
  const notice = document.createElement("p");
  notice.className = "assistant-prefill";
  notice.setAttribute("role", "status");
  notice.textContent = `The assistant prepared “${text}” for task ${task_id}. Choose ${verb} on that task to review it; nothing is sent until you choose it.`;
  document.body.prepend(notice);
}

const $ = (id) => document.getElementById(id);
let view = emptyView();
let me = null;
let keyId = null;
let pair = null;
let publicKey = null;
let publicKeyHex = null;
let enrolled = false;
// Enrolled as a reviewer too: the same key, under a reviewer grant.
let reviewing = false;
// A governance key of this chapter: the same key, declared for this person.
let governing = false;
// One decision at a time: the confirmation dialog shows one command, and the
// bytes signed must be the ones it shows.
let deciding = false;
let focusedTask = false;

const knowledgeSuggestions = new KnowledgeSuggestions({ principal: () => me, provider: params.get("provider") || "workos" });
let knowledgeQueue = null;
try {
  if (scope.every(Boolean)) knowledgeQueue = new ProjectKnowledgeQueue({
    container: $("project-knowledge"), scope, principal: () => me,
    canReview: () => !!pair && governing && !deciding,
    decide: reviewKnowledge, selectedId: params.get("knowledge"), status: params.get("knowledge_status") || "pending",
  });
} catch { $("project-knowledge").textContent = "Choose a valid project to read its knowledge."; }

async function reviewKnowledge(candidate, decision, reason) {
  const expected = knowledgeReviewCommand(scope, candidate, decision, reason);
  const path = `${projectKnowledgePath(scope)}/${encodeURIComponent(candidate.id)}/reviews`;
  const result = await signAndSubmit(
    () => governed("POST", path, knowledgeReviewRequest(expected, keyId)),
    expected,
    { submitPath: (prepared) => `${path}/${encodeURIComponent(prepared.id)}`, confirm: true },
  );
  if (result) knowledgeSuggestions.refreshOpen();
  return result;
}

function refreshProjectKnowledge() {
  if (!me || document.hidden) return;
  knowledgeQueue?.refresh();
  knowledgeSuggestions.refreshOpen();
}

function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  Object.assign(node, attrs);
  node.append(...children.filter((c) => c != null));
  return node;
}

function status(message, error = false) {
  $("status").textContent = message;
  $("status").className = error ? "status error" : "status muted";
}

async function postJSON(path, body) {
  const res = await fetch(path, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(ownershipError(json.error ?? `HTTP ${res.status}`));
  return json;
}

// -- rendering ---------------------------------------------------------------------

function render() {
  knowledgeSuggestions.beginRender();
  const tasks = Object.entries(view.tasks).sort(([a], [b]) => a.localeCompare(b));
  $("tasks").replaceChildren(
    ...(tasks.length
      ? tasks.map(([id, t]) =>
          el(
            "div",
            { className: "card", id: `task-${id}`, tabIndex: -1 },
            el(
              "div",
              { className: "row" },
              el("strong", { textContent: t.title ?? id }),
              el("span", { className: "muted", textContent: t.state }),
            ),
            el("div", { className: "muted", textContent: describeTiming(t.timing) }),
            t.timing_delegation_id
              ? el("div", { className: "muted", textContent: "Last scheduled by a delegated agent" })
              : null,
            cancelledBecause(t) ? el("div", { className: "muted", textContent: cancelledBecause(t) }) : null,
            runOf(t, view) ? el("div", { className: "muted", textContent: runOf(t, view) }) : null,
            todoControls(id, t),
            stepControl(id, t),
            otherControls(id, t),
            knowledgeSuggestions.disclosure(scope, { task_id: id }),
          ),
        )
      : [el("p", { className: "muted", textContent: "None yet." })]),
  );

  const pending = pendingSuggestions(view);
  $("pending").replaceChildren(
    ...(pending.length
      ? pending.map((s) => suggestionCard(s))
      : [el("p", { className: "muted", textContent: "None." })]),
  );

  renderWorkflows();
  renderReviews();
  renderAdmin();
  renderDelegations();
  renderHistory();
  renderDevices();
  knowledgeSuggestions.endRender();
  knowledgeQueue?.render();

  // The Operations read view opens this existing signed action surface.
  // The query selects a card, never an action, key, or authorization grant.
  const requested = params.get("focus");
  if (!focusedTask && requested && Object.hasOwn(view.tasks, requested)) {
    const target = document.getElementById(`task-${requested}`);
    if (target) {
      projectTiles.reveal(target);
      focusedTask = true;
      target.scrollIntoView({ block: "center" });
      target.focus({ preventScroll: true });
    }
  }
}

// The task's next lifecycle step as a button, or what it is waiting for.
function stepControl(id, t) {
  const step = nextStep(id, view, me, keyId);
  if (!step) return null;
  if (step.evidence) {
    const submit = el("button", { textContent: step.label, disabled: !pair || !enrolled || deciding });
    submit.onclick = () => openEvidence(id, t, step.evidence);
    return el(
      "div",
      {},
      step.refused
        ? el("div", { className: "muted", textContent: `Refused by ${step.refused.principal_id}: “${step.refused.reason}”` })
        : null,
      el("div", { className: "actions" }, submit),
    );
  }
  if (step.waiting) {
    const waiting = el("span", { className: "muted", textContent: `Waiting for ${step.waiting}.` });
    if (!step.upload) return el("div", {}, waiting);
    const upload = el("button", { textContent: "Upload…", disabled: !pair || !enrolled || deciding });
    upload.onclick = () => chooseArtifact(step.upload);
    return el("div", { className: "actions" }, waiting, upload);
  }

  const { action, label, ...cites } = step;
  const button = el("button", { textContent: label, disabled: !pair || !enrolled || deciding });
  button.onclick = () =>
    signAndSubmit(
      () => postJSON(`${projectPath}/commands`, { action, task_id: id, ...cites, key_id: keyId }),
      { type: stepTypes[action], payload: { task_id: id, expected_version: t.version, ...cites } },
    );
  return el("div", { className: "actions" }, button);
}

// Cancel or send back, each with a reason, signed like any step.
function otherControls(id, t) {
  const steps = otherSteps(id, view);
  const governed = governing && !["completed", "cancelled"].includes(t.state) ? governanceCancel(id, t) : null;
  if (!steps.length && !governed) return null;
  return el(
    "div",
    { className: "actions" },
    governed,
    ...steps.map(({ action, label, question }) => {
      const button = el("button", { textContent: label, disabled: !pair || !enrolled || deciding });
      button.onclick = () => {
        const reason = prompt(question, prefilled(assistantPrefill, id, action));
        if (!reason?.trim()) return;
        signAndSubmit(
          () => postJSON(`${projectPath}/commands`, { action, task_id: id, reason, key_id: keyId }),
          { type: stepTypes[action], payload: { task_id: id, expected_version: t.version, reason } },
        );
      };
      return button;
    }),
  );
}

// -- todos (docs/architecture/2026-10-20-sprucegoose-salvage.md) ---------------------

// A task's todos, each with Done and Drop… where the ledger would admit them,
// and Add todo… while the task is not finished. Signed like any step.
function todoControls(id, t) {
  const rows = todoRows(t);
  const live = !["completed", "cancelled"].includes(t.state);
  if (!rows.length && !live) return null;
  const disabled = !pair || !enrolled || deciding;
  // `seen` is what the person saw and must sign: for a todo already there,
  // the version shown, so a revision since is refused rather than signed.
  const sign = (action, fields, seen = {}) =>
    signAndSubmit(
      () => postJSON(`${projectPath}/commands`, { action, task_id: id, ...fields, key_id: keyId }),
      { type: stepTypes[action], payload: { task_id: id, ...fields, ...seen } },
    );

  const items = rows.map((r) => {
    const done = el("button", { textContent: "Done", disabled });
    const seen = { expected_todo_version: r.version };
    done.onclick = () => sign("complete_todo", { todo_id: r.id }, seen);
    const drop = el("button", { textContent: "Drop…", disabled });
    drop.onclick = () => {
      const reason = prompt(`Why drop “${r.title}”? The reason is recorded on the ledger.`);
      if (reason?.trim()) sign("drop_todo", { todo_id: r.id, reason }, seen);
    };
    const label = r.state === "open" ? r.title : `${r.title} (${r.state}${r.reason ? `: ${r.reason}` : ""})`;
    return el(
      "li",
      {},
      el("span", { className: r.state === "open" ? "" : "muted", textContent: label }),
      r.complete ? done : null,
      r.drop ? drop : null,
    );
  });

  const add = live ? el("button", { textContent: "Add todo…", disabled }) : null;
  if (add)
    add.onclick = () => {
      const title = prompt("The todo:", prefilled(assistantPrefill, id, "add_todo"))?.trim();
      if (!title) return;
      const nameable = rows.filter((r) => r.state !== "dropped").map((r) => r.id);
      const after = nameable.length ? prompt(`After which todos? IDs separated by commas, from: ${nameable.join(", ")}`, "") : "";
      if (after === null) return;
      const depends_on = after.split(",").map((s) => s.trim()).filter(Boolean);
      sign("add_todo", { todo_id: newTodoId(title, rows), title, depends_on });
    };

  return el(
    "div",
    {},
    rows.length ? el("ul", { className: "todos" }, ...items) : null,
    add ? el("div", { className: "actions" }, add) : null,
  );
}

// -- workflows (docs/architecture/2026-10-20-workflow-view.md) ----------------------

// Each workflow the project's blueprints define, its steps in order, and a
// run: one task per step, named after the run, signed like any step.
function renderWorkflows() {
  const all = workflows(view);
  $("workflow-section").hidden = all.length === 0;
  $("workflows").replaceChildren(
    ...all.map((w) => {
      const run = el("button", { textContent: "Run…", disabled: !pair || !enrolled || deciding });
      run.onclick = () => runWorkflow(w);
      return el(
        "div",
        { className: "card" },
        el(
          "div",
          { className: "row" },
          el("strong", { textContent: w.name }),
          el("span", { className: "muted", textContent: w.roadmap_name }),
        ),
        el(
          "ol",
          {},
          ...w.definitions.map((d) =>
            el("li", {
              textContent: d.depends_on.length ? `${d.title} (after ${d.depends_on.join(", ")})` : d.title,
            }),
          ),
        ),
        el("div", {
          className: "muted",
          textContent: `From ${w.source.repository} at ${w.source.commit.slice(0, 12)}, ${w.source.path}`,
        }),
        el("div", { className: "actions" }, run),
        ...runs(view)
          .filter((r) => r.blueprint.roadmap_key === w.roadmap_key && r.blueprint.workflow_id === w.workflow_id)
          .map(runRow),
        knowledgeSuggestions.disclosure(scope, { roadmap_key: w.roadmap_key, workflow_id: w.workflow_id }),
      );
    }),
  );
}

// A run's progress, and for an administrator, its readiness to define.
function runRow(r) {
  const define =
    governing && r.pending.length
      ? el("button", { textContent: `Define readiness (${r.pending.length})…`, disabled: deciding })
      : null;
  if (define) define.onclick = () => openReadiness(r);
  return el(
    "div",
    { className: "row run" },
    el("span", { textContent: `Run ${r.name}: ${r.done} of ${r.tasks.length} completed` }),
    define,
  );
}

// -- run readiness (docs/architecture/2026-10-20-run-readiness.md) -----------------

// One digest field per input of each task waiting, and the run's SOP; the
// known digests (custody receipts in this project) are offered to pick from.
function openReadiness(r) {
  const known = [...new Set(Object.values(view.receipts).map((x) => x.digest))];
  $("digests").replaceChildren(...known.map((d) => el("option", { value: d })));
  // `list` is read-only as a property: it is set as an attribute.
  const field = (name, label) => {
    const input = el("input", { name, pattern: "[0-9a-f]{64}", required: true });
    input.setAttribute("list", "digests");
    return el("label", {}, label, input);
  };
  $("readiness-what").textContent = `Run ${r.name}: ${r.pending.map((t) => t.id).join(", ")}`;
  const version = el("input", { name: "sop_version", pattern: "(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)", placeholder: "MAJOR.MINOR.PATCH" });
  $("readiness-fields").replaceChildren(
    field("sop", "SOP digest"),
    el("label", {}, "SOP version (optional; once named, never lowered)", version),
    ...r.pending.flatMap((t) =>
      t.blueprint.artifact_requirements.map((name) => field(`${t.id}/${name}`, `${t.id}: input “${name}”`)),
    ),
  );
  // A later batch keeps the SOP the run already follows.
  if (r.sop) {
    Object.assign($("readiness-form").elements.sop, { value: r.sop, readOnly: true });
    Object.assign(version, { value: r.sopVersion ?? "", readOnly: true });
  }
  $("readiness").showModal();
  $("readiness").addEventListener(
    "close",
    () => {
      if ($("readiness").returnValue === "prepare") defineReadiness(r, new FormData($("readiness-form")));
    },
    { once: true },
  );
}

async function defineReadiness(r, form) {
  const inputs = {};
  for (const [key, value] of form.entries()) {
    if (key === "sop" || key === "sop_version") continue;
    const [task, name] = key.split("/");
    (inputs[task] ??= {})[name] = value.trim();
  }
  const sop = (form.get("sop") ?? "").trim();
  const sopVersion = (form.get("sop_version") ?? "").trim() || null;
  const { commands, error } = runReadiness(r, { tenant: tenantId, project: projectIdRaw, sop, sopVersion, inputs });
  if (error) return status(`Not defined: ${error}.`, true);

  const path = `${projectPath}/runs/${encodeURIComponent(r.run_event_id)}/readiness`;
  await signEach(
    () => governed("POST", path, { governance_key_id: keyId, sop_digest: sop, ...(sopVersion ? { sop_version: sopVersion } : {}), inputs }),
    (prepared) => prepared.commands,
    (cores) => device.isExpectedBatch(cores, { keyId, chapter: chapterId, commands }),
    (prepared, signatures) => postJSON(`${path}/${encodeURIComponent(prepared.id)}`, { signatures }),
  );
}

function runWorkflow(w) {
  const run = prompt(`Name this run of ${w.name}. Each step becomes a task named <run>-<step>.`);
  if (run === null) return;
  const { ids, error } = runTaskIds(w, run.trim(), view.tasks);
  if (error) return status(`Not run: ${error}.`, true);
  const fields = {
    revision_event_id: w.revision_event_id,
    roadmap_key: w.roadmap_key,
    workflow_id: w.workflow_id,
    task_ids: ids,
  };
  signAndSubmit(
    () => postJSON(`${projectPath}/commands`, { action: "instantiate", ...fields, key_id: keyId }),
    { type: "TaskWorkflowInstantiatedV1", payload: fields },
  );
}

// -- uploads (docs/architecture/2026-10-19-uploads.md) ------------------------------

const UPLOAD_LIMIT = 8 * 1024 * 1024;

// Choose a file; store it only if it is exactly the one named (its SHA-256,
// computed here); then record custody of it, signed like any command.
function chooseArtifact(expected) {
  const input = el("input", { type: "file" });
  input.onchange = () => input.files[0] && storeArtifact(input.files[0], { expected });
  input.click();
}

// Store a file and record custody of it: `{digest, receipt}`, or null with
// the reason in the status line. With `expected`, only that exact file;
// with `task`, as evidence for that task, and a receipt the project already
// holds for the same bytes is reused only after reading its verified bytes.
// A missing artifact is restored by an idempotent upload before receipt reuse.
const refused = (message) => {
  status(message, true);
  return null;
};

async function storeArtifact(file, { expected, task } = {}) {
  if (file.size > UPLOAD_LIMIT) return refused("That file is larger than 8 MiB, more than custody covers.");
  const bytes = new Uint8Array(await file.arrayBuffer());
  const digest = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)));
  if (expected && digest !== expected) return refused("That is not the file this task names; nothing was stored.");
  const held = task && receiptFor(view, digest);
  try {
    if (held) {
      status("Checking stored evidence…");
      const res = await fetch(`${projectPath}/receipts/${encodeURIComponent(held)}`, { cache: "no-store" });
      if (res.ok) {
        // Consume the response too: a failed transfer is not availability.
        await res.arrayBuffer();
        return { digest, receipt: held };
      }
      // Only absence is repaired; authorization and other failures remain
      // visible, and a corrupted historical artifact is never overwritten.
      if (res.status !== 404) throw new Error((await res.json().catch(() => ({}))).error ?? `HTTP ${res.status}`);
    }
    status("Storing…");
    const query = task ? `?evidence_for=${encodeURIComponent(task)}` : "";
    const res = await fetch(`${projectPath}/artifacts${query}`, {
      method: "POST",
      headers: { "content-type": "application/octet-stream", "x-content-sha256": digest },
      body: bytes,
    });
    if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error ?? `HTTP ${res.status}`);
  } catch (e) {
    return refused(`Not stored: ${e.message.replaceAll("_", " ")}.`);
  }

  if (held) return { digest, receipt: held };
  const recorded = await signAndSubmit(
    () => postJSON(`${projectPath}/commands`, { action: "record_custody", artifact_digest: digest, key_id: keyId }),
    { type: "ArtifactCustodyRecordedV1", payload: { artifact_digest: { __bytes__: digest } } },
  );
  return recorded && { digest, receipt: recorded.event_id };
}

// -- evidence and review (docs/architecture/2026-10-19-execution.md) ----------------

// One file per criterion of the Definition of Done. Each is stored and its
// custody signed, then the submission, citing exactly those receipts and
// digests.
function openEvidence(id, t, criteria) {
  $("evidence-what").textContent = `For “${t.title ?? id}”: one file for each criterion.`;
  $("evidence-error").textContent = "";
  const inputs = criteria.map((c) => el("input", { type: "file", required: true }));
  $("evidence-fields").replaceChildren(
    ...criteria.map((c, i) => el("label", {}, el("span", { textContent: c.description }), inputs[i])),
  );

  $("evidence-form").onsubmit = (event) => {
    if (event.submitter?.value !== "submit") return;
    const files = inputs.map((input) => input.files[0]);
    // Once this dialog has closed; signing runs next.
    setTimeout(() => submitEvidence(id, criteria, files));
  };
  $("evidence").showModal();
}

async function submitEvidence(id, criteria, files) {
  const custody_receipts = {};
  const evidence = {};
  for (const [i, c] of criteria.entries()) {
    const stored = await storeArtifact(files[i], { task: id });
    if (!stored) return;
    custody_receipts[c.id] = stored.receipt;
    evidence[c.id] = { __bytes__: stored.digest };
  }

  await signAndSubmit(
    () => postJSON(`${projectPath}/commands`, { action: "submit_evidence", task_id: id, custody_receipts, key_id: keyId }),
    { type: "TaskEvidenceSubmittedV2", payload: { task_id: id, custody_receipts, evidence } },
  );
}

// What each submission holds, fetched once per submission: null while
// loading, false if it could not be read.
const submitted = new Map();

async function loadEvidence(id, submissionId) {
  submitted.set(submissionId, null);
  const res = await fetch(`${projectPath}/tasks/${encodeURIComponent(id)}/evidence`).catch(() => null);
  const body = res?.ok ? await res.json() : null;
  // Only what is still the submission to review.
  submitted.set(submissionId, body?.submission_event_id === submissionId && body.evidence);
  render();
}

function renderReviews() {
  $("review-section").hidden = !reviewing;
  if (!reviewing) return;
  const due = toReview(view, me);
  $("reviews").replaceChildren(
    ...(due.length
      ? due.map(({ id, title, criteria, submission }) => {
          if (!submitted.has(submission.event_id)) loadEvidence(id, submission.event_id);
          const files = submitted.get(submission.event_id);
          const verdict = (decision, verb) => {
            const button = el("button", { textContent: verb, className: decision === "accept" ? "primary" : "", disabled: !pair || deciding || !files });
            button.onclick = () => {
              const reason = prompt(`Why ${decision === "accept" ? "accept" : "refuse"}? The reason is recorded on the ledger.`);
              if (reason) review(id, submission.event_id, decision, reason);
            };
            return button;
          };
          return el(
            "div",
            { className: "card" },
            el("div", {}, el("strong", { textContent: title })),
            el("div", { className: "muted", textContent: `Submitted by ${submission.principal_id}` }),
            ...criteria.map((c) => {
              const receipt = files?.[c.id]?.custody_receipt_id;
              return el(
                "div",
                { className: "row" },
                el("span", { textContent: c.description }),
                receipt
                  ? el("a", { href: `${projectPath}/receipts/${encodeURIComponent(receipt)}`, download: "", textContent: "Download" })
                  : el("span", { className: "muted", textContent: files === null ? "Loading…" : "Not available" }),
              );
            }),
            el("div", { className: "actions" }, verdict("accept", "Accept"), verdict("refuse", "Refuse")),
          );
        })
      : [el("p", { className: "muted", textContent: "None." })]),
  );
}

// Signed with this device's key under its reviewer grant, for exactly the
// submission shown.
const review = (id, submissionId, decision, reason) =>
  signAndSubmit(
    () => postJSON(`${projectPath}/commands`, { action: "review", task_id: id, decision, reason, key_id: keyId }),
    { type: "TaskDoDReviewedV1", payload: { task_id: id, submission_event_id: submissionId, decision, reason } },
  );

function renderDelegations() {
  const mine = Object.entries(view.delegations).filter(([, d]) => d.delegator_principal_id === me && d.active);
  $("delegations").replaceChildren(
    ...(mine.length
      ? mine.map(([id, d]) => {
          const revoke = el("button", { textContent: "Revoke", disabled: !pair || !enrolled || deciding });
          revoke.onclick = () =>
            confirm(`Revoke ${d.principal_id}'s delegation? It can no longer change your tasks.`) &&
            signAndSubmit(
              () => postJSON(`${projectPath}/commands`, { action: "revoke_delegation", delegation_event_id: id, key_id: keyId }),
              { type: "TaskDelegationRevokedV1", payload: { delegation_event_id: id } },
            );
          return el(
            "div",
            { className: "card row" },
            el("span", {}, el("strong", { textContent: d.principal_id }), ` may ${d.kinds.join(" and ")} · used ${d.used} of ${d.budget}`),
            revoke,
          );
        })
      : [el("p", { className: "muted", textContent: "None." })]),
  );
}

function renderHistory() {
  const decided = decidedSuggestions(view).slice(0, 20);
  $("history").replaceChildren(
    ...(decided.length
      ? decided.map((s) =>
          el(
            "div",
            { className: "card" },
            el("div", {}, el("strong", { textContent: s.status }), ` · ${s.kind === "create" ? `create “${s.change.title}”` : `reschedule ${view.tasks[s.task_id]?.title ?? s.task_id}`}`),
            el("div", { className: "muted", textContent: `Suggested by ${s.principal_id}${s.reason ? ` · “${s.reason}”` : ""}` }),
          ),
        )
      : [el("p", { className: "muted", textContent: "None yet." })]),
  );
}

function suggestionCard(s) {
  const task = view.tasks[s.task_id];
  const what =
    s.kind === "create"
      ? `Create “${s.change.title}”: ${describeTiming(s.change.timing)}`
      : `Reschedule “${task?.title ?? s.task_id}”: ${describeTiming(s.change.timing)}`;
  const stale = s.kind === "timing" && task && s.base_timing_version != null && s.base_timing_version !== task.timing_version;

  const disabled = !pair || !enrolled || deciding;
  const accept = el("button", { className: "primary", textContent: "Accept", disabled });
  const edit = el("button", { textContent: "Edit…", disabled });
  const decline = el("button", { textContent: "Decline", disabled });
  accept.onclick = () => decide(s, { decision: "accept" });
  edit.onclick = () => amend(s);
  decline.onclick = () => {
    const reason = prompt("Why decline? The reason is recorded on the ledger.");
    if (reason != null) decide(s, { decision: "decline", reason });
  };

  return el(
    "div",
    { className: "card" },
    el("div", {}, el("strong", { textContent: what })),
    el("div", { className: "muted", textContent: `Suggested by ${s.principal_id}${stale ? " · the task has changed since" : ""}` }),
    s.rationale ? el("div", { textContent: s.rationale }) : null,
    el("div", { className: "actions" }, accept, edit, decline),
  );
}

// -- deciding ------------------------------------------------------------------------

const stepTypes = {
  propose: "TaskProposedV1",
  acknowledge_sop: "TaskSOPAcknowledgedV1",
  queue: "TaskQueuedV1",
  ready: "TaskReadyV1",
  start: "TaskStartedV1",
  complete: "TaskCompletedV1",
  cancel: "TaskCancelledV1",
  reopen: "TaskReopenedV1",
  add_todo: "TaskTodoAddedV1",
  complete_todo: "TaskTodoCompletedV1",
  drop_todo: "TaskTodoDroppedV1",
};

const expectedType = (s, decision) =>
  decision === "decline" ? "TaskSuggestionDeclinedV1" : s.kind === "create" ? "TaskCreatedV1" : "TaskTimingRevisedV1";

const show = (value) =>
  JSON.stringify(value, (_k, v) => (typeof v === "bigint" ? v.toString() : v), 2);

// One command at a time: decode what the server prepared, refuse unless it
// is exactly `expected`, sign it with this device's key and submit it (to
// `submitPath`, by default the held command's path). The person's click is
// their consent: an operator or reviewer act is signed without a dialog,
// because the ledger still admits it only under their grant. What the
// governance key signs (`exact`) grants or ends access, so it is shown first.
const commandPath = (prepared) => `/api/v1/commands/${encodeURIComponent(prepared.id)}`;

const signAndSubmit = (prepare, expected, { submitPath = commandPath, confirm = expected.exact === true } = {}) =>
  signEach(
    prepare,
    (prepared) => [prepared],
    ([core]) => device.isExpectedCommand(core, { keyId, ...expected }),
    (prepared, [signature]) => postJSON(submitPath(prepared), { signature }),
    { confirm },
  );

// Any held commands, a batch included (docs/architecture/2026-10-19-chapter-offboarding.md):
// decode each, refuse unless `isExpected` holds of them all, show them all in
// one confirmation when `confirm` (every batch is governance's), sign each,
// and submit the signatures together. `#status` keeps what was signed last.
async function signEach(prepare, commandsOf, isExpected, submit, { confirm = true } = {}) {
  if (deciding) return null;
  deciding = true;
  render();

  try {
    status("Preparing…");
    const prepared = await prepare();
    const bytes = commandsOf(prepared).map((c) => base64url.decode(c.signing_bytes));
    const cores = bytes.map(decode);

    if (!isExpected(cores)) {
      throw new Error("the server prepared a different command; nothing was signed");
    }

    const commands = cores.map((core) => ({ type: core.type, payload: core.payload }));
    const shown = show(commands.length === 1 ? commands[0] : commands);
    if (confirm) {
      $("confirm-body").textContent = shown;
      $("confirm").showModal();
      const choice = await new Promise((resolve) =>
        $("confirm").addEventListener("close", () => resolve($("confirm").returnValue), { once: true }),
      );
      if (choice !== "sign") return status("Cancelled; nothing was signed.");
    }

    const signatures = [];
    for (const b of bytes) signatures.push(base64url.encode(await device.sign(pair, b)));
    const result = await submit(prepared, signatures);
    const seq = result.global_seq ?? result.events.at(-1).global_seq;
    status(`Recorded on the ledger at #${seq}.`);
    Object.assign($("status").dataset, { seq, signed: shown });
    return result;
  } catch (e) {
    status(`Not recorded: ${e.message.replaceAll("_", " ")}.`, true);
    return null;
  } finally {
    deciding = false;
    render();
  }
}

// An amended command must carry exactly the edits entered, as well as cite
// the suggestion.
const decide = (s, decision) =>
  signAndSubmit(
    () => postJSON(`${projectPath}/commands`, { ...decision, suggestion_event_id: s.id, key_id: keyId }),
    { type: expectedType(s, decision.decision), payload: { suggestion_event_id: s.id, ...decision.edits } },
  );

// -- editing before accepting ----------------------------------------------------------

const browserTz = () => {
  const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
  return /^[A-Za-z_]+(\/[A-Za-z0-9_+-]+){0,2}$/.test(tz ?? "") ? tz : "UTC";
};

const amendFields = ["kind", "start", "end", "first", "last", "due"];

function showKind() {
  const kind = $("amend-kind").value;
  $("amend-timed").hidden = kind !== "timed";
  $("amend-all-day").hidden = kind !== "all_day";
}

// Fill the form from the suggestion; on "Accept as edited", the edits go
// through the same decode, check and confirm as any decision.
function amend(s) {
  const create = s.kind === "create";
  const form = timingForm(s.change.timing);
  $("amend-what").textContent = create
    ? `Suggested by ${s.principal_id}: create “${s.change.title}”.`
    : `Suggested by ${s.principal_id}: reschedule “${view.tasks[s.task_id]?.title ?? s.task_id}”.`;
  $("amend-create").hidden = !create;
  $("amend-title").value = s.change.title ?? "";
  $("amend-description").value = s.change.description ?? "";
  for (const k of amendFields) $(`amend-${k}`).value = form[k];
  $("amend-error").textContent = "";
  showKind();

  $("amend-form").onsubmit = (event) => {
    if (event.submitter?.value !== "review") return;
    const entered = Object.fromEntries(amendFields.map((k) => [k, $(`amend-${k}`).value]));
    const { timing, error } = formTiming({ ...entered, tz: form.tz }, s.change.timing, browserTz());
    const title = $("amend-title").value.trim();
    if (error || (create && !title)) {
      event.preventDefault();
      $("amend-error").textContent = error ?? "A task needs a title.";
      return;
    }
    const description = $("amend-description").value;
    const edits = create
      ? { title, timing, ...(description || s.change.description != null ? { description } : {}) }
      : { timing };
    // Once this dialog has closed; the confirmation opens next.
    setTimeout(() => decide(s, { decision: "amend", edits }));
  };

  $("amend").showModal();
}

// -- administration (docs/architecture/2026-10-19-administration.md) ---------------
//
// Only in a browser whose key is a governance key of this chapter, declared
// for the signed-in person. Each act goes through the endpoints any holder of
// a governance key uses, and each command is signed only if it is exactly the
// one shown: these grant and end access.

const [chapterId, tenantId, projectIdRaw] = scope;

// A request signed by this browser's governance key (`Governance.Read`).
async function governed(method, path, body) {
  const authorization = await device.governanceAuthorization(pair, keyId, method, path);
  const headers = body ? { authorization, "content-type": "application/json" } : { authorization };
  const res = await fetch(path, { method, headers, body: body && JSON.stringify(body) });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(ownershipError(json.error ?? `HTTP ${res.status}`));
  return json;
}

const governanceSigned = (type, payload) => ({ type, payload, chapter: chapterId, exact: true });

// Cancel any task short of completed, work under way included.
function governanceCancel(id, t) {
  const button = el("button", { textContent: "Cancel as administrator…", disabled: !pair || deciding });
  button.onclick = () => {
    const reason = prompt("Why cancel this task as an administrator? The reason is recorded on the ledger, and cancelling is final.");
    if (!reason?.trim()) return;
    const path = `${projectPath}/tasks/${encodeURIComponent(id)}/cancellation`;
    signAndSubmit(
      () => governed("POST", path, { governance_key_id: keyId, reason }),
      governanceSigned("TaskCancelledByGovernanceV1", {
        tenant_id: tenantId,
        project_id: projectIdRaw,
        task_id: id,
        expected_version: t.version,
        reason,
      }),
      { submitPath: (prepared) => `${path}/${encodeURIComponent(prepared.id)}` },
    );
  };
  return button;
}

function renderAdmin() {
  $("admin-section").hidden = !governing;
  renderProjects();
  renderAdministrators();
}

const describeRequest = (d) =>
  `${d.principal_id} (signed in as ${d.identity?.subject ?? "?"} at ${d.identity?.issuer ?? "?"}) asks for ` +
  `${d.role === "governance" ? "administrator" : d.role} access` +
  `${d.role === "governance" ? ` to chapter ${d.chapter_id}` : ` to ${d.project_id}`} for “${d.label}”, key ${d.key_id}.`;

async function lookUpRequest(event) {
  event.preventDefault();
  const code = $("approve-code").value.trim().toUpperCase();
  const res = await fetch(`/api/v1/enrolments/${encodeURIComponent(code)}`);
  if (!res.ok) return $("approve-details").replaceChildren(el("p", { className: "status error", textContent: "No such request, or it has expired." }));
  const details = await res.json();
  const approve = el("button", { className: "primary", textContent: "Approve…", disabled: deciding });
  approve.onclick = async () => {
    const { type, payload } = grantFor(details);
    const path = `/api/v1/enrolments/${encodeURIComponent(code)}/approval`;
    const result = await signAndSubmit(
      () => postJSON(path, { governance_key_id: keyId }),
      { ...governanceSigned(type, payload), chapter: details.chapter_id },
      { submitPath: (prepared) => `${path}/${encodeURIComponent(prepared.id)}` },
    );
    if (!result) return;
    $("approve-details").replaceChildren(el("p", { className: "muted", textContent: `Approved: ${describeRequest(details)}` }));
  };
  $("approve-details").replaceChildren(el("p", { textContent: describeRequest(details) }), el("div", { className: "actions" }, approve));
}

// The person shown, if any: the chapter's frames show them afresh.
let shownPerson = null;
let personRead = 0;
const successorChoices = new Map();

function lookUpPerson(event) {
  event.preventDefault();
  return showPerson($("person-id").value.trim());
}

async function showPerson(id) {
  if (shownPerson !== id) successorChoices.clear();
  shownPerson = id;
  const read = ++personRead;
  let found;
  try {
    found = await governed("GET", `/api/v1/principals/${encodeURIComponent(id)}`);
  } catch (e) {
    return $("person-details").replaceChildren(el("p", { className: "status error", textContent: e.message.replaceAll("_", " ") }));
  }
  if (read !== personRead || found.principal_id !== id) return;
  const projects = projectsHeld(found, scope);
  const keys = found.keys.filter((k) => k.chapter_id === chapterId);
  if (!projects.length && !keys.length)
    return $("person-details").replaceChildren(el("p", { className: "muted", textContent: `${id} holds nothing in this chapter.` }));
  $("person-details").replaceChildren(...projects.map((p) => personInProject(id, p)), personInChapter(found, keys));
}

// Everything `found` holds in this chapter, at once: every project, and their
// administrator keys (docs/architecture/2026-10-19-chapter-offboarding.md).
function personInChapter(found, keys) {
  const id = found.principal_id;
  const owned = found.projects.filter(
    (p) => p.chapter_id === chapterId && (p.accountable_owner === id || p.successor_required),
  );
  const selectors = owned.map((p) => {
    const candidates = (p.owner_candidates ?? []).filter((c) => c.eligible && c.principal_id !== id);
    const input = el("select", { required: true });
    input.append(el("option", { value: "", textContent: "Choose an eligible human…" }),
      ...candidates.map((c) => el("option", { value: c.principal_id, textContent: c.principal_id })));
    input.setAttribute("aria-label", `Successor for ${p.tenant_id} / ${p.project_id}`);
    const choiceKey = JSON.stringify([id, chapterId, p.tenant_id, p.project_id]);
    const selected = successorChoices.get(choiceKey);
    if (candidates.some((c) => c.principal_id === selected)) input.value = selected;
    else successorChoices.delete(choiceKey);
    input.onchange = () => successorChoices.set(choiceKey, input.value);
    return {
      project: p,
      input,
      row: el(
        "label",
        { className: "row" },
        `Successor for ${p.tenant_id} / ${p.project_id}: `,
        input,
        candidates.length ? null : el("span", { className: "muted", textContent: "No eligible successor. Enrol an operator and declare them human before offboarding." }),
      ),
    };
  });

  const offboard = el("button", { textContent: "Offboard from this chapter…", disabled: deciding });
  offboard.onclick = async () => {
    const successors = selectors.map(({ project: p, input }) => ({
      tenant_id: p.tenant_id,
      project_id: p.project_id,
      principal_id: input.value.trim(),
    }));

    let expected;
    try {
      expected = chapterOffboarding(found, chapterId, successors, keyId);
    } catch (error) {
      return status(error.message, true);
    }

    if (!confirm(`Offboard ${id} from every chapter project and transfer ${owned.length} owned project(s) atomically?`))
      return;

    const path = `/api/v1/principals/${encodeURIComponent(id)}/chapter_offboarding`;
    const done = await signEach(
      () => governed("POST", path, { governance_key_id: keyId, chapter_id: chapterId, successors }),
      (prepared) => prepared.commands,
      (cores) => device.isExpectedBatch(cores, { keyId, chapter: chapterId, commands: expected }),
      (prepared, signatures) => postJSON(`${path}/${encodeURIComponent(prepared.id)}`, { signatures }),
    );
    if (done) await showPerson(id);
  };

  return el(
    "div",
    { className: "held" },
    el("h4", { textContent: "This chapter" }),
    el("p", {
      textContent: keys.length
        ? `${id} administers it with ${keys.map((k) => k.key_id).join(", ")}.`
        : `${id} does not administer it.`,
    }),
    ...(owned.length
      ? [el("p", { className: "muted", textContent: "A replacement human with an active operator grant is required for every owned project. No owner is removed without a successor." })]
      : []),
    ...selectors.map((s) => s.row),
    el("div", { className: "actions" }, offboard),
  );
}

// What `id` holds in project `p` of this chapter: revoke a device, or offboard.
function personInProject(id, p) {
  const where = { tenant_id: p.tenant_id, project_id: p.project_id };
  const name = `${p.tenant_id} / ${p.project_id}`;

  const rows = revocable(p.held).map((h) => {
    const lastOwnerGrant = p.accountable_owner === id && h.kind === "operator" && p.held.filter((x) => x.kind === "operator").length === 1;
    const revoke = el("button", { textContent: "Revoke", disabled: deciding || lastOwnerGrant });
    revoke.onclick = async () => {
      if (!confirm(`Revoke ${id}'s ${h.kind} device “${h.label ?? h.key_id}” in ${name}?`)) return;
      const path = `/api/v1/grants/${encodeURIComponent(h.event_id)}/revocation`;
      const done = await signAndSubmit(
        () => postJSON(path, { governance_key_id: keyId }),
        governanceSigned(revocationType(h.kind), { ...where, authorization_event_id: h.event_id }),
        { submitPath: (prepared) => `${path}/${encodeURIComponent(prepared.id)}` },
      );
      if (done) await showPerson(id);
    };
    return el("div", { className: "row" }, el("span", { textContent: `${h.kind}: ${h.label ?? "unlabelled"} (key ${h.key_id})` }), revoke);
  });

  const owner = p.accountable_owner === id;
  const offboard = el("button", { textContent: `Offboard from ${name}`, disabled: deciding || owner });
  offboard.onclick = async () => {
    if (!confirm(`End everything ${id} holds in ${name}: devices, suggester and reviewer grants, delegations?`)) return;
    const path = `/api/v1/principals/${encodeURIComponent(id)}/offboarding`;
    const done = await signAndSubmit(
      () => governed("POST", path, { governance_key_id: keyId, chapter_id: chapterId, ...where }),
      governanceSigned("TaskPrincipalOffboardedV1", { ...where, principal_id: id }),
      { submitPath: (prepared) => `${path}/${encodeURIComponent(prepared.id)}` },
    );
    if (done) await showPerson(id);
  };

  return el(
    "div",
    { className: "held" },
    el("h4", { textContent: `${name}${p.here ? " (this page)" : ""}` }),
    el("p", { textContent: `${id} holds ${p.held.map((h) => h.kind).join(", ")}.` }),
    ...rows,
    owner ? el("p", { className: "muted", textContent: "This person owns this project. Use chapter succession below to transfer every affected project in one batch." }) : null,
    el("div", { className: "actions" }, offboard),
  );
}

// Ownerless legacy projects have no work permission until governance backfills
// them. This view reads only through a signed chapter governance request.
async function refreshOwnerless() {
  if (!governing || !pair) return;
  const results = $("ownerless-projects");
  results.replaceChildren(el("p", { className: "muted", textContent: "Loading ownerless projects…" }));

  try {
    const projects = await governed("GET", `/api/v1/chapters/${chapter}/ownerless_projects`);
    results.replaceChildren(
      ...(projects.length
        ? projects.map(ownerlessProject)
        : [el("p", { className: "muted", textContent: "Every existing project has an owner." })]),
    );
  } catch (error) {
    results.replaceChildren(el("p", { className: "status error", textContent: error.message }));
  }
}

function ownerlessProject(p) {
  const scope = [chapterId, p.tenant_id, p.project_id];
  const principal = el("input", { maxLength: 128, placeholder: "Accountable human principal", required: true });
  const operatorKey = el("input", { maxLength: 128, placeholder: "Operator key ID (if needed)" });
  const operatorPub = el("input", { placeholder: "Operator public key, base64url (if needed)" });
  const button = el("button", { textContent: "Assign owner…", disabled: deciding });

  button.onclick = async () => {
    const owner = principal.value.trim();
    if (!owner) return status("Choose an accountable human principal.", true);

    let operatorDevice = null;
    let deviceParams = {};
    const id = operatorKey.value.trim();
    const pub = operatorPub.value.trim();
    if (id || pub) {
      try {
        const raw = base64url.decode(pub);
        if (!id || raw.length !== 32 || device.keyId(raw) !== id)
          throw new Error("Operator key ID and 32-byte public key must match");
        operatorDevice = { key_id: id, pubkey_hex: hex(raw) };
        deviceParams = { operator_device: { key_id: id, pubkey: pub } };
      } catch {
        return status("Invalid operator key ID or public key. Enrol the device first or supply both values.", true);
      }
    }

    if (!confirm(`Assign ${owner} as the accountable human owner of ${p.tenant_id} / ${p.project_id}?`))
      return;

    const path =
      `/api/v1/chapters/${chapter}/tenants/${encodeURIComponent(p.tenant_id)}` +
      `/projects/${encodeURIComponent(p.project_id)}/ownership/backfill/${encodeURIComponent(owner)}`;
    const done = await signEach(
      () => governed("POST", path, { governance_key_id: keyId, ...deviceParams }),
      (prepared) => prepared.commands,
      (cores) => {
        try {
          const commands = ownerBackfillCommands(
            { tenant: scope[1], project: scope[2], principal: owner, operatorDevice },
            cores.map((c) => c.type),
          );
          return device.isExpectedBatch(cores, { keyId, chapter: chapterId, commands });
        } catch {
          return false;
        }
      },
      (prepared, signatures) => postJSON(`${path}/${encodeURIComponent(prepared.id)}`, { signatures }),
    );
    if (done) await refreshOwnerless();
  };

  return el(
    "div",
    { className: "held" },
    el("h4", { textContent: `${p.tenant_id} / ${p.project_id}` }),
    el("p", { className: "muted", textContent: "A declared human with an active operator grant can be assigned directly. Otherwise, provide that person's existing device key and public key." }),
    el("label", {}, "Owner ", principal),
    el("div", { className: "actions" }, el("label", {}, "Operator key (optional) ", operatorKey)),
    el("div", { className: "actions" }, el("label", {}, "Public key (optional) ", operatorPub)),
    el("div", { className: "actions" }, button),
  );
}

// The chapter's projects, each with its tasks and people, and a link to open it.
function renderProjects() {
  $("projects").replaceChildren(
    ...chapterProjects(chapterView).map((p) => {
      const here = p.tenant_id === tenantId && p.project_id === projectIdRaw;
      const people = p.people.length === 1 ? "1 person" : `${p.people.length} people`;
      return el(
        "div",
        { className: "row" },
        el("span", {}, el("strong", { textContent: `${p.tenant_id} / ${p.project_id}` }), ` ${taskSummary(p.tasks)}; ${people}`,
          el("p", { textContent: p.accountable_owner
            ? `Accountable owner: ${p.accountable_owner} · ${p.owner_kind ?? "undeclared"} · ${p.owner_eligible ? "eligible" : "ineligible"}`
            : "No accountable owner — governed backfill required before new work." }),
          el("p", { className: "muted", textContent: `Available successors: ${(p.owner_candidates ?? []).filter((c) => c.eligible && c.principal_id !== p.accountable_owner).map((c) => c.principal_id).join(", ") || "none"}` }),
          ...(p.owner_candidates ?? []).filter((c) => !c.eligible).map((c) => el("p", { className: "muted", textContent: `${c.principal_id}: ${c.kind ?? "undeclared"} — ${ownershipError(c.reason)}` }))),
        here
          ? el("span", { className: "muted", textContent: "this page" })
          : el("a", { href: `/app${projectSearch(location.search, p.tenant_id, p.project_id)}`, textContent: "Open" }),
      );
    }),
  );
}

function renderAdministrators() {
  $("administrators").replaceChildren(
    ...chapterAdministrators(chapterView).map((k) => {
      const self = k.key_id === keyId;
      const revoke = el("button", { textContent: "Revoke", disabled: deciding });
      revoke.onclick = () => {
        const reason = prompt(`Why revoke ${self ? "this browser's" : `${k.principal_id ?? "unnamed"}'s`} administrator key? Recorded on the ledger.`);
        if (!reason?.trim()) return;
        const path = `/api/v1/chapters/${chapter}/administrators/${encodeURIComponent(k.key_id)}/revocation`;
        signAndSubmit(
          () => governed("POST", path, { governance_key_id: keyId, reason }),
          governanceSigned("RoleKeyRevoked", { role: "governance", key_id: k.key_id, reason }),
          { submitPath: (prepared) => `${path}/${encodeURIComponent(prepared.id)}` },
        );
      };
      return el(
        "div",
        { className: "row" },
        el("span", {}, el("strong", { textContent: k.principal_id ?? "Unnamed key" }), self ? " (this browser)" : null),
        el("span", {}, el("code", { textContent: k.key_id }), " ", revoke),
      );
    }),
  );
}

// The chapter's feed, while this browser administers it: its projects and
// administrators as they change, and the person shown, read afresh.
let chapterView = emptyView(chapterKinds);
let chapterFeed = null;

function followChapter(on) {
  if (on === Boolean(chapterFeed)) return;
  chapterFeed?.close();
  chapterFeed = null;
  chapterView = emptyView(chapterKinds);
  renderAdmin();
  if (!on) return;

  const feed = (chapterFeed = new EventSource(`/api/v1/chapters/${chapter}/feed`));
  feed.addEventListener("changes", (event) => {
    chapterView = applyFrame(chapterView, JSON.parse(event.data));
    renderAdmin();
    // Reconcile changed holdings while retaining choices that remain eligible.
    // Never replace the intent behind an open signing confirmation.
    if (shownPerson && !deciding) showPerson(shownPerson);

  });
  // The key was revoked: the server says so before closing. Ask at once
  // where this browser stands.
  feed.addEventListener("revoked", () => {
    feed.close();
    if (chapterFeed === feed) chapterFeed = null;
    enrolment();
  });
  // Refused (a restart, or a revocation missed): ask again in a moment.
  feed.onerror = () => {
    if (feed.readyState !== EventSource.CLOSED || chapterFeed !== feed) return;
    chapterFeed = null;
    setTimeout(enrolment, 2000);
  };
}

// -- devices ---------------------------------------------------------------------

// This person's devices, as the project's feed carries them.
function renderDevices() {
  $("devices").replaceChildren(
    ...ownDevices(view).map((d) => {
      const self = d.key_id === keyId;
      const command = ownRevocation({ enrolled, reviewing, governing }, d);
      const button = el("button", { textContent: self ? "Revoke this device" : "Revoke", disabled: !command || deciding });
      button.onclick = () => revokeDevice(d, self, command);

      return el(
        "div",
        { className: "row" },
        el(
          "span",
          {},
          el("strong", { textContent: d.label ?? (d.kind === "administrator" ? "Administrator browser" : "Unnamed device") }),
          ` · ${deviceKind[d.kind]}`,
          self ? " (this device)" : null,
        ),
        el("span", {}, el("code", { textContent: d.key_id }), " ", button),
      );
    }),
  );
}

async function revokeDevice(d, self, command) {
  const question = self
    ? "Revoke this device? It will no longer be able to decide for you."
    : `Revoke “${d.label ?? d.key_id}”? Do this if it is lost or you no longer use it.`;
  if (!confirm(question)) return;

  await signAndSubmit(
    () => postJSON(`${projectPath}/devices/${encodeURIComponent(d.id)}/revocation`, { key_id: keyId }),
    command,
  );
}

// -- enrolment ---------------------------------------------------------------------

const devicePath = () => `${projectPath}/devices/${encodeURIComponent(keyId)}`;

// Ask the server where this device stands in each role: on load, after a
// request, and whenever the feed says this person's devices changed (granted
// or revoked here, in another browser, or by `mix coop.revoke`). Only while
// there is no feed to say so (nothing granted yet) is it asked again, every
// ten seconds while a request waits for an administrator, every thirty
// otherwise.
let enrolmentTimer = null;
let live = false;

const roleStatus = (role) =>
  fetch(devicePath() + (role === "operator" ? "" : `?role=${role}`))
    .then((res) => (res.ok ? res.json() : null))
    .catch(() => null);

async function enrolment() {
  clearTimeout(enrolmentTimer);
  const [operator, reviewer, governance] = await Promise.all(["operator", "reviewer", "governance"].map(roleStatus));
  const next = (ms) => live || (enrolmentTimer = setTimeout(enrolment, ms));
  if (!operator || !reviewer || !governance) return next(30_000);
  const { status: state, code } = operator;
  next([state, reviewer.status, governance.status].includes("pending") ? 10_000 : 30_000);
  const wasGoverning = governing;
  enrolled = state === "enrolled";
  reviewing = reviewer.status === "enrolled";
  governing = governance.status === "enrolled";

  // Offer only the roles this device has not asked for.
  const open = { operator: state === "none", reviewer: reviewer.status === "none", governance: governance.status === "none" };
  for (const option of $("enrol-role").options) option.disabled = !open[option.value];
  if (!open[$("enrol-role").value]) $("enrol-role").value = Object.keys(open).find((r) => open[r]) ?? "operator";
  $("enrol-form").hidden = !Object.values(open).some(Boolean);
  followChapter(governing);

  const roleLine = (s, enrolledText, as) =>
    s.status === "enrolled"
      ? [enrolledText]
      : s.status === "pending"
        ? [`Waiting for approval as ${as}. Give your administrator this code: `, el("span", { className: "code", textContent: s.code })]
        : [];
  $("review-enrolment").replaceChildren(...roleLine(reviewer, "This device can review evidence in this project.", "a reviewer"));
  $("admin-enrolment").replaceChildren(...roleLine(governance, "This browser administers this chapter.", "an administrator"));

  if (state === "enrolled") {
    $("enrolment").textContent = "This device can decide for you in this project.";
  } else if (state === "pending") {
    $("enrolment").replaceChildren(
      "Waiting for approval. Give your administrator this code: ",
      el("span", { className: "code", textContent: code }),
    );
  } else {
    $("enrolment").textContent = "This device cannot decide yet. Request access, then give the code to your administrator.";
  }
  render();
  if (governing && !wasGoverning) refreshOwnerless();
}

async function requestAccess(event) {
  event.preventDefault();
  try {
    const role = $("enrol-role").value;
    const challenge = await postJSON(`${projectPath}/devices`, {
      key_id: keyId,
      public_key: base64url.encode(publicKey),
      label: $("enrol-label").value.trim(),
      role,
    });
    const bytes = base64url.decode(challenge.statement);

    // Prove possession by signing the enrolment statement, and nothing else.
    // (The statement names the role asked for.)
    if (!device.isOwnEnrolment(decode(bytes), { keyId, publicKeyHex, role })) {
      throw new Error("the server asked this device to sign something else; nothing was signed");
    }

    await postJSON(`/api/v1/devices/challenges/${encodeURIComponent(challenge.id)}`, {
      signature: base64url.encode(await device.sign(pair, bytes)),
    });
    await enrolment();
  } catch (e) {
    status(`Access not requested: ${e.message.replaceAll("_", " ")}.`, true);
  }
}

// -- start -------------------------------------------------------------------------

async function start() {
  if (scope.some((s) => !s)) return status("Open this page with ?chapter=…&tenant=…&project=…", true);
  $("title").textContent = `Project ${scope[2]}`;

  const signedIn = await fetch("/auth/me");
  if (!signedIn.ok) {
    const provider = encodeURIComponent(params.get("provider") ?? "workos");
    $("who").replaceChildren(el("a", { href: `/auth/${provider}/login`, textContent: "Sign in" }));
    return status("Sign in to see this project.");
  }
  me = (await signedIn.json()).principal;
  $("who").textContent = `Signed in as ${me}`;
  refreshProjectKnowledge();

  try {
    pair = await device.load();
    publicKey = await device.publicKey(pair);
    keyId = device.keyId(publicKey);
    publicKeyHex = Array.from(publicKey, (b) => b.toString(16).padStart(2, "0")).join("");
    $("key-id").textContent = keyId;
    $("public-key").textContent = publicKeyHex;
    // A suggestion, never over a name already typed while the page loaded.
    $("enrol-label").value ||= `${navigator.platform || "This"} browser`;
    $("enrol-form").addEventListener("submit", requestAccess);
    $("amend-kind").addEventListener("change", showKind);
    $("approve-form").addEventListener("submit", lookUpRequest);
    $("person-form").addEventListener("submit", lookUpPerson);
    $("ownerless-refresh").addEventListener("click", refreshOwnerless);
    await enrolment();
  } catch (e) {
    status(`This browser cannot hold a signing key (${e.message}); you can read but not decide.`, true);
  }

  follow();
}

// EventSource retries a dropped connection by itself, but gives up on an
// error response (a 401 before access is granted, a restart). Reopen then,
// with backoff, resuming from the last frame seen.
let cursor = 0;
let backoff = 1000;

function follow() {
  const feed = new EventSource(`${projectPath}/feed?cursor=${cursor}`);

  feed.addEventListener("changes", (event) => {
    const frame = JSON.parse(event.data);
    view = applyFrame(view, frame);
    cursor = Number(event.lastEventId);
    backoff = 1000;
    render();
    if (keyId && changedKinds(frame).has("devices")) enrolment();
    refreshProjectKnowledge();
  });
  feed.onopen = () => {
    live = true;
    clearTimeout(enrolmentTimer);
    status("Live.");
  };
  // No access (yet, or any longer): start over when it returns, and ask
  // where this device stands until then.
  const lost = () => {
    live = false;
    view = emptyView();
    cursor = 0;
    knowledgeQueue?.clear("Your project access ended. Reconnect to read knowledge.");
    knowledgeSuggestions.clear("Your project access ended. Reconnect to read knowledge.");
    render();
    if (keyId) enrolment();
    status("No access to this project's feed yet; retrying…", true);
    setTimeout(follow, backoff);
    backoff = Math.min(backoff * 2, 30_000);
  };
  // The reader's access ended: the server says so before closing, so the
  // page follows at once rather than after a refused reconnect.
  feed.addEventListener("revoked", () => {
    feed.close();
    lost();
  });
  feed.onerror = () => {
    if (feed.readyState !== EventSource.CLOSED) return status("Connection lost; reconnecting…", true);
    lost();
  };
}

let knowledgePoll = setInterval(refreshProjectKnowledge, 30_000);
document.addEventListener("visibilitychange", () => {
  if (document.hidden) {
    knowledgeQueue?.clear(); knowledgeSuggestions.clear();
  } else { render(); refreshProjectKnowledge(); }
});
window.addEventListener("pagehide", () => {
  clearInterval(knowledgePoll); knowledgeQueue?.clear(); knowledgeSuggestions.clear();
});
window.addEventListener("pageshow", (event) => {
  if (event.persisted) {
    clearInterval(knowledgePoll); knowledgePoll = setInterval(refreshProjectKnowledge, 30_000);
    render(); refreshProjectKnowledge();
  }
});

start();

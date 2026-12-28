defmodule ProvenanceFixture.Adapter do
  @behaviour AgentCore.ExecutionPort

  @impl true
  def launch(%{run_id: "fixture-run"}, %{manifest: manifest}, effect_id) do
    digest = manifest["parameters"]["fixture_candidate_digest"]
    {:ok, {effect_id, digest}}
  end

  @impl true
  def poll({"agent-run:fixture-intent", digest}),
    do: {:ok, %{state: :succeeded, candidate_ref: digest}}

  @impl true
  def cancel(_handle, _reason), do: :ok
end

[revision, learner_form, candidate_ref] = System.argv()
form_digest = :crypto.hash(:sha256, File.read!(learner_form)) |> Base.encode16(case: :lower)
true = candidate_ref == "form-" <> form_digest
false = File.exists?(Path.join(Path.dirname(learner_form), "key.json"))

context = %{
  learner_ref: "synthetic-actor",
  curriculum_id: "grade6-local-pilot",
  curriculum_revision: revision,
  outcome_ref: "p3",
  trigger: "assessment_feedback",
  material_status: "draft",
  channel: "in_app"
}

authority = %{
  host_verified: true,
  consent_current: true,
  guardian_authorization_current: true,
  learner_opt_out: false,
  outreach_allowed: true,
  scope: :private_school,
  channel: :in_app,
  learner_ref: context.learner_ref,
  curriculum_revision: revision,
  authorization_event_ref: "synthetic-grant-event"
}

adapter = ProvenanceFixture.Adapter

manifest = %{
  "id" => "synthetic-tutor-profile",
  "version" => 1,
  "adapter_module" => Atom.to_string(adapter),
  "parameters" => %{
    "fixture_candidate_digest" => candidate_ref,
    "capabilities" => %{
      "features" => ["tutor_feedback"],
      "data_classes" => ["restricted"],
      "regions" => ["approved_school_region"],
      "max_duration_ms" => 60_000,
      "max_output_bytes" => 4096
    }
  }
}

{:error, :unapproved_or_invalid_curriculum_context} =
  SchoolOps.Tutor.propose(context, authority, manifest)

# A separate synthetic control exercises the ready-only contract. Keep the
# actual pilot input above and its observation below at draft.
control = %{context | curriculum_id: "synthetic-ready-control", material_status: "ready"}
{:ok, %{status: :proposed, requires_separate_signed_agent_run: true}} =
  SchoolOps.Tutor.propose(control, authority, manifest)

withdrawn = %{authority | consent_current: false}
{:error, :tutor_authority_or_consent_missing} =
  SchoolOps.Tutor.propose(control, withdrawn, manifest)

# The test host supplies this deterministic digest of the whole fixture manifest.
# It exercises the AgentCore contract without the production canonical encoder or signed ledger.
hash = fn value -> :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic])) end
approved = %{id: manifest["id"], approved: true, adapter: adapter, manifest: manifest}
registry = %{approved.id => approved}

run = %{
  run_id: "fixture-run",
  intent_event_id: "fixture-intent",
  execution_profile_id: approved.id,
  execution_profile_digest: {:bytes, hash.(manifest)},
  max_duration_ms: 60_000,
  max_output_bytes: 4096,
  ticket: %{
    "chapter_id" => "fixture-home",
    "tenant_id" => "fixture-tenant",
    "project_id" => "fixture-project",
    "task_id" => "synthetic-ready-control",
    "source_event_id" => "fixture-source",
    "task_version" => 1,
    "definition_digest" => form_digest
  }
}

requirements = SchoolOps.Tutor.requirements()
changed = put_in(approved, [:manifest, "parameters", "fixture_candidate_digest"], "changed")
{:error, :execution_profile_digest_mismatch} =
  AgentCore.Preflight.prepare(run, %{approved.id => changed}, hash, requirements)

{:ok, plan} = AgentCore.Preflight.prepare(run, registry, hash, requirements)
{:ok, handle} = plan.adapter.launch(plan.execution, plan.profile, plan.effect_id)
{:ok, %{state: :succeeded, candidate_ref: ^candidate_ref}} = plan.adapter.poll(handle)

observation = %{
  learner_ref: context.learner_ref,
  outcome_ref: "p3",
  curriculum_revision: revision,
  evidence_ref: candidate_ref,
  evidence_kind: "independent",
  assessment_status: "draft",
  fresh_form: true,
  teacher_key_reviewed: false
}

{:ok, %{classification: :formative_only, mastery: :undetermined, durable_write_authorized: false}} =
  SchoolOps.Tutor.evidence_candidate(observation, authority)

{:error, :tutor_authority_or_consent_missing} =
  SchoolOps.Tutor.evidence_candidate(observation, withdrawn)

IO.puts(candidate_ref)

defmodule SchoolOps.Tutor do
  @moduledoc """
  Pure, non-executing tutor check-in and formative-evidence planner.

  This module deliberately does not schedule messages, contact a learner,
  store assessment evidence, infer mastery or invoke an agent. The trusted
  SchoolOps host supplies a fresh, independently authenticated authorization
  decision; signed execution still goes through AgentCore.Preflight and the
  durable AgentOpsStore coordinator. These plans are private candidates only.
  """

  alias AgentCore.Capabilities

  @triggers ~w(prerequisite_recheck practice_followup assessment_feedback learner_question)
  @channels ~w(in_app)
  @evidence ~w(practice coached independent)
  @statuses ~w(draft ready)
  @id ~r/\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/

  @doc """
  Prepare a private, bounded check-in candidate, **not** an outbound message.

  The trusted host must supply a fresh authorization decision for this learner,
  source revision, session, guardian/learner consent, channel and actor.
  An agent-supplied map must never be accepted as the authorization decision.
  """
  @spec propose(map(), map(), map()) :: {:ok, map()} | {:error, atom()}
  def propose(context, authority, %{"parameters" => %{"capabilities" => _}} = profile)
      when is_map(context) and is_map(authority) do
    with :ok <- validate_context(context),
         :ok <- validate_authority(context, authority),
         :ok <- Capabilities.check(profile, requirements()) do
      {:ok,
       %{
         kind: :tutor_check_in_candidate,
         status: :proposed,
         learner_ref: context.learner_ref,
         curriculum_id: context.curriculum_id,
         curriculum_revision: context.curriculum_revision,
         outcome_ref: context.outcome_ref,
         trigger: context.trigger,
         channel: :in_app,
         task: :request_student_feedback,
         evidence_status: :none,
         requires_fresh_authorization: true,
         requires_separate_signed_agent_run: true,
         requires_human_assessment_review: true
       }}
    end
  end

  def propose(_, _, _), do: {:error, :invalid_tutor_request}

  @doc """
  Classify a private, source-bound observation for teacher review.

  Practice or supported work is never independent evidence. Even independent
  work is only a *candidate*: published forms, missing provenance, unsupported
  scoring, and unapproved assessment designs cannot justify mastery.
  """
  @spec evidence_candidate(map(), map()) :: {:ok, map()} | {:error, atom()}
  def evidence_candidate(event, authority) when is_map(event) and is_map(authority) do
    with :ok <- validate_evidence(event),
         :ok <- validate_authority(event, authority) do
      kind =
        if event.evidence_kind == "independent" and event.assessment_status == "ready" and
             event.fresh_form == true and event.teacher_key_reviewed == true,
          do: :independent_review_candidate,
          else: :formative_only

      {:ok,
       %{
         status: :awaiting_teacher_review,
         classification: kind,
         learner_ref: event.learner_ref,
         outcome_ref: event.outcome_ref,
         curriculum_revision: event.curriculum_revision,
         evidence_ref: event.evidence_ref,
         mastery: :undetermined,
         durable_write_authorized: false
       }}
    end
  end

  def evidence_candidate(_, _), do: {:error, :invalid_tutor_evidence}

  defp validate_context(c) do
    if token?(c[:learner_ref]) and token?(c[:curriculum_id]) and
         token?(c[:outcome_ref]) and revision?(c[:curriculum_revision]) and
         c[:trigger] in @triggers and c[:material_status] in @statuses and
         c[:material_status] == "ready" and c[:channel] == "in_app",
      do: :ok,
      else: {:error, :unapproved_or_invalid_curriculum_context}
  end

  defp validate_evidence(e) do
    if token?(e[:learner_ref]) and token?(e[:outcome_ref]) and
         token?(e[:evidence_ref]) and revision?(e[:curriculum_revision]) and
         e[:evidence_kind] in @evidence and e[:assessment_status] in @statuses and
         is_boolean(e[:fresh_form]) and is_boolean(e[:teacher_key_reviewed]),
      do: :ok,
      else: {:error, :invalid_tutor_evidence}
  end

  defp validate_authority(c, a) do
    if a[:host_verified] == true and a[:consent_current] == true and
         a[:guardian_authorization_current] == true and
         a[:learner_opt_out] == false and a[:outreach_allowed] == true and
         a[:scope] == :private_school and a[:channel] == :in_app and
         a[:learner_ref] == c[:learner_ref] and
         a[:curriculum_revision] == c[:curriculum_revision] and
         token?(a[:authorization_event_ref]),
      do: :ok,
      else: {:error, :tutor_authority_or_consent_missing}
  end

  @doc "Minimum host-derived AgentCore feature envelope for this bounded candidate."
  def requirements do
    %{
      "features" => ["tutor_feedback"],
      "data_classes" => ["restricted"],
      "region" => "approved_school_region",
      "max_duration_ms" => 60_000,
      "max_output_bytes" => 4096
    }
  end

  defp token?(v), do: is_binary(v) and Regex.match?(@id, v)
  defp revision?(v), do: is_binary(v) and Regex.match?(~r/\A[0-9a-f]{40}\z/, v)
end

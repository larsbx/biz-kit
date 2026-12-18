defmodule SchoolOps.TutorTest do
  use ExUnit.Case, async: true

  alias SchoolOps.Tutor

  @revision String.duplicate("a", 40)
  @context %{
    learner_ref: "opaque-17",
    curriculum_id: "C-MATH-001",
    outcome_ref: "O-MATH-001-001",
    curriculum_revision: @revision,
    trigger: "practice_followup",
    material_status: "ready",
    channel: "in_app"
  }
  @authority %{
    host_verified: true,
    consent_current: true,
    guardian_authorization_current: true,
    learner_opt_out: false,
    outreach_allowed: true,
    scope: :private_school,
    channel: :in_app,
    learner_ref: "opaque-17",
    curriculum_revision: @revision,
    authorization_event_ref: "signed-approval-01"
  }
  @profile %{
    "parameters" => %{
      "capabilities" => %{
        "features" => ["tutor_feedback"],
        "data_classes" => ["restricted"],
        "regions" => ["approved_school_region"],
        "max_duration_ms" => 60_000,
        "max_output_bytes" => 4096
      }
    }
  }

  test "only authorized reviewed material yields a non-executing candidate" do
    assert {:ok, candidate} = Tutor.propose(@context, @authority, @profile)
    assert candidate.status == :proposed
    assert candidate.task == :request_student_feedback
    assert candidate.requires_separate_signed_agent_run
    assert candidate.requires_human_assessment_review
    refute Map.has_key?(candidate, :message)
    refute Map.has_key?(candidate, :score)
  end

  test "revocation, opt-out, mismatched learner/revision, and absent consent refuse" do
    for delta <- [
          %{consent_current: false},
          %{guardian_authorization_current: false},
          %{learner_opt_out: true},
          %{host_verified: false},
          %{outreach_allowed: false},
          %{learner_ref: "different"},
          %{curriculum_revision: String.duplicate("b", 40)},
          %{scope: :public},
          %{channel: :email}
        ] do
      assert {:error, :tutor_authority_or_consent_missing} =
               Tutor.propose(@context, Map.merge(@authority, delta), @profile)
    end
  end

  test "draft curriculum, external contact and unsuitable profile fail closed" do
    assert {:error, :unapproved_or_invalid_curriculum_context} =
             Tutor.propose(%{@context | material_status: "draft"}, @authority, @profile)

    assert {:error, :unapproved_or_invalid_curriculum_context} =
             Tutor.propose(%{@context | channel: "email"}, @authority, @profile)

    restricted = put_in(@profile, ["parameters", "capabilities", "data_classes"], ["public"])
    assert {:error, :data_class_not_allowed} =
             Tutor.propose(@context, @authority, restricted)
  end

  test "practice cannot become mastery; independent evidence still requires review" do
    base = %{
      learner_ref: "opaque-17",
      outcome_ref: "O-MATH-001-001",
      curriculum_revision: @revision,
      evidence_ref: "evidence-42",
      evidence_kind: "practice",
      assessment_status: "draft",
      fresh_form: false,
      teacher_key_reviewed: false
    }

    assert {:ok, practice} = Tutor.evidence_candidate(base, @authority)
    assert practice.classification == :formative_only
    assert practice.mastery == :undetermined
    refute practice.durable_write_authorized

    assert {:ok, independent} =
             Tutor.evidence_candidate(%{base | evidence_kind: "independent", assessment_status: "ready",
               fresh_form: true, teacher_key_reviewed: true}, @authority)
    assert independent.classification == :independent_review_candidate
    assert independent.mastery == :undetermined

    assert {:error, :tutor_authority_or_consent_missing} =
             Tutor.evidence_candidate(base, %{@authority | consent_current: false})
  end
end

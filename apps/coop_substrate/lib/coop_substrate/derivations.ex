defmodule CoopSubstrate.Derivations do
  @moduledoc """
  SpruceGoose's bounded derivations on the ledger (SpruceGoose handover M4,
  decision S3): the `verify_artifact` action its Oban worker ran on Mama.

    * `DerivationPermitAdmittedV1`, signed by governance (or carried over by the
      S2 import), authorizes one verification of one input artifact. A permit
      ID is admitted once.
    * `DerivationOutcomeRecordedV1`, signed by a governance-declared
      `derivation_executor` role key (one must be declared in the chapter),
      decides it: `succeeded` with the digest of
      its evidence, or `failed` with a reason. A permit is decided once, so a
      restarted or racing worker can never record a second outcome.

  The ledger recomputes the evidence of a `succeeded` outcome from the permit
  itself (`evidence/1`) and refuses any other digest: an executor attests that
  it re-hashed the artifact, never what the evidence says. The bytes are
  SpruceGoose's `sprucegoose-derivation-evidence-v1`, so the same permit yields
  the digest Mama recorded in `derivation_outcome_receipts`.
  """

  @permit "DerivationPermitAdmittedV1"
  @outcome "DerivationOutcomeRecordedV1"
  @actions ~w(verify_artifact)
  @stream {:payload_field, "derivation-permits", "permit_id"}

  def event_types do
    %{
      @permit => %{
        required_roles: ["governance"],
        disclosure_class: :commons,
        stream: @stream,
        payload: %{
          required: %{
            "permit_id" => :string,
            "action" => :string,
            "task_id" => :string,
            "repository" => :string,
            "commit_sha" => :string,
            "input_artifact_digest" => :string
          },
          optional: %{}
        }
      },
      @outcome => %{
        required_roles: ["derivation_executor"],
        disclosure_class: :commons,
        stream: @stream,
        payload: %{
          required: %{"permit_id" => :string, "outcome" => :string},
          optional: %{"evidence_digest" => :string, "failure_reason" => :string}
        }
      }
    }
  end

  def init, do: %{}

  @doc "The evidence bytes of a verified permit (SpruceGoose's v1 format)."
  def evidence(p),
    do:
      IO.iodata_to_binary([
        "sprucegoose-derivation-evidence-v1\n",
        "action=verify_artifact\n",
        ["permit_id=", p["permit_id"], "\n"],
        ["repository=", p["repository"], "\n"],
        ["commit_sha=", p["commit_sha"], "\n"],
        ["input_artifact_digest=", p["input_artifact_digest"], "\n"],
        "result=verified\n"
      ])

  @doc "Append-gate check."
  def check(%{type: @permit, chapter_id: ch, payload: p}, gate) do
    cond do
      p["action"] not in @actions -> {:error, {:unknown_derivation_action, p["action"]}}
      not digest?(p["input_artifact_digest"]) -> {:error, :invalid_artifact_digest}
      Map.has_key?(permits(gate, ch), p["permit_id"]) -> {:error, :permit_already_admitted}
      true -> :ok
    end
  end

  # The role-key registry admits any key for a role the chapter has not
  # declared yet (its bootstrap rule), so an outcome also needs a declared
  # executor: otherwise any key could decide a permit before one is.
  def check(%{type: @outcome, chapter_id: ch, payload: p}, gate) do
    permit = Map.get(permits(gate, ch), p["permit_id"])

    cond do
      map_size(gate.role_keys[{ch, "derivation_executor"}] || %{}) == 0 ->
        {:error, :executor_not_declared}

      permit == nil ->
        {:error, :unknown_permit}

      permit.outcome != nil ->
        {:error, :permit_already_decided}

      true ->
        decision(permit, p)
    end
  end

  defp decision(permit, %{"outcome" => "succeeded", "evidence_digest" => digest} = p)
       when map_size(p) == 3 do
    if digest == hex(:crypto.hash(:sha256, evidence(permit.payload))),
      do: :ok,
      else: {:error, :evidence_mismatch}
  end

  defp decision(_permit, %{"outcome" => "failed", "failure_reason" => reason} = p)
       when map_size(p) == 3 and is_binary(reason) and byte_size(reason) in 1..500,
       do: :ok

  defp decision(_, _), do: {:error, :invalid_outcome}

  @doc "The derivations after an admitted event."
  def fold(%{type: @permit, chapter_id: ch, payload: p}, state) do
    put_in(state, [Access.key(:derivations, %{}), Access.key(ch, %{}), p["permit_id"]], %{
      permit_id: p["permit_id"],
      payload: p,
      outcome: nil
    })
  end

  def fold(%{type: @outcome, chapter_id: ch, payload: p}, state) do
    put_in(state, [:derivations, ch, p["permit_id"], :outcome], %{
      outcome: p["outcome"],
      evidence_digest: p["evidence_digest"],
      failure_reason: p["failure_reason"]
    })
  end

  @doc "Admitted permits not yet decided, by permit ID."
  def pending(gate, chapter),
    do:
      gate
      |> permits(chapter)
      |> Map.values()
      |> Enum.filter(&is_nil(&1.outcome))
      |> Enum.sort_by(& &1.permit_id)

  @doc "A permit's outcome, or nil."
  def outcome(gate, chapter, permit_id),
    do: get_in(permits(gate, chapter), [permit_id, :outcome])

  defp permits(gate, chapter), do: gate |> Map.get(:derivations, %{}) |> Map.get(chapter, %{})

  defp digest?(v), do: is_binary(v) and Regex.match?(~r/\A[0-9a-f]{64}\z/, v)
  defp hex(bin), do: Base.encode16(bin, case: :lower)
end

defmodule ResearchCore.ReleasePreflight do
  @moduledoc """
  Inert, fail-closed read-side eligibility check for FieldWitness artifacts.

  This is NOT a publication endpoint, capability token, or authorization
  service. A host must derive the record and all observed evidence from one
  current, trusted, access-controlled snapshot and repeat admission at the
  actual byte-delivery boundary. Caller-provided maps prove nothing.
  """

  alias ResearchCore.Access

  @id ~r/\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/
  @maximum 9_223_372_036_854_775_807
  @materials [:audio, :transcript, :excerpt]
  @audiences [:research, :public]
  @roles [:researcher, :community_member, :public_reader]

  @request_keys ~w(scope record_id requester_id material audience expected_revision
                   artifact_id expected_digest)a
  @observed_keys ~w(head record_revision reader policy artifact)a
  @reader_keys ~w(scope principal_id material audience role active observed_head)a
  @policy_keys ~w(scope record_id material audience approved observed_head version)a
  @artifact_keys ~w(scope record_id artifact_id material available verified_digest
                    observed_head)a
  @record_keys ~w(scope record_id narrator_ids community_id grants revision)a

  @doc """
  Test eligibility at one caller-asserted read watermark.

  A result of `{:ok, :preflight_eligible}` is NOT reusable as a permission
  or publication receipt. The host must authenticate the requester, verify
  current source/ethics/consent authority, read protected artifact bytes
  under its actual ACL, and fence races with withdrawal on each delivery.
  """
  @spec check(term(), term(), term()) :: {:ok, :preflight_eligible} | {:error, atom()}
  def check(record, request, observed) do
    with :ok <- valid_request(request),
         :ok <- valid_record(record),
         :ok <- valid_observed(observed),
         :ok <- exact_record(record, request, observed),
         :ok <- current_observations(request, observed),
         :ok <- reader_eligible(request, observed.reader),
         :ok <- policy_eligible(request, observed.policy),
         :ok <- artifact_eligible(request, observed.artifact),
         :ok <- unanimous_consent(record, request) do
      {:ok, :preflight_eligible}
    end
  end

  defp valid_request(request) when is_map(request) do
    with true <- keys?(request, @request_keys),
         true <- scope?(request.scope),
         true <- id?(request.record_id) and id?(request.requester_id),
         true <- id?(request.artifact_id) and digest?(request.expected_digest),
         true <- request.material in @materials and request.audience in @audiences,
         true <- revision?(request.expected_revision) do
      :ok
    else
      _ -> {:error, :invalid_release_request}
    end
  end

  defp valid_request(_), do: {:error, :invalid_release_request}

  defp valid_record(record) when is_map(record) do
    with true <- keys?(record, @record_keys),
         true <- revision?(record.revision),
         true <- is_struct(record.grants, MapSet),
         {:ok, canonical} <-
           Access.new_record(
             record.scope,
             record.record_id,
             record.narrator_ids,
             record.community_id
           ),
         true <- canonical.narrator_ids == record.narrator_ids,
         true <- Enum.all?(record.grants, &grant_in_record?(&1, record)) do
      :ok
    else
      _ -> {:error, :invalid_record_snapshot}
    end
  end

  defp valid_record(_), do: {:error, :invalid_record_snapshot}

  defp valid_observed(observed) when is_map(observed) do
    with true <- keys?(observed, @observed_keys),
         true <- revision?(observed.head) and observed.head > 0,
         true <- revision?(observed.record_revision),
         true <- valid_reader(observed.reader),
         true <- valid_policy(observed.policy),
         true <- valid_artifact(observed.artifact) do
      :ok
    else
      _ -> {:error, :invalid_release_observation}
    end
  end

  defp valid_observed(_), do: {:error, :invalid_release_observation}

  defp valid_reader(reader) when is_map(reader) do
    keys?(reader, @reader_keys) and scope?(reader.scope) and
      id?(reader.principal_id) and reader.material in @materials and
      reader.audience in @audiences and reader.role in @roles and
      is_boolean(reader.active) and revision?(reader.observed_head)
  end

  defp valid_reader(_), do: false

  defp valid_policy(policy) when is_map(policy) do
    keys?(policy, @policy_keys) and scope?(policy.scope) and
      id?(policy.record_id) and policy.material in @materials and
      policy.audience in @audiences and is_boolean(policy.approved) and
      revision?(policy.observed_head) and revision?(policy.version)
  end

  defp valid_policy(_), do: false

  defp valid_artifact(artifact) when is_map(artifact) do
    keys?(artifact, @artifact_keys) and scope?(artifact.scope) and
      id?(artifact.record_id) and id?(artifact.artifact_id) and
      artifact.material in @materials and is_boolean(artifact.available) and
      digest?(artifact.verified_digest) and revision?(artifact.observed_head)
  end

  defp valid_artifact(_), do: false

  defp exact_record(record, request, observed) do
    cond do
      record.scope != request.scope or record.record_id != request.record_id ->
        {:error, :record_scope_mismatch}

      record.revision != request.expected_revision or
          record.revision != observed.record_revision ->
        {:error, :stale_record_revision}

      true ->
        :ok
    end
  end

  defp current_observations(_request, observed) do
    head = observed.head

    if observed.reader.observed_head == head and
         observed.policy.observed_head == head and
         observed.artifact.observed_head == head do
      :ok
    else
      {:error, :mixed_source_watermark}
    end
  end

  defp reader_eligible(request, reader) do
    if reader.active and reader.scope == request.scope and
         reader.principal_id == request.requester_id and
         reader.material == request.material and reader.audience == request.audience do
      :ok
    else
      {:error, :reader_not_authorized}
    end
  end

  defp policy_eligible(request, policy) do
    if policy.approved and policy.version > 0 and policy.scope == request.scope and
         policy.record_id == request.record_id and
         policy.material == request.material and policy.audience == request.audience do
      :ok
    else
      {:error, :publication_policy_not_current}
    end
  end

  defp artifact_eligible(request, artifact) do
    if artifact.available and artifact.scope == request.scope and
         artifact.record_id == request.record_id and
         artifact.artifact_id == request.artifact_id and
         artifact.material == request.material and
         artifact.verified_digest == request.expected_digest do
      :ok
    else
      {:error, :artifact_not_current}
    end
  end

  defp unanimous_consent(record, request) do
    if Access.release_eligible?(record, request.scope, request.material, request.audience) do
      :ok
    else
      {:error, :consent_not_unanimous}
    end
  end

  defp grant_in_record?({actor, material, audience}, record) do
    material in @materials and audience in @audiences and
      case actor do
        {:narrator, id} -> id in record.narrator_ids
        {:community, id} -> id == record.community_id
        _ -> false
      end
  end

  defp grant_in_record?(_, _), do: false

  defp keys?(value, expected), do: Map.keys(value) |> Enum.sort() == Enum.sort(expected)

  defp scope?({ch, tenant, project}), do: id?(ch) and id?(tenant) and id?(project)
  defp scope?(_), do: false

  defp id?(s) when is_binary(s), do: byte_size(s) <= 128 and Regex.match?(@id, s)
  defp id?(_), do: false

  defp digest?(<<_::256>>), do: true
  defp digest?(_), do: false

  defp revision?(n), do: is_integer(n) and n >= 0 and n <= @maximum
end

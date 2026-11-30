defmodule BizKit.UI.GeneratedAgent do
  @moduledoc """
  Offline generated-agent candidate admission into a composable UI catalog.
  The generated definition and its artifact are data, never executable code.
  Review admits presentation metadata only. It does not publish a profile,
  enroll an agent, grant access, or launch a run.
  """
  @keys ~w(version component_id scope task_id artifact_digest profile_id profile_digest requested_features)
  @id ~r/\A[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}\z/
  @component ~r/\Aagent\.[a-z][a-z0-9_.-]{0,72}\z/
  @hash ~r/\A[0-9a-f]{64}\z/
  @feature ~r/\A[a-z][a-z0-9_]{0,63}\z/

  def candidate(definition, scope, hash) when is_map(definition) and is_function(hash, 1) do
    with true <- valid?(definition, scope),
         {:ok, digest} <- digest(definition, hash) do
      {:ok, %{definition: definition, digest: digest, status: :draft}}
    else
      _ -> {:error, :invalid_generated_agent}
    end
  end
  def candidate(_, _, _), do: {:error, :invalid_generated_agent}

  # Review is a trusted host observation, not a client-controlled checkbox.
  # The host must authenticate the reviewer, bind the review to the immutable
  # definition/artifact and ensure it is current at each catalog read.
  def catalog_entry(%{definition: d, digest: committed, status: :draft} = candidate,
                    review, scope, hash) when map_size(candidate) == 3 do
    with {:ok, %{digest: ^committed}} <- candidate(d, scope, hash),
         true <- review == %{digest: committed, scope: scope, status: :approved,
                            purpose: :presentation_only} do
      {:ok, {d["component_id"], %{scope: scope, renderer: :agent_panel,
        effect: :offline_only, inputs: %{"task" => :task_ref},
        outputs: %{"candidate" => :agent_candidate_ref}}}}
    else
      _ -> {:error, :generated_agent_unavailable}
    end
  end
  def catalog_entry(_, _, _, _), do: {:error, :generated_agent_unavailable}

  @doc """
  Offline correspondence preview over a fresh, independently authorized run
  and host-derived requirements. A match is not a launch or lease. Never
  return the executable adapter or profile configuration to the UI.
  """
  def preflight_preview(candidate, review, scope, run, registry, requirements, hash_definition, hash_profile) do
    with {:ok, _} <- catalog_entry(candidate, review, scope, hash_definition),
         true <- run_matches?(candidate.definition, scope, run, requirements),
         {:ok, plan} <- AgentCore.Preflight.prepare(run, registry, hash_profile, requirements) do
      {:ok, %{effect: :offline_only, run_id: plan.run_id,
              execution_profile_id: plan.execution_profile_id}}
    else
      _ -> {:error, :generated_agent_preflight_unavailable}
    end
  end

  defp run_matches?(d, {c, t, p}, %{ticket: ticket, execution_profile_id: id,
                    execution_profile_digest: {:bytes, <<_::256>> = digest}}, requirements)
       when is_map(ticket) and is_map(requirements) do
    {ticket["chapter_id"], ticket["tenant_id"], ticket["project_id"]} == {c, t, p} and
      ticket["task_id"] == d["task_id"] and id == d["profile_id"] and
      Base.encode16(digest, case: :lower) == d["profile_digest"] and
      requirements["features"] == d["requested_features"]
  end
  defp run_matches?(_, _, _, _), do: false

  defp valid?(d, {c, t, p}) do
    Enum.sort(Map.keys(d)) == Enum.sort(@keys) and d["version"] === 1 and
      Enum.all?([c, t, p, d["task_id"], d["profile_id"]], &matches?(@id, &1)) and
      d["scope"] === [c, t, p] and matches?(@component, d["component_id"]) and
      Enum.all?([d["artifact_digest"], d["profile_digest"]], &matches?(@hash, &1)) and
      features?(d["requested_features"])
  end
  defp valid?(_, _), do: false

  defp features?(xs) when is_list(xs) and length(xs) in 1..32,
    do: Enum.all?(xs, &matches?(@feature, &1)) and xs == Enum.sort(Enum.uniq(xs))
  defp features?(_), do: false
  defp matches?(regex, v), do: is_binary(v) and Regex.match?(regex, v)

  # Production caller must use its approved canonical hashing function.
  defp digest(d, hash) do
    case hash.(d) do
      <<_::256>> = bytes -> {:ok, bytes}
      _ -> :error
    end
  rescue
    _ -> :error
  catch
    _, _ -> :error
  end
end

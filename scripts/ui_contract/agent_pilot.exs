defmodule BizKit.UI.AgentPilot do
  @moduledoc "Offline mappings to actual TaskCore agent-intent event definitions."
  alias BizKit.UI.FieldAlgebra
  @request "TaskAgentRunRequestedV1"
  @cancel "TaskAgentRunCancelledV1"
  @request_context ~w(tenant_id project_id run_id task_id agent_principal_id suggester_grant_event_id expected_task_version source_event_id definition_digest execution_profile_id execution_profile_digest max_duration_ms max_output_bytes lifecycle_version principal_id authorization_event_id)
  @cancel_context ~w(tenant_id project_id run_id expected_run_version principal_id authorization_event_id)
  @int_fields ~w(expected_task_version max_duration_ms max_output_bytes lifecycle_version expected_run_version)
  @hash_fields ~w(definition_digest execution_profile_digest)

  def command(id) when id in [@request, @cancel] do
    context = if id == @request, do: @request_context, else: @cancel_context
    inputs = if id == @cancel, do: ["reason"], else: []
    fields = Map.new(context ++ inputs, fn name ->
      {name, %{type: type(name), required: true, mode: if(name in inputs, do: :input, else: :context)}}
    end)
    source = Map.fetch!(TaskCore.AgentRuns.event_types(), id)
    canonical = Map.new(source.payload.required, fn {name, kind} ->
      {name, %{type: kind, required: true, mode: if(name in inputs, do: :input, else: :context)}}
    end)
    if source.payload.optional == %{} and source.required_roles == ["operator"] and
        source.disclosure_class == :edges and
        source.stream == {:payload_fields, "task_agent_runs", ~w(tenant_id project_id run_id)} and
        FieldAlgebra.check(fields, canonical) do
      {:ok, %{id: id, version: 1, fields: fields, effect: :offline_only,
              roles: source.required_roles, stream: source.stream, disclosure: source.disclosure_class}}
    else
      {:error, :agent_schema_drift}
    end
  end
  def command(_), do: {:error, :unmapped_command}
  defp type(name) when name in @int_fields, do: :int
  defp type(name) when name in @hash_fields, do: :hash
  defp type(_), do: :string
end

defmodule BizKit.UI.TaskPilot do
  @moduledoc """
  Two explicit offline command mappings and one dependency projection mapping.
  Unmapped events remain unavailable; this is not a command endpoint.
  """
  alias BizKit.UI.V1

  @context ~w(tenant_id project_id task_id expected_version principal_id authorization_event_id lifecycle_version)
  @ids ~w(TaskStartedV1 TaskCancelledV1)

  def command_ids, do: @ids

  def command(id) when id in @ids do
    spec = Map.fetch!(TaskCore.Admission.event_types(), id)
    move = Map.fetch!(TaskCore.Readiness.moves(), id)
    inputs = if id == "TaskCancelledV1", do: ["reason"], else: []
    fields =
      Map.new(@context ++ inputs, fn field ->
        {field, %{type: if(field in ~w(expected_version lifecycle_version), do: :int, else: :string),
                  required: true, mode: if(field in inputs, do: :input, else: :context)}}
      end)

    d = %{version: 1, id: id, source: {:task_event, id}, fields: fields,
          roles: ["operator"], disclosure: :edges,
          stream: {:payload_fields, "tasks", ~w(tenant_id project_id task_id)},
          move: expected_move(id), effect: :offline_only}

    case V1.validate_command(d, spec, move) do
      :ok -> {:ok, d}
      error -> error
    end
  end

  def command(_), do: {:error, :unmapped_command}

  defp expected_move("TaskStartedV1"), do: {["ready"], "in_progress"}
  defp expected_move("TaskCancelledV1"), do: {~w(inbox proposed queued ready), "cancelled"}

  def resource do
    types = %{chapter_id: :string, tenant_id: :string, project_id: :string,
              task_id: :string, state: :string, version: :int, blocked: :bool,
              predecessors: :task_edges, successors: :task_edges}

    %{version: 1, id: "task.dependencies", source: :task_dependency_projection,
      scope: [:chapter_id, :tenant_id, :project_id],
      identity: [:chapter_id, :tenant_id, :project_id, :task_id],
      fields: Map.new(types, fn {key, type} -> {key, %{type: type, mode: :internal}} end),
      relations: %{predecessors: :same_project_task, successors: :same_project_task},
      effect: :offline_only}
  end
end

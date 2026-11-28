defmodule BizKit.UI.V1 do
  @moduledoc """
  Offline presentation metadata. No grants, discovery, execution or payload submission.
  A descriptor is valid only relative to an explicitly supplied canonical source.
  """

  @types [:string, :int, :hash, :pubkey, :bool, :bytes, :any]
  @context ~w(tenant_id project_id task_id expected_version principal_id authorization_event_id lifecycle_version)
  @inputs %{"TaskStartedV1" => [], "TaskCancelledV1" => ["reason"]}
  @resource_types %{chapter_id: :string, tenant_id: :string, project_id: :string,
                    task_id: :string, state: :string, version: :int, blocked: :bool,
                    predecessors: :task_edges, successors: :task_edges}
  @command_keys [:version, :id, :source, :fields, :roles, :disclosure, :stream, :move, :effect]

  def validate_command(d, source, move) when is_map(d) and is_map(source) do
    with true <- exact?(d, @command_keys),
         true <- d.version === 1 and d.effect == :offline_only,
         true <- is_binary(d.id) and d.id != "",
         true <- d.source == {:task_event, d.id},
         true <- Map.has_key?(@inputs, d.id),
         true <- exact?(source, [:required_roles, :disclosure_class, :stream, :payload]),
         true <- exact?(source.payload, [:required, :optional]),
         true <- d.roles === source.required_roles and d.disclosure === source.disclosure_class,
         true <- d.stream === source.stream and d.move === move,
         true <- fields?(d.id, d.fields, source.payload) do
      :ok
    else
      _ -> {:error, :invalid_command_descriptor}
    end
  end

  def validate_command(_, _, _), do: {:error, :invalid_command_descriptor}

  defp fields?(id, fields, %{required: req, optional: opt})
       when is_map(fields) and is_map(req) and is_map(opt) do
    MapSet.disjoint?(MapSet.new(Map.keys(req)), MapSet.new(Map.keys(opt))) and
      exact?(fields, Map.keys(req) ++ Map.keys(opt)) and
      exact?(fields, @context ++ Map.fetch!(@inputs, id)) and
      Enum.all?(fields, fn {name, field} ->
        required = Map.has_key?(req, name)
        type = Map.get(if(required, do: req, else: opt), name)

        exact?(field, [:type, :required, :mode]) and type in @types and
          field.type === type and field.required === required and
          field.mode == if(name in Map.fetch!(@inputs, id), do: :input, else: :context)
      end)
  end

  defp fields?(_, _, _), do: false

  @doc "Offline structural mapping of a record; no projection or disclosure is implied."
  def validate_resource(d, record) when is_map(d) and is_map(record) do
    with true <- exact?(d, [:version, :id, :source, :scope, :identity, :fields, :relations, :effect]),
         true <- d.version === 1 and d.effect == :offline_only,
         true <- d.id == "task.dependencies",
         true <- d.source == :task_dependency_projection,
         true <- d.scope == [:chapter_id, :tenant_id, :project_id],
         true <- d.identity == d.scope ++ [:task_id],
         true <- exact?(record, Map.keys(@resource_types)),
         true <- exact?(d.fields, Map.keys(@resource_types)),
         true <- Enum.all?(d.fields, fn {key, field} ->
           exact?(field, [:type, :mode]) and field.mode == :internal and
             field.type == Map.fetch!(@resource_types, key) and
             value_type?(field.type, Map.fetch!(record, key))
         end),
         true <- d.relations == %{predecessors: :same_project_task, successors: :same_project_task},
         true <- Enum.all?([:predecessors, :successors], &edge_list?(record[&1])) do
      :ok
    else
      _ -> {:error, :invalid_resource_descriptor}
    end
  end

  def validate_resource(_, _), do: {:error, :invalid_resource_descriptor}

  defp value_type?(:string, v), do: is_binary(v)
  defp value_type?(:int, v), do: is_integer(v)
  defp value_type?(:bool, v), do: is_boolean(v)
  defp value_type?(:task_edges, v), do: edge_list?(v)
  defp value_type?(_, _), do: false

  defp edge_list?(edges) when is_list(edges) do
    Enum.all?(edges, fn edge ->
      exact?(edge, [:task_id, :state, :defined_by]) and is_binary(edge.task_id) and
        (is_binary(edge.state) or is_nil(edge.state)) and
        exact?(edge.defined_by, [:kind, :event_id]) and
        edge.defined_by.kind in ["readiness", "workflow_run"] and
        is_binary(edge.defined_by.event_id)
    end)
  end

  defp edge_list?(_), do: false

  defp exact?(m, keys), do: is_map(m) and MapSet.new(Map.keys(m)) == MapSet.new(keys)
end

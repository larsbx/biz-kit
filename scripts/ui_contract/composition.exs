defmodule BizKit.UI.Composition do
  @moduledoc """
  Compile inert workspace trees against an explicitly trusted, scope-filtered
  component catalog. Connections carry typed selections, never commands.
  The caller must obtain catalog and scope from the host, not a request.
  """
  @containers [:stack, :grid, :tabs]
  @kinds [:table, :detail, :form, :board, :graph, :chart, :timeline, :agent_panel]
  @types [:task_ref, :order_ref, :stock_ref, :product_ref, :trip_ref, :agent_candidate_ref, :agent_run_ref]
  @id ~r/\A[a-z][a-z0-9_.-]{0,79}\z/

  def compile(spec, catalog, scope) when is_map(spec) and is_map(catalog) do
    with true <- scope?(scope),
         true <- exact?(spec, [:version, :layout, :connections]),
         true <- spec.version === 1,
         {:ok, layout, slots} <- layout(spec.layout, catalog, scope, 0, %{}),
         true <- map_size(slots) in 1..64,
         true <- connections?(spec.connections, slots) do
      {:ok, %{version: 1, effect: :offline_only, layout: layout,
              connections: spec.connections}}
    else
      _ -> {:error, :invalid_workspace}
    end
  end
  def compile(_, _, _), do: {:error, :invalid_workspace}

  defp layout(_, _, _, depth, _) when depth > 4, do: :error
  defp layout(%{kind: :component, id: id, component: component} = node, catalog, scope, _, slots) do
    with true <- exact?(node, [:kind, :id, :component]),
         true <- id?(id) and id?(component) and not Map.has_key?(slots, id),
         true <- map_size(slots) < 64,
         {:ok, entry} <- Map.fetch(catalog, component),
         true <- entry?(entry, scope) do
      {:ok, %{kind: :component, id: id, component: component, renderer: entry.renderer},
       Map.put(slots, id, entry)}
    else
      _ -> :error
    end
  end
  defp layout(%{kind: kind, children: children} = node, catalog, scope, depth, slots)
       when kind in @containers and is_list(children) and length(children) in 1..8 do
    if exact?(node, [:kind, :children]) do
      Enum.reduce_while(children, {:ok, [], slots}, fn child, {:ok, acc, current} ->
        case layout(child, catalog, scope, depth + 1, current) do
          {:ok, plan, next} -> {:cont, {:ok, [plan | acc], next}}
          _ -> {:halt, :error}
        end
      end)
      |> case do
        {:ok, reversed, next} -> {:ok, %{kind: kind, children: Enum.reverse(reversed)}, next}
        _ -> :error
      end
    else
      :error
    end
  end
  defp layout(_, _, _, _, _), do: :error

  defp entry?(entry, scope) do
    exact?(entry, [:scope, :renderer, :effect, :inputs, :outputs]) and
      entry.scope === scope and entry.renderer in @kinds and
      entry.effect == :offline_only and ports?(entry.inputs) and ports?(entry.outputs)
  end

  defp ports?(ports) when is_map(ports) and map_size(ports) <= 16 do
    Enum.all?(ports, fn {name, type} -> id?(name) and type in @types end)
  end
  defp ports?(_), do: false

  defp connections?(edges, slots) when is_list(edges) and length(edges) <= 128 do
    Enum.all?(edges, &edge?(&1, slots)) and
      unique_targets?(edges) and acyclic?(Map.keys(slots), edges)
  end
  defp connections?(_, _), do: false

  defp edge?(%{from: {source, out}, to: {target, input}} = edge, slots) do
    with true <- exact?(edge, [:from, :to]),
         true <- source != target,
         {:ok, a} <- Map.fetch(slots, source),
         {:ok, b} <- Map.fetch(slots, target),
         {:ok, kind} <- Map.fetch(a.outputs, out),
         {:ok, ^kind} <- Map.fetch(b.inputs, input) do
      true
    else
      _ -> false
    end
  end
  defp edge?(_, _), do: false

  defp unique_targets?(edges) do
    targets = Enum.map(edges, & &1.to)
    length(targets) == length(Enum.uniq(targets))
  end

  # Kahn elimination on a bounded graph. Refuse cycles; no connection executes.
  defp acyclic?([], []), do: true
  defp acyclic?([], _), do: false
  defp acyclic?(nodes, edges) do
    incoming = MapSet.new(edges, fn %{to: {id, _}} -> id end)
    roots = Enum.reject(nodes, &MapSet.member?(incoming, &1))
    if roots == [] do
      false
    else
      remaining = Enum.reject(edges, fn %{from: {id, _}} -> id in roots end)
      acyclic?(nodes -- roots, remaining)
    end
  end

  defp scope?({c, t, p}), do: Enum.all?([c, t, p], &(is_binary(&1) and byte_size(&1) in 1..128))
  defp scope?(_), do: false
  defp id?(s), do: is_binary(s) and Regex.match?(@id, s)
  defp exact?(m, keys), do: is_map(m) and MapSet.new(Map.keys(m)) == MapSet.new(keys)
end

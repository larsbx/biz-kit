ExUnit.start()
defmodule BizKit.UI.CompositionTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.Composition

  @scope {"chapter", "tenant", "project"}
  defp entry(renderer, inputs, outputs),
    do: %{scope: @scope, renderer: renderer, effect: :offline_only,
          inputs: inputs, outputs: outputs}

  defp catalog do
    %{"tasks.list" => entry(:table, %{"focus" => :task_ref}, %{"selected" => :task_ref}),
      "tasks.dependencies" => entry(:graph, %{"focus" => :task_ref}, %{"selected" => :task_ref}),
      "inventory.detail" => entry(:detail, %{"focus" => :stock_ref}, %{})}
  end

  defp leaf(id, component), do: %{kind: :component, id: id, component: component}
  defp spec do
    %{version: 1, layout: %{kind: :grid, children: [
        leaf("tasks", "tasks.list"), %{kind: :tabs, children: [
          leaf("deps", "tasks.dependencies"), leaf("stock", "inventory.detail")]}]},
      connections: [%{from: {"tasks", "selected"}, to: {"deps", "focus"}}]}
  end

  test "compose independently owned renderers into deterministic inert plan" do
    assert {:ok, plan} = Composition.compile(spec(), catalog(), @scope)
    assert plan.effect == :offline_only
    assert [%{renderer: :table}, %{children: [%{renderer: :graph}, %{renderer: :detail}]}] =
      plan.layout.children
    assert plan.connections == spec().connections
    assert {:ok, ^plan} = Composition.compile(spec(), catalog(), @scope)
  end

  test "unknown or cross-scope component fails without revealing catalog data" do
    assert {:error, :invalid_workspace} = Composition.compile(spec(), Map.delete(catalog(), "tasks.list"), @scope)
    c = put_in(catalog(), ["tasks.list", :scope], {"chapter", "tenant", "other"})
    assert {:error, :invalid_workspace} = Composition.compile(spec(), c, @scope)
    c = put_in(catalog(), ["tasks.list", :effect], :write)
    assert {:error, :invalid_workspace} = Composition.compile(spec(), c, @scope)
  end

  test "typed connections refuse wrong type, unknown ports, duplicate targets and cycles" do
    s = spec()
    e = hd(s.connections)
    for edges <- [
      [%{e | to: {"stock", "focus"}}],
      [%{e | from: {"tasks", "unknown"}}],
      [e, e],
      [e, %{from: {"deps", "selected"}, to: {"tasks", "focus"}}],
      [%{e | to: {"tasks", "focus"}}],
      [Map.put(e, :execute, true)]
    ] do
      assert {:error, :invalid_workspace} = Composition.compile(%{s | connections: edges}, catalog(), @scope)
    end
  end

  test "layout cannot substitute executable renderer or command endpoint" do
    s = spec()
    for node <- [
      Map.put(leaf("tasks", "tasks.list"), :renderer, :form),
      Map.put(leaf("tasks", "tasks.list"), :endpoint, "/commands"),
      %{kind: :grid, children: [leaf("same", "tasks.list"), leaf("same", "tasks.dependencies")]},
      %{kind: :script, children: [leaf("tasks", "tasks.list")]},
      %{kind: :tabs, children: []}
    ] do
      assert {:error, :invalid_workspace} =
        Composition.compile(%{s | layout: node, connections: []}, catalog(), @scope)
    end
    assert {:error, :invalid_workspace} = Composition.compile(Map.put(s, :principal, "other"), catalog(), @scope)
  end
end

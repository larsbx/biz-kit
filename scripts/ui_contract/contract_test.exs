ExUnit.start()

defmodule BizKit.UI.ContractTest do
  use ExUnit.Case, async: true
  alias BizKit.UI.{TaskPilot, V1}

  test "approved commands correspond to actual admission schemas and moves" do
    for id <- TaskPilot.command_ids() do
      assert {:ok, d} = TaskPilot.command(id)
      spec = TaskCore.Admission.event_types()[id]
      assert :ok == V1.validate_command(d, spec, TaskCore.Readiness.moves()[id])
      assert d.effect == :offline_only
    end

    assert {:error, :unmapped_command} = TaskPilot.command("TaskCompletedV1")
    assert {:error, :unmapped_command} = TaskPilot.command("arbitrary")
  end

  test "cancel reason is input; authority and exact version are context" do
    assert {:ok, d} = TaskPilot.command("TaskCancelledV1")
    assert d.fields["reason"].mode == :input
    for key <- ~w(principal_id authorization_event_id expected_version lifecycle_version tenant_id project_id task_id) do
      assert d.fields[key].mode == :context
    end
  end

  test "schema drift and descriptor tampering refuse" do
    id = "TaskCancelledV1"
    {:ok, d} = TaskPilot.command(id)
    s = TaskCore.Admission.event_types()[id]
    m = TaskCore.Readiness.moves()[id]
    bad = [
      %{d | version: 2}, %{d | effect: :write}, %{d | roles: ["governance"]},
      %{d | fields: Map.delete(d.fields, "reason")},
      %{d | fields: Map.put(d.fields, "secret", d.fields["reason"])},
      put_in(d, [:fields, "expected_version", :type], :string),
      put_in(d, [:fields, "expected_version", :mode], :input),
      put_in(d, [:fields, "principal_id", :mode], :input),
      put_in(d, [:fields, "authorization_event_id", :mode], :input),
      put_in(d, [:fields, "task_id", :mode], :input),
      put_in(d, [:fields, "reason", :mode], :context),
      put_in(d, [:fields, "reason", :required], false),
      put_in(d, [:fields, "reason", :mode], :internal),
      Map.put(d, :endpoint, "/arbitrary")
    ]
    for candidate <- bad do
      assert {:error, :invalid_command_descriptor} = V1.validate_command(candidate, s, m)
    end
    assert {:error, :invalid_command_descriptor} =
      V1.validate_command(d, put_in(s, [:payload, :required, "new_field"], :string), m)
    assert {:error, :invalid_command_descriptor} =
      V1.validate_command(d, s, {["completed"], "cancelled"})
  end

  test "dependency projection correspondence uses real scoped feed, not a fabricated wire record" do
    scope = {"chapter", "tenant", "project"}
    key = fn id -> Tuple.append(scope, id) end
    tasks = %{
      key.("a") => %{state: "completed", version: 2},
      key.("b") => %{state: "queued", version: 3,
                      readiness: %{predecessor_ids: ["a"], event_id: "event"}},
      {"chapter", "tenant", "other", "c"} =>
        %{state: "queued", version: 1, readiness: %{predecessor_ids: ["a"], event_id: "other"}}
    }
    gate = %{orchestration: %{tasks: tasks}}
    assert {:ok, a} = CoopSubstrate.Feed.View.dependencies(gate, scope, "a")
    assert {:ok, b} = CoopSubstrate.Feed.View.dependencies(gate, scope, "b")
    d = TaskPilot.resource()
    assert :ok = V1.validate_resource(d, a)
    assert :ok = V1.validate_resource(d, b)
    assert Enum.map(a.successors, & &1.task_id) == ["b"]
    assert Enum.map(b.predecessors, & &1.task_id) == ["a"]
    refute b.blocked
    assert {:error, :invalid_resource_descriptor} = V1.validate_resource(d, Map.put(b, :secret, "x"))
    assert {:error, :invalid_resource_descriptor} =
      V1.validate_resource(%{d | fields: Map.delete(d.fields, :chapter_id)}, Map.delete(b, :chapter_id))
    assert {:error, :invalid_resource_descriptor} = V1.validate_resource(d, %{b | version: "3"})
    assert {:error, :invalid_resource_descriptor} = V1.validate_resource(%{d | effect: :write}, b)
    assert {:error, :invalid_resource_descriptor} =
      V1.validate_resource(put_in(d, [:fields, :task_id, :mode], :display), b)
    assert {:error, :invalid_resource_descriptor} =
      V1.validate_resource(d, %{b | predecessors: [%{task_id: "a"}]})
  end
  test "verified task descriptors contribute components to an offline workspace" do
    assert {:ok, cancel} = TaskPilot.command("TaskCancelledV1")
    resource = TaskPilot.resource()
    assert cancel.effect == :offline_only and resource.effect == :offline_only
    scope = {"chapter", "tenant", "project"}
    catalog = %{
      resource.id => %{scope: scope, renderer: :graph, effect: resource.effect, inputs: %{}, outputs: %{}},
      "task.cancel" => %{scope: scope, renderer: :form, effect: cancel.effect, inputs: %{}, outputs: %{}}
    }
    spec = %{version: 1, connections: [], layout: %{kind: :stack, children: [
      %{kind: :component, id: "dependencies", component: resource.id},
      %{kind: :component, id: "cancel", component: "task.cancel"}
    ]}}
    assert {:ok, %{effect: :offline_only}} = BizKit.UI.Composition.compile(spec, catalog, scope)
  end
end
